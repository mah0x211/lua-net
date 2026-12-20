/*
 * Copyright (C) 2026 Masatoshi Fukunaga
 *
 * Permission is hereby granted, free of charge, to any person obtaining a copy
 * of this software and associated documentation files (the "Software"), to
 * deal in the Software without restriction, including without limitation the
 * rights to use, copy, modify, merge, publish, distribute, sublicense, and/or
 * sell copies of the Software, and to permit persons to whom the Software is
 * furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 * FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
 * AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 * LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 * FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
 * IN THE SOFTWARE.
 */

#include "pcall.h"
#include "tls_policy.h"
#include <lauxhlib.h>
#include <openssl/conf.h>
#include <openssl/crypto.h>
#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>
#include <openssl/x509_vfy.h>
#include <string.h>
#if OPENSSL_VERSION_NUMBER >= 0x30000000L
# include <openssl/core_names.h>
# include <openssl/evp.h>
# include <openssl/provider.h>
#endif

/**
 * openssl.version() -> table
 *
 * Returns the version of the OpenSSL library loaded at run time, which can
 * differ from the headers this module was built with when OpenSSL is a
 * shared library.  The parts are decoded from the version number, whose
 * layout is 0xMNN00PP0 from OpenSSL 3 on and 0xMNNFFPPS before, where PP
 * counts the patch letters of the 1.x series.
 */
static int version_lua(lua_State *L)
{
    unsigned long num   = OpenSSL_version_num();
    unsigned long major = (num >> 28) & 0xf;

    lua_createtable(L, 0, 6);
    lauxh_pushint2tbl(L, "number", (lua_Integer)num);
    lauxh_pushstr2tbl(L, "text", OpenSSL_version(OPENSSL_VERSION));
    lauxh_pushint2tbl(L, "major", (lua_Integer)major);
    lauxh_pushint2tbl(L, "minor", (lua_Integer)((num >> 20) & 0xff));
    if (major >= 3) {
        lauxh_pushint2tbl(L, "patch", (lua_Integer)((num >> 4) & 0xff));
    } else {
        unsigned long letter = (num >> 4) & 0xff;

        lauxh_pushint2tbl(L, "patch", (lua_Integer)((num >> 12) & 0xff));
        if (letter > 0 && letter <= 26) {
            char c = (char)('a' + letter - 1);
            lua_pushlstring(L, &c, 1);
            lua_setfield(L, -2, "letter");
        }
    }
    return 1;
}

/**
 * openssl.default_paths() -> table
 *
 * Returns where OpenSSL looks for trusted CA certificates and its
 * configuration file by default, and the names of the environment variables
 * that override the CA locations.  These are paths, not files known to
 * exist.
 */
static int default_paths_lua(lua_State *L)
{
    char *conf = NULL;

    lua_createtable(L, 0, 5);
    lauxh_pushstr2tbl(L, "cert_file", X509_get_default_cert_file());
    lauxh_pushstr2tbl(L, "cert_dir", X509_get_default_cert_dir());
    lauxh_pushstr2tbl(L, "cert_file_env", X509_get_default_cert_file_env());
    lauxh_pushstr2tbl(L, "cert_dir_env", X509_get_default_cert_dir_env());
    // the path honors OPENSSL_CONF; the file is not opened
    conf = CONF_get1_default_config_file();
    if (conf) {
        lua_pushstring(L, conf);
        OPENSSL_free(conf);
        lua_setfield(L, -2, "config_file");
    }
    return 1;
}

/**
 * openssl.protocols() -> string[]
 *
 * Returns the names of the single protocol versions accepted by the
 * protocol option of net.tls.server and net.tls.client that the OpenSSL
 * build does not disable, from the oldest to the newest.
 */
static int protocols_lua(lua_State *L)
{
    int n = 0;

    lua_createtable(L, 4, 0);
#ifndef OPENSSL_NO_TLS1
    lauxh_pushstr2arr(L, ++n, "tlsv1.0");
#endif
#ifndef OPENSSL_NO_TLS1_1
    lauxh_pushstr2arr(L, ++n, "tlsv1.1");
#endif
#ifndef OPENSSL_NO_TLS1_2
    lauxh_pushstr2arr(L, ++n, "tlsv1.2");
#endif
#ifndef OPENSSL_NO_TLS1_3
    lauxh_pushstr2arr(L, ++n, "tlsv1.3");
#endif
    return 1;
}

/**
 * skip_label returns the part of s after label, or s when s does not start
 * with label.
 */
static const char *skip_label(const char *s, const char *label)
{
    size_t len = strlen(label);
    return strncmp(s, label, len) == 0 ? s + len : s;
}

#if OPENSSL_VERSION_NUMBER < 0x30000000L
/**
 * push_unquoted pushes s without the double quotes around it.
 */
