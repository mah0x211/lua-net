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
-- net.lua
-- lua-net
-- Created by Masatoshi Teruya on 14/05/16.
--
--- assign to local
local type = type
local is_finite = require('lauxhlib.is').finite
local xpcall = require('xpcall')
local traceback = debug.traceback
local poll = require('gpoll')
local poll_wait_readable = poll.wait_readable
local poll_wait_writable = poll.wait_writable
local poll_unwait_readable = poll.unwait_readable
local poll_unwait_writable = poll.unwait_writable
local poll_unwait = poll.unwait
local read_lock = poll.read_lock
local read_unlock = poll.read_unlock
local write_lock = poll.write_lock
local write_unlock = poll.write_unlock

--- @class time.clock.deadline
--- @field time fun(time.clock.deadline):number
--- @field remain fun(time.clock.deadline):number
--- @field is_done fun(time.clock.deadline):(boolean, number)

local deadline_pool = require('net.deadline')
local acquire_deadline = deadline_pool.acquire
local release_deadline = deadline_pool.release
local new_errno = require('errno').new

-- define Lua version flag
local IS_LUA51 = _VERSION == 'Lua 5.1' and not jit

-- default send budget: 3GB at an assumed 25Mbps (3.125MB/s) egress
-- takes 960s, including loop overhead
local DEFAULT_SEND_TIMEOUT = 960
-- default receive budget: first-byte waits align with the 60s-5min
-- defaults of mainstream monitoring services, 330s with overhead
local DEFAULT_RECV_TIMEOUT = 330

--- @class net.Socket
--- @field protected sock socket
--- @field protected tls? userdata
--- @field protected tls_bio? userdata|false
--- @field protected bufcap? integer
--- @field private rcvdeadl? number
--- @field private snddeadl? number
local Socket = {}

--[[
function Socket:__newindex( prop )
    error( ('attempt to access unknown property: %q'):format( prop ), 2 )
end
--]]

--- init
--- @private
--- @param sock net.socket
--- @param tls userdata?
--- @param bufcap integer?
--- @return net.Socket self
function Socket:init(sock, tls, bufcap)
    self.sock = sock
    self.tls = tls
    -- tls is a connection context on the client side (has get_bio) and a
    -- net.tls.server userdata on the server side (has no get_bio)
    self.tls_bio = tls and type(tls.get_bio) == 'function' and tls:get_bio()
    self.bufcap = bufcap
    sock:addgcfn(error, function(fd)
        poll_unwait(fd)
    end, sock:fd())
    return self
end

--- wait_readable
--- @protected
--- @param sec number?
--- @return boolean? ok
--- @return any err
--- @return boolean? timeout
function Socket:wait_readable(sec)
    local fd = self:fd()
    if fd == -1 then
        -- enforce the socket-layer contract here: the poller is a pluggable
        -- abstraction and must not be handed a disposed fd
        return nil, new_errno('EBADF', 'wait_readable')
    end
    return poll_wait_readable(fd, sec)
end

--- unwait_readable
--- @private
function Socket:unwait_readable()
    local fd = self:fd()
    if fd >= 0 then
        poll_unwait_readable(fd)
    end
end

--- wait_writable
--- @protected
--- @param sec number?
--- @return boolean? ok
--- @return any err
--- @return boolean? timeout
function Socket:wait_writable(sec)
    local fd = self:fd()
    if fd == -1 then
        -- enforce the socket-layer contract here: the poller is a pluggable
        -- abstraction and must not be handed a disposed fd
        return nil, new_errno('EBADF', 'wait_writable')
    end
    return poll_wait_writable(fd, sec)
end

--- unwait_writable
--- @private
function Socket:unwait_writable()
    local fd = self:fd()
    if fd >= 0 then
        poll_unwait_writable(fd)
    end
end

--- unwait
--- @protected
function Socket:unwait()
    local fd = self:fd()
    if fd >= 0 then
        poll_unwait(fd)
    end
end

--- fd
--- @return integer fd
function Socket:fd()
    return self.sock:fd()
end

--- family
--- @return string family
function Socket:family()
    return self.sock:family()
