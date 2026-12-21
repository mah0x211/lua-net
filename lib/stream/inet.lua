--
-- Copyright (C) 2016-2022 Masatoshi Fukunaga
--
-- Permission is hereby granted, free of charge, to any person obtaining a copy
-- of this software and associated documentation files (the "Software"), to deal
-- in the Software without restriction, including without limitation the rights
-- to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
-- copies of the Software, and to permit persons to whom the Software is
-- furnished to do so, subject to the following conditions:
--
-- The above copyright notice and this permission notice shall be included in
-- all copies or substantial portions of the Software.
--
-- THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
-- IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
-- FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
-- AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
-- LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
-- OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
-- THE SOFTWARE.
--
-- lib/stream/inet.lua
-- lua-net
-- Created by Masatoshi Teruya on 16/05/16.
--
-- assign to local
local is_boolean = require('lauxhlib.is').bool
local is_string = require('lauxhlib.is').str
local is_table = require('lauxhlib.is').table
local is_finite = require('lauxhlib.is').finite
local is_int = require('lauxhlib.is').int
local poll_wait_writable = require('gpoll').wait_writable
local deadline_pool = require('net.deadline')
local acquire_deadline = deadline_pool.acquire
local release_deadline = deadline_pool.release
local tls_server = require('net.tls.server')
local tls_client = require('net.tls.client')
local tls_connect = require('net.tls.context').connect
local socket = require('net.socket')
local socket_wrap = socket.wrap
local socket_connect_inet = socket.connect_inet
local socket_bind_inet = socket.bind_inet
local getaddrinfo = require('net.addrinfo').getaddrinfo
local tls_stream_inet = require('net.tls.stream.inet')

local DEFAULT_CONNECT_TIMEOUT = 30 -- seconds

--- inet_stream_connect
--- Non-blocking connect to (host, port) as an AF_INET or AF_INET6
--- SOCK_STREAM socket.
--- The host is resolved here so that every resolved address can be tried:
--- a non-blocking connect completes asynchronously, and when the outcome is
--- a failure the next resolved address is attempted instead of giving up.
--- @param host string?
--- @param port string|integer
--- @param sec number?
--- @return socket? sock
--- @return any err
--- @return boolean? timeout
--- @return addrinfo? ai
local function inet_stream_connect(host, port, sec)
    -- the deadline is one budget for the whole call, shared by every
    -- resolved address rather than a per-address timeout. Name resolution
    -- counts against it but cannot be interrupted. It starts before any
    -- Socket wrapper exists, so this constructor uses the deadline pool
    -- directly.
    local deadline = acquire_deadline(sec or DEFAULT_CONNECT_TIMEOUT)
    local addrs, err = getaddrinfo(host, port, {
        socktype = 'stream',
        protocol = 'tcp',
    })
    if err then
        release_deadline(deadline)
        return nil, err
    end

    for _, ai in ipairs(addrs) do
        local done = deadline:is_done()
        if done then
            release_deadline(deadline)
            return nil, nil, true
        end

        local sock, cerr, again = socket_connect_inet(ai)
        if not sock then
            -- socket creation or the synchronous phase of connect() failed;
            -- keep the error and try the next resolved address
            err = cerr
        elseif not again then
            -- completed synchronously
            release_deadline(deadline)
            return sock, nil, nil, sock:getpeername()
        else
            -- non-blocking connect in progress; wait for writability within
            -- the remaining budget and read SO_ERROR to confirm the outcomes
            done, sec = deadline:is_done()
            if done then
                sock:close()
                release_deadline(deadline)
                return nil, nil, true
            end

            local ok, timeout
            ok, cerr, timeout = poll_wait_writable(sock:fd(), sec)
            if timeout then
                -- deadline expired while waiting for writability
                sock:close()
                release_deadline(deadline)
                return nil, nil, true
            elseif cerr then
                err = cerr
            elseif ok then
                cerr, err = sock:error()
                if cerr then
                    err = cerr
                elseif not err then
                    -- connect completed successfully
                    release_deadline(deadline)
                    return sock, nil, nil, sock:getpeername()
                end
            end

            -- asynchronous failure (e.g. ECONNREFUSED); keep the error
            -- and try the next resolved address
            sock:close()
        end
    end

    release_deadline(deadline)
    return nil, err
