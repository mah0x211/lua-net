local support = require('test.stream.inet.helpers').new()
local testcase = require('testcase')
local fork = require('testcase.fork')
local sleep = require('testcase.timer').sleep
local assert = require('assert')
local error_is = require('error').is
local errno = require('errno')
local gpoll = require('gpoll')
local run_child = require('test.fork_helpers')
local open_pair = support.open_pair

local uname = assert(io.popen('uname -s'))
local OS = assert(uname:read('*l'))
assert(uname:close())

local IS_LUA51 = _VERSION == 'Lua 5.1' and not jit

-- far larger than what a connection holds once open_waiting_pair has fixed
-- the send buffer size, so a sendfile of the whole file has to wait for the
-- peer to read
local LARGE = 1024 * 1024
local FILES

function testcase.before_each()
    support.before_each()
    FILES = {}
end

function testcase.after_each()
    for _, f in ipairs(FILES) do
        f:close()
    end
    support.after_each()
end

--- new_file returns a temporary file holding size bytes of 'f'.
--- @param size integer
--- @return file*
local function new_file(size)
    local f = assert(io.tmpfile())
    FILES[#FILES + 1] = f
    assert(f:write(string.rep('f', size)))
    assert(f:flush())
    return f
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

--- open_waiting_pair opens a connection whose send buffer has a fixed size.
--- An explicit size also stops macOS from growing the loopback buffers,
--- which would otherwise absorb LARGE bytes without the peer reading.
--- @return net.stream.Socket client
--- @return net.stream.Socket peer
local function open_waiting_pair()
    local _, c, peer = open_pair()
    assert(c:sndbuf(4096))
    return c, peer
end

--- expire_deadlines makes sock hand its methods deadlines that have already
--- expired, so the first deadline check after EAGAIN reports a timeout.
--- @param sock net.stream.Socket
local function expire_deadlines(sock)
    function sock:get_send_deadline()
        return self:new_send_deadline(0)
    end
end

function testcase.tcp_options_are_set_and_read_back()
    local _, c = open_pair()
    for _, name in ipairs({
        'oobinline',
        'keepalive',
        'tcpnodelay',
        'tcpcork',
    }) do
        local enabled = assert.is_boolean(c[name](c))
        assert(c[name](c, not enabled) ~= nil, name)
        assert.equal(c[name](c), not enabled)
    end
    for _, name in ipairs({
        'tcpkeepalive',
        'tcpkeepintvl',
        'tcpkeepcnt',
    }) do
        local value = assert.is_int(c[name](c))
        local next_value = value == 7 and 8 or 7
        assert.equal(c[name](c, next_value), value)
        assert.equal(c[name](c), next_value)
    end
end

if OS == 'Darwin' then
    function testcase.acceptconn_reports_listening_state()
        -- macOS defines SO_ACCEPTCONN but rejects it in getsockopt(2)
        local _, c = open_pair()
        local enabled, err = c:acceptconn()
        assert.is_nil(enabled)
        assert(error_is(err, errno.ENOPROTOOPT))
    end
else
    function testcase.acceptconn_reports_listening_state()
        local _, c, peer = open_pair()
        -- only the listening socket accepts connections
        assert.is_false(c:acceptconn())
        assert.is_false(peer:acceptconn())
    end
end

function testcase.sendfile_times_out_while_waiting_for_buffer_space()
    local c = open_waiting_pair()
    assert(c:sndtimeo(0.05))
    local sent, err, timeout = c:sendfile(new_file(LARGE), LARGE)
    assert.less(sent, LARGE)
    assert.is_nil(err)
    assert.is_true(timeout)
end

function testcase.sendfile_times_out_when_the_deadline_has_expired()
    local c = open_waiting_pair()
    expire_deadlines(c)
    local sent, err, timeout = c:sendfile(new_file(LARGE), LARGE)
    assert.less(sent, LARGE)
    assert.is_nil(err)
    assert.is_true(timeout)
end

function testcase.sendfile_retries_after_waiting_for_buffer_space()
    local c, peer = open_waiting_pair()
    local p = assert(fork())
    if p:is_child() then
        run_child(function()
            c:close()
            -- read after the parent has started to wait
            sleep(0.1)
            assert(peer:rcvtimeo(5))
            assert.equal(recv_exactly(peer, LARGE), string.rep('f', LARGE))
        end)
    end

    assert(c:sndtimeo(5))
    local sent, err, timeout = c:sendfile(new_file(LARGE), LARGE)
    assert.equal(sent, LARGE)
    assert.is_nil(err)
    assert.is_nil(timeout)
    local stat = assert(p:wait())
    assert.equal(stat.exit, 0)
end

if IS_LUA51 then
    function testcase.sendfilesync_is_unsupported()
        local _, c = open_pair()
        local sent, err, timeout = c:sendfilesync(new_file(4096), 4096)
        assert.is_nil(sent)
        assert(error_is(err, errno.EOPNOTSUPP))
        assert.is_nil(timeout)
    end
else
    function testcase.sendfilesync_sends_the_file()
        -- the default poller has no locks; install uncontended ones
        local function acquire()
            return true
        end
        gpoll.set_poller({
            write_lock = acquire,
            write_unlock = acquire,
        })
        local _, c, peer = open_pair()
        local sent, err = c:sendfilesync(new_file(4096), 4096)
        assert.equal(sent, 4096)
        assert.is_nil(err)
        assert(peer:rcvtimeo(1))
        assert.equal(recv_exactly(peer, 4096), string.rep('f', 4096))
    end
end