end

--- sockname
--- @return addrinfo? ai
--- @return any err
function Socket:getsockname()
    return self.sock:getsockname()
end

--- peername
--- @return addrinfo? ai
--- @return any err
function Socket:getpeername()
    return self.sock:getpeername()
end

--- closer
--- @return boolean ok
--- @return any err
function Socket:closer()
    self:unwait_readable()
    return self.sock:shutdown('rd')
end

--- closew
--- @return boolean ok
--- @return any err
function Socket:closew()
    self:unwait_writable()
    return self.sock:shutdown('wr')
end

--- close
--- @param shutrd boolean?
--- @param shutwr boolean?
--- @return boolean ok
--- @return any err
function Socket:close(shutrd, shutwr)
    if shutrd ~= nil and type(shutrd) ~= 'boolean' then
        error('shutrd must be boolean', 2)
    elseif shutwr ~= nil and type(shutwr) ~= 'boolean' then
        error('shutwr must be boolean', 2)
    end

    -- dispose io-events
    self:unwait()

    if shutrd and shutwr then
        return self.sock:close('rdwr')
    elseif shutrd then
        return self.sock:close('rd')
    elseif shutwr then
        return self.sock:close('wr')
    end

    return self.sock:close()
end

--- atmark
--- @return boolean? ok
--- @return any err
function Socket:atmark()
    return self.sock:atmark()
end

--- cloexec
--- @param enable boolean?
--- @return boolean? enabled
--- @return any err
function Socket:cloexec(enable)
    return self.sock:cloexec(enable)
end

--- isnonblock
--- @return boolean enabled
--- @return any err
function Socket:isnonblock()
    return self.sock:nonblock()
end

--- socktype
--- @return string socktype
function Socket:socktype()
    return self.sock:socktype()
end

--- protocol
--- @return string protocol
function Socket:protocol()
    return self.sock:protocol()
end

--- error
--- @return any errstr
--- @return any err
function Socket:error()
    local soerr, err = self.sock:error()

    if err then
        return nil, err
    elseif soerr then
        return soerr
    end
end

--- reuseport
--- @param enable boolean?
--- @return boolean? enabled
--- @return any err
function Socket:reuseport(enable)
    return self.sock:reuseport(enable)
end

--- reuseaddr
--- @param enable boolean?
--- @return boolean? enabled
--- @return any err
function Socket:reuseaddr(enable)
    return self.sock:reuseaddr(enable)
end

--- debug
--- @param enable boolean?
--- @return boolean? enabled
--- @return any err
function Socket:debug(enable)
    return self.sock:debug(enable)
end

--- dontroute
--- @param enable boolean?
--- @return boolean? enabled
--- @return any err
function Socket:dontroute(enable)
    return self.sock:dontroute(enable)
end

--- timestamp
--- @param enable boolean?
--- @return boolean? enabled
--- @return any err
function Socket:timestamp(enable)
    return self.sock:timestamp(enable)
end

--- rcvbuf
--- @param nbyte integer?
--- @return integer? nbyte
--- @return any err
function Socket:rcvbuf(nbyte)
    return self.sock:rcvbuf(nbyte)
end

--- rcvlowat
--- @param nbyte integer?
--- @return integer? nbyte
--- @return any err
function Socket:rcvlowat(nbyte)
    return self.sock:rcvlowat(nbyte)
end

--- sndbuf
--- @param nbyte integer?
--- @return integer? nbyte
--- @return any err
function Socket:sndbuf(nbyte)
    return self.sock:sndbuf(nbyte)
end

--- sndlowat
--- @param nbyte integer?
--- @return integer? nbyte
--- @return any err
function Socket:sndlowat(nbyte)
    return self.sock:sndlowat(nbyte)
end

--- settimeo
--- @param self net.Socket
--- @param field string
--- @param sec number?
--- @param op string
--- @return number? sec
--- @return any err
local function settimeo(self, field, sec, op)
    local old = self[field] or 0
    if sec ~= nil then
        if not is_finite(sec) then
            error('sec must be finite-number', 3)
        elseif sec < 0 then
            return nil, new_errno('EINVAL', op)
        end
        self[field] = sec
    end

    return old
