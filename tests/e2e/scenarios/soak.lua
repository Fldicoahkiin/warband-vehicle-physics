-- 长时间运行：14 台车随机行驶、互撞、撞人马，玩家反复上下车。时长由 run.ps1 的 -Seconds 决定。
-- 检查：没有异常保护，没有丢事件，位置和朝向与速度始终是有限值。每分钟写一行统计。
local M, world = E2E.M, E2E.world()
local player, seconds = world.player, E2E.case.seconds
math.randomseed(11)
local X, Y = E2E.open_field(24)
for i = #world.list + 1, 14 do
    game.set_spawn_position(E2E.pose(X + (i % 4) * 7 - 12, Y + math.floor(i / 4) * 8 - 12, 0.7, 0))
    game.spawn_scene_prop(game.const.spr_cart)
    M.register(game.reg[0], "cart")
end
E2E.place(player, X, Y - 16, 0)

-- 模拟小键盘，走玩家自己的输入路径。
local KEY = { toggle = 0x4e, forward = 0x48, left = 0x4b, right = 0x4d, reset = 0x52 }
local held, real_key = {}, game.key_is_down
game.key_is_down = function(key)
    if held[key] ~= nil then return held[key], 0 end
    return real_key(key)
end
local function chance(p) return math.random() < p end

local seen, bad, rides, last_driven = {}, 0, 0, nil
M.on_event(function(name, _, _, event)
    seen[name] = (seen[name] or 0) + 1
    if event.agent then seen.agent = (seen.agent or 0) + 1 end
end)

local function finite(v) return v == v and math.abs(v) < 1e6 end

local function drive_everything()
    for _, v in ipairs(world.list) do
        if v ~= world.driven then
            if v.tilt > 60 then M.reset(v.prop) end
            M.control(v.prop, chance(0.85) and 1 or -1, math.random() * 2 - 1, 0)
        end
    end
    -- 开远了的车放回玩家身边，让撞击持续发生
    local at = E2E.position(player)
    for _, v in ipairs(world.list) do
        local o = v.pos.o
        if v ~= world.driven and (o.x - at.x) ^ 2 + (o.y - at.y) ^ 2 > 3600 then
            M.teleport(v.prop, E2E.pose(at.x + math.random(-20, 20), at.y + math.random(-20, 20), 0.3, math.random() * 360))
        end
    end
    held[KEY.toggle], held[KEY.forward] = chance(0.12), chance(0.9)
    held[KEY.left], held[KEY.right], held[KEY.reset] = chance(0.3), chance(0.3), chance(0.05)
end

local function gather_agents()
    for id in game.agentsI() do
        if id ~= player and game.agent_is_human(id) and game.agent_is_alive(id) then
            local o = world.list[math.random(#world.list)].pos.o
            pcall(E2E.send, id, o.x + math.random(-4, 4), o.y + math.random(-4, 4))
        end
    end
end

local began, next_drive, next_gather, next_report = world.time, 0, 0, world.time + 60
E2E.frame = function()
    local now, stats = world.time, M.native.stats()
    if world.driven ~= last_driven then
        if world.driven then rides = rides + 1 end
        last_driven = world.driven
    end
    for _, v in ipairs(world.list) do
        local o = v.pos.o
        if not (finite(o.x) and finite(o.y) and finite(o.z) and finite(v.speed)) then bad = bad + 1 end
    end
    if now >= next_drive then
        next_drive = now + 0.8
        drive_everything()
    end
    if now >= next_gather then
        next_gather = now + 5
        gather_agents()
    end
    local done = now - began >= seconds
    if now >= next_report or done then
        next_report = now + 60
        E2E.logf(
            "t=%.0f collisions=%d agents=%d overturned=%d recovered=%d rides=%d faults=%d dropped=%d not_finite=%d lua_kb=%.0f",
            now - began,
            seen.collision or 0,
            seen.agent or 0,
            seen.overturned or 0,
            seen.recovered or 0,
            rides,
            stats.faults,
            stats.events_dropped,
            bad,
            collectgarbage("count")
        )
    end
    if done then
        game.key_is_down = real_key
        local checks = { stats.faults == 0, stats.events_dropped == 0, bad == 0, (seen.collision or 0) > 0 }
        local passed = 0
        for _, ok in ipairs(checks) do
            if ok then passed = passed + 1 end
        end
        E2E.finish(passed, #checks - passed)
    end
end
