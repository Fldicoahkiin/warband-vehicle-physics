-- config/models.ini 里的每个模型在游戏里过一遍：生成 prop，落地停稳，再被囚车撞上。
-- 检查：能注册，停稳，写回引擎的位姿与 DLL 一致，被撞时有碰撞事件，没有熔断。
-- 当前模组没有的 prop 记一行后跳过；原版的模型在 Prophesy of Pendor 里也能测。
local M, world = E2E.M, E2E.world()
local player, ram = world.player, nil
for _, v in ipairs(world.list) do if v.type == "prison_cart" then ram = v end end
for _, v in ipairs(world.list) do if not ram and v.type == "cart" then ram = v end end
game.set_fixed_point_multiplier(100)
local X, Y = E2E.open_field(38)
E2E.place(player, X - 34, Y - 34, 0)
for id in game.agentsI() do if id ~= player then game.agent_fade_out(id) end end
for i, v in ipairs(world.list) do M.teleport(v.prop, E2E.pose(X - 36, Y - 20 + i * 7, 0.8, 0)) end

local kinds, skipped = {}, 0
for line in io.lines("e2e_models.txt") do
    if game.const["spr_" .. line] then kinds[#kinds + 1] = line else skipped = skipped + 1 E2E.log("SKIP", line, "not in this module") end
end

local n, phase, since, model, rest, hits, passed, failed = 0, "next", 0, nil, nil, 0, 0, 0
M.on_event(function(name, a, b) if name == "collision" and model and (a == model or b == model) and (a == ram or b == ram) then hits = hits + 1 end end)

local function verdict(ok, ...)
    if ok then passed = passed + 1 else failed = failed + 1 end
    E2E.log(ok and "PASS" or "FAIL", kinds[n], string.format(...))
    if model then M.unregister(model.prop) game.scene_prop_fade_out(model.prop, 0) end
    M.control(ram.prop, 0, 0, 0)
    M.teleport(ram.prop, E2E.pose(X - 36, Y, 0.8, 0))
    model, phase = nil, "next"
end

E2E.frame = function()
    local elapsed = world.time - since
    if phase == "next" then
        n = n + 1
        if not kinds[n] then
            E2E.logf("%d models tested, %d skipped", #kinds, skipped)
            return E2E.finish(passed, failed)
        end
        game.set_spawn_position(E2E.pose(X, Y, 1.5, 0, 6))
        game.spawn_scene_prop(game.const["spr_" .. kinds[n]])
        model = M.register(game.reg[0], kinds[n])
        hits, phase, since = 0, "rest", world.time
        if not model then verdict(false, "not registered") end
    elseif phase == "rest" and elapsed > 6 then
        local o = model.pos.o
        rest = { x = o.x, y = o.y, z = o.z }
        phase, since = "still", world.time
    elseif phase == "still" and elapsed > 1 then
        local o = model.pos.o
        game.prop_instance_get_position(121, model.prop)
        local shown = game.preg[121].o
        local moved = math.sqrt((o.x - rest.x) ^ 2 + (o.y - rest.y) ^ 2)
        local gap = math.sqrt((o.x - shown.x) ^ 2 + (o.y - shown.y) ^ 2 + (o.z - shown.z) ^ 2)
        if moved > 0.05 then return verdict(false, "still moving, %.2f m/s", moved) end
        if gap > 0.01 then return verdict(false, "engine pose differs by %.3f m", gap) end
        M.teleport(ram.prop, E2E.pose(o.x - 30, o.y, 0.1, -90), 7, 0, 0)
        phase, since = "ram", world.time
    elseif phase == "ram" then
        M.control(ram.prop, 1, 0, 0)
        if elapsed > 9 then
            local o, faults = model.pos.o, M.native.stats().faults
            local pushed = math.sqrt((o.x - rest.x) ^ 2 + (o.y - rest.y) ^ 2)
            verdict(hits > 0 and faults == 0, "pushed %.1f m, tilt %.0f, %d hits, %d faults", pushed, model.tilt, hits, faults)
        end
    end
end
