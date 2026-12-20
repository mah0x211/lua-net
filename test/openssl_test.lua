local testcase = require('testcase')
local assert = require('assert')
local execvp = require('exec').execvp
local openssl = require('net.openssl')
local tls_client = require('net.tls.client')

local VERSION = openssl.version()
-- the cipher suites every policy restricts TLS 1.3 to, in this order
local TLS13_SUITES = {
    'TLS_AES_256_GCM_SHA384',
    'TLS_CHACHA20_POLY1305_SHA256',
    'TLS_AES_128_GCM_SHA256',
}

-- the interpreter running this test: the lowest index of the arg table holds
-- it, before any options such as -l passed by a wrapper
local function interpreter()
    local i = 0
    while arg and arg[i - 1] ~= nil do
        i = i - 1
    end
    return arg and arg[i] or 'lua'
end

--- run_with_config runs code in a new Lua process whose OpenSSL loads the
--- configuration conf, and returns what the code prints.  A new process is
--- needed because OpenSSL loads its configuration once per process.
local function run_with_config(conf, code)
    local pathname = os.tmpname()
    local f = assert(io.open(pathname, 'w'))
    assert(f:write(conf))
    assert(f:close())
    local p = assert(execvp('env', {
        'OPENSSL_CONF=' .. pathname,
        interpreter(),
        '-e',
        code,
    }))
    local out = {}
    for line in p.stdout:lines() do
        out[#out + 1] = line
    end
    for line in p.stderr:lines() do
        print(line)
    end
    local res = assert(p:close())
    os.remove(pathname)
    assert.equal(res.exit, 0)
    return table.concat(out, '\n')
end

local function set_of(list)
    local set = {}
    for _, v in ipairs(list) do
        set[v] = true
    end
    return set
end

function testcase.version_returns_the_parts_of_the_loaded_release()
    local v = openssl.version()
    assert.is_int(v.number)
    assert.is_string(v.text)
    -- lua-net supports OpenSSL 1.1.1 and later
    assert.greater_or_equal(v.number, 0x10101000)
    -- the parts are those of the release the text names, such as
    -- "OpenSSL 3.5.10 ..." or "OpenSSL 1.1.1w ..."
    local major, minor, patch, letter = v.text:match(
                                            '^OpenSSL (%d+)%.(%d+)%.(%d+)(%l?)')
    assert(major, v.text)
    assert.equal(v.major, tonumber(major))
    assert.equal(v.minor, tonumber(minor))
    assert.equal(v.patch, tonumber(patch))
    if letter == '' then
        assert.is_nil(v.letter)
    else
        assert.equal(v.letter, letter)
    end
    -- and of the number, whose top four bits hold the major version
    assert.equal(v.major, math.floor(v.number / 0x10000000))
end

function testcase.default_paths_returns_the_ca_and_config_locations()
    local paths = openssl.default_paths()
    assert.equal(paths.cert_file_env, 'SSL_CERT_FILE')
    assert.equal(paths.cert_dir_env, 'SSL_CERT_DIR')
    -- OpenSSL derives the CA file, the CA directory and the configuration
    -- file from one directory, unless OPENSSL_CONF names the configuration
    local dir = assert(paths.cert_file:match('^(.+)/cert%.pem$'),
                       paths.cert_file)
    assert.equal(paths.cert_dir, dir .. '/certs')
    local conf = os.getenv('OPENSSL_CONF')
    if conf and conf ~= '' then
        assert.equal(paths.config_file, conf)
    else
        assert.equal(paths.config_file, dir .. '/openssl.cnf')
    end
end

function testcase.protocols_lists_single_versions_the_tls_client_accepts()
    local names = openssl.protocols()
    assert.is_table(names)
    -- every lua-net build needs TLS 1.2, the oldest version of the
    -- default protocol range
    local order = {
        ['tlsv1.0'] = 1,
        ['tlsv1.1'] = 2,
        ['tlsv1.2'] = 3,
        ['tlsv1.3'] = 4,
    }
    local prev = 0
    local has_tls12 = false
    for _, name in ipairs(names) do
        -- listed oldest first, each once
        local pos = order[name]
        assert(pos, 'unexpected protocol name ' .. tostring(name))
        assert.greater(pos, prev)
        prev = pos
        has_tls12 = has_tls12 or name == 'tlsv1.2'
        -- the protocol option of a TLS client accepts every listed name
        assert(tls_client({
            protocol = name,
        }))
    end
    assert.is_true(has_tls12)
end

function testcase.build_info_returns_the_values_without_their_labels()
    local info = openssl.build_info()
    -- OPENSSLDIR is the directory of the default CA paths
    local dir = openssl.default_paths().cert_file:match('^(.+)/cert%.pem$')
    assert.equal(info.openssldir, dir)
    -- a configuration target such as linux-x86_64 or darwin64-arm64-cc,
    -- without the "platform: " label
    assert.match(info.platform, '^[%w_%-]+$', false)
    assert.is_string(info.built_on)
    assert.not_match(info.built_on, '^built on:', false)
    assert.is_string(info.compiler)
    assert.not_match(info.compiler, '^compiler:', false)
end

if VERSION.major >= 3 then
    function testcase.build_info_returns_the_modules_directory()
        -- the directory providers are loaded from; builds keep the name
        -- ossl-modules under the library directory
        assert.match(openssl.build_info().modulesdir, '/ossl%-modules$', false)
    end

    function testcase.providers_lists_the_activated_providers()
        local list, fips = openssl.providers()
        -- the default configuration uses the default provider, whose
        -- version is that of the library
        local default
        for _, prov in ipairs(list) do
            if prov.name == 'default' then
                default = prov
            end
        end
        assert(default, 'default provider not listed')
        local v = ('%d.%d.%d'):format(VERSION.major, VERSION.minor,
                                      VERSION.patch)
        assert.equal(default.version, v)
        assert.is_string(default.buildinfo)
        assert.is_true(default.status)
        assert.is_false(fips)
    end

    function testcase.providers_reflects_the_configuration_file()
        -- OpenSSL reads the configuration file before it answers, so the
        -- providers and default properties it sets are reported
        local out = run_with_config([[
openssl_conf = openssl_init

[openssl_init]
providers = provider_sect
alg_section = evp_properties

[provider_sect]
default = default_sect
base = base_sect

[default_sect]
activate = 1

[base_sect]
activate = 1

[evp_properties]
default_properties = fips=yes
]], [[
local list, fips = require('net.openssl').providers()
local names = {}
for _, prov in ipairs(list) do
    names[#names + 1] = prov.name
end
table.sort(names)
print(table.concat(names, ' '), tostring(fips))
]])
        assert.equal(out, 'base default\ttrue')
    end
else
    function testcase.build_info_has_no_modules_directory_before_openssl_3()
        assert.is_nil(openssl.build_info().modulesdir)
    end

    function testcase.providers_returns_nil_before_openssl_3()
        local list, fips = openssl.providers()
        assert.is_nil(list)
        assert.is_nil(fips)
    end
end

if VERSION.major > 3 or VERSION.major == 3 and VERSION.minor >= 4 then
    function testcase.sigalgs_lists_the_signature_algorithms()
        local names = openssl.sigalgs()
        local seen = {}
        for _, name in ipairs(names) do
            -- each name once, as TLS names a signature scheme
            assert.match(name, '^[%w_]+$', false)
            assert.is_nil(seen[name])
            seen[name] = true
        end
        -- the default provider implements the common schemes
        for _, name in ipairs({
            'ecdsa_secp256r1_sha256',
            'rsa_pss_rsae_sha256',
            'rsa_pkcs1_sha256',
            'ed25519',
        }) do
            assert(seen[name], name .. ' not listed')
        end
    end
else
    function testcase.sigalgs_returns_nil_before_openssl_3_4()
        assert.is_nil(openssl.sigalgs())
    end
end

function testcase.ciphers_lists_the_suites_of_each_protocol()
    for _, policy in ipairs({
        'default',
        'secure',
        'legacy',
        'all',
    }) do
        -- TLS 1.3 offers the three suites every policy restricts it to
        assert.equal(openssl.ciphers(policy, 'tlsv1.3'), TLS13_SUITES)
        -- TLS 1.2 offers no TLS 1.3 suite
        local tls12 = openssl.ciphers(policy, 'tlsv1.2')
        assert.greater(#tls12, 0)
        for _, name in ipairs(tls12) do
            assert.not_match(name, '^TLS_', false)
        end
        -- the default protocol range offers both, TLS 1.3 first
        local both = {}
        for _, list in ipairs({
            TLS13_SUITES,
            tls12,
        }) do
            for _, name in ipairs(list) do
                both[#both + 1] = name
            end
        end
        assert.equal(openssl.ciphers(policy), both)
        assert.equal(openssl.ciphers(policy, 'default'), both)
    end
end

function testcase.ciphers_follows_each_policy()
    local secure = openssl.ciphers('secure', 'tlsv1.2')
    local default = openssl.ciphers('default', 'tlsv1.2')
    local legacy = set_of(openssl.ciphers('legacy', 'tlsv1.2'))
    local all = set_of(openssl.ciphers('all', 'tlsv1.2'))
    -- secure keeps forward-secret ECDHE with AES-GCM or ChaCha20-Poly1305
    for _, name in ipairs(secure) do
        assert.match(name, '^ECDHE%-', false)
        assert(name:find('-GCM-', 1, true) or name:find('CHACHA20', 1, true),
               name)
    end
    -- default also keeps the RSA key exchange that secure drops
    assert(set_of(default)['AES256-GCM-SHA384'], 'AES256-GCM-SHA384')
    -- legacy adds MEDIUM to default, and all adds the rest
    for _, name in ipairs(default) do
        assert(legacy[name], name .. ' not in legacy')
    end
    for name in pairs(legacy) do
        assert(all[name], name .. ' not in all')
    end
end

function testcase.ciphers_rejects_unknown_policies_and_protocols()
    local err = assert.throws(openssl.ciphers)
    assert.match(err, 'bad argument #1')
    err = assert.throws(openssl.ciphers, 'HIGH:!aNULL')
    assert.match(err, "invalid option 'HIGH:!aNULL'")
    err = assert.throws(openssl.ciphers, 'default', 'tlsv9')
    assert.match(err, "invalid option 'tlsv9'")
end

function testcase.default_verify_depth_is_the_depth_of_an_unset_option()
    -- SSL_CTX_set_verify_depth(3): "The default depth limit is 100"
    assert.equal(openssl.default_verify_depth(), 100)
end