end

--- rcvtimeo
--- @param sec number?
--- @return number? sec
--- @return any err
function Socket:rcvtimeo(sec)
    return settimeo(self, 'rcvdeadl', sec, 'rcvtimeo')
end

--- get_rcvtimeo returns the receive timeout in seconds without a syscall.
--- A saved timeo of 0 or less is normalized to DEFAULT_RECV_TIMEOUT so it
--- does not collapse into an already-elapsed deadline, or into the immediate
--- lock-wait timeout a poller applies to sec=0.
--- @protected
--- @return number sec
function Socket:get_rcvtimeo()
    -- timeo(0) selects the library default
    -- so it does not collapse into an already-elapsed deadline
    local sec = self.rcvdeadl
    if not sec or sec <= 0 then
        sec = DEFAULT_RECV_TIMEOUT
    end
    assert(is_finite(sec), 'rcvtimeo must be finite-number')
    return sec
end

--- new_recv_deadline uses sec or the configured receive timeout when omitted.
--- The deadline comes from a pool shared by every socket; pass it to
--- release_deadline once the operation no longer uses it.
--- @protected
--- @param sec number?
--- @return time.clock.deadline deadline
--- @return number sec
function Socket:new_recv_deadline(sec)
    sec = sec or self:get_rcvtimeo()
    return acquire_deadline(sec), sec
end

--- get_recv_deadline
--- @protected
--- @return time.clock.deadline? deadline
--- @return number? sec
function Socket:get_recv_deadline()
    return self:new_recv_deadline()
end

--- sndtimeo
--- @param sec number?
--- @return number? sec
--- @return any err
function Socket:sndtimeo(sec)
    return settimeo(self, 'snddeadl', sec, 'sndtimeo')
end

--- get_sndtimeo returns the send timeout in seconds without a syscall.
--- A saved timeo of 0 or less is normalized to DEFAULT_SEND_TIMEOUT so it
--- does not collapse into an already-elapsed deadline, or into the immediate
--- lock-wait timeout a poller applies to sec=0.
--- @protected
--- @return number sec
function Socket:get_sndtimeo()
    -- timeo(0) selects the library default
    -- so it does not collapse into an already-elapsed deadline
    local sec = self.snddeadl
    if not sec or sec <= 0 then
        sec = DEFAULT_SEND_TIMEOUT
    end
    assert(is_finite(sec), 'sndtimeo must be finite-number')
    return sec
end

--- new_send_deadline uses sec or the configured send timeout when omitted.
--- The deadline comes from a pool shared by every socket; pass it to
--- release_deadline once the operation no longer uses it.
--- @protected
--- @param sec number?
--- @return time.clock.deadline deadline
--- @return number sec
function Socket:new_send_deadline(sec)
    sec = sec or self:get_sndtimeo()
    return acquire_deadline(sec), sec
end

--- get_send_deadline
--- @protected
--- @return time.clock.deadline? deadline
--- @return number? sec
function Socket:get_send_deadline()
    return self:new_send_deadline()
end

--- release_deadline returns a deadline from new_recv_deadline,
--- new_send_deadline, get_recv_deadline or get_send_deadline to the pool.
--- The deadline must not be used afterwards. nil is ignored, so an operation
--- that never took a deadline can call it unconditionally.
--- @protected
--- @param deadline time.clock.deadline?
function Socket:release_deadline(deadline)
    release_deadline(deadline)
end

--- linger
--- @param sec integer?
--- @return integer? sec
--- @return any err
function Socket:linger(sec)
    return self.sock:linger(sec)
end

if IS_LUA51 then
    --- syncread
    --- @param fn function
    --- @param ... any
    --- @return any? val
    --- @return any err
    --- @return boolean? timeout
    --- @return any? extra
    function Socket:syncread()
        return nil, new_errno('EOPNOTSUPP', 'syncread')
    end
