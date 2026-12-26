-- 备选调用方式：通过 LuaJIT ffi 直接调用 DLL，接口与 lua51 代理 DLL 登记的模块完全相同。
-- 只在 ffi 可用的 Lua 环境中使用；WSE2 1.1.1.8 的沙箱没有 ffi，用代理 DLL。
-- 库路径取自全局 VPHYS_LIBRARY 与 VPHYS_INI，缺省为当前目录。

local ffi = require("ffi")

ffi.cdef [[
typedef struct { uint32_t struct_size, api_version; int32_t mission_mode, player_agent_no; } vp_init_params;
typedef struct { uint32_t struct_size; uint32_t body[23]; } vp_config;
typedef struct { uint32_t struct_size; uint32_t head[64]; int32_t heading; uint32_t tail[25]; } vp_vehicle_desc;
typedef struct { float v[12]; } vp_pose;
typedef struct { uint32_t struct_size; int32_t reason; vp_pose pose; float linvel[3], angvel[3]; } vp_seed;
typedef struct { uint32_t struct_size; float throttle, steer, brake; } vp_control;
typedef struct { uint32_t struct_size, flags; vp_pose pose; float quat[4], euler_deg[3], linvel[3], angvel[3], forward_speed, tilt_deg; } vp_vehicle_state;
typedef struct { int32_t type; uint32_t tick, a, b, layer_b; float point[3], normal[3], impulse, rel_speed, value; } vp_event;
typedef struct { int32_t id; float v[9]; } vp_agent;
typedef struct { uint32_t struct_size; float origin[2], spacing; int32_t nx, ny; } vp_terrain_desc;
typedef struct { uint32_t struct_size, vehicles, bodies, statics, active, manifolds, events_queued, events_high_water,
  events_dropped, events_capacity, tick, faults; float dropped_time, step_us_last, step_us_avg, step_us_max; } vp_stats;
uint32_t vp_api_version(void); uint32_t vp_pointer_bits(void); int32_t vp_ping(int32_t);
const char* vp_build_info(void); const char* vp_last_error(void);
int32_t vp_config_default(vp_config*); int32_t vp_config_load(const char*, vp_config*);
int32_t vp_vehicle_desc_default(vp_vehicle_desc*); int32_t vp_vehicle_desc_load(const char*, const char*, vp_vehicle_desc*);
int32_t vp_init(const vp_init_params*, const vp_config*); int32_t vp_shutdown(void);
int32_t vp_terrain_set(const vp_terrain_desc*, const float*, uint32_t); int32_t vp_terrain_enable(int32_t);
int32_t vp_static_box_add(const vp_pose*, const float*); int32_t vp_static_clear(void);
int32_t vp_vehicle_add(const vp_vehicle_desc*, const vp_seed*, uint32_t*); int32_t vp_vehicle_remove(uint32_t);
int32_t vp_vehicle_seed(uint32_t, const vp_seed*); int32_t vp_vehicle_control(uint32_t, const vp_control*);
int32_t vp_vehicle_state_get(uint32_t, vp_vehicle_state*); int32_t vp_focus_set(const float*); int32_t vp_step(float);
int32_t vp_agents_test(uint32_t, const vp_agent*, uint32_t); int32_t vp_events_poll(vp_event*, uint32_t); int32_t vp_stats_get(vp_stats*);
]]

local API_VERSION = 0x00010001
local lib = ffi.load(VPHYS_LIBRARY or ("./vphys_" .. (ffi.abi("64bit") and "x64" or "x86") .. ".dll"))
local ini = VPHYS_INI or "./vphys.ini"

local function sized(name)
    local object = ffi.new(name)
    object.struct_size = ffi.sizeof(name)
    return object
end

local function result(code)
    if code < 0 then return nil, code, ffi.string(lib.vp_last_error()) end
    return code
end

local function fill(target, first, ...)
    for i = 1, select("#", ...) do target[first + i - 1] = (select(i, ...)) or 0 end
end

local state, event, stats = sized("vp_vehicle_state"), ffi.new("vp_event"), sized("vp_stats")

local M = {
    transport = "ffi",
    api_version = lib.vp_api_version(),
    bits = lib.vp_pointer_bits(),
    build = ffi.string(lib.vp_build_info()),
}
assert(math.floor(M.api_version / 65536) == math.floor(API_VERSION / 65536), "vphys API major version mismatch")

