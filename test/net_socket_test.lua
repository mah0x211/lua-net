local testcase = require('testcase')
local assert = require('assert')
local fork = require('testcase.fork')
local sleep = require('testcase.timer').sleep
local error_is = require('error').is
local errno = require('errno')
local gpoll = require('gpoll')
local inet = require('net.stream.inet')
local unix = require('net.stream.unix')
local run_child = require('test.fork_helpers')
local unlike = require('test.socket_helpers').unlike

local IS_LUA51 = _VERSION == 'Lua 5.1' and not jit

-- far larger than what a UNIX stream pair holds, so writing it has to wait
-- for the peer to read
local LARGE = 1024 * 1024

local SOCKS

function testcase.before_each()
    SOCKS = {}
end

function testcase.after_each()
    for _, sock in ipairs(SOCKS) do
        sock:close()
    end
    gpoll.set_poller()
end

--- track registers sock to be closed by after_each and returns it.
--- @param sock any
--- @return any sock
local function track(sock)
    SOCKS[#SOCKS + 1] = sock
    return sock
end

--- new_pair returns a connected UNIX stream pair.
--- @return net.stream.unix.Socket a
--- @return net.stream.unix.Socket b
local function new_pair()
    local sp = assert(unix.pair())
    return track(sp[1]), track(sp[2])
end

--- new_tcp_pair returns both ends of a loopback TCP connection.
--- @return net.stream.inet.Client client
--- @return net.stream.Socket peer
local function new_tcp_pair()
    local server = track(assert(inet.server.new('127.0.0.1', 0)))
    assert(server:listen())
    local port = assert(server:getsockname()):port()
    local client = track(assert(inet.client.new('127.0.0.1', port)))
    local peer = track(assert(server:accept()))
    return client, peer
end

--- fill_send_buffer writes to the raw socket until the kernel reports that
--- no more fits. A UNIX stream socket moves data straight into the peer's
--- receive buffer, so it stays full until the peer reads.
--- @param sock net.stream.Socket
--- @return integer n the number of bytes queued
local function fill_send_buffer(sock)
    local chunk = string.rep('x', 4096)
    local queued = 0
    for _ = 1, 100000 do
        local len, err, again = sock.sock:send(chunk)
        assert.is_nil(err)
        queued = queued + len
        if again then
            return queued
        end
    end
    error('the send buffer did not fill up')
end

--- expire_deadlines makes sock hand its methods deadlines that have already
--- expired, so the first deadline check after EAGAIN reports a timeout.
--- @param sock net.Socket
local function expire_deadlines(sock)
    function sock:get_recv_deadline()
        return self:new_recv_deadline(0)
    end
    function sock:get_send_deadline()
        return self:new_send_deadline(0)
    end
end

--- recv_exactly reads n bytes from sock.
--- @param sock net.stream.Socket
--- @param n integer
--- @return string
local function recv_exactly(sock, n)
    local data = {}
    while n > 0 do
        local chunk = assert(sock:recv(n))
        data[#data + 1] = chunk
        n = n - #chunk
    end
    return table.concat(data)
end

function testcase.socket_options_are_set_and_read_back()
    local c = new_tcp_pair()
    for _, name in ipairs({
        'cloexec',
        'dontroute',
        'timestamp',
    }) do
        local enabled = assert.is_boolean(c[name](c))
        assert.equal(c[name](c, not enabled), enabled)
        assert.equal(c[name](c), not enabled)
    end

    -- Linux doubles the requested receive buffer size
    local rcvbuf = assert.is_int(c:rcvbuf())
    local size = unlike(rcvbuf, 3000, 4000)
    assert.equal(c:rcvbuf(size), rcvbuf)
    assert.not_equal(c:rcvbuf(), rcvbuf)

    local rcvlowat = assert.is_int(c:rcvlowat())
    local lowat = unlike(rcvlowat, 3000, 4000)
    assert.equal(c:rcvlowat(lowat), rcvlowat)
    assert.equal(c:rcvlowat(), lowat)

    assert.equal(c:linger(1), -1)
    assert.equal(c:linger(), 1)
end

function testcase.sndlowat_is_set_where_the_kernel_allows_it()
    local c = new_tcp_pair()
    local sndlowat = assert.is_int(c:sndlowat())
    local lowat = unlike(sndlowat, 3000, 4000)
    local prev, err = c:sndlowat(lowat)
    if err then
        -- Linux has SO_SNDLOWAT but does not let it be changed
        assert(error_is(err, errno.ENOPROTOOPT), err)
        assert.equal(c:sndlowat(), sndlowat)
        return
    end
    assert.equal(prev, sndlowat)
    assert.equal(c:sndlowat(), lowat)
end

function testcase.debug_is_set_where_the_process_may_set_it()
    local c = new_tcp_pair()
    local enabled = assert.is_boolean(c:debug())
    local prev, err = c:debug(not enabled)
    if err then
        -- Linux requires CAP_NET_ADMIN to enable SO_DEBUG
        assert(error_is(err, errno.EACCES) or error_is(err, errno.EPERM), err)
        assert.equal(c:debug(), enabled)
        return
    end
    assert.equal(prev, enabled)
    assert.equal(c:debug(), not enabled)
end

function testcase.atmark_is_false_without_urgent_data()
    local c, peer = new_tcp_pair()
    assert.equal(peer:send('x'), 1)
    assert(c.sock:recvable(1))
    assert.is_false(c:atmark())
end

function testcase.close_shuts_down_the_requested_direction()
    -- a duplicate keeps the socket open after close, so only a shutdown is
    -- visible: the duplicate reads end of stream instead of EAGAIN, and the
    -- peer reads end of stream instead of EAGAIN
    local a = new_pair()
    local dup = track(assert(a.sock:dup()))
    assert(a:close(true))
    local data, err, again = dup:recv(1)
    assert.is_nil(data)
    assert.is_nil(err)
    assert.is_nil(again)

    local b, peer = new_pair()
    track(assert(b.sock:dup()))
    assert(b:close(false, true))
    data, err, again = peer.sock:recv(1)
    assert.is_nil(data)
    assert.is_nil(err)
    assert.is_nil(again)
end

function testcase.close_rejects_non_boolean_directions()
    local a = new_pair()
    assert.match(assert.throws(a.close, a, 'yes'), 'shutrd must be boolean',
                 false)
    assert.match(assert.throws(a.close, a, nil, 'yes'),
                 'shutwr must be boolean', false)
    assert.not_equal(a:fd(), -1)
end

function testcase.error_reports_a_pending_socket_error_once()
    local c, peer = new_tcp_pair()
    -- closing with a zero linger time resets the connection
    assert(peer:linger(0))
    assert(peer:close())
    assert(c.sock:recvable(1))
    local err = c:error()
    assert(error_is(err, errno.ECONNRESET), err)
    assert.is_nil(c:error())

    assert(c:close())
    local soerr
    soerr, err = c:error()
    assert.is_nil(soerr)
    assert(error_is(err, errno.EBADF), err)
end

function testcase.reads_time_out_when_the_deadline_has_expired()
    local a = new_pair()
    expire_deadlines(a)
    for _, method in ipairs({
        'read',
        'recv',
        'recvmsg',
    }) do
        local v, err, timeout = a[method](a, 16)
        assert.is_nil(v)
        assert.is_nil(err)
        assert.is_true(timeout, method)
    end
end

function testcase.writes_time_out_when_the_deadline_has_expired()
    local a = new_pair()
    fill_send_buffer(a)
    expire_deadlines(a)
    for _, method in ipairs({
        'write',
        'send',
        'sendmsg',
    }) do
        local sent, err, timeout = a[method](a, 'x')
        assert.equal(sent, 0)
        assert.is_nil(err)
        assert.is_true(timeout, method)
    end
end

function testcase.send_and_sendmsg_report_an_error_with_the_bytes_sent()
    local a = new_pair()
    assert(a:close())
    for _, method in ipairs({
        'send',
        'sendmsg',
    }) do
        local sent, err, timeout = a[method](a, 'x')
        assert.equal(sent, 0)
        assert(error_is(err, errno.EBADF), method)
        assert.is_nil(timeout)
    end
end

function testcase.write_and_send_retry_after_waiting_for_buffer_space()
    local a, b = new_pair()
    local queued = fill_send_buffer(a)
    local p = assert(fork())
    if p:is_child() then
        run_child(function()
            a:close()
            -- read after the parent has started to wait
            sleep(0.1)
            assert(b:rcvtimeo(5))
            assert.equal(#recv_exactly(b, queued), queued)
            assert.equal(recv_exactly(b, LARGE), string.rep('w', LARGE))
            assert.equal(recv_exactly(b, LARGE), string.rep('s', LARGE))
        end)
    end

    assert(a:sndtimeo(5))
    local sent, err, timeout = a:write(string.rep('w', LARGE))
    assert.equal(sent, LARGE)
    assert.is_nil(err)
    assert.is_nil(timeout)
    sent, err, timeout = a:send(string.rep('s', LARGE))
    assert.equal(sent, LARGE)
    assert.is_nil(err)
    assert.is_nil(timeout)
    local stat = assert(p:wait())
    assert.equal(stat.exit, 0)
end

function testcase.collecting_an_unclosed_socket_releases_its_poller_waits()
    local released = {}
    gpoll.set_poller({
        unwait = function(fd)
            released[fd] = true
            return true
        end,
    })
    local sp = assert(unix.pair())
    local fd = sp[1]:fd()
    sp[2]:close()
    sp = nil -- luacheck: ignore 311
    collectgarbage('collect')
    collectgarbage('collect')
    assert.is_true(released[fd])
end

if IS_LUA51 then
    function testcase.sync_variants_are_unsupported()
        local a = new_pair()
        for _, method in ipairs({
            'recvsync',
            'recvmsgsync',
            'sendsync',
            'sendmsgsync',
        }) do
            local v, err = a[method](a, 'x')
            assert.is_nil(v)
            assert(error_is(err, errno.EOPNOTSUPP), method)
        end
    end
else
    function testcase.sync_variants_exchange_data()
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
        local a, b = new_pair()
        assert(b:rcvtimeo(1))
        assert.equal(a:sendsync('a'), 1)
        assert.equal(b:recvsync(1), 'a')
        assert.equal(a:sendmsgsync('b'), 1)
        local msg = assert(b:recvmsgsync(1))
        assert.equal(msg.data, 'b')
    end
end