else
    --- syncread
    --- @param fn function
    --- @param ... any
    --- @return any? val
    --- @return any err
    --- @return boolean? timeout
    --- @return any? extra
    function Socket:syncread(fn, ...)
        -- wait until another coroutine releases the right to read
        local fd = self.sock:fd()
        if fd == -1 then
            return nil, new_errno('EBADF', 'syncread')
        end
        -- normalize the saved timeo like the async read path: a timeo of 0
        -- means "no timeout" to the kernel, but the poller lock treats sec=0
        -- as an immediate timeout, so every contended syncread would fail
        -- instantly
        local ok, err, timeout = read_lock(fd, self:get_rcvtimeo())
        local v, extra

        if ok then
            -- unlock even if fn raises an error, otherwise the fd is locked
            -- forever and subsequent synchronized reads wait indefinitely
            ok, v, err, timeout, extra = xpcall(fn, traceback, self, ...)
            read_unlock(fd)
            if not ok then
                return nil, v
            end
        end

        return v, err, timeout, extra
    end
end

--- read
--- @param bufsize integer?
--- @return string? msg
--- @return any err
--- @return boolean? timeout
function Socket:read(bufsize)
    local sock, read = self.sock, self.sock.read
    local deadline

    while true do
        local str, err, again = read(sock, bufsize)

        if not again then
            self:release_deadline(deadline)
            return str, err, again
        end

        deadline = deadline or self:get_recv_deadline()
        local done, sec = deadline:is_done()
        if done then
            self:release_deadline(deadline)
            return nil, nil, true
        end

        -- wait until readable
        local ok, perr, timeout = self:wait_readable(sec)
        if not ok then
            self:release_deadline(deadline)
            return nil, perr, timeout
        end
    end
end

--- readsync
--- @param bufsize integer?
--- @return string? msg
--- @return any err
--- @return boolean? timeout
function Socket:readsync(bufsize)
    return self:syncread(self.read, bufsize)
end

--- recv
--- @param bufsize integer?
--- @param ... string flags
--- @return string? msg
--- @return any err
--- @return boolean? timeout
function Socket:recv(bufsize, ...)
    local sock, recv = self.sock, self.sock.recv
    local deadline

    while true do
        local str, err, again = recv(sock, bufsize, ...)

        if not again then
            self:release_deadline(deadline)
            return str, err, again
        end

        deadline = deadline or self:get_recv_deadline()
        local done, sec = deadline:is_done()
        if done then
            self:release_deadline(deadline)
            return nil, nil, true
        end

        -- wait until readable
        local ok, perr, timeout = self:wait_readable(sec)
        if not ok then
            self:release_deadline(deadline)
            return nil, perr, timeout
        end
    end
end

--- recvsync
--- @param bufsize integer?
--- @param ... string flags
--- @return string? msg
--- @return any err
--- @return boolean? timeout
function Socket:recvsync(bufsize, ...)
    return self:syncread(self.recv, bufsize, ...)
end

--- recvmsg
--- @param bufsize integer?
--- @param cmsgbuf integer?
--- @param ... string flags
--- @return table? msg { data:string?, cmsgs:table[]?, addr:addrinfo? }
--- @return any err
--- @return boolean? timeout
function Socket:recvmsg(bufsize, cmsgbuf, ...)
    local sock, recvmsg = self.sock, self.sock.recvmsg
    local deadline

    while true do
        local msg, err, again = recvmsg(sock, bufsize, cmsgbuf, ...)

        if not again then
            self:release_deadline(deadline)
            return msg, err, again
        end

        deadline = deadline or self:get_recv_deadline()
        local done, sec = deadline:is_done()
        if done then
            self:release_deadline(deadline)
            return nil, nil, true
        end

        -- wait until readable
        local ok, perr, timeout = self:wait_readable(sec)
        if not ok then
            self:release_deadline(deadline)
            return nil, perr, timeout
        end
    end
end

--- recvmsgsync
--- @param bufsize integer?
--- @param cmsgbuf integer?
--- @param ... string flags
--- @return table? msg
--- @return any err
--- @return boolean? timeout
function Socket:recvmsgsync(bufsize, cmsgbuf, ...)
    return self:syncread(self.recvmsg, bufsize, cmsgbuf, ...)
