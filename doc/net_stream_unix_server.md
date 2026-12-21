# net.stream.unix.Server

defined in [net.stream.unix](../lib/stream/unix.lua) module and inherits from the [net.stream.Server](net_stream_server.md) class.


## sock, err, ai = unix.server.new( pathname [, tlscfg] )

create an instance of `net.stream.unix.Server`.  
if the `tlscfg` option is specified, it returns [net.tls.stream.unix.Server](net_tls_stream_unix_server.md) for TLS communication.

**Parameters**

- `pathname:string`: pathname of unix domain socket. on Linux, a name starting with a NUL byte is an abstract socket name; see [net.addrinfo](addrinfo.md#ai-err--addrinfounix-pathname--opts-).
- `tlscfg:table?`: table that contains the following fields;
    - `cert:string`: certificate file path. To serve the full certificate chain, use a PEM file containing the leaf certificate followed by intermediate CA certificates (e.g. a `fullchain.pem`).
    - `key:string`: private key file path.
    - `protocol:string?`: protocol version that is one of the following strings (default is `default`);
        - `default`: default protocol version. (`TLSv1.2` and `TLSv1.3`)
        - `tlsv1`: TLS version 1.0, 1.1, 1.2 and 1.3
        - `tlsv1.0`: TLS version 1.0
        - `tlsv1.1`: TLS version 1.1
        - `tlsv1.2`: TLS version 1.2
        - `tlsv1.3`: TLS version 1.3
    - `ciphers:string?`: cipher list that is one of the following strings (default is `default`);
        - `default`: default cipher list. (`HIGH:!aNULL`)
        - `secure`: forward-secret ECDHE with AEAD encryption. (`ECDHE+AESGCM:ECDHE+CHACHA20:!aNULL:!SHA1:!kRSA`)
        - `legacy`: legacy cipher list. (`HIGH:MEDIUM:!aNULL`)
        - `all`: all cipher list. (`ALL:!aNULL:!eNULL`)
        - TLS 1.3 ciphersuites are also restricted to `TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256` regardless of the above policies. (requires OpenSSL 1.1.1 or later)
        - `ciphers()` of [net.openssl](net_openssl.md) returns the cipher suites that a policy enables with a `protocol` value.
    - `alpn:table?`: array of protocol name strings for ALPN (Application-Layer Protocol Negotiation). a name longer than 255 bytes raises an error, as does a list whose encoding (each name preceded by a length byte) exceeds 65535 bytes; empty names are skipped. (default is `nil`)
    - `cache:net.tls.cache?`: opaque cache created by `require('net.tls.cache')({ ... })`. the server `SSL_CTX` is not cached when omitted. (default is `nil`)
    - `session_timeout:integer?`: stateless session-ticket lifetime in seconds. non-positive values disable tickets for TLS 1.2 and TLS 1.3. (default is `300`)
    - `prefer_client_ciphers:boolean?`: prefer client cipher suites over server cipher suites. (default is `false`)
    - `verify_mode:string?`: client-certificate verification mode: `none`, `request`, or `require`. (default is `none`)
    - `verify_depth:integer?`: maximum depth of the client certificate chain accepted during verification. a negative value or a value above `INT_MAX` raises an error. (default is the OpenSSL default that [net.openssl](net_openssl.md) `default_verify_depth()` returns)
    - `cafile:string?`: path to a PEM file containing trusted CA certificates used to verify client certificates. (default is `nil`)
    - `capath:string?`: path to a directory containing CA certificates in OpenSSL hashed format. (default is `nil`)
    - `crls:string?`: PEM-encoded certificate revocation lists used to check client certificate chains when `verify_mode` is `request` or `require`. When specified, this string must contain at least one CRL, otherwise server creation fails even if CRLs are available through `cafile` or `capath`. A CRL with no revoked certificate entries is accepted. When omitted, CRL checking is not enabled. This option does not change `verify_mode`. (default is `nil`)
    - `sni_callback:function?`: callback receiving the requested hostname before session resumption and returning a [net.tls.server](net_tls_server.md) userdata. `nil` continues with the default server; an error aborts the handshake. capture additional state with a Lua closure. (default is `nil`)
    - `bufcap:integer?`: capacity in bytes of the memory-BIO ring buffers. a value of `0` or below `net.tls.context.encrypted_length(protocol)` falls back to that minimum safe size. when `sni_callback` is set, the minimum is `net.tls.context.encrypted_length('tlsv1')`, the largest for any protocol, because the callback may select a server that allows another protocol after the buffers have been allocated. (default is `0`)
    
The caller must obtain and update CRLs for all issuers required to verify the
client certificate chain. Pass updated PEM data when creating a server;
different `crls` contents use separate cached TLS contexts.

**Returns**

- `sock`: instance of `net.stream.unix.Server` or `net.tls.stream.unix.Server`.
- `err:error`: error object.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md).

**NOTE:** binding to a filesystem pathname creates a socket file. the file
is not removed when the server is closed or garbage-collected, and binding
fails while it exists; remove it yourself (for example with `os.remove`)
when it is no longer needed. Linux abstract names do not create a file.


**e.g.**

To require a client certificate and check it against CRLs:

```lua
local unix = require('net.stream.unix')
local file = assert(io.open('ca.crl', 'r'))
local crls = file:read('*a')
file:close()
local sock = assert(unix.server.new('service.sock', {
    cert = 'server.crt',
    key = 'server.key',
    verify_mode = 'require',
    cafile = 'ca.crt',
    crls = crls,
}))
sock:close()
os.remove('service.sock')
```

```lua
local unix = require('net.stream.unix')
local sock, err = unix.server.new('example.sock')
assert(sock, err)
assert(sock:listen())
sock:close()
-- the socket file is not removed by close
os.remove('example.sock')
```

```lua
local unix = require('net.stream.unix')
local sock, err = unix.server.new('example.sock', {
    cert = 'server.crt',
    key = 'server.key',
})
assert(sock, err)
sock:close()
os.remove('example.sock')
```