end

--- inet_stream_bind
--- Bind an AF_INET or AF_INET6 SOCK_STREAM socket to (host, port), applying
--- reuseaddr / reuseport as requested.
--- @param host string?
--- @param port string|integer?
--- @param reuseaddr boolean?
--- @param reuseport boolean?
--- @return socket? sock
--- @return any err
--- @return addrinfo? ai
local function inet_stream_bind(host, port, reuseaddr, reuseport)
    local sock, err = socket_bind_inet(host, port, {
        socktype = 'stream',
        protocol = 'tcp',
        reuseaddr = reuseaddr,
        reuseport = reuseport,
    })
    if not sock then
        return nil, err
    end
    return sock, nil, sock:getsockname()
end

--- @class net.stream.inet.Socket : net.stream.Socket
local Socket = require('metamodule').new.Socket({}, 'net.stream.Socket')

--- @class net.stream.inet.Client : net.stream.inet.Socket
local Client = require('metamodule').new.Client({}, 'net.stream.inet.Socket')

--- @class net.stream.inet.Server : net.stream.Server
local Server = {}

--- new_connection
--- @protected
--- @param sock socket
--- @return net.stream.inet.Socket sock
--- @return any err
function Server:new_connection(sock)
    return Socket(sock)
end

Server = require('metamodule').new.Server(Server, 'net.stream.Server')

--- new_client
--- @param host string?
--- @param port string|integer
--- @param opts table<string, any>?
--- @return (net.stream.inet.Client|net.tls.stream.inet.Client)? sock
--- @return any err
--- @return boolean? timeout
--- @return addrinfo? ai
local function new_client(host, port, opts)
    local tls
    local servername

    if opts == nil then
        opts = {}
    elseif not is_table(opts) then
        error('opts must be table', 2)
    elseif opts.deadline ~= nil and not is_finite(opts.deadline) then
        error('opts.deadline must be finite number', 2)
    elseif opts.tlscfg ~= nil and not is_table(opts.tlscfg) then
        error('opts.tlscfg must be table', 2)
    elseif opts.tlscfg and opts.tlscfg.bufcap ~= nil and
        not is_int(opts.tlscfg.bufcap) then
        error('opts.tlscfg.bufcap must be integer', 2)
    elseif opts.tlscfg and opts.tlscfg.cafile ~= nil and
        not is_string(opts.tlscfg.cafile) then
        error('opts.tlscfg.cafile must be string', 2)
    elseif opts.tlscfg and opts.tlscfg.capath ~= nil and
        not is_string(opts.tlscfg.capath) then
        error('opts.tlscfg.capath must be string', 2)
        -- net.tls.context.connect receives the verify_* options only after
        -- the connection is made, so check them before connecting
    elseif opts.tlscfg and opts.tlscfg.verify_name ~= nil and
        not is_boolean(opts.tlscfg.verify_name) then
        error('opts.tlscfg.verify_name must be boolean', 2)
    elseif opts.tlscfg and opts.tlscfg.verify_time ~= nil and
        not is_boolean(opts.tlscfg.verify_time) then
        error('opts.tlscfg.verify_time must be boolean', 2)
    elseif opts.tlscfg and opts.tlscfg.verify_cert ~= nil and
        not is_boolean(opts.tlscfg.verify_cert) then
        error('opts.tlscfg.verify_cert must be boolean', 2)
    elseif opts.tlscfg then
        -- resolve the servername locally; writing the fallback back into
        -- the caller's opts table would be a visible side effect
        if opts.servername == nil then
            servername = host
        elseif not is_string(opts.servername) then
            error('opts.servername must be string', 2)
        else
            servername = opts.servername
        end

        -- create tls client context
        local ctx, err = tls_client({
            cert = opts.tlscfg.cert,
            key = opts.tlscfg.key,
            protocol = opts.tlscfg.protocol,
            ciphers = opts.tlscfg.ciphers,
            alpn = opts.tlscfg.alpn,
            cache = opts.tlscfg.cache,
            verify_depth = opts.tlscfg.verify_depth,
            cafile = opts.tlscfg.cafile,
            capath = opts.tlscfg.capath,
            crls = opts.tlscfg.crls,
        })
        if err then
            return nil, err
        end
        tls = ctx
    end

    local sock, err, timeout, ai =
        inet_stream_connect(host, port, opts.deadline)
    if sock then
        if tls then
            local ctx
            ctx, err = tls_connect(tls, sock:fd(), {
                host = host,
                port = port,
                servername = servername,
                verify_name = opts.tlscfg.verify_name,
                verify_time = opts.tlscfg.verify_time,
                verify_cert = opts.tlscfg.verify_cert,
                bufcap = opts.tlscfg.bufcap,
            })
            if not ctx then
                sock:close()
                return nil, err
            end
            return tls_stream_inet.Client(sock, ctx), nil, nil, ai
        end
        return Client(sock), nil, nil, ai
    end

    return nil, err, timeout
