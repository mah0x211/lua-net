local testcase = require('testcase')
local assert = require('assert')
local newstate = require('newstate')

function testcase.gcctx_metatables_belong_to_their_modules()
    for _, modules in ipairs({
        {'net.socket', 'net.tls.context'},
        {'net.tls.context', 'net.socket'},
    }) do
        local L = assert(newstate.new())
        local ok, err = L:dostring([[
            local first, second = ...
            local registry = debug.getregistry()
            local first_name = first .. '.gcctx'
            local second_name = second .. '.gcctx'
            require(first)
            local mt = assert(registry[first_name], first_name)
            local finalizer = mt.__gc
            assert(type(finalizer) == 'function')
            assert(registry[second_name] == nil)
            require(second)
            assert(registry[first_name] == mt)
            assert(mt.__gc == finalizer)
            local second_mt = assert(registry[second_name], second_name)
            assert(second_mt ~= mt)
            assert(type(second_mt.__gc) == 'function')
        ]], modules[1], modules[2])
        assert(ok, err)
    end
end

function testcase.gcctx_fills_a_missing_finalizer()
    local L = assert(newstate.new())
    local ok, err = L:dostring([[
        local registry = debug.getregistry()
        local mt = {}
        registry['net.socket.gcctx'] = mt
        require('net.socket')
        assert(registry['net.socket.gcctx'] == mt)
        assert(type(mt.__gc) == 'function')
    ]])
    assert(ok, err)
end
