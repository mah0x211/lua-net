# net.device

**Internal API:** This native API is intended for internal use by the
`net` module. Direct use outside `net` is not supported, and its
behavior is not guaranteed.

defined in the native [net.device](../src/device.c) module. It enumerates the
network interfaces provided by the operating system.


## interfaces, err = device.getifaddrs()

return a table keyed by interface name. Each value is an interface table that
may contain:

- boolean flags: `up`, `broadcast`, `debug`, `loopback`, `pointtopoint`,
  `notrailers`, `running`, `noarp`, `promisc`, `allmulti`, `multicast`, and
  platform-specific flags such as `simplex` or `lower_up`;
- `index:number`: the interface index;
- `mtu:number`: the interface MTU;
- `ether:string`: the link-layer address in colon-separated hexadecimal form;
- `inet:table[]`: IPv4 address records;
- `inet6:table[]`: IPv6 address records.

Each IPv4 or IPv6 address record may contain `address`, `netmask`, `broadcast`,
and `point2point` string fields when the operating system provides them.

The result is keyed by interface name, so iterating it with `pairs` visits
the interfaces in no particular order. Only the `inet` and `inet6` arrays keep
the order returned by `getifaddrs(3)`.

Entries that `getifaddrs(3)` returns without a name or an address are
skipped, so an interface that has no address entry does not appear in the
result. When an individual attribute cannot be read (for example, the
interface index, the MTU, or the numeric form of an address), that field is
omitted and no error is returned.

**Returns**

- `interfaces:table`: interface name to interface information mapping;
- `err:error`: error object when the result cannot be built at all: creating
  the probe socket used to read MTUs fails, or `getifaddrs(3)` fails.
