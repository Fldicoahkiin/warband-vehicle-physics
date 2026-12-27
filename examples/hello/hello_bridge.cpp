// 最小的 WSE2 扩展：一个代理 DLL，给 Lua 增加模块 hello，里面只有一个函数 add(a, b)。
//
// 编译成 lua5164.dll（64 位）或 lua51.dll（32 位），放进游戏目录，原版 DLL 改名为
// lua5164_wse2.dll 或 lua51_wse2.dll。完整的写法见 bridge/lua_bridge.cpp。
#include <windows.h>

// 转发表用到的两个名字：原版 DLL 的模块名，和替换 luaL_openlibs 的函数的链接名。
#if defined(_M_X64)
#define LUA_ORIGINAL "lua5164_wse2"
#define BRIDGE_OPENLIBS "bridge_openlibs"
#else
#define LUA_ORIGINAL "lua51_wse2"
#define BRIDGE_OPENLIBS "_bridge_openlibs"
#endif
#include "../../bridge/lua_forwards.h"

struct lua_State;
using lua_CFunction = int(__cdecl*)(lua_State*);
constexpr int kGlobalsIndex = -10002;  // Lua 5.1 的 LUA_GLOBALSINDEX

// 只取用得到的 Lua C API，从原版 DLL 里拿。
struct {
    void(__cdecl* luaL_openlibs)(lua_State*);
    void(__cdecl* lua_getfield)(lua_State*, int, const char*);
    void(__cdecl* lua_setfield)(lua_State*, int, const char*);
    void(__cdecl* lua_settop)(lua_State*, int);
    int(__cdecl* lua_gettop)(lua_State*);
    double(__cdecl* lua_tonumber)(lua_State*, int);
    void(__cdecl* lua_pushnumber)(lua_State*, double);
    void(__cdecl* lua_createtable)(lua_State*, int, int);
    void(__cdecl* lua_pushcclosure)(lua_State*, lua_CFunction, int);
} lua;

static bool resolve_lua() {
    if (lua.luaL_openlibs) return true;
    // 原版 DLL 已经因为转发表而被系统加载，这里只是取得它的句柄。
    const HMODULE original = GetModuleHandleA(LUA_ORIGINAL ".dll");
    if (!original) return false;
    auto api = lua;
#define GET(name) (api.name = reinterpret_cast<decltype(api.name)>(reinterpret_cast<void*>(GetProcAddress(original, #name))))
    const bool ok = GET(luaL_openlibs) && GET(lua_getfield) && GET(lua_setfield) && GET(lua_settop) && GET(lua_gettop) &&
                    GET(lua_tonumber) && GET(lua_pushnumber) && GET(lua_createtable) && GET(lua_pushcclosure);
#undef GET
    if (ok) lua = api;
    return ok;
}

// ---- 换成你自己的函数。需要另一个 DLL 时，在 open_hello 里 LoadLibrary。----

static int __cdecl add(lua_State* L) {
    lua.lua_pushnumber(L, lua.lua_tonumber(L, 1) + lua.lua_tonumber(L, 2));
    return 1;  // 返回值个数
}

// require("hello") 第一次执行时调用，返回模块表。
static int __cdecl open_hello(lua_State* L) {
    lua.lua_createtable(L, 0, 1);
    lua.lua_pushcclosure(L, add, 0);
    lua.lua_setfield(L, -2, "add");
    return 1;
}

// 转发表把 luaL_openlibs 指到这里，其余导出直接指向原版 DLL。
extern "C" void __cdecl bridge_openlibs(lua_State* L) {
    if (!resolve_lua()) return;
    lua.luaL_openlibs(L);
    const int top = lua.lua_gettop(L);
    lua.lua_getfield(L, kGlobalsIndex, "package");
    lua.lua_getfield(L, -1, "preload");
    lua.lua_pushcclosure(L, open_hello, 0);
    lua.lua_setfield(L, -2, "hello");
    lua.lua_settop(L, top);
}
