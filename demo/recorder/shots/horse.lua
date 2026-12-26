KEEP_HORSE = true
SHOTS = function(S, c)
    local set, look, mark, cut, away, me_at, keys, M, w, T, a, b, big, small, X, Y =
        c.set, c.look, c.mark, c.cut, c.away, c.me_at, c.keys, c.M, c.w, c.T, c.a, c.b, c.big, c.small, c.X, c.Y
    local function gap(sec, f)
        S(sec, function()
            cut()
            f()
        end)
    end
    -- 骑马撞上停稳的车
    gap(2, function()
        away(a)
        set(a, -8, 0, -90)
        me_at(-30, -45)
        look(5.4, -5, 2.4, -2, -1, 1.1)
    end)
    S(6, function()
        mark("blocked", { a }, true)
        set(a, -8, 0, -90, 6)
        me_at(-2.6, -24)
    end)
    S(0.4, function() mark("gap") end)
end
