/**
 *  Copyright (C) 2014 Masatoshi Teruya
 *
 *  Permission is hereby granted, free of charge, to any person obtaining a copy
 *  of this software and associated documentation files (the "Software"), to
 *  deal in the Software without restriction, including without limitation the
 *  rights to use, copy, modify, merge, publish, distribute, sublicense, and/or
 *  sell copies of the Software, and to permit persons to whom the Software is
 *  furnished to do so, subject to the following conditions:
 *
 *  The above copyright notice and this permission notice shall be included in
 *  all copies or substantial portions of the Software.
 *
 *  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 *  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
 *  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
 *  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
 *  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
 *  FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS
 *  IN THE SOFTWARE.
 *
 *  net_socket.h
 *  lua-net
 *
 *  Created by Masatoshi Fukunaga on 14/03/29.
 */

#ifndef net_socket_h
#define net_socket_h

#define _GNU_SOURCE

// Expose RFC 3542 IPv6 advanced sockets API (IPV6_PKTINFO, IPV6_HOPLIMIT,
// IPV6_TCLASS, IPV6_HOPOPTS, IPV6_DSTOPTS, IPV6_RTHDR, ...) on macOS.  On
// Linux these constants are available by default via _GNU_SOURCE + the
// standard headers.
#if defined(__APPLE__) && !defined(__APPLE_USE_RFC_3542)
# define __APPLE_USE_RFC_3542
#endif

// project
#include "config.h"
// depend
#include "lauxhlib.h"
#include "lua_errno.h"
// lua
#include <lauxlib.h>
// system
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <limits.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/types.h>
#include <sys/uio.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>
// use net.addrinfo module for addrinfo userdata (metatable + net_addrinfo_t)
#include "addrinfo.h"

#define NET_SOCKET_MT "net.socket"

#if defined(__linux__)
# include <linux/if.h>
# include <linux/if_packet.h>
#else
# include <net/if_dl.h>
#endif

typedef struct {
    int fd;
    int family;
    int socktype;
    int protocol;
    // A Lua thread whose stack holds a LIFO of gc-callback closures added
    // via addgcfn().  The thread is allocated at socket construction time
    // and anchored to the socket userdata itself as its user value (fenv
    // on Lua 5.1) instead of the global registry, so a callback that
    // references the socket only forms a cycle through the userdata and
    // the collector can reclaim it.  After the socket is closed and the
    // thread is released, gc_thread is NULL.
    lua_State *gc_thread;
} net_socket_t;

LUALIB_API int luaopen_net_socket(lua_State *L);

// cmsg helpers (implemented in src/cmsghdr.c)

// Return the header-inclusive length bounded by the received control buffer,
// or zero if the header is incomplete or declares less than its own size.
size_t net_cmsg_length(const struct msghdr *msg, const struct cmsghdr *cmh);

/**
 * @brief Build a struct cmsghdr[] control buffer from a Lua table of cmsg
 * descriptors and push it onto the Lua stack as a single string.
 *
 * The table at Lua stack index `idx` is expected to be an array of tables of
 * the form `{ level = <string>, type = <string>, data =
 * <integer|string|integer[]> }`.
 *
 * `level` and `type` are short lowercase names (e.g. `"socket"` /
 * `"rights"`) that are mapped to their POSIX integer constants.  The
 * `data` field is interpreted according to the (level, type) pair:
 *
 *   - `("socket", "rights")` -> integer fd or table of fds (SCM_RIGHTS)
 *   - otherwise               -> raw string bytes copied into the cmsg
 *
 * Each cmsg entry is serialized into an exact CMSG_SPACE-sized Lua string,
 * and the strings are concatenated (via `lua_concat`) into a single string.
 * sendmsg passes the bytes of that string directly as `msg_control` /
 * `msg_controllen`, so the string must stay on the Lua stack (rooted) until
 * sendmsg(2) returns; it is released with the rest of the C function's stack.
 *
 * @param L   Lua state.
 * @param idx Absolute Lua stack index of the cmsg table.
 * @return 1 if a control-buffer string was pushed onto L (obtain the
 *         pointer/length via `lua_tolstring(L, -1, &len)`), or 0 if the input
 *         table is empty (nothing pushed).  On invalid input this function
 *         raises via `luaL_error` and does not return.
 */
int net_cmsg_build_buffer(lua_State *L, int idx);

