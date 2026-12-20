local testcase = require('testcase')
local assert = require('assert')
local gettime = require('time.clock').gettime

-- each test loads its own instance so that the pool starts empty
local function load_pool()
    package.loaded['net.deadline'] = nil
    return require('net.deadline')
end

--- assert_counts_from checks that deadline counts sec seconds from a point
--- after since, without assuming how long the caller took to get here.
--- Both clocks are CLOCK_MONOTONIC; remain() has microsecond resolution.
--- @param deadline time.clock.deadline
--- @param sec number
--- @param since number gettime() taken before the deadline was started
local function assert_counts_from(deadline, sec, since)
    local remain = deadline:remain()
    local elapsed = gettime() - since
    assert.less_or_equal(remain, sec)
    assert.greater_or_equal(remain, sec - elapsed - 1e-6)
end

function testcase.acquire_returns_a_deadline_for_sec()
    local pool = load_pool()
    local since = gettime()
    local deadline = pool.acquire(10)
    assert_counts_from(deadline, 10, since)
end

function testcase.acquire_reuses_a_released_deadline()
    local pool = load_pool()
    local deadline = pool.acquire(0)
    assert.is_true(deadline:is_done())
    pool.release(deadline)

    -- the released deadline comes back restarted with the new duration
    local since = gettime()
    local reused = pool.acquire(10)
    assert.equal(reused, deadline)
    assert_counts_from(reused, 10, since)

    -- the pool is empty again, so the next one is new
    assert.not_equal(pool.acquire(10), deadline)
end

function testcase.release_ignores_nil()
    local pool = load_pool()
    pool.release(nil)
    assert.is_false(pool.acquire(10):is_done())
end

function testcase.release_ignores_a_deadline_released_twice()
    -- a deadline released twice must not be handed out to two callers
    local pool = load_pool()
    local deadline = pool.acquire(10)
    pool.release(deadline)
    pool.release(deadline)
    assert.equal(pool.acquire(10), deadline)
    assert.not_equal(pool.acquire(10), deadline)
end

function testcase.release_keeps_up_to_pool_size_deadlines()
    local pool = load_pool()
    local deadlines = {}
    for i = 1, pool.POOL_SIZE + 1 do
        deadlines[i] = pool.acquire(10)
    end
    local extra = deadlines[pool.POOL_SIZE + 1]
    for _, deadline in ipairs(deadlines) do
        pool.release(deadline)
    end

    -- releasing the extra one again is ignored while it waits to be collected
    pool.release(extra)

    -- every released deadline is reused, including the one past the pool size
    local released = {}
    for _, deadline in ipairs(deadlines) do
        released[deadline] = true
    end
    for _ = 1, pool.POOL_SIZE + 1 do
        local deadline = pool.acquire(10)
        assert.is_true(released[deadline])
        released[deadline] = nil
    end
    assert.is_nil(next(released))
end

function testcase.deadlines_past_the_pool_size_are_collectable()
    local pool = load_pool()
    local deadlines = {}
    for i = 1, pool.POOL_SIZE + 1 do
        deadlines[i] = pool.acquire(10)
    end
    local first = {}
    for i = 1, pool.POOL_SIZE do
        first[deadlines[i]] = true
    end
    -- track the extra deadline without keeping it alive
    local probe = setmetatable({
        deadlines[pool.POOL_SIZE + 1],
    }, {
        __mode = 'v',
    })
    for i = 1, pool.POOL_SIZE + 1 do
        pool.release(deadlines[i])
        deadlines[i] = nil
    end

    collectgarbage('collect')
    collectgarbage('collect')
    assert.is_nil(probe[1])

    -- the deadlines within the pool size are still kept for reuse
    for _ = 1, pool.POOL_SIZE do
        local deadline = pool.acquire(10)
        assert.is_true(first[deadline])
        first[deadline] = nil
    end
    assert.is_nil(next(first))
end
