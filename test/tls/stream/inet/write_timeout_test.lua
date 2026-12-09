local support = require('test.tls.stream.inet.helpers').new()
local testcase = require('testcase')
local fork = require('testcase.fork')
local run_child = require('test.fork_helpers')
local socketpair = require('testcase.socketpair')
local assert = require('assert')
local inet = require('net.stream.inet')
local get_server_config = support.get_server_config

local CLIENT_CONFIG

function testcase.before_all()
    CLIENT_CONFIG = select(2, support.before_all())
end

function testcase.after_all()
    support.after_all()
end

function testcase.after_each()
    support.after_each()
end

--- numbered lines make any lost, duplicated or reordered byte visible
--- @param nline integer
--- @return string
local function new_payload(nline)
    local lines = {}
    for i = 1, nline do
        lines[i] = string.format('%08d\n', i)
    end
    return table.concat(lines)
end

function testcase.write_resends_remainder_after_timeout()
    -- After a write() timeout, the TLS connection stays consistent when the
    -- caller resends the whole unsent remainder str:sub(len + 1). This also
    -- covers a timeout that reports len == 0 although a record may already
    -- be encrypted and queued inside the TLS layer.
    local host = '127.0.0.1'
    local s = assert(inet.server.new(host, 0, {
        reuseaddr = true,
        reuseport = true,
        tlscfg = get_server_config(),
    }))
    assert(s:listen())
    local port = assert(s:getsockname()):port()
    local msg = new_payload(128 * 1024)
    local parent_signal, child_signal = assert(socketpair())

    local p = assert(fork())
    if p:is_child() then
        run_child(function()
            s:close()
            parent_signal:close()
            local c = assert(inet.client.new(host, port, {
                tlscfg = CLIENT_CONFIG,
            }))
            assert(c:handshake())
            -- do not read until the parent has hit the write timeouts
            assert(child_signal:read())
            child_signal:close()

            local buf = {}
            while true do
                local chunk = c:read()
                if not chunk then
                    break
                end
                buf[#buf + 1] = chunk
            end
            c:close()
            local rcv = table.concat(buf)
            assert.equal(#rcv, #msg)
            assert(rcv == msg, 'received data differs from the sent data')
        end)
    end

    child_signal:close()
    local peer = assert(s:accept())
    -- the server constructor takes no buffer size option. Fixing SO_SNDBUF
    -- stops Linux send buffer autotuning from absorbing the whole payload,
    -- which would let the write finish without a timeout. The reader keeps
    -- its default receive buffer: with a few KiB, the Linux loopback
    -- transfer stalls after the reader resumes and the final write times out.
    assert(peer:sndbuf(4096))
    assert(peer:handshake())

    -- the peer does not read, so the write times out part way
    assert(peer:sndtimeo(0.2))
    local len, err, timeout = peer:write(msg)
    assert.is_nil(err)
    assert.is_true(timeout)
    assert.greater(len, 0)
    assert.less(len, #msg)
    local remain = msg:sub(len + 1)

    -- keep resending the remainder while the peer still does not read. A
    -- resend may first complete a record queued by the previous call; once
    -- every buffer is full, it times out without accepting any byte.
    for _ = 1, 10 do
        len, err, timeout = peer:write(remain)
        assert.is_nil(err)
        assert.is_true(timeout)
        remain = remain:sub(len + 1)
        if len == 0 then
            break
        end
    end
    assert.equal(len, 0)

    -- once the peer reads, resending the whole remainder completes the
    -- stream without loss or duplication
    assert(parent_signal:write('x'))
    parent_signal:close()
    assert(peer:sndtimeo(10))
    len, err, timeout = peer:write(remain)
    assert.is_nil(err)
    assert.is_nil(timeout)
    assert.equal(len, #remain)

    peer:close()
    s:close()
    local stat = assert(p:wait())
    assert.is_nil(stat.sigterm)
    assert.equal(stat.exit, 0)
end

function testcase.sendfile_resends_remainder_after_timeout()
    -- sendfile() over TLS reads the file again on every call. Resending
    -- with offset + len and bytes - len after a timeout completes the
    -- stream as long as the file is left unchanged. A small send buffer
    -- makes the TLS layer report WANT repeatedly during the transfer.
    local path = support.tmpname()
    local msg = new_payload(128 * 1024)
    local f = assert(io.open(path, 'w+'))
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
    local parent_signal, child_signal = assert(socketpair())

    local p = assert(fork())
    if p:is_child() then
        run_child(function()
            s:close()
            f:close()
            parent_signal:close()
            local c = assert(inet.client.new(host, port, {
                tlscfg = CLIENT_CONFIG,
            }))
            assert(c:handshake())
            assert(child_signal:read())
            child_signal:close()

            local buf = {}
            while true do
                local chunk = c:read()
                if not chunk then
                    break
                end
                buf[#buf + 1] = chunk
            end
            c:close()
            local rcv = table.concat(buf)
            assert.equal(#rcv, #msg)
            assert(rcv == msg, 'received data differs from the file')
        end)
    end

    child_signal:close()
    local peer = assert(s:accept())
    -- the server constructor takes no buffer size option. Fixing SO_SNDBUF
    -- stops Linux send buffer autotuning from absorbing the whole payload,
    -- which would let the write finish without a timeout. The reader keeps
    -- its default receive buffer: with a few KiB, the Linux loopback
    -- transfer stalls after the reader resumes and the final write times out.
    assert(peer:sndbuf(4096))
    assert(peer:handshake())

    assert(peer:sndtimeo(0.2))
    local len, err, timeout = peer:sendfile(f, #msg, 0)
    assert.is_nil(err)
    assert.is_true(timeout)
    assert.greater(len, 0)
    assert.less(len, #msg)
    local offset = len

    assert(parent_signal:write('x'))
    parent_signal:close()
    assert(peer:sndtimeo(10))
    len, err, timeout = peer:sendfile(f, #msg - offset, offset)
    assert.is_nil(err)
    assert.is_nil(timeout)
    assert.equal(len, #msg - offset)

    peer:close()
    s:close()
    f:close()
    local stat = assert(p:wait())
    assert.is_nil(stat.sigterm)
    assert.equal(stat.exit, 0)
end
