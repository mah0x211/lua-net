# net.stream.inet.Socket

defined in [net.stream.inet](../lib/stream/inet.lua) module and inherits from the [net.stream.Socket](net_stream_socket.md) class.


## sock, err = inet.wrap( fd )

create an instance of `net.stream.inet.Socket` from specified socket file descriptor.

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

- `sock:net.stream.inet.Socket`: instance of `net.stream.inet.Socket`.
- `err:error`: error object.

