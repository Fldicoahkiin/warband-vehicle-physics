// WSE2 的 Lua 沙箱禁用了 ffi、package.loadlib 与 C 模块加载器，脚本没有任何加载 DLL 的途径。
// 本文件生成与 WSE2 的 Lua DLL 同名的文件（x86 为 lua51.dll，x64 为 lua5164.dll）：
// 全部导出转发给原版 DLL（改名加 _wse2 后缀），只在
// luaL_openlibs 之后把固定的一个模块登记为 package.preload.vphys。沙箱的其余限制不变，
// 脚本仍然不能加载任意 DLL。
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>

#include <cstdint>
#include <limits>
#include <new>
#include <string>
#include <vector>

#if defined(_M_X64)
#define LUA_ORIGINAL "lua5164_wse2"
#define BRIDGE_OPENLIBS "bridge_openlibs"
#define VPHYS_ARCH "x64"
#define VPHYS_BITS "64"
#else
#define LUA_ORIGINAL "lua51_wse2"
#define BRIDGE_OPENLIBS "_bridge_openlibs"  // x86 的 __cdecl 链接名带前导下划线
#define VPHYS_ARCH "x86"
#define VPHYS_BITS "32"
#endif
#define WIDE2(x) L##x
#define WIDE(x) WIDE2(x)
#include "lua_forwards.h"
#include "vphys.h"

