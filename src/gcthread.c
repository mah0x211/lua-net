/**
 *  Copyright (C) 2026 Masatoshi Fukunaga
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
 */

// project
#include "net_socket.h"
#include "pcall.h"

// String prefix used for handle values returned by net_gcthread_add.  The
// full handle looks like "net.socket.gcfn: 0x7fa1b2c3d4e0".
#define GCFN_HANDLE_PREFIX     "net.socket.gcfn: "
#define GCFN_HANDLE_PREFIX_LEN (sizeof(GCFN_HANDLE_PREFIX) - 1)

// C closures allow 255 upvalues; nargs, errfn and fn occupy three slots.
#define GCFN_MAX_ARGS (255 - 3)

// Registered callbacks are stored on the gc thread stack and run on that
// same stack, so each pending callback leaves less room for running the
// others.  The limit keeps the stack far below the smallest runtime limit
// (about 8000 slots on Lua 5.1 and LuaJIT) and leaves the rest for running
// the callbacks.
#define GCFN_MAX_CALLBACKS 1024

// When to report gc callback errors to stderr instead of silently
// discarding them.
//
// gcfn_closure() itself always propagates a failing callback via
// lua_error(), which net_gcthread_close() catches through its own
// pcall.  What happens after the catch is selected by this compile-time
// switch:
//
//   - Builds that define NET_GCTHREAD_OUTPUT_STDERR — coverage
//     measurement (NET_COVERAGE) and non-release builds (!NDEBUG) —
//     write the captured error message to stderr so the otherwise
//     swallowed failures stay visible while developing and on CI.
//   - Release builds leave it undefined and silently discard the
//     message.
//
// The reason for stderr (or silence) instead of a Lua error: LuaJIT's
// lua_close() finalization phase forbids allocating new Lua objects,
// and lua_error() / lua_error_format() allocate an error object and can
// therefore crash LuaJIT when driven during the close/gc path.
// Funnelling the diagnostic through stderr (or discarding it entirely)
// avoids constructing another Lua error object while reporting a failure.
#if defined(NET_COVERAGE) || !defined(NDEBUG)
# define NET_GCTHREAD_OUTPUT_STDERR 1
#endif

// C closure invoked when a socket is closed / garbage-collected.  It calls
// the user-registered gc callback with the recorded arguments; if the
// callback fails, the user-supplied errfn (if any) is used as pcall's error
// handler so it can transform the error before it is captured on the Lua
// stack.  Regardless of whether errfn transformed the error successfully,
// the failure is re-raised via lua_error() so that net_gcthread_close() can
// decide what to do with the accumulated diagnostic.
//
// Upvalues layout:
//   1 = nargs   : integer (number of extra arguments)
//   2 = errfn   : function or nil
//   3 = fn      : function (the gc callback itself)
//   4..3+nargs  : the extra arguments
static int gcfn_closure(lua_State *L)
{
    int nargs     = (int)lua_tointeger(L, lua_upvalueindex(1));
    int has_errfn = !lua_isnil(L, lua_upvalueindex(2));
    int errfunc   = 0;

    // this closure runs on the gc thread via pcall, which guarantees only
    // LUA_MINSTACK slots; the argument copies can exceed that, so grow the
    // stack explicitly.  The raised error is caught by the pcall in
    // net_gcthread_close().
    luaL_checkstack(L, nargs + 2, "too many gc callback arguments");
    if (has_errfn) {
        lua_pushvalue(L, lua_upvalueindex(2));
        errfunc = lua_gettop(L);
    }
    lua_pushvalue(L, lua_upvalueindex(3));
    for (int i = 0; i < nargs; i++) {
        lua_pushvalue(L, lua_upvalueindex(4 + i));
    }
    if (lua_pcall(L, nargs, 0, errfunc) != 0) {
        // Propagate the error to the caller (net_gcthread_close) so that it
        // can decide what to do with it (log to stderr or discard).  We do
        // not write to stderr here; that responsibility belongs to the
        // enclosing net_gcthread_close so that libraries embedding this code
        // can control that behaviour with a single knob.
        return lua_error(L);
    }
    if (has_errfn) {
        lua_pop(L, 1); // remove errfunc slot
    }
    return 0;
}

