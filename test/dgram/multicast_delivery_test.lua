local testcase = require('testcase')
local assert = require('assert')
local addrinfo = require('net.addrinfo')
local inet = require('net.dgram.inet')
local socket = require('net.socket')
local loopback_ifname = require('test.socket_helpers').loopback_ifname

local uname = assert(io.popen('uname -s'))
local OS = assert(uname:read('*l'))
assert(uname:close())

-- These tests check that a membership filter changes which datagrams reach
-- the socket, not only that setsockopt accepts it. The sender and the
-- receivers share the loopback interface.
--
-- A datagram that should arrive is awaited on the receiver itself, so its
-- arrival does not depend on any ordering. A datagram that should be
-- dropped cannot be awaited, so a witness socket without a filter, bound to
-- the same port and joined to the same group, receives it first: the
-- kernel hands one multicast datagram to every matching socket in a single
-- pass, so once the witness has it, the receiver's copy is queued or
-- dropped within that pass. The receiver is then given DROP_WAIT seconds,
-- far longer than that pass takes, to show it did not get a copy.

-- seconds to wait for a datagram that must arrive
local RECV_TIMEOUT = 5
-- seconds the receiver is given, after the witness got the datagram, to
-- show that its own copy was dropped
local DROP_WAIT = 0.2

local SOCKS = {}

function testcase.after_each()
    for i = #SOCKS, 1, -1 do
        SOCKS[i]:close()
        SOCKS[i] = nil
    end
end

local FAMILIES = {
    v4 = {
        new_ai = addrinfo.inet,
        any = '0.0.0.0',
        src = '127.0.0.1',
        -- an address that never sends on this host (RFC 5737)
        other = '192.0.2.1',
        group = '239.255.42.1',
    },
    v6 = {
        new_ai = addrinfo.inet6,
        any = '::',
        src = '::1',
        -- an address that never sends on this host (RFC 3849)
        other = '2001:db8::1',
        group = 'ff12::4242',
    },
}

-- the sockets bound to the group's port share it
local SHARED_PORT = {
    reuseaddr = true,
    reuseport = true,
}

