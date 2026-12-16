local testcase = require('testcase')
local assert = require('assert')
local socket = require('net.socket')

-- recv, recvfrom and read take a request of up to NET_RECV_STACK_SIZE bytes
-- (16 KiB unless the build overrides it) into a buffer on the C stack, and a
-- larger one into a userdata.  Each case below runs on both sides of that
-- boundary.
local STACK_SIZE = 16 * 1024
local SIZES = {
    STACK_SIZE,
    STACK_SIZE + 1,
}
local FUNCS = {
    'recv',
    'recvfrom',
    'read',
}

-- A payload whose bytes depend on their offset, so a misplaced or stale
-- byte cannot go unnoticed.
local function payload(n)
    local t = {}
    for i = 1, n do
        t[i] = string.char(i % 251)
    end
    return table.concat(t)
end

local function new_pair(size)
    local socks = assert(socket.pair({
        socktype = 'stream',
    }))
    -- room for a whole payload in either direction, so writing it never
    -- waits for the reader
    assert(socks[1]:sndbuf(size * 4))
    assert(socks[2]:rcvbuf(size * 4))
    return socks[1], socks[2]
end

local function write_all(sock, data)
    local sent = 0
    while sent < #data do
        local n, err, again = sock:send(data:sub(sent + 1))
        assert.is_nil(err)
        assert.is_false(again)
        sent = sent + n
    end
end

function testcase.receives_payload_on_both_sides_of_stack_buffer()
    for _, fname in ipairs(FUNCS) do
        for _, size in ipairs(SIZES) do
            local a, b = new_pair(size)
            local data = payload(size)
            write_all(a, data)
            assert(b:recvable(1))

            local chunks = {}
            local got = 0
            while got < size do
                local msg, err, again = b[fname](b, size)
                assert.is_nil(err)
                assert.is_nil(again)
                assert.is_string(msg)
                assert.less_or_equal(#msg, size)
                chunks[#chunks + 1] = msg
                got = got + #msg
            end
            assert.equal(table.concat(chunks), data)

            a:close()
            b:close()
        end
    end
end

function testcase.reports_again_on_both_sides_of_stack_buffer()
    for _, fname in ipairs(FUNCS) do
        for _, size in ipairs(SIZES) do
            local a, b = new_pair(size)
            local msg, err, again = b[fname](b, size)
            assert.is_nil(msg)
            assert.is_nil(err)
            assert.is_true(again)
            a:close()
            b:close()
        end
    end
end

function testcase.reads_a_short_message_into_a_large_request()
    -- a request larger than the data returns only the data, from either
    -- buffer
    for _, fname in ipairs(FUNCS) do
        for _, size in ipairs(SIZES) do
            local a, b = new_pair(size)
            write_all(a, 'hello')
            assert(b:recvable(1))
            local msg, err, again = b[fname](b, size)
            assert.equal(msg, 'hello')
            assert.is_nil(err)
            assert.is_nil(again)
            a:close()
            b:close()
        end
    end
end
