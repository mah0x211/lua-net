-- net.tls.stream.Socket:sendfile() follows the argument and result contract
-- of net.stream.Socket:sendfile().
local testcase = require('testcase')
local support = require('test.tls.context.support').new()
local context_helpers = require('test.tls.context.helpers')
local assert = require('assert')
local errno = require('errno')
local fileno = require('io.fileno')
local wait = require('io.wait')
local tls_context = require('net.tls.context')
local tls_inet = require('net.tls.stream.inet')
local new_ep = context_helpers.new_ep
local make_loopback_pair = context_helpers.make_loopback_pair
local handshake_pair = context_helpers.handshake_pair
local UNVERIFIED = {
    verify_name = false,
    verify_cert = false,
}

local FILES, PATHS, PAIR

function testcase.before_each()
    FILES, PATHS = {}, {}
    local csock, ssock = make_loopback_pair()
    local client = assert(support.new_tls_client())
    -- a server without session tickets sends nothing after the handshake, so
    -- the client's socket becomes readable only when the peer acts on it
    local server = assert(support.new_tls_server(
                              support.get_server_config().cert,
                              support.get_server_config().key, nil, nil, nil, 0))
    local cctx = assert(tls_context.connect(client, csock:fd(), UNVERIFIED))
    local sctx = assert(tls_context.accept(server, ssock:fd()))
    assert(handshake_pair(new_ep(cctx, 'client', csock:fd()),
                          new_ep(sctx, 'server', ssock:fd())))
    PAIR = {
        cctx = cctx,
        sctx = sctx,
        c = tls_inet.Client(csock, cctx),
        s = tls_inet.Client(ssock, sctx),
    }
    assert(PAIR.c:handshake())
    assert(PAIR.s:handshake())
    assert(PAIR.s:rcvtimeo(1))
end

function testcase.after_each()
    for _, file in ipairs(FILES) do
        file:close()
    end
    for _, path in ipairs(PATHS) do
        os.remove(path)
    end
    -- dispose the contexts without a TLS shutdown exchange
    PAIR.cctx:close()
    PAIR.sctx:close()
    PAIR.c:close()
    PAIR.s:close()
    support.after_each()
end

function testcase.after_all()
    support.after_all()
end

