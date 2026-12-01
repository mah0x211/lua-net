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
 */

#ifndef net_tls_h
#define net_tls_h

// depend
#include "lauxhlib.h"
#include "lua_error.h"
#include "msgbuf.h"
// lua
#include <lauxlib.h>
#include <lua.h>
// system
#include <limits.h>
#include <openssl/bio.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/x509_vfy.h>
#include <openssl/ssl.h>
#include <stddef.h>

#include "tls_bio.h"
#include "tls_cache.h"

typedef struct {
    SSL_CTX *ctx;
    tls_ssl_ctx_t *sslctx;
    int ref_ctx;
    int sni_callback_ref;
} tls_server_t;

#define NET_TLS_SERVER_MT "net.tls.server"

typedef struct {
    SSL_CTX *ctx;
    tls_ssl_ctx_t *sslctx;
    int ref_ctx;
} tls_client_t;

#define NET_TLS_CLIENT_MT "net.tls.client"

// Load the CRLs PEM into the SSL_CTX's certificate store.
// Returns 0 on success; on failure fills errop/errmsg.
static inline int tls_load_crls(SSL_CTX *ctx, const char *crls, size_t len,
                               const char **errop, const char **errmsg)
{
    X509_STORE *store        = SSL_CTX_get_cert_store(ctx);
    BIO *bio                = NULL;
    STACK_OF(X509_INFO) *inf = NULL;
    int ncrls               = 0;
    int rc                  = -1;

    // BIO_new_mem_buf takes int; refuse >INT_MAX to prevent truncation
    if (len > (size_t)INT_MAX) {
        *errop  = "BIO_new_mem_buf";
        *errmsg = "CRL PEM buffer exceeds INT_MAX";
        goto DONE;
    }
    bio = BIO_new_mem_buf((void *)crls, (int)len);
    if (!bio) {
        *errop  = "BIO_new_mem_buf";
        *errmsg = "failed to create BIO";
        goto DONE;
    }

    inf = PEM_X509_INFO_read_bio(bio, NULL, NULL, NULL);
    if (!inf) {
        *errop  = "PEM_X509_INFO_read_bio";
        *errmsg = "failed to read CRLs";
        goto DONE;
    }

    for (int i = 0; i < sk_X509_INFO_num(inf); i++) {
        X509_INFO *it = sk_X509_INFO_value(inf, i);
        if (!it->crl) {
            continue;
        } else if (X509_STORE_add_crl(store, it->crl) != 1) {
            *errop  = "X509_STORE_add_crl";
            *errmsg = "failed to add CRL";
            goto DONE;
        }
        ncrls++;
    }

    if (!ncrls) {
        *errop  = "PEM_X509_INFO_read_bio";
        *errmsg = "no CRL loaded";
        goto DONE;
    }

    if (X509_STORE_set_flags(store, X509_V_FLAG_CRL_CHECK |
                                        X509_V_FLAG_CRL_CHECK_ALL) != 1) {
        *errop  = "X509_STORE_set_flags";
        *errmsg = "failed to set CRL flags";
        goto DONE;
    }
    rc = 0;

DONE:
    if (inf) {
        sk_X509_INFO_pop_free(inf, X509_INFO_free);
    }
    if (bio) {
        BIO_free(bio);
    }
    return rc;
}

