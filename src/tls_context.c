/*
 *  Copyright (C) 2023 Masatoshi Fukunaga
 *
 *  Permission is hereby granted, free of charge, to any person obtaining a copy
 *  of this software and associated documentation files (the "Software"), to
 *  deal in the Software without restriction, including without limitation the
 *  rights to use, copy, modify, merge, publish, distribute, sublicense,
 *  and/or sell copies of the Software, and to permit persons to whom the
 *  Software is furnished to do so, subject to the following conditions:
 *
 *  The above copyright notice and this permission notice shall be included in
 *  all copies or substantial portions of the Software.
 *
 *  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 *  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 *  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
 *  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 *  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 *  FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER
 *  DEALINGS IN THE SOFTWARE.
 *
 *
 * Transport path:
 *   POSIX read(fd)  --> rxbuf --> rxbio --> SSL_read  --> Lua
 *   Lua             --> SSL_write --> txbio --> txbuf --> POSIX write(fd)
 *
 * Both BIOs are backed by ring buffers in tls_bio_buf_t.  The ring buffers hold
 * the ciphertext that is exchanged with the network fd, keeping OpenSSL from
 * touching the fd directly.
 */
// project
#include "gcctx.h"
#include "net_socket.h"
#include "optcheck.h"
#include "pcall.h"
#include "tls.h"
// depend
#include "lauxhlib.h"
#include "lua_errno.h"
// lua
#include <lauxlib.h>
// system
#include <arpa/inet.h>
#include <errno.h>
#include <limits.h>
#include <netinet/in.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/ssl.h>
#include <openssl/x509_vfy.h>
#include <openssl/x509v3.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

#define NET_TLS_CONTEXT_GC_MT NET_TLS_CONTEXT_MT ".gcctx"

static int cache_client_session_lua(lua_State *L)
{
    tls_ctx_t *ctx       = lua_touserdata(L, 1);
    tls_client_t *client = (tls_client_t *)ctx->parent;
    size_t keylen        = 0;
    const char *key      = NULL;

    // Store the client session in the cache using the retrieved key.
    lauxh_pushref(L, ctx->client_session_key_ref);
    key = lua_tolstring(L, -1, &keylen);
    tls_cache_ssl_sess_put(L, client->sslctx, key, keylen,
                           &ctx->client_session);

    return 0;
}

static void cache_client_session(lua_State *L, tls_ctx_t *ctx)
{
    // Only attempt to cache the client session if it exists.
    if (ctx->client_session) {
        // Cache writes are best effort. Ownership stays with ctx until the
        // cache userdata takes it, even when a Lua allocation fails.
        if (net_pcall(L, cache_client_session_lua, ctx) != LUA_OK) {
            lua_pop(L, 1);
        }
    }
}

static void cache_handshaked_client_session(lua_State *L, tls_ctx_t *ctx)
{
    if (ctx->role == NET_TLS_ROLE_CLIENT &&
        ctx->client_session_key_ref != LUA_NOREF) {
        if (SSL_version(ctx->ssl) <= TLS1_2_VERSION) {
            ctx->client_session = SSL_get1_session(ctx->ssl);
        }
        cache_client_session(L, ctx);
    }
}

static int do_handshake(lua_State *L, tls_ctx_t *ctx)
{
    int rv = 0;

    // SSL_accept can run the Lua SNI callback from inside the handshake;
    // ALPN selection is pure C. The Lua callback runs on the lua_State that
    // drives the handshake, so tls_ssl_ctx_t.L is
    // refreshed around the call and the connection context is exposed via
    // app_data for the SNI-selected server's callbacks.  The client-side
    // new-session callback uses app_data but never calls Lua.
    if (ctx->role == NET_TLS_ROLE_SERVER) {
        tls_server_t *p   = (tls_server_t *)ctx->parent;
        lua_State *prev_L = p->sslctx->L;
        SSL_set_app_data(ctx->ssl, ctx);
        p->sslctx->L = L;
        rv           = ctx->handshake_cb(ctx->ssl);
        p->sslctx->L = prev_L;
        SSL_set_app_data(ctx->ssl, NULL);
    } else if (ctx->handshake_cb) {
        rv = ctx->handshake_cb(ctx->ssl);
    }

    return rv;
}

static int handshake_lua(lua_State *L)
{
    tls_ctx_t *ctx = luaL_checkudata(L, 1, NET_TLS_CONTEXT_MT);
    int rv         = 0;

    if (!ctx->ssl) {
        lua_pushboolean(L, 0);
        lua_errno_new((L), EINVAL, "handshake");
        return 2;
    } else if (!ctx->handshake_cb) {
        lua_pushboolean(L, 1);
        return 1;
    }

    ERR_clear_error();
    rv = do_handshake(L, ctx);
    if (rv == 1) {
        // Handshake is only complete once the last handshake flight has been
        // flushed to the transport.
        ctx->handshake_cb = NULL;
        cache_handshaked_client_session(L, ctx);
        lua_pushboolean(L, 1);
        return 1;
    }

    rv = SSL_get_error(ctx->ssl, rv);
    switch (rv) {
    case SSL_ERROR_WANT_READ:
    case SSL_ERROR_WANT_WRITE:
        lua_pushboolean(L, 0);
        lua_pushnil(L);
        lua_pushinteger(L, rv);
        return 3;

    case SSL_ERROR_ZERO_RETURN:
        // connection closed
        return 0;

    default:
        // error occurred
        lua_pushboolean(L, 0);
        if (ctx->role == NET_TLS_ROLE_CLIENT) {
            // SSL_connect failure is more likely to be a server-side issue, so
            // use a different default error message to hint that to users.
            tls_push_error(L, "handshake.SSL_connect",
                           "failed to initiate SSL/TLS handshake with server");
        } else {
            // SSL_accept failure is more likely to be a client-side issue, so
            // use a different default error message to hint that to users.
            tls_push_error(L, "handshake.SSL_accept",
                           "failed to initiate SSL/TLS handshake with client");
        }
        return 2;
    }
}

