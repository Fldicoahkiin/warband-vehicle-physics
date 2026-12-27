-- 用模拟的 game 表在普通 LuaJIT 里运行游戏脚本，验证注册、写回、事件、防抖与资源清理。
-- 用法：在 lua/ 目录下运行 luajit ../tests/game_script_test.lua <动态库路径> <vphys.ini 路径>
VPHYS_LIBRARY, VPHYS_INI = arg[1], arg[2]

local failures = 0
local function expect(condition, label, detail)
    if not condition then failures = failures + 1 end
    print(string.format("  %s  %s   | %s", condition and "PASS" or "FAIL", label, tostring(detail)))
end

---------------------------------------------------------------- 模拟的引擎

local function vec(x, y, z) return { x = x, y = y, z = z } end
local function copy(p)
    local r = p.rot
    return setmetatable({ o = vec(p.o.x, p.o.y, p.o.z), rot = { s = vec(r.s.x, r.s.y, r.s.z), f = vec(r.f.x, r.f.y, r.f.z), u = vec(r.u.x, r.u.y, r.u.z) } },
        getmetatable(p))
end
local pos_methods = {}
function pos_methods.rotZ(self, degrees)
    local c, s = math.cos(math.rad(degrees)), math.sin(math.rad(degrees))
    local a, b = self.rot.s, self.rot.f
    self.rot.s = vec(a.x * c + b.x * s, a.y * c + b.y * s, a.z * c + b.z * s)
    self.rot.f = vec(b.x * c - a.x * s, b.y * c - a.y * s, b.z * c - a.z * s)
end
function pos_methods.rotX() end

local engine = { props = {}, ms = 0, keys = {}, walk_speed = 100, sounds = {}, writes = 0, invalid_writes = 0, multiplier = 100, multiplayer = false, player = 7, triggers = {}, next_prop = 100, bursts = {}, camera_mode = 0, agents = {}, damage = {}, animations = {} }
local registers = {}
game = {
    const = { spr_cart = 453, snd_hit_wood_wood = 1, snd_shield_broken = 2, snd_body_fall_big = 3,
        psys_game_hoof_dust = 4, psys_dummy_smoke = 5, psys_dummy_straw = 6,
        snd_blunt_hit = 7, snd_neigh = 8, anim_strike_fall_back_rise = 440, anim_horse_rear = 559 },
    reg = {},
    preg = setmetatable({}, { __index = function(_, k) return copy(registers[k]) end, __newindex = function(_, k, v) registers[k] = copy(v) end }),
    pos = { new = function() return setmetatable({ o = vec(0, 0, 0), rot = { s = vec(1, 0, 0), f = vec(0, 1, 0), u = vec(0, 0, 1) } }, { __index = pos_methods }) end },
}
local function wall(x, y) return x >= 60 and x <= 64 and y >= 20 and y <= 90 end
local function ground(x, y) return wall(x, y) and 4 or 1 end
function game.game_in_multiplayer_mode() return engine.multiplayer, 0 end
function game.get_player_agent_no() return engine.player, 0 end
function game.store_mission_timer_a_msec() return engine.ms, 0 end
function game.set_fixed_point_multiplier(m) engine.multiplier = m end
function game.position_get_x(_, r) return registers[r].o.x * engine.multiplier, 0 end
function game.get_scene_boundaries(a, b)
    registers[a], registers[b] = game.pos.new(), game.pos.new()
    registers[a].o, registers[b].o = vec(0, 0, 0), vec(120, 100, 0)
end
function game.position_get_distance_to_terrain(_, r) return (registers[r].o.z - 1) * engine.multiplier, 0 end
function game.position_set_z_to_ground_level(r) registers[r].o.z = ground(registers[r].o.x, registers[r].o.y) end
function game.agent_get_position(r, agent)
    registers[r] = game.pos.new()
    local other = engine.agents[agent]
    if other then registers[r].o = vec(other.x, other.y, other.z or 1) return end
    registers[r].o = engine.player_at and vec(engine.player_at.x, engine.player_at.y, engine.player_at.z) or vec(engine.player_x or 30, 40, 1)
end
function game.agent_set_position(agent, p)
    local other = engine.agents[agent]
    if other then other.x, other.y, other.z = p.o.x, p.o.y, p.o.z return end
    engine.player_at = vec(p.o.x, p.o.y, p.o.z)
end
function game.agent_is_alive(agent) return not engine.dead and not (engine.agents[agent] or {}).dead, 0 end
function game.agent_get_horse(_, agent)
    if engine.agents[agent] then return engine.agents[agent].horse or -1, 0 end
    return engine.horse or -1, 0