// Convert a Lua array of protocol name strings at stack index idx into the
// ALPN wire-format list: [len1][name1][len2][name2]... on the stack.
// The function returns the number of protocols found and replaces the original
// table with the wire-format string on the stack.
// Returns >0 if the table contains valid protocols.
// Returns 0 if the table is nil, empty or contains no valid protocols.
// Returns -1 and leaves an error message string for invalid elements, lengths
// exceeding 255/65535 bytes, or insufficient stack space. Callers read the
// message with lua_tostring(). A non-table input raises a type error, and Lua
// allocation failures can also raise an error.
static inline int tls_check_alpn_table(lua_State *L, int idx)
{
    int n         = 0;
    int nproto    = 0;
    size_t wtotal = 0;

    // check if the table is nil or empty
    if (lua_isnoneornil(L, idx)) {
        return 0;
    }
    luaL_checktype(L, idx, LUA_TTABLE);
    n = lauxh_rawlen(L, idx);
    if (n <= 0) {
        return 0;
    }

    // confirm stack size can be increased by n elements
    if (!lua_checkstack(L, n)) {
        lua_pushliteral(L, "too many alpn protocols, not enough stack space");
        return -1;
    }

    // first pass: compute total wire length
    for (int i = 1; i <= n; i++) {
        char wire[256]    = {0};
        size_t plen       = 0;
        const char *proto = NULL;

        // get the protocol string at index i
        lua_rawgeti(L, idx, i);
        // ensure it's a string
        if (lua_type(L, -1) != LUA_TSTRING) {
            lua_pop(L, 1);
            lua_pushfstring(L, "alpn protocol #%d must be a string", i);
            return -1;
        }

        // get the length of the protocol string
        proto = lua_tolstring(L, -1, &plen);
        if (plen > 255) {
            lua_pop(L, 1);
            lua_pushfstring(L, "alpn protocol #%d exceeds 255 bytes", i);
            return -1;
        } else if (plen == 0) {
            // ignore empty protocol strings
            lua_pop(L, 1);
            continue;
        }

        // RFC 7301 encodes the ProtocolNameList with a 2-byte length, so
        // the wire format must not exceed 65535 bytes in total.  This also
        // keeps the size_t-to-unsigned int cast at the
        // SSL_CTX_set_alpn_protos() call sites free of truncation.
        wtotal += plen + 1;
        if (wtotal > 0xffff) {
            lua_pop(L, 1);
            lua_pushliteral(
                L, "total length of alpn protocols exceeds 65535 bytes");
            return -1;
        }

        // alpn wire format: [len][name]
        wire[0] = (char)plen;
        memcpy(wire + 1, proto, plen);
        lua_pop(L, 1);
        lua_pushlstring(L, wire, plen + 1);

        nproto++;
        // keep the protocol length and name on the stack for building the wire
        // format later
    }

    // no valid protocols found
    if (nproto == 0) {
        return 0;
    }

    // concat the protocol lengths and names into the wire format, and replace
    // the original table with the wire-format string on the stack
    lua_concat(L, nproto);
    lua_replace(L, idx);
    return nproto;
}

typedef enum {
    NET_TLS_ROLE_CLIENT = 0,
    NET_TLS_ROLE_SERVER,
} tls_role_t;

typedef struct {
    SSL *ssl;
    tls_bio_t *bio;
    int (*handshake_cb)(SSL *);
    void *parent; // tls_server_t* / tls_client_t*; kept alive by parent_ref
    int parent_ref;
    tls_role_t role;
    int sni_done; // keep the server selected by the first ClientHello
    SSL_SESSION *client_session;
    int client_session_key_ref;
} tls_ctx_t;

#define NET_TLS_CONTEXT_MT "net.tls.context"

static inline void tls_init(lua_State *L)
{
#if OPENSSL_VERSION_NUMBER < 0x10100000L
    SSL_library_init();
    SSL_load_error_strings();
    OpenSSL_add_all_algorithms();
#else
    OPENSSL_init_ssl(
        OPENSSL_INIT_LOAD_SSL_STRINGS | OPENSSL_INIT_LOAD_CRYPTO_STRINGS, NULL);
#endif

    // initilize dependent modules
    lua_error_loadlib(L, 1);
}

// NOTE: the cleanup process should not be performed if the OpenSSL library
// has been initialized outside of this module, as it may not work properly.
// static inline void cleanup_openssl(void)
// {
// #if OPENSSL_VERSION_NUMBER < 0x10100000L
//     EVP_cleanup();
// #else
//     OPENSSL_cleanup();
// #endif
// }

typedef enum {
    NET_TLS_CIPHER_SUITE_DEFAULT = 0,
    NET_TLS_CIPHER_SUITE_SECURE,
    NET_TLS_CIPHER_SUITE_LEGACY,
    NET_TLS_CIPHER_SUITE_ALL,
} tls_cipher_suite_t;

static const char *const TLS_CIPHER_SUITES[] = {
    "default", // HIGH:!aNULL
    "secure",  // ECDHE+AESGCM:ECDHE+CHACHA20:!aNULL:!SHA1:!kRSA
    "legacy",  // HIGH:MEDIUM:!aNULL
    "all",     // ALL:!aNULL:!eNULL
    NULL,
};

