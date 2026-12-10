# net.tls.Socket

defined in [net.tls](../lib/tls.lua) module and inherits from the [net.Socket](net_socket.md) class.


## Methods that cannot be used in net.tls.Socket

the following methods always return an error.

- `sock:closer()`
- `sock:closew()`
- `sock:recvmsg()`
- `sock:recvmsgsync()`
- `sock:sendmsg()`
- `sock:sendmsgsync()`


## About internal IO processing

The IO operations (`sock:handshake()`, `sock:read()` / `sock:recv()`,
`sock:write()` / `sock:send()`, `sock:tls_shutdown()` and `sock:tls_close()`)
drive the non-blocking transport by themselves: while the underlying socket
reports `WANT_READ` / `WANT_WRITE`, they wait for the file descriptor to
become readable / writable and retry internally, so the caller does not
need to repeat the call on those indications.

Every such operation is bounded by a deadline derived from
`sock:rcvtimeo()` / `sock:sndtimeo()` (see [net.Socket](net_socket.md)).
When the corresponding timeout is unset or zero, the library defaults apply
(currently `330` seconds for receive-side operations and `960` seconds for
send-side operations); once the deadline elapses, the operation returns
with the `timeout` indication instead of looping forever.

### Continuing after a write timeout

TLS encrypts plaintext in whole records before handing them to the
transport. When `sock:write()` / `sock:send()` (or `sock:writesync()` /
`sock:sendsync()`, which call them) returns with the `timeout` indication,
a record may still be queued inside OpenSSL while its plaintext is not
counted in the returned `len`. OpenSSL requires a write interrupted this way
to be repeated with the same data (see
[SSL_write(3)](https://docs.openssl.org/master/man3/SSL_write/)), so this
library passes that requirement on to the caller. After a write timeout,
either:

- close the connection, or
- resend the whole unsent remainder `str:sub(len + 1)` in a single call;
  appending more data after the remainder is allowed.

Do not split the remainder into smaller writes and do not write other data
instead: a shorter write can fail with a fatal TLS error, and other data
lets the queued record reach the peer in its place. Unlike a plain socket,
part of `str` may reach the peer even when `len` is `0`. After a write
returns an error, close the connection.

See the [TLS compatibility notes](net_tls.md#tls-compatibility-notes) for
ALPN negotiation and renegotiation policy.

## protocol, err = sock:get_alpn()

Returns the protocol negotiated via ALPN after the handshake, or no values
if none was negotiated. Returns `nil, err` with an `EINVAL` error object
after the SSL object has been released by a completed shutdown or close.


## ok, err, timeout = sock:close()

close the socket after closing the tls context.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.


## ok, err, timeout, eof = sock:poll_wait( want [, sec] )

wait until the file descriptor is readable or writable.

this method is intended for subclasses that drive the TLS state machine themselves. it does not validate `sec`; the caller must pass `nil` or a finite non-negative number.

**Parameters**

- `want:integer`: [required file descriptor state](net_tls.md#required-file-descriptor-states).
- `sec:number?`: timeout seconds; defaults to the deadline derived from `sock:rcvtimeo()` / `sock:sndtimeo()` when `nil`.

**Returns**

- `ok:boolean`: `true` when the wanted state became ready.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.
- `eof:boolean`: `true` if the memory-BIO transport observed end-of-file.


## ok, err, timeout = sock:handshake()

it is only necessary to call this method if you need to guarantee that the handshake has completed, as both `sock:recv()` and `sock:send()` will calls this method if necessary.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.


## ok, err, timeout = sock:tls_shutdown()

performs the graceful tls shutdown (`close_notify` exchange; with memory
BIOs the final `close_notify` ciphertext is drained to the socket). the tls
context is kept alive; follow up with `sock:tls_close()` to dispose of it.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.


## ok, err, timeout = sock:tls_close()

performs `sock:tls_shutdown()` and then disposes of the tls context
associated with the socket. the context is disposed even if the graceful
shutdown fails or times out; the failure is reported through the return
values.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.


## str, err, timeout = sock:read( [bufsize] )

read a message from a socket.

**Parameters**

- `bufsize:integer`: working buffer size of receive operation. must be a positive number; `0` or negative values return `nil, err` with an `EINVAL` error object. (default: `BUFSIZ`, the size of `stdio.h` buffers)

**Returns**

- `str:string`: message string.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.

**NOTE:** all return values will be nil if closed by peer.


## str, err, timeout = sock:recv( [bufsize] )

equivalant to `sock:read( [bufsize] )`.


## len, err, timeout = sock:write( str )

write a message to a socket.

**Parameters**

- `str:string`: message string.

**Returns**

- `len:integer`: the number of bytes written. Always a number: check `err` for the outcome; `len` reports how many bytes were accepted before a failure (`0` when none were).
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out; `len` still reports the bytes accepted so far.

**NOTE:** after a timeout, close the connection or resend `str:sub(len + 1)` as a whole; see [Continuing after a write timeout](#continuing-after-a-write-timeout).


## len, err, timeout = sock:send( str )

equivalant to `sock:write( str )`.
