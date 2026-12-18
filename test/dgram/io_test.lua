local testcase = require('testcase')
local assert = require('assert')
local fork = require('testcase.fork')
local sleep = require('testcase.timer').sleep
local error_is = require('error').is
local errno = require('errno')
local gpoll = require('gpoll')
local addrinfo = require('net.addrinfo')
local inet = require('net.dgram.inet')
local unix = require('net.dgram.unix')
local run_child = require('test.fork_helpers')

local uname = assert(io.popen('uname -s'))
local OS = assert(uname:read('*l'))
assert(uname:close())

local IS_LUA51 = _VERSION == 'Lua 5.1' and not jit

local SOCKETS = {}
local PATHNAME

--- track registers sock so that after_each closes it.
--- @param sock net.dgram.Socket
--- @return net.dgram.Socket sock
local function track(sock)
    SOCKETS[#SOCKETS + 1] = sock
    return sock
end

function testcase.before_each()
    PATHNAME = os.tmpname()
    os.remove(PATHNAME)
end

function testcase.after_each()
    for i = #SOCKETS, 1, -1 do
        SOCKETS[i]:close()
        SOCKETS[i] = nil
    end
    os.remove(PATHNAME)
    gpoll.set_poller()
end

--- new_udp_pair returns a UDP receiver bound to 127.0.0.1, its address, and
--- an unbound sender.
--- @return net.dgram.inet.Socket receiver
--- @return net.addrinfo ai
--- @return net.dgram.inet.Socket sender
local function new_udp_pair()
    local receiver = track(assert(inet.new()))
    assert(receiver:bind('127.0.0.1', 0))
    local ai = assert(receiver:getsockname())
    local sender = track(assert(inet.new()))
    return receiver, ai, sender
end

--- expire_deadlines makes sock hand its methods deadlines that have already
--- expired, so the first deadline check after EAGAIN reports a timeout.
--- @param sock net.dgram.Socket
local function expire_deadlines(sock)
    function sock:get_send_deadline()
        return self:new_send_deadline(0)
    end
    function sock:get_recv_deadline()
        return self:new_recv_deadline(0)
    end
end

function testcase.multicast_and_broadcast_options_are_set_and_read_back()
    local s = track(assert(inet.new()))
    for _, name in ipairs({
        'mcastloop',
        'broadcast',
    }) do
        local enabled = assert.is_boolean(s[name](s))
        assert(s[name](s, not enabled) ~= nil)
        assert.equal(s[name](s), not enabled)
    end
    local ttl = s:mcastttl()
    assert.is_int(ttl)
    local next_ttl = ttl == 7 and 8 or 7
    assert.equal(s:mcastttl(next_ttl), ttl)
    assert.equal(s:mcastttl(), next_ttl)
end

function testcase.mcastleave_and_mcastleavesrc_drop_a_membership()
    local grp = assert(addrinfo.inet('239.255.42.2', 0, {
        socktype = 'dgram',
        protocol = 'udp',
    }))
    local src = assert(addrinfo.inet('127.0.0.1', 0, {
        socktype = 'dgram',
        protocol = 'udp',
    }))
    local s = track(assert(inet.new()))
    -- leaving a group that was never joined fails, so each leave proves
    -- that the preceding join took effect
    assert(s:mcastjoin(grp))
    assert.equal(s:mcastleave(grp), true)
    local ok, err = s:mcastleave(grp)
    assert.is_false(ok)
    assert(err)

    assert(s:mcastjoinsrc(grp, src))
    assert.equal(s:mcastleavesrc(grp, src), true)
    ok, err = s:mcastleavesrc(grp, src)
    assert.is_false(ok)
    assert(err)
end

function testcase.recvfrom_times_out_when_the_deadline_has_expired()
    local receiver = new_udp_pair()
    expire_deadlines(receiver)
    local str, err, timeout = receiver:recvfrom()
    assert.is_nil(str)
    assert.is_nil(err)
    assert.is_true(timeout)
end

function testcase.sendto_reports_a_send_error_with_the_bytes_sent()
    -- a UDP datagram cannot exceed 65507 bytes of payload
    local _, ai, sender = new_udp_pair()
    local len, err, timeout = sender:sendto(string.rep('x', 70000), ai)
    assert.equal(len, 0)
    assert(error_is(err, errno.EMSGSIZE))
    assert.is_nil(timeout)
end

if OS == 'Linux' then
    --- new_full_unix_pair returns a bound UNIX datagram receiver whose
    --- queue is full, the address it is bound to, the number of queued
    --- datagrams, and a sender connected to it. Linux makes a send to a
    --- full receiver wait (EAGAIN), and wakes a connected sender once the
    --- receiver has room.
    local function new_full_unix_pair()
        local receiver = track(assert(unix.new()))
        assert(receiver:bind(PATHNAME))
        local ai = assert(addrinfo.unix(PATHNAME, {
            socktype = 'dgram',
        }))
        local sender = track(assert(unix.new()))
        assert(sender:connect(PATHNAME))
        for n = 0, 100000 do
            local _, err, again = sender.sock:sendto('q', ai)
            assert.is_nil(err)
            if again then
                assert.greater(n, 0)
                return receiver, ai, n, sender
            end
        end
        error('the receiver queue did not fill up')
    end

    function testcase.sendto_times_out_while_the_receiver_is_full()
        local _, ai, _, sender = new_full_unix_pair()
        assert(sender:sndtimeo(0.05))
        local len, err, timeout = sender:sendto('x', ai)
        assert.equal(len, 0)
        assert.is_nil(err)
        assert.is_true(timeout)
    end

    function testcase.sendto_times_out_when_the_deadline_has_expired()
        local _, ai, _, sender = new_full_unix_pair()
        expire_deadlines(sender)
        local len, err, timeout = sender:sendto('x', ai)
        assert.equal(len, 0)
        assert.is_nil(err)
        assert.is_true(timeout)
    end

    function testcase.sendto_retries_after_the_receiver_has_room()
        local receiver, ai, queued, sender = new_full_unix_pair()
        local p = assert(fork())
        if p:is_child() then
            run_child(function()
                sender:close()
                -- drain after the parent has started to wait
                sleep(0.1)
                assert(receiver:rcvtimeo(5))
                for _ = 1, queued do
                    assert.equal(receiver:recvfrom(), 'q')
                end
                assert.equal(receiver:recvfrom(), 'x')
            end)
        end

        assert(sender:sndtimeo(5))
        local len, err, timeout = sender:sendto('x', ai)
        assert.equal(len, 1)
        assert.is_nil(err)
        assert.is_nil(timeout)
        local stat = assert(p:wait())
        assert.equal(stat.exit, 0)
    end
else
    local reason = 'skipped: no datagram send waits for buffer space on ' .. OS
    for _, name in ipairs({
        'sendto_times_out_while_the_receiver_is_full',
        'sendto_times_out_when_the_deadline_has_expired',
        'sendto_retries_after_the_receiver_has_room',
    }) do
        testcase[name] = function()
            -- UDP sends do not wait for buffer space on loopback, and a full
            -- UNIX datagram receiver fails the send with ENOBUFS on macOS
            print(reason)
        end
    end
end

if IS_LUA51 then
    function testcase.recvfromsync_and_sendtosync_are_unsupported()
        local receiver, ai, sender = new_udp_pair()
        for _, call in ipairs({
            function()
                return sender:sendtosync('x', ai)
            end,
            function()
                return receiver:recvfromsync()
            end,
        }) do
            local v, err, timeout = call()
            assert.is_nil(v)
            assert(error_is(err, errno.EOPNOTSUPP))
            assert.is_nil(timeout)
        end
    end
else
    function testcase.recvfromsync_and_sendtosync_exchange_a_datagram()
        -- the default poller has no locks; install uncontended ones
        local function acquire()
            return true
        end
        gpoll.set_poller({
            read_lock = acquire,
            read_unlock = acquire,
            write_lock = acquire,
            write_unlock = acquire,
        })
        local receiver, ai, sender = new_udp_pair()
        local len, err = sender:sendtosync('x', ai)
        assert.equal(len, 1)
        assert.is_nil(err)
        assert(receiver:rcvtimeo(1))
        local str, timeout, from
        str, err, timeout, from = receiver:recvfromsync()
        assert.equal(str, 'x')
        assert.is_nil(err)
        assert.is_nil(timeout)
        assert.equal(from:port(), assert(sender:getsockname()):port())
    end
end
