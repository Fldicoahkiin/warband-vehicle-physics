-- 自制载具，配合 -Module vphys_vehicles 录制。
SPAWN = { spr_vphys_wagon = 2, spr_vphys_wedge = 1, spr_vphys_ram = 1, spr_vphys_tower = 1, spr_vphys_flatbed = 1, spr_vphys_log = 1, spr_vphys_crate = 10 }
SHOTS = function(S, c)
    local set, look, mark, cut, away, me_at, keys, M, T, X, Y, base =
        c.set, c.look, c.mark, c.cut, c.away, c.me_at, c.keys, c.M, c.T, c.X, c.Y, c.base
    local wagon, other = T.vphys_wagon[1], T.vphys_wagon[2]
    local wedge, ram, tower, flatbed, log, crates =
        T.vphys_wedge[1], T.vphys_ram[1], T.vphys_tower[1], T.vphys_flatbed[1], T.vphys_log[1], T.vphys_crate
    local function gap(sec, f)
        S(sec, function()
            cut()
            f()
        end)
    end
    local function go(v, throttle, steer, brake) M.control(v.prop, throttle, steer or 0, brake or 0) end
    -- 跟着车走的镜头：side、ahead、up 是镜头相对车的位置
    local function follow(v, side, ahead, up, aim)
        local o, s, f = v.pos.o, v.pos.rot.s, v.pos.rot.f
        local n = math.sqrt(f.x * f.x + f.y * f.y)
        local fx, fy = f.x / n, f.y / n
        look(o.x - X + fy * side + fx * ahead, o.y - Y - fx * side + fy * ahead, o.z - base + up, o.x - X + fx * (aim or 0.8), o.y - Y + fy * (aim or 0.8), o.z - base + 1.2)
    end
    -- 在车斗里放 n 个箱子，车头朝 +Y
    local function load_bed(x, y, n)
        local spots = { { -0.37, -1.25 }, { 0.37, -1.25 }, { -0.37, -0.45 }, { 0.37, -0.45 }, { 0, 0.4 } }
        for i = 1, n do set(crates[i], x + spots[i][1], y + spots[i][2], 0, 0, 0.82) end
    end

    -- 七台一字排开
    gap(2.5, function()
        away(wagon, wedge, ram, tower, flatbed, log, crates[1], crates[2], crates[3])
        me_at(-30, -40)
        set(wagon, -10.5, 0, 0)
        set(wedge, -6.6, 0, 0)
        set(ram, -2.2, 0, 0)
        set(tower, 2, 0, 0)
        set(flatbed, 5.6, 0, 0)
        set(log, 9, 0, 0)
        set(crates[1], 11.2, 0, 0)
        set(crates[2], 11.95, 0, 0)
        set(crates[3], 11.6, 0, 0, 0, 0.72)
        look(-13, 9.5, 2.6, -9, 0, 1.2)
    end)
    S(9, function() mark("lineup", { wagon, wedge, ram, tower, flatbed, log, crates[1] }) end, function(t)
        local x = -13 + t * 2.55
        look(x, 9.5, 2.6, x + 2.6, 0, 1.3)
    end)

    -- 坐在车凳上驾驶
    gap(2, function()
        away(wagon)
        set(wagon, 0, -34, 0)
        me_at(2.6, -32.5, 90)
        look(5, -28.5, 2.2, 0.4, -32.6, 1.1)
    end)
    S(3.4, function() mark("seat", { wagon }) end, function(t)
        if t > 0.8 and t < 0.95 then keys("toggle") else keys() end
        look(5 - t * 0.2, -28.5, 2.2, 0.4, -32.6, 1.1)
    end)
    S(12, function() mark("ride", { wagon }) end, function(t)
        if t < 4.2 then keys("fwd") elseif t < 6 then keys("fwd", "right") elseif t < 6.8 then keys("fwd") elseif t < 9 then keys("fwd", "left") else keys("brake") end
        if t < 5 then follow(wagon, 4.2, 2.6 + t * 0.2, 2.0) else follow(wagon, 4.2 - (t - 5) * 0.4, 3.6, 2.2) end
    end)

    -- 车斗载货
    gap(2.6, function()
        away(wagon, unpack(crates, 1, 5))
        set(wagon, 0, -34, 0)
        load_bed(0, -34, 5)
        me_at(-30, -45)
        look(-4.2, -39.4, 3.6, 0, -34, 1.0)
    end)
    S(10, function() mark("cargo", { wagon, unpack(crates, 1, 5) }) end, function(t)
        if t < 3.4 then go(wagon, 1) elseif t < 5.4 then go(wagon, 1, 1) elseif t < 7.4 then go(wagon, 1, -1) else go(wagon, 0, 0, 1) end
        follow(wagon, -3.4, -4.6, 3.7, -0.4)
    end)

    -- 载货的车被撞翻
    gap(2.6, function()
        away(wagon, ram, unpack(crates, 1, 5))
        set(wagon, 0, 0, 0)
        load_bed(0, 0, 5)
        set(ram, -16, -0.2, -90)
        me_at(-34, -40)
        look(4.5, 8.8, 3.2, 0.6, 0, 1.0)
    end)
    S(6, function()
        mark("spill", { ram, wagon, unpack(crates, 1, 5) })
        set(ram, -12, -0.2, -90, 9)
    end, function(t) go(ram, t < 1.9 and 1 or 0, 0, t < 1.9 and 0 or 1) end)

    -- 同样的重量和撞击，质心高低不同
    gap(2.4, function()
        away(wagon, other, tower, flatbed)
        set(flatbed, 0, -3.6, 0)
        set(tower, 0, 3.6, 0)
        set(wagon, -13, -3.6, -90)
        set(other, -13, 3.6, -90)
        me_at(-34, -40)
        look(11, 0, 3.6, 0, 0, 1.4)
    end)
    S(5, function()
        mark("height", { flatbed, tower, wagon, other })
        set(wagon, -9, -3.6, -90, 6)
        set(other, -9, 3.6, -90, 6)
    end, function(t)
        for _, v in ipairs({ wagon, other }) do go(v, t < 1.5 and 0.7 or 0, 0, t < 1.5 and 0 or 1) end
    end)

    -- 楔形车头把平板车铲起来
    gap(2.4, function()
        away(wedge, flatbed)
        set(flatbed, 0, 0, 90)
        set(wedge, 0, -14, 0)
        me_at(-34, -40)
        look(8, -3.4, 1.9, 0, -0.2, 0.9)
    end)
    S(5, function()
        mark("scoop", { wedge, flatbed })
        set(wedge, 0, -10, 0, 8)
    end, function(t) go(wedge, t < 2.0 and 1 or 0, 0, t < 2.0 and 0 or 1) end)

    -- 撞槌：撞中间与撞车尾
    gap(2.4, function()
        away(ram, wagon)
        set(wagon, 0, 0, 0)
        set(ram, -14, -1.7, -90)
        me_at(-34, -40)
        look(5.5, 8.5, 3.6, 0, -0.4, 0.8)
    end)
    S(5, function()
        mark("spinout", { ram, wagon })
        set(ram, -11, -1.7, -90, 8)
    end, function(t) go(ram, t < 1.8 and 1 or 0, 0, t < 1.8 and 0 or 1) end)

    -- 撞散箱子堆
    gap(3, function()
        away(wagon, unpack(crates, 1, 10))
        local k = 0
        for level = 0, 3 do
            for i = 0, 3 - level do
                k = k + 1
                set(crates[k], (i - (3 - level) / 2) * 0.76, 0, 0, 0, level * 0.72)
            end
        end
        set(wagon, 0, -24, 0)
        me_at(-34, -40)
        look(6.4, -5.4, 2.0, 0, 0.6, 1.0)
    end)
    S(5.5, function()
        mark("pile", { wagon, unpack(crates, 1, 10) })
        set(wagon, 0, -13, 0, 9)
    end, function(t) go(wagon, t < 2.2 and 1 or 0, 0, t < 2.2 and 0 or 1) end)

    -- 圆木滚动，撞进箱子
    gap(3, function()
        away(wagon, log, unpack(crates, 1, 6))
        local k = 0
        for level = 0, 2 do
            for i = 0, 2 - level do
                k = k + 1
                set(crates[k], (i - (2 - level) / 2) * 0.76, 4.4, 0, 0, level * 0.72)
            end
        end
        set(log, 0, 0, 90)
        set(wagon, 0, -20, 0)
        me_at(-34, -40)
        look(7.2, 0.2, 2.2, 0, 1.6, 0.7)
    end)
    S(5.5, function()
        mark("roll", { log, wagon, unpack(crates, 1, 6) })
        set(wagon, 0, -9, 0, 9)
    end, function(t) go(wagon, t < 1.1 and 0.6 or 0, 0, t < 1.1 and 0 or 1) end)
    S(0.4, function() mark("gap") end)
end
