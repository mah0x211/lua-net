local support = require('test.tls.stream.inet.helpers').new()
local testcase = require('testcase')
local assert = require('assert')
local socket = require('net.socket')
local tls_inet = require('net.tls.stream.inet')
local tls_context = require('net.tls.context')
local new_tls_client = support.new_tls_client
local unpack = unpack or table.unpack

local CLIENT_CONFIG
local SOCKS
local PEER
local ORIGINAL

function testcase.before_all()
    CLIENT_CONFIG = select(2, support.before_all())
end

function testcase.after_all()
    support.after_all()
end

function testcase.after_each()
    if PEER then
        -- put the real TLS state back so close() can shut it down
        PEER.tls, PEER.tls_bio = ORIGINAL.tls, ORIGINAL.tls_bio
        PEER:close()
        PEER = nil
    end
    if SOCKS then
        SOCKS[2]:close()
        SOCKS = nil
    end
    support.after_each()
end

--- new_peer returns a TLS client over one end of a socket pair whose TLS
--- read is replaced by results, so read() runs without a TLS exchange.
local function new_peer(results)
    SOCKS = assert(socket.pair({
        socktype = 'stream',
    }))
    local client = assert(new_tls_client())
    local ctx =
        assert(tls_context.connect(client, SOCKS[1]:fd(), CLIENT_CONFIG))
    PEER = tls_inet.Client(SOCKS[1], ctx)
    ORIGINAL = {
        tls = PEER.tls,
        tls_bio = PEER.tls_bio,
    }
    PEER.handshaked = true
    PEER.tls = {
        read = function()
            local result = table.remove(results, 1)
            return unpack(result, 1, result.n)
        end,
    }
    PEER.tls_bio = {
        drain = function()
            return 0
        end,
        fill = function()
            return 1
        end,
    }

    local log = {
        taken = {},
        released = {},
    }
    local new_recv = PEER.new_recv_deadline
    local release = PEER.release_deadline
    function PEER:new_recv_deadline(sec)
        local deadline, s = new_recv(self, sec)
        log.taken[#log.taken + 1] = deadline
        return deadline, s
    end
    function PEER:release_deadline(deadline)
        if deadline then
            log.released[#log.released + 1] = deadline
        end
        release(self, deadline)
    end
    return PEER, log
end

function testcase.read_after_handshake_without_waiting_takes_no_deadline()
    local peer, log = new_peer({
        {
            n = 1,
            'hello',
        },
    })
    assert.equal(peer:read(), 'hello')
    assert.equal(log.taken, {})
end

function testcase.read_that_waits_takes_one_deadline_and_releases_it()
    local peer, log = new_peer({
        {
            n = 3,
            nil,
            nil,
            tls_context.WANT_READ,
        },
        {
            n = 1,
            'hello',
        },
    })
    assert.equal(peer:read(), 'hello')
    assert.equal(#log.taken, 1)
    assert.equal(log.released, log.taken)
end
