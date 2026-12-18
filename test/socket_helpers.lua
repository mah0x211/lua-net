local assert = require('assert')
local device = require('net.device')
local socket = require('net.socket')

-- find the loopback interface name; used to prove that an embedded NUL
-- used to redirect an operation to the prefix interface
local function loopback_ifname()
    local ifs = assert(device.getifaddrs())
    for name, info in pairs(ifs) do
        if info.loopback then
            return name
        end
    end
end

-- byte order of the machine architectures uname(1) reports
local BYTE_ORDER = {
    x86_64 = 'little',
    amd64 = 'little',
    i386 = 'little',
    i486 = 'little',
    i586 = 'little',
    i686 = 'little',
    arm64 = 'little',
    aarch64 = 'little',
    riscv64 = 'little',
    ppc64le = 'little',
    loongarch64 = 'little',
    s390x = 'big',
    ppc64 = 'big',
    ppc = 'big',
}

local NATIVE_ORDER
do
    local uname = assert(io.popen('uname -m'))
    local machine = assert(uname:read('*l'))
    assert(uname:close())
    NATIVE_ORDER = BYTE_ORDER[machine] or (machine:find('^armv') and 'little')
end

--- native_int encodes a non-negative value below 2^32 as a 4-byte C int in
--- the byte order of this machine, as control message payloads carry it.
--- @param value integer
--- @return string bytes
local function native_int(value)
    local bytes = {}
    for i = 1, 4 do
        bytes[i] = value % 256
        value = math.floor(value / 256)
    end
    if assert(NATIVE_ORDER, 'unknown byte order of this machine') == 'big' then
        bytes[1], bytes[2], bytes[3], bytes[4] = bytes[4], bytes[3], bytes[2],
                                                 bytes[1]
    end
    return string.char(bytes[1], bytes[2], bytes[3], bytes[4])
end

--- decode_native_int decodes a 1-byte value or a 4-byte C int in the byte
--- order of this machine; kernels deliver some control messages, such as
--- IP_TOS, as a single byte.
--- @param bytes string
--- @return integer value
local function decode_native_int(bytes)
    if #bytes == 1 then
        return bytes:byte(1)
    end
    assert.equal(#bytes, 4)
    local b = {
        bytes:byte(1, 4),
    }
    if assert(NATIVE_ORDER, 'unknown byte order of this machine') == 'big' then
        b[1], b[2], b[3], b[4] = b[4], b[3], b[2], b[1]
    end
    return b[1] + b[2] * 256 + b[3] * 65536 + b[4] * 16777216
end

--- unlike returns the first candidate that differs from value.
--- @param value integer
--- @param ... integer candidates
--- @return integer
local function unlike(value, ...)
    for i = 1, select('#', ...) do
        local candidate = select(i, ...)
        if candidate ~= value then
            return candidate
        end
    end
end

--- new_refusing_port returns a port on 127.0.0.1 that refuses TCP
--- connections, and a function that releases it. The port is the local end
--- of an established connection: no socket listens on it, so a SYN gets a
--- reset on Linux and macOS, and the connection keeps the port from being
--- bound by anyone else. (A socket that is only bound does not work: macOS
--- drops the SYN instead of resetting it.)
--- @return integer port
--- @return function release
local function new_refusing_port()
    local opts = {
        socktype = 'stream',
        protocol = 'tcp',
    }
    local server = assert(socket.bind_inet('127.0.0.1', 0, opts))
    assert(server:listen(1))
    local server_port = assert(server:getsockname()):port()
    local client = assert(socket.connect_inet('127.0.0.1', server_port, opts))
    assert(client:sendable(1))
    assert(server:recvable(1))
    local peer = assert(server:accept())
    local port = assert(client:getsockname()):port()
    return port, function()
        peer:close()
        client:close()
        server:close()
    end
end

--- call_at_fd_limit calls fn while this process can open only spare more
--- descriptors (0 by default), and returns what fn returns. socket() takes
--- the lowest free number, so every number below a fresh probe socket is in
--- use. Opening max(spare, 1) probes in turn and closing them leaves exactly
--- their numbers free below a soft limit set just above the last probe, or
--- at the last probe when spare is 0. The collector is stopped so that no
--- finalizer frees a lower number meanwhile. The limit and the collector are
--- restored even if fn raises an error.
--- @param fn function
--- @param spare integer?
--- @return any ...
local function call_at_fd_limit(fn, spare)
    local rlimit = require('testcase.rlimit')
    spare = spare or 0
    collectgarbage('collect')
    collectgarbage('stop')
    local saved = assert(rlimit('nofile'))
    local probes = {}
    for i = 1, math.max(spare, 1) do
        probes[i] = assert(socket.new_inet({
            socktype = 'dgram',
        }))
    end
    local limit = probes[#probes]:fd()
    if spare > 0 then
        limit = limit + 1
    end
    for _, probe in ipairs(probes) do
        probe:close()
    end
    assert(rlimit('nofile', limit))
    local function settle(ok, ...)
        assert(rlimit('nofile', saved.cur, saved.max))
        collectgarbage('restart')
        if not ok then
            error((...), 0)
        end
        return ...
    end
    return settle(pcall(fn))
end

return {
    call_at_fd_limit = call_at_fd_limit,
    loopback_ifname = loopback_ifname,
    new_refusing_port = new_refusing_port,
    native_int = native_int,
    decode_native_int = decode_native_int,
    unlike = unlike,
}