local function new_file(contents, mode)
    local path = os.tmpname()
    PATHS[#PATHS + 1] = path
    local file = assert(io.open(path, mode))
    FILES[#FILES + 1] = file
    assert(file:write(contents))
    assert(file:flush())
    return file, path
end

--- read exactly n bytes on the server side
local function recv(n)
    local buf = {}
    local total = 0
    while total < n do
        local data = assert(PAIR.s:read())
        buf[#buf + 1] = data
        total = total + #data
    end
    return table.concat(buf)
end

function testcase.sendfile_rejects_invalid_argument_types()
    local file, path = new_file('AB', 'w+')
    for _, args in ipairs({
        -- a pathname is not a file descriptor
        {
            path,
            1,
        },
        -- bytes is required
        {
            file,
        },
        {
            file,
            nil,
            0,
        },
        {
            file,
            1,
            false,
        },
        {
            true,
            1,
        },
    }) do
        assert.throws(function()
            PAIR.c:sendfile(args[1], args[2], args[3])
        end)
    end
end

function testcase.sendfile_rejects_out_of_range_values()
    local file = new_file('AB', 'w+')
    for _, args in ipairs({
        {
            file,
            0,
        },
        {
            file,
            -1,
        },
        {
            file,
            1,
            -1,
        },
        {
            -1,
            1,
        },
        -- a descriptor number that does not fit in int
        {
            0x80000000,
            1,
        },
    }) do
        local sent, err, timeout = PAIR.c:sendfile(args[1], args[2], args[3])
        assert.equal(sent, 0)
        assert(err)
        assert.equal(err.type, errno.EINVAL)
        assert.is_nil(timeout)
    end
end

function testcase.sendfile_accepts_file_handle_and_descriptor()
    local file = new_file('AB', 'w+')
    for i, args in ipairs({
        {
            file,
            1,
        },
        {
            file,
            1,
            nil,
        },
        {
            fileno(file),
            1,
            1,
        },
    }) do
        local sent, err, timeout = PAIR.c:sendfile(args[1], args[2], args[3])
        assert.equal(sent, 1)
        assert.is_nil(err)
        assert.is_nil(timeout)
        assert.equal(recv(1), i == 3 and 'B' or 'A')
    end
end

function testcase.sendfile_clamps_to_file_and_reports_eof()
    local file = new_file('hello', 'w+')
    -- more bytes than the file holds: only the file content is sent
    local sent, err, timeout = PAIR.c:sendfile(file, 4096, 1)
    assert.equal(sent, 4)
    assert.is_nil(err)
    assert.is_nil(timeout)
    assert.equal(recv(4), 'ello')

    -- an offset at or beyond the end of the file sends nothing
    for _, offset in ipairs({
        5,
        7,
    }) do
        sent, err, timeout = PAIR.c:sendfile(file, 1, offset)
        assert.equal(sent, 0)
        assert.is_nil(err)
        assert.is_nil(timeout)
    end
end

function testcase.sendfile_reports_unopened_descriptor()
    local file = new_file('abc', 'w+')
    local fd = fileno(file)
    -- release the descriptor number so that it refers to no open file
    FILES[#FILES] = nil
    file:close()
    local sent, err, timeout = PAIR.c:sendfile(fd, 1, 0)
    assert.equal(sent, 0)
    assert(err)
    assert.equal(err.type, errno.EBADF)
    assert.is_nil(timeout)
end

function testcase.sendfile_reports_write_only_input_error_when_reading()
    local file = new_file('abc', 'w')
    local sent, err, timeout = PAIR.c:sendfile(file, 1, 0)
    assert.equal(sent, 0)
    assert(err)
    assert.equal(err.type, errno.EBADF)
    assert.is_nil(timeout)
end

function testcase.sendfile_reports_closed_output_error_at_eof()
    -- the closed connection is reported before the input reaches EOF
    local file = new_file('', 'w+')
    for _, close in ipairs({
        -- the transport socket is closed while the TLS context remains
        function()
            PAIR.c.sock:close()
        end,
        -- the TLS context is closed
        function()
            PAIR.cctx:close()
        end,
    }) do
        close()
        for _, offset in ipairs({
            0,
            7,
        }) do
            local sent, err, timeout = PAIR.c:sendfile(file, 1, offset)
            assert.equal(sent, 0)
            assert(err)
            assert.equal(err.type, errno.EBADF)
            assert.is_nil(timeout)
        end
    end
end

function testcase.sendfile_reports_timeout_after_sending_a_record()
    local file = new_file('AB', 'w+')
    -- Hand sendfile a deadline that has already expired, so it is found
    -- expired right after the first record whatever the host speed; a short
    -- sndtimeo could outlast that record on a fast host.
    local c = PAIR.c
    function c:get_send_deadline()
        return self:new_send_deadline(0)
    end
    local sent, err, timeout = c:sendfile(file, 2, 0)
    c.get_send_deadline = nil
    assert.equal(sent, 2)
    assert.is_nil(err)
    assert.is_true(timeout)
end

function testcase.sendfile_uses_remaining_handshake_deadline()
    local file = new_file('AB', 'w+')
    local c = PAIR.c
    -- Let the Lua wrapper run its lazy handshake over the negotiated TLS
    -- context. Expire its deadline as soon as the wrapper finishes it.
    c.handshaked = false
    local deadline = {
        is_done = function()
            return c.handshaked, 1
        end,
    }
    local get_send_deadline = c.get_send_deadline
    local release_deadline = c.release_deadline
    local releases = 0
    function c:get_send_deadline()
        if self.handshaked then
            return get_send_deadline(self)
        end
        return deadline
    end
    function c:release_deadline(d)
        if d == deadline then
            releases = releases + 1
        else
            release_deadline(self, d)
        end
    end

    local sent, err, timeout = c:sendfile(file, 2, 0)
    c.get_send_deadline, c.release_deadline = nil, nil

    assert.is_true(c.handshaked)
    assert.equal(sent, 2)
    assert.is_nil(err)
    assert.is_true(timeout)
    assert.equal(releases, 1)
end

function testcase.sendfile_reports_handshake_failure()
    local file = new_file('AB', 'w+')
    local csock, ssock = make_loopback_pair()
    local client = assert(support.new_tls_client())
    local cctx = assert(tls_context.connect(client, csock:fd(), UNVERIFIED))
    local c = tls_inet.Client(csock, cctx)
    assert(c:sndtimeo(1))
    -- the peer closes the connection without a TLS handshake
    ssock:close()
    local sent, err, timeout = c:sendfile(file, 2, 0)
    cctx:close()
    c:close()
    assert.equal(sent, 0)
    assert(err)
    assert.is_nil(timeout)
end

--- leave one record queued in the transport buffer and the next record
--- pending inside OpenSSL; the transport buffer holds a single
--- maximum-size record, so the second call cannot queue its record.
local function new_pending_record()
    local lines = {}
    for i = 1, 3 * 16384 / 8 do
        lines[i] = string.format('%07d\n', i)
    end
    local data = table.concat(lines)
    local file = new_file(data, 'w+')

    -- each call times out before the encrypted record is drained
    assert(PAIR.c:sndtimeo(1e-6))
    local total = 0
    for _ = 1, 2 do
        local sent, err, timeout = PAIR.c:sendfile(file, #data - total, total)
        assert.is_nil(err)
        assert.is_true(timeout)
        total = total + sent
    end
    assert.less(total, #data)
    return file, data, total
end

function testcase.sendfile_resends_pending_record_after_timeout()
    local file, data, total = new_pending_record()

    -- resending the remainder from offset + len completes the transfer
    assert(PAIR.c:sndtimeo(1))
    local sent, err, timeout = PAIR.c:sendfile(file, #data - total, total)
    assert.equal(sent, #data - total)
    assert.is_nil(err)
    assert.is_nil(timeout)
    assert(recv(#data) == data, 'received data differs from the file')
end

function testcase.sendfile_reports_error_when_pending_record_cannot_be_sent()
    local file, data, total = new_pending_record()

    -- the peer resets the connection while records are still queued
    assert(PAIR.s.sock:linger(0))
    PAIR.s.sock:close()
    -- the reset can reach the client after close() returns (e.g. on macOS
    -- loopback), and until it does the kernel still accepts the queued
    -- records; wait until it makes the client's socket readable
    assert(wait.readable(PAIR.c:fd(), 1))
    assert(PAIR.c:sndtimeo(1))
    local sent, err, timeout = PAIR.c:sendfile(file, #data - total, total)
    assert.equal(sent, 0)
    assert(err)
    assert.is_nil(timeout)
end
