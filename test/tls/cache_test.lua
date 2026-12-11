local testcase = require('testcase')
local assert = require('assert')
local exec = require('exec').execvp
local socketpair = require('testcase.socketpair')
local cache = require('net.tls.cache')
local client = require('net.tls.client')
local server = require('net.tls.server')
local context = require('net.tls.context')

local CERT = os.tmpname()
local KEY = os.tmpname()
local CERT_READY = false

local function ensure_certificate()
    if CERT_READY then
        return
    end
    os.remove(CERT)
    os.remove(KEY)
    local proc = assert(exec('openssl', {
        'req',
        '-new',
        '-newkey',
        'rsa:2048',
        '-nodes',
        '-x509',
        '-days',
        '1',
        '-keyout',
        KEY,
        '-out',
        CERT,
        '-subj',
        '/CN=localhost',
    }))
    for _ in proc.stderr:lines() do
    end
    assert.equal(assert(proc:close()).exit, 0)
    CERT_READY = true
end

function testcase.after_all()
    os.remove(CERT)
    os.remove(KEY)
end

function testcase.new()
    assert.is_function(cache)
    assert.is_function(client)
    assert.is_function(server)

    local c = cache({
        ctx_capacity = 2,
        session_capacity = 3,
    })

    assert.match(tostring(c), '^net.tls.cache: ', false)
    assert.is_function(c.clear)
    assert.is_function(c.size)
    assert.is_nil(c.get)
    assert.is_nil(c.put)

    local nctx, nsessions = c:size()
    assert.equal(nctx, 0)
    assert.equal(nsessions, 0)
    assert.is_true(c:clear())
end

function testcase.client_and_server_load_cache_without_cache_option()
    ensure_certificate()
    local loaded = package.loaded
    local previous_cache = loaded['net.tls.cache']
    local previous_client = loaded['net.tls.client']
    local previous_server = loaded['net.tls.server']

    local ok, err = pcall(function()
        loaded['net.tls.cache'] = nil
        loaded['net.tls.client'] = nil
        local new_client = require('net.tls.client')
        assert.is_function(loaded['net.tls.cache'])
        assert(new_client({}))

        loaded['net.tls.cache'] = nil
        loaded['net.tls.server'] = nil
        local new_server = require('net.tls.server')
        assert.is_function(loaded['net.tls.cache'])
        assert(new_server({
            cert = CERT,
            key = KEY,
        }))
    end)

    loaded['net.tls.cache'] = previous_cache
    loaded['net.tls.client'] = previous_client
    loaded['net.tls.server'] = previous_server
    if not ok then
        error(err)
    end
end

function testcase.new_defaults_and_zero_capacities()
    local c = cache()
    local nctx, nsessions = c:size()
    assert.equal(nctx, 0)
    assert.equal(nsessions, 0)

    c = cache({
        ctx_capacity = 0,
        session_capacity = 0,
        unknown = 'ignored',
    })
    nctx, nsessions = c:size()
    assert.equal(nctx, 0)
    assert.equal(nsessions, 0)
end

function testcase.capacities_are_bounds_not_preallocated_sizes()
    -- a capacity only bounds the number of entries; the stores must grow with
    -- their entries instead of reserving a slot for every possible entry, so
    -- a large bound costs nothing until it is used. 1 MiB is far below the
    -- tens of MiB that one million reserved hash slots take.
    local function heap_growth(f)
        collectgarbage('collect')
        collectgarbage('collect')
        local before = collectgarbage('count')
        local result = f()
        local growth = collectgarbage('count') - before
        return growth, result
    end
    local limit = 1024

    local growth, c = heap_growth(function()
        return cache({
            ctx_capacity = 1000000,
            session_capacity = 1000000,
        })
    end)
    assert.less(growth, limit)

    -- every SSL_CTX carries its own session store
    local cli
    growth, cli = heap_growth(function()
        return assert(client({
            cache = c,
        }))
    end)
    assert.less(growth, limit)

    -- clear() replaces the stores with empty ones
    growth = heap_growth(function()
        return c:clear()
    end)
    assert.less(growth, limit)
    assert(cli)

    -- the largest bound representable on every platform is accepted
    c = cache({
        ctx_capacity = 2147483647,
        session_capacity = 2147483647,
    })
    assert.equal(c:size(), 0)
end

