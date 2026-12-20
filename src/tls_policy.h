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

// The protocol and cipher policies accepted by the protocol and ciphers
// options of the TLS servers and clients, and how they are applied to an
// SSL_CTX; net.openssl applies them the same way to report their effect.

#ifndef net_tls_policy_h
#define net_tls_policy_h

#include <openssl/ssl.h>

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

#endif
