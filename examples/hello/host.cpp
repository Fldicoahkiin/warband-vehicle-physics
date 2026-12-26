// 不开游戏就能检查转发 DLL：像 WSE2 那样加载 Lua DLL，建状态、开标准库、执行一段脚本。
// host.exe <Lua DLL> <脚本文本>，脚本返回 true 时退出码为 0。
#include <windows.h>

#include <cstdio>

struct lua_State;

int main(int argc, char** argv) {
    if (argc < 3) return std::printf("host.exe <lua dll> <script>\n"), 2;
    const HMODULE dll = LoadLibraryA(argv[1]);
    if (!dll) return std::printf("LoadLibrary failed: %lu\n", GetLastError()), 2;
    const auto newstate = reinterpret_cast<lua_State*(__cdecl*)()>(reinterpret_cast<void*>(GetProcAddress(dll, "luaL_newstate")));
    const auto openlibs = reinterpret_cast<void(__cdecl*)(lua_State*)>(reinterpret_cast<void*>(GetProcAddress(dll, "luaL_openlibs")));
    const auto loadstring = reinterpret_cast<int(__cdecl*)(lua_State*, const char*)>(reinterpret_cast<void*>(GetProcAddress(dll, "luaL_loadstring")));
    const auto pcall = reinterpret_cast<int(__cdecl*)(lua_State*, int, int, int)>(reinterpret_cast<void*>(GetProcAddress(dll, "lua_pcall")));
    const auto toboolean = reinterpret_cast<int(__cdecl*)(lua_State*, int)>(reinterpret_cast<void*>(GetProcAddress(dll, "lua_toboolean")));
    if (!newstate || !openlibs || !loadstring || !pcall || !toboolean) return std::printf("not a Lua 5.1 DLL\n"), 2;
    lua_State* L = newstate();
    openlibs(L);
    const bool ok = loadstring(L, argv[2]) == 0 && pcall(L, 0, 1, 0) == 0 && toboolean(L, -1);
    std::printf(ok ? "ok\n" : "failed\n");
    return ok ? 0 : 1;
}
