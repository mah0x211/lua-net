local testcase = require('testcase')
local assert = require('assert')
local errno = require('errno')
local error_is = require('error').is
local socket = require('net.socket')
local newstate = require('newstate')

local uname = assert(io.popen('uname -s'))
local OS = assert(uname:read('*l'))
assert(uname:close())

if OS == 'Linux' then
    function testcase.sendmsg_rejects_invalid_credentials_length()
        local socks = assert(socket.pair({
            socktype = 'stream',
        }))
        local a = socks[1]
        local b = socks[2]

        -- SCM_CREDENTIALS requires a complete struct ucred payload.
        local len, err, again = a:sendmsg('c', nil, {
            {
                level = 'socket',
                type = 'credentials',
                data = '',
            },
        })
        assert.is_nil(len)
        assert(error_is(err, errno.EINVAL))
        assert.is_nil(again)

        a:close()
        b:close()
    end
else
    function testcase.sendmsg_rejects_invalid_credentials_length()
        print('skipped: SCM_CREDENTIALS exists only on Linux')
    end
end

function testcase.sendmsg_cmsg_invalid_arguments()
    -- cmsg entries must be tables with a valid `level`, `type`, and
    -- `data` field.  Malformed entries surface a Lua error.
    local socks = assert(socket.pair({
        socktype = 'stream',
    }))
    local a = socks[1]
    local b = socks[2]

    -- test that a non-table cmsg entry raises
    local err = assert.throws(function()
        a:sendmsg('x', nil, {
            'not a table',
        })
    end)
    assert.match(err, 'must be a table', false)

    -- test that a non-string level raises
    err = assert.throws(function()
        a:sendmsg('x', nil, {
            {
                level = 1,
                type = 'rights',
                data = 0,
            },
        })
    end)
    assert.match(err, 'level must be a string', false)

    -- test that an unknown level raises
    err = assert.throws(function()
        a:sendmsg('x', nil, {
            {
                level = 'unknownlevel',
                type = 'rights',
                data = 0,
            },
        })
    end)
    assert.match(err, 'unknown level', false)

    -- test that a non-string type raises
    err = assert.throws(function()
        a:sendmsg('x', nil, {
            {
                level = 'socket',
                type = 1,
                data = 0,
            },
        })
    end)
    assert.match(err, 'type must be a string', false)

    -- test that an unknown type for the given level raises
    err = assert.throws(function()
        a:sendmsg('x', nil, {
            {
                level = 'socket',
                type = 'unknowntype',
                data = 0,
            },
        })
    end)
    assert.match(err, 'unknown type', false)

    -- test that SCM_RIGHTS data with a wrong type raises
    err = assert.throws(function()
        a:sendmsg('x', nil, {
            {
                level = 'socket',
                type = 'rights',
                data = 'not an fd',
            },
        })
    end)
    assert.match(err, 'SCM_RIGHTS requires integer fd', false)

    -- test that non-integer entries in the fd table raise
    err = assert.throws(function()
        a:sendmsg('x', nil, {
            {
                level = 'socket',
                type = 'rights',
                data = {
                    'not fd',
                },
            },
        })
    end)
    assert.match(err, 'must be integer fd', false)

    -- test that too many fds in a single SCM_RIGHTS entry raises
    local fds = {}
    for i = 1, 300 do
        fds[i] = i
    end
    err = assert.throws(function()
        a:sendmsg('x', nil, {
            {
                level = 'socket',
                type = 'rights',
                data = fds,
            },
        })
    end)
    assert.match(err, 'too many fds', false)

    -- test that a non-string data raises when the (level, type) pair is not
    -- SCM_RIGHTS (i.e., the raw-string branch of write_cmsg_entry)
    err = assert.throws(function()
        a:sendmsg('x', nil, {
            {
                level = 'ip',
                type = 'ttl',
                data = 42,
            },
        })
    end)
    assert.match(err, 'string expected', false)

    a:close()
    b:close()
end

if tonumber(_VERSION:match('%d+%.%d+')) >= 5.5 then
    function testcase.sendmsg_rejects_cmsg_table_longer_than_int_max_half()
        print('skipped: ' .. _VERSION .. ' randomizes the search for the' ..
                  ' length of a table, so a small table cannot report a' ..
                  ' length beyond INT_MAX / 2')
    end
