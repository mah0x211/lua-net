local support = require('test.tls.stream.inet.helpers').new()
local testcase = require('testcase')
local fork = require('testcase.fork')
local run_child = require('test.fork_helpers')
local assert = require('assert')
local error_is = require('error').is
local errno = require('errno')
local inet = require('net.stream.inet')
local get_server_config = support.get_server_config

local HOST = '127.0.0.1'
local CLIENT_CONFIG
local SOCKS

function testcase.before_all()
    CLIENT_CONFIG = select(2, support.before_all())
end

function testcase.after_all()
    support.after_all()
end

function testcase.before_each()
    SOCKS = {}
end

function testcase.after_each()
    for _, sock in ipairs(SOCKS) do
        sock:close()
    end
    support.after_each()
end

--- track registers sock to be closed by after_each and returns it.
--- @param sock any
--- @return any sock
local function track(sock)
    SOCKS[#SOCKS + 1] = sock
    return sock
end

--- new_tls_pair returns a listening TLS server and a client connected to it.
--- No TLS handshake has taken place.
--- @return net.tls.stream.inet.Server server
--- @return net.tls.stream.inet.Client client
local function new_tls_pair()
    local s = track(assert(inet.server.new(HOST, 0, {
        tlscfg = get_server_config(),
    })))
    assert(s:listen())
    local port = assert(s:getsockname()):port()
    local c = track(assert(inet.client.new(HOST, port, {
        tlscfg = CLIENT_CONFIG,
    })))
    return s, c
end

--- expire_send_deadlines makes sock hand its methods send deadlines that
--- have already expired.
--- @param sock net.tls.Socket
local function expire_send_deadlines(sock)
    function sock:get_send_deadline()
        return self:new_send_deadline(0)
    end
end

function testcase.closer_and_closew_are_unsupported()
    -- TLS has no half-close
    local _, c = new_tls_pair()
    for _, method in ipairs({
        'closer',
        'closew',
    }) do
        local ok, err = c[method](c)
        assert.is_false(ok)
        assert(error_is(err, errno.EOPNOTSUPP), method)
    end
end

function testcase.write_times_out_when_the_handshake_deadline_has_expired()
    local _, c = new_tls_pair()
    expire_send_deadlines(c)
    local sent, err, timeout = c:write('x')
    assert.equal(sent, 0)
    assert.is_nil(err)
    assert.is_true(timeout)
end

function testcase.handshaked_socket_writes_until_closed()
    local s, c = new_tls_pair()
    local p = assert(fork())
    if p:is_child() then
        run_child(function()
            c:close()
            local peer = assert(s:accept())
            assert(peer:rcvtimeo(5))
            assert(peer:handshake())
            assert.equal(peer:read(), 'x')
        end)
    end

    assert(c:handshake())
    -- a second call returns at once
    assert.is_true(c:handshake())
    assert.equal(c:send('x'), 1)
    local stat = assert(p:wait())
    assert.equal(stat.exit, 0)

    -- the deadline is checked before any record is written
    local get_send_deadline = c.get_send_deadline
    expire_send_deadlines(c)
    local sent, err, timeout = c:write('y')
    assert.equal(sent, 0)
    assert.is_nil(err)
    assert.is_true(timeout)
    c.get_send_deadline = get_send_deadline

    -- the TLS session is gone after close
    c:close()
    sent, err, timeout = c:write('z')
    assert.equal(sent, 0)
    assert(error_is(err, errno.EINVAL), err)
    assert.is_nil(timeout)
end
