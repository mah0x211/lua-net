# net.addrinfo

defined in the native [net.addrinfo](../src/addrinfo.c) module.  Each
constructor returns a `net.addrinfo` userdata that wraps `struct
addrinfo` (family + socktype + protocol + sockaddr) and can be passed
to `sock:bind(ai)` / `sock:connect(ai)` or supplied directly to
`net.socket.bind_inet(ai, opts)` / `net.socket.connect_inet(ai, opts)`
in place of `(host, port)`.

Host strings accepted by `inet`, `inet6`, and `getaddrinfo`, and string
ports accepted by `getaddrinfo`, must not contain NUL bytes. Such inputs
raise an argument error rather than being truncated at the first NUL.

Every opts table below is validated by the same `optspec_check`
helper that `net.socket` uses, so unknown string keys are silently ignored
and callers can reuse a single opts table across the addrinfo and
socket layers.

Recognised opts keys:

| key         | value                                                                                                        |
| ----------- | ------------------------------------------------------------------------------------------------------------ |
| `family`    | `inet` / `inet6` / `unix` (only `getaddrinfo` accepts it — the family-specific constructors set it).         |
| `socktype`  | `stream` / `dgram` / `seqpacket` (default `unspec`).                                                         |
| `protocol`  | `auto` (default) / `tcp` / `udp`.                                                                            |
| `passive`   | `true` sets `AI_PASSIVE` (server-side).                                                                      |
| `canonname` | `true` sets `AI_CANONNAME`.                                                                                  |
| `flags`     | array of AI_* flag names (`passive`, `canonname`, `numerichost`, `numericserv`, `addrconfig`, `v4mapped`, `all`, plus `idn`, `canonidn` and `fqdn` where the platform defines them). |

The `family`, `socktype`, and `protocol` columns list the common values, not
every accepted name. These options are looked up in the same constant tables
that `net.socket` uses, so they also accept `unspec` and the
platform-dependent names defined there: `family` accepts `packet`, `route`,
and `link`; `socktype` accepts `raw` and `rdm`; and `protocol` accepts
`icmp`, `igmp`, `ipv6`, `raw`, `icmpv6`, and `sctp`, each only where the
platform defines the constant. An unknown name raises an error. Accepting a
name only means it is converted to its constant: whether the system resolver
or `socket(2)` can use that combination is decided by the OS, which reports
an error otherwise.


## ai, err = addrinfo.inet( host, port [, opts] )

build an `AF_INET` addrinfo from a numeric IPv4 address and port.  No
DNS lookup is performed; `host` must be a dotted-quad string.

**Parameters**

- `host:string`: numeric IPv4 address (e.g. `127.0.0.1`).  `nil` /
  omitted binds to the wildcard address.
- `port:integer?`: numeric port in the range 0-65535 (default `0`).
  Service names are not accepted.
- `opts:table`: opts as described above.

**Returns**

- `ai:addrinfo`: `net.addrinfo` userdata.
- `err:error`: error object. a `host` that is not a numeric IPv4 address
  returns `nil, err` with an `EAFNOSUPPORT` error object.


## ai, err = addrinfo.inet6( host, port [, opts] )

`AF_INET6` counterpart of `addrinfo.inet`.  `host` must be a numeric
IPv6 address string (e.g. `::1`); any other string returns `nil, err` with
an `EAFNOSUPPORT` error object.
The same integer port range and default apply; service names are not accepted.


## ai, err = addrinfo.unix( pathname [, opts] )

build an `AF_UNIX` addrinfo from a filesystem path.  The path must be
shorter than `sizeof(sockaddr_un.sun_path)`; longer paths surface
`ENAMETOOLONG`.

Filesystem paths must not contain NUL bytes; such inputs raise an argument
error rather than being truncated at the first NUL.

**Parameters**

- `pathname:string`: filesystem path. an empty string is accepted as is:
  `addr()` of the result returns the empty string.
- `opts:table`: opts as described above (only `socktype` / `protocol`
  / `passive` are meaningful for unix sockets).

On Linux, a leading NUL identifies an abstract UNIX domain socket name,
not a filesystem path. Abstract names are length-delimited and may contain
additional NUL bytes. This exception applies only on Linux.

```lua
local addrinfo = require('net.addrinfo')
-- no lookup is performed: the address must be numeric
local ai = assert(addrinfo.inet('127.0.0.1', 8080, {
    socktype = 'stream',
}))
assert(ai:family() == 'inet' and ai:socktype() == 'stream')
assert(ai:addr() == '127.0.0.1' and ai:port() == 8080)

local ai6 = assert(addrinfo.inet6('::1', 8080))
assert(ai6:family() == 'inet6' and ai6:addr() == '::1')

local uai = assert(addrinfo.unix('service.sock', {
    socktype = 'stream',
}))
assert(uai:family() == 'unix' and uai:addr() == 'service.sock')
```


## ais, err = addrinfo.getaddrinfo( host, port [, opts] )

resolve `(host, port)` via `getaddrinfo(3)` and return every result.
Unlike `addrinfo.inet` / `addrinfo.inet6`, `host` may be either a
numeric address or a hostname that DNS resolves.

**Parameters**

- `host:string`: hostname or numeric address (`nil` binds to the
  wildcard when `opts.passive == true`).
- `port:string|integer`: numeric port, service name, or `nil`. an empty
  string is the same as `nil`.
- `opts:table`: opts as described above.  `family` (`inet` / `inet6` /
  `unix`) restricts the returned list to a single family; omit to let
  the resolver pick.

**Returns**

- `ais:addrinfo[]`: array of `net.addrinfo` userdata.
- `err:error`: error object.

```lua
local addrinfo = require('net.addrinfo')
local ais = assert(addrinfo.getaddrinfo('localhost', 80, {
    socktype = 'stream',
}))
-- localhost may resolve to IPv4, IPv6, or both
assert(#ais > 0)
for _, ai in ipairs(ais) do
    assert(ai:family() == 'inet' or ai:family() == 'inet6')
    assert(ai:port() == 80 and ai:protocol() == 'tcp')
end
```


## ai userdata instance methods

Each `net.addrinfo` userdata exposes read-only accessors:

- `ai:family()` — `inet` / `inet6` / `unix` / `unspec`.
- `ai:socktype()` — `stream` / `dgram` / `seqpacket` / `unspec`.
- `ai:protocol()` — `tcp` / `udp` / `auto`.
- `ai:addr()` — string form of the sockaddr (dotted-quad address or
  unix pathname). the address of an unnamed unix socket, such as either end
  of a socket pair, is the empty string.
- `ai:port()` — integer port (inet / inet6 only).
- `ai:canonname()` — canonical hostname when the addrinfo was resolved
  with `canonname = true`; nil otherwise.
- `ai:getnameinfo([flag, ...])` — reverse resolution via `getnameinfo(3)`;
  returns a table `{ host = string, service = string }` on success, or
  `(nil, err)` on failure. each flag is one of the `NI_*` names
  `numerichost`, `numericserv`, `nofqdn`, `namereqd` and `dgram`; any other
  value raises an error.
- `tostring(ai)` — `"net.addrinfo: 0x...."`.

`getnameinfo` on an `AF_UNIX` address is platform-dependent. The library
returns the platform's result or error without normalizing it.

```lua
local addrinfo = require('net.addrinfo')
local ai = assert(addrinfo.inet('127.0.0.1', 80))
-- numeric flags skip the lookup of host and service names
local names = assert(ai:getnameinfo('numerichost', 'numericserv'))
assert(names.host == '127.0.0.1' and names.service == '80')
assert(tostring(ai):find('^net.addrinfo: '))
```
