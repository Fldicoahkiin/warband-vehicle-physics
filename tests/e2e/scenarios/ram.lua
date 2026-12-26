-- 马车以 10 m/s 撞站定的步兵和骑手，各三次。检查：车没有被人马挡停，被撞的一方受伤。
local M, world = E2E.M, E2E.world()
local player, cart = world.player, nil
for _, v in ipairs(world.list) do
    if v.type == "cart" then
        cart = v
        break
    end
end
game.set_fixed_point_multiplier(100)
local X, Y = E2E.open_field(24)

local foot, riders = {}, {}
for id in game.agentsI() do
    if id ~= player and game.agent_is_human(id) and game.agent_is_alive(id) then
        local horse = game.agent_get_horse(0, id)
        if game.agent_is_ally(id) then
            game.agent_fade_out(id)
            if horse >= 0 then game.agent_fade_out(horse) end
        elseif horse >= 0 then
            riders[#riders + 1] = { id = id, body = horse }
        else
            foot[#foot + 1] = { id = id, body = id }
        end
    end
end

local function take(list)
    for i, q in ipairs(list) do
        if game.agent_is_alive(q.id) and game.agent_is_alive(q.body) then return table.remove(list, i) end
    end
end

local trials = { foot, riders, foot, riders, foot, riders }
local n, phase, since, target, hit, before, health, passed, failed = 0, "next", 0, nil, nil, 0, 0, 0, 0
M.on_event(function(name, vehicle, _, event)
    if phase == "run" and name == "collision" and vehicle == cart and target and event.agent == target.body and not hit and event.value > 3 then
        hit, before = world.time, event.value
    end
end)

-- 找不到目标算失败，否则没有骑兵的战斗也会显示通过
local function miss()
    failed = failed + 1
    E2E.logf("FAIL trial %d: no target left", n)
end
local function launch(speed) M.teleport(cart.prop, E2E.pose(X, Y - 12, 0.7, 180), 0, speed, 0) end

E2E.frame = function()
    local elapsed = world.time - since
    if phase == "next" then
        n = n + 1
        if not trials[n] then return E2E.finish(passed, failed) end
        target = take(trials[n])
        if not target then return miss() end
        hit = nil
        game.agent_set_hit_points(target.body, 100, 0)
        E2E.place(player, X - 20, Y, -90)
        for _, v in ipairs(world.list) do
            if v ~= cart then M.teleport(v.prop, E2E.pose(X - 20, Y - 20, 0.7, 0)) end
        end
        launch(0)
        phase, since = "stand", world.time
    elseif phase == "stand" then
        E2E.place(target.id, X, Y, 180, 0)
        if elapsed > 1.2 then
            health = E2E.health(target.body)
            launch(10)
            phase, since = "run", world.time
        end
    elseif phase == "run" then
        if not hit and elapsed < 2.5 then return E2E.place(target.id, X, Y, 180, 0) end
        if hit and world.time - hit < 0.15 then return end
        local after = game.agent_is_alive(target.body) and E2E.health(target.body) or 0
        local speed = math.abs(cart.speed)
        local ok = hit and speed > before * 0.8 and after < health
        if ok then
            passed = passed + 1
        else
            failed = failed + 1
        end
        E2E.logf("%s trial %d: %.1f -> %.1f m/s, health %d -> %d", ok and "PASS" or "FAIL", n, before, speed, health, after)
        phase, since = "rest", world.time
    elseif elapsed > 1.5 then
        M.control(cart.prop, 0, 0, 0)
        phase = "next"
    end
end