// Write len bytes of plaintext with SSL_write() and push the result:
// (len) when all bytes were consumed, (consumed, nil, want) when another
// write is required, nothing when the peer closed the connection, or
// (nil, err) on failure.  errop names the operation in the error.
static int push_ssl_write(lua_State *L, tls_ctx_t *ctx, const void *buf,
                          size_t len, const char *errop)
{
    // SSL_write() takes int; clamp to INT_MAX so a buffer larger than
    // INT_MAX is written in chunks instead of being truncated.
    int chunk  = (len > (size_t)INT_MAX) ? INT_MAX : (int)len;
    ssize_t rv = 0;

    ERR_clear_error();
    rv = SSL_write(ctx->ssl, buf, chunk);
    if (rv > 0) {
        // SSL_write always produces ciphertext in txbuf; signal the caller
        // to drain it so the data actually reaches the peer.
        lua_pushinteger(L, rv);
        if ((size_t)rv == len) {
            // all requested plaintext was consumed
            return 1;
        }
        // Partial write (SSL_MODE_ENABLE_PARTIAL_WRITE): tell the caller
        // how many bytes were consumed and that another write is required,
        // so the wrapper resends the remainder.
        lua_pushnil(L);
        lua_pushinteger(L, SSL_ERROR_WANT_WRITE);
        return 3;
    }

    rv = SSL_get_error(ctx->ssl, (int)rv);
    switch (rv) {
    case SSL_ERROR_WANT_WRITE:
    case SSL_ERROR_WANT_READ:
        // buffer is full — drain it to make room for the pending SSL_write
        lua_pushinteger(L, 0);
        lua_pushnil(L);
        lua_pushinteger(L, rv);
        return 3;

    case SSL_ERROR_ZERO_RETURN:
        // connection closed
        return 0;

    default:
        lua_pushnil(L);
        tls_push_error(L, errop, "failed to write data");
        return 2;
    }
}

static int write_lua(lua_State *L)
{
    tls_ctx_t *ctx  = lauxh_checkudata(L, 1, NET_TLS_CONTEXT_MT);
    size_t len      = 0;
    const char *buf = lauxh_checklstring(L, 2, &len);

    if (!ctx->ssl) {
        lua_pushnil(L);
        lua_errno_new(L, EINVAL, "write");
        return 2;
    } else if (len == 0) {
        // nothing to write; reject like the plain socket write instead of
        // silently succeeding, and never reach SSL_write
        lua_pushnil(L);
        errno = EINVAL;
        lua_errno_new(L, errno, "write");
        return 2;
    }
    return push_ssl_write(L, ctx, buf, len, "write.SSL_write");
}

// Send at most one TLS record of file data per call.  The call keeps no
// state: a write retried after WANT_READ / WANT_WRITE reads the file again
// from the same offset.  OpenSSL requires such a retry to pass the same data
// with at least the same length, so the chunk length depends only on the
// arguments and the file, never on socket state such as SO_SNDBUF.
static int sendfile_lua(lua_State *L)
{
    tls_ctx_t *ctx   = lauxh_checkudata(L, 1, NET_TLS_CONTEXT_MT);
    int fd           = 0;
    size_t len       = 0;
    off_t offset     = 0;
    int nerr         = net_check_sendfile_args(L, &fd, &len, &offset);
    int socktype     = 0;
    socklen_t optlen = sizeof(socktype);
    struct stat st   = {0};
    ssize_t nread    = 0;
    unsigned char buf[TLS_MAX_PLAIN_LENGTH];

    if (nerr) {
        return nerr;
    } else if (!ctx->ssl || !ctx->bio) {
        // the connection has been closed
        lua_pushnil(L);
        errno = EBADF;
        lua_errno_new(L, errno, "sendfile");
        return 2;
    }

    // Validate the output socket before inspecting the file or returning EOF.
    if (getsockopt(ctx->bio->fd, SOL_SOCKET, SO_TYPE, &socktype, &optlen) !=
            0 ||
        fstat(fd, &st) != 0) {
        lua_pushnil(L);
        lua_errno_new(L, errno, "sendfile");
        return 2;
    } else if (offset >= st.st_size) {
        // reached end-of-file
        lua_pushinteger(L, 0);
        return 1;
    }

    // Clamp the request to the remaining file data and to one record.
    if (len > (uintmax_t)(st.st_size - offset)) {
        len = (size_t)(st.st_size - offset);
    }
    if (len > sizeof(buf)) {
        len = sizeof(buf);
    }

    nread = pread(fd, buf, len, offset);
    if (nread == 0) {
        // reached end-of-file
        lua_pushinteger(L, 0);
        return 1;
    } else if (nread == -1) {
        if (errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR) {
            // again; the caller retries with the same arguments
            lua_pushinteger(L, 0);
            lua_pushnil(L);
            lua_pushinteger(L, SSL_ERROR_WANT_WRITE);
            return 3;
        }
        lua_pushnil(L);
        lua_errno_new(L, errno, "sendfile");
        return 2;
    }
    return push_ssl_write(L, ctx, buf, (size_t)nread, "sendfile.SSL_write");
}

