local testcase = require('testcase')
local assert = require('assert')
local device = require('net.device')
local socket = require('net.socket')

local FLAG_FIELDS = {
    'up',
    'broadcast',
    'debug',
    'loopback',
    'pointtopoint',
    'notrailers',
    'running',
    'noarp',
    'promisc',
    'allmulti',
    'multicast',
    'oactive',
    'simplex',
    'master',
    'slave',
    'portsel',
    'automedia',
    'dynamic',
    'lower_up',
    'dormant',
    'echo',
}
local ADDRESS_FIELDS = {
    'address',
    'netmask',
    'broadcast',
    'point2point',
}

local function assert_address_list(list)
    assert.is_table(list)

    for _, addr in ipairs(list) do
        assert.is_table(addr)
        for _, name in ipairs(ADDRESS_FIELDS) do
            if addr[name] ~= nil then
                assert.is_string(addr[name])
            end
        end
    end
end

--- os_mtu returns the MTU of the named interface as the OS reports it
--- outside getifaddrs(3): Linux exposes it in sysfs and macOS prints it in
--- ifconfig(8). It returns nil when neither source is available.
--- @param name string
--- @return integer? mtu
local function os_mtu(name)
    local f = io.open('/sys/class/net/' .. name .. '/mtu')
    if f then
        local mtu = f:read('*n')
        f:close()
        return mtu
    end
    local p = io.popen('ifconfig ' .. name .. ' 2>/dev/null')
    if p then
        local out = p:read('*a')
        p:close()
        local mtu = out:match(' mtu (%d+)')
        return mtu and tonumber(mtu)
    end
end

--- has_ipv4_loopback_address reports whether 127.0.0.1 is configured on this
--- host, which is the case exactly when a socket can bind to it.
--- @return boolean
local function has_ipv4_loopback_address()
    local s = socket.bind_inet('127.0.0.1', 0, {
        socktype = 'dgram',
        protocol = 'udp',
    })
    if s then
        s:close()
        return true
    end
    return false
end

function testcase.getifaddrs()
    local interfaces = assert(device.getifaddrs())
    local loopback_name
    local has_loopback_ipv4 = false

    assert.is_table(interfaces)
    assert.not_empty(interfaces)

    for name, interface in pairs(interfaces) do
        assert.is_string(name)
        assert.is_table(interface)

        for _, field in ipairs(FLAG_FIELDS) do
            if interface[field] ~= nil then
                assert.is_boolean(interface[field])
            end
        end

        if interface.loopback == true then
            loopback_name = name
        end

        if interface.index ~= nil then
            assert.is_number(interface.index)
        end
        if interface.mtu ~= nil then
            assert.is_number(interface.mtu)
            assert.greater(interface.mtu, 0)
        end
        if interface.ether ~= nil then
            assert.is_string(interface.ether)
        end
        if interface.inet ~= nil then
            assert_address_list(interface.inet)
            if interface.loopback then
                for _, addr in ipairs(interface.inet) do
                    has_loopback_ipv4 = has_loopback_ipv4 or addr.address ==
                                            '127.0.0.1'
                end
            end
        end
        if interface.inet6 ~= nil then
            assert_address_list(interface.inet6)
        end
    end

    -- a configured 127.0.0.1 must be reported on a loopback interface
    if has_ipv4_loopback_address() then
        assert.is_string(loopback_name)
        assert.is_true(has_loopback_ipv4)
    else
        print('skipped: 127.0.0.1 is not configured on this host')
    end

    -- the MTU probe must report the value the OS reports for the interface
    local mtu = loopback_name and os_mtu(loopback_name)
    if mtu then
        assert.equal(interfaces[loopback_name].mtu, mtu)
    else
        print('skipped: the OS does not report the loopback MTU through ' ..
                  'sysfs or ifconfig')
    end
end
