WALL = nil
FIELD = function(w) -- 找一面高 3 m 以上的墙：正前方 15 m 长、4 m 宽没有障碍且平坦
    local g = w.scene
    local sp = g.spacing
    local best
    local function clear(x1, x2, y1, y2)
        if x1 < g.x + 4 or y1 < g.y + 4 or x2 > g.x + g.nx * sp - 4 or y2 > g.y + g.ny * sp - 4 then return end
        for _, q in ipairs(g.boxes) do
            if
                g.x + q.x1 * sp - 0.5 < x2
                and g.x + q.x2 * sp + 0.5 > x1
                and g.y + q.y1 * sp - 0.5 < y2
                and g.y + q.y2 * sp + 0.5 > y1
            then
                return
            end
        end
        local lo, hi = 1e9, -1e9
        for y = y1, y2 do
            for x = x1, x2 do
                local h = w.ground(x, y)
                lo, hi = math.min(lo, h), math.max(hi, h)
            end
        end
        return hi - lo, lo
    end
    for _, q in ipairs(g.boxes) do
        local wx, wy = (q.x2 - q.x1 + 1) * sp, (q.y2 - q.y1 + 1) * sp
        local cx, cy = g.x + (q.x1 + q.x2) / 2 * sp, g.y + (q.y1 + q.y2) / 2 * sp
        if wx >= 3 and q.top - q.base > 2.5 then
            for _, s in ipairs({ -1, 1 }) do
                local edge = s < 0 and g.y + q.y1 * sp - 0.5 or g.y + q.y2 * sp + 0.5
                local r, z = clear(cx - 2, cx + 2, s < 0 and edge - 15 or edge + 0.3, s < 0 and edge - 0.3 or edge + 15)
                local side = r and clear(cx - 7, cx + 7, s < 0 and edge - 11 or edge + 2, s < 0 and edge - 2 or edge + 11)
                if r and r < 1.2 and q.top - z > 2.2 then
                    local score = r + (side and 0 or 3) - math.min(wx, 10) * 0.1
                    if not best or score < best.score then best = { score = score, x = cx, y = edge, s = s, top = q.top } end
                end
            end
        end
    end
    WALL = best
    E2E.logf("FILM wall at %.0f %.0f side %d score %.2f", best.x, best.y, best.s, best.score)
    return best.x, best.y + best.s * 7
end
SHOTS = function(S, c)
    local set, look, mark, cut, a, big, L = c.set, c.look, c.mark, c.cut, c.a, c.big, c.L
    local s = WALL.s
    local dir = s < 0 and 0 or 180
    local function gap(sec, f)
        S(sec, function()
            cut()
            f()
        end)
    end
    gap(2.5, function()
        c.me_at(5, s * 9)
        set(a, 0, s * 5, dir)
        look(-7, s * 7.5, 6.5, 0.5, -s * 5, 1.2)
    end)
    S(5, function() mark("city", { a }) end, function(t) look(-7 + t * 0.5, s * 7.5, 6.5, 0.5, -s * 5, 1.2) end)
    gap(1.6, function()
        set(a, 0, s * 5.5, dir)
        look(-6, s * 3.5, 3, 0, -s * 4.5, 0.9)
    end)
    S(4.5, function()
        mark("wall", { a })
        set(a, 0, s * 5.5, dir, 13)
    end)
    S(0.4, function() mark("gap") end)
end
