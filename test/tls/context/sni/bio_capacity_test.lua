local testcase = require('testcase')
local support = require('test.tls.context.support').new()
local context_helpers = require('test.tls.context.helpers')
local assert = require('assert')
local tls_context = require('net.tls.context')
local tls_server = require('net.tls.server')
local new_ep = context_helpers.new_ep
local make_loopback_pair = context_helpers.make_loopback_pair
local handshake_pair = context_helpers.handshake_pair
local new_tls_server = support.new_tls_server
local new_tls_client = support.new_tls_client
local get_server_config = support.get_server_config

-- The memory-BIO rings of an accepted connection are allocated before the
-- sni_callback runs, and the server it selects replaces the protocol range
-- of the connection. A root server limited to TLS 1.3 therefore must not
-- size the rings for TLS 1.3 records only: the largest TLS 1.2 record is
-- longer.
local ANY_VERSION = tls_context.encrypted_length('tlsv1')
local TLS13 = tls_context.encrypted_length('tlsv1.3')
local TLS12 = tls_context.encrypted_length('tlsv1.2')

function testcase.after_each()
    support.after_each()
end

function testcase.after_all()
    support.after_all()
end

local function new_root(sni_callback)
    return assert(tls_server({
        cert = get_server_config().cert,
        key = get_server_config().key,
        protocol = 'tlsv1.3',
        sni_callback = sni_callback,
    }))
end

--- Returns the writable space of an empty receive ring, which is its
--- capacity. Once data has passed through, space() reports only the
--- contiguous part, so measure before the handshake.
local function ring_capacity(ctx)
    local _, space = assert(ctx:get_bio()):space()
    return space
end

local function accepted_capacity(server, opts)
    local csock, ssock = make_loopback_pair()
    local sctx = assert(tls_context.accept(server, ssock:fd(), opts))
    local capacity = ring_capacity(sctx)
    csock:close()
    ssock:close()
    return capacity
end

function testcase.precondition_tls12_records_exceed_tls13_records()
    -- the regression is only observable while these sizes differ
    assert.greater(TLS12, TLS13)
    assert.equal(ANY_VERSION, math.max(TLS12, TLS13))
end

function testcase.sni_server_sizes_rings_for_every_protocol()
    local server = new_root(function()
    end)
    assert.equal(accepted_capacity(server), ANY_VERSION)
    -- a bufcap below the minimum falls back to the same size
    assert.equal(accepted_capacity(server, {
        bufcap = 1,
    }), ANY_VERSION)
end

function testcase.sni_server_honours_larger_bufcap()
    local server = new_root(function()
    end)
    assert.equal(accepted_capacity(server, {
        bufcap = ANY_VERSION + 1,
    }), ANY_VERSION + 1)
end

function testcase.server_without_sni_sizes_rings_for_its_protocol()
    -- without an sni_callback the protocol range cannot change
    assert.equal(accepted_capacity(new_root()), TLS13)
end

function testcase.switch_to_tls12_server_keeps_tls12_minimum()
    local csock, ssock = make_loopback_pair()
    local target = assert(new_tls_server(get_server_config().cert,
                                         get_server_config().key, 'tlsv1.2'))
    local server = new_root(function()
        return target
    end)
    local cctx = assert(tls_context.connect(new_tls_client('tlsv1.2'),
                                            csock:fd(), {
        servername = 'www.example.com',
        verify_name = false,
        verify_cert = false,
    }))
    local sctx = assert(tls_context.accept(server, ssock:fd()))
    -- the rings already hold the largest TLS 1.2 record before the callback
    -- selects the TLS 1.2 server
    assert.equal(ring_capacity(sctx), ANY_VERSION)
    local cep = new_ep(cctx, 'client', csock:fd(), csock)
    local sep = new_ep(sctx, 'server', ssock:fd(), ssock)
    assert(handshake_pair(cep, sep))
    assert.equal(sctx:get_version(), 'TLSv1.2')
    assert(cctx:close())
    assert(sctx:close())
    csock:close()
    ssock:close()
end
