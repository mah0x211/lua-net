local assert = require('assert')
local errno = require('errno')
local exec = require('exec').execvp
local wait = require('io.wait')
local new_deadline = require('time.clock.deadline').new
local socket = require('net.socket')
local tls_context = require('net.tls.context')

-- Total I/O deadline per operation (seconds), including WANT retries.
local DEADLINE = 10
-- Seconds to wait for an OpenSSL s_client / s_server to exit once its stdin
-- is closed, before Process:close() sends SIGTERM and then SIGKILL. The
-- slowest peer exits in about 0.5 s; most exit within a few milliseconds.
local PROCESS_CLOSE_SEC = 1

-- WANT_READ / WANT_WRITE indicate a retryable SSL condition
local WANT = {
    [tls_context.WANT_READ] = true,
    [tls_context.WANT_WRITE] = true,
}

--- endpoint: wraps a TLS context, its fd and memory BIO.
--- @param ctx net.tls.context
--- @param name string
--- @param fd integer
--- @param sock net.socket? socket owned by the endpoint
--- @return table ep
local function new_ep(ctx, name, fd, sock)
    return {
        ctx = ctx,
        name = name,
        fd = fd,
        sock = sock,
        bio = ctx:get_bio(),
        closed = false,
    }
end

--- Single-side bio pump: flush TX buffer to fd, then fill RX buffer from fd.
--- No-op when the endpoint is closed or has no BIO attached.
--- @param ep table
local function pump(ep)
    if ep.closed or not ep.bio then
        return
    end
    local _, err = ep.bio:drain()
    assert(not err, ep.name .. ':bio:drain: ' .. tostring(err))
    _, err = ep.bio:fill()
    if err and (err.type == errno.ECONNRESET or err.type == errno.EPIPE) then
        -- the peer vanished (e.g. an abrupt reconnect); record it so the
        -- shutdown loop in close_ep() can dispose instead of waiting for
        -- a close_notify that never comes
        ep.dead = true
        return
    end
    assert(not err, ep.name .. ':bio:fill: ' .. tostring(err))
end

--- Send all the ciphertext queued in the TX buffer, waiting while the socket
--- buffer is full.
--- @param ep table
--- @param deadline time.clock.deadline
--- @return boolean ok
--- @return any err
local function flush(ep, deadline)
    while true do
        local _, err, again = ep.bio:drain()
        assert(not err, ep.name .. ':bio:drain: ' .. tostring(err))
        if not again then
            return true
        end
        local done, sec = deadline:is_done()
        if done then
            return false, 'timed out'
        end
        local ok, werr = wait.writable(ep.fd, sec)
        if not ok then
            return false, werr or 'timed out'
        end
    end
end

--- Wait for a retryable SSL condition on the endpoint.
--- With a BIO, the context only moves ciphertext through its buffers, so
--- first send what it has queued: WANT_WRITE means the TX buffer is full, and
--- the peer cannot answer what has not been sent. For WANT_READ, wait until
--- the peer's ciphertext is readable on the fd and read it; an EOF is kept by
--- the BIO and surfaces from the next context call.
--- Without a BIO, wait for the fd to become ready.
--- @param ep table
--- @param want integer tls_context.WANT_READ / WANT_WRITE
--- @param deadline time.clock.deadline
--- @return boolean ok
--- @return any err
local function waitio(ep, want, deadline)
    local done, sec = deadline:is_done()
    if done then
        return false, 'timed out'
    end
    if ep.bio then
        local ok, err = flush(ep, deadline)
        if not ok or want == tls_context.WANT_WRITE then
            return ok, err
        elseif want ~= tls_context.WANT_READ then
            return false, 'unknown want: ' .. tostring(want)
        end
        done, sec = deadline:is_done()
        if done then
            return false, 'timed out'
        end
        ok, err = wait.readable(ep.fd, sec)
        if not ok then
            return false, err or 'timed out'
        end
        local _, ferr, _, eof = ep.bio:fill()
        err = ferr
        if eof then
            ep.eof = true
        end
        if err and (err.type == errno.ECONNRESET or err.type == errno.EPIPE) then
            -- the peer vanished; see pump()
            ep.dead = true
        else
            assert(not err, ep.name .. ':bio:fill: ' .. tostring(err))
        end
        return true
    end
    if want == tls_context.WANT_READ then
        local ok, err = wait.readable(ep.fd, sec)
        return ok, err or (not ok and 'timed out' or nil)
    elseif want == tls_context.WANT_WRITE then
        local ok, err = wait.writable(ep.fd, sec)
        return ok, err or (not ok and 'timed out' or nil)
    end
    return false, 'unknown want: ' .. tostring(want)
