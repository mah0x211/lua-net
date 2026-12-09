# net.tls.stream.Socket

defined in [net.tls.stream](../lib/tls/stream.lua) module and inherits from the [net.stream.Socket](net_stream_socket.md) and [net.tls.Socket](net_tls_socket.md) classes.


## len, err, timeout = sock:sendfile( fd, bytes [, offset] )

send a file over the TLS connection.  The arguments and results are the same
as [net.stream.Socket:sendfile](net_stream_socket.md#len-err-timeout--socksendfile-fd-bytes--offset):
the TLS version reads the file with `pread(2)` and encrypts the bytes through
`SSL_write` instead of using the native `sendfile`.

**Parameters**

- `fd:integer|file*`: file descriptor or open Lua file handle.  A pathname is
  not accepted.
- `bytes:integer`: how many bytes of the file should be sent. must be a positive number; `0` or negative values return `0, err` with an `EINVAL` error object.
- `offset:integer`: specifies where to begin in the file (default 0).

**Returns**

- `len:integer`: number of bytes sent. Always a number: check `err` for the outcome; `len` reports how many bytes were accepted before a failure (`0` when none were).
- `err:error`: error object.
- `timeout:boolean`: true if the operation has timed out before the requested bytes were fully sent; `len` still reports the bytes accepted so far.

**NOTE:** If the file holds fewer bytes than requested, the bytes actually
sent are returned without a timeout indication.

**NOTE:** each step reads at most 16KB, one TLS record, from the file at the
current position.  A step that has to wait for the socket is repeated by
reading the same range of the file again, because OpenSSL requires an
interrupted write to be repeated with the same data (see
[SSL_write(3)](https://docs.openssl.org/master/man3/SSL_write/)).  This
method keeps no state between calls, so the caller must not shrink or
modify the sent range of the file during the transfer, including while
resending after a timeout.  If the file is changed, the peer can receive
data that differs from the file, or the connection can fail with a TLS error.

**NOTE:** after a timeout, close the connection or resend the remainder in a
single call with `sock:sendfile(fd, bytes - len, offset + len)`; see
[Continuing after a write timeout](net_tls_socket.md#continuing-after-a-write-timeout).