static void push_unquoted(lua_State *L, const char *s)
{
    size_t len = strlen(s);

    if (len >= 2 && s[0] == '"' && s[len - 1] == '"') {
        lua_pushlstring(L, s + 1, len - 2);
    } else {
        lua_pushlstring(L, s, len);
    }
}
#endif

/**
 * openssl.build_info() -> table
 *
 * Returns how the loaded OpenSSL library was built, as OpenSSL reports it,
 * without the labels that OpenSSL_version() puts before each value.
 */
static int build_info_lua(lua_State *L)
{
    lua_createtable(L, 0, 5);
    lauxh_pushstr2tbl(
        L, "platform",
        skip_label(OpenSSL_version(OPENSSL_PLATFORM), "platform: "));
    lauxh_pushstr2tbl(
        L, "built_on",
        skip_label(OpenSSL_version(OPENSSL_BUILT_ON), "built on: "));
    lauxh_pushstr2tbl(
        L, "compiler",
        skip_label(OpenSSL_version(OPENSSL_CFLAGS), "compiler: "));
#if OPENSSL_VERSION_NUMBER >= 0x30000000L
    {
        const char *dir = OPENSSL_info(OPENSSL_INFO_CONFIG_DIR);
        if (dir) {
            lauxh_pushstr2tbl(L, "openssldir", dir);
        }
        dir = OPENSSL_info(OPENSSL_INFO_MODULES_DIR);
        if (dir) {
            lauxh_pushstr2tbl(L, "modulesdir", dir);
        }
    }
#else
    push_unquoted(L, skip_label(OpenSSL_version(OPENSSL_DIR), "OPENSSLDIR: "));
    lua_setfield(L, -2, "openssldir");
#endif
    return 1;
}

#if OPENSSL_VERSION_NUMBER >= 0x30000000L

typedef struct {
    int ref;
    int n;
    int status;
    OSSL_PROVIDER *prov;
} providers_ctx_t;

static int push_provider_lua(lua_State *L)
{
    providers_ctx_t *ctx  = lua_touserdata(L, 1);
    const char *version   = NULL;
    const char *buildinfo = NULL;
    int status            = -1;
    OSSL_PARAM params[]   = {
        OSSL_PARAM_construct_utf8_ptr(OSSL_PROV_PARAM_VERSION,
                                      (char **)&version, 0),
        OSSL_PARAM_construct_utf8_ptr(OSSL_PROV_PARAM_BUILDINFO,
                                      (char **)&buildinfo, 0),
        OSSL_PARAM_construct_int(OSSL_PROV_PARAM_STATUS, &status),
        OSSL_PARAM_construct_end(),
    };

    // a provider leaves the parameters it does not report untouched
    OSSL_PROVIDER_get_params(ctx->prov, params);
    lua_rawgeti(L, LUA_REGISTRYINDEX, ctx->ref);
    lua_createtable(L, 0, 4);
    lauxh_pushstr2tbl(L, "name", OSSL_PROVIDER_get0_name(ctx->prov));
    if (version) {
        lauxh_pushstr2tbl(L, "version", version);
    }
    if (buildinfo) {
        lauxh_pushstr2tbl(L, "buildinfo", buildinfo);
    }
    if (status != -1) {
        lauxh_pushbool2tbl(L, "status", status == 1);
    }
    lua_rawseti(L, -2, ++ctx->n);
    return 0;
}

static int push_provider(OSSL_PROVIDER *prov, void *arg)
{
    void **args          = arg;
    lua_State *L         = args[0];
    providers_ctx_t *ctx = args[1];

    // a Lua error must not unwind the OpenSSL frames of the iteration
    ctx->prov   = prov;
    ctx->status = net_pcall(L, push_provider_lua, ctx);
    return ctx->status == LUA_OK;
}

#endif

/**
 * openssl.providers() -> table[]?, boolean?
 *
 * Returns the providers that are activated in the default library context,
 * and whether the default properties require FIPS implementations.  Both are
 * nil before OpenSSL 3.0, which has no providers.
 */
static int providers_lua(lua_State *L)
{
#if OPENSSL_VERSION_NUMBER >= 0x30000000L
    providers_ctx_t ctx = {
        .ref    = LUA_NOREF,
        .status = LUA_OK,
    };
    void *args[] = {L, &ctx};

    lua_newtable(L);
    ctx.ref = luaL_ref(L, LUA_REGISTRYINDEX);
    OSSL_PROVIDER_do_all(NULL, push_provider, args);
    if (ctx.status != LUA_OK) {
        luaL_unref(L, LUA_REGISTRYINDEX, ctx.ref);
        return lua_error(L);
    }
    lua_rawgeti(L, LUA_REGISTRYINDEX, ctx.ref);
    luaL_unref(L, LUA_REGISTRYINDEX, ctx.ref);
    lua_pushboolean(L, EVP_default_properties_is_fips_enabled(NULL));
    return 2;
#else
    lua_pushnil(L);
    lua_pushnil(L);
    return 2;
#endif
}