static int read_lua(lua_State *L)
{
    tls_ctx_t *ctx     = lauxh_checkudata(L, 1, NET_TLS_CONTEXT_MT);
    lua_Integer bufsiz = lauxh_optinteger(L, 2, BUFSIZ);
    void *buf          = NULL;
    ssize_t rv         = 0;

    if (!ctx->ssl) {
        lua_pushnil(L);
        lua_errno_new(L, EINVAL, "read");
        return 2;
    }

    // bufsiz <= 0 is rejected like the plain socket read; SSL_read treats
    // a zero length specially and the retry loop in lib/tls.lua would
    // block until the receive deadline
    if (bufsiz <= 0) {
        lua_pushnil(L);
        errno = EINVAL;
        lua_errno_new(L, errno, "read");
        return 2;
    } else if ((uint64_t)bufsiz > (uint64_t)INT_MAX) {
        // SSL_read() takes int; clamp the requested size so the int casts
        // below cannot turn a huge value into a negative length.
        bufsiz = INT_MAX;
    }
    buf = lua_newuserdata(L, bufsiz);

    ERR_clear_error();
    rv = SSL_read(ctx->ssl, buf, (int)bufsiz);
    cache_client_session(L, ctx);
    if (rv > 0) {
        lua_pushlstring(L, buf, (size_t)rv);
        return 1;
    }

    rv = SSL_get_error(ctx->ssl, (int)rv);
    switch (rv) {
    case SSL_ERROR_WANT_READ:
    case SSL_ERROR_WANT_WRITE:
        // need to fill the ring with peer data or drain pending ciphertext
        lua_pushnil(L);
        lua_pushnil(L);
        lua_pushinteger(L, rv);
        return 3;

    case SSL_ERROR_ZERO_RETURN:
        // connection closed
        return 0;

    default:
        lua_pushnil(L);
        tls_push_error(L, "read.SSL_read", "failed to read data");
        return 2;
    }
}

/**
 * @brief Release the SSL object after a completed shutdown.  The BIO buffers
 * are kept so the caller can drain the final close_notify ciphertext before
 * disposing of the context with close().
 */
static void cleanup_ssl(tls_ctx_t *ctx)
{
    if (ctx->ssl) {
        SSL_set_app_data(ctx->ssl, NULL);
        SSL_free(ctx->ssl); /* also frees rxbio and txbio */
        ctx->ssl = NULL;
    }
}

static void cleanup_context(lua_State *L, tls_ctx_t *ctx)
{
    cleanup_ssl(ctx);
    if (ctx->bio) {
        tls_bio_free(L, ctx->bio);
        ctx->bio = NULL;
    }
    if (ctx->parent_ref != LUA_NOREF) {
        lauxh_unref(L, ctx->parent_ref);
        ctx->parent_ref = LUA_NOREF;
    }
    if (ctx->client_session_key_ref != LUA_NOREF) {
        lauxh_unref(L, ctx->client_session_key_ref);
        ctx->client_session_key_ref = LUA_NOREF;
    }
    if (ctx->client_session) {
        SSL_SESSION_free(ctx->client_session);
        ctx->client_session = NULL;
    }
    ctx->parent       = NULL;
    ctx->handshake_cb = NULL;
}

static int close_lua(lua_State *L)
{
    tls_ctx_t *ctx = lauxh_checkudata(L, 1, NET_TLS_CONTEXT_MT);

    // unconditional resource disposal; the graceful TLS shutdown is
    // performed by shutdown().
    cleanup_context(L, ctx);
    lua_pushboolean(L, 1);
    return 1;
}

static int shutdown_lua(lua_State *L)
{
    tls_ctx_t *ctx = luaL_checkudata(L, 1, NET_TLS_CONTEXT_MT);
    int rv         = 0;

    if (!ctx->ssl) {
        // already shut down or disposed
        lua_pushboolean(L, 1);
        return 1;
    } else if (ctx->handshake_cb) {
        // if handshake_cb is not NULL, the handshake is not complete and the
        // peer has no state about this connection, so there is nothing to
        // shut down; the caller disposes of the context with close().
        lua_pushboolean(L, 1);
        return 1;
    }

    // SSL was fully connected — exchange close_notify with the peer.
    // On completion only the SSL object is released; the BIO buffers are
    // kept for the final drain and disposed of by close().
    ERR_clear_error();
    rv = SSL_shutdown(ctx->ssl);
    cache_client_session(L, ctx);
    switch (rv) {
    case 1:
        // Bidirectional shutdown complete.  "Sent" only means OpenSSL wrote
        // the close_notify into our TX BIO ring, so the caller must still
        // drain it to the socket before disposing of the context.
        cleanup_ssl(ctx);
        lua_pushboolean(L, 1);
        return 1;

    case 0:
        // Our close_notify was written to txbuf
        // user needs to send it to the peer and wait for the peer's
        // close_notify then retry SSL_shutdown to complete the shutdown
        lua_pushboolean(L, 0);
        lua_pushnil(L);
        lua_pushinteger(L, SSL_ERROR_WANT_WRITE);
        return 3;
    }

    // rv < 0 indicates an error; determine if it's retryable or fatal
    rv = SSL_get_error(ctx->ssl, rv);
    switch (rv) {
    case SSL_ERROR_WANT_WRITE:
        lua_pushboolean(L, 0);
        lua_pushnil(L);
        lua_pushinteger(L, rv);
        return 3;

    case SSL_ERROR_WANT_READ: {
        // Drain any pending TX before waiting for the peer's close_notify;
        // otherwise we deadlock if our close_notify hasn't been sent yet.
        lua_pushboolean(L, 0);
        lua_pushnil(L);
        lua_pushinteger(
            L, tls_bio_tx_size(ctx->bio) > 0 ? SSL_ERROR_WANT_WRITE : rv);
        return 3;
    }

    default:
        /* Other SSL error: report it; the caller disposes via close() */
        lua_pushboolean(L, 0);
        tls_push_error(L, "shutdown.SSL_shutdown",
                       "failed to shutdown SSL context");
        return 2;
    }
}

