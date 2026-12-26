#pragma once
#include <CLuaJIT/lua.h>

/// Makes the Lua code that runs in the state fail with "stopped", at its next instruction and at
/// every one after that. May be called from another thread, as lua.c does from a signal handler.
void mint_lua_interrupt(lua_State *L);
