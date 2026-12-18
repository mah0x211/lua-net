local testcase = require('testcase')
local assert = require('assert')
local fileno = require('io.fileno')
local fopen = require('io.fopen')
local error_is = require('error').is
local errno = require('errno')
local unix = require('net.stream.unix')
local socket = require('net.socket')
local call_at_fd_limit = require('test.socket_helpers').call_at_fd_limit

local PATHNAME
local TESTFILE
local SERVER, CLIENT, PEER
local RECEIVED_FD

local TMPPATHS = {}

--- Tracked tmpname(): the path is removed by after_each even when a
--- test fails midway, so no unix socket or temp file is left behind.
--- @return string path
local function tmpname()
    local path = os.tmpname()
    TMPPATHS[#TMPPATHS + 1] = path
    return path
end

function testcase.before_each()
    -- os.tmpname yields a fresh path per test so runs never collide.
    PATHNAME = tmpname()
    os.remove(PATHNAME)
    TESTFILE = tmpname()
    os.remove(TESTFILE)
end

function testcase.after_each()
    if RECEIVED_FD then
        socket.close(RECEIVED_FD)
        RECEIVED_FD = nil
    end
    for i = #TMPPATHS, 1, -1 do
        os.remove(TMPPATHS[i])
        TMPPATHS[i] = nil
    end

    if PEER then
        PEER:close()
        PEER = nil
    end
    if CLIENT then
        CLIENT:close()
        CLIENT = nil
    end
    if SERVER then
        SERVER:close()
        SERVER = nil
    end
    os.remove(PATHNAME)
    os.remove(TESTFILE)
end

-- open_pair sets SERVER/CLIENT/PEER so after_each closes them.
local function open_pair()
    SERVER = assert(unix.server.new(PATHNAME))
    assert(SERVER:listen())
    CLIENT = assert(unix.client.new(PATHNAME))
    PEER = assert(SERVER:accept())
    return SERVER, CLIENT, PEER
end

function testcase.server_new()
    -- test that create new instance of net.stream.unix.Server
    local s, _, ai = assert(unix.server.new(PATHNAME))
    assert.match(tostring(s), '^net.stream.unix.Server: ', false)
    assert.match(tostring(ai), '^net.addrinfo: ', false)
    assert(s:isnonblock(), 'nonblocking mode')
    assert.equal(s:family(), 'unix')
    assert.equal(s:socktype(), 'stream')
    assert.equal(s:protocol(), 'auto')
    assert.equal(ai:addr(), PATHNAME)
    assert.equal(assert(s:getsockname()):addr(), PATHNAME)
    s:close()

    -- test that returns an error that already in use
    local _, err = unix.server.new(PATHNAME)
    assert.not_nil(error_is(err, errno.EADDRINUSE))

    -- test that returns an error that name too long
    _, err = unix.server.new('./long-name-' .. string.rep('0', 500) .. '.sock')
    assert.not_nil(error_is(err, errno.ENAMETOOLONG))
end

function testcase.client_new()
    local s = assert(unix.server.new(PATHNAME))
    assert(s:listen())

    -- test that create new instance of net.stream.unix.Client
    local c, _, _, ai = assert(unix.client.new(PATHNAME))
    assert.match(tostring(c), '^net.stream.unix.Client: ', false)
    assert.match(tostring(ai), '^net.addrinfo: ', false)
    assert(c:isnonblock(), 'nonblocking mode')
    assert.equal(c:family(), 'unix')
    assert.equal(c:socktype(), 'stream')
    assert.equal(c:protocol(), 'auto')
    assert.equal(ai:addr(), PATHNAME)
    assert.equal(assert(c:getpeername()):addr(), PATHNAME)
    assert(c:close())

    -- test that returns an error that name too long
    local _, err = unix.client.new('./long-name-' .. string.rep('0', 500) ..
                                       '.sock')
    assert.not_nil(error_is(err, errno.ENAMETOOLONG))

    -- test that returns an error that not found
    local missing_path = tmpname()
    os.remove(missing_path)
    _, err = unix.client.new(missing_path)
    assert.not_nil(error_is(err, errno.ENOENT))

    s:close()
end

function testcase.accept()
    local _, _, peer = open_pair()
    assert.match(tostring(peer), '^net.stream.unix.Socket: ', false)
    assert.equal(assert(peer:getsockname()):addr(), PATHNAME)
end

function testcase.accept_sec_timeout()
    -- accept and acceptfd with a sec argument report the timeout
    -- indication when no connection arrives within the deadline
    local s = assert(unix.server.new(PATHNAME))
    assert(s:listen())

    local clock = require('time.clock').gettime
    local started = clock()
    local sock, err, timeout = s:accept(nil, 0.05)
    assert.greater_or_equal(clock() - started, 0.04)
    assert.is_nil(sock)
    assert.is_nil(err)
    assert.is_true(timeout)

    started = clock()
    local fd, ferr, ftimeout = s:acceptfd(nil, 0.05)
    assert.greater_or_equal(clock() - started, 0.04)
    assert.is_nil(fd)
    assert.is_nil(ferr)
    assert.is_true(ftimeout)
    assert(s:close())
end

function testcase.write_read()
    local _, c, peer = open_pair()
    assert(c:write('hello'))
    assert.equal(assert(peer:read()), 'hello')
end

function testcase.send_recv()
    local _, c, peer = open_pair()
    assert(c:send('hello'))
    -- peek does not consume the stream bytes, so a subsequent recv sees the
    -- same bytes.
    assert.equal(assert(peer:recv(nil, 'peek')), 'hello')
    assert.equal(assert(peer:recv()), 'hello')
end

function testcase.sendfile_recv()
    local _, c, peer = open_pair()
    local f = assert(io.open(TESTFILE, 'w+'))
    assert(f:write('hello'))
    assert(f:flush())
    assert.equal(c:sendfile(f, f:seek('end')), 5)
    assert.equal(assert(peer:recv()), 'hello')
end

function testcase.sendmsg_recvmsg()
    local _, c, peer = open_pair()
    -- new (msg:string) API; cmsg / addr are not used on connected unix.
    assert.equal(assert(c:sendmsg('hello')), 5)
    assert.equal(assert(peer:recvmsg(5)).data, 'hello')

    assert.equal(assert(c:sendmsg('world')), 5)
    assert.equal(assert(peer:recvmsg(5)).data, 'world')
end

function testcase.sendfd_recvfd()
    local _, c, peer = open_pair()
    -- send an open fd from client, recv it on peer, verify contents.
    local f = assert(io.open(TESTFILE, 'w+'))
    assert(f:write('hello'))
    assert(f:flush())
    assert(c:sendfd(fileno(f)))
    f:close()

    RECEIVED_FD = assert(assert(peer:recvfd()):get())
    -- fopen duplicates the fd rather than taking ownership of it.
    f = assert(fopen(RECEIVED_FD, 'r'))
    assert(socket.close(RECEIVED_FD))
    RECEIVED_FD = nil
    f:seek('set', 0)
    assert.equal(f:read('*a'), 'hello')
    assert(f:close())
end

function testcase.pair()
    -- unix stream pair does not need a filesystem path.
    local sp = assert(unix.pair())
    assert.equal(#sp, 2)
    sp[2]:rcvtimeo(0.1)
    assert.equal(sp[1]:send('pair'), 4)
    assert.equal(sp[2]:recv(4), 'pair')
    for _, s in ipairs(sp) do
        assert.match(tostring(s), '^net.stream.unix.Socket: ', false)
        s:close()
    end
end

function testcase.shutdown_directions()
    local sp = assert(unix.pair())
    sp[1]:rcvtimeo(0.1)
    sp[2]:rcvtimeo(0.1)
    assert(sp[1]:closer())
    local data, err, timeout = sp[1]:recv(1)
    assert.is_nil(data)
    assert.is_nil(err)
    assert.is_nil(timeout)
    assert.equal(sp[1]:send('open'), 4)
    assert.equal(sp[2]:recv(4), 'open')
    assert(sp[1]:close())
    assert(sp[2]:close())

    sp = assert(unix.pair())
    sp[1]:rcvtimeo(0.1)
    sp[2]:rcvtimeo(0.1)
    assert(sp[1]:closew())
    data, err, timeout = sp[2]:recv(1)
    assert.is_nil(data)
    assert.is_nil(err)
    assert.is_nil(timeout)
    assert.equal(sp[2]:send('open'), 4)
    assert.equal(sp[1]:recv(4), 'open')
    assert(sp[1]:close())
    assert(sp[2]:close())

    sp = assert(unix.pair())
    assert(sp[1]:close(true, true))
    assert.equal(sp[1]:fd(), -1)
    assert(sp[2]:close())
end

function testcase.client_and_server_new_reject_invalid_options()
    assert.match(assert.throws(unix.client.new, PATHNAME, {
        deadline = 'foo',
    }), 'opts.deadline must be finite number', false)
    assert.match(assert.throws(unix.client.new, PATHNAME, {
        tlscfg = 'foo',
    }), 'opts.tlscfg must be table', false)
    assert.match(assert.throws(unix.server.new, 1), 'pathname must be string',
                 false)
end

function testcase.pair_reports_an_error_when_no_descriptor_is_available()
    local sp, err = call_at_fd_limit(unix.pair)
    assert.is_nil(sp)
    assert(error_is(err, errno.EMFILE))
end

function testcase.wrap_returns_a_socket_for_the_descriptor()
    -- unwrap hands the descriptor over, so only the wrapped socket owns it
    local raw = assert(socket.new_unix({
        socktype = 'stream',
    }))
    local fd = raw:unwrap()
    local s, err = unix.wrap(fd)
    if not s then
        socket.close(fd)
    end
    assert(s, err)
    assert.match(tostring(s), '^net.stream.unix.Socket: ', false)
    assert.equal(s:fd(), fd)
    assert(s:close())

    raw = assert(socket.new_unix({
        socktype = 'stream',
    }))
    fd = raw:fd()
    raw:close()
    s, err = unix.wrap(fd)
    assert.is_nil(s)
    assert(error_is(err, errno.EBADF))
end