static inline int tls_set_cipher_suite(SSL_CTX *ctx, tls_cipher_suite_t suite)
{
    const char *ciphers = NULL;

    switch (suite) {
    default:
    case NET_TLS_CIPHER_SUITE_DEFAULT:
        ciphers = "HIGH:!aNULL";
        break;

    case NET_TLS_CIPHER_SUITE_SECURE:
        // TLSRef intermediate profile: forward-secret ECDHE key exchange
        // with AEAD encryption only; TLS 1.3 suites are configured
        // separately below and are AEAD by design
        ciphers = "ECDHE+AESGCM:ECDHE+CHACHA20:!aNULL:!SHA1:!kRSA";
        break;

    case NET_TLS_CIPHER_SUITE_LEGACY:
        ciphers = "HIGH:MEDIUM:!aNULL";
        break;

    case NET_TLS_CIPHER_SUITE_ALL:
        ciphers = "ALL:!aNULL:!eNULL";
        break;
    }

    if (SSL_CTX_set_cipher_list(ctx, ciphers) != 1) {
        return 0;
    }

#if OPENSSL_VERSION_NUMBER >= 0x10101000L
    // TLS 1.3 ciphersuites are configured separately from the cipher list
    // for TLS 1.2 and below; set them explicitly so that the cipher policy
    // does not depend on the OpenSSL defaults. All TLS 1.3 ciphersuites are
    // AEAD with equivalent strength, so every policy shares this list.
    return SSL_CTX_set_ciphersuites(
        ctx, "TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:"
             "TLS_AES_128_GCM_SHA256");
#else
    return 1;
#endif
}

typedef enum {
    NET_TLS_PROTO_DEFAULT = 0,
    NET_TLS_PROTO_TLSv1,
    NET_TLS_PROTO_TLSv1_0,
    NET_TLS_PROTO_TLSv1_1,
    NET_TLS_PROTO_TLSv1_2,
    NET_TLS_PROTO_TLSv1_3,
} tls_protocol_t;

static const char *const TLS_PROTOCOLS[] = {
    "default", // TLSv1.2 and TLSv1.3
    "tlsv1",   // TLSv1.0, TLSv1.1, TLSv1.2 and TLSv1.3
    "tlsv1.0", // TLSv1.0
    "tlsv1.1", // TLSv1.1
    "tlsv1.2", // TLSv1.2
    "tlsv1.3", // TLSv1.3
    NULL,
};

static inline void tls_get_protocol_vers(tls_protocol_t protocol, int *minv,
                                         int *maxv)
{
    int min_version = 0;
    int max_version = 0;

    switch (protocol) {
    default:
    case NET_TLS_PROTO_DEFAULT:
        min_version = TLS1_2_VERSION;
        break;

    case NET_TLS_PROTO_TLSv1:
        min_version = TLS1_VERSION;
        break;

    case NET_TLS_PROTO_TLSv1_0:
        min_version = TLS1_VERSION;
        max_version = TLS1_VERSION;
        break;

    case NET_TLS_PROTO_TLSv1_1:
        min_version = TLS1_1_VERSION;
        max_version = TLS1_1_VERSION;
        break;

    case NET_TLS_PROTO_TLSv1_2:
        min_version = TLS1_2_VERSION;
        max_version = TLS1_2_VERSION;
        break;

    case NET_TLS_PROTO_TLSv1_3:
        min_version = TLS1_3_VERSION;
        max_version = TLS1_3_VERSION;
        break;
    }

    if (minv) {
        *minv = min_version;
    }
    if (maxv) {
        *maxv = max_version;
    }
}

static inline int tls_set_protocol_vers(SSL_CTX *ctx, tls_protocol_t protocol)
{
    int minv = 0;
    int maxv = 0;

    tls_get_protocol_vers(protocol, &minv, &maxv);

    return SSL_CTX_set_min_proto_version(ctx, minv) == 1 &&
           (maxv <= 0 || SSL_CTX_set_max_proto_version(ctx, maxv) == 1);
}

#define TLS_RECORD_HEADER_LENGTH  5
#define TLS_MAX_PLAIN_LENGTH      (16 * 1024)
#define TLS_COMPRESSED_OVERHEAD   1024
#define TLS_MAX_PADDING_LENGTH    256
#define TLS_LEGACY_MAX_MAC_LENGTH 20
#define TLS12_MAX_MAC_LENGTH      64
#define TLS_EXPLICIT_IV_LENGTH    16
#define TLS13_MAX_OVERHEAD        256

