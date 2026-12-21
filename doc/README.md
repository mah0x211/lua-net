# lua-net module API Reference


## API stability

The APIs described in these documents fall into the following groups.
Applications should use public APIs only: the other groups are not covered
by backward compatibility.

- **Public**: the modules and classes listed under [Libraries](#libraries)
  and [Classes](#classes), with the functions, methods, and options
  described in their documents, except those in an *Internal methods*
  section.
- **Protected**: methods and instance fields listed as protected in the
  *Internal methods* section of a class document. The classes of this
  library use them and may redefine the methods. Applications should not
  call, redefine, read, or assign them; they may change or be removed in any
  release.
- **Private**: methods and instance fields listed as private in the
  *Internal methods* section of a class document. Only the class that
  defines them uses them. Applications should not call, read, or assign
  them; they may change or be removed in any release.
- **Internal modules**: the native modules listed under
  [Internal modules](#internal-modules), and any native module that these
  documents do not describe, such as `net.tls.client`. They implement the
  public classes and are not intended for direct use; they may change or be
  removed in any release. Their examples are a reference for developing
  this library.

## Option tables

The modules implemented in C (`net.addrinfo`, `net.socket`, `net.tls.cache`,
`net.tls.client`, `net.tls.context` and `net.tls.server`) read an option table
and the tables nested in it without invoking metamethods. They use only the
fields that the table itself holds, ignore a field that only `__index`
provides, and run none of the caller's code while reading them. The cmsg
descriptors passed to `sendmsg()` are read the same way. The modules written
in Lua, such as `net.stream.inet`, read their option tables with ordinary
indexing.

## Libraries

- [net.addrinfo](addrinfo.md)
- [net.device](device.md)
- [net.openssl](net_openssl.md)
- [net.tls.cache](net_tls_cache.md)
- [net.tls.server](net_tls_server.md)

## Classes

- [net.scm_rights](net_scm_rights.md)
- [net.Socket](net_socket.md)
- [net.unix.Socket](net_unix_socket.md)
- [net.stream.Socket](net_stream_socket.md)
    - [net.stream.inet.Socket](net_stream_inet_socket.md)
        - [net.stream.inet.Client](net_stream_inet_client.md)
    - [net.stream.unix.Socket](net_stream_unix_socket.md)
        - [net.stream.unix.Client](net_stream_unix_client.md)
    - [net.stream.Server](net_stream_server.md)
        - [net.stream.inet.Server](net_stream_inet_server.md)
        - [net.stream.unix.Server](net_stream_unix_server.md)
- [net.dgram.Socket](net_dgram_socket.md)
    - [net.dgram.inet.Socket](net_dgram_inet_socket.md)
    - [net.dgram.unix.Socket](net_dgram_unix_socket.md) (also inherits from [net.unix.Socket](net_unix_socket.md))
- [net.tls.Socket](net_tls_socket.md)
    - [net.tls.unix.Socket](net_tls_unix_socket.md)
    - [net.tls.stream.Socket](net_tls_stream_socket.md)
        - [net.tls.stream.inet.Socket](net_tls_stream_inet_socket.md)
            - [net.tls.stream.inet.Client](net_tls_stream_inet_client.md)
        - [net.tls.stream.unix.Socket](net_tls_stream_unix_socket.md)
            - [net.tls.stream.unix.Client](net_tls_stream_unix_client.md)
        - [net.tls.stream.Server](net_tls_stream_server.md)
            - [net.tls.stream.inet.Server](net_tls_stream_inet_server.md)
            - [net.tls.stream.unix.Server](net_tls_stream_unix_server.md)

## Internal modules

- [net.socket](socket.md)
- [net.tls.context constants and helpers](net_tls.md)
