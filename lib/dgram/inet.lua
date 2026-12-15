--
-- Copyright (C) 2015 Masatoshi Teruya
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
-- lib/dgram/inet.lua
-- lua-net
-- Created by Masatoshi Teruya on 15/11/15.
--
-- assign to local
local assert = assert
local type = type
local ipairs = ipairs
local ENOTCONN = require('errno').ENOTCONN
local poll_sleep = require('gpoll').sleep
local getaddrinfo = require('net.addrinfo').getaddrinfo
local socket = require('net.socket')
local socket_wrap = socket.wrap
local socket_new_inet = socket.new_inet

--- getaddrinfo_dgram
--- @param host string
--- @param port string|integer
--- @param passive boolean?
--- @return addrinfo[]? ais
--- @return any err
local function getaddrinfo_dgram(host, port, passive)
    return getaddrinfo(host, port, {
        family = 'inet',
        socktype = 'dgram',
        protocol = 'udp',
        passive = passive,
    })
end

--- wait_connected waits until a connect() left in progress completes.
--- A UDP socket is writable while it is still connecting, so writability
--- does not signal completion. The outcome is read from SO_ERROR (failure)
--- and getpeername() (success), sleeping between checks with a doubling
--- interval that never runs past the deadline.
--- @param sock net.socket
--- @param deadline time.clock.deadline
--- @return boolean ok
--- @return any soerr the connection to this address failed
--- @return any err
--- @return boolean? timeout
local function wait_connected(sock, deadline)
    local interval = 0.001
    while true do
        local soerr, err = sock:error()
        if err then
            return false, nil, err
        elseif soerr then
            return false, soerr
        end

        local ai
        ai, err = sock:getpeername()
        if ai then
            return true
        elseif err.type ~= ENOTCONN then
            return false, nil, err
        end

        local done, sec = deadline:is_done()
        if done then
            return false, nil, nil, true
        elseif interval < sec then
            sec = interval
        end

        local _
        _, err = poll_sleep(sec)
        if err then
            return false, nil, err
        end
        interval = interval * 2
    end
end

--- @class net.dgram.inet.Socket : net.dgram.Socket
local Socket = {}

--- connect
--- @param host string
--- @param port string|integer
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
--- @return addrinfo? ai
function Socket:connect(host, port)
    -- one deadline for the whole call, shared by every resolved address.
    -- Name resolution counts against it but cannot be interrupted.
    local deadline = self:get_send_deadline()
    local addrs, err = getaddrinfo_dgram(host, port)
    if err then
        self:release_deadline(deadline)
        return false, err
    end

    local sock = self.sock
    for _, ai in ipairs(addrs) do
        local ok, again
        ok, err, again = sock:connect(ai)
        if ok then
            self:release_deadline(deadline)
            return true, nil, nil, ai
        elseif again then
            local soerr, timeout
            ok, soerr, err, timeout = wait_connected(sock, deadline)
            if ok then
                self:release_deadline(deadline)
                return true, nil, nil, ai
            elseif err or timeout then
                self:release_deadline(deadline)
                return false, err, timeout
            end
            -- the connection to this address failed; try the next one
            err = soerr
        end
    end

    self:release_deadline(deadline)
    return false, err
end

--- bind
--- @param host string
--- @param port string|integer
--- @param opts table<string, any>?
--- @return boolean ok
--- @return any err
--- @return addrinfo? ai
function Socket:bind(host, port, opts)
    if opts == nil then
        opts = {}
    else
        assert(type(opts) == 'table', 'opts must be table')
        assert(opts.reuseaddr == nil or type(opts.reuseaddr) == 'boolean',
               'opts.reuseaddr must be boolean')
        assert(opts.reuseport == nil or type(opts.reuseport) == 'boolean',
               'opts.reuseport must be boolean')
    end

    if opts.reuseaddr then
        local _, err = self.sock:reuseaddr(true)
        if err then
            return false, err
        end
    end

    if opts.reuseport then
        local _, err = self.sock:reuseport(true)
        if err then
            return false, err
        end
    end

    local addrs, err = getaddrinfo_dgram(host, port, true)
    if err then
        return false, err
    end

    local ok
    for _, ai in ipairs(addrs) do
        ok, err = self.sock:bind(ai)
        if ok then
            return true, nil, ai
        end
    end

    return false, err
end

Socket = require('metamodule').new.Socket(Socket, 'net.dgram.Socket')

--- new
--- @return net.dgram.inet.Socket? sock
--- @return any err
local function new()
    local sock, err = socket_new_inet({
        socktype = 'dgram',
        protocol = 'udp',
    })

    if err then
        return nil, err
    end

    return Socket(sock)
end

--- wrap
--- @param fd integer
--- @return net.dgram.inet.Socket? sock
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
    new = new,
}