end
function game.agent_get_rider(_, agent) return engine.agents[agent].rider or -1, 0 end
function game.agent_is_human(agent) return agent == engine.player or engine.agents[agent].human == true, 0 end
function game.agent_is_ally(agent) return engine.agents[agent].ally == true, 0 end
function game.agent_deliver_damage_to_agent(by, agent, damage)
    engine.damage[#engine.damage + 1] = { by = by, agent = agent, damage = damage }
end
-- 与引擎一致：站立动作优先级为 0，换不掉正在播放的座位动作
function game.agent_set_animation(agent, animation)
    if engine.animations[agent] == game.const.anim_sit and animation == game.const.anim_stand_unarmed then return end
    engine.animations[agent] = animation
end
function game.agent_cancel_current_animation(agent) engine.animations[agent] = nil end
function game.agent_get_animation(_, agent) return engine.animations[agent] or 0, 0 end
function game.agentsI(pos, radius)
    local found, i = {}, 0
    for id, a in pairs(engine.agents) do
        if (a.x - pos.o.x) ^ 2 + (a.y - pos.o.y) ^ 2 < radius * radius then found[#found + 1] = id end
    end
    if engine.player_at and engine.riding_listed then found[#found + 1] = engine.player end
    return function() i = i + 1 return found[i] end
end
function game.particle_system_burst(system, _, strength) engine.bursts[system] = math.max(engine.bursts[system] or 0, strength) end
function game.prop_instance_get_position(r, prop) registers[r] = copy(engine.props[prop]) end
function game.prop_instance_set_position(prop, p)
    if not engine.props[prop] then engine.invalid_writes = engine.invalid_writes + 1; return end
    engine.props[prop] = copy(p); engine.writes = engine.writes + 1
end
function game.prop_instance_is_valid(prop) return engine.props[prop] ~= nil, 0 end
function game.set_spawn_position(p) engine.spawn = copy(p) end
function game.spawn_scene_prop()
    engine.next_prop = engine.next_prop + 1
    engine.props[engine.next_prop], game.reg[0] = engine.spawn, engine.next_prop
end
function game.propInstI() local done = false; return function() if not done and engine.placed then done = true; return engine.placed end end end
function game.key_is_down(key) return engine.keys[key] == true, 0 end
function game.agent_get_speed_modifier() return engine.walk_speed, 0 end
function game.agent_set_speed_modifier(agent, percent) if agent == engine.player then engine.walk_speed = percent end end
function game.play_sound_at_position(sound) engine.sounds[#engine.sounds + 1] = sound end
function game.display_message(text) engine.message = text end
function game.mission_cam_set_mode(mode) engine.camera_mode = mode end
function game.mission_cam_set_position(p) engine.camera = copy(p) end
function game.addTrigger(_, time, _, _, callback) engine.triggers[time] = callback end

local function frames(seconds, each)
    for _ = 1, math.floor(seconds * 75) do
        engine.ms = engine.ms + 1000 / 75
        engine.triggers[0]()
        if each then each() end
    end
end
local function begin_mission()
    engine.triggers[-19]()
    engine.props, engine.ms = {}, 0
    if engine.placed then engine.props[engine.placed] = game.pos.new(); engine.props[engine.placed].o = vec(90, 50, 1.2) end
    engine.triggers[-20]()
end

---------------------------------------------------------------- 测试

-- 模组文件按需替换，其余照常读写。
local module_files = {}
local open_file = io.open
function io.open(path, mode)
    local text = module_files[path]
    if not text then return open_file(path, mode) end
    return { read = function() return text end, lines = function() return text:gmatch("[^\r\n]+") end, close = function() end }
end

-- dofile 也按需替换，用来提供导出的 vphys_vehicles.lua
local load_file = dofile
function dofile(path)
    if module_files[path] then return assert(loadstring(module_files[path]))() end
    return load_file(path)
end

-- 每次都当作新启动的游戏
local function load_game()
    package.loaded.vphys_game = nil
    return dofile("vphys_game.lua")
end

print("[prop flags]")
local function message_with(files)
    module_files, engine.message = files, nil
    load_game().attach()
    engine.triggers[-20]()
    return tostring(engine.message)
end
local plain, flagged = "spr_barrel 0 0 barrel bo_barrel 0\r\nspr_cart 0 0 cart bo_cart 0\r\n", "spr_cart 65536 0 cart bo_cart 0\r\n"
local text = message_with { ["../scene_props.txt"] = plain }
expect(text:find("spr_cart") and not text:find("spr_barrel"), "warns about a vehicle prop without sokf_moveable", text)
text = message_with { ["../scene_props.txt"] = flagged }
expect(not text:find("pass through"), "accepts a flagged prop", text)
text = message_with { ["../scene_props.txt"] = plain, ["../module.ini"] = "a = 1\r\ndisable_moveable_flag_optimization = 1\r\n" }
expect(not text:find("pass through"), "accepts the module-wide setting", text)
text = message_with { ["../scene_props.txt"] = plain, ["../module.ini"] = "disable_moveable_flag_optimization = 0\r\n" }
expect(text:find("spr_cart"), "warns when the module-wide setting is off", text)
module_files = {}

local game_script = load_game()
game_script.attach()
expect(dofile("vphys_game.lua").attach() == game_script, "a second attach returns the first instance", "")

print("[start]")
engine.placed = 12
begin_mission()
expect(#game_script.vehicles() == 3, "registers the placed prop and two demo carts", #game_script.vehicles())
expect(engine.multiplier == 100, "restores the module's fixed point multiplier", engine.multiplier)
local stats = game_script.native.stats()
expect(stats.statics == 1, "merges the wall into one static box", stats.statics)

engine.player_at = vec(56, 20, 1)
begin_mission()
local blocked
for _, vehicle in ipairs(game_script.vehicles()) do
    local o = engine.props[vehicle.prop].o
    if vehicle.prop ~= engine.placed and o.x > 57 and o.x < 67 then blocked = o.x end
end
expect(#game_script.vehicles() == 3 and not blocked, "demo carts keep clear of the wall", blocked)
engine.player_at = nil
begin_mission()

print("[settle]")
frames(4)
local cart = game_script.vehicles()[1]
expect(math.abs(engine.props[cart.prop].o.z - 1.66) < 0.05, "prop rests on the ground", engine.props[cart.prop].o.z)
local writes = engine.writes
frames(1)
expect(engine.writes == writes, "sleeping vehicles are not written back", engine.writes - writes)

print("[pause]")
local before = engine.props[cart.prop].o
game_script.control(cart.prop, 1, 0, 0)
for _ = 1, 100 do engine.triggers[0]() end
expect(engine.props[cart.prop].o.y == before.y and engine.props[cart.prop].o.z == before.z, "nothing moves while the mission timer is stopped", engine.props[cart.prop].o.y)

print("[drive]")
frames(3)
expect(engine.props[cart.prop].o.y < 45, "throttle moves the prop", engine.props[cart.prop].o.y)
game_script.control(cart.prop, 0 / 0, "x", nil)
expect(cart.throttle == 0 and cart.steer == 0 and cart.brake == 0, "invalid input becomes zero", cart.throttle)

print("[keys]")
local config = dofile("vphys_config.lua")
local keys, letters = config.keys, config.foot_keys
engine.keys[keys.toggle] = true
frames(0.1)
engine.keys = { [keys.forward] = true }
frames(2)
local moved
for _, vehicle in ipairs(game_script.vehicles()) do if vehicle.throttle == 1 then moved = vehicle end end
expect(moved and moved ~= cart and moved.speed > 2, "nearest cart takes keyboard input", moved and moved.speed)
expect(engine.walk_speed == 0, "the driver does not walk on the cart", engine.walk_speed)
expect(engine.message and engine.message:find("steer"), "boarding shows the keys", engine.message)
engine.keys = { [letters.backward] = true, [letters.right] = true }
frames(0.1)
expect(moved.throttle == -1 and moved.steer == 1, "W/A/S/D drive as well", moved.throttle)
engine.keys = { [keys.forward] = true }
frames(2)
local rider, seat = engine.player_at, moved.pos.o
expect(rider and math.abs(rider.x - seat.x) + math.abs(rider.y - seat.y) < 0.6 and rider.z > seat.z, "the player rides on the cart", rider and rider.z - seat.z)
local behind = (engine.camera.o.x - seat.x) * moved.pos.rot.f.x + (engine.camera.o.y - seat.y) * moved.pos.rot.f.y
expect(engine.camera_mode == 1 and behind * moved.heading < -8, "the camera follows from behind", behind)
expect((engine.bursts[4] or 0) > 0, "moving wheels raise dust", engine.bursts[4])
engine.keys = {}
frames(0.1)
engine.keys[keys.toggle] = true
frames(0.1)
engine.keys = {}
expect(engine.camera_mode == 0 and moved.throttle == 0 and math.abs(engine.player_at.x - moved.pos.o.x) > 1, "releasing puts the player beside the cart", engine.player_at.x - moved.pos.o.x)
expect(engine.walk_speed == 100, "getting off restores the walking speed", engine.walk_speed)
engine.player_at = nil

print("[crash]")
local events = {}
game_script.on_event(function(name, vehicle, other) events[#events + 1] = { name = name, vehicle = vehicle, other = other } end)
local target, ram = game_script.vehicles()[2], game_script.vehicles()[3]
local at = game.pos.new()
at:rotZ(90)
at.o = vec(30, 60, 1.1)
game_script.teleport(target.prop, at)
at = game.pos.new()
at:rotZ(180)
at.o = vec(30, 50, 1.1)
game_script.teleport(ram.prop, at, 0, 13, 0)
engine.sounds = {}
local spread = 0
frames(3, function()
    local shown, state = engine.props[target.prop], target.pos
    spread = math.max(spread, math.abs(shown.rot.u.z - state.rot.u.z))
end)
local seen = {}
for _, event in ipairs(events) do seen[event.name] = (seen[event.name] or 0) + 1 end
expect(seen.collision and seen.overturned, "collision and overturn reach Lua", (seen.collision or 0) .. ", " .. (seen.overturned or 0))
expect(#engine.sounds >= 2, "sounds played", #engine.sounds)
expect(engine.bursts[5] and engine.bursts[6], "impacts throw dust and splinters", engine.bursts[5])
expect(target.tilt > 65 and spread == 0, "overturned pose is written to the prop", target.tilt)
engine.player_at = vec(target.pos.o.x + 1, target.pos.o.y, 1)
engine.keys = { [keys.toggle] = true, [keys.forward] = true }
frames(0.1)
expect(target.throttle == 0, "an overturned cart is not taken over", target.throttle)
game_script.drive(nil)
engine.player_at = vec(target.pos.o.x + 1, target.pos.o.y, 1)
engine.keys = { [keys.reset] = true }
frames(0.1)
engine.keys = {}
frames(2)
expect(target.tilt < 5, "the reset key rights the nearest cart", target.tilt)
local recovered = 0
for _, event in ipairs(events) do if event.name == "recovered" then recovered = recovered + 1 end end
expect(recovered == 1, "righting it reports the recovery to Lua", recovered)
engine.player_at = nil

print("[freeze]")
engine.player_x = 330
frames(1)
expect(bit.band(cart.flags, game_script.FLAG.frozen) ~= 0, "far vehicles freeze", cart.flags)
engine.props[cart.prop].o = vec(80, 70, 1.7)
engine.player_x = 30
frames(3)
expect(bit.band(cart.flags, game_script.FLAG.frozen) == 0 and math.abs(cart.pos.o.x - 80) < 0.1, "thawing realigns to a prop moved meanwhile", cart.pos.o.x)

print("[mounted]")
engine.horse, engine.player_at = 9, vec(cart.pos.o.x + 5, cart.pos.o.y, 1)
local saddle = engine.player_at
engine.keys = { [keys.toggle] = true }
frames(0.1)
engine.keys = { [keys.forward] = true }
frames(2)
expect(cart.speed > 2 and engine.player_at == saddle, "a mounted player drives without leaving the saddle", cart.speed)
engine.keys = { [letters.forward] = true }
frames(0.1)
expect(cart.throttle == 0 and engine.walk_speed == 100, "on horseback W/A/S/D stay with the horse", cart.throttle)
engine.keys = { [keys.forward] = true }
frames(0.1)
engine.horse = nil
frames(0.5)
expect(cart.throttle == 1 and engine.player_at == saddle, "losing the horse does not move the player to the cart", engine.player_at.x - saddle.x)
engine.keys = { [keys.toggle] = true }
frames(0.1)
engine.keys = {}
frames(0.1)
expect(cart.throttle == 0 and engine.camera_mode == 0 and engine.player_at == saddle, "releasing a cart never boarded leaves the player in place", engine.player_at.x - saddle.x)
engine.player_at = nil

print("[driver]")
game_script.drive(cart.prop)
frames(0.2)
expect(engine.camera_mode == 1, "a script can put the player on a cart", engine.camera_mode)
engine.dead = true
frames(0.1)
expect(engine.camera_mode == 0, "the camera returns when the driver dies", engine.camera_mode)
engine.keys = { [keys.toggle] = true }
frames(0.1)
expect(engine.camera_mode == 0, "a dead player cannot take a cart", engine.camera_mode)
engine.dead, engine.keys = false, {}
frames(0.1)
game_script.drive(cart.prop)
frames(0.1)
game_script.stop()
expect(engine.camera_mode == 0 and not game_script.running(), "stopping mid-mission returns the camera", engine.camera_mode)
engine.player_at = nil
begin_mission()
cart, ram = game_script.vehicles()[1], game_script.vehicles()[3]

print("[agents]")
local function drive_into(agents, speed)
    engine.agents, engine.damage, engine.animations = agents, {}, {}
    local from = game.pos.new()
    from:rotZ(180)
    from.o = vec(30, 60, 1.1)
    game_script.teleport(ram.prop, from, 0, speed, 0)
    game_script.drive(ram.prop)
    frames(1)
    local hits = {}
    for _, hit in ipairs(engine.damage) do hits[hit.agent] = hit end
    game_script.drive(nil)
    engine.agents, engine.player_at, engine.riding_listed = {}, nil, nil
    return hits, engine.animations
end
engine.player_at, engine.riding_listed = vec(30, 60, 1), true
local enemy, ally, horse = { x = 29.5, y = 65, human = true }, { x = 30.5, y = 65, human = true, ally = true }, { x = 30, y = 67, rider = 23 }
local hits, animations = drive_into({ [20] = enemy, [21] = ally, [22] = horse, [23] = { x = 30, y = 67, human = true, horse = 22 } }, 10)
expect(hits[20] and hits[20].by == engine.player and hits[20].damage > 40, "an enemy in the way is hurt by the driver", hits[20] and hits[20].damage)
expect(not hits[21] and animations[21] == 440, "an ally is knocked down but not hurt", animations[21])
expect(hits[22] and not hits[23] and animations[22] == 559, "a rider is hit through the horse, once", #engine.damage)
expect(not hits[engine.player], "the driver is not hit", hits[engine.player])
expect(math.abs(enemy.x - 30) > 1.4 and enemy.y > 65, "people are pushed out of the way", enemy.x - 30)
hits = drive_into({ [20] = { x = 30, y = 64, human = true } }, 2)
expect(not next(hits), "a slow cart hurts nobody", next(hits))
engine.agents, engine.damage = { [20] = { x = ram.pos.o.x, y = ram.pos.o.y - 9, rider = 23 }, [23] = { x = 0, y = 0, human = true, horse = 20 } }, {}
game_script.control(ram.prop, 0, 0, 1)
frames(3)
frames(1, function() engine.agents[20].y = math.min(engine.agents[20].y + 8 / 75, ram.pos.o.y - 3.55) end)
expect(#engine.damage == 0, "charging a parked cart hurts nobody", #engine.damage)
engine.agents, engine.player_at = {}, nil

print("[thrown]")
local broadside = game.pos.new()
broadside:rotZ(90)
broadside.o = vec(30, 60, 1.1)
target, ram = game_script.vehicles()[2], game_script.vehicles()[3]
game_script.teleport(target.prop, broadside)
game_script.drive(target.prop)
local ramming = game.pos.new()
ramming:rotZ(180)
ramming.o = vec(30, 50, 1.1)
game_script.teleport(ram.prop, ramming, 0, 13, 0)
engine.agents, engine.damage, engine.riding_listed = {}, {}, true
local landed, landed_from
frames(3, function()
    if not landed and engine.camera_mode == 0 then landed, landed_from = engine.player_at, vec(target.pos.o.x, target.pos.o.y, 0) end
end)
local apart = landed and math.sqrt((landed.x - landed_from.x) ^ 2 + (landed.y - landed_from.y) ^ 2) or 0
expect(landed and apart > 2, "a driver thrown off lands clear of the cart", apart)
expect(landed and landed.y < landed_from.y, "on the side it is not rolling towards", landed and landed.y - landed_from.y)
expect(#engine.damage == 0, "and is not run over by it", #engine.damage)
engine.riding_listed, engine.player_at = nil, nil

print("[old library]")
local native_agents = game_script.native.agents
game_script.native.agents = nil
begin_mission()
engine.player_at = vec(30, 40, 1)
frames(1)
expect(game_script.running(), "physics keeps running without vp_agents_test", game_script.running())
game_script.native.agents, engine.player_at = native_agents, nil
begin_mission()
cart, ram = game_script.vehicles()[1], game_script.vehicles()[3]

print("[mixed]")
game.const.spr_prison_cart, game.const.spr_winery_wine_cart_small_empty = 454, 455
local placed = engine.placed
engine.placed = nil
begin_mission()
local by_type = {}
for _, vehicle in ipairs(game_script.vehicles()) do by_type[vehicle.type] = by_type[vehicle.type] or vehicle end
local big, small = by_type.prison_cart, by_type.handcart
expect(#game_script.vehicles() == 4 and big and small, "the demo adds a prison cart, a handcart and two carts", #game_script.vehicles())
game_script.drive(big.prop)
frames(1)
expect(math.abs(engine.player_at.z - big.pos.o.z - 3.15) < 0.05, "the driver uses the prison cart's own seat", engine.player_at.z - big.pos.o.z)
local reach = math.sqrt((engine.camera.o.x - big.pos.o.x) ^ 2 + (engine.camera.o.y - big.pos.o.y) ^ 2)
expect(math.abs(reach - 13) < 0.5, "and its own camera distance", reach)
game_script.drive(nil)
for i, vehicle in ipairs(game_script.vehicles()) do
    if vehicle ~= big and vehicle ~= small then
        local aside = game.pos.new()
        aside.o = vec(70 + i * 6, 80, 1.8)
        game_script.teleport(vehicle.prop, aside)
    end
end
local function meet(ram_vehicle, target_vehicle)
    local from, to = game.pos.new(), game.pos.new()
    from.o, to.o = vec(30, 40, 1.1), vec(30, 52, 1.1)
    to:rotZ(180)
    game_script.teleport(target_vehicle.prop, to)
    game_script.teleport(ram_vehicle.prop, from, 0, 10, 0)
    frames(3)
    return target_vehicle.pos.o.y - 52
end
local shoved, stopped = meet(big, small), meet(small, big)
expect(shoved > 5 and stopped < 0.3, "the heavy one shoves the light one and not the other way round", string.format("%.2f m, %.2f m", shoved, stopped))
game.const.spr_prison_cart, game.const.spr_winery_wine_cart_small_empty, engine.player_at, engine.placed = nil, nil, nil, placed
begin_mission()
cart, ram = game_script.vehicles()[1], game_script.vehicles()[3]

print("[lifecycle]")
game_script.control(ram.prop, 1, 0, 0)
frames(0.5)
engine.props[ram.prop] = nil
frames(2)
expect(engine.invalid_writes == 0, "a removed prop is never written", engine.invalid_writes)
expect(#game_script.vehicles() == 2, "removed prop is unregistered", #game_script.vehicles())
for _ = 1, 20 do begin_mission(); frames(0.2) end
stats = game_script.native.stats()
expect(stats.vehicles == 3 and stats.bodies == 9, "20 restarts leave no extra bodies", stats.bodies)
engine.multiplayer = true
begin_mission()
expect(not game_script.running(), "refuses multiplayer missions", game_script.running())
engine.multiplayer, engine.player = false, -1
begin_mission()
expect(not game_script.running(), "refuses missions without a player", game_script.running())
engine.player = 7
begin_mission()
engine.triggers[-19]()
expect(not game_script.running() and game_script.native.stats() == nil, "mission restart releases the world", game_script.running())

print("[custom vehicles]")
module_files = { ["vphys_vehicles.lua"] = [[return {
    vehicles = { spr_cart = "wagon" },
    drive = { wagon = { seat = { 0, 1.6, 0.8 }, animation = "anim_sit", distance = 5 } },
    demo = { props = { "spr_cart" }, count = 1 },
}]] }
game.const.anim_sit, game.const.anim_stand_unarmed = 551, 7
engine.placed, engine.player_at, engine.animations = nil, nil, {}
game_script = load_game()
game_script.attach()
begin_mission()
local wagon = game_script.vehicles()[1]
expect(#game_script.vehicles() == 1 and wagon.type == "wagon", "exported vehicles join the config", #game_script.vehicles())
game_script.drive(wagon.prop)
frames(1)
expect(engine.animations[engine.player] == 551, "the driver takes the pose of the seat", engine.animations[engine.player])
engine.animations[engine.player] = 7
frames(0.1)
expect(engine.animations[engine.player] == 551, "the pose is set again when the engine replaces it", engine.animations[engine.player])
game_script.drive(nil)
expect(engine.animations[engine.player] == 7, "getting off stands the player up", engine.animations[engine.player])

print(failures == 0 and "OK" or "FAILED: " .. failures)
os.exit(failures == 0 and 0 or 1)
