--
-- Copyright (C) 2014-2022 Masatoshi Fukunaga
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
--- assign to local
local format = string.format
local tostring = tostring
local new_errno = require('errno').new
--- constants
local WANT_POLLIN = require('net.tls.context').WANT_READ
local WANT_POLLOUT = require('net.tls.context').WANT_WRITE

--- @class net.tls.Socket : net.Socket
--- @field protected handshaked boolean
local Socket = {}

--- bio_fill core: use the caller's deadline object directly instead of
--- creating a fresh one so callers can share their total budget across
--- bio_drain / bio_fill / poll_wait iterations.
--- @param self net.tls.Socket
--- @param deadline time.clock.deadline
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
--- @return boolean? eof
local function bio_fill(self, deadline)
    -- tls_bio is nil after tls_close(); close() is idempotent and may
    -- re-enter this path
    local bio = self.tls_bio
    if not bio then
        return true
    end

    while true do
        if deadline:is_done() then
            return false, nil, true
        end

        local n, err, again, eof = bio:fill()
        if n then
            return true, nil, nil, eof
        elseif not again then
            return false, err, nil, eof
        end

        local done, sec = deadline:is_done()
        if done then
            return false, nil, true
        end

        local ok, timeout
        ok, err, timeout = self:wait_readable(sec)
        if not ok then
            return false, err, timeout
        end
        -- do read again
    end
end

--- bio_fill
--- If sec is omitted, the deadline falls back to rcvtimeo (or the default
--- max timeout when unset) so the EAGAIN path always has a deadline.
--- sec is not validated: the caller passes nil or a finite non-negative
--- number.
--- @private
--- @param sec number?
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
--- @return boolean? eof
function Socket:bio_fill(sec)
    local deadline = self:new_recv_deadline(sec)
    local ok, err, timeout, eof = bio_fill(self, deadline)
    self:release_deadline(deadline)
    return ok, err, timeout, eof
end

--- bio_drain core: same rationale as bio_fill.
--- @param self net.tls.Socket
--- @param deadline time.clock.deadline
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
local function bio_drain(self, deadline)
    -- tls_bio is nil after tls_close(); close() is idempotent and may
    -- re-enter this path
    local bio = self.tls_bio
    if not bio then
        return true
    end

    while true do
        if deadline:is_done() then
            return false, nil, true
        end

        local n, err, again = bio:drain()
        if n then
            if not again then
                return true
            end
            -- partial drain: bytes moved but the socket would block; keep
            -- waiting so the remaining ciphertext is flushed
        elseif not again then
            return false, err
        end

        local done, sec = deadline:is_done()
        if done then
            return false, nil, true
        end

        local ok, timeout
        ok, err, timeout = self:wait_writable(sec)
        if not ok then
            return false, err, timeout
        end
        -- do write again
    end
end

--- bio_drain
--- If sec is omitted, the deadline falls back to sndtimeo (or the default
--- max timeout when unset) so the EAGAIN path always has a deadline.
--- sec is not validated: the caller passes nil or a finite non-negative
--- number.
--- @protected
--- @param sec number?
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
function Socket:bio_drain(sec)
    local deadline = self:new_send_deadline(sec)
    local ok, err, timeout = bio_drain(self, deadline)
    self:release_deadline(deadline)
    return ok, err, timeout
end

--- poll_wait core: caller passes its deadline so bio_drain + bio_fill share
--- one budget instead of each restarting a fresh sec timer.
--- @param self net.tls.Socket
--- @param want integer
--- @param deadline time.clock.deadline
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
--- @return boolean? eof
local function poll_wait(self, want, deadline)
    if want == WANT_POLLIN then
        -- drain any pending encrypted record(s) to fd first (the peer may
        -- be waiting for our outgoing data, e.g. handshake flights), then
        -- fill the buffer with newly received ciphertext(s) from fd.
        local ok, err, timeout = bio_drain(self, deadline)
        if not ok then
            return false, err, timeout
        end
        return bio_fill(self, deadline)
    elseif want == WANT_POLLOUT then
        -- drain the newly encrypted record(s) to fd
        return bio_drain(self, deadline)
    end

    return false,
           new_errno('EINVAL', format('unknown want type %q', tostring(want)))
end

