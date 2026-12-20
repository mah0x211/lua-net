# net.unix.Socket

defined in [net.unix](../lib/unix.lua) module and inherits from the [net.Socket](net_socket.md) class.


## len, err, timeout = sock:sendfd( fd [, ai [, flag, ...]] )

send file descriptors along unix domain sockets.

**Parameters**

- `fd:integer`: file descriptor to send. it stays owned by the caller:
  `sendfd()` does not close it, and it must stay open until `sendfd()`
  returns, including while the call is waiting to retry. the receiver gets
  its own descriptor that refers to the same open file. a descriptor
  outside the range 0 to `INT_MAX` returns `0, err` with an `EINVAL` error
  object.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md).
- `flag, ...:string`: symbolic `MSG_*` names such as `dontwait` or
  `nosignal`.

**Returns**

- `len:integer`: the number of bytes sent (always zero). Always a number: check `err` for the outcome.
- `err:error`: error object.
- `timeout:boolean`: `true` if the send deadline expires. `EAGAIN`,
  `EWOULDBLOCK`, and `EINTR` are retried internally.


## len, err, timeout = sock:sendfdsync( fd [, ai [, flag, ...]] )

synchronous version of sendfd method that uses advisory lock.

If the write lock cannot be acquired, this synchronous form returns
`nil, err, timeout` before attempting to send the descriptor.


## fdq, err, timeout = sock:recvfd( [flag, ...] )

receive file descriptors along unix domain sockets.

**Parameters**

- `flag, ...:string`: symbolic `MSG_*` names such as `dontwait`. `peek` is not supported.

**Returns**

- `fdq:net.scm_rights`: owns the received file descriptors; see [net.scm_rights](net_scm_rights.md).
- `err:error`: error object.
- `timeout:boolean`: `true` if the receive deadline expires. `EAGAIN`,
  `EWOULDBLOCK`, and `EINTR` are retried internally.

**NOTE:** all return values will be nil if closed by peer. on a
`SOCK_SEQPACKET` socket, a zero-length record that carries no descriptor is
reported the same way, so it cannot be told apart from end of stream.

**NOTE:** `recvfd()` consumes and discards the payload bytes of every
message it processes — a `sendfd()` peer attaches a 1-byte dummy payload to
carry the descriptor. Do not interleave plain `sock:send()` application
data with fd passing on the same socket; such data is silently discarded.

The control buffer accommodates up to 253 descriptors on Linux and 254 on
other platforms. Buffer overflow and control-message truncation follow the OS
behavior; reception of every sent descriptor is not guaranteed. If a message
nevertheless delivers more descriptors than that, `recvfd()` closes all of
them and returns `nil, err` with an `EMSGSIZE` error object.

```lua
local unix = require('net.stream.unix')
local socks = assert(unix.pair())
local spare = assert(unix.pair())

-- the sender keeps its own descriptor; the receiver gets a new one
local _, err = socks[1]:sendfd(spare[1]:fd())
assert(not err, err)

local fdq, timeout
fdq, err, timeout = socks[2]:recvfd()
assert(fdq, err or (timeout and 'timed out' or 'closed'))
local fd = fdq:get() -- the caller now owns fd
fdq:close() -- close any descriptors left in the queue
-- wrapping fd in a socket is one way to use it and close it later
local sock = assert(unix.wrap(fd))
assert(sock:send('ping') == 4)
assert(spare[2]:recv() == 'ping')
sock:close()

socks[1]:close()
socks[2]:close()
spare[1]:close()
spare[2]:close()
```

## fdq, err, timeout = sock:recvfdsync( [flag, ...] )

synchronous version of recvfd method that uses advisory lock.

