local testcase = require('testcase')
local fork = require('testcase.fork')
local run_child = require('test.fork_helpers')
local support = require('test.tls.context.support').new()
local assert = require('assert')
local tls_client = require('net.tls.client')
local tls_cache = require('net.tls.cache')
local get_server_config = support.get_server_config
local get_crl_fixture_pem = support.get_crl_fixture_pem

function testcase.after_each()
    support.after_each()
end

function testcase.after_all()
    support.after_all()
end

--- new_client_after_removal creates a client from opts whose field is
--- removed and collected while the constructor looks up opts.alpn. Values of
--- the same size are then allocated so that freed memory is likely to be
--- reused: a constructor that kept only a pointer to the value would read one
--- of them (or crash), so each case runs in a child process.
--- A string is replaced by one that starts with a NUL byte, which reads as an
--- empty path and as text without PEM data: OpenSSL resolves a non-empty CA
--- directory lazily and would accept other bytes. The rest of each filler
--- differs, since equal strings may share one allocation. A userdata has no size visible from Lua, so a range of
--- sizes is allocated with non-zero bytes.
--- The value comes from make() so that no local variable keeps it alive.
--- @param field string
--- @param make fun():any
--- @return any client
--- @return any err
local function new_client_after_removal(field, make)
    local opts = {
        [field] = make(),
    }
    local len = type(opts[field]) == 'string' and #opts[field]
    local reused = {}
    setmetatable(opts, {
        __index = function(_, name)
            assert(name == 'alpn')
            opts[field] = nil
            collectgarbage('collect')
            collectgarbage('collect')
            for i = 1, 2000 do
                if len then
                    local bytes = {
                        '\0',
                    }
                    local n = i
                    -- base-26 digits of i keep the fillers distinct
                    for k = 2, math.min(len, 4) do
                        bytes[k] = string.char(65 + n % 26)
                        n = math.floor(n / 26)
                    end
                    bytes[#bytes + 1] = string.rep('A', len - #bytes)
                    reused[i] = table.concat(bytes)
                else
                    reused[i] =
                        string.rep(string.char(65 + i % 26), i % 256 + 1)
                end
            end
        end,
    })
    local client, err = tls_client(opts)
    assert.equal(#reused, 2000)
    return client, err
end

--- run_in_child runs fn in a child process and asserts that it succeeded.
--- @param fn function
local function run_in_child(fn)
    local p = assert(fork())
    if p:is_child() then
        run_child(fn)
    end
    local stat = assert(p:wait())
    assert.is_nil(stat.sigterm)
    assert.equal(stat.exit, 0)
end

-- each value is created at run time and differs from every other live
-- string, so that only opts references it even where Lua interns strings
local SEQ = 0
local VALUES = {
    cafile = function()
        -- repeated leading slashes or ./ name the same file
        local cafile = get_server_config().cert
        SEQ = SEQ + 1
        if cafile:sub(1, 1) == '/' then
            return string.rep('/', SEQ) .. cafile
        end
        return string.rep('./', SEQ) .. cafile
    end,
    capath = function()
        SEQ = SEQ + 1
        return string.rep('./', SEQ) .. '.'
    end,
    crls = function()
        SEQ = SEQ + 1
        return get_crl_fixture_pem() .. string.rep('\n', SEQ)
    end,
    cache = tls_cache,
}

for _, field in ipairs({
    'cafile',
    'capath',
    'crls',
    'cache',
}) do
    testcase['keeps_' .. field .. '_alive_during_alpn_lookup'] = function()
        run_in_child(function()
            for _ = 1, 20 do
                local client, err = new_client_after_removal(field,
                                                             VALUES[field])
                if not client then
                    error(string.format('opts.%s: %s', field, tostring(err)))
                end
            end
        end)
    end
end