static int get_bio_lua(lua_State *L)
{
    tls_ctx_t *ctx = lauxh_checkudata(L, 1, NET_TLS_CONTEXT_MT);

    // A completed shutdown releases SSL but keeps the BIO for the final
    // close_notify drain, so availability depends on bio rather than ssl.
    if (ctx->bio) {
        lauxh_pushref(L, ctx->bio->ref);
        return 1;
    }
    // the context has been disposed
    lua_pushnil(L);
    lua_errno_new(L, EINVAL, "get_bio");
    return 2;
}

static int get_alpn_lua(lua_State *L)
{
    tls_ctx_t *ctx            = lauxh_checkudata(L, 1, NET_TLS_CONTEXT_MT);
    const unsigned char *data = NULL;
    unsigned int len          = 0;

    if (!ctx->ssl) {
        lua_pushnil(L);
        lua_errno_new(L, EINVAL, "get_alpn");
        return 2;
    }

    SSL_get0_alpn_selected(ctx->ssl, &data, &len);
    if (len == 0) {
        // no ALPN was negotiated
        return 0;
    }
    lua_pushlstring(L, (const char *)data, len);
    return 1;
}

static int get_version_lua(lua_State *L)
{
    tls_ctx_t *ctx = lauxh_checkudata(L, 1, NET_TLS_CONTEXT_MT);

    if (!ctx->ssl) {
        lua_pushnil(L);
        lua_errno_new(L, EINVAL, "get_version");
        return 2;
    }
    lua_pushstring(L, SSL_get_version(ctx->ssl));
    return 1;
}

static int get_cipher_lua(lua_State *L)
{
    tls_ctx_t *ctx           = lauxh_checkudata(L, 1, NET_TLS_CONTEXT_MT);
    const SSL_CIPHER *cipher = NULL;

    if (!ctx->ssl) {
        lua_pushnil(L);
        lua_errno_new(L, EINVAL, "get_cipher");
        return 2;
    }
    // no cipher suite is selected before the handshake completes
    cipher = SSL_get_current_cipher(ctx->ssl);
    if (!cipher) {
        return 0;
    }
    lua_pushstring(L, SSL_CIPHER_get_name(cipher));
    return 1;
}

typedef struct {
    net_gcctx_t gcctx;
    X509 *cert;
    BIO *bio;
} peer_cert_t;

static void free_peer_cert(lua_State *L, net_gcctx_t *ctx)
{
    peer_cert_t *data = (peer_cert_t *)ctx;

    (void)L;
    X509_free(data->cert);
    BIO_free(data->bio);
    data->cert = NULL;
    data->bio  = NULL;
}

static int get_peer_cert_lua(lua_State *L)
{
    tls_ctx_t *ctx    = lauxh_checkudata(L, 1, NET_TLS_CONTEXT_MT);
    peer_cert_t *data = NULL;
    const char *ptr   = NULL;
    size_t len        = 0;

    if (!ctx->ssl) {
        lua_pushnil(L);
        lua_errno_new(L, EINVAL, "get_peer_cert");
        return 2;
    }
    data = (peer_cert_t *)net_gcctx_new(L, NET_TLS_CONTEXT_GC_MT,
                                        sizeof(peer_cert_t), free_peer_cert);
    // the peer presented no certificate before / without the handshake; on
    // the server side this is the client certificate, on the client side
    // the server certificate
#if OPENSSL_VERSION_NUMBER >= 0x30000000L
    // SSL_get_peer_certificate() is deprecated in OpenSSL 3 in favour of
    // SSL_get1_peer_certificate(), which does not exist before 3.0
    data->cert = SSL_get1_peer_certificate(ctx->ssl);
#else
    data->cert = SSL_get_peer_certificate(ctx->ssl);
#endif
    if (!data->cert) {
        net_gcctx_disarm(&data->gcctx);
        return 0;
    }

    // Encode the peer certificate into a memory BIO in PEM format.
    data->bio = BIO_new(BIO_s_mem());
    if (!data->bio || PEM_write_bio_X509(data->bio, data->cert) != 1) {
        net_gcctx_dispose(L, &data->gcctx);
        return luaL_error(L, "failed to encode the peer certificate");
    }

    // Retrieve the encoded certificate data from the memory BIO.
    len = (size_t)BIO_get_mem_data(data->bio, &ptr);
    lua_pushlstring(L, ptr, len);
    net_gcctx_dispose(L, &data->gcctx);
    return 1;
}

