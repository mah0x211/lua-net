# net.scm_rights

**Internal API:** This native API is intended for internal use by the
`net` module. Direct use outside `net` is not supported, and its
behavior is not guaranteed.

defined in [src/scm_rights.c](../src/scm_rights.c).

A userdata queue owning file descriptors received by `net.socket:recvfd()`,
[net.unix.Socket:recvfd()/recvfdsync()](net_unix_socket.md), or as the `data`
field of each SCM_RIGHTS control message returned by
[recvmsg()/recvmsgsync()](net_socket.md).
There is no public constructor or standalone module to load.

Descriptors are retrieved in receive order. The queue can own any descriptor
type, including regular files and pipes, not just sockets. Garbage collection
closes only unclaimed descriptors.

```lua
local unix = require('net.stream.unix')
local socks = assert(unix.pair())
local spare = assert(unix.pair())

-- the sender keeps its own descriptor; the receiver gets a new one
local _, err = socks[1]:sendfd(spare[1]:fd())
assert(not err, err)

local fdq, timeout
fdq, err, timeout = socks[2]:recvfd()
assert(fdq, err or (timeout and 'timed out' or 'closed'))
local fd = fdq:get() -- caller now owns fd
-- use fd, then close it; wrapping it in a socket is one way to do both
local sock = assert(unix.wrap(fd))
assert(sock:send('ping'))
assert(spare[2]:recv() == 'ping')
sock:close()
fdq:close() -- close any remaining descriptors

socks[1]:close()
socks[2]:close()
spare[1]:close()
spare[2]:close()
```


## fd = fdq:peek()

Returns the next descriptor without removing it, or nil if the queue is empty
or closed. This is a borrowed descriptor: do not close it or transfer ownership
to another wrapper.


## n = fdq:len()

Returns the number of unclaimed descriptors. An empty or closed queue returns
zero.


## fd = fdq:get()

Removes the next descriptor and transfers ownership to the caller, who must
close it after use. Returns nil if the queue is empty or closed.


## err = fdq:close()

Closes all unclaimed descriptors. Returns nil on success or an error on
failure; still attempts every close. Repeated calls are safe. Descriptors
already retrieved with `get()` are not closed.