/**
 * push_names_lua pushes an array of the names in the colon-separated list.
 */
static int push_names_lua(lua_State *L)
{
    const char *list = lua_touserdata(L, 1);
    int n            = 0;

    lua_newtable(L);
    while (*list) {
        const char *sep = strchr(list, ':');
        size_t len      = sep ? (size_t)(sep - list) : strlen(list);

        lua_pushlstring(L, list, len);
        lua_rawseti(L, -2, ++n);
        list += len + (sep != NULL);
    }
    return 1;
}

/**
 * openssl.sigalgs() -> string[]?
 *
 * Returns the names of the TLS signature algorithms that the loaded
 * providers implement, or nil before OpenSSL 3.4, which cannot list them.
 */
static int sigalgs_lua(lua_State *L)
{
#if OPENSSL_VERSION_NUMBER >= 0x30400000L
    char *list = SSL_get1_builtin_sigalgs(NULL);
    int status = 0;

    if (!list) {
        ERR_clear_error();
        return luaL_error(L, "failed to list the signature algorithms");
    }
    status = net_pcall_ex(L, push_names_lua, list, 1);
    OPENSSL_free(list);
    if (status != LUA_OK) {
        return lua_error(L);
    }
    return 1;
#else
    lua_pushnil(L);
    return 1;
#endif
}

static int push_ciphers_lua(lua_State *L)
{
    STACK_OF(SSL_CIPHER) *ciphers = lua_touserdata(L, 1);
    int n                         = sk_SSL_CIPHER_num(ciphers);

    lua_createtable(L, n > 0 ? n : 0, 0);
    for (int i = 0; i < n; i++) {
        const SSL_CIPHER *c = sk_SSL_CIPHER_value(ciphers, i);
        lauxh_pushstr2arr(L, i + 1, SSL_CIPHER_get_name(c));
    }
    return 1;
}

/**
 * openssl.ciphers(policy [, protocol]) -> string[]
 *
 * Returns the names of the cipher suites that a TLS client created with the
 * given ciphers and protocol options offers, in the order of preference.
 * They are what remains of the policy after the protocol versions and the
 * security level of OpenSSL are applied.
 */
static int ciphers_lua(lua_State *L)
{
    tls_cipher_suite_t policy = luaL_checkoption(L, 1, NULL, TLS_CIPHER_SUITES);
    tls_protocol_t protocol = luaL_checkoption(L, 2, "default", TLS_PROTOCOLS);
    SSL_CTX *ctx            = SSL_CTX_new(TLS_client_method());
    SSL *ssl                = NULL;
    STACK_OF(SSL_CIPHER) *ciphers = NULL;
    int status                    = 0;

    // the same steps as a client applies the options to its SSL_CTX
    if (!ctx || !tls_set_protocol_vers(ctx, protocol) ||
        !tls_set_cipher_suite(ctx, policy) || !(ssl = SSL_new(ctx))) {
        SSL_CTX_free(ctx);
        ERR_clear_error();
        return luaL_error(L, "failed to apply the cipher policy");
    }
    // NULL when no cipher suite remains
    ciphers = SSL_get1_supported_ciphers(ssl);
    status  = net_pcall_ex(L, push_ciphers_lua, ciphers, 1);
    sk_SSL_CIPHER_free(ciphers);
    SSL_free(ssl);
    SSL_CTX_free(ctx);
    if (status != LUA_OK) {
        return lua_error(L);
    }
    return 1;
}

/**
 * openssl.default_verify_depth() -> integer
 *
 * Returns the maximum depth of a certificate chain that OpenSSL accepts when
 * the verify_depth option is omitted.  Verification inherits it from the
 * "default" parameters when the SSL_CTX sets no depth.
 */
static int default_verify_depth_lua(lua_State *L)
{
    const X509_VERIFY_PARAM *param = X509_VERIFY_PARAM_lookup("default");

    lua_pushinteger(L, (lua_Integer)X509_VERIFY_PARAM_get_depth(param));
    return 1;
}

LUALIB_API int luaopen_net_openssl(lua_State *L)
{
    lua_createtable(L, 0, 8);
    lauxh_pushfn2tbl(L, "version", version_lua);
    lauxh_pushfn2tbl(L, "default_paths", default_paths_lua);
    lauxh_pushfn2tbl(L, "protocols", protocols_lua);
    lauxh_pushfn2tbl(L, "build_info", build_info_lua);
    lauxh_pushfn2tbl(L, "providers", providers_lua);
    lauxh_pushfn2tbl(L, "sigalgs", sigalgs_lua);
    lauxh_pushfn2tbl(L, "ciphers", ciphers_lua);
    lauxh_pushfn2tbl(L, "default_verify_depth", default_verify_depth_lua);
    return 1;
}
