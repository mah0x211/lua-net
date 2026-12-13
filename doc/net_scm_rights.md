# net.scm_rights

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
local a = assert(unix.pair())
local b = assert(unix.pair())
-- send two descriptors in one message
local _, err = socks[1]:sendmsg('x', nil, {
    {
        level = 'socket',
        type = 'rights',
        data = {
            a[1]:fd(),
            b[1]:fd(),
        },
    },
})
assert(not err, err)
local msg = assert(socks[2]:recvmsg(1, 64))
local fdq = msg.cmsgs[1].data
assert(fdq:len() == 2)

-- peek borrows the next descriptor; get takes it from the queue
local fd = fdq:peek()
assert(fdq:get() == fd and fdq:len() == 1)
-- the caller owns fd; wrapping it in a socket is one way to use and close it
local sock = assert(unix.wrap(fd))
-- close() closes the descriptor still in the queue
assert(fdq:close() == nil)
assert(fdq:len() == 0 and fdq:get() == nil)

-- descriptors come out in the order they were sent
assert(sock:send('ping') == 4)
assert(a[2]:recv() == 'ping')
sock:close()
for _, s in ipairs({
    socks[1],
    socks[2],
    a[1],
    a[2],
    b[1],
    b[2],
}) do
    s:close()
end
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
