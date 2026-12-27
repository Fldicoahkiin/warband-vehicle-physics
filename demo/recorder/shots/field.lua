SHOTS = function(S, c)
    local set, look, mark, cut, away, me_at, keys, M, w, T, a, b, big, small, X, Y, base =
        c.set, c.look, c.mark, c.cut, c.away, c.me_at, c.keys, c.M, c.w, c.T, c.a, c.b, c.big, c.small, c.X, c.Y, c.base
    local function gap(sec, f)
        S(sec, function()
            cut()
            f()
        end)
    end
    -- 三种载具
    gap(2.2, function()
        away(big, a, small)
        me_at(-30, -40)
        set(big, 1.2, 0, 90)
        set(a, 0, -4.6, 90)
        set(small, 0, -8, 90)
        look(-7.6, -11.2, 3.3, 0.3, -3.4, 1.0)
    end)
    S(9, function() mark("models", { big, a, small }) end, function(t)
        local q = -0.62 + t * 0.035
        look(math.sin(q) * 13, -3.6 - math.cos(q) * 9.6, 3.3, 0.2, -3.7, 1.0)
    end)
    -- 落地、休眠、地形对照
    gap(1.5, function()
        away(a)
        set(a, 0, 0, 90)
        look(4.6, -4.8, 2.2, 0, 0, 1)
    end)
    S(5, function()
        mark("drop", { a })
        set(a, 0, 0, 90, 0, 2.5, 18)
    end)
    S(1.8, function()
        mark("ghost", { a })
        c.terrain(false)
    end)
    -- 驾驶
    gap(1.8, function()
        c.terrain(true)
        away(a)
        set(a, 0, -30, 0)
        me_at(2.4, -30.5, 90)
        look(5.2, -25.2, 2.1, 0, -30, 1.1)
    end)
    S(3.4, function() mark("board", { a }) end, function(t)
        if t > 0.9 and t < 1.05 then
            keys("toggle")
        else
            keys()
        end
        look(5.2 - t * 0.35, -25.2 - t * 1.1, 2.1, 0, -30, 1.1)
    end)
    S(15, function()
        mark("drive", { a })
        c.cfg.drive.camera = true
        w.camera = nil
    end, function(t)
        if t < 2.8 then
            keys("fwd")
        elseif t < 4.4 then
            keys("fwd", "right")
        elseif t < 4.9 then
            keys("fwd")
        elseif t < 6.9 then
            keys("fwd", "left")
        elseif t < 7.3 then
            keys("fwd")
        elseif t < 8.1 then
            keys("fwd", "right")
        elseif t < 9.4 then
            keys("fwd")
        elseif t < 11.4 then
            keys("brake")
        elseif t < 14.6 then
            keys("back")
        else
            keys()
        end
    end)
    -- 对撞
    gap(1.6, function()
        away(a, b)
        me_at(-30, -30)
        set(a, 0, -14, 0)
        set(b, 0.3, 14, 180)
        look(8, -2.5, 2.6, 0, 0, 0.9)
    end)
    S(4.2, function()
        mark("headon", { a, b })
        set(a, 0, -14, 0, 9)
        set(b, 0.3, 14, 180, 9)
    end)
    gap(1.6, function()
        away(a, b)
        set(b, 0, 0, -90)
        set(a, 1.6, -14, 0)
        look(6.2, 4.6, 5.2, 0, 0, 0.5)
    end)
    S(4.2, function()
        mark("spin", { a, b })
        set(a, 1.6, -14, 0, 14)
    end)
    gap(1.6, function()
        away(a, b)
        set(b, 0, 0, 90)
        set(a, 0, -14, 0)
        look(7, -4.8, 2.5, 0, 0.8, 1.1)
    end)
    S(5, function()
        mark("flip", { a, b })
        set(a, 0, -14, 0, 13)
    end)
    gap(1.6, function()
        away(a, b)
        set(b, 0, 0, -90)
        set(a, 0, -14, 0)
        look(7.5, -4.8, 2.6, 0, 1, 1.3)
    end)
    S(5, function()
        mark("tumble", { a, b })
        set(a, 0, -14, 0, 20)
    end, function(t)
        local o = b.pos.o
        look(7.5, -4.8 + math.min(t, 3) * 1.6, 2.6, (o.x - X) * 0.6, math.max(1, (o.y - Y) * 0.8), 1.3)
    end)
    -- 质量
    local function hit(name, r, g, speed, gx, cam, follow)
        gap(1.8, function()
            away(r, g)
            set(g, gx, 0, 90)
            set(r, 0, -14, 0)
            look(unpack(cam))
        end)
        S(4.6, function()
            mark(name, { r, g })
            set(r, 0, -14, 0, speed)
        end, function()
            if follow then
                local k = math.max(0, (g.pos.o.y - Y) * follow)
                look(cam[1], cam[2] + k, cam[3], cam[4], cam[5] + k, cam[6])
            end
        end)
    end
    hit("big2small", big, small, 11, 0, { 9, -6, 3.2, 0, 0.2, 1.2 }, 0.8)
    hit("small2big", small, big, 12, -1.65, { 7.8, -7, 2.8, 0, -0.8, 1.4 })
    hit("big2mid", big, a, 12, 0, { 9, -6, 3.2, 0, 0.2, 1.2 }, 0.8)
    hit("mid2big", a, big, 12, -1.65, { 7.8, -7, 2.8, 0, -0.8, 1.4 })
    -- 倾覆、锁死、扶正
    gap(1.4, function()
        away(a, b)
        set(b, 0, 0, 90)
        set(a, 0, -14, 0)
        me_at(2, 2.5)
        look(8, 4.8, 2.8, 0, 0.5, 1.1)
    end)
    S(0.4, function() M.drive(b.prop) end)
    S(3.2, function()
        mark("thrown", { b, a })
        set(a, 0, -14, 0, 13)
    end)
    S(3, function()
        mark("locked", { b })
        set(a, -24, -40, 0)
    end, function() M.control(b.prop, 1, 0, 0) end)
    S(2.4, function()
        mark("righted", { b })
        M.control(b.prop, 0, 0, 0)
        local o = b.pos.o
        me_at(o.x - X + 3.4, o.y - Y + 1.5)
    end, function(t)
        if t > 0.6 and t < 0.75 then
            keys("reset")
        else
            keys()
        end
    end)
    -- 十四台同场
    gap(1.6, function()
        me_at(-34, -34)
        look(10, -10, 4.4, 0, 0, 2)
    end)
    S(16, function()
        mark("heap", c.L)
        for i, v in ipairs(c.L) do
            set(v, ((i * 7) % 5 - 2) * 0.7, ((i * 3) % 5 - 2) * 0.7, i * 67, 0, 1.5 + i * 2.1, (i * 31) % 70 - 35)
        end
    end, function(t)
        local q = 0.6 + math.min(t, 16) * 0.05
        look(math.cos(q) * 14, -math.sin(q) * 14, 4.8, 0, 0, 1.6)
    end)
    S(0.4, function()
        mark("gap")
        M.control(a.prop, 0, 0, 0)
    end)
end
