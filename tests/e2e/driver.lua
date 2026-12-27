-- 实战测试的游戏内驱动。只装进 run.ps1 建出来的测试模组，不随发布包分发。
-- 跳过建角，落到大地图后按 e2e_case.lua 遭遇敌人，进入战斗后执行指定场景脚本。
--
-- 全局表 E2E 供场景脚本使用：
--   E2E.M         vphys_game.lua 的接口
--   E2E.world()   当前任务的物理世界，没有时为 nil
--   E2E.frame     每帧调用的函数，场景脚本自己赋值
--   E2E.finish(passed, failed)  写出结果行，run.ps1 看到后结束
return function(M, case)
    E2E = { M = M, case = case }
    local started, launched, skipped, entered = false, false, false, false

    function E2E.log(...) M.log("E2E", ...) end
    function E2E.logf(...) E2E.log(string.format(...)) end
    function E2E.world()
        local _, world = debug.getupvalue(M.running, 1)
        return world
    end
    function E2E.finish(passed, failed)
        E2E.frame = nil
        E2E.logf("RESULT %d passed, %d failed", passed, failed)
    end

    ---------------------------------------------------------------- 位置与人马

    function E2E.position(agent)
        game.agent_get_position(120, agent)
        local p = game.preg[120]
        return p.o, p.rot.f
    end

    function E2E.pose(x, y, dz, yaw, roll)
        local p = game.pos.new()
        p:rotZ(yaw or 0)
        if roll then p:rotY(roll) end
        p.o.x, p.o.y, p.o.z = x, y, E2E.world().ground(x, y) + (dz or 0.1)
        return p
    end

    function E2E.place(agent, x, y, yaw, dz)
        local p = E2E.pose(x, y, dz, yaw)
        local horse = game.agent_get_horse(0, agent)
        if horse >= 0 then game.agent_set_position(horse, p) end
        game.agent_set_position(agent, p)
    end

    function E2E.send(agent, x, y)
        game.preg[119] = E2E.pose(x, y, 0)
        game.agent_set_scripted_destination_no_attack(agent, 119, 1, 1)
    end

    function E2E.health(agent) return (game.store_agent_hit_points(0, agent, 1)) end

    function E2E.count_agents()
        local n = { ally = 0, enemy = 0, horses = 0 }
        for id in game.agentsI() do
            if game.agent_is_alive(id) then
                local kind = not game.agent_is_human(id) and "horses" or game.agent_is_ally(id) and "ally" or "enemy"
                n[kind] = n[kind] + 1
            end
        end
        return n
    end

    -- 地图上最平坦、没有静态碰撞盒的方形场地。half 为半边长，返回中心 x, y。
    function E2E.open_field(half)
        local world, best, X, Y = E2E.world(), math.huge
        local s = world.scene
        for y = s.y + half + 8, s.y + s.ny * s.spacing - half - 8, 5 do
            for x = s.x + half + 8, s.x + s.nx * s.spacing - half - 8, 5 do
                local low, high, free = math.huge, -math.huge, true
                for dy = -half, half, 3 do
                    for dx = -half, half, 3 do
                        local h = world.ground(x + dx, y + dy)
                        low, high = math.min(low, h), math.max(high, h)
                    end
                end
                for _, box in ipairs(s.boxes) do
                    local x1, x2 = s.x + box.x1 * s.spacing, s.x + box.x2 * s.spacing
                    local y1, y2 = s.y + box.y1 * s.spacing, s.y + box.y2 * s.spacing
                    if x1 < x + half and x2 > x - half and y1 < y + half and y2 > y - half then free = false end
                end
                if free and high - low < best then
                    best, X, Y = high - low, x, y
                end
            end
        end
        return X, Y, best
    end

    ---------------------------------------------------------------- 从新游戏到战斗

    local function prepare_party()
        game.heal_party(0)
        game.troop_set_health(0, 100)
        for _, item in ipairs(case.outfit or {}) do game.troop_add_item(0, item) end
        if case.outfit and #case.outfit > 0 then game.troop_equip_items(0) end
        if game.party_get_num_companions(0, 0) < 20 then
            for _, t in ipairs(case.own or {}) do
                game.party_add_members(0, t[1], t[2])
            end
        end
    end

    -- 野战：在身边刷一支敌军并遭遇，走原版的 lead_charge。
    local function meet_enemies()
        prepare_party()
        game.spawn_around_party(0, case.party_template)
        local party = game.reg[0]
        for _, t in ipairs(case.enemies or {}) do
            game.party_add_members(party, t[1], t[2])
        end
        E2E.logf("enemy party %d with %d men", party, (game.party_get_num_companions(0, party)))
        game.start_encounter(party)
    end

    -- 据点：遭遇据点的守军，在跳转任务之前把任务模板和场景换成 case.site 指定的。
    local function meet_garrison(site)
        prepare_party()
        for _, t in ipairs(site.garrison or {}) do
            game.party_add_members(site.party, t[1], t[2])
        end
        game.start_encounter(site.party)
    end

    local function enter_site(site)
        local scene = game.party_get_slot(0, site.party, site.scene_slot)
        if site.visitors then
            game.modify_visitors_at_site(scene)
            game.reset_visitors()
            for _, v in ipairs(site.visitors) do
                game.set_visitors(v[1], v[2], v[3])
            end
        end
        game.gvar.g_siege_battle_state = 1
        game.set_jump_mission(site.template)
        game.jump_to_scene(scene)
        E2E.logf("entering template %d, scene %d", site.template, scene)
    end

    -- 新游戏后的第一次菜单跳转是建角流程，直接改到大地图。
    game.hookOperation("jump_to_menu", function(menu)
        if not skipped then
            skipped = true
            E2E.log("character creation skipped at menu", menu)
            game.change_screen_map()
            return false
        end
        local site = case.site
        if site and launched then
            for _, blocked in ipairs(site.blocked_menus) do
                if menu == blocked then return false end
            end
            if menu == site.battle_menu and not entered then
                entered = true
                enter_site(site)
            end
        end
        return true
    end)

    local function on_map()
        if launched or not skipped then return end
        launched = true
        E2E.log("map ready")
        local ok, why = pcall(function()
            if case.site then
                meet_garrison(case.site)
            else
                meet_enemies()
            end
        end)
        if not ok then E2E.log("ERROR", why) end
    end

    -- 1.1.1.8 没有 getNumTemplates，也不能拦截脚本，用大地图每帧都会调用的操作代替。
    local modern = pcall(function() return game.getNumTemplates() end)
    if modern then
        game.hookScript(game.script.game_get_date_text, function()
            on_map()
            return true
        end)
    else
        game.hookOperation(37, on_map)
    end

    ---------------------------------------------------------------- 战斗中

    -- 录像用：换到指定的场景和时刻，平坦的草原，不长高草。
    if (case.scene or -1) >= 0 then
        local switched = false
        game.hookOperation("jump_to_scene", function()
            if switched or not launched then return true end
            switched = true
            game.scene_set_disable_grass(case.scene, 1)
            game.scene_set_hill_height(case.scene, 6)
            game.scene_set_ruggedness(case.scene, 4)
            game.scene_set_vegetation(case.scene, 20)
            game.scene_set_region_type(case.scene, 3)
            game.scene_set_outer_terrain(case.scene, "outer_terrain_plain")
            game.jump_to_scene(case.scene)
            return false
        end)
    end

    -- 战斗分出胜负后任务继续，直到场景脚本结束。
    game.hookOperation("finish_mission", function() return not E2E.frame end)

    -- 玩家倒下时原版脚本会弹出撤退结算框，战斗停在那里等人确认。测试期间玩家不受伤害。
    local deliver_damage = game.agent_deliver_damage_to_agent
    game.agent_deliver_damage_to_agent = function(dealer, agent, ...)
        local world = E2E.world()
        if E2E.frame and world and agent == world.player then return end
        return deliver_damage(dealer, agent, ...)
    end
    local TI_BEFORE_MISSION_START, TI_ON_AGENT_HIT = -19, -28

    for _, template in ipairs(case.templates) do
        if (case.hour or -1) >= 0 then
            game.addTrigger(template, TI_BEFORE_MISSION_START, 0, 0, function()
                game.scene_set_day_time(case.hour)
                return false
            end)
        end
        game.addTrigger(template, TI_ON_AGENT_HIT, 0, 0, function()
            local world = E2E.world()
            if E2E.frame and world and game.store_trigger_param_1(0) == world.player then game.set_trigger_result(0) end
            return false
        end)
        game.addTrigger(template, 0, 0, 0, function()
            local world = E2E.world()
            if not world then return false end
            if not started and world.time > 3 then
                started = true
                local n = E2E.count_agents()
                E2E.logf(
                    "scenario %s in %s: %d boxes, %d vehicles, %d allies, %d enemies",
                    case.scenario,
                    template,
                    #world.scene.boxes,
                    #world.list,
                    n.ally,
                    n.enemy
                )
                local ok, why = pcall(dofile, "e2e_scenario.lua")
                if not ok then E2E.log("ERROR", why) end
            end
            if E2E.frame then
                local ok, why = pcall(function()
                    if not game.agent_is_alive(world.player) then error("the player fell") end
                    game.agent_set_hit_points(world.player, 100, 0)
                    E2E.frame()
                end)
                if not ok then
                    E2E.frame = nil
                    E2E.log("ERROR", why)
                end
            end
            return false
        end)
    end
    E2E.log("ready")
end
