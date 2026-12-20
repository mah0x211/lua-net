local testcase = require('testcase')
local assert = require('assert')
local socket = require('net.socket')
local helpers = require('test.socket_helpers')
local native_int = helpers.native_int
local decode_native_int = helpers.decode_native_int
local unlike = helpers.unlike

local uname = assert(io.popen('uname -s'))
local OS = assert(uname:read('*l'))
assert(uname:close())

function testcase.sendmsg_cmsg_ip_tos_udp()
    -- A per-message TOS must reach the peer, not just serialize successfully.
    local server = assert(socket.bind_inet('127.0.0.1', 0, {
        socktype = 'dgram',
        protocol = 'udp',
    }))
    local previous, opt_err = server:ip_recvtos(true)
    assert.is_boolean(previous)
    assert.is_nil(opt_err)
    local enabled
    enabled, opt_err = server:ip_recvtos()
    assert.is_true(enabled)
    assert.is_nil(opt_err)
    local sai = assert(server:getsockname())
    local client = assert(socket.new_inet({
        socktype = 'dgram',
        protocol = 'udp',
    }))

    -- the TOS sent must differ from the one the socket applies by default,
    -- or the peer cannot tell whether the control message took effect
    assert.equal(client:sendmsg('b', sai), 1)
    assert(server:recvable(1))
    local baseline = assert(server:recvmsg(1, 128))
    assert.equal(baseline.data, 'b')
    assert(baseline.cmsgs and baseline.cmsgs[1], 'baseline TOS cmsg missing')
    local tos = unlike(decode_native_int(baseline.cmsgs[1].data), 16, 32)
    local len, err, again = client:sendmsg('q', sai, {
        {
            level = 'ip',
            type = 'tos',
            data = native_int(tos),
        },
    })
    assert.equal(len, 1)
    assert.is_nil(err)
    assert.is_false(again)

    assert(server:recvable(1))
    local msg = assert(server:recvmsg(1, 128))
    assert.equal(msg.data, 'q')
    assert(msg.cmsgs and #msg.cmsgs > 0, 'received TOS cmsg should be present')
    local cm = msg.cmsgs[1]
    assert.equal(cm.level, 'ip')
    assert(type(cm.type) == 'string' or type(cm.type) == 'number',
           'cm.type must be string or number')
    assert.is_string(cm.data)
    assert.equal(decode_native_int(cm.data), tos)

    client:close()
    server:close()
end

if OS == 'Linux' then
    function testcase.sendmsg_cmsg_ip_ttl_udp()
        -- Receive a per-message TTL distinct from the socket default.
        local server = assert(socket.bind_inet('127.0.0.1', 0, {
            socktype = 'dgram',
            protocol = 'udp',
        }))
        local previous, opt_err = server:ip_recvttl(true)
        assert.is_boolean(previous)
        assert.is_nil(opt_err)
        local enabled
        enabled, opt_err = server:ip_recvttl()
        assert.is_true(enabled)
        assert.is_nil(opt_err)
        local sai = assert(server:getsockname())
        local client = assert(socket.new_inet({
            socktype = 'dgram',
            protocol = 'udp',
        }))

        -- the TTL sent must differ from the socket default (see TOS above)
        assert.equal(client:sendmsg('b', sai), 1)
        assert(server:recvable(1))
        local baseline = assert(server:recvmsg(1, 128))
        assert.equal(baseline.data, 'b')
        assert(baseline.cmsgs and baseline.cmsgs[1], 'baseline TTL cmsg missing')
        local ttl = unlike(decode_native_int(baseline.cmsgs[1].data), 37, 38)
        local len, err, again = client:sendmsg('p', sai, {
            {
                level = 'ip',
                type = 'ttl',
                data = native_int(ttl),
            },
        })
        assert.equal(len, 1)
        assert.is_nil(err)
        assert.is_false(again)

        assert(server:recvable(1))
        local msg = assert(server:recvmsg(1, 128))
        assert.equal(msg.data, 'p')
        assert(msg.cmsgs and #msg.cmsgs > 0,
               'received TTL cmsg should be present')
        local cm = msg.cmsgs[1]
        assert.equal(cm.level, 'ip')
        assert.equal(cm.type, 'ttl')
        assert.is_string(cm.data)
        assert.equal(decode_native_int(cm.data), ttl)

        client:close()
        server:close()
    end
else
    function testcase.sendmsg_cmsg_ip_ttl_udp()
        print('skipped: only Linux applies an IP_TTL control message on ' ..
                  'send; macOS ignores it')
    end
end

function testcase.sendmsg_cmsg_ipv6_hoplimit_udp()
    -- Receive a per-message IPv6 hoplimit distinct from the socket default.
    local server = assert(socket.bind_inet('::1', 0, {
        socktype = 'dgram',
        protocol = 'udp',
    }))
    local previous, opt_err = server:ipv6_recvhoplimit(true)
    assert.is_boolean(previous)
    assert.is_nil(opt_err)
    local enabled
    enabled, opt_err = server:ipv6_recvhoplimit()
    assert.is_true(enabled)
    assert.is_nil(opt_err)
    local sai = assert(server:getsockname())
    local client = assert(socket.new_inet6({
        socktype = 'dgram',
        protocol = 'udp',
    }))

    -- the hoplimit sent must differ from the socket default (see TOS above)
    assert.equal(client:sendmsg('b', sai), 1)
    assert(server:recvable(1))
    local baseline = assert(server:recvmsg(1, 128))
    assert.equal(baseline.data, 'b')
    assert(baseline.cmsgs and baseline.cmsgs[1],
           'baseline hoplimit cmsg missing')
    local hoplimit = unlike(decode_native_int(baseline.cmsgs[1].data), 37, 38)
    local len, err, again = client:sendmsg('h', sai, {
        {
            level = 'ipv6',
            type = 'hoplimit',
            data = native_int(hoplimit),
        },
    })
    assert.equal(len, 1)
    assert.is_nil(err)
    assert.is_false(again)

    assert(server:recvable(1))
    local msg = assert(server:recvmsg(1, 128))
    assert.equal(msg.data, 'h')
    assert.equal(#msg.cmsgs, 1)
    local cm = msg.cmsgs[1]
    assert.equal(cm.level, 'ipv6')
    assert.equal(cm.type, 'hoplimit')
    assert.equal(decode_native_int(cm.data), hoplimit)

    client:close()
    server:close()
end
