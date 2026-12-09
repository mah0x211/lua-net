local support = require('test.tls.stream.inet.helpers').new()
local testcase = require('testcase')
local fork = require('testcase.fork')
local run_child = require('test.fork_helpers')
local offset_payload = require('test.offset_payload')
local assert = require('assert')
local inet = require('net.stream.inet')
local get_server_config = support.get_server_config

local TESTFILE, CLIENT_CONFIG

function testcase.before_all()
    TESTFILE, CLIENT_CONFIG = support.before_all()
end

function testcase.after_all()
    support.after_all()
end

function testcase.after_each()
    support.after_each()
end

function testcase.sendfile_recv()
    -- create large file
    local f = assert(io.open(TESTFILE, 'w+'))
    local msg = offset_payload(65 * 1024)
    assert(f:write(msg))
    assert(f:flush())
    local fsize = f:seek('end')

    local host = '127.0.0.1'
    local s = assert(inet.server.new(host, 0, {
        reuseaddr = true,
        reuseport = true,
        tlscfg = get_server_config(),
    }))
    assert(s:listen())
    local port = assert(s:getsockname()):port()

    -- test that communicates with sendfile and recv
    local p = assert(fork())
    if p:is_child() then
        run_child(function()
            s:close()
            local c = assert(inet.client.new(host, port, {
                tlscfg = CLIENT_CONFIG,
            }))

            -- sendfile
            local remain = fsize
            local offset = 0
            repeat
                local sent, err, timeout = c:sendfile(f, remain, offset)
                assert(not err, err)
                -- update next params
                offset = assert.less_or_equal(offset + sent, fsize)
                remain = assert.greater_or_equal(remain - sent, 0)
            until not timeout

            -- wait for peer to close
            c:read()
            c:close()
        end)
    end

    local peer = assert(s:accept())
    assert.match(tostring(peer), '^net.tls.stream.inet.Socket: ', false)

    local total = 0
    local tbl = {}
    while total < fsize do
        local data = assert(peer:recv())
        total = total + #data
        assert.less_or_equal(total, fsize)
        tbl[#tbl + 1] = data
    end
    assert.equal(table.concat(tbl), msg)

    peer:close()
    s:close()
    f:close()
    local stat = assert(p:wait())
    assert.is_nil(stat.sigterm)
    assert.equal(stat.exit, 0)
end

function testcase.sendfile_recv_with_offset()
    -- sendfile(f, bytes, offset>0) transfers the bytes starting at
    -- `offset`.
    local f = assert(io.open(TESTFILE, 'w+'))
    local msg = 'hello world - sendfile offset nil bytes regression'
    assert(f:write(msg))
    assert(f:flush())
    local offset = 6 -- skip "hello "
    local expected = msg:sub(offset + 1)

    local host = '127.0.0.1'
    local s = assert(inet.server.new(host, 0, {
        reuseaddr = true,
        reuseport = true,
        tlscfg = get_server_config(),
    }))
    assert(s:listen())
    local port = assert(s:getsockname()):port()

    local p = assert(fork())
    if p:is_child() then
        run_child(function()
            s:close()
            local c = assert(inet.client.new(host, port, {
                tlscfg = CLIENT_CONFIG,
            }))
            local sent, err, timeout = c:sendfile(f, #expected, offset)
            assert.equal(sent, #expected)
            assert.is_nil(err)
            assert.is_nil(timeout)
            -- wait for peer to close before shutting down TLS
            c:read()
            c:close()
        end)
    end

    local peer = assert(s:accept())
    local total = 0
    local chunks = {}
    while total < #expected do
        local data = assert(peer:recv())
        total = total + #data
        chunks[#chunks + 1] = data
    end
    assert.equal(total, #expected)
    assert.equal(table.concat(chunks), expected)

    peer:close()
    s:close()
    f:close()
    local stat = assert(p:wait())
    assert.is_nil(stat.sigterm)
    assert.equal(stat.exit, 0)
end

function testcase.sendfile_stops_at_eof()
    -- Regression: sendfile(f, bytes, offset) with bytes larger than the
    -- remaining file must not spin on pread returning the empty string.
    -- The wrapper stops at EOF and reports what it managed to transfer.
    local f = assert(io.open(TESTFILE, 'w+'))
    local msg = 'short'
    assert(f:write(msg))
    assert(f:flush())

    local host = '127.0.0.1'
    local s = assert(inet.server.new(host, 0, {
        reuseaddr = true,
        reuseport = true,
        tlscfg = get_server_config(),
    }))
    assert(s:listen())
    local port = assert(s:getsockname()):port()

    local p = assert(fork())
    if p:is_child() then
        run_child(function()
            s:close()
            local c = assert(inet.client.new(host, port, {
                tlscfg = CLIENT_CONFIG,
            }))
            -- Request many more bytes than the file actually has.
            local n, err, timeout = c:sendfile(f, 4096, 0)
            assert.equal(n, #msg)
            assert.is_nil(err)
            assert.is_nil(timeout)
            c:read()
            c:close()
        end)
    end

    local peer = assert(s:accept())
    local total = 0
    local chunks = {}
    while total < #msg do
        local data = assert(peer:recv())
        total = total + #data
        chunks[#chunks + 1] = data
    end
    assert.equal(table.concat(chunks), msg)

    peer:close()
    s:close()
    f:close()
    local stat = assert(p:wait())
    assert.is_nil(stat.sigterm)
    assert.equal(stat.exit, 0)
end
