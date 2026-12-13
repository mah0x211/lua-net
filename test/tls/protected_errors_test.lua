local testcase = require('testcase')
local assert = require('assert')
local newstate = require('newstate')
local cert_fixtures = require('test.tls.cert_fixtures')

local CERT = os.tmpname()
local KEY = os.tmpname()

-- Source of the handshake helpers for the new states. Tests run in the test
-- file's directory, where a new state cannot resolve the module by name, so
-- read it from the path it was loaded from while the file is being loaded.
local HELPERS = (function()
    local helpers = require('test.tls.context.helpers')
    local path = debug.getinfo(helpers.new_ep, 'S').source:sub(2)
    local file = assert(io.open(path))
    local src = assert(file:read('*a'))
    file:close()
    return src
end)()

function testcase.after_all()
    os.remove(CERT)
    os.remove(KEY)
end

function testcase.get_peer_cert_preserves_allocation_error()
    cert_fixtures.server_certificate(CERT, KEY)
    local L = assert(newstate.new())
    local failures = 0
    local successes = 0
    for _, headroom in ipairs({
        0,
        128,
        256,
        512,
        2048,
        65536,
    }) do
        do
            local ok, success, result = L:dostring([[
                local cert, key, headroom, helpers_src = ...
                local socket = require('net.socket')
                local context = require('net.tls.context')
                local client = require('net.tls.client')({})
                local server = assert(require('net.tls.server')({cert = cert, key = key}))
                local memlimit = require('memlimit')
                local helpers = assert((loadstring or load)(helpers_src,
                                                            '=helpers'))()
                local pair = assert(socket.pair({socktype = 'stream'}))
                local cctx = assert(context.connect(client, pair[1]:fd(), {
                    verify_cert = false,
                    verify_name = false,
                }))
                local sctx = assert(context.accept(server, pair[2]:fd()))
                assert(helpers.handshake_pair(
                    helpers.new_ep(cctx, 'client', pair[1]:fd()),
                    helpers.new_ep(sctx, 'server', pair[2]:fd())))
                local padding = string.rep('a', memlimit.minsize())
                collectgarbage('collect')
                collectgarbage('collect')
                collectgarbage('stop')
                local _, limited = memlimit.maxsize(memlimit.used() + headroom)
                assert(limited)
                local success, result = pcall(cctx.get_peer_cert, cctx)
                memlimit.maxsize(0)
                collectgarbage('restart')
                collectgarbage('collect')
                collectgarbage('collect')
                assert(cctx:get_peer_cert():match('^%-%-%-%-%-BEGIN CERTIFICATE'))
                assert(cctx:close())
                assert(sctx:close())
                assert(pair[1]:close())
                assert(pair[2]:close())
                return success, result, #padding
            ]], CERT, KEY, headroom, HELPERS)
            assert(ok, success)
            if success then
                assert.match(result, '^%-%-%-%-%-BEGIN CERTIFICATE', false)
                successes = successes + 1
            else
                if result ~= 'not enough memory' then
                    assert.match(result,
                                 '^src/tls_context%.c:%d+: get_peer_cert_lua: not enough memory$',
                                 false)
                end
                failures = failures + 1
            end
        end
        collectgarbage('collect')
    end
    assert.greater(failures, 0)
    assert.greater(successes, 0)
end

function testcase.clear_preserves_table_allocation_error()
    local L = assert(newstate.new())
    local ok, success, result, before, after = L:dostring([[
        local cache = require('net.tls.cache')({ctx_capacity = 1})
        local client = assert(require('net.tls.client')({cache = cache}))
        local memlimit = require('memlimit')
        local padding = string.rep('a', memlimit.minsize())
        collectgarbage('collect')
        collectgarbage('collect')
        collectgarbage('stop')
        local _, limited = memlimit.maxsize(memlimit.used())
        assert(limited)
        local success, result = pcall(cache.clear, cache)
        memlimit.maxsize(0)
        collectgarbage('restart')
        local before = cache:size()
        assert(cache:clear())
        return success, result, before, cache:size(), client ~= nil, #padding
    ]])
    assert(ok, success)
    assert.is_false(success)
    if result ~= 'not enough memory' then
        assert.match(result,
                     '^src/tls_cache_store%.h:%d+: tls_cache_store_clear: not enough memory$',
                     false)
    end
    assert.equal(before, 1)
    assert.equal(after, 0)
end
