# net.dgram.unix.Socket

defined in [net.dgram.unix](../lib/dgram/unix.lua) module and inherits from the [net.dgram.Socket](net_dgram_socket.md) and [net.unix.Socket](net_unix_socket.md) classes.


## Functions

## sock, err = unix.wrap( fd )

create an instance of `net.dgram.unix.Socket` from specified socket file descriptor.

`fd` must be a socket descriptor; any other descriptor is rejected with an
error. `FD_CLOEXEC`, `O_NONBLOCK`, and `SO_NOSIGPIPE` (where available) are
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

