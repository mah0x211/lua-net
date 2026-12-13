# net.tls.Socket

defined in [net.tls](../lib/tls.lua) module and inherits from the [net.Socket](net_socket.md) class.

The methods in [Internal methods](#internal-methods) are not part of the
public API; see [API stability](README.md#api-stability).


## Methods that cannot be used in net.tls.Socket

the following methods always return an error.

- `sock:closer()`
- `sock:closew()`
- `sock:recvmsg()`
- `sock:recvmsgsync()`
- `sock:sendmsg()`
- `sock:sendmsgsync()`


## About internal IO processing

The IO operations (`sock:handshake()`, `sock:read()` / `sock:recv()`,
`sock:write()` / `sock:send()`, and the TLS shutdown that `sock:close()`
performs) drive the non-blocking transport by themselves: while the underlying socket
reports `WANT_READ` / `WANT_WRITE`, they wait for the file descriptor to
become readable / writable and retry internally, so the caller does not
need to repeat the call on those indications.

Every such operation is bounded by a deadline derived from
`sock:rcvtimeo()` / `sock:sndtimeo()` (see [net.Socket](net_socket.md)).
When the corresponding timeout is unset or zero, the library defaults apply
(currently `330` seconds for receive-side operations and `960` seconds for
send-side operations); once the deadline elapses, the operation returns
with the `timeout` indication instead of looping forever.

### Continuing after a write timeout

TLS encrypts plaintext in whole records before handing them to the
transport. When `sock:write()` / `sock:send()` (or `sock:writesync()` /
`sock:sendsync()`, which call them) returns with the `timeout` indication,
a record may still be queued inside OpenSSL while its plaintext is not
counted in the returned `len`. OpenSSL requires a write interrupted this way
to be repeated with the same data (see
[SSL_write(3)](https://docs.openssl.org/master/man3/SSL_write/)), so this
library passes that requirement on to the caller. After a write timeout,
either:

- close the connection, or
- resend the whole unsent remainder `str:sub(len + 1)` in a single call;
  appending more data after the remainder is allowed.

Do not split the remainder into smaller writes and do not write other data
instead: a shorter write can fail with a fatal TLS error, and other data
lets the queued record reach the peer in its place. Unlike a plain socket,
part of `str` may reach the peer even when `len` is `0`. After a write
returns an error, close the connection.

See the [TLS compatibility notes](net_tls.md#tls-compatibility-notes) for
ALPN negotiation and renegotiation policy.

## protocol, err = sock:get_alpn()

Returns the protocol negotiated via ALPN after the handshake, or no values
if none was negotiated. Returns `nil, err` with an `EINVAL` error object
after the SSL object has been released by a completed shutdown or close.


## version, err = sock:get_version()

Returns the negotiated protocol version, such as `TLSv1.3`. The value is
meaningful only after the handshake.


## cipher, err = sock:get_cipher()

Returns the name of the negotiated cipher suite, or no values before the
handshake has completed.


## pem, err = sock:get_peer_cert()

Returns the PEM-encoded certificate that the peer presented, or no values
when it presented none: the server certificate on a client, and the client
certificate on a server.


## ok, errmsg = sock:get_verify_result()

Returns `true` when the certificate verification result stored for the
connection is `X509_V_OK`, otherwise `nil` and the verification error
message. `true` alone does not prove that the peer presented a certificate;
see [ctx:get_verify_result()](net_tls.md#ok-errstr--ctxget_verify_result).

These methods, like `get_alpn`, return `nil, err` with an `EINVAL` error
object after the SSL object has been released by a completed shutdown or
close. See [Negotiation results](net_tls.md#negotiation-results) for details.


## ok, err, timeout = sock:close()

perform the TLS shutdown, which exchanges `close_notify` with the peer,
dispose of the TLS context, and close the socket. the socket is closed even
if the TLS shutdown fails or times out; the failure is reported through the
return values.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.


## ok, err, timeout = sock:handshake()

it is only necessary to call this method if you need to guarantee that the handshake has completed, as both `sock:recv()` and `sock:send()` will calls this method if necessary.

**Returns**

- `ok:boolean`: `true` on success.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.


## str, err, timeout = sock:read( [bufsize] )

read a message from a socket.

**Parameters**

- `bufsize:integer`: working buffer size of receive operation. must be a positive number; `0` or negative values return `nil, err` with an `EINVAL` error object. (default: `BUFSIZ`, the size of `stdio.h` buffers)

**Returns**

- `str:string`: message string.
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out.

**NOTE:** all return values will be nil if closed by peer.


## str, err, timeout = sock:recv( [bufsize] )

equivalant to `sock:read( [bufsize] )`.


## len, err, timeout = sock:write( str )

write a message to a socket.

**Parameters**

- `str:string`: message string.

**Returns**

- `len:integer`: the number of bytes written. Always a number: check `err` for the outcome; `len` reports how many bytes were accepted before a failure (`0` when none were).
- `err:error`: error object.
- `timeout:boolean`: `true` if operation has timed out; `len` still reports the bytes accepted so far.

**NOTE:** after a timeout, close the connection or resend `str:sub(len + 1)` as a whole; see [Continuing after a write timeout](#continuing-after-a-write-timeout).


## len, err, timeout = sock:send( str )

equivalant to `sock:write( str )`.

```lua
local gpoll = require('gpoll')
local inet = require('net.stream.inet')
-- an event loop normally drives both ends of a connection. this poller
-- yields instead of waiting, so that two coroutines can take turns
local function yield(fd)
    coroutine.yield()
    return fd
end
gpoll.set_poller({
    wait_readable = yield,
    wait_writable = yield,
})

local server = assert(inet.server.new('127.0.0.1', 0, {
    tlscfg = {
        cert = 'server.crt',
        key = 'server.key',
        alpn = {
            'http/1.1',
        },
    },
}))
assert(server:listen())
local port = server:getsockname():port()

local function serve()
    local peer = assert(server:accept())
    assert(peer:read() == 'hello')
    assert(peer:write('world') == 5)
    -- the client presented no certificate, and the stored verification
    -- result is still X509_V_OK
    assert(peer:get_peer_cert() == nil)
    assert(peer:get_verify_result() == true)
    assert(peer:close())
end

local function connect()
    local sock = assert(inet.client.new('127.0.0.1', port, {
        servername = 'localhost',
        tlscfg = {
            cafile = 'ca.crt',
            alpn = {
                'h2',
                'http/1.1',
            },
        },
    }))
    -- read and write run the handshake when needed; call handshake() to
    -- complete it first
    assert(sock:handshake())
    assert(sock:get_alpn() == 'http/1.1')
    assert(sock:get_version():find('^TLSv1'))
    assert(type(sock:get_cipher()) == 'string')
    assert(sock:get_peer_cert():find('-----BEGIN CERTIFICATE-----', 1, true))
    assert(sock:get_verify_result() == true)
    assert(sock:write('hello') == 5)
    assert(sock:read() == 'world')
    assert(sock:close())
    -- the SSL object has been released
    local protocol, err = sock:get_alpn()
    assert(protocol == nil and err ~= nil)
end

-- resume each coroutine in turn until both have finished
local tasks = {
    coroutine.create(serve),
    coroutine.create(connect),
}
while #tasks > 0 do
    for i = #tasks, 1, -1 do
        assert(coroutine.resume(tasks[i]))
        if coroutine.status(tasks[i]) == 'dead' then
            table.remove(tasks, i)
        end
    end
end
gpoll.set_poller() -- restore the default poller
server:close()
```


## Internal methods

The following methods and fields are used by the classes of this library and
are not part of the public API; see [API stability](README.md#api-stability).

### Protected methods and fields

| Name | Contract |
| --- | --- |
| `ok, err, timeout, eof = sock:poll_wait( want [, sec] )` | Moves ciphertext between the memory BIO and the socket as `want` ([required file descriptor state](net_tls.md#required-file-descriptor-states)) requires: `WANT_WRITE` writes the buffered ciphertext to the socket, and `WANT_READ` writes it and then reads newly received ciphertext. It waits for the socket within `sec` seconds or, when `sec` is `nil`, within the receive or send deadline of that direction. `eof` is `true` when the transport reached end of file. `sec` is not validated: pass `nil` or a finite non-negative number. An unknown `want` returns `false, err` with `EINVAL`. |
| `ok, err, timeout = sock:bio_drain( [sec] )` | Writes the buffered ciphertext to the socket, waiting for it within `sec` seconds or the send deadline. Returns `true` without waiting once the TLS context has been disposed. |
| `ok, err, timeout = sock:tls_shutdown()` | Performs the graceful TLS shutdown: exchanges `close_notify` and writes the final `close_notify` ciphertext to the socket. The TLS context is kept; `tls_close` disposes of it. |
| `ok, err, timeout = sock:tls_close()` | Performs `tls_shutdown` and then disposes of the TLS context, even if the shutdown fails or times out; the failure is reported through the return values. `close` calls it before closing the socket. |
| `sock.handshaked` | `true` once the TLS handshake has completed. |

### Private methods

| Name | Contract |
| --- | --- |
| `ok, err, timeout, eof = sock:bio_fill( [sec] )` | Reads ciphertext from the socket into the memory BIO, waiting for it within `sec` seconds or the receive deadline. |
