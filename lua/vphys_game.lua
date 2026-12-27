-- prop 与刚体的游戏脚本：注册、下发指令、推进、写回、分发事件。
--
-- 状态权威在 DLL。游戏到 DLL 的位置和朝向写入只发生在 register / teleport / reset / 任务开始；
-- 每帧只有 DLL 到 prop 的单向写回。本文件不做物理运算。

local cfg = dofile("vphys_config.lua")

-- 自制载具由 tools/blender_export.py 导出成 vphys_vehicles.lua，放在同一文件夹就会并入设置。
local extra = io.open("vphys_vehicles.lua")
if extra then
    extra:close()
    extra = dofile("vphys_vehicles.lua")
    cfg.drive.vehicles = cfg.drive.vehicles or {}
    for prop, kind in pairs(extra.vehicles or {}) do cfg.vehicles[prop] = kind end
    for kind, settings in pairs(extra.drive or {}) do cfg.drive.vehicles[kind] = settings end
    cfg.demo = extra.demo or cfg.demo
end

local M = {}

local MODE_SINGLEPLAYER, MODE_MULTIPLAYER = 1, 2
local SEED = { teleport = 2, reset = 4, thaw = 5 }
local EVENT = { collision = 1, overturned = 2, recovered = 3, frozen = 4, thawed = 5, fault = 6 }
local EVENT_NAME = { "collision", "overturned", "recovered", "frozen", "thawed", "fault" }
local FLAG = { overturned = 1, inverted = 2, grounded = 4, sleeping = 8, frozen = 16, disabled = 32, pose_dirty = 64 }
M.FLAG, M.EVENT = FLAG, EVENT

local TI_BEFORE_MISSION_START, TI_AFTER_MISSION_START = -19, -20
local REG_A, REG_B = 126, 127   -- 只占用模块脚本很少触及的高位位置寄存器
local MAX_ERRORS = 3
local LAYER_AGENT = 8
local FOCUS_INTERVAL = 0.25     -- s，更新冻结半径圆心的间隔
local VALIDATE_INTERVAL = 0.5   -- s，检查静止载具的 prop 是否仍存在的间隔

local band, floor = bit.band, math.floor

---------------------------------------------------------------- 日志

local log_file = io.open("vphys.log", "w")
local function log(...)
    local parts = { ... }
    for i = 1, select("#", ...) do parts[i] = tostring(parts[i]) end
    local line = table.concat(parts, " ")
    if log_file then
        log_file:write(os.date("%H:%M:%S "), line, "\n")
        log_file:flush()
    end
end
M.log = log

---------------------------------------------------------------- 加载物理模块

-- WSE2 的 require 在找不到模块时会让整个进程中止，pcall 拦不住，因此必须先确认模块存在。
local function load_native()
    if package.loaded.vphys or (package.preload and package.preload.vphys) then
        local module = require("vphys")
        if module.error then return nil, module.error end
        return module
    end
    if package.loaded.ffi or (package.preload and package.preload.ffi) then
        return dofile("vphys_ffi.lua")
    end
    return nil, "the Lua DLL in the game folder is the stock WSE2 one; run tools\\install.ps1"
end

local native, load_error = load_native()
if native then
    local major = floor(native.api_version / 65536)
    log("vphys ready:", native.build, native.bits .. "-bit", "api", major .. "." .. native.api_version % 65536, "via", native.transport)
    if native.ping(41) ~= 42 then native, load_error = nil, "ping failed" end
end
if not native then log("vphys unavailable:", load_error) end
M.native, M.load_error = native, load_error

---------------------------------------------------------------- 检查 prop 标志