static int get_verify_result_lua(lua_State *L)
{
    tls_ctx_t *ctx = lauxh_checkudata(L, 1, NET_TLS_CONTEXT_MT);
    long res       = 0;

    if (!ctx->ssl) {
        lua_pushnil(L);
        lua_errno_new(L, EINVAL, "get_verify_result");
        return 2;
    }
    res = SSL_get_verify_result(ctx->ssl);
    if (res == X509_V_OK) {
        lua_pushboolean(L, 1);
        return 1;
    }
    lua_pushnil(L);
    lua_pushstring(L, X509_verify_cert_error_string(res));
    return 2;
}

static int tostring_lua(lua_State *L)
{
    lua_pushfstring(L, NET_TLS_CONTEXT_MT ": %p", lua_touserdata(L, 1));
    return 1;
}

static int gc_lua(lua_State *L)
{
    tls_ctx_t *ctx = luaL_checkudata(L, 1, NET_TLS_CONTEXT_MT);
    cleanup_context(L, ctx);
    return 0;
}

static size_t get_max_encrypted_length(int minv, int maxv)
{
    const int versions[] = {
        TLS1_VERSION,
        TLS1_1_VERSION,
        TLS1_2_VERSION,
        TLS1_3_VERSION,
    };
    size_t cap = 0;
    size_t n   = sizeof(versions) / sizeof(versions[0]);

    for (size_t i = 0; i < n; i++) {
        int version = versions[i];

        if ((minv <= 0 || version >= minv) && (maxv <= 0 || version <= maxv)) {
            size_t len = tls_get_encrypted_length(version);
            if (len > cap) {
                cap = len;
            }
        }
    }

    if (cap == 0) {
        return tls_get_encrypted_length(TLS1_2_VERSION);
    }
    return cap;
}

static int encrypted_length_lua(lua_State *L)
{
    tls_protocol_t protocol = luaL_checkoption(L, 1, "default", TLS_PROTOCOLS);
    int minv                = 0;
    int maxv                = 0;

    tls_get_protocol_vers(protocol, &minv, &maxv);
    lua_pushinteger(L, (lua_Integer)get_max_encrypted_length(minv, maxv));
    return 1;
}

/**
 * @brief Capacity of each memory-BIO ring: bufcap, or the largest encrypted
 * record of the connection's protocol range when bufcap is smaller.
 * @param any_version Size for every protocol version instead. A server
 * passes it when its sni_callback may switch the connection to a server
 * with another protocol range after the rings have been allocated.
 */
static inline size_t get_bio_bufcap(SSL *ssl, int any_version,
                                    lua_Integer bufcap)
{
    size_t mincap =
        any_version ? get_max_encrypted_length(0, 0) :
                      get_max_encrypted_length(SSL_get_min_proto_version(ssl),
                                               SSL_get_max_proto_version(ssl));

    if (bufcap <= 0 || (size_t)bufcap < mincap) {
        return mincap;
    }
    return (size_t)bufcap;
}

typedef struct {
    const char *host;
    size_t host_len;
    const char *port;
    size_t port_len;
    char portbuf[sizeof("65535")];
    const char *servername;
    size_t servername_len;
    int verify_name;
    int verify_time;
    int verify_cert;
    lua_Integer bufcap;
} context_opts_t;

static int check_opt_host(lua_State *L, const char *name, void *ctx)
{
    context_opts_t *opts = ctx;

    if (lua_type(L, -1) != LUA_TSTRING) {
        return luaL_error(L, "opts.%s must be string, got %s", name,
                          luaL_typename(L, -1));
    }
    opts->host = lua_tolstring(L, -1, &opts->host_len);
    return 0;
}

static int check_opt_port(lua_State *L, const char *name, void *ctx)
{
    context_opts_t *opts = ctx;
    lua_Number port      = 0;
    lua_Integer integer  = 0;

    if (lua_type(L, -1) == LUA_TSTRING) {
        opts->port = lua_tolstring(L, -1, &opts->port_len);
        return 0;
    } else if (lua_type(L, -1) != LUA_TNUMBER) {
        return luaL_error(L, "opts.%s must be string or integer, got %s", name,
                          luaL_typename(L, -1));
    }

    port = lua_tonumber(L, -1);
    if (!(port >= 0 && port <= UINT16_MAX)) {
        return luaL_error(L, "opts.%s must be integer in range 0-65535", name);
    }
    integer = (lua_Integer)port;
    if ((lua_Number)integer != port) {
        return luaL_error(L, "opts.%s must be integer in range 0-65535", name);
    }
    opts->port_len = (size_t)snprintf(opts->portbuf, sizeof(opts->portbuf),
                                      "%u", (unsigned int)integer);
    opts->port     = opts->portbuf;
    return 0;
}

static int check_opt_servername(lua_State *L, const char *name, void *ctx)
{
    context_opts_t *opts = ctx;

    if (lua_type(L, -1) != LUA_TSTRING) {
        return luaL_error(L, "opts.%s must be string, got %s", name,
                          luaL_typename(L, -1));
    }
    opts->servername = lua_tolstring(L, -1, &opts->servername_len);
    return 0;
}

static int check_opt_verify_name(lua_State *L, const char *name, void *ctx)
{
    context_opts_t *opts = ctx;

    if (lua_type(L, -1) != LUA_TBOOLEAN) {
        return luaL_error(L, "opts.%s must be boolean, got %s", name,
                          luaL_typename(L, -1));
    }
    opts->verify_name = lua_toboolean(L, -1);
    return 0;
}

