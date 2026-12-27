-- 示例载具：用 tools\add_vehicles.ps1 装好的模组运行（-Module vphys_vehicles）。
-- 检查：七台都注册成功；停着的货车挡得住玩家；玩家坐在车凳上开动货车，下车后恢复站立。
-- 挡人的一项由 run.ps1 发送真实的 W 键，让玩家走同一条路线两次，第一次没有车，第二次货车横在路上。
-- 玩家骑着马开始时（run.ps1 -Outfit 9，教学用的马，不要求骑术）只测挡马。
local M, world = E2E.M, E2E.world()
local player, KEY = world.player, { toggle = 0x4e, forward = 0x48 }
local names = { "wagon", "wedge", "ram", "tower", "flatbed", "log", "crate" }
local passed, failed = 0, 0
local function check(ok, ...)
    if ok then passed = passed + 1 else failed = failed + 1 end
    E2E.log(ok and "PASS" or "FAIL", string.format(...))
end

local own, missing = {}, {}
for _, v in ipairs(world.list) do own[v.type] = v end
for _, name in ipairs(names) do
    if not own["vphys_" .. name] then missing[#missing + 1] = name end
end
check(#missing == 0, "registered: %d of %d, missing %s", #names - #missing, #names, table.concat(missing, " "))
local wagon = own.vphys_wagon
if not wagon then return E2E.finish(passed, failed) end

local X, Y = E2E.open_field(24)
for i, v in ipairs(world.list) do M.teleport(v.prop, E2E.pose(X + 32 + i % 2 * 6, Y - 20 + i * 6, 0.7, 0)) end
local mounted = game.agent_get_horse(0, player) >= 0
for id in game.agentsI() do
    if id ~= player and id ~= game.agent_get_horse(0, player) then game.agent_fade_out(id) end
end

-- 模拟小键盘，走玩家自己的输入路径
local held, real_key = {}, game.key_is_down
game.key_is_down = function(key)
    if held[key] ~= nil then return held[key], 0 end
    return real_key(key)
end

local steps = {}
local function step(seconds, start, frame, done) steps[#steps + 1] = { seconds = seconds, start = start, frame = frame, done = done } end

---------------------------------------------------------------- 挡人和马

-- 玩家朝镜头的方向走。第一次记下走出的路线，第二次把车横放在这条路线 4 m 处，其余相同。
-- 车厢半宽 0.85 m：没有车时要走过 5 m，有车时停在 4 m 之前。
-- 只量沿路线方向走了多远：走到 7 m 左右时镜头有时会自己掉头，人随之往回走。
local from, route
for n, with_wagon in ipairs({ false, true }) do
    local farthest, inside
    step(2, function()
        M.teleport(wagon.prop, E2E.pose(X + 32, Y - 30, 0.7, 0))
        E2E.place(player, X, Y - 10, 0)
    end)
    step(1.5, function()
        local at = E2E.position(player)
        from, farthest, inside = { x = at.x, y = at.y }, 0, false
        if with_wagon and route then
            M.teleport(wagon.prop, E2E.pose(at.x + route.x * 4, at.y + route.y * 4, 0.7, math.deg(math.atan2(-route.x, route.y)) + 90))
        end
    end)
    step(8, function() E2E.log("CUSTOM walk", n) end, function()
        local at, p = E2E.position(player), wagon.pos
        local x, y, dx, dy = at.x - from.x, at.y - from.y, at.x - p.o.x, at.y - p.o.y
        local walked = math.sqrt(x * x + y * y)
        if not with_wagon and not route and walked > 4 then route = { x = x / walked, y = y / walked } end
        farthest = math.max(farthest, route and x * route.x + y * route.y or walked)
        local side, ahead = dx * p.rot.s.x + dy * p.rot.s.y, dx * p.rot.f.x + dy * p.rot.f.y
        if math.abs(side) < 0.7 and ahead > -1.7 and ahead < 1.1 then inside = true end
    end, function()
        local who = mounted and "horse" or "player"
        if with_wagon then
            check(route and not inside and farthest > 1 and farthest < 4, "the wagon 4 m ahead stops the %s after %.1f m", who, farthest)
        else
            check(farthest > 5, "without it the %s walks on: %.1f m", who, farthest)
        end
    end)
end

---------------------------------------------------------------- 上车、驾驶、下车

if not mounted then
    -- 沿 12 m 内起伏最小的方向开，免得上坡时车速不够
    local yaw, rise = 0, math.huge
    for try = 0, 345, 15 do
        local f, worst = { x = -math.sin(math.rad(try)), y = math.cos(math.rad(try)) }, 0
        for d = 2, 12, 2 do worst = math.max(worst, math.abs(world.ground(X + f.x * d, Y + f.y * d) - world.ground(X, Y))) end
        if worst < rise then yaw, rise = try, worst end
    end
    step(1.5, function()
        M.teleport(wagon.prop, E2E.pose(X, Y, 0.7, yaw))
        E2E.place(player, X + 2.5 * math.cos(math.rad(yaw)), Y + 2.5 * math.sin(math.rad(yaw)), yaw)
    end)
    step(0.3, function() held[KEY.toggle] = true end, nil, function() held[KEY.toggle] = false end)
    step(1.5, nil, nil, function()
        local at, s = E2E.position(player), { 0, 1.6, 0.79 }
        local o, r = wagon.pos.o, wagon.pos.rot
        local dx = at.x - (o.x + r.s.x * s[1] + r.f.x * s[2] + r.u.x * s[3])
        local dy = at.y - (o.y + r.s.y * s[1] + r.f.y * s[2] + r.u.y * s[3])
        local animation = game.agent_get_animation(0, player, 0)
        check(world.driven == wagon and animation == game.const.anim_vphys_sit, "seated: animation %d, expected %d", animation, game.const.anim_vphys_sit)
        check(dx * dx + dy * dy < 0.04, "at the seat: %.2f m off", math.sqrt(dx * dx + dy * dy))
    end)
    step(3, function() held[KEY.forward] = true end, nil, function()
        held[KEY.forward] = false
        check(wagon.speed > 3, "driving: %.1f m/s, the ground varies by %.1f m", wagon.speed, rise)
        check(game.agent_get_animation(0, player, 0) == game.const.anim_vphys_sit, "still seated while driving")
    end)
    step(2)
    step(0.3, function() held[KEY.toggle] = true end, nil, function() held[KEY.toggle] = false end)
    step(1.5, nil, nil, function()
        local animation = game.agent_get_animation(0, player, 0)
        local at, o = E2E.position(player), wagon.pos.o
        local away = math.sqrt((at.x - o.x) ^ 2 + (at.y - o.y) ^ 2)
        check(not world.driven and animation ~= game.const.anim_vphys_sit, "standing after getting off: animation %d, %.1f m from the wagon", animation, away)
    end)
end

local n, since = 0, 0
E2E.frame = function()
    local s = steps[n]
    if s and world.time - since < s.seconds then return s.frame and s.frame() end
    if s and s.done then s.done() end
    n, since = n + 1, world.time
    s = steps[n]
    if not s then return E2E.finish(passed, failed) end
    if s.start then s.start() end
end