/**
 * @brief Convert the ancillary data recorded in a struct msghdr into a Lua
 * table array, and push it onto the Lua stack.
 *
 * Each cmsg is pushed as a table `{ level = <string|int>, type =
 * <string|int>, data = <special> }`.  When the (level, type) pair is
 * known, `level` and `type` use short lowercase names; otherwise the raw
 * integer values are used.  The `data` field is special-cased as follows:
 *
 *   - `SCM_RIGHTS`   -> net.scm_rights userdata owning the received fds
 *   - `SCM_TIMESTAMP`-> table `{ sec = <integer>, usec = <integer> }`, or
 *                       nil when the payload is shorter than struct timeval
 *   - otherwise      -> string (raw payload)
 *
 * `msg->msg_control` / `msg_controllen` must describe the control buffer
 * that recvmsg(2) filled.  Headers are read only within that buffer; parsing
 * stops at the first header that is incomplete or declares less than its own
 * size, so the pushed array may be empty.
 * If the msghdr contains no ancillary data, this function pushes nothing
 * and returns 0.
 * The supplied queue must already own every received SCM_RIGHTS descriptor.
 * It is partitioned into per-message queues while preserving ownership.
 *
 * @param L   Lua state.
 * @param msg Populated msghdr from a successful recvmsg(2) call.
 * @param rightsidx Absolute Lua stack index of the owning SCM_RIGHTS queue.
 * @return 1 if a table was pushed, 0 otherwise.
 */
int net_cmsg_push_table(lua_State *L, const struct msghdr *msg, int rightsidx);

// gc-callback thread helpers (implemented in src/gcthread.c)

/**
 * @brief Register a new gc callback.  Reads (errfn, fn, args...) from L
 * starting at stack index `argidx` and pushes a "net.socket.gcfn: %p" handle
 * string onto L.  The socket userdata must be at stack index 1.  At most 252
 * extra arguments are accepted (a C closure holds 255 upvalues, three of
 * which are used internally) and at most 1024 callbacks can be registered
 * at a time; more, or an errfn / fn of the wrong type, raise a Lua error.  The handle is valid only while the registration exists
 * and its value may be reused afterwards (see doc/socket.md).
 *
 * The socket's gc thread must already exist (it is allocated at
 * construction time).  If the socket has been closed and the thread
 * released, this function pushes nil + an EBADF error and returns 2.
 * If L is that same active thread, it pushes nil + EBUSY and returns 2
 * without registering a callback.
 *
 * @param L      Lua state.
 * @param s      The socket userdata whose gc_thread is used to store the
 *               registered callback.
 * @param argidx Absolute stack index of the errfn argument.
 * @return Number of values pushed onto L (1 for the handle on success,
 *         2 for nil + error on EBADF or EBUSY).
 */
int net_gcthread_add(lua_State *L, net_socket_t *s, int argidx);

/**
 * @brief Remove a previously registered gc callback identified by its handle
 * string.  The socket userdata must be at stack index 1.  The checks run in
 * this order: a closed socket (gc thread already released) pushes false
 * without inspecting the handle; if L is the socket's active gc thread, pushes
 * false + EBUSY without removing any callback; a handle string that does not
 * match the expected format raises via luaL_argerror.  Otherwise pushes true
 * when a registration matching the handle was removed, or false when none
 * matches.
 *
 * @param L          Lua state.
 * @param s          The socket userdata whose gc_thread is searched.
 * @param handle_idx Absolute stack index of the handle string.
 * @return Number of values pushed onto L (1 for the boolean, or
 *         2 for false + error on EBUSY).
 */
int net_gcthread_del(lua_State *L, net_socket_t *s, int handle_idx);

/**
 * @brief Invoke every gc callback registered against the socket's gc
 * thread in LIFO order and release the thread.
 *
 * Errors raised by the registered callbacks are caught and either
 * logged to stderr (in builds that define NET_GCTHREAD_OUTPUT_STDERR,
 * i.e. coverage and non-release builds) or silently discarded (release
 * builds).  This function does not raise Lua errors, which makes it
 * safe to call from close/gc paths where allocating new Lua objects
 * would crash LuaJIT during lua_close finalization.
 *
 * @param L Lua state.  The socket userdata must be at stack index 1; on
 *          success the stack is left with only that userdata.
 * @param s The socket userdata whose gc thread is drained and released.
 * @return 0 on success, -1 if the gc thread was already released.
 */
int net_gcthread_close(lua_State *L, net_socket_t *s);

/**
 * @brief Push the logical user value associated with a userdata.
 *
 * @param L   Lua state.
 * @param idx Positive, negative or pseudo-index referring to the userdata.
 * @pre The userdata has been initialized with net_setuservalue().
 * @note Pushes one value, which may be nil. Does not allocate Lua objects.
 */
static inline void net_getuservalue(lua_State *L, int idx)
{
#if LUA_VERSION_NUM >= 502
    lua_getuservalue(L, idx);
#else
    lua_getfenv(L, idx);
#endif
    lua_rawgeti(L, -1, 1);
    lua_remove(L, -2);
}

/**
 * @brief Set a userdata's logical user value from the top of the stack.
 *
 * Store the value in the first slot of a new wrapper table, using the
 * userdata environment on Lua 5.1 and the uservalue on Lua 5.2 and later.
 * This also initializes userdata that has no value set by these helpers.
 *
 * @param L   Lua state.
 * @param idx Positive, negative or pseudo-index referring to the userdata.
 * @pre The stack contains the value to set; any Lua value is accepted.
 * @pre On Lua 5.4 and later the userdata has at least one user value slot,
 *      as created by lua_newuserdata(); otherwise the value is not stored.
 * @note Pops the value. Allocates a Lua table and may trigger GC.
 */
