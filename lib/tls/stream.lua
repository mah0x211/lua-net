--
-- Copyright (C) 2015-2022 Masatoshi Fukunaga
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
-- lib/tls/stream.lua
-- lua-net
-- Created by Masatoshi Teruya on 15/11/15.
--
local tls_ops = require('net.tls')
local bio_drain = tls_ops.bio_drain
local handshake = tls_ops.handshake
local poll_wait = tls_ops.poll_wait

--- @class net.tls.stream.Socket : net.stream.Socket, net.tls.Socket
local Socket = {}

--- sendfile
--- Same contract as net.stream.Socket:sendfile. Each iteration sends at most
--- one TLS record read from the file at the current offset; a call retried
--- after WANT_READ / WANT_WRITE reads the same data again, so the file must
--- not shrink during the transfer.
--- @param fd integer|file*
--- @param bytes integer
--- @param offset integer?
--- @return integer len
--- @return any err
--- @return boolean? timeout
function Socket:sendfile(fd, bytes, offset)
    local deadline = self:get_send_deadline()
    local ok, err, timeout

    -- Share the send deadline between the handshake and the file transfer.
    if not self.handshaked then
        ok, err, timeout = handshake(self, deadline)
        if not ok then
            self:release_deadline(deadline)
            return 0, err, timeout
        end
    end

    local tls, sendfile = self.tls, self.tls.sendfile
    local sent = 0

    if offset == nil then
        offset = 0
    end

    while true do
        local len, want
        len, err, want = sendfile(tls, fd, bytes, offset)
        if not len then
            self:release_deadline(deadline)
            return sent, err
        end
        -- update a bytes sent
        sent = sent + len

        if deadline:is_done() then
            self:release_deadline(deadline)
            return sent, nil, true
        elseif not want then
            -- drain the newly encrypted record(s) to fd
            ok, err, timeout = bio_drain(self, deadline)
            if not ok then
                self:release_deadline(deadline)
                return sent, err, timeout
            elseif len == 0 or len == bytes then
                -- reached end-of-file or sent all requested bytes
                self:release_deadline(deadline)
                return sent
            end
        else
            local eof
            ok, err, timeout, eof = poll_wait(self, want, deadline)
            if not ok and not eof then
                self:release_deadline(deadline)
                return sent, err, timeout
            end
        end

        bytes = bytes - len
        offset = offset + len
    end
end

require('metamodule').new.Socket(Socket, 'net.stream.Socket', 'net.tls.Socket')

--- @class net.tls.server

--- @class net.tls.stream.Server : net.stream.Server, net.tls.stream.Socket
--- @field protected tls net.tls.server
local Server = {}

--- close
--- @return boolean ok
--- @return any err
function Server:close()
    -- dispose io-events
    self:unwait()

    -- NOTE: non server-connection (TLS_SERVER_CONN) should not be closed
    -- self.tls:close()

    return self.sock:close()
end

require('metamodule').new.Server(Server, 'net.stream.Server',
                                 'net.tls.stream.Socket')

