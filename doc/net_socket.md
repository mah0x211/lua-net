# net.Socket

defined in [net](../net.lua) module. `net.Socket` is the root class of other class hierarchies.

**NOTE:** the setter form of the socket-option methods below — those
accepting an optional value argument — returns the value that was in
effect before the change.

Read and write operations retry temporary I/O failures internally and wait
using a deadline. When `rcvtimeo` / `sndtimeo` is unset or zero, the library
uses 330 seconds for receive-side operations and 960 seconds for send-side
operations. These defaults also apply to the corresponding lock waits.

Synchronized APIs (`syncread`, `syncwrite`, and methods ending in `sync`)
are supported on Lua 5.2 or later and LuaJIT. On standard Lua 5.1, they
return `nil, err` with `EOPNOTSUPP` without acquiring a lock or executing
the operation, including when the socket is closed. Standard Lua 5.1
cannot yield through the protected call used to release the lock on errors.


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


## deadline, sec = sock:new_recv_deadline( [sec] )

create a new receive deadline from the specified timeout in seconds. If
`sec` is omitted or `nil`, use the configured receive timeout. An unset or
zero configured timeout uses the library default of 330 seconds.

This method does not change the socket's configured timeout. An explicit
`sec` of `0` creates an already-elapsed deadline.

**Parameters**

- `sec:number`: optional timeout in seconds.

**Returns**

- `deadline:time.clock.deadline`: a new deadline object.
- `sec:number`: the timeout used to create the deadline.


## deadline, sec = sock:get_recv_deadline()

create a new deadline using the configured receive timeout. Equivalent to
`sock:new_recv_deadline()` with no arguments; the same default timeout and
return values apply.


## deadline, sec = sock:new_send_deadline( [sec] )

create a new send deadline from the specified timeout in seconds. If
`sec` is omitted or `nil`, use the configured send timeout. An unset or
zero configured timeout uses the library default of 960 seconds.

This method does not change the socket's configured timeout. An explicit
`sec` of `0` creates an already-elapsed deadline.

**Parameters**

- `sec:number`: optional timeout in seconds.

**Returns**

- `deadline:time.clock.deadline`: a new deadline object.
- `sec:number`: the timeout used to create the deadline.


## deadline, sec = sock:get_send_deadline()

create a new deadline using the configured send timeout. Equivalent to
`sock:new_send_deadline()` with no arguments; the same default timeout and
return values apply.


## sec, err = sock:linger( [sec] )

get the `SO_LINGER` value, or change that value to an argument value.

**Parameters**

- `sec:integer`: if sec >= 0 then enable `SO_LINGER` option, or else disabled this option.

**Returns**

- `sec:integer`: value of the `SO_LINGER`, or `-1` when linger is disabled.
- `err:error`: error object.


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
  type = string, data = integer|string|integer[] }`.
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
