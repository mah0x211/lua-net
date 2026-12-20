# net.openssl

defined in the native [net.openssl](../src/openssl.c) module. It reports
information about the OpenSSL library that lua-net uses. OpenSSL reads its
configuration file before it answers, as it does for TLS clients and
servers, so the values reflect the configuration they use. None of the
functions changes that configuration.


## v = openssl.version()

return the version of the OpenSSL library loaded at run time. When OpenSSL
is a shared library, this can differ from the version lua-net was built
with.

**Returns**

- `v:table`: a table with the following fields:
  - `number:integer`: the version number returned by
    `OpenSSL_version_num(3)`, such as `0x30500000` for OpenSSL 3.5.0 or
    `0x1010117f` for OpenSSL 1.1.1w.
  - `text:string`: the version text, such as `OpenSSL 3.5.0 8 Apr 2025`.
  - `major:integer`, `minor:integer`, `patch:integer`: the parts of the
    version, such as `1`, `1` and `1` for OpenSSL 1.1.1w.
  - `letter:string?`: the patch letter of the 1.x series, such as `w` for
    OpenSSL 1.1.1w. OpenSSL 3 and later have no patch letter.

```lua
local openssl = require('net.openssl')
local v = openssl.version()
-- compare the parts to tell release series apart
if v.major >= 3 then
    assert(v.letter == nil)
end
print(v.text)
```


## paths = openssl.default_paths()

return the locations OpenSSL uses by default. TLS clients load the trusted
CA certificates from these locations in addition to `cafile` and `capath`.
They are paths, not files known to exist.

**Returns**

- `paths:table`: a table with the following fields:
  - `cert_file:string`: the default file of trusted CA certificates.
  - `cert_dir:string`: the default directory of trusted CA certificates.
  - `cert_file_env:string`: the name of the environment variable that
    replaces `cert_file`: `SSL_CERT_FILE`.
  - `cert_dir_env:string`: the name of the environment variable that
    replaces `cert_dir`: `SSL_CERT_DIR`.
  - `config_file:string?`: the configuration file OpenSSL reads by default,
    or the value of the `OPENSSL_CONF` environment variable when it is set.

```lua
local openssl = require('net.openssl')
local paths = openssl.default_paths()
-- the environment variable takes precedence over the built-in location
local cafile = os.getenv(paths.cert_file_env) or paths.cert_file
print('trusted CA certificates:', cafile)
```


## names = openssl.protocols()

return the names of the single protocol versions that the OpenSSL build
does not disable, from the oldest to the newest. The names are those of
the `tlscfg.protocol` option of the stream clients and servers, such as
[net.stream.inet.Client](net_stream_inet_client.md), that select one
version: `tlsv1.0`, `tlsv1.1`, `tlsv1.2`, and `tlsv1.3`.

**NOTE:** a listed version can still fail to negotiate: OpenSSL also applies
its security policy at run time, such as the security level, which rejects
TLS 1.0 and TLS 1.1 by default in OpenSSL 3.

**Returns**

- `names:string[]`: protocol version names.

```lua
local openssl = require('net.openssl')
local names = openssl.protocols()
local has_tls13 = false
for _, name in ipairs(names) do
    has_tls13 = has_tls13 or name == 'tlsv1.3'
end
print('TLS 1.3 available:', has_tls13)
```


## info = openssl.build_info()

return how the loaded OpenSSL library was built, as OpenSSL reports it.
This is the information that `openssl version -a` prints, without its
labels, and helps to report a problem.

**Returns**

- `info:table`: a table with the following fields:
  - `platform:string`: the configuration target, such as `linux-x86_64`.
  - `built_on:string`: when the library was built.
  - `compiler:string`: the compiler and the flags the library was built
    with.
  - `openssldir:string?`: the directory of the default configuration file
    and CA certificates.
  - `modulesdir:string?`: the directory providers are loaded from. `nil`
    before OpenSSL 3.0.

```lua
local openssl = require('net.openssl')
local info = openssl.build_info()
print(info.platform, info.openssldir)
```


## list, fips = openssl.providers()

return the providers activated in the default library context, such as the
ones that the configuration file activates, and whether the default
properties require FIPS implementations. TLS clients and servers use the
algorithms of these providers.

**Returns**

- `list:table[]?`: the providers, ordered by name, each a table with the
  following fields. `nil` before OpenSSL 3.0, which has no providers.
  - `name:string`: the name the provider was loaded with, such as `default`,
    `legacy`, or `fips`.
  - `version:string?`: the version of the provider.
  - `buildinfo:string?`: the build information of the provider.
  - `status:boolean?`: `true` while the provider is usable. A FIPS provider
    reports `false` after its self-tests fail.
- `fips:boolean?`: `true` when the default properties contain `fips=yes`.
  `nil` before OpenSSL 3.0.

```lua
local openssl = require('net.openssl')
local list = openssl.providers()
for _, prov in ipairs(list or {}) do
    print(prov.name, prov.version)
end
```


## names = openssl.sigalgs()

return the names of the TLS signature algorithms that the activated
providers implement, such as `ecdsa_secp256r1_sha256` or `ed25519`. A
certificate whose key uses an algorithm not listed cannot be used for TLS.

**Returns**

- `names:string[]?`: signature algorithm names. `nil` before OpenSSL 3.4,
  which cannot list them.

```lua
local openssl = require('net.openssl')
local names = openssl.sigalgs()
if names then
    print(table.concat(names, ' '))
end
```


## names = openssl.ciphers( policy [, protocol] )

return the names of the cipher suites that a TLS client offers when it is
created with the `ciphers` option `policy` and the `protocol` option
`protocol`, in the order of preference. These are what remain of the policy
after OpenSSL applies the protocol versions and its security level, so an
empty list means that no cipher suite can be negotiated with them.

**Parameters**

- `policy:string`: one of the policies that the `tlscfg.ciphers` option of
  [net.stream.inet.Client](net_stream_inet_client.md) accepts: `default`,
  `secure`, `legacy`, or `all`.
- `protocol:string?`: one of the values that the `tlscfg.protocol` option
  accepts. (default is `default`)

**Returns**

- `names:string[]`: cipher suite names, in OpenSSL's naming, such as
  `TLS_AES_256_GCM_SHA384` or `ECDHE-RSA-AES256-GCM-SHA384`.

```lua
local openssl = require('net.openssl')
-- the TLS 1.2 cipher suites of the secure policy
for _, name in ipairs(openssl.ciphers('secure', 'tlsv1.2')) do
    print(name)
end
```


## depth = openssl.default_verify_depth()

return the maximum depth of a certificate chain that OpenSSL accepts when
the `verify_depth` option is omitted: the number of intermediate CA
certificates between the peer certificate and the trust anchor.

**Returns**

- `depth:integer`: the default verification depth.

```lua
local openssl = require('net.openssl')
print('default verify depth:', openssl.default_verify_depth())
```