end

--- syncwrite
--- @param fn function
--- @param ... any arguments
--- @return integer? len
--- @return any err
--- @return boolean? timeout
if IS_LUA51 then
    function Socket:syncwrite()
        return nil, new_errno('EOPNOTSUPP', 'syncwrite')
    end
else
    function Socket:syncwrite(fn, ...)
        -- wait until another coroutine releases the right to write
        local fd = self.sock:fd()
        if fd == -1 then
            return nil, new_errno('EBADF', 'syncwrite')
        end
        -- normalize the saved timeo like the async write path: a timeo of 0
        -- means "no timeout" to the kernel, but the poller lock treats sec=0
        -- as an immediate timeout, so every contended syncwrite would fail
        -- instantly
        local ok, err, timeout = write_lock(fd, self:get_sndtimeo())

        if ok then
            -- unlock even if fn raises an error, otherwise the fd is locked
            -- forever and subsequent synchronized writes wait indefinitely
            local len
            ok, len, err, timeout = xpcall(fn, traceback, self, ...)
            write_unlock(fd)
            if not ok then
                return nil, len
            end
            return len, err, timeout
        end

        -- 0 is truthy in Lua; returning it with an error would let callers
        -- mistake the lock failure for a successful zero-byte write
        return nil, err, timeout
    end
end

--- write
--- @param str string
--- @return integer? len
--- @return any err
--- @return boolean? timeout
function Socket:write(str)
    local sock, write = self.sock, self.sock.write
    local deadline
    local sent = 0

    while true do
        local len, err, again = write(sock, str)

        if not len then
            self:release_deadline(deadline)
            return sent, err
        end
        -- update a bytes sent
        sent = sent + len

        if not again then
            self:release_deadline(deadline)
            return sent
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

        str = str:sub(len + 1)
    end
end

--- writesync
--- @param str string
--- @return integer? len
--- @return string? err
--- @return boolean? timeout
function Socket:writesync(str)
    return self:syncwrite(self.write, str)
end

--- send
--- @param str string
--- @param ... string flags
--- @return integer? len
--- @return any err
--- @return boolean? timeout
function Socket:send(str, ...)
    local sock, send = self.sock, self.sock.send
    local deadline
    local sent = 0

    while true do
        local len, err, again = send(sock, str, ...)

        if not len then
            self:release_deadline(deadline)
            return sent, err
        end
        -- update a bytes sent
        sent = sent + len

        if not again then
            self:release_deadline(deadline)
            return sent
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

        str = str:sub(len + 1)
    end
end

--- sendsync
--- @param str string
--- @param ... string flags
--- @return integer? len
--- @return any err
--- @return boolean? timeout
function Socket:sendsync(str, ...)
    return self:syncwrite(self.send, str, ...)
end

--- sendmsg
--- @param msg string?
--- @param addr addrinfo?
--- @param cmsg table?
--- @param ... string flags
--- @return integer? len
--- @return any err
--- @return boolean? timeout
function Socket:sendmsg(msg, addr, cmsg, ...)
    local sock, sendmsg = self.sock, self.sock.sendmsg
    local deadline
    local sent = 0

    while true do
        local len, err, again, succeeded = sendmsg(sock, msg, addr, cmsg, ...)

        if not len then
            self:release_deadline(deadline)
            return sent, err
        end
        -- update a bytes sent
        sent = sent + len

        if msg then
            -- remove the sent part from the message
            msg = msg:sub(len + 1)
        end

        if not again then
            self:release_deadline(deadline)
            return sent
        end

        -- cmsg is only sent once with the first fragment
        if succeeded then
            cmsg = nil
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
    end
end

--- sendmsgsync
--- @param msg string?
--- @param addr addrinfo?
--- @param cmsg table?
--- @param ... string flags
--- @return integer? len
--- @return any err
--- @return boolean? timeout
function Socket:sendmsgsync(msg, addr, cmsg, ...)
    return self:syncwrite(self.sendmsg, msg, addr, cmsg, ...)
end

require('metamodule').new.Socket(Socket)

--- net module table
local _M = {}

return _M