function testcase.new_rejects_invalid_options()
    for _, opts in ipairs({
        false,
        {
            ctx_capacity = -1,
        },
        {
            ctx_capacity = 1.5,
        },
        {
            ctx_capacity = '1',
        },
        {
            session_capacity = -1,
        },
        {
            session_capacity = 1.5,
        },
        {
            session_capacity = '1',
        },
    }) do
        assert.throws(function()
            cache(opts)
        end)
    end

    -- numbers that are not unsigned integers must be reported by option name,
    -- not by the stack slot the option checker happens to use
    for _, name in ipairs({
        'ctx_capacity',
        'session_capacity',
    }) do
        for _, v in ipairs({
            -1,
            1.5,
            1e300,
            0 / 0,
        }) do
            local err = assert.throws(cache, {
                [name] = v,
            })
            assert.match(err, 'opts.' .. name .. ' must be uint', true)
        end
    end
end

function testcase.gc()
    local weak = setmetatable({}, {
        __mode = 'v',
    })

    weak[1] = cache({
        ctx_capacity = 1,
        session_capacity = 1,
    })
    collectgarbage('collect')
    collectgarbage('collect')
    assert.is_nil(weak[1])
end

function testcase.server_callback_is_retained_by_live_server()
    ensure_certificate()
    local weak = setmetatable({}, {
        __mode = 'v',
    })
    do
        local owner
        do
            local captured = {}
            local callback = function()
                return captured.server
            end
            owner = assert(server({
                cert = CERT,
                key = KEY,
                sni_callback = callback,
            }))
            weak[1], weak[2] = callback, captured
        end
        collectgarbage('collect')
        assert.not_nil(owner)
        assert.not_nil(weak[1])
        assert.not_nil(weak[2])
    end
    for _ = 1, 5 do
        collectgarbage('collect')
    end
    assert.is_nil(weak[1])
    assert.is_nil(weak[2])
end

function testcase.server_callback_is_collected_while_context_remains_cached()
    ensure_certificate()
    local c = cache({
        ctx_capacity = 1,
    })
    local weak = setmetatable({}, {
        __mode = 'v',
    })
    do
        local captured = {}
        local callback = function()
            return captured.server
        end
        local owner = assert(server({
            cert = CERT,
            key = KEY,
            cache = c,
            sni_callback = callback,
        }))
        weak[1], weak[2], weak[3] = owner, callback, captured
    end
    for _ = 1, 5 do
        collectgarbage('collect')
    end
    assert.is_nil(weak[1])
    assert.is_nil(weak[2])
    assert.is_nil(weak[3])
    assert.equal(c:size(), 1)
end

function testcase.server_callbacks_are_independent_with_shared_context()
    ensure_certificate()
    local c = cache({
        ctx_capacity = 2,
    })
    local weak = setmetatable({}, {
        __mode = 'v',
    })
    do
        local server2
        do
            local server1
            do
                local callback1 = function()
                    return nil
                end
                local callback2 = function()
                    return nil
                end
                server1 = assert(server({
                    cert = CERT,
                    key = KEY,
                    cache = c,
                    sni_callback = callback1,
                }))
                server2 = assert(server({
                    cert = CERT,
                    key = KEY,
                    cache = c,
                    sni_callback = callback2,
                }))
                weak[1], weak[2] = callback1, callback2
            end
            collectgarbage('collect')
            assert.not_equal(server1, server2)
            assert.not_nil(weak[1])
            assert.not_nil(weak[2])
            assert.equal(c:size(), 1)
        end
        for _ = 1, 5 do
            collectgarbage('collect')
        end
        assert.is_nil(weak[1])
        assert.not_nil(weak[2])
        assert.match(tostring(server2), '^net.tls.server: ', false)
    end
    for _ = 1, 5 do
        collectgarbage('collect')
    end
    assert.is_nil(weak[2])
    assert.equal(c:size(), 1)
end

function testcase.client_context_cache_sharing_and_isolation()
    local c = cache({
        ctx_capacity = 4,
        session_capacity = 2,
    })
    local client1 = assert(client({
        cache = c,
    }))
    local client2 = assert(client({
        cache = c,
    }))

    assert.equal(c:size(), 1)
    assert.not_equal(client1, client2)

    local client3 = assert(client({
        cache = c,
        protocol = 'tlsv1.2',
    }))
    assert.equal(c:size(), 2)

    local other = cache({
        ctx_capacity = 4,
    })
    assert(client({
        cache = other,
    }))
    assert.equal(other:size(), 1)

    assert.is_nil(client1.set_verify_depth)
    assert.is_nil(client1.load_verify_locations)
    assert.is_nil(client1.set_crls)
    assert.match(tostring(client3), '^net.tls.client: ', false)
