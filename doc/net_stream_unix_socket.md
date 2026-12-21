# net.stream.unix.Socket

defined in [net.stream.unix](../lib/stream/unix.lua) module and inherits from the [net.stream.Socket](net_stream_socket.md) and [net.unix.Socket](net_unix_socket.md) classes.


## sock, err = unix.wrap( fd )

create an instance of `net.stream.unix.Socket` from specified socket file descriptor.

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

- `sock:net.stream.unix.Socket`: instance of `net.stream.unix.Socket`.
- `err:error`: error object.

```lua
local unix = require('net.stream.unix')
local server = assert(unix.server.new('example.sock'))
assert(server:listen())
local client = assert(unix.client.new('example.sock'))
-- acceptfd returns a bare descriptor that the caller owns
local fd = assert(server:acceptfd())
-- the socket created by wrap owns fd from now on
local sock = assert(unix.wrap(fd))
assert(client:write('hello') == 5)
assert(sock:read() == 'hello')
sock:close()
client:close()
server:close()
os.remove('example.sock')
```


## socks, err = unix.pair()

create a pair of connected sockets.

**Returns**

- `socks:table`: pair of connected sockets.
    - `1`: `net.stream.unix.Socket`
    - `2`: `net.stream.unix.Socket`
- `err:error`: error object.

**e.g.**

```lua
local unix = require('net.stream.unix')
local socks = assert(unix.pair())
assert(socks[1]:write('hello'))
assert(socks[2]:read() == 'hello')
socks[1]:close()
socks[2]:close()
```
