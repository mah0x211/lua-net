# net.tls.stream.Socket

defined in [net.tls.stream](../lib/tls/stream.lua) module and inherits from the [net.stream.Socket](net_stream_socket.md) and [net.tls.Socket](net_tls_socket.md) classes.


## len, err, timeout = sock:sendfile( fd, bytes [, offset] )

send a file over the TLS connection.  The arguments and results are the same
as [net.stream.Socket:sendfile](net_stream_socket.md#len-err-timeout--socksendfile-fd-bytes--offset-):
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

```lua
local gpoll = require('gpoll')
local inet = require('net.stream.inet')
-- an event loop normally drives both ends of a connection. this poller
-- yields instead of waiting, so that two coroutines can take turns
local function yield(fd)
    coroutine.yield()
    return fd
end
gpoll.set_poller({
    wait_readable = yield,
    wait_writable = yield,
})

local server = assert(inet.server.new('127.0.0.1', 0, {
    tlscfg = {
        cert = 'server.crt',
        key = 'server.key',
    },
}))
assert(server:listen())
local port = server:getsockname():port()
local file = assert(io.open('data.txt', 'w+'))
assert(file:write('hello sendfile'))
assert(file:flush())

local function serve()
    local peer = assert(server:accept())
    assert(peer:read() == 'sendf')
    assert(peer:close())
end

local function connect()
    local sock = assert(inet.client.new('127.0.0.1', port, {
        servername = 'localhost',
        tlscfg = {
            cafile = 'ca.crt',
        },
    }))
    -- send 5 bytes from offset 6; they are read from the file and encrypted
    local len, err, timeout = sock:sendfile(file, 5, 6)
    assert(len == 5 and err == nil and not timeout, err)
    assert(sock:close())
end

-- resume each coroutine in turn until both have finished
local tasks = {
    coroutine.create(serve),
    coroutine.create(connect),
}
while #tasks > 0 do
    for i = #tasks, 1, -1 do
        assert(coroutine.resume(tasks[i]))
        if coroutine.status(tasks[i]) == 'dead' then
            table.remove(tasks, i)
        end
    end
end
gpoll.set_poller() -- restore the default poller
file:close()
os.remove('data.txt')
server:close()
```
