SHOTS = function(S, c)
    local set, look, mark, cut, away, me_at, keys, M, w, T, a, b, big, small, X, Y, base =
        c.set, c.look, c.mark, c.cut, c.away, c.me_at, c.keys, c.M, c.w, c.T, c.a, c.b, c.big, c.small, c.X, c.Y, c.base
    local function gap(sec, f)
        S(sec, function()
            cut()
            f()
        end)
    end
    -- 离场冻结与唤醒
    local side = X - 112 > w.scene.x + 8 and -1 or 1
    gap(1.6, function()
        away(a)
        me_at(side * 112, 0)
        set(a, 0, 0, side * 90)
        look(-side * 5, -8, 2.6, -side * 5, 0, 0.8)
        M.control(a.prop, 0, 0, 0)
    end)
    S(5.2, function()
        mark("freeze", { a })
        set(a, 0, 0, side * 90, 5)
    end, function() M.control(a.prop, 1, 0, 0) end)
    S(4.2, function()
        mark("thaw", { a })
        me_at(side * 60, 0)
    end, function()
        M.control(a.prop, 1, 0, 0)
        local o = a.pos.o
        look(-side * 5, -8, 2.6, (o.x - X - side * 5) / 2, 0, 0.8)
    end)
    S(0.4, function()
        mark("gap")
        M.control(a.prop, 0, 0, 0)
    end)
end