end

--- Drive the endpoint handshake to completion.
--- @param ep table
--- @return boolean ok
--- @return any err
local function handshake(ep)
    local deadline = new_deadline(DEADLINE)
    while true do
        if deadline:is_done() then
            return false, ep.name .. ':handshake: timed out'
        end
        local ok, err, want = ep.ctx:handshake()
        if ok then
            -- with BIO, send the final handshake flight to the fd
            if ep.bio then
                local ok2, err2 = flush(ep, deadline)
                if not ok2 then
                    return false,
                           ep.name .. ':handshake:flush: ' .. tostring(err2)
                end
            end
            return true
        elseif want and WANT[want] then
            local ok2, err2 = waitio(ep, want, deadline)
            if not ok2 then
                return false, ep.name .. ':handshake:waitio: ' .. tostring(err2)
            end
        elseif err then
            return false, ep.name .. ':handshake: ' .. tostring(err)
        else
            -- ZERO_RETURN: peer closed before handshake completed
            return false, ep.name .. ':handshake: peer closed'
        end
    end
end

--- Verify a write from the endpoint: pump the ciphertext out, then read back
--- exactly #payload bytes from the peer process' stdout.
--- @param ep table
--- @param proc exec.process the peer (its stdout receives our plaintext)
--- @param payload string
--- @return boolean ok
--- @return any err
local function transfer_write(ep, proc, payload)
    local deadline = new_deadline(DEADLINE)
    local sent = 0
    while sent < #payload do
        if deadline:is_done() then
            return false, ep.name .. ':write: timed out'
        end
        local n, err, want = ep.ctx:write(payload:sub(sent + 1))
        if n then
            local ok, err2 = flush(ep, deadline)
            if not ok then
                return false, ep.name .. ':write:flush: ' .. tostring(err2)
            end
            sent = sent + n
        elseif want and WANT[want] then
            local ok, err2 = waitio(ep, want, deadline)
            if not ok then
                return false, ep.name .. ':write:waitio: ' .. tostring(err2)
            end
        elseif err then
            return false, ep.name .. ':write: ' .. tostring(err)
        else
            return false, ep.name .. ':write: peer closed'
        end
    end

    local done, sec = deadline:is_done()
    if done then
        return false, ep.name .. ':write: timed out'
    end
    proc.stdout:set_timeout(sec)
    local got, err = proc.stdout:readn(#payload)
    if got ~= payload then
        return false,
               ep.name .. ':write verify failed (got=' .. tostring(got) ..
                   ', err=' .. tostring(err) .. ')'
    end
    return true
end

--- Verify a read on the endpoint: feed the peer process' stdin (it encrypts and
--- sends to us), then read until #payload bytes are decrypted.
--- @param ep table
--- @param proc exec.process the peer (its stdin feeds plaintext to us)
--- @param payload string
--- @return boolean ok
--- @return any err
local function transfer_read(ep, proc, payload)
    local deadline = new_deadline(DEADLINE)
    local done, sec = deadline:is_done()
    if done then
        return false, ep.name .. ':read: timed out'
    end
    proc.stdin:set_timeout(sec)
    local ok, err = proc.stdin:write(payload)
    if not ok then
        return false, 'peer stdin:write: ' .. tostring(err)
    end

    local chunks, total = {}, 0
    while total < #payload do
        if deadline:is_done() then
            return false, ep.name .. ':read: timed out'
        end
        local s, err2, want = ep.ctx:read(#payload - total)
        if s then
            pump(ep)
            total = total + #s
            chunks[#chunks + 1] = s
        elseif want and WANT[want] then
            local ok2, err3 = waitio(ep, want, deadline)
            if not ok2 then
                return false, ep.name .. ':read:waitio: ' .. tostring(err3)
            end
        elseif err2 then
            return false, ep.name .. ':read: ' .. tostring(err2)
        else
            return false, ep.name .. ':read: peer closed at ' .. total .. '/' ..
                       #payload
        end
    end

    if table.concat(chunks) ~= payload then
        return false, ep.name .. ':read verify mismatch'
    end
    return true
end

--- Close the endpoint: run the graceful TLS shutdown (pumping any
--- remaining BIO ciphertext, including the final close_notify), then
--- dispose the context.
--- @param ep table
--- @return boolean ok
--- @return any err
local function close_ep(ep)
    local deadline = new_deadline(DEADLINE)
    local function dispose()
        assert(ep.ctx:close())
        if ep.sock then
            assert(ep.sock:close())
            ep.sock = nil
        end
        ep.closed = true
    end

    while true do
        if deadline:is_done() then
            dispose()
            return false, ep.name .. ':close: timed out'
        end
        local ok, err, want = ep.ctx:shutdown()
        if ok then
            -- flush the final close_notify ciphertext to the fd; do not
            -- fill — the peer may already be gone (abrupt reconnect /
            -- RST), which would surface ECONNRESET here
            local _, ferr = ep.bio:drain()
            assert(not ferr, ep.name .. ':bio:drain: ' .. tostring(ferr))
            dispose()
            return true
        elseif want and WANT[want] then
            local ok2, err2 = waitio(ep, want, deadline)
            if not ok2 then
                dispose()
                return false, ep.name .. ':close:waitio: ' .. tostring(err2)
            end
            if ep.dead then
                -- the peer vanished mid-shutdown; the bidirectional
                -- close_notify cannot complete, so dispose and finish
                dispose()
                return true
            end
        elseif ep.eof then
            -- the peer closed the connection after our close_notify without
            -- sending its own (OpenSSL 1.1.1 s_server does this).  Our side
            -- of the shutdown is complete; the initiator does not have to
            -- wait for the reply (RFC 5246 7.2.1), so treat it as closed.
            dispose()
            return true
        else
            -- shutdown failed; dispose the context before reporting
            dispose()
            return false, ep.name .. ':close: ' .. tostring(err)
        end
    end
end

--- Read one line of an OpenSSL process' output within the remaining time of
--- deadline. Unlike stream:lines(), a timeout is not mistaken for the end of
--- the output: it closes the process and raises an error.
--- @param proc exec.process
--- @param stream io.reader proc.stdout or proc.stderr
--- @param deadline time.clock.deadline shared by every read of one operation
--- @return string? line nil at the end of the output
local function readline(proc, stream, deadline)
    local done, sec = deadline:is_done()
    if done then
        proc:close(0)
        error('OpenSSL output timed out')
    end
    stream:set_timeout(sec)
    local line, err, timeout = stream:readline()
    if err or timeout then
        proc:close(0)
        error(err or 'OpenSSL output timed out')
    end
    return line
end

-- s_client -reconnect does not wait for TLS 1.3 post-handshake tickets.
-- Use a session file and exchange application data before shutting down.
local function new_ticket_connection(trace_path)
    return function(lsock, server, protocol, session, resume, client_opts)
        local args = {
            's_client',
            '-connect',
            '127.0.0.1:' .. tostring(assert(lsock:getsockname()):port()),
            protocol,
            '-quiet',
            '-no_ign_eof',
            '-msg',
            '-msgfile',
            trace_path,
        }
        if client_opts and client_opts.servername then
            args[#args + 1] = '-servername'
            args[#args + 1] = client_opts.servername
        else
            args[#args + 1] = '-noservername'
        end
        if client_opts and client_opts.cert then
            args[#args + 1] = '-cert'
            args[#args + 1] = client_opts.cert
            args[#args + 1] = '-key'
            args[#args + 1] = client_opts.key
        end
        if client_opts and client_opts.groups then
            args[#args + 1] = '-groups'
            args[#args + 1] = client_opts.groups
        end
        if session then
            args[#args + 1] = '-sess_out'
            args[#args + 1] = session
        end
        if resume then
            args[#args + 1] = '-sess_in'
            args[#args + 1] = session
        end
        local proc = assert(exec('openssl', args))
        assert(wait.readable(lsock:fd(), DEADLINE))
        local sock = assert(socket.wrap(assert(lsock:acceptfd())))
        local ctx = assert(tls_context.accept(server, sock:fd()))
        local ep = new_ep(ctx, 'server', sock:fd(), sock)
        local ok, err = handshake(ep)
        if not ok then
            ctx:close()
            sock:close()
            proc:close(0)
            error(err)
        end
        assert(transfer_read(ep, proc, 'A\n'))
        assert(transfer_write(ep, proc, 'A\n'))
        assert(close_ep(ep))

        local deadline = new_deadline(DEADLINE)
        while readline(proc, proc.stdout, deadline) do
        end
        while readline(proc, proc.stderr, deadline) do
        end
        local _, sec = deadline:is_done()
        assert.equal(assert(proc:close(sec)).exit, 0)
        local trace_file = assert(io.open(trace_path))
        local trace = trace_file:read('*a')
        trace_file:close()
        assert.is_true(trace:find('ServerHello', 1, true) ~= nil)
        -- Both protocols omit the server Certificate flight on resumption.
        local reused = not trace:find('], Certificate\n', 1, true)
        local ticket = false
        local file = session and io.open(session)
        if file then
            file:close()
            local info = assert(exec('openssl', {
                'sess_id',
                '-in',
                session,
                '-text',
                '-noout',
            }))
            deadline = new_deadline(DEADLINE)
            while true do
                local line = readline(info, info.stdout, deadline)
                if not line then
                    break
                end
                ticket = ticket or line:match('TLS session ticket:') ~= nil
            end
            _, sec = deadline:is_done()
            assert.equal(assert(info:close(sec)).exit, 0)
        end
        return reused, ticket, trace
    end
end

local function make_loopback_pair()
    local lsock = assert(socket.bind_inet('127.0.0.1', 0, {
        socktype = 'stream',
        protocol = 'tcp',
        reuseaddr = true,
    }))
    assert(lsock:listen())
    local port = assert(lsock:getsockname()):port()
    local csock = assert(socket.connect_inet('127.0.0.1', port, {
        socktype = 'stream',
        protocol = 'tcp',
    }))
    assert(wait.readable(lsock:fd(), DEADLINE))
    local ssock = assert(lsock:accept())
    lsock:close()
    return csock, ssock
end

--- Drive both endpoints through the handshake in one process.
--- The handshake is an exchange of flights: an endpoint runs until it has
--- sent its flight and needs the peer's reply (WANT_READ), then the peer
--- waits until that flight is readable on its fd, reads it and runs in turn.
--- An endpoint that has read only part of a flight sends nothing, so it
--- keeps the turn and waits for the rest.
--- A failed handshake is a result: the error of the endpoint that rejected
--- the peer's flight is returned. An exchange that stops making progress,
--- a timeout or an unexpected EOF, is a fault of the test and raises.
--- @param cep table client endpoint
--- @param sep table server endpoint
--- @return boolean ok
--- @return any err error of the endpoint whose handshake failed
local function handshake_pair(cep, sep)
    local deadline = new_deadline(DEADLINE)

    --- send the queued ciphertext, waiting while the socket buffer is full
    --- @return integer sent
    local function send(ep)
        local sent = 0
        while true do
            local n, err, again = ep.bio:drain()
            assert(n, ep.name .. ':bio:drain: ' .. tostring(err))
            sent = sent + n
            if not again then
                return sent
            end
            local done, sec = deadline:is_done()
            if done or not wait.writable(ep.fd, sec) then
                error(ep.name .. ':handshake: timed out', 0)
            end
        end
    end

    --- run the endpoint until it finishes or needs the peer's reply
    --- @return integer? sent
    --- @return any err error of a failed handshake
    local function advance(ep)
        local sent = 0
        while true do
            local ok, err, want = ep.ctx:handshake()
            sent = sent + send(ep)
            if ok then
                ep.done = true
                return sent
            elseif err then
                return nil, err
            end
            assert(WANT[want],
                   ep.name .. ':handshake: unexpected want ' .. tostring(want))
            if want == tls_context.WANT_READ then
                return sent
            end
        end
    end

    --- wait for the peer's flight and read what has arrived
    local function receive(ep)
        local done, sec = deadline:is_done()
        if done or not wait.readable(ep.fd, sec) then
            error(ep.name .. ':handshake: timed out', 0)
        end
        local _, err, _, eof = ep.bio:fill()
        assert(not err, ep.name .. ':bio:fill: ' .. tostring(err))
        if eof then
            error(ep.name .. ':handshake: peer closed', 0)
        end
    end

    -- the client sends the first flight
    local sent, err = advance(cep)
    if not sent then
        return false, err
    end
    local ep, peer = sep, cep
    while not (cep.done and sep.done) do
        if ep.done then
            -- the peer still needs the flight this endpoint has sent
            ep, peer = peer, ep
        end
        receive(ep)
        sent, err = advance(ep)
        if not sent then
            return false, err
        elseif sent > 0 or ep.done then
            -- this endpoint has replied; the turn passes to the peer
            ep, peer = peer, ep
        end
    end
    return true
end

return {
    DEADLINE = DEADLINE,
    PROCESS_CLOSE_SEC = PROCESS_CLOSE_SEC,
    WANT = WANT,
    new_ep = new_ep,
    make_loopback_pair = make_loopback_pair,
    handshake_pair = handshake_pair,
    pump = pump,
    handshake = handshake,
    transfer_write = transfer_write,
    transfer_read = transfer_read,
    close_ep = close_ep,
    readline = readline,
    new_ticket_connection = new_ticket_connection,
}
