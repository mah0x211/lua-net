# net.Socket

defined in [net](../net.lua) module. `net.Socket` is the root class of other class hierarchies.

The methods in [Internal methods](#internal-methods) are not part of the
public API; see [API stability](README.md#api-stability).

**NOTE:** the setter form of the socket-option methods below — those
accepting an optional value argument — returns the value that was in
effect before the change.

**NOTE:** a socket-option method returns `nil` and an error object when the
option cannot be read or changed. An integer value outside the range of the
C `int` type raises an error instead of being truncated; this applies to the
integer socket-option methods of the subclasses as well.

Read and write operations retry temporary I/O failures internally and wait
using a deadline. When `rcvtimeo` / `sndtimeo` is unset or zero, the library
uses 330 seconds for receive-side operations and 960 seconds for send-side
operations. These defaults also apply to the corresponding lock waits.

Synchronized APIs (`syncread`, `syncwrite`, and methods ending in `sync`)
are supported on Lua 5.2 or later and LuaJIT. On standard Lua 5.1, they
return `nil, err` with `EOPNOTSUPP` without acquiring a lock or executing
the operation, including when the socket is closed. Standard Lua 5.1
cannot yield through the protected call used to release the lock on errors.

The synchronized APIs also need a [gpoll](https://github.com/mah0x211/lua-gpoll)
poller that provides `read_lock` and `write_lock`, such as one installed by an
event loop with `gpoll.set_poller`. The default poller of gpoll has no locks:
with it, these APIs return `nil, err` with `ENOTSUP` without executing the
operation.


## fd = sock:fd()

get socket file descriptor.

**Returns**

- `fd:integer`: socket file descriptor, or `-1` once the socket is closed.


## af = sock:family()

get a address family type.

**Returns**

- `af:string`: symbolic address family name such as `inet`, `inet6`, or
  `unix`.


### ai, err = sock:getsockname()

get socket name.

**Returns**

- `ai:addrinfo`: [net.addrinfo](addrinfo.md) userdata.
- `err:error`: error object.


## ai, err = sock:getpeername()

get address of connected peer.

**Returns**: same as [getsockname](#ai-err--sockgetsockname).

```lua
local inet = require('net.stream.inet')
local server = assert(inet.server.new('127.0.0.1', 0))
assert(server:listen())
local port = server:getsockname():port()
local client = assert(inet.client.new('127.0.0.1', port))
local peer = assert(server:accept())

assert(client:fd() >= 0)
assert(client:family() == 'inet')
-- the client's peer is the server's address
local ai = assert(client:getpeername())
assert(ai:addr() == '127.0.0.1' and ai:port() == port)
-- the accepted socket's peer is the client's address
assert(peer:getpeername():port() == client:getsockname():port())

peer:close()
client:close()
server:close()
assert(client:fd() == -1)
```


## ok, err = sock:closer()

disable the input operations.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.


## ok, err = sock:closew()

disable the output operations.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.


## ok, err = sock:close( [shutrd [, shutwr]] )

close a socket file descriptor.

**Parameters**

- `shutrd:boolean`: disabling the input operations before close a descriptor. (default `false`)
- `shutwr:boolean`: disabling the output operations before close a descriptor. (default `false`)

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.

```lua
local unix = require('net.stream.unix')
local socks = assert(unix.pair())
-- after closew, the peer reads end of stream: all return values are nil
assert(socks[1]:closew())
local data, err, timeout = socks[2]:read()
assert(data == nil and err == nil and timeout == nil)
-- the other direction is still open
assert(socks[2]:write('still open') == 10)
assert(socks[1]:read() == 'still open')
assert(socks[1]:close())
assert(socks[2]:close())
```


## enabled, err = sock:atmark()

determine whether socket is at out-of-band mark.

**Returns**

- `enabled:boolean`: `true` if the socket is at the out-of-band mark, or false if it is not.
- `err:error`: error object.


## enabled, err = sock:cloexec( [enable] )

determine whether the `FD_CLOEXEC` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `FD_CLOEXEC` flag.

**Returns**

- `enabled:boolean`: state of the `FD_CLOEXEC` flag.
- `err:error`: error object.


## enabled, err = sock:isnonblock()

determine whether the `O_NONBLOCK` flag enabled.

**Returns**

- `enabled:boolean`: state of the `O_NONBLOCK` flag.
- `err:error`: error object.


## typ, err = sock:socktype()

get socket type.

**Returns**

- `typ:string`: symbolic socket type such as `stream`, `dgram`, or
  `seqpacket`.
- `err:error`: error object.


## proto = sock:protocol()

get a protocol type.

**Returns**

- `proto:string`: symbolic protocol name such as `auto`, `tcp`, or `udp`.


## soerr, err = sock:error()

get pending socket error status with and clears it.

**Returns**

- `soerr:error`: socket error object.
- `err:error`: error object.

```lua
local unix = require('net.stream.unix')
local socks = assert(unix.pair())
local sock = socks[1]
-- sockets are created non-blocking and close-on-exec
assert(sock:isnonblock() == true)
assert(sock:cloexec() == true)
-- the setter returns the state before the change
assert(sock:cloexec(false) == true)
assert(sock:cloexec() == false)
assert(sock:socktype() == 'stream')
assert(sock:protocol() == 'auto')
assert(sock:atmark() == false)
-- no pending error: both return values are nil
local soerr, err = sock:error()
assert(soerr == nil and err == nil)
socks[1]:close()
socks[2]:close()
```


## enabled, err = sock:reuseport( [enable] )

determine whether the `SO_REUSEPORT` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `SO_REUSEPORT` flag.

**Returns**

- `enabled:boolean`: state of the `SO_REUSEPORT` flag.
- `err:error`: error object.


## enabled, err = sock:reuseaddr( [enable] )

determine whether the `SO_REUSEADDR` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `SO_REUSEADDR` flag.

**Returns**

- `enabled:boolean`: state of the `SO_REUSEADDR` flag.
- `err:error`: error object.


## enabled, err = sock:debug( [enable] )

determine whether the `SO_DEBUG` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `SO_DEBUG` flag.

**Returns**

- `enabled:boolean`: state of the `SO_DEBUG` flag.
- `err:error`: error object.


## enabled, err = sock:dontroute( [enable] )

determine whether the `SO_DONTROUTE` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `SO_DONTROUTE` flag.

**Returns**

- `enabled:boolean`: state of the `SO_DONTROUTE` flag.
- `err:error`: error object.


## enabled, err = sock:timestamp( [enable] )

determine whether the `SO_TIMESTAMP` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `SO_TIMESTAMP` flag.

**Returns**

- `enabled:boolean`: state of the `SO_TIMESTAMP` flag.
- `err:error`: error object.

```lua
local inet = require('net.stream.inet')
local server = assert(inet.server.new('127.0.0.1', 0))
-- the setter returns the state before the change
local before, err = server:reuseaddr(true)
assert(before == false and err == nil, err)
assert(server:reuseaddr() == true)
server:close()
```


## bytes, err = sock:rcvbuf( [bytes] )

get the `SO_RCVBUF` value, or change that value to an argument value.

**Parameters**

- `bytes:integer`: set the `SO_RCVBUF` value.

**Returns**

- `bytes:integer`: value of the `SO_RCVBUF`.
- `err:error`: error object.


## bytes, err = sock:rcvlowat( [bytes] )

get the `SO_RCVLOWAT` value, or change that value to an argument value.

**Parameters**

- `bytes:integer`: set the `SO_RCVLOWAT` value.

**Returns**

- `bytes:integer`: value of the `SO_RCVLOWAT`.
- `err:error`: error object.


## bytes, err = sock:sndbuf( [bytes] )

get the `SO_SNDBUF` value, or change that value to an argument value.

**Parameters**

- `bytes:integer`: set the `SO_SNDBUF` value.

**Returns**

- `bytes:integer`: value of the `SO_SNDBUF`.
- `err:error`: error object.


## bytes, err = sock:sndlowat( [bytes] )

get the `SO_SNDLOWAT` value, or change that value to an argument value.

**Parameters**

- `bytes:integer`: set the `SO_SNDLOWAT` value.

**Returns**

- `bytes:integer`: value of the `SO_SNDLOWAT`.
- `err:error`: error object.

On Linux, `SO_SNDLOWAT` cannot be changed: the setter returns `nil, err`
with an `ENOPROTOOPT` error object.

```lua
local unix = require('net.stream.unix')
local socks = assert(unix.pair())
local sock = socks[1]
-- the OS may adjust the requested size; Linux, for example, doubles it
local _, err = sock:sndbuf(65536)
assert(err == nil, err)
assert(sock:sndbuf() >= 65536)
-- the setter returns the value before the change
local before
before, err = sock:rcvlowat(2)
assert(before and err == nil, err)
assert(sock:rcvlowat() == 2)
socks[1]:close()
socks[2]:close()
```


## sec, err = sock:rcvtimeo( [sec] )

get the receive timeout stored in this Lua Socket, or set it to `sec`.
This method does not read or change the kernel's `SO_RCVTIMEO` option.

**Parameters**

- `sec:number`: optional finite, non-negative timeout in seconds. Omit it
  or pass `nil` to get the stored value. `0` selects the library default
  of 330 seconds for receive deadlines and read-lock waits.

**Returns**

- `sec:number`: the stored value, initially `0`; when setting, the value
  stored before the change. Values retain Lua number precision.
- `err:error`: `EINVAL` for a negative timeout, with no change to the
  stored value. A non-number or non-finite value raises an argument error.

Timeout values belong to each Lua Socket and remain accessible after it
is closed. A newly wrapped socket starts with `0`, independently of any
kernel timeout on the file descriptor.

```lua
local unix = require('net.stream.unix')
local socks = assert(unix.pair())
-- the setter returns the value before the change; 0 is the library default
assert(socks[1]:rcvtimeo(0.1) == 0)
-- nothing arrives, so the read gives up after 0.1 seconds
local data, err, timeout = socks[1]:read()
assert(data == nil and err == nil and timeout == true)
socks[1]:close()
socks[2]:close()
```


## sec, err = sock:sndtimeo( [sec] )

get the send timeout stored in this Lua Socket, or set it to `sec`.
This method does not read or change the kernel's `SO_SNDTIMEO` option.

**Parameters**

- `sec:number`: optional finite, non-negative timeout in seconds. Omit it
  or pass `nil` to get the stored value. `0` selects the library default
  of 960 seconds for send deadlines and write-lock waits.

**Returns**

- `sec:number`: the stored value, initially `0`; when setting, the value
  stored before the change. Values retain Lua number precision.
- `err:error`: `EINVAL` for a negative timeout, with no change to the
  stored value. A non-number or non-finite value raises an argument error.

Timeout values belong to each Lua Socket and remain accessible after it
is closed. A newly wrapped socket starts with `0`, independently of any
kernel timeout on the file descriptor.


## sec, err = sock:linger( [sec] )

get the `SO_LINGER` value, or change that value to an argument value.

**Parameters**

- `sec:integer`: if sec >= 0 then enable `SO_LINGER` option, or else disabled this option.

**Returns**

- `sec:integer`: value of the `SO_LINGER`, or `-1` when linger is disabled.
- `err:error`: error object.

```lua
local unix = require('net.stream.unix')
local socks = assert(unix.pair())
-- linger is disabled by default
assert(socks[1]:linger(0) == -1)
assert(socks[1]:linger() == 0)
socks[1]:close()
socks[2]:close()
```


## v, err, timeout, extra = sock:syncread(fn, ... )

call the function with `self` and passed arguments after acquiring the read lock.

**Parameters**

- `fn:function`: a function in the following declaration;
  - `v, err, timeout, extra? = fn(...)`
- `...:any`: any arguments for a function.

**Returns**

- `v:any`: the first return value of function.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.
- `extra:any`: the fourth return value of function.

On supported runtimes, a closed socket returns `nil, err` with `EBADF`
before attempting to acquire the read lock.

**NOTE:** the read lock is released even if `fn` raises an error; the error
message with stack traceback is returned as `err` instead of being thrown.

**NOTE:** the read lock wait follows the `rcvtimeo` value; a timeo of `0`
("no timeout") is normalized to the library default (`330` sec) like the
asynchronous read path.


## str, err, timeout = sock:read( [bufsize] )

read a message from a socket.

**Parameters**

- `bufsize:integer`: working buffer size of read operation (default `4096`). must be a positive number; `0` or negative values return `nil, err` with an `EINVAL` error object.

**Returns**

- `str:string`: received message string.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.

**NOTE:** all return values will be nil if closed by peer.


## str, err, timeout = sock:readsync( [bufsize] )

synchronous version of read method that uses advisory lock.


## str, err, timeout = sock:recv( [bufsize [, flag, ...]] )

receive a message from a socket.

**Parameters**

- `bufsize:integer`: working buffer size of receive operation (default `4096`). must be a positive number; `0` or negative values return `nil, err` with an `EINVAL` error object.
- `flag, ...:string`: symbolic `MSG_*` names such as `peek`, `dontwait`,
  or `waitall`.

Output-only flags such as `trunc` and `ctrunc` are not accepted as input
arguments; unknown or unsupported flag names raise an argument error.

**Returns**

- `str:string`: received message string.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.

**NOTE:** all return values will be nil if closed by peer.


## str, err, timeout = sock:recvsync( [bufsize [, flag, ...]] )

synchronous version of recv method that uses advisory lock.

```lua
local unix = require('net.stream.unix')
local socks = assert(unix.pair())
assert(socks[1]:write('hello') == 5)
-- peek leaves the data in the receive buffer
assert(socks[2]:recv(5, 'peek') == 'hello')
assert(socks[2]:read() == 'hello')
assert(socks[1]:send('world') == 5)
assert(socks[2]:recv() == 'world')
-- after the peer closes, all return values are nil
socks[1]:close()
local data, err, timeout = socks[2]:read()
assert(data == nil and err == nil and timeout == nil)
socks[2]:close()
```


## msg, err, timeout = sock:recvmsg( [bufsize [, cmsgbuf [, flag, ...]]] )

receive a message along with optional ancillary data (cmsgs) from a socket.

**Parameters**

- `bufsize:integer`: size of the buffer allocated for the payload data.  If
  omitted or `0`, no payload is received (cmsg-only mode).
- `cmsgbuf:integer`: size of the buffer allocated for control (ancillary)
  messages.  If omitted or `0`, cmsgs are not received.
- `flag, ...:string`: symbolic `MSG_*` names such as `peek`, `dontwait`,
  or `waitall`.

At least one of `bufsize` and `cmsgbuf` must be positive. Omitting both,
or setting both to zero, returns `nil, err` with an `EINVAL` error object.

**Returns**

- `msg:table`: a table with the received data:
  - `data:string?`: payload bytes (present only when `bufsize > 0`).
  - `cmsgs:table[]?`: array of cmsg descriptors, each `{ level =
    string|integer, type = string|integer, data = userdata|string|table }`.
    `level` and `type` are short lowercase names (such as `socket` and
    `rights`) for the pairs this module knows; any other pair keeps the
    integer values reported by the OS, and its `data` is the raw payload
    string.
    For `level='socket', type='rights'`, `data` is always an owning
    [net.scm_rights](net_scm_rights.md) queue, even for a single descriptor.
    Unclaimed descriptors are closed by queue `close()` or GC; `get()`
    transfers ownership to the caller, who must close the extracted FD.
    This replaces the previous integer/array representation of received rights.
    Other ancillary data representations are unchanged.
  - `flags:table`: `msg_flags` returned by `recvmsg(2)` as a set of
    lowercase names.  A flag that is set on the returned `msghdr` appears
    as `true` under its name (for example `trunc`, `ctrunc`, `eor`, `oob`,
    `errqueue`, `cmsg_cloexec`); flags that are not set are omitted.
    `ctrunc` in particular indicates that the kernel had to clip the
    ancillary data because `cmsgbuf` was too small, so `cmsgs` may be
    incomplete. On macOS, `havemore` indicates that more data is ready to
    read, and `rcvmore` indicates that unread data remains in the current
    packet.
  - `addr:addrinfo?`: source [net.addrinfo](addrinfo.md) for datagram
    sockets (nil on connected sockets).
- `err:error`: error object.
- `timeout:boolean`: `true` when the deadline elapsed before data arrived.

**NOTE:** when `bufsize` is positive, all return values will be nil if
closed by peer. in cmsg-only mode (`bufsize` omitted or `0`), end of stream
cannot be detected: after the peer has closed, the call returns a `msg`
without `cmsgs` instead of nil. use a positive `bufsize` when you need to
detect end of stream.

**NOTE:** a message is accepted with up to 253 descriptors on Linux and 254
on other platforms. If a message nevertheless delivers more descriptors than
that, `recvmsg()` closes all of them and returns `nil, err` with an
`EMSGSIZE` error object.


## msg, err, timeout = sock:recvmsgsync( [bufsize [, cmsgbuf [, flag, ...]]] )

synchronous version of recvmsg method that uses advisory lock.


## len, err, timeout = sock:syncwrite( fn, ... )

call the function with `self` and passed arguments after acquiring the write lock.

**Parameters**

- `fn:function`: a function in the following declaration;
  - `len, err, timeout = fn(...)`
- `...:any`: any arguments for a function.

**Returns**

- `len:integer`: the first return value of function.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.

On supported runtimes, a closed socket returns `nil, err` with `EBADF`
before attempting to acquire the write lock.

**NOTE:** the write lock is released even if `fn` raises an error; the error
message with stack traceback is returned as `err` instead of being thrown.
`len` is `nil` whenever the lock cannot be acquired or `fn` raises an error.

**NOTE:** the write lock wait follows the `sndtimeo` value; a timeo of `0`
("no timeout") is normalized to the library default (`960` sec) like the
asynchronous write path.

```lua
local gpoll = require('gpoll')
local unix = require('net.stream.unix')
-- the default poller of gpoll has no locks. an event loop normally installs
-- a poller with locks; this minimal one suits a single coroutine
local function new_lock()
    local held = {}
    return function(fd)
        if held[fd] then
            return false, nil, true -- report a timeout instead of waiting
        end
        held[fd] = true
        return true
    end, function(fd)
        held[fd] = nil
        return true
    end
end
local read_lock, read_unlock = new_lock()
local write_lock, write_unlock = new_lock()
gpoll.set_poller({
    read_lock = read_lock,
    read_unlock = read_unlock,
    write_lock = write_lock,
    write_unlock = write_unlock,
})

local socks = assert(unix.pair())
-- write a length header and its body while holding the write lock, so that
-- writes from other coroutines cannot come between them
local len, err = socks[1]:syncwrite(function(sock, body)
    local n, werr, timeout = sock:write(('%04d'):format(#body))
    if werr or timeout then
        return n, werr, timeout
    end
    return sock:write(body)
end, 'hello')
assert(len == 5 and err == nil, err)

-- read them back under the read lock in the same way
local body
body, err = socks[2]:syncread(function(sock)
    local header, rerr, timeout = sock:read(4)
    if not header then
        return nil, rerr, timeout
    end
    return sock:read(tonumber(header))
end)
assert(body == 'hello' and err == nil, err)
socks[1]:close()
socks[2]:close()
gpoll.set_poller() -- restore the default poller
```


## len, err, timeout = sock:write( str )

write a message to a socket.

**Parameters**

- `str:string`: message string.

**Returns**

- `len:integer`: the number of bytes written. Always a number: check `err` for the outcome; `len` reports how many bytes were accepted before a failure (`0` when none were).
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out; `len` still reports the bytes accepted so far.

**NOTE:** the `send`-family paths (`write`, `send`, `sendmsg`, `sendfd`
and the TLS drain) suppress `SIGPIPE` where `MSG_NOSIGNAL` or the socket's
`SO_NOSIGPIPE` option is available, returning an `EPIPE` error object.
On Linux, native `sendfile` does not provide that protection.
See [net.socket](socket.md) for the platform notes.


## len, err, timeout = sock:writesync( str )

synchronous version of write method that uses advisory lock.


## len, err, timeout = sock:send( str [, flag, ...] )

send a message to a socket.

**Parameters**

- `str:string`: message string.
- `flag, ...:string`: symbolic `MSG_*` names such as `oob`, `dontwait`,
  or `nosignal`.

**Returns**

- `len:integer`: the number of bytes sent. Always a number: check `err` for the outcome; `len` reports how many bytes were accepted before a failure (`0` when none were).
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out; `len` still reports the bytes accepted so far.


## len, err, timeout = sock:sendsync( str [, flag, ...] )

synchronous version of send method that uses advisory lock.


## len, err, timeout = sock:sendmsg( [msg [, addr [, cmsg [, flag, ...]]]] )

send a message and optional ancillary data (cmsgs) via a socket.

**Parameters**

- `msg:string`: payload bytes to send.  May be omitted / nil when only
  cmsgs are being transmitted.
- `addr:addrinfo`: destination [net.addrinfo](addrinfo.md).  Only used
  by unconnected datagram sockets; nil on connected sockets.
- `cmsg:table[]`: array of cmsg descriptors, each `{ level = string,
  type = string, data = integer|string|integer[] }`. For `level='socket',
  type='rights'`, a descriptor outside the range 0 to `INT_MAX` raises an
  error.
- `flag, ...:string`: symbolic `MSG_*` names such as `oob`, `dontwait`,
  or `nosignal`.

**Returns**

- `len:integer`: the number of payload bytes sent. Always a number: check `err` for the outcome; `len` reports how many bytes were accepted before a failure (`0` when none were).
- `err:error`: error object.
- `timeout:boolean`: `true` when the deadline elapsed with bytes still to send; `len` still reports the bytes accepted so far.

**NOTE:** at least one of `msg` and `cmsg` must be provided.

**NOTE:** whether control messages can be sent without payload depends on the
OS and the socket type; `sendmsg()` passes the request to the OS as given.
on Linux, a UNIX stream socket transfers `SCM_RIGHTS` descriptors only with
at least one payload byte: with `msg` omitted or empty, the call can return
`0, nil` without transferring any descriptor. to pass descriptors alone, use
[sendfd()](net_unix_socket.md), which adds the required payload byte.


## len, err, timeout = sock:sendmsgsync( [msg [, addr [, cmsg [, flag, ...]]]] )

synchronous version of sendmsg method that uses advisory lock.

```lua
local unix = require('net.stream.unix')
local socks = assert(unix.pair())
local spare = assert(unix.pair())
-- pass a descriptor together with one byte of payload
local len, err = socks[1]:sendmsg('x', nil, {
    {
        level = 'socket',
        type = 'rights',
        data = spare[1]:fd(),
    },
})
assert(len == 1 and err == nil, err)

local msg
msg, err = socks[2]:recvmsg(16, 64)
assert(msg, err)
assert(msg.data == 'x')
local cmsg = msg.cmsgs[1]
assert(cmsg.level == 'socket' and cmsg.type == 'rights')
-- the queue owns the received descriptor until it is taken with get()
local fdq = cmsg.data
assert(fdq:len() == 1)
fdq:close()

socks[1]:close()
socks[2]:close()
spare[1]:close()
spare[2]:close()
```


## Internal methods

The following methods and fields are used by the classes of this library and
are not part of the public API; see [API stability](README.md#api-stability).

### Protected methods and fields

| Name | Contract |
| --- | --- |
| `ok, err, timeout = sock:wait_readable( [sec] )` | Waits until the socket is readable through `gpoll.wait_readable`, for at most `sec` seconds. A closed socket returns `nil, err` with `EBADF` without calling the poller. |
| `ok, err, timeout = sock:wait_writable( [sec] )` | Waits until the socket is writable through `gpoll.wait_writable`, with the same closed-socket check. |
| `sock:unwait()` | Cancels the waits on the socket's descriptor through `gpoll.unwait`. Does nothing once the socket is closed. |
| `sec = sock:get_rcvtimeo()` | Returns the receive timeout used for deadlines and read-lock waits: the value set with `rcvtimeo`, or the default of 330 seconds when it is unset or zero. |
| `sec = sock:get_sndtimeo()` | Returns the send timeout used for deadlines and write-lock waits: the value set with `sndtimeo`, or the default of 960 seconds when it is unset or zero. |
| `deadline, sec = sock:new_recv_deadline( [sec] )` | Returns a `time.clock.deadline` that expires after `sec` seconds, or after `get_rcvtimeo()` seconds when `sec` is omitted or `nil`, with the number of seconds used. An explicit `sec` of `0` gives an already-elapsed deadline. The configured timeout is not changed. The deadline is taken from a pool shared by every socket; return it with `release_deadline` once it is no longer used. |
| `deadline, sec = sock:get_recv_deadline()` | Same as `sock:new_recv_deadline()` with no argument. |
| `deadline, sec = sock:new_send_deadline( [sec] )` | Send counterpart of `new_recv_deadline`, using `get_sndtimeo()` when `sec` is omitted or `nil`. |
| `deadline, sec = sock:get_send_deadline()` | Same as `sock:new_send_deadline()` with no argument. |
| `sock:release_deadline( deadline )` | Returns a deadline from `new_recv_deadline`, `new_send_deadline`, `get_recv_deadline` or `get_send_deadline` to the pool for reuse; it must not be used afterwards. `nil` and a deadline that has already been returned are ignored. A deadline that is never returned is reclaimed by the garbage collector. |
| `sock.sock` | The [net.socket](socket.md) native handle. |
| `sock.tls`, `sock.tls_bio`, `sock.bufcap` | The TLS state of a TLS socket: its TLS connection context (a TLS server object on a server socket), the memory BIO of that context, and the BIO buffer capacity. |

### Private methods and fields

| Name | Contract |
| --- | --- |
| `sock:init( sock [, tls [, bufcap]] )` | Initializes a new instance; called by the class constructors. |
| `sock:unwait_readable()` | Cancels the read wait on the descriptor; called by `closer`. |
| `sock:unwait_writable()` | Cancels the write wait on the descriptor; called by `closew`. |
| `sock.rcvdeadl`, `sock.snddeadl` | The timeouts stored by `rcvtimeo` and `sndtimeo`. |