--- poll_wait
--- If sec is omitted, the deadline falls back to rcvtimeo or sndtimeo
--- according to the want direction (or the default max timeout when the
--- corresponding timeout is unset).
--- sec is not validated: the caller passes nil or a finite non-negative
--- number.
--- @protected
--- @param want integer
--- @param sec number?
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
--- @return boolean? eof
function Socket:poll_wait(want, sec)
    local deadline
    if want == WANT_POLLIN then
        deadline = self:new_recv_deadline(sec)
    elseif want == WANT_POLLOUT then
        deadline = self:new_send_deadline(sec)
    end
    local ok, err, timeout, eof = poll_wait(self, want, deadline)
    self:release_deadline(deadline)
    return ok, err, timeout, eof
end

--- closer
--- @return boolean ok
--- @return any err
function Socket:closer()
    -- the tls socket cannot be partially shut down
    -- EOPNOTSUPP: Operation not supported on socket
    return false, new_errno('EOPNOTSUPP')
end

--- closew
--- @return boolean ok
--- @return any err
function Socket:closew()
    -- the tls socket cannot be partially shut down
    -- EOPNOTSUPP: Operation not supported on socket
    return false, new_errno('EOPNOTSUPP')
end

--- tls_shutdown
--- @protected
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
function Socket:tls_shutdown()
    local tls, shutdown = self.tls, self.tls.shutdown
    local deadline = self:get_send_deadline()

    while true do
        local ok, err, want = shutdown(tls)
        local timeout

        if not want then
            if not ok then
                -- shutdown failed
                self:release_deadline(deadline)
                return false, err
            end

            -- shutdown succeeded
            -- the TX BIO may still hold the final close_notify ciphertext;
            -- drain it to the socket.  draining an empty buffer is a no-op.
            ok, err, timeout = bio_drain(self, deadline)
            self:release_deadline(deadline)
            if not ok then
                return false, err, timeout
            end
            return true
        end

        local eof
        ok, err, timeout, eof = poll_wait(self, want, deadline)
        if not ok and not eof then
            self:release_deadline(deadline)
            return false, err, timeout
        end
        -- do shutdown again
    end
end

--- tls_close
--- @protected
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
function Socket:tls_close()
    local ok, err, timeout = self:tls_shutdown()
    -- the TLS context is disposed on every exit path; shutdown failure does
    -- not justify keeping the SSL/BIO objects alive until the GC runs.
    self.tls_bio = nil
    self.tls:close()
    return ok, err, timeout
end

--- close
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
function Socket:close()
    -- dispose io-events
    local ok, err, timeout = self:tls_close()
    if not ok then
        self.sock:close()
        return ok, err, timeout
    end

    return self.sock:close()
end

--- get_alpn
--- Returns the protocol negotiated via ALPN, or nil if none was negotiated.
--- Must be called after the handshake completes.
--- @return string? protocol
function Socket:get_alpn()
    return self.tls:get_alpn()
end

--- get_version
--- Returns the negotiated protocol name; meaningful after the handshake.
--- @return string version
function Socket:get_version()
    return self.tls:get_version()
end

--- get_cipher
--- Returns the name of the negotiated cipher suite, or nil before the
--- handshake completes.
--- @return string? cipher
function Socket:get_cipher()
    return self.tls:get_cipher()
end

--- get_peer_cert
--- Returns the PEM-encoded leaf certificate presented by the peer, or nil
--- when the peer presented no certificate.
--- @return string? pem
function Socket:get_peer_cert()
    return self.tls:get_peer_cert()
end

--- get_verify_result
--- Returns true when the verification result stored by OpenSSL is X509_V_OK,
--- otherwise nil and the verification error message. true alone does not
--- prove that the peer presented a certificate; see doc/net_tls.md.
--- @return boolean? ok
--- @return any errmsg
function Socket:get_verify_result()
    return self.tls:get_verify_result()
end

--- handshake_core: run the handshake against a caller-provided deadline
--- (falls back to sndtimeo when called outside of read/write).
--- @param self net.tls.Socket
--- @param deadline time.clock.deadline
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
local function handshake(self, deadline)
    if self.handshaked then
        return true
    end

    local tls, handshake_fn = self.tls, self.tls.handshake
    while true do
        local ok, err, want = handshake_fn(tls)
        local timeout

        if not want then
            if not ok then
                -- handshake failed
                return false, err
            end

            -- handshake succeeded; drain the newly encrypted record(s)
            -- to fd
            self.handshaked, err, timeout = bio_drain(self, deadline)
            return self.handshaked, err, timeout
        end

        local eof
        ok, err, timeout, eof = poll_wait(self, want, deadline)
        if not ok and not eof then
            -- error or timeout occurred
            return false, err, timeout
        end
        -- do handshake again
    end