static int check_opt_verify_time(lua_State *L, const char *name, void *ctx)
{
    context_opts_t *opts = ctx;

    if (lua_type(L, -1) != LUA_TBOOLEAN) {
        return luaL_error(L, "opts.%s must be boolean, got %s", name,
                          luaL_typename(L, -1));
    }
    opts->verify_time = lua_toboolean(L, -1);
    return 0;
}

static int check_opt_verify_cert(lua_State *L, const char *name, void *ctx)
{
    context_opts_t *opts = ctx;

    if (lua_type(L, -1) != LUA_TBOOLEAN) {
        return luaL_error(L, "opts.%s must be boolean, got %s", name,
                          luaL_typename(L, -1));
    }
    opts->verify_cert = lua_toboolean(L, -1);
    return 0;
}

static int check_opt_bufcap(lua_State *L, const char *name, void *ctx)
{
    context_opts_t *opts = ctx;

    if (lua_type(L, -1) != LUA_TNUMBER) {
        return luaL_error(L, "opts.%s must be integer, got %s", name,
                          luaL_typename(L, -1));
    }
    if (!lauxh_isinteger(L, -1)) {
        return luaL_error(L, "opts.%s must be integer", name);
    }
    opts->bufcap = lua_tointeger(L, -1);
    return 0;
}

static int accept_lua(lua_State *L)
{
    static const optspec_t SPECS[] = {
        {"bufcap", check_opt_bufcap},
    };
    context_opts_t opts = {.bufcap = 0};
    tls_server_t *s     = luaL_checkudata(L, 1, NET_TLS_SERVER_MT);
    lua_Integer fdarg   = lauxh_checkinteger(L, 2);
    int fd              = 0;
    tls_ctx_t *ctx      = NULL;
    const char *errop   = NULL;
    const char *errmsg  = NULL;

    OPTSPEC_CHECK(L, 3, SPECS, &opts);

    // Check both values before narrowing to int or size_t.
    if (fdarg < 0 || fdarg > INT_MAX ||
        (opts.bufcap > 0 && (uintmax_t)opts.bufcap > SIZE_MAX)) {
        lua_pushnil(L);
        errno = EINVAL;
        lua_errno_new(L, errno, "accept");
        return 2;
    }
    fd = (int)fdarg;

    // discard stale errors from the thread-local queue so a failure below
    // reports only its own errors (read/write/handshake/shutdown do the
    // same)
    ERR_clear_error();

    ctx                         = lua_newuserdata(L, sizeof(tls_ctx_t));
    ctx->ssl                    = NULL;
    ctx->bio                    = NULL;
    ctx->client_session         = NULL;
    ctx->handshake_cb           = SSL_accept;
    ctx->parent                 = s;
    ctx->parent_ref             = LUA_NOREF;
    ctx->client_session_key_ref = LUA_NOREF;
    ctx->role                   = NET_TLS_ROLE_SERVER;
    ctx->sni_done               = 0;
    lauxh_setmetatable(L, NET_TLS_CONTEXT_MT);
    ctx->parent_ref = lauxh_refat(L, 1);
    ctx->ssl        = SSL_new(s->ctx);

    // SSL never touches the fd directly; the ring-buffered memory
    // BIOs keep the ciphertext flow under the library's control
    // (fill/drain), which is what the non-blocking wrappers and any
    // future io_uring / IO-thread transport build on
    if (!ctx->ssl) {
        errop  = "accept.SSL_new";
        errmsg = "failed to create SSL context";
    } else if (!(ctx->bio = tls_bio_new(
                     L, fd,
                     get_bio_bufcap(ctx->ssl, lauxh_isref(s->sni_callback_ref),
                                    opts.bufcap)))) {
        errop  = "accept.tls_bio_new";
        errmsg = "failed to create tls_bio for SSL context";
    } else if (tls_bio_setup(ctx->ssl, ctx->bio) != 0) {
        errop  = "accept.tls_bio_setup";
        errmsg = "failed to set up BIOs for SSL context";
    } else {
        // successfully set up BIOs; ready for handshake
        return 1;
    }

    // error occurred
    cleanup_context(L, ctx);
    lua_pushnil(L);
    tls_push_error(L, errop, errmsg);
    return 2;
}

static int noverify_time_cb(int preverify_ok, X509_STORE_CTX *x509_ctx)
{
    if (preverify_ok == 0) {
        switch (X509_STORE_CTX_get_error(x509_ctx)) {
        case X509_V_ERR_CERT_HAS_EXPIRED:
        case X509_V_ERR_CERT_NOT_YET_VALID:
            /* ignore expired certificate error */
            return 1;
        }
    }
    return preverify_ok;
}

static void use_cached_session(lua_State *L, tls_ctx_t *ctx,
                               tls_client_t *client)
{
    SSL_SESSION *session;
    size_t keylen;
    const char *key;

    lauxh_pushref(L, ctx->client_session_key_ref);
    key     = lua_tolstring(L, -1, &keylen);
    session = tls_cache_ssl_sess_take(L, client->sslctx, key, keylen);
    if (session) {
        if (SSL_set_session(ctx->ssl, session) != 1) {
            SSL_set_session(ctx->ssl, NULL);
            ERR_clear_error();
        }
        SSL_SESSION_free(session);
    }
    lua_pop(L, 1);
}

