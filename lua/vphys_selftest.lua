-- 游戏内自检：vphys_config.lua 中 selftest = true 时运行，需要至少两台 cart。
-- 依次验证落地、驾驶、对撞与倾覆，并把 prop 的引擎读回位置和朝向与 DLL 输出逐项比较。
return function(M, world, cfg)
    local log, band = M.log, bit.band
    local a, b
    for _, vehicle in ipairs(world.list) do
        if vehicle.type == "cart" then
            if not a then a = vehicle elseif not b then b = vehicle end
        end
    end
    local passed, failed = 0, 0

    local function expect(condition, label, ...)
        if condition then passed = passed + 1 else failed = failed + 1 end
        log("SELFTEST", condition and "PASS" or "FAIL", label, string.format(...))
    end
    if not (a and b) then
        expect(false, "setup", "needs two carts among %d vehicles", #world.list)
        log("SELFTEST done:", passed, "passed,", failed, "failed")
        return function() end
    end

    -- 在玩家 90 m 内挑一块 26 m 见方的空地，避开障碍与其他载具，平坦优先，其次看距离。
    local function open_ground()
        game.agent_get_position(125, world.player)
        local at, scene, best, best_score = game.preg[125].o, world.scene, nil, math.huge
        for y = scene.y + 25, scene.y + scene.ny * scene.spacing - 25, 5 do
            for x = scene.x + 25, scene.x + scene.nx * scene.spacing - 25, 5 do
                local distance = math.sqrt((x - at.x) ^ 2 + (y - at.y) ^ 2)
                if distance < 90 then
                    local low, high = math.huge, -math.huge
                    for dy = -13, 13, 2 do
                        for dx = -13, 13, 2 do
                            local h = world.ground(x + dx, y + dy)
                            low, high = math.min(low, h), math.max(high, h)
                        end
                    end
                    local score, free = (high - low) * 40 + distance, true
                    for _, box in ipairs(scene.boxes) do
                        local x1, x2 = scene.x + box.x1 * scene.spacing, scene.x + box.x2 * scene.spacing
                        local y1, y2 = scene.y + box.y1 * scene.spacing, scene.y + box.y2 * scene.spacing
                        if x1 < x + 13 and x2 > x - 13 and y1 < y + 13 and y2 > y - 13 then free = false end
                    end
                    for _, other in ipairs(world.list) do
                        local o = other.pos.o
                        if other ~= a and other ~= b and math.abs(o.x - x) < 17 and math.abs(o.y - y) < 17 then free = false end
                    end
                    if free and score < best_score then best, best_score = { x = x, y = y }, score end
                end
            end
        end
        return best
    end

    local field = type(cfg.selftest) == "table" and cfg.selftest or open_ground()
    if not field then
        expect(false, "setup", "no open ground near the player")
        log("SELFTEST done:", passed, "passed,", failed, "failed")
        return function() end
    end
    log(string.format("SELFTEST field at %.0f, %.0f", field.x, field.y))

    -- yaw 为车头方向，度，0 朝 +Y，逆时针为正。原版 cart 的车头是 prop 的 -Y。
    local function place(vehicle, dx, dy, dz, yaw, speed, roll)
        local pos = game.pos.new()
        pos:rotZ(yaw + 180)
        if roll then pos:rotY(roll) end
        pos.o.x, pos.o.y = field.x + dx, field.y + dy
        pos.o.z = world.ground(pos.o.x, pos.o.y) + dz
        local f = pos.rot.f
        M.teleport(vehicle.prop, pos, -f.x * speed, -f.y * speed, 0)
    end

    local function camera(dx, dy, dz)
        local pos = game.pos.new()
        pos.o.x, pos.o.y = field.x + dx, field.y + dy
        pos.o.z = world.ground(field.x, field.y) + dz
        pos:rotZ(math.deg(math.atan2(dx, -dy)))
        pos:rotX(-math.deg(math.atan2(dz - 1, math.sqrt(dx * dx + dy * dy))))
        game.mission_cam_set_mode(1, 0, 0)
        game.mission_cam_set_position(pos)
    end

    local function height(vehicle)
        local o = vehicle.pos.o
        return o.z - world.ground(o.x, o.y)
    end

    -- 引擎读回的 prop 位置和朝向与 DLL 输出的最大分量误差。
    local function readback_error(vehicle)
        game.prop_instance_get_position(125, vehicle.prop)
        local got, want, worst = game.preg[125], vehicle.pos, 0
        for _, pair in ipairs { { got.o, want.o }, { got.rot.s, want.rot.s }, { got.rot.f, want.rot.f }, { got.rot.u, want.rot.u } } do
            for _, axis in ipairs { "x", "y", "z" } do
                worst = math.max(worst, math.abs(pair[1][axis] - pair[2][axis]))
            end
        end
        return worst
    end

    local collisions, overturned, recovered, first_impulse = 0, 0, 0, 0
    M.on_event(function(name, vehicle, other, event)
        if name == "collision" and other then
            collisions = collisions + 1
            if first_impulse == 0 then first_impulse = event.impulse end
        elseif name == "overturned" then
            overturned = overturned + 1
        elseif name == "recovered" then
            recovered = recovered + 1
        end
    end)

    local rest, idle_from, idle, worst_readback, spin_seen = nil, nil, 0, 0, 0
    local function travelled(vehicle, from)
        return math.sqrt((vehicle.pos.o.x - from[1]) ^ 2 + (vehicle.pos.o.y - from[2]) ^ 2)
    end
    -- 载具下方 3 m 见方的地面有多陡，单位度
    local function slope(vehicle)
        local x, y = vehicle.pos.o.x, vehicle.pos.o.y
        local dx = (world.ground(x + 1.5, y) - world.ground(x - 1.5, y)) / 3
        local dy = (world.ground(x, y + 1.5) - world.ground(x, y - 1.5)) / 3
        return math.deg(math.atan(math.sqrt(dx * dx + dy * dy)))
    end
    local steps = {
        { 0.0, function()
            camera(16, -16, 9)
            place(a, -4, -8, 2, 0, 0)
            place(b, 4, 0, 2, 90, 0)
        end },
        { 4.0, function() rest = { a.pos.o.x, a.pos.o.y, a.pos.o.z } end },
        { 6.0, function()
            local moved = math.abs(a.pos.o.x - rest[1]) + math.abs(a.pos.o.y - rest[2]) + math.abs(a.pos.o.z - rest[3])
            expect(moved < 0.002, "M2 rest", "moved %.5f m in 2 s", moved)
            expect(math.abs(height(a) - 0.66) < 0.4, "M2 height", "%.3f m above sampled ground", height(a))
            expect(band(a.flags, M.FLAG.sleeping) ~= 0, "M2 sleep", "flags %d", a.flags)
            M.control(a.prop, 1, 0, 0)
        end },
        { 8.0, function()
            expect(a.speed > 3, "M3 forward", "%.2f m/s after 2 s", a.speed)
            M.control(a.prop, 0, 0, 1)
        end },
        { 10.0, function()
            expect(math.abs(a.speed) < 0.1, "M3 brake", "%.3f m/s", a.speed)
            M.control(a.prop, -1, 0, 0)
        end },
        { 12.0, function()
            expect(a.speed < -1, "M3 reverse", "%.2f m/s", a.speed)
            M.control(a.prop, 0.6, 1, 0)
        end },
        { 15.0, function()
            expect(a.speed > 1, "M3 turn", "%.2f m/s, tilt %.1f deg", a.speed, a.tilt)
            M.control(a.prop, 0, 0, 0)
            place(b, 0, 2, 0.1, 90, 0)
            place(a, 0, -14, 0.1, 0, 0)
        end },
        { 17.0, function() place(a, 0, -8, 0.1, 0, 13) end },
        { 21.0, function()
            expect(collisions > 0, "M4 collision event", "%d events, first impulse %.0f N*s", collisions, first_impulse)
            expect(overturned > 0 and spin_seen > 65, "M4 overturned", "%d events, largest tilt %.1f deg", overturned, spin_seen)
            expect(worst_readback < 0.001, "M4 write-back", "engine and DLL poses differ by at most %.6f", worst_readback)
            expect(spin_seen > 60, "M4 large rotation shown", "largest tilt written to the prop %.1f deg", spin_seen)
            -- 翻滚有时会转满一圈重新站稳；放倒它，供后面两项使用。
            if band(b.flags, M.FLAG.overturned) == 0 then place(b, 0, 2, 0.5, 90, 0, 100) end
        end },
        { 22.0, function() idle_from = { b.pos.o.x, b.pos.o.y } end },
        -- 翻倒的车可能还在晃动停稳，所以拿无油门的 2 秒作对照。
        { 24.0, function()
            idle, idle_from = travelled(b, idle_from), { b.pos.o.x, b.pos.o.y }
            M.control(b.prop, 1, 0, 0)
        end },
        { 26.0, function()
            local moved = travelled(b, idle_from)
            expect(band(b.flags, M.FLAG.overturned) ~= 0 and moved < idle + 0.05, "M4 drive locked", "moved %.4f m in 2 s under full throttle, %.4f m without", moved, idle)
            M.control(b.prop, 0, 0, 0)
            M.reset(b.prop)
        end },
        { 29.0, function()
            -- 扶正后的车贴着地面，倾角等于坡度才算正
            local steep = slope(b)
            expect(math.abs(b.tilt - steep) < 10 and band(b.flags, M.FLAG.overturned) == 0 and recovered > 0, "reset",
                "tilt %.1f deg on a %.1f deg slope, %d recovered events", b.tilt, steep, recovered)
            local s = M.native.stats()
            expect(s.faults == 0 and s.events_dropped == 0, "health", "faults %d, dropped %d, step avg %.1f us", s.faults,
                s.events_dropped, s.step_us_avg)
            log("SELFTEST done:", passed, "passed,", failed, "failed")
            game.display_message("vphys selftest: " .. passed .. " passed, " .. failed .. " failed")
        end },
    }

    local index, began = 1, nil
    return function()
        began = began or world.time
        worst_readback = math.max(worst_readback, readback_error(b))
        spin_seen = math.max(spin_seen, b.tilt)
        while steps[index] and world.time - began >= steps[index][1] do
            steps[index][2]()
            index = index + 1
        end
        if index > #steps then
            world.selftest = nil
            game.mission_cam_set_mode(0, 0, 0)
        end
    end
end