static inline size_t tls_get_encrypted_length(int version)
{
    switch (version) {
    case TLS1_VERSION:
        return TLS_RECORD_HEADER_LENGTH + TLS_MAX_PLAIN_LENGTH +
               TLS_COMPRESSED_OVERHEAD + TLS_LEGACY_MAX_MAC_LENGTH +
               TLS_MAX_PADDING_LENGTH;

    case TLS1_1_VERSION:
        return TLS_RECORD_HEADER_LENGTH + TLS_MAX_PLAIN_LENGTH +
               TLS_COMPRESSED_OVERHEAD + TLS_EXPLICIT_IV_LENGTH +
               TLS_LEGACY_MAX_MAC_LENGTH + TLS_MAX_PADDING_LENGTH;

    case TLS1_3_VERSION:
        /* overhead = AEAD tag (16) + inner type (1) + padding (up to 239)
         */
        return TLS_RECORD_HEADER_LENGTH + TLS_MAX_PLAIN_LENGTH +
               TLS13_MAX_OVERHEAD;

    case TLS1_2_VERSION:
    default:
        return TLS_RECORD_HEADER_LENGTH + TLS_MAX_PLAIN_LENGTH +
               TLS_COMPRESSED_OVERHEAD + TLS_EXPLICIT_IV_LENGTH +
               TLS12_MAX_MAC_LENGTH + TLS_MAX_PADDING_LENGTH;
    }
}

static inline void tls_push_error(lua_State *L, const char *default_errop,
                                  const char *default_errmsg)
{
    const int top = lua_gettop(L);
    int msgidx    = top;
    // OpenSSL's default error string buffer is shared across threads.
    char error_text[256];

#if OPENSSL_VERSION_NUMBER >= 0x30000000L
    unsigned long err = ERR_peek_error();

    // push error messages in reverse order
    while (err) {
        const char *errop = NULL;
        const char *data  = NULL;
        int flags         = 0;
        err = ERR_get_error_all(NULL, NULL, &errop, &data, &flags);
        const char *detail = (flags & ERR_TXT_STRING) ? data : "";
        // Copy queue-owned text before a Lua allocation can run finalizers.
        ERR_error_string_n(err, error_text, sizeof(error_text));
        NET_MSGBUF(op, 64, "%.63s", errop ? errop : "unknown");
        NET_MSGBUF(errmsg, 1024, "%.255s%s%.765s", error_text,
                   *detail ? ": " : "", detail);
        luaL_checkstack(L, 3, errmsg);
        lua_pushstring(L, errmsg);
        lua_pushstring(L, op);
        lua_error_new_message(L, ++msgidx);
        lua_insert(L, top + 1);
        err = ERR_peek_error();
    }

#else
    unsigned long err = ERR_peek_error();

    // push error messages in reverse order
    while (err) {
        const char *data   = NULL;
        int flags          = 0;
        err                = ERR_get_error_line_data(NULL, NULL, &data, &flags);
        const char *errop  = ERR_func_error_string(err);
        const char *detail = (flags & ERR_TXT_STRING) ? data : "";
        // Copy queue-owned text before a Lua allocation can run finalizers.
        ERR_error_string_n(err, error_text, sizeof(error_text));
        NET_MSGBUF(op, 64, "%.63s", errop ? errop : "unknown");
        NET_MSGBUF(errmsg, 1024, "%.255s%s%.765s", error_text,
                   *detail ? ": " : "", detail);
        luaL_checkstack(L, 3, errmsg);
        lua_pushstring(L, errmsg);
        lua_pushstring(L, op);
        lua_error_new_message(L, ++msgidx);
        lua_insert(L, top + 1);
        err = ERR_peek_error();
    }

#endif

    if (msgidx == top) {
        // push default error
        lua_pushstring(L, default_errmsg);
        lua_pushstring(L, default_errop);
        lua_error_new_message(L, top + 1);
        lua_error_new(L, top + 1);
        return;
    }

    // create an error that wraps all error messages
    lua_error_new(L, msgidx--);
    while (msgidx > top) {
        lua_error_new(L, msgidx--);
    }
}

#endif
