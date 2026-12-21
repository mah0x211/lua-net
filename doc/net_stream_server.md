# net.stream.Server

defined in [net.stream](../lib/stream.lua) module and inherits from the [net.stream.Socket](net_stream_socket.md) class.


## ok, err = sock:listen( [backlog] )

listen for connections.

**Parameters**

- `backlog:integer`: backlog size. (default `SOMAXCONN`) A negative value
  or a value above `INT_MAX` raises an error.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.


## sock, err, timeout, ai = sock:accept( [with_ai [, sec]] )

accept a connection.

**Parameters**

- `with_ai:boolean`: `true` to receive socket with [net.addrinfo](addrinfo.md).
- `sec:number`: timeout seconds. if omitted, the call waits indefinitely until a connection arrives.

**Returns**

- `sock:net.stream.Socket`: instance of [net.stream.Socket](net_stream_socket.md).
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md).


## fd, err, timeout, ai = sock:acceptfd( [with_ai [, sec]] )

accept a connection and return the raw socket file descriptor.

**Parameters**

- `with_ai:boolean`: `true` to receive the peer address as [net.addrinfo](addrinfo.md).
- `sec:number`: timeout seconds. if omitted, the call waits indefinitely until a connection arrives.

**Returns**

- `fd:integer`: socket file descriptor.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md).

To use the descriptor, create a socket from it with `wrap`; see
[net.stream.inet.Socket](net_stream_inet_socket.md) or
[net.stream.unix.Socket](net_stream_unix_socket.md).

```lua
local inet = require('net.stream.inet')
local server = assert(inet.server.new('127.0.0.1', 0))
assert(server:listen())
local port = server:getsockname():port()

-- no connection arrives within 0.1 seconds
local sock, err, timeout = server:accept(false, 0.1)
assert(sock == nil and err == nil and timeout == true)

local client = assert(inet.client.new('127.0.0.1', port))
local ai
sock, err, timeout, ai = server:accept(true)
assert(sock, err)
-- ai is the address of the client
assert(ai:port() == client:getsockname():port())
sock:close()
client:close()
server:close()
```


## Internal methods

The following methods are used by the classes of this library and are not
part of the public API; see [API stability](README.md#api-stability).

### Protected methods

`accept` calls these methods for each connection it accepts; `acceptfd`
does not. Subclasses redefine `new_connection` to create an instance of
their own class.


#### sock, err = sock:new_connection( sock )

create a `net.stream.Socket` from the incoming `net.socket`.

**Parameters**

- `sock:net.socket`: instance of [net.socket](socket.md)

**Returns**

- `sock:net.stream.Socket`: instance of [net.stream.Socket](net_stream_socket.md).
- `err:error`: error object.


#### sock, err, timeout, ai = sock:accepted( sock, ai )

called with the socket that `new_connection` returned. `accept` returns the
return values of this method. the default implementation returns `sock` and
`ai` unchanged.

**Parameters**

- `sock:net.stream.Socket`: instance of [net.stream.Socket](net_stream_socket.md).
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md).

**Returns**

- `sock:net.stream.Socket`: instance of [net.stream.Socket](net_stream_socket.md).
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md).