#if LUA_VERSION_NUM == 501
static int reserve_gc_stack_lua(lua_State *L)
{
    luaL_checkstack(L, 4, "too many gc callbacks");
    return 0;
}
#endif

int net_gcthread_add(lua_State *L, net_socket_t *s, int argidx)
{
    int top              = lua_gettop(L);
    int nargs            = top - (argidx + 1);
    lua_State *gc_thread = s->gc_thread;

    if (!gc_thread) {
        // socket has already been closed and its gc thread released, or
        // the socket has been marked as garbage-collected
        lua_pushnil(L);
        lua_errno_new(L, EBADF, "addgcfn");
        return 2;
    }
    if (L == gc_thread) {
        // Registration requires a separate destination stack.
        lua_pushnil(L);
        lua_errno_new(L, EBUSY, "addgcfn");
        return 2;
    }

    // Keep the thread alive even if a finalizer closes the socket.
    net_getuservalue(L, 1);

    // arg argidx     : errfn (function or nil)
    // arg argidx + 1 : fn    (function)
    // args argidx+2+ : extra arguments to pass to fn
    if (!lua_isnoneornil(L, argidx)) {
        luaL_checktype(L, argidx, LUA_TFUNCTION);
    }
    luaL_checktype(L, argidx + 1, LUA_TFUNCTION);
    if (nargs > GCFN_MAX_ARGS) {
        return luaL_error(L, "too many arguments to addgcfn (maximum is %d)",
                          GCFN_MAX_ARGS);
    }
    if (lua_gettop(gc_thread) >= GCFN_MAX_CALLBACKS) {
        return luaL_error(L,
                          "too many gc callbacks registered with addgcfn "
                          "(maximum is %d)",
                          GCFN_MAX_CALLBACKS);
    }

    // Build the closure on the running state so allocation failures are
    // caught by the caller. Upvalues are in the order the closure expects:
    //   [1] nargs, [2] errfn (or nil), [3] fn, [4..3+nargs] extra args
    luaL_checkstack(L, nargs + 4, "too many arguments to addgcfn");

#if LUA_VERSION_NUM == 501
    // Lua 5.1's lua_checkstack can throw on allocation failure. Grow the
    // gc thread in its own protected call, including the call setup.
    if (net_pcall(gc_thread, reserve_gc_stack_lua, NULL) != LUA_OK) {
        lua_xmove(gc_thread, L, 1);
        lua_pushfstring(L, "%s:%d: %s: %s", __FILE__, __LINE__, __func__,
                        lua_tostring(L, -1));
        return lua_error(L);
    }
    // The protected call reserved physical space. Update the original
    // frame's limit without allocating, leaving three slots for the next
    // protected call after registering one closure.
    if (!lua_checkstack(gc_thread, 4)) {
#else
    if (!lua_checkstack(gc_thread, 1)) {
#endif
        // the callback limit keeps the stack within the runtime limit, so
        // only a failed allocation gets here
        lua_pushliteral(L, "not enough memory");
        return lua_error(L);
    }

    lua_pushinteger(L, nargs);
    if (lua_isnoneornil(L, argidx)) {
        lua_pushnil(L);
    } else {
        lua_pushvalue(L, argidx);
    }
    lua_pushvalue(L, argidx + 1);
    for (int i = argidx + 2; i <= top; i++) {
        lua_pushvalue(L, i);
    }
    // Wrap them into a C closure that lives on the thread's stack until it
    // is popped by net_gcthread_del or invoked during close/gc.
    lua_pushcclosure(L, gcfn_closure, 1 + 1 + 1 + nargs);

    // The handle is a hex-formatted pointer to the closure so that
    // net_gcthread_del can locate the exact slot on the thread stack.  Lua
    // uses a non-moving GC, so this pointer stays valid for the lifetime of
    // the closure.
    lua_pushfstring(L, GCFN_HANDLE_PREFIX "%p", lua_topointer(L, -1));
    // Register only after the handle is complete; failures must not leave
    // a callback on the gc thread without a handle for removing it.
    lua_insert(L, -2);
    if (s->gc_thread != gc_thread) {
        lua_pushnil(L);
        lua_errno_new(L, EBADF, "addgcfn");
        return 2;
    }
    lua_xmove(L, gc_thread, 1);
    return 1;
}

int net_gcthread_del(lua_State *L, net_socket_t *s, int handle_idx)
{
    size_t handle_len    = 0;
    const char *handle   = luaL_checklstring(L, handle_idx, &handle_len);
    void *ptr            = NULL;
    lua_State *gc_thread = s->gc_thread;

    if (gc_thread == NULL) {
        // socket has already been closed and its gc thread released; no
        // registered callback remains that could match the handle.
        lua_pushboolean(L, 0);
        return 1;
    }
    if (L == gc_thread) {
        // The active C frame cannot see the pending callback stack.
        lua_pushboolean(L, 0);
        lua_errno_new(L, EBUSY, "delgcfn");
        return 2;
    }

    // Keep the same thread reference throughout the operation.
    net_getuservalue(L, 1);

    // The handle is expected to be a string of the form "net.socket.gcfn:
    // 0x7fa1b2c3d4e0".  The prefix is used to identify the handle type, and the
    // hex-formatted pointer is used to locate the closure on the thread stack.
    if (handle_len < GCFN_HANDLE_PREFIX_LEN ||
        strncmp(handle, GCFN_HANDLE_PREFIX, GCFN_HANDLE_PREFIX_LEN) != 0) {
        return luaL_argerror(
            L, handle_idx,
            "not a net.socket.gcfn handle (expected 'net.socket.gcfn: 0x...')");
    } else if (sscanf(handle + GCFN_HANDLE_PREFIX_LEN, "%p", &ptr) != 1 ||
               ptr == NULL) {
        return luaL_argerror(L, handle_idx, "invalid net.socket.gcfn handle");
    }

    for (int i = 1, top = lua_gettop(gc_thread); i <= top; i++) {
        if (lua_topointer(gc_thread, i) == ptr) {
            if (s->gc_thread != gc_thread) {
                lua_pushboolean(L, 0);
                return 1;
            }
            // Remove the closure in place.  lua_remove() shifts the upper
            // elements down within the existing stack, so unlike the
            // pushvalue+replace dance it never needs a spare slot above
            // the stack high-water mark.
            lua_remove(gc_thread, i);
            lua_pushboolean(L, 1);
            return 1;
        }
    }

    // handle was well-formed but not found on the thread stack
    lua_pushboolean(L, 0);
    return 1;
}

int net_gcthread_close(lua_State *L, net_socket_t *s)
{
    lua_State *gc_thread = s->gc_thread;

    if (gc_thread == NULL) {
        return -1;
    }

    // L must have the socket userdata at index 1; this function leaves it as
    // the only stack value on success.
    // Place the gc thread onto the current Lua stack to prevent it from being
    // garbage collected while we are still using it.
    // detach the thread from the socket userdata and drop the pointer so
    // that subsequent close/gc paths are no-ops.  The socket userdata is
    // at stack index 1 at every call site (checkudata / settop(L, 1)).
    net_getdeluservalue(L, 1);
    s->gc_thread = NULL;

    // invoke gc callbacks in LIFO order.  Each closure sits on the top of
    // the thread stack; pcall pops it and executes it.  Clearing gc_thread
    // makes re-entrant addgcfn / delgcfn / close attempts fail or no-op
    // while the callbacks run.
    while (lua_gettop(gc_thread) > 0) {
        if (lua_pcall(gc_thread, 0, 0, 0) != 0) {
#ifdef NET_GCTHREAD_OUTPUT_STDERR
            // Diagnostic build: report to stderr; raising here would
            // allocate new Lua objects and can crash LuaJIT during
            // lua_close finalization.  the error value may be a
            // non-string. In particular, converting a numeric error with
            // lua_tostring() could allocate on this non-running thread.
            const char *err = lua_type(gc_thread, -1) == LUA_TSTRING ?
                                  lua_tostring(gc_thread, -1) :
                                  NULL;
            fprintf(stderr, "net.socket: gc callback error: %s\n",
                    err ? err : "(non-string error value)");
#endif
            lua_pop(gc_thread, 1);
        }
    }

    // restore the Lua stack to only contain the socket userdata at index 1
    lua_settop(L, 1);
    return 0;
}
