local testcase = require('testcase')
local assert = require('assert')
local fork = require('testcase.fork')
local sleep = require('testcase.timer').sleep
local fileno = require('io.fileno')
local error_is = require('error').is
local errno = require('errno')
local gpoll = require('gpoll')
local run_child = require('test.fork_helpers')
local unix = require('net.stream.unix')

local IS_LUA51 = _VERSION == 'Lua 5.1' and not jit

local PAIR
local FILE

function testcase.before_each()
    PAIR = assert(unix.pair())
    FILE = assert(io.tmpfile())
    assert(FILE:write('passed'))
    assert(FILE:flush())
end

function testcase.after_each()
    for _, s in ipairs(PAIR) do
        s:close()
    end
    FILE:close()
    gpoll.set_poller()
end

--- fill_send_buffer passes FILE through the raw socket until the kernel
--- reports that the send buffer is full, so the next sendfd has to wait.
--- The buffer is filled with descriptor messages: once plain data fills it,
--- macOS fails sendfd with EMSGSIZE instead of EAGAIN.
--- @param sock net.unix.Socket
--- @return integer n the number of descriptors queued
local function fill_send_buffer(sock)
    assert(sock:sndbuf(512))
    for n = 0, 4096 do
        local _, err, again = sock.sock:sendfd(fileno(FILE))
        assert.is_nil(err)
        if again then
            assert.greater(n, 0)
            return n
        end
    end
    error('the send buffer did not fill up')
end

--- expire_deadlines makes sock hand its methods deadlines that have already
--- expired, so the first deadline check after EAGAIN reports a timeout.
--- @param sock net.unix.Socket
local function expire_deadlines(sock)
    function sock:get_send_deadline()
        return self:new_send_deadline(0)
    end
    function sock:get_recv_deadline()
        return self:new_recv_deadline(0)
    end
end

--- assert_passed checks that fdq holds one descriptor that refers to FILE.
--- @param fdq net.scm_rights
local function assert_passed(fdq)
    assert.equal(fdq:len(), 1)
    local fd = assert(fdq:get())
    local f = assert(io.open('/dev/fd/' .. fd))
    f:seek('set', 0)
    local data = f:read('*a')
    f:close()
    assert(require('net.socket').close(fd))
    assert.equal(data, 'passed')
end

function testcase.sendfd_reports_a_send_error_with_zero_length()
    -- a descriptor number that is not open is rejected by sendmsg(2)
    local f = assert(io.tmpfile())
    local closed_fd = fileno(f)
    f:close()
    local len, err, timeout = PAIR[1]:sendfd(closed_fd)
    assert.equal(len, 0)
    assert(error_is(err, errno.EBADF))
    assert.is_nil(timeout)
end

function testcase.sendfd_times_out_while_waiting_for_buffer_space()
    local s = PAIR[1]
    fill_send_buffer(s)
    assert(s:sndtimeo(0.05))
    local len, err, timeout = s:sendfd(fileno(FILE))
    assert.equal(len, 0)
    assert.is_nil(err)
    assert.is_true(timeout)
end

function testcase.sendfd_times_out_when_the_deadline_has_expired()
    local s = PAIR[1]
    fill_send_buffer(s)
    expire_deadlines(s)
    local len, err, timeout = s:sendfd(fileno(FILE))
    assert.equal(len, 0)
    assert.is_nil(err)
    assert.is_true(timeout)
end

function testcase.sendfd_retries_after_waiting_for_buffer_space()
    local s, peer = PAIR[1], PAIR[2]
    local queued = fill_send_buffer(s)
    local p = assert(fork())
    if p:is_child() then
        run_child(function()
            s:close()
            -- drain after the parent has started to wait, then receive the
            -- descriptor it sends once space is available
            sleep(0.1)
            assert(peer:rcvtimeo(5))
            for _ = 1, queued + 1 do
                local fdq, err, timeout = peer:recvfd()
                assert(fdq, err)
                assert.is_nil(timeout)
                assert_passed(fdq)
            end
        end)
    end

    assert(s:sndtimeo(5))
    local len, err, timeout = s:sendfd(fileno(FILE))
    assert.equal(len, 0)
    assert.is_nil(err)
    assert.is_nil(timeout)
    local stat = assert(p:wait())
    assert.equal(stat.exit, 0)
end

function testcase.recvfd_times_out_while_waiting_for_a_message()
    local s = PAIR[2]
    assert(s:rcvtimeo(0.05))
    local fdq, err, timeout = s:recvfd()
    assert.is_nil(fdq)
    assert.is_nil(err)
    assert.is_true(timeout)
end

function testcase.recvfd_times_out_when_the_deadline_has_expired()
    local s = PAIR[2]
    expire_deadlines(s)
    local fdq, err, timeout = s:recvfd()
    assert.is_nil(fdq)
    assert.is_nil(err)
    assert.is_true(timeout)
end

function testcase.recvfd_retries_after_waiting_for_a_message()
    local s, peer = PAIR[2], PAIR[1]
    local p = assert(fork())
    if p:is_child() then
        run_child(function()
            s:close()
            -- send after the parent has started to wait
            sleep(0.1)
            local _, err = peer:sendfd(fileno(FILE))
            assert.is_nil(err)
        end)
    end

    assert(s:rcvtimeo(5))
    local fdq, err, timeout = s:recvfd()
    assert(fdq, err)
    assert.is_nil(timeout)
    assert_passed(fdq)
    local stat = assert(p:wait())
    assert.equal(stat.exit, 0)
end

if IS_LUA51 then
    function testcase.fd_passing_sync_methods_are_unsupported()
        for _, call in ipairs({
            function()
                return PAIR[1]:sendfdsync(fileno(FILE))
            end,
            function()
                return PAIR[2]:recvfdsync()
            end,
        }) do
            local v, err, timeout = call()
            assert.is_nil(v)
            assert(error_is(err, errno.EOPNOTSUPP))
            assert.is_nil(timeout)
        end
    end
else
    function testcase.fd_passing_sync_methods_pass_a_descriptor()
        -- the default poller has no locks; install uncontended ones
        gpoll.set_poller({
            read_lock = function()
                return true
            end,
            read_unlock = function()
                return true
            end,
            write_lock = function()
                return true
            end,
            write_unlock = function()
                return true
            end,
        })
        local len, err = PAIR[1]:sendfdsync(fileno(FILE))
        assert.equal(len, 0)
        assert.is_nil(err)
        local fdq, timeout
        fdq, err, timeout = PAIR[2]:recvfdsync()
        assert(fdq, err)
        assert.is_nil(timeout)
        assert_passed(fdq)
    end
end
