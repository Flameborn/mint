#include "CLuaInterrupt.h"
#include <CLuaJIT/lauxlib.h>

static void stop(lua_State *L, lua_Debug *ar) {
    (void)ar;
    luaL_error(L, "stopped");
}

void mint_lua_interrupt(lua_State *L) {
    lua_sethook(L, stop, LUA_MASKCALL | LUA_MASKRET | LUA_MASKCOUNT, 1);
}