static inline void net_setuservalue(lua_State *L, int idx)
{
    if (idx < 0 && idx > LUA_REGISTRYINDEX) {
        idx = lua_gettop(L) + idx + 1;
    }
    lua_createtable(L, 1, 0);
    lua_pushvalue(L, -2);
    lua_rawseti(L, -2, 1);
#if LUA_VERSION_NUM >= 502
    lua_setuservalue(L, idx);
#else
    lua_setfenv(L, idx);
#endif
    lua_pop(L, 1);
}

/**
 * @brief Remove a userdata's logical user value, leaving its wrapper table.
 *
 * @param L   Lua state.
 * @param idx Positive, negative or pseudo-index referring to the userdata.
 * @pre The userdata has been initialized with net_setuservalue().
 * @note Leaves the stack height unchanged and does not allocate Lua objects.
 *       Subsequent get operations push nil until another value is set.
 */
static inline void net_deluservalue(lua_State *L, int idx)
{
#if LUA_VERSION_NUM >= 502
    lua_getuservalue(L, idx);
#else
    lua_getfenv(L, idx);
#endif
    lua_pushnil(L);
    lua_rawseti(L, -2, 1);
    lua_pop(L, 1);
}

/**
 * @brief Push a userdata's logical user value and remove its association.
 *
 * Push the value before deleting it so that the stack retains a strong
 * reference after removal. The empty wrapper table remains on the userdata.
 *
 * @param L   Lua state.
 * @param idx Positive, negative or pseudo-index referring to the userdata.
 * @pre The userdata has been initialized with net_setuservalue().
 * @note Pushes one value, which may be nil. Does not allocate Lua objects.
 */
static inline void net_getdeluservalue(lua_State *L, int idx)
{
    if (idx < 0 && idx > LUA_REGISTRYINDEX) {
        idx = lua_gettop(L) + idx + 1;
    }
    net_getuservalue(L, idx);
    net_deluservalue(L, idx);
}

/**
 * @brief Allocate a socket userdata, set its metatable, and bind a fresh gc
 * thread to it as its user value (fenv on Lua 5.1).
 *
 * Complete constructor front-half shared by every socket creation path.
 * `init` supplies family / socktype / protocol; fd is always forced to -1
 * and the gc thread is allocated here.
 *
 * @param L    Lua state.
 * @param init Field initializer for the new socket.
 * @return Pointer to the initialized socket userdata.  The userdata itself
 *         is left on the top of the stack.
 */
static inline net_socket_t *net_socket_new(lua_State *L, net_socket_t init)
{
    net_socket_t *s = lua_newuserdata(L, sizeof(net_socket_t));

    *s    = init;
    s->fd = -1;

    s->gc_thread = lua_newthread(L);
    net_setuservalue(L, -2);

    luaL_getmetatable(L, NET_SOCKET_MT);
    lua_setmetatable(L, -2);
    return s;
}

// Largest value representable in off_t; sendfile offsets beyond it have no
// valid file position to address.
#define NET_OFF_MAX ((UINTMAX_C(1) << (sizeof(off_t) * CHAR_BIT - 1)) - 1)

// Validate the fd (index 2), size (index 3) and offset (index 4) arguments
// shared by the plain socket and TLS sendfile methods, so both accept and
// reject exactly the same values.  Index 2 accepts an integer fd or a
// FILE*; the integer form is range-checked before the cast to int because
// narrowing an out-of-range lua_Integer would wrap onto an unrelated
// descriptor number.  Casting a negative lua_Integer straight to size_t
// turns -1 into SIZE_MAX, and an offset beyond NET_OFF_MAX would silently
// truncate when narrowed to off_t, so the checks live on the signed source
// values before the casts.  On success writes fd/size/offset to *out_fd /
// *out_len / *out_off and returns 0.  On failure pushes (nil, EINVAL error)
// and returns the Lua-side return count so the caller can propagate it
// verbatim.
static inline int net_check_sendfile_args(lua_State *L, int *out_fd,
                                          size_t *out_len, off_t *out_off)
{
    lua_Integer fd   = 0;
    lua_Integer size = lauxh_checkinteger(L, 3);
    lua_Integer off  = lauxh_optinteger(L, 4, 0);

    if (lauxh_isinteger(L, 2)) {
        fd = lua_tointeger(L, 2);
    } else {
        fd = fileno(lauxh_checkfile(L, 2));
    }

    if (fd < 0 || fd > INT_MAX || size <= 0 || (uintmax_t)size > SIZE_MAX ||
        off < 0 || (uintmax_t)off > NET_OFF_MAX) {
        lua_pushnil(L);
        errno = EINVAL;
        lua_errno_new(L, errno, "sendfile");
        return 2;
    }
    *out_fd  = (int)fd;
    *out_len = (size_t)size;
    *out_off = (off_t)off;
    return 0;
}

#endif // net_socket_h