static inline void session_key_add_blob(luaL_Buffer *buf, const void *data,
                                        size_t len)
{
    uint64_t length = (uint64_t)len;

    luaL_addlstring(buf, (const char *)&length, sizeof(length));
    if (len) {
        luaL_addlstring(buf, data, len);
    }
}

static void push_session_key(lua_State *L, const context_opts_t *opts)
{
    luaL_Buffer buf;

    luaL_buffinit(L, &buf);
    session_key_add_blob(&buf, opts->host, opts->host_len);
    session_key_add_blob(&buf, opts->port, opts->port_len);
    session_key_add_blob(&buf, opts->servername, opts->servername_len);
    luaL_addlstring(&buf, (const char *)&opts->verify_name,
                    sizeof(opts->verify_name));
    luaL_addlstring(&buf, (const char *)&opts->verify_time,
                    sizeof(opts->verify_time));
    luaL_addlstring(&buf, (const char *)&opts->verify_cert,
                    sizeof(opts->verify_cert));
    luaL_pushresult(&buf);
}

static int connect_lua(lua_State *L)
{
    static const optspec_t SPECS[] = {
        {"host",        check_opt_host       },
        {"port",        check_opt_port       },
        {"servername",  check_opt_servername },
        {"verify_name", check_opt_verify_name},
        {"verify_time", check_opt_verify_time},
        {"verify_cert", check_opt_verify_cert},
        {"bufcap",      check_opt_bufcap     },
    };
    context_opts_t opts = {
        .host           = NULL,
        .host_len       = 0,
        .port           = NULL,
        .port_len       = 0,
        .servername     = NULL,
        .servername_len = 0,
        .verify_name    = 1,
        .verify_time    = 1,
        .verify_cert    = 1,
        .bufcap         = 0,
    };
    tls_client_t *c   = luaL_checkudata(L, 1, NET_TLS_CLIENT_MT);
    lua_Integer fdarg = lauxh_checkinteger(L, 2);
    int fd            = 0;
    tls_ctx_t *ctx    = NULL;
    union {
        struct in_addr ip4;
        struct in6_addr ip6;
    } addr             = {0};
    // Decide once whether the caller-supplied servername is a numeric IP
    // literal.  When it is, RFC 6066 forbids sending SNI, and hostname
    // verification must use IP identity matching
    // (X509_VERIFY_PARAM_set1_ip_asc) instead of DNS matching
    // (SSL_set1_host).
    int is_ip          = 0;
    const char *errop  = NULL;
    const char *errmsg = NULL;

    OPTSPEC_CHECK(L, 3, SPECS, &opts);
    is_ip = opts.servername_len &&
            (inet_pton(AF_INET, opts.servername, &addr) == 1 ||
             inet_pton(AF_INET6, opts.servername, &addr) == 1);

    // Check both values before narrowing to int or size_t.
    if (fdarg < 0 || fdarg > INT_MAX ||
        (opts.bufcap > 0 && (uintmax_t)opts.bufcap > SIZE_MAX)) {
        lua_pushnil(L);
        errno = EINVAL;
        lua_errno_new(L, errno, "connect");
        return 2;
    }
    fd = (int)fdarg;

    // an embedded NUL would be silently truncated by every C string API
    // below (SNI, hostname verification, IP identity), turning
    // "a\0.evil" into "a"; reject it before any allocation
    if (opts.servername_len &&
        memchr(opts.servername, '\0', opts.servername_len)) {
        lua_pushnil(L);
        errno = EINVAL;
        lua_errno_new(L, errno, "connect.servername");
        return 2;
    }

    // discard stale errors from the thread-local queue so a failure below
    // reports only its own errors (read/write/handshake/shutdown do the
    // same)
    ERR_clear_error();

    ctx                         = lua_newuserdata(L, sizeof(tls_ctx_t));
    ctx->ssl                    = NULL;
    ctx->bio                    = NULL;
    ctx->client_session         = NULL;
    ctx->handshake_cb           = SSL_connect;
    ctx->parent                 = c;
    ctx->parent_ref             = LUA_NOREF;
    ctx->client_session_key_ref = LUA_NOREF;
    ctx->role                   = NET_TLS_ROLE_CLIENT;
    ctx->sni_done               = 0;
    lauxh_setmetatable(L, NET_TLS_CONTEXT_MT);
    ctx->parent_ref = lauxh_refat(L, 1);
    ctx->ssl        = SSL_new(c->ctx);

    if (!ctx->ssl) {
        errop  = "connect.SSL_new";
        errmsg = "failed to create SSL context";
        goto FAIL;
    }
    // name verification runs as part of certificate verification; it
    // cannot take effect without it
    if (opts.verify_name && !opts.verify_cert) {
        errop  = "connect.verify_name";
        errmsg = "verify_name requires certificate verification";
        goto FAIL;
    }

    // The caller asked for hostname verification but did not supply an
    // identity to verify against.  Refuse to proceed; silently
    // continuing would accept any CA-valid certificate on the peer side.
    if (opts.verify_name && opts.servername_len == 0) {
        errop  = "connect.servername";
        errmsg = "servername is required to verify the peer certificate "
                 "identity";
        goto FAIL;
    }

    if (opts.servername_len) {
        if (is_ip) {
            if (opts.verify_name) {
                // IP literal servername: pin the peer certificate identity
                // to the requested IP address so a CA-valid certificate
                // issued for a different endpoint is still rejected.
                X509_VERIFY_PARAM *param = SSL_get0_param(ctx->ssl);
                if (X509_VERIFY_PARAM_set1_ip_asc(param, opts.servername) !=
                    1) {
                    errop  = "connect.X509_VERIFY_PARAM_set1_ip_asc";
                    errmsg = "failed to set IP address for verification";
                    goto FAIL;
                }
            }
        } else if (SSL_set_tlsext_host_name(ctx->ssl, opts.servername) != 1) {
            // DNS servername: enable SNI and hostname verification.
            errop  = "connect.SSL_set_tlsext_host_name";
            errmsg = "failed to set server name indication (SNI)";
            goto FAIL;
        } else if (opts.verify_name) {
            // Match the DNS servername against the subjectAltName DNS
            // entries only (RFC 9525).  Before OpenSSL 4.1 the default
            // falls back to the subject CN when no DNS SAN is present;
            // disabling it explicitly keeps the result independent of
            // the OpenSSL version.
            X509_VERIFY_PARAM *param = SSL_get0_param(ctx->ssl);
            X509_VERIFY_PARAM_set_hostflags(
                param, X509_CHECK_FLAG_NEVER_CHECK_SUBJECT);
            if (X509_VERIFY_PARAM_set1_host(param, opts.servername, 0) != 1) {
                errop  = "connect.X509_VERIFY_PARAM_set1_host";
                errmsg = "failed to set hostname for verification";
                goto FAIL;
            }
        }
    }

    if (!opts.verify_cert) {
        // ignore server certificate error
        SSL_set_verify(ctx->ssl, SSL_VERIFY_NONE, NULL);
    } else if (!opts.verify_time) {
        // ignore server certificate expired error by callback
        SSL_set_verify(ctx->ssl, SSL_VERIFY_PEER, noverify_time_cb);
    } else {
        // verify server certificate
        SSL_set_verify(ctx->ssl, SSL_VERIFY_PEER, NULL);
    }

    // SSL never touches the fd directly; the ring-buffered memory
    // BIOs keep the ciphertext flow under the library's control
    // (fill/drain), which is what the non-blocking wrappers and any
    // future io_uring / IO-thread transport build on
    if (!(ctx->bio =
              tls_bio_new(L, fd, get_bio_bufcap(ctx->ssl, 0, opts.bufcap)))) {
        errop  = "connect.tls_bio_new";
        errmsg = "failed to create tls_bio for SSL context";
    } else if (tls_bio_setup(ctx->ssl, ctx->bio) != 0) {
        errop  = "connect.tls_bio_setup";
        errmsg = "failed to set up BIOs for SSL context";
    } else {
        // successfully set up BIOs; ready for handshake
        if (tls_cache_ssl_sess_enabled(c->sslctx) && opts.host_len &&
            opts.port_len) {
            push_session_key(L, &opts);
            ctx->client_session_key_ref = lauxh_ref(L);
            use_cached_session(L, ctx, c);
            SSL_set_app_data(ctx->ssl, ctx);
        }
        return 1;
    }

FAIL:
    cleanup_context(L, ctx);
    lua_pushnil(L);
    tls_push_error(L, errop, errmsg);
    return 2;
}