end

--- handshake
--- @return boolean ok
--- @return any err
--- @return boolean? timeout
function Socket:handshake()
    if self.handshaked then
        return true
    end
    local deadline = self:get_send_deadline()
    local ok, err, timeout = handshake(self, deadline)
    self:release_deadline(deadline)
    return ok, err, timeout
end

--- read
--- @param bufsize integer
--- @return string? msg
--- @return any err
--- @return boolean? timeout
function Socket:read(bufsize)
    local deadline
    local ok, err, timeout

    -- perform handshake if not yet, sharing the read deadline so
    -- handshake + read together fit within rcvtimeo instead of taking a
    -- fresh sndtimeo budget on top.
    if not self.handshaked then
        deadline = self:get_recv_deadline()
        ok, err, timeout = handshake(self, deadline)
        if not ok then
            self:release_deadline(deadline)
            return nil, err, timeout
        end
    end

    local sock, read = self.tls, self.tls.read
    while true do
        if deadline and deadline:is_done() then
            self:release_deadline(deadline)
            return nil, nil, true
        end

        local str, want
        str, err, want = read(sock, bufsize)
        if not want then
            if not str then
                -- read failed
                self:release_deadline(deadline)
                return nil, err
            end

            -- read succeeded; return the plaintext as-is.  Any pending
            -- ciphertext in the TX BIO is not the read's concern: it is
            -- flushed by poll_wait()'s leading drain, the next write or
            -- tls_shutdown().
            self:release_deadline(deadline)
            return str
        end

        deadline = deadline or self:get_recv_deadline()
        local eof
        ok, err, timeout, eof = poll_wait(self, want, deadline)
        if not ok and not eof then
            self:release_deadline(deadline)
            return nil, err, timeout
        end
        -- do read again
    end
end

--- recv
--- @param bufsize integer
--- @return string? msg
--- @return any err
--- @return boolean? timeout
--- @return boolean? eof
function Socket:recv(bufsize)
    return self:read(bufsize)
end

--- recvmsg
--- @return table? msg { data:string?, cmsgs:table[]?, addr:addrinfo? }
--- @return any err
function Socket:recvmsg()
    -- currently, does not support recvmsg on tls connection
    -- EOPNOTSUPP: Operation not supported on socket
    return nil, new_errno('EOPNOTSUPP')
end

--- write
--- @param str string
--- @return integer? len
--- @return any err
--- @return boolean? timeout
function Socket:write(str)
    local deadline = self:get_send_deadline()
    local ok, err, timeout

    -- perform handshake if not yet, sharing the write deadline (see
    -- Socket:read for the rationale).
    if not self.handshaked then
        ok, err, timeout = handshake(self, deadline)
        if not ok then
            self:release_deadline(deadline)
            return 0, err, timeout
        end
    end

    local sock, write = self.tls, self.tls.write
    local sent = 0

    while true do
        if deadline:is_done() then
            self:release_deadline(deadline)
            return sent, nil, true
        end

        local len, want
        len, err, want = write(sock, str)
        if not len then
            self:release_deadline(deadline)
            return sent, err
        end
        -- update a bytes sent
        sent = sent + len

        if not want then
            -- write succeeded
            -- if use BIO, drain the newly encrypted record(s) to fd
            ok, err, timeout = bio_drain(self, deadline)
            self:release_deadline(deadline)
            if not ok then
                return sent, err, timeout
            end
            return sent
        end

        local eof
        ok, err, timeout, eof = poll_wait(self, want, deadline)
        if not ok and not eof then
            self:release_deadline(deadline)
            return sent, err, timeout
        end

        str = str:sub(len + 1)
        -- do write again
    end
end

--- send
--- @param str string
--- @return integer? len
--- @return any err
--- @return boolean? timeout
--- @return boolean? eof
function Socket:send(str)
    return self:write(str)
end

--- sendmsg
--- @return integer? len
--- @return any err
function Socket:sendmsg()
    -- currently, does not support sendmsg on tls connection
    -- EOPNOTSUPP: Operation not supported on socket
    return nil, new_errno('EOPNOTSUPP')
end

require('metamodule').new.Socket(Socket, 'net.Socket')

-- Internal operations for TLS stream methods that own their deadline.
return {
    bio_drain = bio_drain,
    handshake = handshake,
    poll_wait = poll_wait,
}
