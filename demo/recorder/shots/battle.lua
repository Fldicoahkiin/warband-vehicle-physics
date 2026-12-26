KEEP_ALL = true
-- 战场实况。转向与油门由脚本按键完成，走的是玩家同一条输入路径
SHOTS = function(S, c)
    local set, look, mark, cut, me_at, keys, M, w, a, big, X, Y, me =
        c.set, c.look, c.mark, c.cut, c.me_at, c.keys, c.M, c.w, c.a, c.big, c.X, c.Y, c.me
    local function foes()
        local list = {}
        for id in game.agentsI() do
            if id ~= me and game.agent_is_human(id) and game.agent_is_alive(id) and not game.agent_is_ally(id) then
                local p = E2E.position(id)
                list[#list + 1] = { x = p.x, y = p.y, id = id, h = game.agent_get_horse(0, id) }
            end
        end
        return list
    end
    local aim, nextaim = nil, 0
    local function heading(v)
        local f = v.pos.rot.f
        local s = v.heading > 0 and 1 or -1
        return f.x * s, f.y * s
    end
    local function drive(v, t)
        if t >= nextaim then
            nextaim = t + 0.3
            local o, hx, hy = v.pos.o, heading(v)
            local best = -1e9
            aim = nil
            local list = foes()
            for _, p in ipairs(list) do
                local dx, dy = p.x - o.x, p.y - o.y
                local d = math.sqrt(dx * dx + dy * dy)
                local front = (dx * hx + dy * hy) / math.max(d, 0.1)
                local crowd = 0
                for _, q in ipairs(list) do
                    if (q.x - p.x) ^ 2 + (q.y - p.y) ^ 2 < 25 then crowd = crowd + 1 end
                end
                local score = front * 14 - d * 0.5 + crowd * 2
                if d > 6 and score > best then
                    best, aim = score, p
                end
            end
            if math.abs(o.x - X) > 70 or math.abs(o.y - Y) > 70 then aim = { x = X, y = Y } end
        end
        if not aim then
            keys("fwd")
            return
        end
        local o, hx, hy = v.pos.o, heading(v)
        local dx, dy = aim.x - o.x, aim.y - o.y
        local ang = math.deg(math.atan2(hx * dy - hy * dx, hx * dx + hy * dy))
        if ang > 5 then
            keys("fwd", "left")
        elseif ang < -5 then
            keys("fwd", "right")
        else
            keys("fwd")
        end
    end
    local function allies_out()
        for id in game.agentsI() do
            if id ~= me and game.agent_is_human(id) and game.agent_is_ally(id) then
                local h = game.agent_get_horse(0, id)
                game.agent_fade_out(id)
                if h >= 0 then game.agent_fade_out(h) end
            end
        end
    end
    local function block(cols)
        local list, spots = {}, {}
        for _, p in ipairs(foes()) do
            if p.h < 0 then
                list[#list + 1] = { p.id }
            else
                game.agent_fade_out(p.h)
                game.agent_fade_out(p.id)
            end
        end
        for i = 0, #list - 1 do
            spots[i + 1] = { (i % cols - (cols - 1) / 2) * 1.25, math.floor(i / cols) * 1.7 }
        end
        c.cast(list, spots)
        E2E.logf("FILM block %d", #list)
    end
    local function away()
        for i, v in ipairs(c.L) do
            if v ~= a and v ~= big then set(v, -60 + i * 8, -88, 0) end
        end
    end
    S(0.3, function()
        cut()
        local x, y, n = 0, 0, 0
        for _, p in ipairs(foes()) do
            x, y, n = x + p.x, y + p.y, n + 1
        end
        local o = E2E.position(me)
        local ox, oy = o.x - X, o.y - Y
        local dx, dy = x / n - o.x, y / n - o.y
        local d = math.sqrt(dx * dx + dy * dy)
        dx, dy = dx / d, dy / d
        local dir = math.deg(math.atan2(-dx, dy))
        set(big, ox + dx * 7, oy + dy * 7, dir)
        me_at(ox + dx * 7 + dy * 2.4, oy + dy * 7 - dx * 2.4, dir)
    end)
    S(2.6, function() mark("line", { big }, true) end, function(t)
        if t > 1.2 and not w.driven then
            c.cfg.drive.camera = true
            w.camera = nil
            M.drive(big.prop)
        end
        if t > 1.6 then drive(big, t) end
    end)
    S(24, function()
        mark("ram_big", { big }, true)
        nextaim = 0
    end, function(t) drive(big, t) end)
    S(2.6, function()
        cut()
        allies_out()
        away()
        block(9)
        set(big, 40, -60, 0)
        set(a, 0, -46, 0)
        me_at(2.4, -47)
        look(-4, -53, 2.6, 0, -40, 1.4)
    end)
    S(0.6, function()
        c.cfg.drive.camera = true
        w.camera = nil
        M.drive(a.prop)
    end)
    S(22, function()
        mark("wedge", { a }, true)
        nextaim = 0
    end, function(t)
        local y = a.pos.o.y - Y
        if y > -6.5 then c.hold() end
        if t < 7 then
            keys("fwd")
        else
            drive(a, t)
        end
    end)
    S(2.6, function()
        cut()
        away()
        block(8)
        set(a, 40, -60, 0)
        set(big, 0, -30, 0)
        me_at(3, -30)
        look(9, -5, 3, 0, -2, 1.2)
    end)
    S(0.6, function() M.drive(big.prop) end)
    S(10, function() mark("wedge_side", { big }, true) end, function(t)
        keys("fwd")
        local y = big.pos.o.y - Y
        if y > -7 then c.hold() end
        local k = math.max(-14, y)
        look(10.5, k - 3, 3, 0, k + 4, 1.2)
    end)
    S(0.4, function()
        mark("gap")
        keys()
    end)
end
