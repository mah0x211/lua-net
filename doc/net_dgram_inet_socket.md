# net.dgram.inet.Socket

defined in [net.dgram.inet](../lib/dgram/inet.lua) module and inherits from the [net.dgram.Socket](net_dgram_socket.md) class.


## sock, err = inet.wrap( fd )

create an instance of `net.dgram.inet.Socket` from specified socket file descriptor.

`fd` must be a socket descriptor; any other descriptor is rejected with an
error, and a value outside the range 0 to `INT_MAX` returns `nil, err` with
an `EINVAL` error object. `FD_CLOEXEC`, `O_NONBLOCK`, and `SO_NOSIGPIPE` (where available) are
set on the descriptor; if a later step fails, the flags already set are not
restored. Ownership of `fd` moves to the returned socket only on success:
the socket then closes `fd` when it is closed or garbage-collected. On
failure the caller still owns `fd` and must close it. The address family and
socket type are not checked here; methods that the descriptor does not
support return an error when they are called.

**Parameters**

- `fd:integer`: socket file descriptor.

**Returns**

- `sock:net.dgram.inet.Socket`: instance of `net.dgram.inet.Socket`.
- `err:error`: error object.

```lua
local inet = require('net.dgram.inet')
local unix = require('net.stream.unix')
local orig = assert(inet.new())
assert(orig:bind('127.0.0.1', 0))
-- pass the socket over a unix socket, as to another process
local socks = assert(unix.pair())
local _, err = socks[1]:sendfd(orig:fd())
assert(not err, err)
local fdq = assert(socks[2]:recvfd())
-- the socket created by wrap owns the received descriptor
local sock = assert(inet.wrap(fdq:get()))
assert(sock:getsockname():port() == orig:getsockname():port())
sock:close()
orig:close()
socks[1]:close()
socks[2]:close()
```


## sock, err = inet.new()

create an instance of `net.dgram.inet.Socket`.

**Returns**

- `sock:net.dgram.inet.Socket`: instance of `net.dgram.inet.Socket`.
- `err:error`: error object.


## ok, err, timeout, ai = sock:connect( host, port )

set a destination address.

Some systems leave a UDP connection in progress, for example macOS when
the socket carries a Flow Divert token. In that case this method waits
until the connection completes before returning. A UDP socket is writable
while it is still connecting, so the outcome is checked through the socket
error and the peer address, sleeping between checks. If the connection to
an address fails, the next resolved address is tried.

The wait uses the send deadline (`sndtimeo` or the library default).
It starts when this method is called and is shared by all resolved
addresses. Name resolution counts against the deadline but cannot be
interrupted; it is bounded only by the system resolver's own timeouts.
An expired deadline returns `false, nil, true`.

**Parameters**

- `host:string`: hostname.
- `port:string|integer`: either a decimal port number or a service name listed in services(5).

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.
- `timeout:boolean`: `true` if the deadline expired before the connection completed.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md), returned on success.

Success returns `true, nil, nil, ai`; failure returns `false, err` or
`false, nil, true` on timeout.


**e.g.**

```lua
local inet = require('net.dgram.inet')
local sock = assert(inet.new())
-- connecting a datagram socket only sets its default destination;
-- nothing is sent to the peer
local ok, err, timeout, ai = sock:connect('127.0.0.1', 8080)
assert(ok, err or 'timed out')
assert(ai:addr() == '127.0.0.1' and ai:port() == 8080)
sock:close()
```


## ok, err, ai = sock:bind( host, port [, opts] )

bind a name to a socket.

**Parameters**

- `host:string`: hostname.
- `port:string|integer`: either a decimal port number or a service name listed in services(5).
- `opts:table`:
    - `reuseaddr:boolean`: enable the SO_REUSEADDR flag.
    - `reuseport:boolean`: enable the SO_REUSEPORT flag.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md).

`reuseaddr` and `reuseport` are applied to the socket before the name is
resolved and bound. They stay enabled even if resolution or binding fails.
Every resolved address is tried in order; on failure, `err` is the error from
the last attempt.

**e.g.**

```lua
local inet = require('net.dgram.inet')
local sock = assert(inet.new())
-- port 0 lets the system choose a free port
local ok, err = sock:bind('127.0.0.1', 0, { reuseaddr = true })
assert(ok, err)
print('bound to port', sock:getsockname():port())
sock:close()
```


