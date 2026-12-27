-- 逐个测试一份 ini 里的模型，不开游戏：倾斜落下后停稳、被全速的囚车撞上后移动，有轮的还要能开走。
-- 在 lua/ 目录运行：luajit ../tests/models_test.lua <vphys 库> <vphys.ini> <models.ini>
VPHYS_LIBRARY = arg[1]
local function read(path) local f = assert(io.open(path, "rb")) local s = f:read("*a") f:close() return s end
local models = read(arg[3])
VPHYS_INI = os.tmpname()
local f = assert(io.open(VPHYS_INI, "wb")) f:write(read(arg[2]), "\n", models) f:close()

local V = dofile("vphys_ffi.lua")
local COLLISION = 1 -- VP_EV_COLLISION
local N, SIZE = 201, 1
local flat = {}
for i = 1, N * N do flat[i] = 0 end

local function pose(x, y, z, yaw, roll)
    local a, b = math.rad(yaw or 0), math.rad(roll or 0)
    local ca, sa, cb, sb = math.cos(a), math.sin(a), math.cos(b), math.sin(b)
    return x, y, z, ca * cb, sa * cb, -sb, -sa, ca, 0, ca * sb, sa * sb, cb
end
local function run(seconds, each) for _ = 1, seconds * 60 do if each then each() end assert(V.step(1 / 60)) end end
local function state(h)
    local s = { assert(V.state(h)) }
    for i = 1, 15 do assert(s[i] == s[i] and math.abs(s[i]) < 1e5, "state is not finite") end
    return { x = s[2], y = s[3], z = s[4], speed = s[14], tilt = s[15] }
end
local function distance(a, b) return math.sqrt((a.x - b.x) ^ 2 + (a.y - b.y) ^ 2) end

local failed, count = 0, 0
for kind in models:gmatch("%[vehicle%.([%w_]+)%]") do
    count = count + 1
    local section = models:match("%[vehicle%." .. kind .. "%]\n(.-)\n\n") or ""
    local wheeled = section:find("sphere", 1, true) ~= nil and not section:find("engine_accel = 0\n", 1, true)
    local ok, why = pcall(function()
        assert(V.init(1, 1))
        assert(V.terrain(-100, -100, SIZE, N, N, flat))
        local h = assert(V.add(kind, pose(0, 0, 3, 0, 8)))
        run(12)
        local rest = state(h)
        run(2)
        assert(distance(rest, state(h)) < 0.02, string.format("still moving after 12 s, %.3f m in 2 s", distance(rest, state(h))))

        V.seed(h, 2, pose(0, 0, 1, 0, 0))
        run(6)
        local before = state(h)
        local ram = assert(V.add("prison_cart", pose(-35, before.y, 0.1, -90)))
        V.seed(ram, 2, pose(-35, before.y, 0.1, -90, 0))
        local hits = 0
        run(14, function()
            V.control(ram, 1, 0, 0)
            while true do
                local event = { V.poll() }
                if not event[1] then break end
                if event[1] == COLLISION then hits = hits + 1 end
            end
        end)
        local after = state(h)
        local stats = V.stats()
        assert(hits > 0, "the ram never hit it")
        local mass, pushed = tonumber(section:match("mass = ([%d%.]+)")), distance(before, after)
        -- 囚车牵引力约 4800 N，推得动 600 kg 以下的；更重的只要求被撞得动了一下
        assert(pushed > (mass <= 600 and 2 or 0.05), string.format("%g kg, pushed only %.2f m by 2400 kg", mass, pushed))
        assert(stats.faults == 0, "faults " .. stats.faults)

        local drove = 0
        if wheeled then
            V.remove(ram)
            V.seed(h, 2, pose(0, -40, 0.5, 0, 0))
            run(3)
            local from = state(h)
            run(5, function() V.control(h, 1, 0, 0) end)
            drove = distance(from, state(h))
            assert(drove > 2, string.format("drove only %.1f m in 5 s", drove))
            assert(state(h).tilt < 20, string.format("tilted %.0f deg while driving", state(h).tilt))
        end
        print(string.format("  PASS  %-32s pushed %.1f m, tilt %.0f deg%s", kind, distance(before, after), after.tilt,
            wheeled and string.format(", drove %.1f m", drove) or ""))
    end)
    if not ok then failed = failed + 1 print("  FAIL  " .. kind .. "  " .. tostring(why)) end
    V.shutdown()
end
os.remove(VPHYS_INI)
print(string.format("%d models, %d failed", count, failed))
os.exit(failed == 0 and count > 0 and 0 or 1)
