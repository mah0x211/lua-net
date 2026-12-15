local testcase = require('testcase')
local assert = require('assert')
local unix = require('net.stream.unix')
local dgram_unix = require('net.dgram.unix')

local PATHNAME
local SOCKETS = {}

local function keep(sock)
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
end

local function open_pair()
    local server = keep(assert(unix.server.new(PATHNAME)))
    assert(server:listen())
    local client = keep(assert(unix.client.new(PATHNAME)))
    local peer = keep(assert(server:accept()))
    return server, client, peer
end

--- track records the deadlines a socket takes and releases through its
--- protected API.
local function track(sock)
    local log = {
        taken = {},
        released = {},
    }
    local new_recv = sock.new_recv_deadline
    local new_send = sock.new_send_deadline
    local release = sock.release_deadline
    function sock:new_recv_deadline(sec)
        local deadline, s = new_recv(self, sec)
        log.taken[#log.taken + 1] = deadline
        return deadline, s
    end
    function sock:new_send_deadline(sec)
        local deadline, s = new_send(self, sec)
        log.taken[#log.taken + 1] = deadline
        return deadline, s
    end
    function sock:release_deadline(deadline)
        if deadline then
            log.released[#log.released + 1] = deadline
        end
        release(self, deadline)
    end
    return log
end

--- assert that the operation took one deadline and released it once
local function assert_taken_once(log)
    assert.equal(#log.taken, 1)
    assert.equal(log.released, log.taken)
end

function testcase.read_without_waiting_takes_no_deadline()
    local _, client, peer = open_pair()
    local log = track(peer)
    for _, method in ipairs({
        'read',
        'recv',
    }) do
        assert.equal(client:write('hello'), 5)
        assert.equal(peer[method](peer), 'hello')
    end
    assert(client:write('hello'))
    assert.equal(assert(peer:recvmsg(5)).data, 'hello')
    assert.equal(log.taken, {})
    assert.equal(log.released, {})
end

function testcase.read_that_times_out_releases_its_deadline()
    for _, method in ipairs({
        'read',
        'recv',
        'recvmsg',
    }) do
        local _, _, peer = open_pair()
        assert(peer:rcvtimeo(0.01))
        local log = track(peer)
        local msg, err, timeout = peer[method](peer, 5)
        assert.is_nil(msg)
        assert.is_nil(err)
        assert.is_true(timeout)
        assert_taken_once(log)
        os.remove(PATHNAME)
    end
end

function testcase.write_without_waiting_takes_no_deadline()
    local _, client, peer = open_pair()
    local log = track(client)
    assert.equal(client:write('hello'), 5)
    assert.equal(client:send('hello'), 5)
    assert.equal(client:sendmsg('hello'), 5)
    assert.equal(peer:read(), 'hellohellohello')
    assert.equal(log.taken, {})
end

function testcase.write_that_times_out_releases_its_deadline()
    for _, method in ipairs({
        'write',
        'send',
        'sendmsg',
    }) do
        local _, client = open_pair()
        assert(client:sndtimeo(0.01))
        local log = track(client)
        -- nobody reads, so the socket buffer fills and the write waits
        local _, err, timeout = client[method](client,
                                               string.rep('x', 8 * 1024 * 1024))
        assert.is_nil(err)
        assert.is_true(timeout)
        assert_taken_once(log)
        os.remove(PATHNAME)
    end
end

function testcase.read_that_fails_after_waiting_releases_its_deadline()
    local _, client, peer = open_pair()
    assert(peer:rcvtimeo(1))
    local log = track(peer)
    -- the peer closes while the read waits: the read returns EOF
    local wait_readable = peer.wait_readable
    function peer:wait_readable(sec)
        client:close()
        return wait_readable(self, sec)
    end
    local msg, err, timeout = peer:read()
    assert.is_nil(msg)
    assert.is_nil(err)
    assert.is_nil(timeout)
    assert_taken_once(log)
end

function testcase.accept_that_times_out_releases_its_deadline()
    for _, method in ipairs({
        'accept',
        'acceptfd',
    }) do
        local server = keep(assert(unix.server.new(PATHNAME)))
        assert(server:listen())
        local log = track(server)
        local sock, err, timeout = server[method](server, nil, 0.01)
        assert.is_nil(sock)
        assert.is_nil(err)
        assert.is_true(timeout)
        assert_taken_once(log)
        os.remove(PATHNAME)
    end
end

function testcase.accept_with_a_pending_connection_takes_no_deadline()
    local server = keep(assert(unix.server.new(PATHNAME)))
    assert(server:listen())
    local log = track(server)
    -- with and without a timeout
    for _, sec in ipairs({
        false,
        1,
    }) do
        keep(assert(unix.client.new(PATHNAME)))
        keep(assert(server:accept(nil, sec or nil)))
    end
    assert.equal(log.taken, {})
end

function testcase.recvfrom_that_times_out_releases_its_deadline()
    local sock = keep(assert(dgram_unix.new()))
    assert(sock:bind(PATHNAME))
    assert(sock:rcvtimeo(0.01))
    local log = track(sock)
    local msg, err, timeout = sock:recvfrom()
    assert.is_nil(msg)
    assert.is_nil(err)
    assert.is_true(timeout)
    assert_taken_once(log)
end