LUALIB_API int luaopen_net_tls_context(lua_State *L)
{
    struct luaL_Reg mmethod[] = {
        {"__gc",       gc_lua      },
        {"__tostring", tostring_lua},
        {NULL,         NULL        }
    };
    struct luaL_Reg method[] = {
        {"get_alpn",          get_alpn_lua         },
        {"get_version",       get_version_lua      },
        {"get_cipher",        get_cipher_lua       },
        {"get_peer_cert",     get_peer_cert_lua    },
        {"get_verify_result", get_verify_result_lua},
        {"get_bio",           get_bio_lua          },
        {"read",              read_lua             },
        {"write",             write_lua            },
        {"sendfile",          sendfile_lua         },
        {"close",             close_lua            },
        {"shutdown",          shutdown_lua         },
        {"handshake",         handshake_lua        },
        {NULL,                NULL                 }
    };

    luaL_newmetatable(L, NET_TLS_CONTEXT_MT);
    for (struct luaL_Reg *ptr = mmethod; ptr->name; ptr++) {
        lauxh_pushfn2tbl(L, ptr->name, ptr->func);
    }
    lua_newtable(L);
    for (struct luaL_Reg *ptr = method; ptr->name; ptr++) {
        lauxh_pushfn2tbl(L, ptr->name, ptr->func);
    }
    lua_setfield(L, -2, "__index");
    lua_pop(L, 1);

    lua_errno_loadlib(L);
    tls_init(L);
    tls_bio_init(L);
    net_gcctx_init(L, NET_TLS_CONTEXT_GC_MT);

    lua_createtable(L, 0, 5);
    lauxh_pushfn2tbl(L, "accept", accept_lua);
    lauxh_pushfn2tbl(L, "connect", connect_lua);
    lauxh_pushfn2tbl(L, "encrypted_length", encrypted_length_lua);
    /* keep constants for backward compatibility with lib/tls.lua */
    lauxh_pushint2tbl(L, "WANT_READ", SSL_ERROR_WANT_READ);
    lauxh_pushint2tbl(L, "WANT_WRITE", SSL_ERROR_WANT_WRITE);
    return 1;
}