namespace {

struct lua_State;
using lua_CFunction = int(__cdecl*)(lua_State*);

constexpr int kGlobalsIndex = -10002;  // Lua 5.1 的 LUA_GLOBALSINDEX
constexpr int kTypeNumber = 3;
constexpr int kTypeTable = 5;

struct LuaApi {
    void(__cdecl* luaL_openlibs)(lua_State*);
    void(__cdecl* lua_getfield)(lua_State*, int, const char*);
    void(__cdecl* lua_setfield)(lua_State*, int, const char*);
    void(__cdecl* lua_settop)(lua_State*, int);
    int(__cdecl* lua_gettop)(lua_State*);
    int(__cdecl* lua_type)(lua_State*, int);
    int(__cdecl* lua_toboolean)(lua_State*, int);
    double(__cdecl* lua_tonumber)(lua_State*, int);
    const char*(__cdecl* lua_tolstring)(lua_State*, int, size_t*);
    void(__cdecl* lua_rawgeti)(lua_State*, int, int);
    size_t(__cdecl* lua_objlen)(lua_State*, int);
    void(__cdecl* lua_createtable)(lua_State*, int, int);
    void(__cdecl* lua_pushnumber)(lua_State*, double);
    void(__cdecl* lua_pushboolean)(lua_State*, int);
    void(__cdecl* lua_pushstring)(lua_State*, const char*);
    void(__cdecl* lua_pushnil)(lua_State*);
    void(__cdecl* lua_pushcclosure)(lua_State*, lua_CFunction, int);
};

#define VPHYS_FUNCTIONS(X)                                                                                  \
    X(vp_api_version) X(vp_pointer_bits) X(vp_ping) X(vp_build_info) X(vp_strerror) X(vp_last_error)        \
    X(vp_config_default) X(vp_config_load) X(vp_vehicle_desc_default) X(vp_vehicle_desc_load) X(vp_init)    \
    X(vp_shutdown) X(vp_terrain_set) X(vp_terrain_enable) X(vp_static_box_add) X(vp_static_clear)           \
    X(vp_vehicle_add) X(vp_vehicle_remove) X(vp_vehicle_seed) X(vp_vehicle_control) X(vp_vehicle_state_get) \
    X(vp_focus_set) X(vp_step) X(vp_agents_test) X(vp_events_poll) X(vp_stats_get)

struct VphysApi {
#define X(name) decltype(&::name) name;
    VPHYS_FUNCTIONS(X)
#undef X
};

HMODULE g_self = nullptr;
LuaApi lua{};
VphysApi vp{};
std::string g_ini;         // vphys.ini 的 UTF-8 路径，与本 DLL 同目录
std::string g_load_error;  // 空表示 vphys DLL 已就绪
bool g_loaded = false;

std::wstring directory() {
    std::wstring path(32768, L'\0');
    path.resize(GetModuleFileNameW(g_self, &path[0], static_cast<DWORD>(path.size())));
    return path.substr(0, path.find_last_of(L'\\') + 1);
}

std::string utf8(const std::wstring& text) {
    const int n = WideCharToMultiByte(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
    std::string out(static_cast<size_t>(n), '\0');
    WideCharToMultiByte(CP_UTF8, 0, text.c_str(), static_cast<int>(text.size()), &out[0], n, nullptr, nullptr);
    return out;
}

template <typename Function>
bool resolve(HMODULE module, const char* name, Function& out) {
    out = reinterpret_cast<Function>(reinterpret_cast<void*>(GetProcAddress(module, name)));
    return out != nullptr;
}

bool resolve_lua() {
    if (lua.luaL_openlibs) return true;
    const HMODULE original = LoadLibraryW((directory() + WIDE(LUA_ORIGINAL) L".dll").c_str());
    if (!original) return false;
    LuaApi api{};
#define L(name) resolve(original, #name, api.name)
    const bool ok = L(lua_getfield) && L(lua_setfield) && L(lua_settop) && L(lua_gettop) && L(lua_type) &&
                    L(lua_toboolean) && L(lua_tonumber) && L(lua_tolstring) && L(lua_rawgeti) && L(lua_objlen) &&
                    L(lua_createtable) && L(lua_pushnumber) && L(lua_pushboolean) && L(lua_pushstring) &&
                    L(lua_pushnil) && L(lua_pushcclosure) && L(luaL_openlibs);
#undef L
    if (ok) lua = api;
    return ok;
}

// 把三类加载失败区分开：文件不存在、位数不符、缺依赖或符号。
void load_vphys() {
    if (g_loaded) return;
    g_loaded = true;
    const std::wstring folder = directory();
    const std::wstring path = folder + L"vphys_" WIDE(VPHYS_ARCH) L".dll";
    g_ini = utf8(folder + L"vphys.ini");
    if (GetFileAttributesW(path.c_str()) == INVALID_FILE_ATTRIBUTES) {
        g_load_error = "file not found: " + utf8(path);
        return;
    }
    const HMODULE module = LoadLibraryExW(path.c_str(), nullptr, LOAD_WITH_ALTERED_SEARCH_PATH);
    if (!module) {
        const DWORD code = GetLastError();
        g_load_error = utf8(path) + ": ";
        if (code == ERROR_BAD_EXE_FORMAT) g_load_error += "not a " VPHYS_BITS "-bit DLL (error 193)";
        else if (code == ERROR_MOD_NOT_FOUND) g_load_error += "a dependency is missing (error 126)";
        else g_load_error += "LoadLibrary error " + std::to_string(code);
        return;
    }
#define X(name)                                                                          \
    if (!resolve(module, #name, vp.name)) {                                              \
        g_load_error = utf8(path) + ": export missing: " #name;                          \
        return;                                                                          \
    }
    VPHYS_FUNCTIONS(X)
#undef X
    if (vp.vp_api_version() >> 16 != VP_API_VERSION_MAJOR) {
        g_load_error = utf8(path) + ": API major version " + std::to_string(vp.vp_api_version() >> 16) + ", bridge needs " +
                       std::to_string(VP_API_VERSION_MAJOR);
    }
}

// ---- 参数与返回值。绑定函数不抛 Lua 错误：失败时返回 nil, code, message。----

float number(lua_State* L, int index, float fallback = 0) {
    return lua.lua_type(L, index) == kTypeNumber ? static_cast<float>(lua.lua_tonumber(L, index)) : fallback;
}

int32_t integer(lua_State* L, int index, int32_t fallback = 0) {
    if (lua.lua_type(L, index) != kTypeNumber) return fallback;
    const double v = lua.lua_tonumber(L, index);
    return v >= INT32_MIN && v <= INT32_MAX ? static_cast<int32_t>(v) : fallback;
}

vp_handle handle(lua_State* L, int index) {
    const double v = lua.lua_type(L, index) == kTypeNumber ? lua.lua_tonumber(L, index) : 0;
    return v > 0 && v <= UINT32_MAX ? static_cast<vp_handle>(v) : 0;
}

int failure(lua_State* L, int32_t code) {
    lua.lua_pushnil(L);
    lua.lua_pushnumber(L, code);
    lua.lua_pushstring(L, vp.vp_last_error());
    return 3;
}

int success(lua_State* L, int32_t code) {
    if (code < 0) return failure(L, code);
    lua.lua_pushnumber(L, code);
    return 1;
}

void push(lua_State* L, const float (&v)[3]) {
    for (float x : v) lua.lua_pushnumber(L, x);
}

// 从 index 起读 12 个数：位置、side、fwd、up。缺失的参数读成 NaN，由 DLL 拒绝。
vp_pose read_pose(lua_State* L, int index) {
    vp_pose pose{};
    float* const groups[] = {pose.pos, pose.side, pose.fwd, pose.up};
    for (float* group : groups)
        for (int i = 0; i < 3; ++i) group[i] = number(L, index++, std::numeric_limits<float>::quiet_NaN());
    return pose;
}

void set_number(lua_State* L, const char* key, double value) {
    lua.lua_pushnumber(L, value);
    lua.lua_setfield(L, -2, key);
}

// init(mission_mode, player_agent_no)
int __cdecl l_init(lua_State* L) {
    vp_config config{};
    vp.vp_config_default(&config);
    int32_t result = vp.vp_config_load(g_ini.c_str(), &config);
    if (result < 0) return failure(L, result);
    const vp_init_params params{sizeof(params), VP_API_VERSION, integer(L, 1, VP_MODE_UNKNOWN), integer(L, 2, -1)};
    result = vp.vp_init(&params, &config);
    return success(L, result);
}

int __cdecl l_shutdown(lua_State* L) { return success(L, vp.vp_shutdown()); }

// terrain(origin_x, origin_y, spacing, nx, ny, heights)
int __cdecl l_terrain(lua_State* L) {
    const vp_terrain_desc desc{sizeof(desc), {number(L, 1), number(L, 2)}, number(L, 3), integer(L, 4), integer(L, 5)};
    if (lua.lua_type(L, 6) != kTypeTable || desc.nx < 2 || desc.ny < 2 || desc.nx > 1024 || desc.ny > 1024)
        return failure(L, VP_E_INVALID_ARG);
    const size_t count = static_cast<size_t>(desc.nx) * static_cast<size_t>(desc.ny);
    if (lua.lua_objlen(L, 6) != count) return failure(L, VP_E_INVALID_ARG);
    float* heights = new (std::nothrow) float[count];
    if (!heights) return failure(L, VP_E_INTERNAL);
    for (size_t i = 0; i < count; ++i) {
        lua.lua_rawgeti(L, 6, static_cast<int>(i + 1));
        heights[i] = number(L, -1, std::numeric_limits<float>::quiet_NaN());
        lua.lua_settop(L, 6);
    }
    const int32_t result = vp.vp_terrain_set(&desc, heights, static_cast<uint32_t>(count));
    delete[] heights;
    return success(L, result);
}

int __cdecl l_terrain_enable(lua_State* L) { return success(L, vp.vp_terrain_enable(lua.lua_toboolean(L, 1))); }

// static_box(x, y, z, half_x, half_y, half_z)，轴对齐
int __cdecl l_static_box(lua_State* L) {
    const vp_pose center{{number(L, 1), number(L, 2), number(L, 3)}, {1, 0, 0}, {0, 1, 0}, {0, 0, 1}};
    const float half[3] = {number(L, 4), number(L, 5), number(L, 6)};
    return success(L, vp.vp_static_box_add(&center, half));
}

int __cdecl l_static_clear(lua_State* L) { return success(L, vp.vp_static_clear()); }

// add(type_name, pose x12) -> handle, heading
int __cdecl l_add(lua_State* L) {
    const char* name = lua.lua_tolstring(L, 1, nullptr);
    if (!name) return failure(L, VP_E_INVALID_ARG);
    vp_vehicle_desc desc{};
    vp.vp_vehicle_desc_default(&desc);
    int32_t result = vp.vp_vehicle_desc_load(g_ini.c_str(), name, &desc);
    if (result < 0) return failure(L, result);
    const vp_seed seed{sizeof(seed), VP_SEED_REGISTER, read_pose(L, 2), {0, 0, 0}, {0, 0, 0}};
    vp_handle h = 0;
    result = vp.vp_vehicle_add(&desc, &seed, &h);
    if (result < 0) return failure(L, result);
    lua.lua_pushnumber(L, h);
    lua.lua_pushnumber(L, desc.heading);
    return 2;
}

int __cdecl l_remove(lua_State* L) { return success(L, vp.vp_vehicle_remove(handle(L, 1))); }

// seed(handle, reason, pose x12 [, vx, vy, vz [, wx, wy, wz]])
int __cdecl l_seed(lua_State* L) {
    vp_seed seed{sizeof(seed), integer(L, 2), read_pose(L, 3), {0, 0, 0}, {0, 0, 0}};
    for (int i = 0; i < 3; ++i) {
        seed.linvel[i] = number(L, 15 + i);
        seed.angvel[i] = number(L, 18 + i);
    }
    return success(L, vp.vp_vehicle_seed(handle(L, 1), &seed));
}

// control(handle, throttle, steer, brake)
int __cdecl l_control(lua_State* L) {
    const vp_control control{sizeof(control), number(L, 2), number(L, 3), number(L, 4)};
    return success(L, vp.vp_vehicle_control(handle(L, 1), &control));
}

// state(handle) -> flags, pose x12, forward_speed, tilt_deg
int __cdecl l_state(lua_State* L) {
    vp_vehicle_state s{};
    s.struct_size = sizeof(s);
    const int32_t result = vp.vp_vehicle_state_get(handle(L, 1), &s);
    if (result < 0) return failure(L, result);
    lua.lua_pushnumber(L, s.flags);
    push(L, s.pose.pos);
    push(L, s.pose.side);
    push(L, s.pose.fwd);
    push(L, s.pose.up);
    lua.lua_pushnumber(L, s.forward_speed);
    lua.lua_pushnumber(L, s.tilt_deg);
    return 15;
}

int __cdecl l_focus(lua_State* L) {
    const float at[3] = {number(L, 1), number(L, 2), number(L, 3)};
    return success(L, vp.vp_focus_set(at));
}

int __cdecl l_step(lua_State* L) {
    return success(L, vp.vp_step(number(L, 1, std::numeric_limits<float>::quiet_NaN())));
}

// agents(handle, list, count)。list 是平铺的数，每个人马 10 个：id, x, y, z, fwd_x, fwd_y, 半宽, 半长, 半高, 质量
int __cdecl l_agents(lua_State* L) {
    constexpr int kFields = 10;
    const int32_t count = integer(L, 3);
    if (lua.lua_type(L, 2) != kTypeTable || count < 0 || lua.lua_objlen(L, 2) < static_cast<size_t>(count) * kFields)
        return failure(L, VP_E_INVALID_ARG);
    static std::vector<vp_agent> agents;  // 每帧调用，复用容量；DLL 只允许单线程
    try {
        agents.resize(static_cast<size_t>(count));
    } catch (const std::bad_alloc&) {
        return failure(L, VP_E_INTERNAL);
    }
    int at = 1;
    const auto next = [&] {
        lua.lua_rawgeti(L, 2, at++);
        const float v = number(L, -1, std::numeric_limits<float>::quiet_NaN());
        lua.lua_settop(L, 3);
        return v;
    };
    for (vp_agent& g : agents) {
        lua.lua_rawgeti(L, 2, at++);
        g.id = integer(L, -1, -1);
        lua.lua_settop(L, 3);
        for (float* x : {&g.pos[0], &g.pos[1], &g.pos[2], &g.fwd[0], &g.fwd[1], &g.half[0], &g.half[1], &g.half[2], &g.mass})
            *x = next();
    }
    return success(L, vp.vp_agents_test(handle(L, 1), agents.data(), static_cast<uint32_t>(count)));
}

// poll() -> type, a, b, layer_b, impulse, rel_speed, value, x, y, z；队列为空时返回 nil
int __cdecl l_poll(lua_State* L) {
    vp_event e{};
    const int32_t n = vp.vp_events_poll(&e, 1);
    if (n < 0) return failure(L, n);
    if (n == 0) return 0;
    for (double v : {double(e.type), double(e.a), double(e.b), double(e.layer_b), double(e.impulse), double(e.rel_speed),
                     double(e.value)})
        lua.lua_pushnumber(L, v);
    push(L, e.point);
    return 10;
}

int __cdecl l_stats(lua_State* L) {
    vp_stats s{};
    s.struct_size = sizeof(s);
    const int32_t result = vp.vp_stats_get(&s);
    if (result < 0) return failure(L, result);
    lua.lua_createtable(L, 0, 15);
#define FIELD(name) set_number(L, #name, s.name)
    FIELD(vehicles);
    FIELD(bodies);
    FIELD(statics);
    FIELD(active);
    FIELD(manifolds);
    FIELD(events_queued);
    FIELD(events_high_water);
    FIELD(events_dropped);
    FIELD(events_capacity);
    FIELD(tick);
    FIELD(faults);
    FIELD(dropped_time);
    FIELD(step_us_last);
    FIELD(step_us_avg);
    FIELD(step_us_max);
#undef FIELD
    return 1;
}

int __cdecl l_ping(lua_State* L) { return success(L, vp.vp_ping(integer(L, 1))); }

// require "vphys" 的结果。加载失败时返回只含 error 字段的表，由脚本决定如何报告。
int __cdecl l_open(lua_State* L) {
    load_vphys();
    lua.lua_createtable(L, 0, 20);
    if (!g_load_error.empty()) {
        lua.lua_pushstring(L, g_load_error.c_str());
        lua.lua_setfield(L, -2, "error");
        return 1;
    }
    const struct {
        const char* name;
        lua_CFunction function;
    } functions[] = {
        {"ping", l_ping},       {"init", l_init},       {"shutdown", l_shutdown},     {"terrain", l_terrain},
        {"add", l_add},         {"remove", l_remove},   {"seed", l_seed},             {"control", l_control},
        {"state", l_state},     {"focus", l_focus},     {"step", l_step},             {"poll", l_poll},
        {"stats", l_stats},     {"agents", l_agents},   {"static_box", l_static_box}, {"static_clear", l_static_clear},
        {"terrain_enable", l_terrain_enable},
    };
    for (const auto& f : functions) {
        lua.lua_pushcclosure(L, f.function, 0);
        lua.lua_setfield(L, -2, f.name);
    }
    set_number(L, "api_version", vp.vp_api_version());
    set_number(L, "bits", vp.vp_pointer_bits());
    lua.lua_pushstring(L, vp.vp_build_info());
    lua.lua_setfield(L, -2, "build");
    lua.lua_pushstring(L, "bridge");
    lua.lua_setfield(L, -2, "transport");
    return 1;
}

}  // namespace

extern "C" void __cdecl bridge_openlibs(lua_State* L) {
    if (!resolve_lua()) return;
    lua.luaL_openlibs(L);
    const int top = lua.lua_gettop(L);
    lua.lua_getfield(L, kGlobalsIndex, "package");
    if (lua.lua_type(L, -1) == kTypeTable) {
        lua.lua_getfield(L, -1, "preload");
        if (lua.lua_type(L, -1) == kTypeTable) {
            lua.lua_pushcclosure(L, l_open, 0);
            lua.lua_setfield(L, -2, "vphys");
        }
    }
    lua.lua_settop(L, top);
}

BOOL WINAPI DllMain(HINSTANCE instance, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_self = instance;
        DisableThreadLibraryCalls(instance);
    }
    return TRUE;
}
