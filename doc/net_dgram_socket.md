# net.dgram.Socket

defined in [net.dgram](../lib/dgram.lua) module and inherits from the [net.Socket](net_socket.md) class.

**NOTE:** the setter form of the socket-option methods below — those
accepting an optional value argument — returns the value that was in
effect before the change.


## enabled, err = sock:mcastloop( [enable] )

determine whether the `IP_MULTICAST_LOOP` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `IP_MULTICAST_LOOP` flag.

**Returns**

- `enabled:boolean`: state of the `IP_MULTICAST_LOOP` flag.
- `err:error`: error object.


## ttl, err = sock:mcastttl( [ttl] )

get the `IP_MULTICAST_TTL` value, or change that value to an argument value.

**Parameters**

- `ttl:integer`: set the `IP_MULTICAST_TTL` value.

**Returns**

- `ttl:integer`: value of the `IP_MULTICAST_TTL`.
- `err:error`: error object.


## ifname, err = sock:mcastif( [ifname] )

get the interface name set by `IP_MULTICAST_IF` (`IPV6_MULTICAST_IF` on
IPv6 sockets), or change it to an argument value.

**Parameters**

- `ifname:string`: interface name to send multicast datagrams from. passing
  an explicit `nil` (`sock:mcastif(nil)`) clears the setting so that the
  system chooses the interface; calling `sock:mcastif()` without arguments
  only reads the current value.

**Returns**

- `ifname:string`: name of the interface that was set before the call, or
  `nil` without `err` when no interface is set or the set address does not
  belong to any interface.
- `err:error`: error object.

**NOTE:** an interface name passed to this method and to the `ifname`
parameters of the other multicast methods must be shorter than `IFNAMSIZ`
(16 bytes) and must not contain an embedded NUL; otherwise `EINVAL` is
returned.


## ok, err = sock:mcastjoin( grp [, ifname] )

set the `IP_ADD_MEMBERSHIP` or `IPV6_JOIN_GROUP` (if IPv6) value.

**Parameters**

- `grp:net.addrinfo`: multicast group address.
- `ifname:string`: interface name.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.


## ok, err = sock:mcastleave( grp [, ifname] )

set the `IP_DROP_MEMBERSHIP` or `IPV6_LEAVE_GROUP` (if IPv6) value.

**Parameters**

- `grp:net.addrinfo`: multicast group address.
- `ifname:string`: interface name.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.


## ok, err = sock:mcastjoinsrc( grp, src [, ifname] )

set the `IP_ADD_SOURCE_MEMBERSHIP` or `MCAST_JOIN_SOURCE_GROUP` (if IPv6) value.

**Parameters**

- `grp:net.addrinfo`: multicast group address.
- `src:net.addrinfo`: multicast source address.
- `ifname:string`: interface name.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.


## ok, err = sock:mcastleavesrc( grp, src [, ifname] )

set the `IP_DROP_SOURCE_MEMBERSHIP` or `MCAST_LEAVE_SOURCE_GROUP` (if IPv6) value.

**Parameters**

- `grp:net.addrinfo`: multicast group address.
- `src:net.addrinfo`: multicast source address.
- `ifname:string`: interface name.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.


## ok, err = sock:mcastblocksrc( grp, src [, ifname] )

set the `IP_BLOCK_SOURCE` or `MCAST_BLOCK_SOURCE` (if IPv6) value.

**Parameters**

- `grp:net.addrinfo`: multicast group address.
- `src:net.addrinfo`: multicast source address.
- `ifname:string`: interface name.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.


## ok, err = sock:mcastunblocksrc( grp, src [, ifname] )

set the `IP_UNBLOCK_SOURCE` or `MCAST_UNBLOCK_SOURCE` (if IPv6) value.

**Parameters**

- `grp:net.addrinfo`: multicast group address.
- `src:net.addrinfo`: multicast source address.
- `ifname:string`: interface name.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.


## enabled, err = sock:broadcast( [enable] )

determine whether the `SO_BROADCAST` flag enabled, or change the state to an argument value.

**Parameters**

- `enable:boolean`: to enable or disable the `SO_BROADCAST` flag.

**Returns**

- `enabled:boolean`: state of the `SO_BROADCAST` flag.
- `err:error`: error object.


## str, err, timeout, ai = sock:recvfrom( [bufsize [, flag, ...]] )

receive a datagram and the address of its sender.

**Parameters**

- `bufsize:integer`: maximum number of bytes to receive (default `4096`).
  must be a positive number; `0` or negative values return `nil, err` with
  an `EINVAL` error object.
- `flag, ...:string`: symbolic `MSG_*` names such as `peek` or `dontwait`.

**Returns**

- `str:string`: received datagram. a zero-length datagram is returned as an
  empty string; it does not mean end of stream, because datagram sockets
  have none.
- `err:error`: error object.
- `timeout:boolean`: true if operation has timed out.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md), or `nil` when the
  kernel reports no sender address.

**NOTE:** a datagram longer than `bufsize` is truncated to `bufsize` bytes
and the rest of it is discarded without an error. use a `bufsize` large
enough for the largest datagram you expect.


## str, err, timeout, ai = sock:recvfromsync( [bufsize [, flag, ...]] )

synchronous version of recvfrom method that uses advisory lock.


## len, err, timeout = sock:sendto( str, ai [, flag, ...] )

send a message to specified destination address.

**Parameters**

- `str:string`: message string. an empty string is rejected with an
  `EINVAL` error (`len` is `0`); zero-length datagrams cannot be sent with
  this method.
- `ai:addrinfo`: instance of [net.addrinfo](addrinfo.md).
- `flag, ...:string`: symbolic `MSG_*` names such as `dontwait` or
  `nosignal`.

**Returns**

- `len:integer`: the number of bytes sent. Always a number: check `err` for the outcome; `len` reports how many bytes were accepted before a failure (`0` when none were).
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out; `len` still reports the bytes accepted so far.


## len, err, timeout = sock:sendtosync( str, ai [, flag, ...] )

synchronous version of sendto method that uses advisory lock.

