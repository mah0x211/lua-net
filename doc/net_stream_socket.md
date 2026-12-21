# net.stream.Socket

defined in [net.stream](../lib/stream.lua) module and inherits from the [net.Socket](net_socket.md) class.

**NOTE:** the setter form of the socket-option methods below — those
accepting an optional value argument — returns the value that was in
effect before the change.


## enabled, err = sock:acceptconn()

determine whether the `SO_ACCEPTCONN` flag enabled.

**Returns**

- `enabled:boolean`: state of the `SO_ACCEPTCONN` flag.
- `err:error`: error object.

**NOTE:** macOS does not report `SO_ACCEPTCONN` through `getsockopt(2)`; this
method returns `nil` and an `ENOPROTOOPT` error object there.


## enabled, err = sock:oobinline( [enable] )

determine whether the `SO_OOBINLINE` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `SO_OOBINLINE` flag.

**Returns**

- `enabled:boolean`: state of the `SO_OOBINLINE` flag.
- `err:error`: error object.


## enabled, err = sock:keepalive( [enable] )

determine whether the `SO_KEEPALIVE` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the SO_KEEPALIVE flag.

**Returns**

- `enabled:boolean`: state of the `SO_KEEPALIVE` flag.
- `err:error`: error object.


## enabled, err = sock:tcpnodelay( [enable] )

determine whether the `TCP_NODELAY` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `TCP_NODELAY` flag.

**Returns**

- `enabled:boolean`: state of the `TCP_NODELAY` flag.
- `err:error`: error object.


## enabled, err = sock:tcpcork( [enable] )

determine whether the `TCP_CORK` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `TCP_CORK` flag.

**Returns**

- `enabled:boolean`: state of the `TCP_CORK` flag.
- `err:error`: error object.

The option is `TCP_CORK` where the platform defines it, such as Linux, and
`TCP_NOPUSH` otherwise, such as macOS. Where neither is defined, this
method returns `nil, err` with an `EOPNOTSUPP` error object.


## sec, err = sock:tcpkeepalive( [sec] )

get the `TCP_KEEPALIVE` value, or set that value if argument passed.

**Parameters**

- `sec:integer`: set the `TCP_KEEPALIVE` value.

**Returns**

- `sec:integer`: value of the `TCP_KEEPALIVE`.
- `err:error`: error object.

The option is `TCP_KEEPALIVE` where the platform defines it, such as macOS,
and `TCP_KEEPIDLE` otherwise, such as Linux: both set the idle time before
the first keepalive probe. Where neither is defined, this method returns
`nil, err` with an `EOPNOTSUPP` error object.


## sec, err = sock:tcpkeepintvl( [sec] )

get the `TCP_KEEPINTVL` value, or change that value to an argument value.

**Parameters**

- `sec:integer`: set the `TCP_KEEPINTVL` value.

**Returns**

- `sec:integer`: value of the `TCP_KEEPINTVL`.
- `err:error`: error object.


## cnt, err = sock:tcpkeepcnt( [cnt] )

get the `TCP_KEEPCNT` value, or change that value to an argument value.

**Parameters**

- `cnt:integer`: set the `TCP_KEEPCNT` value.

**Returns**

- `cnt:integer`: value of the `TCP_KEEPCNT`.
- `err:error`: error object.

```lua
local inet = require('net.stream.inet')
local server = assert(inet.server.new('127.0.0.1', 0))
assert(server:listen())
-- only a listening socket accepts connections; macOS cannot report it
local errno = require('errno')
local function acceptconn(sock)
    local enabled, err = sock:acceptconn()
    assert(enabled ~= nil or err.type == errno.ENOPROTOOPT, err)
    return enabled
end
assert(acceptconn(server) ~= false)
local port = server:getsockname():port()
local client = assert(inet.client.new('127.0.0.1', port))
assert(acceptconn(client) ~= true)

-- the setters return the state before the change
local before, err = client:tcpnodelay(true)
assert(before ~= nil and err == nil, err)
assert(client:tcpnodelay() == true)

-- probe the connection after 60 idle seconds, then every 10 seconds, and
-- drop it after 5 unanswered probes
assert(client:keepalive(true) ~= nil)
assert(client:tcpkeepalive(60))
assert(client:tcpkeepintvl(10))
assert(client:tcpkeepcnt(5))
assert(client:keepalive() == true)
assert(client:tcpkeepalive() == 60)
assert(client:tcpkeepintvl() == 10)
assert(client:tcpkeepcnt() == 5)
client:close()
server:close()
```


## len, err, timeout = sock:sendfile( fd, bytes [, offset] )

send a file from a socket.

**Parameters**

- `fd:integer|file*`: file descriptor or open Lua file handle. a descriptor outside the range 0 to `INT_MAX` returns `0, err` with an `EINVAL` error object.
- `bytes:integer`: how many bytes of the file should be sent. must be a positive number; `0` or negative values return `0, err` with an `EINVAL` error object.
- `offset:integer`: specifies where to begin in the file (default 0).

**Returns**

- `len:integer`: number of bytes sent. Always a number: check `err` for the outcome; `len` reports how many bytes were accepted before a failure (`0` when none were).
- `err:error`: error object.
- `timeout:boolean`: true if the operation has timed out before the requested bytes were fully sent; `len` still reports the bytes accepted so far.


**NOTE:** If the file holds fewer bytes than requested (or is truncated mid-transfer), the bytes actually sent are returned without a timeout indication.

On macOS this method uses native `sendfile`. On Linux, native `sendfile`
does not suppress `SIGPIPE`; see the [platform notes](socket.md).

**NOTE:** on Linux, `sendfile(2)` can pass file pages to the network stack
without copying them. if the transferred range of the file is modified after
this method returns but before the peer has received it, the peer may receive
the modified bytes. do not change that range of the file until the peer has
consumed the data.

```lua
local inet = require('net.stream.inet')
local server = assert(inet.server.new('127.0.0.1', 0))
assert(server:listen())
local client = assert(inet.client.new('127.0.0.1',
                                      server:getsockname():port()))
local peer = assert(server:accept())

local file = assert(io.open('data.txt', 'w+'))
assert(file:write('hello sendfile'))
assert(file:flush())
-- send 5 bytes from offset 6; the call waits until they are all sent
local len, err, timeout = client:sendfile(file, 5, 6)
assert(len == 5 and err == nil and not timeout, err)
file:close()
os.remove('data.txt')
assert(peer:read() == 'sendf')

peer:close()
client:close()
server:close()
```


## len, err, timeout = sock:sendfilesync( fd, bytes [, offset] )

synchronous version of sendfile method that uses advisory lock.

unlike `sendfile`, whose `len` is always a number, this method returns
`nil, err` (or `nil, nil, true` on a lock timeout) when the write lock cannot
be acquired, before any byte is sent.