end

function testcase.client_context_cache_rejects_empty_crls()
    local c = cache({
        ctx_capacity = 2,
    })

    assert(client({
        cache = c,
    }))
    local ctx, err = client({
        cache = c,
        crls = '',
    })
    assert.is_nil(ctx)
    assert.not_nil(err)
    assert.match(tostring(err), 'no CRL loaded', true)
    assert.equal(c:size(), 1)
end

function testcase.client_context_cache_clear_and_zero_capacity()
    local c = cache({
        ctx_capacity = 1,
    })
    local client1 = assert(client({
        cache = c,
    }))
    assert.equal(c:size(), 1)
    assert.is_true(c:clear())
    assert.equal(c:size(), 0)

    -- client1 keeps its CTX alive independently from the cleared cache.
    collectgarbage('collect')
    local a, b = assert(socketpair())
    local ctx = assert(context.connect(client1, a:fd(), {
        verify_name = false,
        verify_cert = false,
    }))
    assert(ctx:close())
    a:close()
    b:close()
    assert(client({
        cache = c,
    }))
    assert.equal(c:size(), 1)

    local disabled = cache({
        ctx_capacity = 0,
    })
    assert(client({
        cache = disabled,
    }))
    assert.equal(disabled:size(), 0)
end

function testcase.client_context_cache_capacity_is_bounded()
    local c = cache({
        ctx_capacity = 1,
    })
    local clients = {}

    for i, protocol in ipairs({
        'default',
        'tlsv1.2',
        'tlsv1.3',
    }) do
        clients[i] = assert(client({
            cache = c,
            protocol = protocol,
        }))
        assert.equal(c:size(), 1)
    end

    -- Evicted CTX userdata remain valid while their clients own them.
    collectgarbage('collect')
    local a, b = assert(socketpair())
    for _, item in ipairs(clients) do
        local ctx = assert(context.connect(item, a:fd(), {
            verify_name = false,
            verify_cert = false,
        }))
        assert(ctx:close())
    end
    a:close()
    b:close()
end

function testcase.client_context_failure_is_not_cached()
    local c = cache({
        ctx_capacity = 2,
    })
    local ctx, err = client({
        cache = c,
        cafile = '__net_no_such_ca__.crt',
    })

    assert.is_nil(ctx)
    assert.not_nil(err)
    assert.equal(c:size(), 0)
end

function testcase.server_context_cache_sharing_and_callback_isolation()
    ensure_certificate()
    local c = cache({
        ctx_capacity = 8,
    })
    local function select_vhost()
        return nil
    end
    local opts = {
        cert = CERT,
        key = KEY,
        cache = c,
        sni_callback = select_vhost,
    }
    local server1 = assert(server(opts))
    local server2 = assert(server(opts))

    assert.equal(c:size(), 1)
    assert.not_equal(server1, server2)
    assert.is_nil(server1.set_verify)
    assert.is_nil(server1.set_sni_callback)

    assert(server({
        cert = CERT,
        key = KEY,
        cache = c,
        sni_callback = function()
            return nil
        end,
    }))
    assert.equal(c:size(), 1)

    -- A client key can never alias a server key in the same cache.
    assert(client({
        cache = c,
    }))
    assert.equal(c:size(), 2)
end

function testcase.server_context_failure_is_not_cached()
    ensure_certificate()
    local c = cache({
        ctx_capacity = 2,
    })
    local ctx, err = server({
        cert = CERT,
        key = '__net_no_such_key__.pem',
        cache = c,
    })

    assert.is_nil(ctx)
    assert.not_nil(err)
    assert.equal(c:size(), 0)

    assert.throws(function()
        server({
            cert = CERT,
            key = KEY,
            cache = c,
            sni_callback = true,
        })
    end)
    assert.equal(c:size(), 0)
end

function testcase.server_context_cache_separates_session_timeout()
    ensure_certificate()
    local c = cache({
        ctx_capacity = 4,
    })

    assert(server({
        cert = CERT,
        key = KEY,
        cache = c,
    }))
    assert(server({
        cert = CERT,
        key = KEY,
        cache = c,
        session_timeout = 60,
    }))
    assert.equal(c:size(), 2)
end