else
    function testcase.sendmsg_rejects_cmsg_table_longer_than_int_max_half()
        -- the length of a table is found by doubling an index past the
        -- array part while the key is present, then bisecting up to the
        -- first absent one. Keys on the doubling paths from where the
        -- array part can end (16, 32, ... on Lua 5.4; 17, 33 or 65, then
        -- doubled, on the others) and on the right half of each bisection
        -- make a table of 200 entries report a length beyond INT_MAX / 2
        local entry = {
            level = 'socket',
            type = 'rights',
            data = 0,
        }
        local cmsgs = {}
        for i = 1, 8 do
            cmsgs[i] = entry
        end
        local k = 16
        while k <= 2 ^ 30 do
            cmsgs[k] = entry
            k = k * 2
        end
        for _, base in ipairs({
            17,
            33,
            65,
        }) do
            k = base
            while k * 2 < 2 ^ 31 do
                cmsgs[k] = entry
                k = k * 2
            end
            local i, j = k / 2, k
            while j - i > 1 do
                i = math.floor((i + j) / 2)
                cmsgs[i] = entry
            end
        end
        assert.greater(#cmsgs, 0x3fffffff)

        local socks = assert(socket.pair({
            socktype = 'stream',
        }))
        local err = assert.throws(function()
            socks[1]:sendmsg('x', nil, cmsgs)
        end)
        assert.match(err, 'cmsg table too large', false)

        socks[1]:close()
        socks[2]:close()
    end
end

function testcase.sendmsg_cmsg_supports_control_block_beyond_stack_cap()
    -- write_cmsg_entry historically wrote each cmsg entry into a fixed
    -- 4 KiB stack control buffer inside sendmsg_lua, so a raw cmsg whose
    -- CMSG_SPACE exceeded 4 KiB failed with a client-side "buffer
    -- overflow" Lua error.  Ancillary data is now assembled as a Lua
    -- string per entry and concatenated, so a >4 KiB raw cmsg is passed
    -- through to sendmsg(2) instead of being rejected before the call.
    -- The kernel is free to accept or reject the oversized cmsg (a wrong-
    -- size IP_TTL typically surfaces EINVAL); what matters is that no
    -- Lua exception with the old "buffer overflow" message is raised.
    local socks = assert(socket.pair({
        socktype = 'stream',
    }))
    local a = socks[1]
    local b = socks[2]

    -- Kernel acceptance is not the oracle, but either outcome must return
    -- a length or an error without raising a Lua exception.
    local ok, len, err = pcall(a.sendmsg, a, 'x', nil, {
        {
            level = 'ip',
            type = 'ttl',
            data = string.rep('x', 5000),
        },
    })
    assert.is_true(ok)
    assert(len or err)

    a:close()
    b:close()
end

function testcase.sendmsg_reserves_stack_for_first_large_control_block()
    local L = assert(newstate.new())
    local ok, err = L:dostring([[
        local socket = require('net.socket')
        local pair = assert(socket.pair({socktype = 'stream'}))
        -- Concatenation avoids creating an auxiliary-buffer metatable
        -- before sendmsg's first large control block in this fresh state.
        local payload = 'x'
        for _ = 1, 16 do
            payload = payload .. payload
        end
        local cmsgs = {}
        for i = 1, 32 do
            cmsgs[i] = {level = 'ip', type = 'ttl', data = '\0\0\0\0'}
        end
        cmsgs[32].data = payload
        -- The OS may reject these controls. Serialization must return
        -- normally even with Lua API checks enabled.
        local success, len, senderr = pcall(pair[1].sendmsg, pair[1],
                                          'x', nil, cmsgs)
        pair[1]:close()
        pair[2]:close()
        assert(success, len)
        assert(len ~= nil or senderr ~= nil)
    ]])
    assert(ok, err)
end

function testcase.sendmsg_cmsg_invalid_unknown_type_on_tcp_level()
    -- When `level` has no symbolic type map (e.g. IPPROTO_TCP), any
    -- `type` name is unknown and cmsg parsing raises a Lua error.
    local socks = assert(socket.pair({
        socktype = 'stream',
    }))
    local a = socks[1]
    local b = socks[2]

    -- test that a type name is rejected when the level has no symbolic map
    -- (level='tcp' does not have a type map, so any type name is unknown).
    local err = assert.throws(function()
        a:sendmsg('x', nil, {
            {
                level = 'tcp',
                type = 'unknown',
                data = 'raw',
            },
        })
    end)
    assert.match(err, 'unknown type', false)

    a:close()
    b:close()
end

function testcase.sendmsg_ignores_cmsg_fields_given_only_through_index()
    local socks = assert(socket.pair({
        socktype = 'stream',
    }))
    local a, b = socks[1], socks[2]
    -- each field must come from the descriptor itself: a field that only
    -- __index supplies is treated as missing
    for _, field in ipairs({
        'level',
        'type',
        'data',
    }) do
        local entry = {
            level = 'socket',
            type = 'rights',
            data = 0,
        }
        local supplied = {
            [field] = entry[field],
        }
        entry[field] = nil
        setmetatable(entry, {
            __index = supplied,
        })
        local err = assert.throws(a.sendmsg, a, 'x', nil, {
            entry,
        })
        assert.match(err, 'cmsg[1].' .. field, true)
    end
    a:close()
    b:close()
end