--- new_bound returns a dgram socket bound to host and port.
--- @param fam table
--- @param host string
--- @param port integer
--- @param opts table?
--- @return net.dgram.inet.Socket sock
local function new_bound(fam, host, port, opts)
    local ai = assert(fam.new_ai(host, port, {
        socktype = 'dgram',
        protocol = 'udp',
    }))
    local raw = assert(socket.bind_inet(ai, opts))
    local fd = assert(raw:unwrap())
    local sock, err = inet.wrap(fd)
    if not sock then
        socket.close(fd)
    end
    sock = assert(sock, err)
    SOCKS[#SOCKS + 1] = sock
    return sock
end

--- setup returns a receiver, a witness on the receiver's port that joins
--- the group without a filter, a sender on the loopback interface, and the
--- addresses the tests use.
--- @param fam table
--- @return table env
local function setup(fam)
    local ifname = assert(loopback_ifname())
    local receiver = new_bound(fam, fam.any, 0, SHARED_PORT)
    local port = assert(receiver:getsockname()):port()
    local witness = new_bound(fam, fam.any, port, SHARED_PORT)
    local sender = new_bound(fam, fam.src, 0)
    local _, err = sender:mcastif(ifname)
    assert.is_nil(err)
    witness:rcvtimeo(RECV_TIMEOUT)

    local group = assert(fam.new_ai(fam.group, port, {
        socktype = 'dgram',
    }))
    assert(witness:mcastjoin(group, ifname))

    return {
        ifname = ifname,
        receiver = receiver,
        witness = witness,
        sender = sender,
        group = group,
        src = assert(fam.new_ai(fam.src, 0)),
        other = assert(fam.new_ai(fam.other, 0)),
    }
end

--- recv_multicast receives one datagram on sock within sec seconds and
--- checks that it is the multicast datagram from the sender.
--- @param sock net.dgram.inet.Socket
--- @param sec number
--- @param fam table
--- @return boolean received false if sec elapsed first
local function recv_multicast(sock, sec, fam)
    sock:rcvtimeo(sec)
    local msg, err, timeout, ai = sock:recvfrom()
    assert.is_nil(err)
    if timeout then
        return false
    end
    assert.equal(msg, 'multicast')
    assert.equal(ai:addr(), fam.src)
    return true
end

--- assert_delivered sends a multicast datagram and checks that the
--- receiver gets it.
--- @param env table
--- @param fam table
local function assert_delivered(env, fam)
    assert.equal(env.sender:sendto('multicast', env.group), 9)
    assert.is_true(recv_multicast(env.witness, RECV_TIMEOUT, fam))
    assert.is_true(recv_multicast(env.receiver, RECV_TIMEOUT, fam))
end

--- assert_dropped sends a multicast datagram and checks that the receiver
--- does not get it although the witness does.
--- @param env table
--- @param fam table
local function assert_dropped(env, fam)
    assert.equal(env.sender:sendto('multicast', env.group), 9)
    assert.is_true(recv_multicast(env.witness, RECV_TIMEOUT, fam))
    assert.is_false(recv_multicast(env.receiver, DROP_WAIT, fam))
end

local function check_join_delivers(fam)
    -- an any-source membership delivers the datagram; this also shows that
    -- loopback carries the multicast datagram, so a drop observed by the
    -- other tests comes from the filter
    local env = setup(fam)
    assert(env.receiver:mcastjoin(env.group, env.ifname))
    assert_delivered(env, fam)
end

local function check_block_drops(fam)
    local env = setup(fam)
    assert(env.receiver:mcastjoin(env.group, env.ifname))
    assert(env.receiver:mcastblocksrc(env.group, env.src, env.ifname))
    assert_dropped(env, fam)
    -- unblocking the source delivers its datagrams again
    assert(env.receiver:mcastunblocksrc(env.group, env.src, env.ifname))
    assert_delivered(env, fam)
end

local function check_joinsrc_drops_unlisted(fam)
    local env = setup(fam)
    assert(env.receiver:mcastjoinsrc(env.group, env.other, env.ifname))
    assert_dropped(env, fam)
end

local function check_joinsrc_delivers_listed(fam)
    local env = setup(fam)
    assert(env.receiver:mcastjoinsrc(env.group, env.src, env.ifname))
    assert_delivered(env, fam)
end

-- the kernels other than Linux that these tests run on (macOS) accept a
-- block and report it as active, but still deliver datagrams from the
-- blocked source
local BLOCK_SKIP_REASON = OS ~= 'Linux' and
                              ('skipped: the %s kernel does not drop datagrams from a blocked source'):format(
                                  OS)

-- the Linux loopback interface has no route for IPv6 multicast, so sending
-- fails with ENETUNREACH
local V6_SKIP_REASON = OS == 'Linux' and
                           'skipped: the Linux loopback interface does not route IPv6 multicast'

function testcase.mcastjoin_delivers_from_any_source_v4()
    check_join_delivers(FAMILIES.v4)
end

if BLOCK_SKIP_REASON then
    function testcase.mcastblocksrc_drops_blocked_source_v4()
        print(BLOCK_SKIP_REASON)
    end
else
    function testcase.mcastblocksrc_drops_blocked_source_v4()
        check_block_drops(FAMILIES.v4)
    end
end

function testcase.mcastjoinsrc_drops_unlisted_source_v4()
    check_joinsrc_drops_unlisted(FAMILIES.v4)
end

function testcase.mcastjoinsrc_delivers_listed_source_v4()
    check_joinsrc_delivers_listed(FAMILIES.v4)
end

if V6_SKIP_REASON then
    function testcase.mcastjoin_delivers_from_any_source_v6()
        print(V6_SKIP_REASON)
    end

    function testcase.mcastjoinsrc_drops_unlisted_source_v6()
        print(V6_SKIP_REASON)
    end

    function testcase.mcastjoinsrc_delivers_listed_source_v6()
        print(V6_SKIP_REASON)
    end
else
    function testcase.mcastjoin_delivers_from_any_source_v6()
        check_join_delivers(FAMILIES.v6)
    end

    function testcase.mcastjoinsrc_drops_unlisted_source_v6()
        check_joinsrc_drops_unlisted(FAMILIES.v6)
    end

    function testcase.mcastjoinsrc_delivers_listed_source_v6()
        check_joinsrc_delivers_listed(FAMILIES.v6)
    end
end

-- an IPv6 block test runs nowhere yet: Linux, which applies the block,
-- cannot send IPv6 multicast over loopback, and macOS does not apply it
function testcase.mcastblocksrc_drops_blocked_source_v6()
    print(V6_SKIP_REASON or BLOCK_SKIP_REASON)
end
