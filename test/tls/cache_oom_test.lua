local testcase = require('testcase')
local assert = require('assert')
local newstate = require('newstate')
-- Keep native code loaded while the isolated states are collected.
require('net.tls.cache')

function testcase.luaopen_net_tls_cache_completes_existing_owner_metatables()
    local L = assert(newstate.new())
    local ok, err = L:dostring([[
        local loaders = package.searchers or package.loaders
        local open = assert(loaders[3]('net.tls.cache'))
        local registry = debug.getregistry()
        -- Both owners need finalizers even when their registered tables
        -- survived an interrupted initializer. No owner exists yet.
        local ctx_mt, session_mt = {}, {}
        registry['net.tls.ssl_ctx'] = ctx_mt
        registry['net.tls.ssl_session'] = session_mt

        local new_cache = open()
        assert(registry['net.tls.ssl_ctx'] == ctx_mt)
        assert(registry['net.tls.ssl_session'] == session_mt)
        assert(type(ctx_mt.__gc) == 'function')
        assert(type(session_mt.__gc) == 'function')
        local cache = assert(new_cache())
        assert(cache:clear())
        local nctx, nsessions = cache:size()
        assert(nctx == 0 and nsessions == 0)
        cache = nil
        collectgarbage('collect')
        collectgarbage('collect')
    ]])
    assert(ok, err)
end

-- An allocation failure while a table grows corrupts the table on Lua 5.1,
-- 5.2 and LuaJIT: they enlarge the array part before allocating the new hash
-- part and do not undo it, so integer keys left in the old hash part become
-- unreachable (fixed in Lua 5.3.5). A failure there can break the registry
-- itself, so no library code can stay intact at every allocation point.
local RUNTIME = jit and jit.version or _VERSION
local RESIZE_IS_SAFE = not jit and tonumber(_VERSION:match('%d+%.%d+')) >= 5.3

if RESIZE_IS_SAFE then
    function testcase.cache_survives_allocation_failure_at_every_point()
        -- Every store operation is driven under a memory budget that grows
        -- until the scenario completes, so each allocation it makes fails at
        -- least once. A failure must surface as a memory error and leave the
        -- cache usable and within its capacity.
        local chunk = [[
            local budget = ...
            local new_cache = require('net.tls.cache')
            local client = require('net.tls.client')
            local memlimit = require('memlimit')
            local padding = string.rep('a', memlimit.minsize())
            local cache = new_cache({
                ctx_capacity = 1,
            })
            local keep = {}
            local function new_client(depth)
                keep[#keep + 1] = client({
                    cache = cache,
                    verify_depth = depth,
                })
            end
            local function scenario()
                -- 1 fills the strong store and 2 moves it to the weak store;
                -- asking for 1 and 2 again promotes each from the weak store;
                -- clear() then rebuilds both stores before 3 is stored
                for _ = 1, 2 do
                    new_client(1)
                    new_client(2)
                end
                assert(cache:clear())
                new_client(3)
            end

            collectgarbage('collect')
            collectgarbage('collect')
            collectgarbage('stop')
            local before = memlimit.used()
            if budget then
                local _, limited = memlimit.maxsize(before + budget)
                assert(limited)
            end
            local ok, err = pcall(scenario)
            local allocated = memlimit.used() - before
            memlimit.maxsize(0)
            collectgarbage('restart')

            -- still bounded, and still able to cache and clear
            assert(cache:size() <= 1)
            new_client(4)
            assert(cache:size() == 1)
            assert(cache:clear())
            assert(cache:size() == 0)
            return ok, err, allocated, #padding
        ]]
        -- Each budget gets a fresh state: on Lua 5.2 and later memlimit counts
        -- the object type passed for a new block as a freed size, so its usage
        -- drifts below the real heap and must not accumulate across trials.
        local function run(budget)
            local L = assert(newstate.new())
            assert(L:loadstring(chunk))
            return L:run(budget)
        end

        local ok, success, err, total = run()
        assert(ok, success)
        assert(success, err)

        -- no Lua object is smaller than 16 bytes, so stepping the budget by 16
        -- does not skip over any allocation
        local clear_failure = '^src/tls_cache_store%.h:%d+: ' ..
                                  'tls_cache_store_clear: not enough memory$'
        local failures = 0
        for budget = 0, total, 16 do
            ok, success, err = run(budget)
            assert(ok, success)
            if not success then
                failures = failures + 1
                if err ~= 'not enough memory' then
                    assert.match(err, clear_failure, false)
                end
            end
        end
        assert.greater(failures, 0)
    end
else
    print('skip: cache_survives_allocation_failure_at_every_point ' ..
              'requires a runtime whose tables survive allocation failures ' ..
              '(Lua 5.3.5 or later), but this is ' .. RUNTIME)
end
