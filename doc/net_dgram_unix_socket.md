# net.dgram.unix.Socket

defined in [net.dgram.unix](../lib/dgram/unix.lua) module and inherits from the [net.dgram.Socket](net_dgram_socket.md) and [net.unix.Socket](net_unix_socket.md) classes.


## Functions

## sock, err = unix.wrap( fd )

create an instance of `net.dgram.unix.Socket` from specified socket file descriptor.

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

- `sock:net.dgram.unix.Socket`: instance of net.dgram.unix.Socket.
- `err:error`: error object.


## socks, err = unix.pair()

create a pair of connected sockets

**Returns**

- `socks:table`: pair of connected sockets.
    - `1`: `net.dgram.unix.Socket`
    - `2`: `net.dgram.unix.Socket`
- `err:error`: error object.

**e.g.**

```lua
local unix = require('net.dgram.unix')
local socks = assert(unix.pair())
assert(socks[1]:send('hello'))
assert(socks[2]:recv() == 'hello')
socks[1]:close()
socks[2]:close()
```


## sock, err = unix.new()

create an instance of `net.dgram.unix.Socket`.

**Returns**

- `sock:net.dgram.unix.Socket`: instance of net.dgram.unix.Socket.
- `err:error`: error object.

**e.g.**

```lua
local unix = require('net.dgram.unix')
local sock = assert(unix.new())
sock:close()
```

## Methods

## ok, err, timeout, ai = sock:connect( pathname )

set a destination address.

**Parameters**

- `pathname:string`: pathname of unix domain socket.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.
- `timeout:boolean`: retry indication from the underlying non-blocking connect.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md), returned on success.

Success returns `true, nil, nil, ai`; failure returns `false, err, timeout`.


## ok, err, ai = sock:bind( pathname )

bind a name to a socket.

**Parameters**

- `pathname:string`: pathname of unix domain socket.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md).

```lua
local unix = require('net.dgram.unix')
local addrinfo = require('net.addrinfo')
local server = assert(unix.new())
assert(server:bind('server.sock'))
-- a client bound to a pathname can receive replies there
local client = assert(unix.new())
assert(client:bind('client.sock'))
local dest = assert(addrinfo.unix('server.sock', {
    socktype = 'dgram',
}))
assert(client:sendto('hello', dest) == 5)
local msg, err, timeout, ai = server:recvfrom()
assert(msg == 'hello' and ai:addr() == 'client.sock', err)
assert(server:sendto('world', ai) == 5)
assert(client:recvfrom() == 'world')

-- connect sets the destination of send
local other = assert(unix.new())
assert(other:connect('server.sock'))
assert(other:send('ping') == 4)
msg, err, timeout, ai = server:recvfrom()
-- a sender that is not bound has no pathname: Linux reports no address,
-- macOS reports one with an empty pathname
assert(msg == 'ping' and (ai == nil or ai:addr() == ''), err)

other:close()
client:close()
server:close()
-- the socket files are not removed by close
os.remove('server.sock')
os.remove('client.sock')
```
