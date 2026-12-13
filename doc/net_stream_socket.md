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


## sec, err = sock:tcpkeepalive( [sec] )

get the `TCP_KEEPALIVE` value, or set that value if argument passed.

**Parameters**

- `sec:integer`: set the `TCP_KEEPALIVE` value.

**Returns**

- `sec:integer`: value of the `TCP_KEEPALIVE`.
- `err:error`: error object.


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


## len, err, timeout = sock:sendfile( fd, bytes [, offset] )

send a file from a socket.

**Parameters**

- `fd:integer|file*`: file descriptor or open Lua file handle.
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


## len, err, timeout = sock:sendfilesync( fd, bytes [, offset] )

synchronous version of sendfile method that uses advisory lock.

unlike `sendfile`, whose `len` is always a number, this method returns
`nil, err` (or `nil, nil, true` on a lock timeout) when the write lock cannot
be acquired, before any byte is sent.


