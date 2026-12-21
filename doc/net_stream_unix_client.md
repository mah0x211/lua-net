# net.stream.unix.Client

defined in [net.stream.unix](../lib/stream/unix.lua) module and inherits from the [net.stream.unix.Socket](net_stream_unix_socket.md) class.


## sock, err, timeout, ai = unix.client.new( pathname [, opts] )

initiates a new connection and returns an instance of `net.stream.unix.Client`.  
if the `tlscfg` option is specified, it returns [net.tls.stream.unix.Client](net_tls_stream_unix_client.md) for TLS communication.

**Parameters**

- `pathname:string`: pathname of unix domain socket. on Linux, a name starting with a NUL byte is an abstract socket name; see [net.addrinfo](addrinfo.md#ai-err--addrinfounix-pathname--opts-).
- `opts:table`
    - `deadline:number?`: timeout in seconds to wait for the connection when it cannot complete immediately. it is passed to `gpoll.wait_writable`; when omitted, the wait has no timeout under the default gpoll provider. the TLS handshake is not included. (default is `nil`)
    - `servername:string?`: server name used for the SNI extension and the certificate identity verification. a numeric IP literal disables SNI and switches the verification to IP identity matching. the UNIX socket path says nothing about the network identity of the server, so no name is derived from it: enabling verification requires either this option or `verify_name = false` in `tlscfg`. (default is `nil`)
    - `tlscfg:table?`: table that contains the following fields;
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
        - `alpn:table?`: array of protocol name strings for ALPN (Application-Layer Protocol Negotiation). a name longer than 255 bytes raises an error, as does a list whose encoding (each name preceded by a length byte) exceeds 65535 bytes; empty names are skipped. the ClientHello must carry its other extensions within the same 65535-byte limit, so a list close to that size fails the handshake. (default is `nil`)
        - `cache:net.tls.cache?`: opaque cache created by `require('net.tls.cache')({ ... })`. `ctx_capacity` controls `SSL_CTX` caching; AF_UNIX clients do not provide a destination key, so session caching is disabled. (default is `nil`)
        - `cert:string?`: PEM certificate chain file presented when the server requests a client certificate. The client certificate comes first, followed by intermediate CA certificates. Specify together with `key`, or omit both. (default is `nil`)
        - `key:string?`: PEM private key file matching `cert`. (default is `nil`)
        - `cafile:string?`: path to a PEM file containing trusted CA certificates used to verify the server certificate. loaded in addition to the default system verify paths. both `cafile` and `capath` may be omitted to use only the system defaults. (default is `nil`)
        - `capath:string?`: path to a directory containing CA certificates in the hashed format produced by `openssl rehash`. loaded in addition to the default system verify paths. (default is `nil`)
        - `crls:string?`: PEM-encoded certificate revocation lists used to check the server certificate chain. When specified, this string must contain at least one CRL, otherwise client creation fails even if CRLs are available through `cafile` or `capath`. A valid CRL with no revoked certificate entries is accepted. CRLs must be obtained and updated by the caller. When omitted, CRL checking is not enabled. (default is `nil`)
        - `verify_depth:integer?`: maximum depth of the server certificate chain accepted during verification. a negative value or a value above `INT_MAX` raises an error. (default is the OpenSSL default that [net.openssl](net_openssl.md) `default_verify_depth()` returns)
        - `verify_name:boolean?`: verify that the subjectAltName of the server certificate matches `servername`; the subject CN is not consulted. See [Server certificate identity](net_tls.md#server-certificate-identity). (default is `true`)
        - `verify_time:boolean?`: verify the server certificate expiration time. (default is `true`)
        - `verify_cert:boolean?`: verify the server certificate. (default is `true`)
        - `bufcap:integer?`: capacity in bytes of the memory-BIO ring buffers. a value of `0` or below `net.tls.context.encrypted_length(protocol)` falls back to that minimum safe size. (default is `0`)

When a TLS context cache is used, `cert` and `key` are identified by their
file paths. Clear the cache with `cache:clear()` after replacing these files
to ensure subsequent clients load the new credentials.

**Returns**

- `sock`: instance of `net.stream.unix.Client` or `net.tls.stream.unix.Client`.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md).

**e.g.**

```lua
local unix = require('net.stream.unix')
-- a local server to connect to
local server = assert(unix.server.new('example.sock'))
assert(server:listen())

local sock, err, timeout = unix.client.new('example.sock')
assert(sock, err or (timeout and 'timed out'))
sock:close()
server:close()
-- the socket file stays after close
os.remove('example.sock')
```

To present a client certificate while verifying the server certificate:

```lua
local unix = require('net.stream.unix')
local server = assert(unix.server.new('service.sock'))
assert(server:listen())

-- the socket path says nothing about the server identity, so the name to
-- verify is given with servername
local sock = assert(unix.client.new('service.sock', {
    servername = 'localhost',
    tlscfg = {
        cert = 'client.crt',
        key = 'client.key',
        cafile = 'ca.crt',
    },
}))
sock:close()
server:close()
os.remove('service.sock')
```

```lua
local unix = require('net.stream.unix')
local server = assert(unix.server.new('example.sock'))
assert(server:listen())

local sock, err, timeout = unix.client.new('example.sock', {
    tlscfg = {
        verify_cert = false,
        verify_name = false,
    },
})
assert(sock, err or (timeout and 'timed out'))
sock:close()
server:close()
os.remove('example.sock')
```
