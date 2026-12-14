# net.tls.server

defined in the native [net.tls.server](../src/tls_server.c) module.

The module returns its constructor function directly. A `net.tls.server`
userdata holds a fully configured server `SSL_CTX`: it has no methods and
cannot be changed after it is created. Applications use it as the return
value of the `sni_callback` option of a TLS server, to select the
certificate and the verification policy for the requested hostname; see
[net.tls.stream.Server](net_tls_stream_server.md).


## server, err = new_server( opts )

**Parameters**

- `opts:table`: TLS options of a server. They are the `tlscfg` options of
  [net.stream.inet.Server](net_stream_inet_server.md) except `bufcap`: the
  buffers of a connection are allocated when the server accepts it, before
  the `sni_callback` runs, so their size is the `tlscfg.bufcap` of the server
  that accepted the connection. `cert` and `key` are required: omitting
  either, or passing a value of the wrong type, raises an error.

**Returns**

- `server:net.tls.server`: `net.tls.server` userdata.
- `err:error`: error object when the context cannot be created, for example
  when the certificate or the key cannot be loaded.

```lua
local gpoll = require('gpoll')
local inet = require('net.stream.inet')
local new_server = require('net.tls.server')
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

-- the TLS settings for the hostname localhost; a real deployment would load
-- a different certificate for each name
local vhost = assert(new_server({
    cert = 'server.crt',
    key = 'server.key',
}))
local requested
local server = assert(inet.server.new('127.0.0.1', 0, {
    tlscfg = {
        cert = 'server.crt',
        key = 'server.key',
        sni_callback = function(hostname)
            requested = hostname
            if hostname == 'localhost' then
                return vhost
            end
            -- returning nil keeps the default settings
        end,
    },
}))
assert(server:listen())
local port = server:getsockname():port()

local function serve()
    local peer = assert(server:accept())
    assert(peer:read() == 'hello')
    assert(peer:close())
end

local function connect()
    local sock = assert(inet.client.new('127.0.0.1', port, {
        servername = 'localhost',
        tlscfg = {
            cafile = 'ca.crt',
        },
    }))
    assert(sock:write('hello') == 5)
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
server:close()
assert(requested == 'localhost')
```
