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
-- lib/stream.lua
-- lua-net
-- Created by Masatoshi Teruya on 15/11/15.
--
-- assign to local
local errorf = require('error').format
local is_finite = require('lauxhlib.is').finite

--- @class net.stream.Socket : net.Socket
local Socket = {}

-- validate the accept timeout; nil sec keeps the indefinite wait
local function check_accept_sec(sec)
    if sec ~= nil and not is_finite(sec) then
        error('sec must be finite number', 3)
    end
end

--- acceptconn
--- @return boolean enabled
--- @return any err
function Socket:acceptconn()
    return self.sock:acceptconn()
end

--- oobinline
--- @param enable boolean?
--- @return boolean enabled
--- @return any err
function Socket:oobinline(enable)
    return self.sock:oobinline(enable)
end

--- keepalive
--- @param enable boolean?
--- @return boolean enabled
--- @return any err
function Socket:keepalive(enable)
    return self.sock:keepalive(enable)
end

--- tcpnodelay
--- @param enable boolean?
--- @return boolean enabled
--- @return any err
function Socket:tcpnodelay(enable)
    return self.sock:tcpnodelay(enable)
end

--- tcpcork
--- @param enable boolean?
--- @return boolean enabled
--- @return any err
function Socket:tcpcork(enable)
    return self.sock:tcpcork(enable)
end

--- tcpkeepalive
--- @param sec integer?
--- @return integer? sec
--- @return any err
function Socket:tcpkeepalive(sec)
    return self.sock:tcpkeepalive(sec)
end

--- tcpkeepintvl
--- @param sec integer?
--- @return integer? sec
--- @return any err
function Socket:tcpkeepintvl(sec)
    return self.sock:tcpkeepintvl(sec)
end

--- tcpkeepcnt
--- @param cnt integer?
--- @return integer? cnt
--- @return any err
function Socket:tcpkeepcnt(cnt)
    return self.sock:tcpkeepcnt(cnt)
end

--- sendfile
--- @param fd integer
--- @param bytes integer
--- @param offset integer?
--- @return integer? len
--- @return any err
--- @return boolean? timeout
function Socket:sendfile(fd, bytes, offset)
    local sock, sendfile = self.sock, self.sock.sendfile
    local deadline
    local sent = 0

    if offset == nil then
        offset = 0
    end

    while true do
        local len, err, again = sendfile(sock, fd, bytes, offset)

        if not len then
            self:release_deadline(deadline)
            return sent, err
        end
        -- update a bytes sent
        sent = sent + len

        if not again then
            self:release_deadline(deadline)
            return sent, err
        end

        deadline = deadline or self:get_send_deadline()
        local done, sec = deadline:is_done()
        if done then
            self:release_deadline(deadline)
            return sent, nil, true
        end

        -- wait until writable
        local ok, perr, timeout = self:wait_writable(sec)
        if not ok then
            self:release_deadline(deadline)
            return sent, perr, timeout
        end

        bytes = bytes - len
        offset = offset + len
    end
end

--- sendfilesync
--- @param fd integer
--- @param bytes integer
--- @param offset integer?
--- @return integer? len
--- @return any err
--- @return boolean? timeout
function Socket:sendfilesync(fd, bytes, offset)
    return self:syncwrite(self.sendfile, fd, bytes, offset)
end

Socket = require('metamodule').new.Socket(Socket, 'net.Socket')

--- @class net.stream.Server : net.stream.Socket
local Server = {}

--- new_connection
--- @protected
--- @param sock socket
--- @return net.stream.Socket
--- @return any err
function Server:new_connection(sock)
    return Socket(sock)
end

--- listen
--- @param backlog integer
--- @return boolean ok
--- @return any err
function Server:listen(backlog)
    return self.sock:listen(backlog)
end

--- accept
--- @param with_ai? boolean
--- @param sec? number timeout seconds; omitted waits indefinitely
--- @return net.stream.Socket? sock
--- @return any err
--- @return boolean? timeout
--- @return addrinfo? ai
function Server:accept(with_ai, sec)
    local sock, accept = self.sock, self.sock.accept
    local deadline
    check_accept_sec(sec)

    while true do
        local csock, err, again, ai = accept(sock, with_ai)
        if csock then
            self:release_deadline(deadline)
            local newsock
            newsock, err = self:new_connection(csock)
            if err then
                return nil, err
            end
            return self:accepted(newsock, ai)
        elseif not again then
            self:release_deadline(deadline)
            return nil, err
        end

        -- wait until readable
        if sec ~= nil then
            deadline = deadline or self:new_recv_deadline(sec)
            local done
            done, sec = deadline:is_done()
            if done then
                self:release_deadline(deadline)
                return nil, nil, true
            end
        end

        local ok, timeout
        ok, err, timeout = self:wait_readable(sec)
        if timeout then
            self:release_deadline(deadline)
            if deadline then
                return nil, nil, true
            end
            return nil, errorf('timeout occurred without a deadline')
        elseif not ok then
            self:release_deadline(deadline)
            return nil, err
        end
    end
end

--- accepted
--- @protected
--- @param sock net.stream.Socket
--- @param ai addrinfo?
--- @return net.stream.Socket? csock
--- @return any err
--- @return boolean? timeout
--- @return addrinfo? ai
function Server:accepted(sock, ai)
    return sock, nil, nil, ai
end

--- acceptfd
--- @param with_ai? boolean
--- @param sec? number timeout seconds; omitted waits indefinitely
--- @return integer? fd
--- @return any err
--- @return boolean? timeout
--- @return addrinfo? ai
function Server:acceptfd(with_ai, sec)
    local sock, acceptfd = self.sock, self.sock.acceptfd
    local deadline
    check_accept_sec(sec)

    while true do
        local fd, err, again, ai = acceptfd(sock, with_ai)
        if fd then
            self:release_deadline(deadline)
            return fd, nil, nil, ai
        elseif not again then
            self:release_deadline(deadline)
            return nil, err
        end

        -- wait until readable
        if sec ~= nil then
            deadline = deadline or self:new_recv_deadline(sec)
            local done
            done, sec = deadline:is_done()
            if done then
                self:release_deadline(deadline)
                return nil, nil, true
            end
        end

        local ok, timeout
        ok, err, timeout = self:wait_readable(sec)
        if timeout then
            self:release_deadline(deadline)
            if deadline then
                return nil, nil, true
            end
            return nil, errorf('timeout occurred without a deadline')
        elseif not ok then
            self:release_deadline(deadline)
            return nil, err
        end
    end
end

require('metamodule').new.Server(Server, 'net.stream.Socket')