end

--- new_server
--- @param host string?
--- @param port string|integer?
--- @param opts table<string, any>?
--- @return (net.stream.inet.Server|net.tls.stream.inet.Server)? server
--- @return any err
--- @return addrinfo? ai
local function new_server(host, port, opts)
    local tls

    if opts == nil then
        opts = {}
    elseif not is_table(opts) then
        error('opts must be table', 2)
    elseif opts.reuseaddr ~= nil and not is_boolean(opts.reuseaddr) then
        error('opts.reuseaddr must be boolean', 2)
    elseif opts.reuseport ~= nil and not is_boolean(opts.reuseport) then
        error('opts.reuseport must be boolean', 2)
    elseif opts.tlscfg ~= nil and not is_table(opts.tlscfg) then
        error('opts.tlscfg must be table', 2)
    elseif opts.tlscfg and opts.tlscfg.bufcap ~= nil and
        not is_int(opts.tlscfg.bufcap) then
        error('opts.tlscfg.bufcap must be integer', 2)
    elseif opts.tlscfg then
        -- create tls server context
        local ctx, err = tls_server({
            cert = opts.tlscfg.cert,
            key = opts.tlscfg.key,
            protocol = opts.tlscfg.protocol,
            ciphers = opts.tlscfg.ciphers,
            alpn = opts.tlscfg.alpn,
            session_timeout = opts.tlscfg.session_timeout,
            cache = opts.tlscfg.cache,
            prefer_client_ciphers = opts.tlscfg.prefer_client_ciphers,
            verify_mode = opts.tlscfg.verify_mode,
            verify_depth = opts.tlscfg.verify_depth,
            cafile = opts.tlscfg.cafile,
            capath = opts.tlscfg.capath,
            crls = opts.tlscfg.crls,
            sni_callback = opts.tlscfg.sni_callback,
        })
        if err then
            return nil, err
        end
        tls = ctx
    end

    local sock, err, ai = inet_stream_bind(host, port, opts.reuseaddr,
                                           opts.reuseport)
    if sock then
        if tls then
            return tls_stream_inet.Server(sock, tls, opts.tlscfg.bufcap), nil,
                   ai
        end
        return Server(sock), nil, ai
    end

    return nil, err
end

--- wrap
--- @param fd integer
--- @return net.stream.inet.Socket? sock
--- @return any err
local function wrap(fd)
    local sock, err = socket_wrap(fd)

    if err then
        return nil, err
    end

    return Socket(sock)
end

return {
    wrap = wrap,
    client = {
        new = new_client,
    },
    server = {
        new = new_server,
    },
}