-- 引擎只为带 sokf_moveable 的 prop 更新人马用的碰撞体，module.ini 可以改为对全部 prop 更新。
-- 两者都没有时，移动过的载具挡不住玩家和马。返回缺标志的 prop 名。
local function find_unmoveable()
    local settings = io.open("../module.ini", "r")
    if settings then
        local text = settings:read("*a")
        settings:close()
        if ("\n" .. text):find("\n%s*disable_moveable_flag_optimization%s*=%s*1") then return {} end
    end
    local file = io.open("../scene_props.txt", "r")
    if not file then
        log("scene_props.txt is not readable from Lua, sokf_moveable not checked")
        return {}
    end
    local missing = {}
    for line in file:lines() do
        local name, flags = line:match("^%s*(spr_[%w_]+)%s+(%d+)%s")
        if name and cfg.vehicles[name] and floor(tonumber(flags) / 0x10000) % 2 == 0 then missing[#missing + 1] = name end
    end
    file:close()
    return missing
end

if native and not native.agents then log("vphys DLL is older than these scripts, carts do not hurt people or horses") end
if not cfg.agents then log("vphys_config.lua has no agents section, carts do not hurt people or horses") end

local unmoveable = find_unmoveable()
if #unmoveable > 0 then
    log("no sokf_moveable flag:", table.concat(unmoveable, ", "), "- players and horses pass through these props; run tools\\install.ps1 again")
end

---------------------------------------------------------------- 状态

local world                     -- 当前任务的状态；nil 表示物理未运行
local listeners = {}

local function is_finite(x) return type(x) == "number" and x == x and x > -1e30 and x < 1e30 end
local function clamp(x, low, high) return x < low and low or x > high and high or x end

local function check(what, result, code, message)
    if result == nil then log(what .. " failed:", code, message) end
    return result
end

local function pose_numbers(pos)
    local o, s, f, u = pos.o, pos.rot.s, pos.rot.f, pos.rot.u
    return o.x, o.y, o.z, s.x, s.y, s.z, f.x, f.y, f.z, u.x, u.y, u.z
end

local function prop_pose(prop)
    game.prop_instance_get_position(REG_A, prop)
    return game.preg[REG_A]
end

---------------------------------------------------------------- 载具

-- 以 prop 当前位置和朝向注册。返回载具记录，失败返回 nil。
function M.register(prop, type_name)
    if not world or type(prop) ~= "number" or type(type_name) ~= "string" then return nil end
    if world.by_prop[prop] then return world.by_prop[prop] end
    local pos = prop_pose(prop)
    local handle, heading, message = native.add(type_name, pose_numbers(pos))
    if not check("register prop " .. prop, handle, heading, message) then return nil end
    local vehicle = {
        prop = prop, handle = handle, type = type_name, pos = pos, flags = 0, speed = 0, tilt = 0,
        throttle = 0, steer = 0, brake = 0, dx = 0, dy = 0, heading = heading, last_sound = -1, last_dust = 0,
    }
    world.by_prop[prop], world.by_handle[handle] = vehicle, vehicle
    world.list[#world.list + 1] = vehicle
    return vehicle
end

function M.unregister(prop)
    local vehicle = world and world.by_prop[prop]
    if not vehicle then return end
    check("remove", native.remove(vehicle.handle))
    world.by_prop[prop], world.by_handle[vehicle.handle] = nil, nil
    for i = #world.list, 1, -1 do
        if world.list[i] == vehicle then table.remove(world.list, i) end
    end
    if world.driven == vehicle then M.drive(nil) end
end

local function seed(vehicle, reason, pos, vx, vy, vz)
    local a, b, c, d, e, f, g, h, i, j, k, l = pose_numbers(pos)
    return check("seed", native.seed(vehicle.handle, reason, a, b, c, d, e, f, g, h, i, j, k, l, vx or 0, vy or 0, vz or 0))
end

-- 把载具放到 pos，可带初速度。
function M.teleport(prop, pos, vx, vy, vz)
    local vehicle = world and world.by_prop[prop]
    return vehicle and seed(vehicle, SEED.teleport, pos, vx, vy, vz)
end

-- 原地扶正：保留水平朝向，抬高后落下。
function M.reset(prop)
    local vehicle = world and world.by_prop[prop]
    if not vehicle then return end
    local at, fwd = vehicle.pos.o, vehicle.pos.rot.f
    local length = math.sqrt(fwd.x * fwd.x + fwd.y * fwd.y)
    local x, y = 0, 1
    if length > 0.1 then x, y = fwd.x / length, fwd.y / length end
    local pos = game.pos.new()
    pos.o.x, pos.o.y, pos.o.z = at.x, at.y, world.ground(at.x, at.y) + 0.3
    pos.rot.s.x, pos.rot.s.y, pos.rot.s.z = y, -x, 0
    pos.rot.f.x, pos.rot.f.y, pos.rot.f.z = x, y, 0
    return seed(vehicle, SEED.reset, pos)
end

-- 入参校验、忽略重复指令：非数值视为 0，与上次相同则不下发。
function M.control(prop, throttle, steer, brake)
    local vehicle = world and world.by_prop[prop]
    if not vehicle then return end
    throttle = is_finite(throttle) and clamp(throttle, -1, 1) or 0
    steer = is_finite(steer) and clamp(steer, -1, 1) or 0
    brake = is_finite(brake) and clamp(brake, 0, 1) or 0
    if throttle == vehicle.throttle and steer == vehicle.steer and brake == vehicle.brake then return end
    vehicle.throttle, vehicle.steer, vehicle.brake = throttle, steer, brake
    check("control", native.control(vehicle.handle, throttle, steer, brake))
end

-- 骑马时不乘坐，只控制载具。
local function can_ride()
    return cfg.drive.ride and game.agent_is_alive(world.player) and game.agent_get_horse(0, world.player) < 0
end

-- 接管 prop 对应的载具，传 nil 放开。是否登车在接管时决定，骑马接管的玩家中途下马也留在原地。
function M.drive(prop)
    if not world then return end
    local previous, vehicle = world.driven, prop and world.by_prop[prop]
    if previous == vehicle then return end
    if previous and world.by_prop[previous.prop] then M.control(previous.prop, 0, 0, 0) end
    if previous and world.aboard and can_ride() then
        -- 站到车旁的地面上，避免留在车体里。车翻滚时取它滚离的一侧，并且 interval 秒内不算被它撞到。
        local at = game.pos.new()
        local o, s, f = previous.pos.o, previous.pos.rot.s, previous.pos.rot.f
        local x, y = s.x, s.y
        if x * x + y * y < 0.25 then x, y = f.y, -f.x end   -- 车侧立，侧轴接近竖直
        local length = math.sqrt(x * x + y * y)
        if length < 0.1 then x, y, length = 1, 0, 1 end
        if x * previous.dx + y * previous.dy > 0.01 * length then length = -length end
        at.o.x, at.o.y = o.x + x / length * 2.4, o.y + y / length * 2.4
        world.struck[world.player] = world.time
        at.o.z = world.ground(at.o.x, at.o.y) + 0.1
        game.agent_set_position(world.player, at)
    end
    world.driven, world.camera = vehicle, nil
    -- 移动键同时控制人物。站在车上时把人物的移动速度设为 0，否则会在车上原地跑步。
    if world.aboard then
        game.agent_set_speed_modifier(world.player, world.walk_speed)
        -- 座位动作的优先级比站立高，不先取消就要等它播完一轮才会站起来。
        -- 这是 WSE2 增加的操作，模组自己的 header_operations.py 里可能没有。
        if world.pose and game.agent_is_alive(world.player) then
            pcall(game.agent_cancel_current_animation, world.player, 0)
            game.agent_set_animation(world.player, game.const.anim_stand_unarmed)
        end
    end
    world.pose = nil
    world.aboard = vehicle and can_ride() or false
    if world.aboard then
        world.walk_speed = game.agent_get_speed_modifier(0, world.player)
        game.agent_set_speed_modifier(world.player, 0)
    end
    if cfg.drive.camera then game.mission_cam_set_mode(vehicle and 1 or 0, 0, 0) end
end

function M.vehicles() return world and world.list or {} end
function M.running() return world ~= nil end

-- callback(name, vehicle, other, event)；other 为 nil 时对方是地形、静态物体，或编号为 event.agent 的人马。
function M.on_event(callback) listeners[#listeners + 1] = callback end

---------------------------------------------------------------- 场景几何

-- 用两个查询区分地形与建筑：distance_to_terrain 只看地形，set_z_to_ground_level 还包含 prop。
-- 高度场只用地形；两者之差超过阈值的格子合并成静态碰撞盒。
local function scan_scene(props)
    local settings = cfg.terrain
    local probe = game.pos.new()
    probe.o.x = 1
    game.preg[REG_A] = probe
    local multiplier = game.position_get_x(0, REG_A)
    game.set_fixed_point_multiplier(1000)

    game.get_scene_boundaries(REG_A, REG_B)
    local low, high = game.preg[REG_A].o, game.preg[REG_B].o
    local width, depth = high.x - low.x, high.y - low.y
    local spacing = math.max(settings.spacing, math.sqrt(width * depth / settings.max_samples), width / 1000, depth / 1000)
    local nx, ny = floor(width / spacing) + 1, floor(depth / spacing) + 1

    local top = 1000
    local clear = settings.clear_radius * settings.clear_radius
    local heights, blocked = {}, {}
    for iy = 0, ny - 1 do
        for ix = 0, nx - 1 do
            local x, y = low.x + ix * spacing, low.y + iy * spacing
            local index = iy * nx + ix + 1
            probe.o.x, probe.o.y, probe.o.z = x, y, top
            game.preg[REG_A] = probe
            local terrain = top - game.position_get_distance_to_terrain(0, REG_A) / 1000
            game.position_set_z_to_ground_level(REG_A)
            local ground = game.preg[REG_A].o.z
            heights[index] = terrain
            if ground - terrain > settings.obstacle_height then
                local keep = true
                for _, p in ipairs(props) do
                    local dx, dy = p.x - x, p.y - y
                    if dx * dx + dy * dy < clear then keep = false end
                end
                if keep then blocked[index] = ground end
            end
        end
    end
    game.set_fixed_point_multiplier(multiplier)

    -- 贪心合并：先沿 x 连成一行，再把范围相同、高度相近的相邻行并成一块。
    local boxes, open = {}, {}
    for iy = 0, ny - 1 do
        local row, ix = {}, 0
        while ix < nx do
            local height = blocked[iy * nx + ix + 1]
            if height then
                local first, base = ix, heights[iy * nx + ix + 1]
                while ix + 1 < nx do
                    local next_height = blocked[iy * nx + ix + 2]
                    if not next_height or math.abs(next_height - height) > 1 then break end
                    ix = ix + 1
                    base = math.min(base, heights[iy * nx + ix + 1])
                end
                local key = first .. ":" .. ix
                local box = open[key]
                if box and math.abs(box.top - height) <= 1 then
                    box.y2, box.top, box.base = iy, math.max(box.top, height), math.min(box.base, base)
                else
                    box = { x1 = first, x2 = ix, y1 = iy, y2 = iy, top = height, base = base }
                    boxes[#boxes + 1] = box
                end
                row[key] = box
            end
            ix = ix + 1
        end
        open = row
    end
    return { x = low.x, y = low.y, spacing = spacing, nx = nx, ny = ny, heights = heights, boxes = boxes }
end

local function ground_reader(scene)
    return function(x, y)
        local ix = clamp(floor((x - scene.x) / scene.spacing + 0.5), 0, scene.nx - 1)
        local iy = clamp(floor((y - scene.y) / scene.spacing + 0.5), 0, scene.ny - 1)
        return scene.heights[iy * scene.nx + ix + 1]
    end
end

---------------------------------------------------------------- 任务生命周期

local function stop()
    if native then native.shutdown() end
    world = nil
end

-- 任务进行中停止物理：先让玩家下车并交还镜头。
function M.stop()
    if world then pcall(M.drive, nil) end
    stop()
end

-- 在玩家前方生成供试车用的载具：每排 4 台，7 m 起，排距 7 m。
-- 离建筑、已有的载具和地图边缘不到 3 m 的位置跳过；70 m 内空位不够时，其余的仍放在最前面几个位置。
local function spawn_demo(player_pos, scene, places, names, count)
    local o, side, fwd = player_pos.o, player_pos.rot.s, player_pos.rot.f
    local columns, margin = math.min(count, 4), 3 / scene.spacing
    local function spot(slot)
        local ahead, offset = 7 + floor(slot / columns) * 7, (slot % columns - (columns - 1) / 2) * 4
        return o.x + fwd.x * ahead + side.x * offset, o.y + fwd.y * ahead + side.y * offset
    end
    local function free(x, y)
        local gx, gy = (x - scene.x) / scene.spacing, (y - scene.y) / scene.spacing
        if gx < margin or gy < margin or gx > scene.nx - 1 - margin or gy > scene.ny - 1 - margin then return false end
        for _, box in ipairs(scene.boxes) do
            if gx > box.x1 - margin and gx < box.x2 + margin and gy > box.y1 - margin and gy < box.y2 + margin then return false end
        end
        for _, p in ipairs(places) do
            if math.abs(p.x - x) < 3 and math.abs(p.y - y) < 3 then return false end
        end
        return true
    end
    local slots = {}
    for slot = 0, columns * 10 - 1 do
        if #slots < count and free(spot(slot)) then slots[#slots + 1] = slot end
    end
    for slot = 0, count - #slots - 1 do slots[#slots + 1] = slot end

    local spawned = {}
    for i, slot in ipairs(slots) do
        local pos, name = game.pos.new(), names[(i - 1) % #names + 1]
        pos.o.x, pos.o.y = spot(slot)
        pos.o.z = o.z
        if game.const[name] then
            game.set_spawn_position(pos)
            game.spawn_scene_prop(game.const[name])
            spawned[#spawned + 1] = { prop = game.reg[0], type = cfg.vehicles[name] }
        end
    end
    return spawned
end

local function start()
    stop()
    if not native then
        game.display_message("vphys: " .. tostring(load_error), 0xFF5555)
        return
    end
    local mode = game.game_in_multiplayer_mode() and MODE_MULTIPLAYER or MODE_SINGLEPLAYER
    local player = game.get_player_agent_no(0)
    if not check("init", native.init(mode, player or -1)) then return end

    -- 先收集场景里已有的载具 prop，再采样场景，最后生成演示载具，避免把载具扫进静态物体。
    local found = {}
    for name, type_name in pairs(cfg.vehicles) do
        local kind = game.const[name]
        if kind then
            for prop in game.propInstI(kind) do
                found[#found + 1] = { prop = prop, type = type_name }
            end
        else
            log("unknown prop name", name, "- is ID_scene_props.py in msfiles up to date?")
        end
    end
    local places = {}
    for _, item in ipairs(found) do places[#places + 1] = prop_pose(item.prop).o end

    local began = os.clock()
    local scene = scan_scene(places)
    local sampled = os.clock()
    if not check("terrain", native.terrain(scene.x, scene.y, scene.spacing, scene.nx, scene.ny, scene.heights)) then
        return stop()
    end
    local half = scene.spacing / 2
    local placed = 0
    for _, box in ipairs(scene.boxes) do
        local x1, x2 = scene.x + box.x1 * scene.spacing - half, scene.x + box.x2 * scene.spacing + half
        local y1, y2 = scene.y + box.y1 * scene.spacing - half, scene.y + box.y2 * scene.spacing + half
        local z1, z2 = box.base - 1, box.top
        if native.static_box((x1 + x2) / 2, (y1 + y2) / 2, (z1 + z2) / 2, (x2 - x1) / 2, (y2 - y1) / 2, (z2 - z1) / 2) then
            placed = placed + 1
        end
    end
    log(string.format("scene %dx%d samples at %.2f m, %d of %d static boxes, sampling %.0f ms, building %.0f ms",
        scene.nx, scene.ny, scene.spacing, placed, #scene.boxes, (sampled - began) * 1000, (os.clock() - sampled) * 1000))

    world = {
        by_prop = {}, by_handle = {}, list = {}, ground = ground_reader(scene), scene = scene, player = player,
        time = 0, last_ms = game.store_mission_timer_a_msec(0), errors = 0, next_focus = 0, next_validate = 0,
        struck = {}, pushed = {}, toggle_down = false, reset_down = false, next_report = 10, frames = 0,
    }
    if cfg.demo.count > 0 then
        game.agent_get_position(REG_A, player)
        for _, item in ipairs(spawn_demo(game.preg[REG_A], scene, places, cfg.demo.props or { cfg.demo.prop }, cfg.demo.count)) do
            found[#found + 1] = item
        end
    end
    for _, item in ipairs(found) do M.register(item.prop, item.type) end
    log(#world.list, "vehicles registered, player agent", player)
    if #world.list > 0 and cfg.start_hint then game.display_message(cfg.start_hint) end
    if #unmoveable > 0 then
        game.display_message("vphys: players and horses pass through " .. table.concat(unmoveable, ", ") .. ", see vphys.log", 0xFFAA55)
    end
    if cfg.selftest then world.selftest = dofile("vphys_selftest.lua")(M, world, cfg) end
end

---------------------------------------------------------------- 每帧

-- 玩家可及范围内最近的载具；upright 为 true 时跳过倾覆的。
local function nearest(upright)
    game.agent_get_position(REG_A, world.player)
    local at, best, found = game.preg[REG_A].o, cfg.take_distance, nil
    for _, vehicle in ipairs(world.list) do
        local o = vehicle.pos.o
        local distance = math.sqrt((o.x - at.x) ^ 2 + (o.y - at.y) ^ 2 + (o.z - at.z) ^ 2)
        if distance < best and not (upright and band(vehicle.flags, FLAG.overturned) ~= 0) then found, best = vehicle, distance end
    end
    return found
end

local function read_keys()
    -- 站在车上时玩家不能走动，字母键才能放心交给载具；骑马遥控时它们仍归马。
    local on_foot = can_ride()
    local function down(action, letters)
        local key = letters and cfg.foot_keys and cfg.foot_keys[action]
        return (game.key_is_down(cfg.keys[action])) or key and (game.key_is_down(key)) or false
    end
    local toggle, reset = down("toggle", on_foot), down("reset", on_foot)
    if toggle and not world.toggle_down then
        local leaving = world.driven or not game.agent_is_alive(world.player)
        local vehicle = not leaving and nearest(true)
        M.drive(vehicle and vehicle.prop)
        if not leaving and not vehicle then
            game.display_message(string.format("vphys: no upright vehicle within %.0f m", cfg.take_distance))
        elseif world.aboard and cfg.hint then
            game.display_message(cfg.hint)
        end
    end
    if reset and not world.reset_down then
        local vehicle = world.driven or nearest(false)
        if vehicle then M.reset(vehicle.prop) end
    end
    world.toggle_down, world.reset_down = toggle, reset

    local vehicle, letters = world.driven, world.aboard and on_foot
    if not vehicle then return end
    M.control(vehicle.prop,
        (down("forward", letters) and 1 or 0) - (down("backward", letters) and 1 or 0),
        (down("right", letters) and 1 or 0) - (down("left", letters) and 1 or 0),
        down("brake", letters) and 1 or 0)
end

local function write_back(vehicle)
    local flags, ox, oy, oz, sx, sy, sz, fx, fy, fz, ux, uy, uz, speed, tilt = native.state(vehicle.handle)
    if not flags then return end
    vehicle.flags, vehicle.speed, vehicle.tilt = flags, speed, tilt
    local known = vehicle.pos.o
    vehicle.dx, vehicle.dy = ox - known.x, oy - known.y
    if band(flags, FLAG.pose_dirty) == 0 then return end
    if not game.prop_instance_is_valid(vehicle.prop) then return M.unregister(vehicle.prop) end
    local pos = vehicle.pos
    local o, s, f, u = pos.o, pos.rot.s, pos.rot.f, pos.rot.u
    o.x, o.y, o.z = ox, oy, oz
    s.x, s.y, s.z = sx, sy, sz
    f.x, f.y, f.z = fx, fy, fz
    u.x, u.y, u.z = ux, uy, uz
    game.prop_instance_set_position(vehicle.prop, pos)
end

-- 镜头落后于车头方向，按指数趋近，急转和颠簸时画面不跟着抖。
-- 先取该类型自己的设置，没有时取通用值。
local function drive_setting(vehicle, key)
    local own = cfg.drive.vehicles and cfg.drive.vehicles[vehicle.type]
    return own and own[key] or cfg.drive[key]
end

local function follow(vehicle, dt)
    local distance, o, f = drive_setting(vehicle, "distance"), vehicle.pos.o, vehicle.pos.rot.f
    local camera = world.camera
    if not camera then
        camera = { yaw = math.atan2(-f.x * vehicle.heading, f.y * vehicle.heading), z = o.z }
        world.camera = camera
    end
    if f.x * f.x + f.y * f.y > 0.25 then
        local turn = math.atan2(-f.x * vehicle.heading, f.y * vehicle.heading) - camera.yaw
        turn = turn - 2 * math.pi * floor(turn / (2 * math.pi) + 0.5)
        camera.yaw = camera.yaw + turn * (1 - math.exp(-dt * 3))
    end
    camera.z = camera.z + (o.z - camera.z) * (1 - math.exp(-dt * 6))
    local pos = game.pos.new()
    pos:rotZ(math.deg(camera.yaw))
    local x, y = o.x + math.sin(camera.yaw) * distance, o.y - math.cos(camera.yaw) * distance
    local z = math.max(camera.z + drive_setting(vehicle, "height"), world.ground(x, y) + 1)
    pos:rotX(-math.deg(math.atan2(z - camera.z - 1, distance)))
    pos.o.x, pos.o.y, pos.o.z = x, y, z
    game.mission_cam_set_position(pos)
end

local function ride(vehicle)
    local seat, pos, at = drive_setting(vehicle, "seat"), vehicle.pos, game.pos.new()
    local o, s, f, u = pos.o, pos.rot.s, pos.rot.f, pos.rot.u
    local side, ahead = seat[1], seat[2]
    at:rotZ(math.deg(math.atan2(-f.x * vehicle.heading, f.y * vehicle.heading)))
    at.o.x = o.x + s.x * side + f.x * ahead + u.x * seat[3]
    at.o.y = o.y + s.y * side + f.y * ahead + u.y * seat[3]
    at.o.z = o.z + s.z * side + f.z * ahead + u.z * seat[3]
    game.agent_set_position(world.player, at)
    -- 引擎会在玩家换武器、受击之后切回站立动作，发现变了就重新设一次。
    local animation = drive_setting(vehicle, "animation")
    local pose = animation and game.const[animation]
    world.pose = pose
    if pose and game.agent_get_animation(0, world.player, 0) ~= pose then game.agent_set_animation(world.player, pose) end
end

local function drive_view(dt)
    local vehicle = world.driven
    if not vehicle then return end
    if not game.agent_is_alive(world.player) then return M.drive(nil) end
    if world.aboard and can_ride() then
        if band(vehicle.flags, FLAG.overturned) ~= 0 then return M.drive(nil) end
        ride(vehicle)
    end
    if cfg.drive.camera then follow(vehicle, dt) end
end

local function burst(name, x, y, z, strength)
    local system = name and game.const[name]
    if not system then return end
    local pos = game.pos.new()
    pos.o.x, pos.o.y, pos.o.z = x, y, z
    game.particle_system_burst(system, pos, floor(clamp(strength, 1, 100)))
end

local function raise_dust(vehicle)
    local effects, speed = cfg.effects, math.abs(vehicle.speed)
    if speed < effects.dust_speed or band(vehicle.flags, FLAG.grounded) == 0 then return end
    if world.time - vehicle.last_dust < effects.dust_interval then return end
    vehicle.last_dust = world.time
    local o = vehicle.pos.o
    burst(effects.dust, o.x, o.y, world.ground(o.x, o.y) + 0.1, effects.dust_strength * math.min(1, speed / 10))
end

-- 冻结期间其他脚本可能移动了 prop；唤醒时若位置不同，以 prop 为准重新读取。
local function realign(vehicle)
    if not game.prop_instance_is_valid(vehicle.prop) then return M.unregister(vehicle.prop) end
    local pos = prop_pose(vehicle.prop)
    local o, known = pos.o, vehicle.pos.o
    if math.abs(o.x - known.x) + math.abs(o.y - known.y) + math.abs(o.z - known.z) > 0.05 then
        seed(vehicle, SEED.thaw, pos)
    end
end

local function play(vehicle, name, x, y, z)
    if world.time - vehicle.last_sound < cfg.sounds.min_interval then return end
    local sound = game.const[name]
    if not sound then return end
    vehicle.last_sound = world.time
    local pos = game.pos.new()
    pos.o.x, pos.o.y, pos.o.z = x, y, z
    game.play_sound_at_position(sound, pos)
end

---------------------------------------------------------------- 人与马

local nearby = {}   -- 每个人马 10 个数，跨帧复用

-- 把活动载具附近的人马报给 DLL，停稳休眠的车不会伤人，跳过。骑手由坐骑代表；站在车上的驾驶者不报。
local function report_agents()
    local settings = cfg.agents
    if not (settings and settings.enabled and native.agents) then return end
    local aboard = world.driven and world.aboard and world.player
    for _, vehicle in ipairs(world.list) do
        if band(vehicle.flags, FLAG.sleeping + FLAG.frozen + FLAG.disabled) == 0 then
            local count = 0
            for agent in game.agentsI(vehicle.pos, settings.radius) do
                local human = game.agent_is_human(agent)
                if agent ~= aboard and game.agent_is_alive(agent) and not (human and game.agent_get_horse(0, agent) >= 0) then
                    game.agent_get_position(REG_A, agent)
                    local pos, size = game.preg[REG_A], human and settings.human or settings.horse
                    local o, f, at = pos.o, pos.rot.f, count * 10
                    nearby[at + 1], nearby[at + 2], nearby[at + 3], nearby[at + 4] = agent, o.x, o.y, o.z
                    nearby[at + 5], nearby[at + 6] = f.x, f.y
                    nearby[at + 7], nearby[at + 8], nearby[at + 9], nearby[at + 10] = size[1], size[2], size[3], size[4]
                    count = count + 1
                end
            end
            check("agents", native.agents(vehicle.handle, nearby, count))
        end
    end
end

local function strike(vehicle, agent, speed, x, y, z)
    local settings = cfg.agents
    local last = world.struck[agent]
    if speed < settings.min_speed or (last and world.time - last < settings.interval) or not game.agent_is_alive(agent) then return end
    world.struck[agent] = world.time
    local human = game.agent_is_human(agent)
    local victim = human and agent or game.agent_get_rider(0, agent)   -- 坐骑的敌友看骑手
    local friendly = victim >= 0 and victim ~= world.player and game.agent_is_ally(victim)
    local damage = floor((speed - settings.min_speed) * settings.damage)
    if damage > 0 and not (friendly and not settings.hurt_allies) then
        -- 玩家驾驶时算玩家造成的；无人驾驶的车没有加害者，记在被撞者自己名下。
        game.agent_deliver_damage_to_agent(world.driven == vehicle and world.player or agent, agent, damage)
    end
    local animation = game.const[human and settings.human_animation or settings.horse_animation]
    if animation and game.agent_is_alive(agent) then game.agent_set_animation(agent, animation) end
    play(vehicle, human and settings.human_sound or settings.horse_sound, x, y, z)

    -- 沿车的去向推走，并偏向它所在的那一侧。
    local length = math.sqrt(vehicle.dx * vehicle.dx + vehicle.dy * vehicle.dy)
    if length < 1e-6 then return end
    local fx, fy = vehicle.dx / length, vehicle.dy / length
    game.agent_get_position(REG_A, agent)
    local o, at = game.preg[REG_A].o, vehicle.pos.o
    local side = (o.x - at.x) * fy - (o.y - at.y) * fx < 0 and -1 or 1
    world.pushed[agent] = {
        vx = fx * speed + fy * side * settings.push_side, vy = fy * speed - fx * side * settings.push_side,
        until_time = world.time + settings.push_time,
    }
end

-- 目标点在场景内且不在建筑里才推过去。
local function open_at(x, y)
    local scene = world.scene
    local ix, iy = (x - scene.x) / scene.spacing, (y - scene.y) / scene.spacing
    if ix < 1 or iy < 1 or ix > scene.nx - 2 or iy > scene.ny - 2 then return false end
    for _, box in ipairs(scene.boxes) do
        if ix > box.x1 - 1 and ix < box.x2 + 1 and iy > box.y1 - 1 and iy < box.y2 + 1 then return false end
    end
    return true
end

local function push_agents(dt)
    for agent, push in pairs(world.pushed) do
        game.agent_get_position(REG_A, agent)
        local pos = game.preg[REG_A]
        local x, y = pos.o.x + push.vx * dt, pos.o.y + push.vy * dt
        if world.time >= push.until_time or not game.agent_is_alive(agent) or not open_at(x, y) then
            world.pushed[agent] = nil
        else
            pos.o.x, pos.o.y, pos.o.z = x, y, world.ground(x, y)
            game.agent_set_position(agent, pos)
        end
    end
end

local function dispatch_events()
    local sounds = cfg.sounds
    while true do
        local kind, a, b, layer_b, impulse, rel_speed, value, x, y, z = native.poll()
        if not kind then return end
        local agent = layer_b == LAYER_AGENT and b or nil
        local vehicle, other = world.by_handle[a], not agent and world.by_handle[b] or nil
        if vehicle then
            if agent then
                strike(vehicle, agent, value, x, y, z)
            elseif kind == EVENT.collision then
                play(vehicle, impulse >= sounds.heavy_impulse and sounds.collision_heavy or sounds.collision_light, x, y, z)
                local effects, share = cfg.effects, math.min(1, impulse / cfg.effects.full_impulse)
                burst(effects.impact, x, y, z, effects.impact_strength * share)
                if other then burst(effects.debris, x, y, z, effects.debris_strength * share) end
            elseif kind == EVENT.overturned then
                M.control(vehicle.prop, 0, 0, 0)
                play(vehicle, sounds.overturned, x, y, z)
                burst(cfg.effects.impact, x, y, world.ground(x, y) + 0.2, cfg.effects.impact_strength)
            elseif kind == EVENT.recovered then
                play(vehicle, sounds.recovered, x, y, z)
            elseif kind == EVENT.thawed then
                realign(vehicle)
            elseif kind == EVENT.fault then
                log("integrity fault on prop", vehicle.prop, "consecutive", value)
            end
            local event = { type = kind, layer_b = layer_b, agent = agent, impulse = impulse, rel_speed = rel_speed, value = value, x = x, y = y, z = z }
            for _, listener in ipairs(listeners) do listener(EVENT_NAME[kind], vehicle, other, event) end
        end
    end
end

-- prop 被其他脚本移除后注销载具。静止的载具不写回，靠这里发现。
local function validate()
    for i = #world.list, 1, -1 do
        local prop = world.list[i].prop
        if not game.prop_instance_is_valid(prop) then M.unregister(prop) end
    end
end

local function tick()
    -- 任务计时器随暂停停走；被其他脚本重置时差值为负，这一帧按 0 处理。
    local now = game.store_mission_timer_a_msec(0)
    local dt = math.max(0, (now - world.last_ms) / 1000)
    world.last_ms = now
    world.time = world.time + dt
    world.frames = world.frames + 1

    if world.selftest then world.selftest(dt) else read_keys() end
    if world.time >= world.next_focus then
        world.next_focus = world.time + FOCUS_INTERVAL
        -- 驾驶时以车为中心，否则开出冻结半径的车会停在半路。
        game.agent_get_position(REG_A, world.player)
        local at = world.driven and world.driven.pos.o or game.preg[REG_A].o
        native.focus(at.x, at.y, at.z)
    end
    if not check("step", native.step(dt)) then return M.stop() end
    for i = #world.list, 1, -1 do write_back(world.list[i]) end  -- 写回时可能注销，倒序遍历
    report_agents()
    dispatch_events()
    push_agents(dt)
    for _, vehicle in ipairs(world.list) do raise_dust(vehicle) end
    drive_view(dt)
    if world.time >= world.next_validate then
        world.next_validate = world.time + VALIDATE_INTERVAL
        validate()
    end
    if cfg.debug and world.time >= world.next_report then
        world.next_report = world.time + 10
        local s = native.stats()
        log(string.format("t=%.0fs frames=%d vehicles=%d bodies=%d active=%d step_us avg=%.1f max=%.1f queue high=%d dropped=%d faults=%d lua_kb=%.0f",
            world.time, world.frames, s.vehicles, s.bodies, s.active, s.step_us_avg, s.step_us_max, s.events_high_water,
            s.events_dropped, s.faults, collectgarbage("count")))
    end
end

local function guarded(name, body)
    return function()
        local ok, message = pcall(body)
        if ok then
            if world then world.errors = 0 end
        else
            log("error in " .. name .. ":", message)
            if world then
                world.errors = world.errors + 1
                if world.errors >= MAX_ERRORS then
                    log("too many consecutive errors, physics stopped for this mission")
                    M.stop()
                end
            end
        end
        return false
    end
end

-- 在配置的任务模板上挂触发器。整个进程只挂一次，重复调用返回第一次的接口。
function M.attach()
    if package.loaded.vphys_game then
        log("attach() called again, keeping the first instance")
        return package.loaded.vphys_game
    end
    package.loaded.vphys_game = M
    local on_start = guarded("start", start)
    local on_stop = guarded("stop", stop)
    local on_tick = guarded("tick", function() if world then tick() end end)
    for _, template in ipairs(cfg.templates) do
        game.addTrigger(template, TI_BEFORE_MISSION_START, 0, 0, on_stop)
        game.addTrigger(template, TI_AFTER_MISSION_START, 0, 0, on_start)
        game.addTrigger(template, 0, 0, 0, on_tick)
    end
    log("attached to", table.concat(cfg.templates, ", "))
    return M
end

return M
