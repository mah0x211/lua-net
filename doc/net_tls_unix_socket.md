# net.tls.unix.Socket

defined in [net.tls.unix](../lib/tls/unix.lua) module and inherits from the [net.unix.Socket](net_unix_socket.md) and [net.tls.Socket](net_tls_socket.md) classes.


## Methods that cannot be used in net.tls.unix.Socket

file descriptors cannot be passed over a TLS connection.

- `sock:sendfd()` and `sock:recvfd()` always return `nil, err` with
  `EOPNOTSUPP` and do not touch the socket.
- `sock:sendfdsync()` and `sock:recvfdsync()` never transfer a descriptor.
  They first go through the common synchronized-call handling, so they may
  return its result instead of `EOPNOTSUPP`, such as `nil, err` with
  `EBADF` on a closed socket, `nil, err` with `EOPNOTSUPP` on standard
  Lua 5.1, or `nil, nil, true` when waiting for the lock times out.

```lua
local unix = require('net.stream.unix')
local server = assert(unix.server.new('tls.sock', {
    cert = 'server.crt',
    key = 'server.key',
}))
assert(server:listen())
local client = assert(unix.client.new('tls.sock', {
    servername = 'localhost',
    tlscfg = {
        cafile = 'ca.crt',
    },
}))
local spare = assert(unix.pair())
-- the call fails at once; no handshake or I/O takes place
local len, err = client:sendfd(spare[1]:fd())
assert(len == nil and tostring(err):find('EOPNOTSUPP'))
client:close()
server:close()
spare[1]:close()
spare[2]:close()
os.remove('tls.sock')
```