function M.ping(x) return lib.vp_ping(x) end

function M.init(mode, player)
    local config, params = ffi.new("vp_config"), sized("vp_init_params")
    lib.vp_config_default(config)
    local code = lib.vp_config_load(ini, config)
    if code < 0 then return result(code) end
    params.api_version, params.mission_mode, params.player_agent_no = API_VERSION, mode, player
    return result(lib.vp_init(params, config))
end

function M.shutdown() return result(lib.vp_shutdown()) end

function M.terrain(x, y, spacing, nx, ny, heights)
    local desc, data = sized("vp_terrain_desc"), ffi.new("float[?]", #heights)
    desc.origin[0], desc.origin[1], desc.spacing, desc.nx, desc.ny = x, y, spacing, nx, ny
    for i = 1, #heights do data[i - 1] = heights[i] end
    return result(lib.vp_terrain_set(desc, data, #heights))
end

function M.terrain_enable(enabled) return result(lib.vp_terrain_enable(enabled and 1 or 0)) end

function M.static_box(x, y, z, hx, hy, hz)
    local pose = ffi.new("vp_pose", { { x, y, z, 1, 0, 0, 0, 1, 0, 0, 0, 1 } })
    return result(lib.vp_static_box_add(pose, ffi.new("float[3]", hx, hy, hz)))
end

function M.static_clear() return result(lib.vp_static_clear()) end

function M.add(name, ...)
    local desc, seed, handle = ffi.new("vp_vehicle_desc"), sized("vp_seed"), ffi.new("uint32_t[1]")
    lib.vp_vehicle_desc_default(desc)
    local code = lib.vp_vehicle_desc_load(ini, name, desc)
    if code < 0 then return result(code) end
    seed.reason = 1
    fill(seed.pose.v, 0, ...)
    code = lib.vp_vehicle_add(desc, seed, handle)
    if code < 0 then return result(code) end
    return handle[0], desc.heading
end

function M.remove(handle) return result(lib.vp_vehicle_remove(handle)) end

function M.seed(handle, reason, ...)
    local seed = sized("vp_seed")
    seed.reason = reason
    local values = { ... }
    for i = 1, 12 do seed.pose.v[i - 1] = values[i] end
    for i = 1, 3 do seed.linvel[i - 1], seed.angvel[i - 1] = values[12 + i] or 0, values[15 + i] or 0 end
    return result(lib.vp_vehicle_seed(handle, seed))
end

function M.control(handle, throttle, steer, brake)
    local control = sized("vp_control")
    control.throttle, control.steer, control.brake = throttle, steer, brake
    return result(lib.vp_vehicle_control(handle, control))
end

function M.state(handle)
    local code = lib.vp_vehicle_state_get(handle, state)
    if code < 0 then return result(code) end
    local v = state.pose.v
    return state.flags, v[0], v[1], v[2], v[3], v[4], v[5], v[6], v[7], v[8], v[9], v[10], v[11], state.forward_speed, state.tilt_deg
end

function M.focus(x, y, z) return result(lib.vp_focus_set(ffi.new("float[3]", x, y, z))) end
function M.step(dt) return result(lib.vp_step(dt)) end

-- list 是平铺的数，每个人马 10 个：id, x, y, z, fwd_x, fwd_y, 半宽, 半长, 半高, 质量
function M.agents(handle, list, count)
    local agents = ffi.new("vp_agent[?]", count)
    for i = 0, count - 1 do
        agents[i].id = list[i * 10 + 1]
        for j = 0, 8 do agents[i].v[j] = list[i * 10 + 2 + j] end
    end
    return result(lib.vp_agents_test(handle, agents, count))
end

function M.poll()
    local n = lib.vp_events_poll(event, 1)
    if n < 0 then return result(n) end
    if n == 0 then return end
    local p = event.point
    return event.type, event.a, event.b, event.layer_b, event.impulse, event.rel_speed, event.value, p[0], p[1], p[2]
end

function M.stats()
    local code = lib.vp_stats_get(stats)
    if code < 0 then return result(code) end
    local out = {}
    for _, name in ipairs { "vehicles", "bodies", "statics", "active", "manifolds", "events_queued", "events_high_water",
        "events_dropped", "events_capacity", "tick", "faults", "dropped_time", "step_us_last", "step_us_avg", "step_us_max" } do
        out[name] = stats[name]
    end
    return out
end

return M
