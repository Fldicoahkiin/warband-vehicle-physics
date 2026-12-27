-- 演示录制：按镜头脚本摆放车辆和人马，每帧把镜头、位置和朝向、状态和事件写进 film.txt，供 demo/render 叠加。
-- 由 record.ps1 接在 shots/*.lua 之后，作为实战测试的一个场景运行。
--
-- 镜头脚本定义全局函数 SHOTS(S, c)：S(秒数, 开始时执行, 每帧执行) 追加一段，c 提供下面的摆放与镜头函数。
-- 可选的全局量：FIELD(w) 自选场地；KEEP_HORSE 保留玩家的马；KEEP_ALL 保留双方士兵；
-- SPAWN 是 prop 名到数量的表，指定要用哪些载具，不写就用三种自带的车。
local M, w = E2E.M, E2E.world()
local me, L = w.player, w.list
game.set_fixed_point_multiplier(100)
math.randomseed(3)
local cfg
for i = 1, 60 do
    local n, v = debug.getupvalue(M.attach, i)
    if n == "cfg" then cfg = v end
    if not n then break end
end
local X, Y
if FIELD then
    X, Y = FIELD(w)
else
    X, Y = E2E.open_field(38)
end
local base = w.ground(X, Y)
for i = 1, 5 do
    local n, v = debug.getupvalue(M.on_event, i)
    if n == "listeners" then
        for k = #v, 1, -1 do
            v[k] = nil
        end
    end
end
local out = io.open("film.txt", "w")
local function put(...) out:write(string.format(...), "\n") end
put("O|%.3f|%.3f|%.3f|%.3f", X, Y, base, os.clock())
E2E.logf("FILM field %.0f %.0f", X, Y)
local cam
local real_cam = game.mission_cam_set_position
game.mission_cam_set_position = function(p)
    local o, f, u = p.o, p.rot.f, p.rot.u
    cam = { o.x, o.y, o.z, f.x, f.y, f.z, u.x, u.y, u.z }
    return real_cam(p)
end
game.mission_cam_set_aperture(75)
---------------------------------------------------------------- 载具
local Z = { prison_cart = 0.02, handcart = 0.02, cart = 0.68, vphys_log = 0.32 }
local function spawn(name, kind)
    game.set_spawn_position(E2E.pose(X + 60, Y - 60, 0.7, 0))
    game.spawn_scene_prop(game.const[name])
    return M.register(game.reg[0], kind)
end
local T = { prison_cart = {}, cart = {}, handcart = {} }
for _, v in ipairs(L) do
    T[v.type] = T[v.type] or {}
    table.insert(T[v.type], v)
end
if SPAWN then
    for name, count in pairs(SPAWN) do
        local kind = cfg.vehicles[name]
        T[kind] = T[kind] or {}
        while #T[kind] < count do table.insert(T[kind], spawn(name, kind)) end
    end
elseif not FIELD then
    while #T.cart < 7 do
        T.cart[#T.cart + 1] = spawn("spr_cart", "cart")
    end
    while #T.prison_cart < 3 do
        T.prison_cart[#T.prison_cart + 1] = spawn("spr_prison_cart", "prison_cart")
    end
    while #T.handcart < 4 do
        T.handcart[#T.handcart + 1] = spawn("spr_winery_wine_cart_small_empty", "handcart")
    end
end
local a, b, big, small = T.cart[1], T.cart[2], T.prison_cart[1], T.handcart[1]
if FIELD then
    local g = w.scene
    local h = g.spacing / 2
    for _, q in ipairs(g.boxes) do
        local x1, x2, y1, y2 =
            g.x + q.x1 * g.spacing - h, g.x + q.x2 * g.spacing + h, g.y + q.y1 * g.spacing - h, g.y + q.y2 * g.spacing + h
        if x2 > X - 45 and x1 < X + 45 and y2 > Y - 45 and y1 < Y + 45 then
            put("X|%.2f|%.2f|%.2f|%.2f|%.2f|%.2f", x1, x2, y1, y2, q.base - 1, q.top)
        end
    end
    put("N|%d|%d|%d", #g.boxes, g.nx, g.ny)
end
for _, v in ipairs(L) do
    put("K|%d|%s|%d", v.prop, v.type, v.heading)
end
local function pose(x, y, z, yaw, roll) return E2E.pose(X + x, Y + y, z, yaw, roll) end
-- dir：车头朝向，度，0 为 +Y，逆时针为正；speed 沿车头方向
local function set(v, x, y, dir, speed, dz, roll)
    local yaw = v.heading > 0 and dir or dir + 180
    local q = math.rad(dir)
    M.teleport(v.prop, pose(x, y, (dz or 0) + (Z[v.type] or 0.02), yaw, roll), -math.sin(q) * (speed or 0), math.cos(q) * (speed or 0), 0)
end
local function away(...)
    local keep = {}
    for _, v in ipairs({ ... }) do
        keep[v] = true
    end
    local k = 0
    for _, v in ipairs(L) do
        if not keep[v] then
            k = k + 1
            set(v, -42 + (k % 6) * 7, -62 - math.floor(k / 6) * 8, 0)
            M.control(v.prop, 0, 0, 0)
        end
    end
end
local function look(x, y, z, tx, ty, tz)
    x, y, z = X + x, Y + y, math.max(base + z, w.ground(X + x, Y + y) + 0.5)
    tx, ty, tz = X + tx, Y + ty, base + tz
    local dx, dy, dz = tx - x, ty - y, tz - z
    local p = game.pos.new()
    p:rotZ(math.deg(math.atan2(-dx, dy)))
    p:rotX(math.deg(math.atan2(dz, math.sqrt(dx * dx + dy * dy))))
    p.o.x, p.o.y, p.o.z = x, y, z
    game.mission_cam_set_mode(1, 0, 0)
    game.mission_cam_set_position(p)
end
---------------------------------------------------------------- 人马
function E2E.mount()
    local o = E2E.position(me)
    game.set_spawn_position(E2E.pose(o.x + 1.5, o.y, 0.1, 0))
    game.spawn_horse(148, 0)
    local h = game.reg[0]
    game.agent_set_horse(me, h)
    return h
end
local foot, riders = {}, {}
for id in game.agentsI() do
    if id ~= me and game.agent_is_human(id) and game.agent_is_alive(id) then
        local h = game.agent_get_horse(0, id)
        if KEEP_ALL then
            foot[#foot + 1] = { id }
        elseif game.agent_is_ally(id) then
            game.agent_fade_out(id)
            if h >= 0 then game.agent_fade_out(h) end
        elseif h >= 0 then
            riders[#riders + 1] = { id, h }
        else
            foot[#foot + 1] = { id }
        end
    end
end
local mine = game.agent_get_horse(0, me)
if mine >= 0 and not KEEP_HORSE then game.agent_fade_out(mine) end
E2E.logf("FILM cast %d foot %d riders", #foot, #riders)
local hold = {}
if FIELD then
    for i, q in ipairs(foot) do
        if i > 1 then game.agent_fade_out(q[1]) end
    end
end
local function store()
    hold = {}
    if KEEP_ALL then return end
    if FIELD then
        if foot[1] then hold = { { foot[1][1], w.scene.x + 12, w.scene.y + 12 } } end
        return
    end
    for i, q in ipairs(foot) do
        if game.agent_is_alive(q[1]) then
            E2E.place(q[1], X + 45 + (i % 8) * 2, Y - 85 - math.floor(i / 8) * 3, 0)
            E2E.send(q[1], X + 45 + (i % 8) * 2, Y - 85)
        end
    end
    for i, q in ipairs(riders) do
        if game.agent_is_alive(q[1]) then
            E2E.place(q[1], X + 45 + i * 3, Y - 98, 0)
            E2E.send(q[1], X + 45 + i * 3, Y - 98)
        end
    end
end
local function cast(list, spots)
    hold = {}
    local k = 0
    for _, q in ipairs(list) do
        if
            k < #spots
            and game.agent_is_alive(q[1])
            and (not q[2] or (game.agent_is_alive(q[2]) and game.agent_get_horse(0, q[1]) >= 0))
        then
            k = k + 1
            game.agent_set_hit_points(q[1], 100, 0)
            if q[2] then game.agent_set_hit_points(q[2], 100, 0) end
            hold[k] = { q[1], X + spots[k][1], Y + spots[k][2] }
        end
    end
end
local function me_at(x, y, yaw) E2E.place(me, X + x, Y + y, yaw or 0) end
---------------------------------------------------------------- 按键与记录
local K, held, real =
    { toggle = 0x4e, fwd = 0x48, back = 0x50, left = 0x4b, right = 0x4d, brake = 0x4c, reset = 0x52 }, {}, game.key_is_down
game.key_is_down = function(k)
    if held[k] ~= nil then return held[k], 0 end
    return real(k)
end
local function keys(...)
    for _, k in pairs(K) do
        held[k] = false
    end
    for _, n in ipairs({ ... }) do
        held[K[n]] = true
    end
end
keys()
local shot, show, crowd, blood, terrain = "gap", {}, false, {}, 1
local function hp(id) return game.agent_is_alive(id) and E2E.health(id) or 0 end
M.on_event(function(name, v, other, e)
    if E2E.world() ~= w or not v then return end
    local after = e.agent and hp(e.agent) or 0
    put(
        "E|%.4f|%s|%s|%d|%d|%d|%.0f|%.2f|%.2f|%.3f|%.3f|%.3f|%d|%d|%d",
        os.clock(),
        shot,
        name,
        v.prop,
        other and other.prop or -1,
        e.agent or -1,
        e.impulse,
        e.rel_speed,
        e.value,
        e.x,
        e.y,
        e.z,
        e.agent and blood[e.agent] or 0,
        after,
        e.agent and (game.agent_is_human(e.agent) and 1 or 2) or 0
    )
end)
local function record()
    local s = M.native.stats()
    local o = E2E.position(me)
    local line = {
        string.format("F|%.4f|%s|%.3f", os.clock(), shot, w.time),
        string.format("C,%.4f,%.4f,%.4f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f", unpack(cam or { 0, 0, 0, 0, 1, 0, 0, 0, 1 })),
        string.format(
            "S,%d,%d,%d,%.1f,%d,%d,%d,%d",
            s.active,
            s.bodies,
            s.manifolds,
            s.step_us_last,
            s.tick,
            s.vehicles,
            s.events_high_water,
            terrain
        ),
        string.format("M,%.3f,%.3f,%.3f", o.x, o.y, o.z),
    }
    for _, v in ipairs(show) do
        local p = v.pos
        local q, sd, f, u = p.o, p.rot.s, p.rot.f, p.rot.u
        line[#line + 1] = string.format(
            "V,%d,%d,%.4f,%.4f,%.4f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.5f,%.3f,%.2f,%.2f,%.2f,%.2f",
            v.prop,
            v.flags,
            q.x,
            q.y,
            q.z,
            sd.x,
            sd.y,
            sd.z,
            f.x,
            f.y,
            f.z,
            u.x,
            u.y,
            u.z,
            v.speed,
            v.tilt,
            v.throttle or 0,
            v.steer or 0,
            v.brake or 0
        )
    end
    if crowd then
        local c = show[1].pos
        blood = {}
        for id in game.agentsI(c, 16) do
            if game.agent_is_alive(id) then
                local human = game.agent_is_human(id)
                blood[id] = hp(id)
                if not (human and game.agent_get_horse(0, id) >= 0) and not (id == me and w.driven) then
                    local p, f = E2E.position(id)
                    line[#line + 1] = string.format(
                        "A,%d,%d,%.3f,%.3f,%.3f,%.3f,%.3f,%d",
                        id,
                        human and 1 or 0,
                        p.x,
                        p.y,
                        p.z,
                        f.x,
                        f.y,
                        blood[id]
                    )
                end
            end
        end
    end
    out:write(table.concat(line, "|"), "\n")
end
local steps = {}
local function S(sec, start, each) steps[#steps + 1] = { sec, start, each } end
local function mark(name, vehicles, agents)
    shot, show, crowd = name, vehicles or {}, agents or false
    put("B|%.4f|%s", os.clock(), name)
end
local function cut()
    mark("gap")
    cfg.drive.camera = false
    keys()
    if w.driven then M.drive(nil) end
    store()
end
SHOTS(S, {
    mark = mark,
    cut = cut,
    set = set,
    away = away,
    look = look,
    me_at = me_at,
    cast = cast,
    keys = keys,
    T = T,
    a = a,
    b = b,
    big = big,
    small = small,
    X = X,
    Y = Y,
    base = base,
    cfg = cfg,
    hold = function() hold = {} end,
    foot = foot,
    riders = riders,
    terrain = function(on)
        terrain = on and 1 or 0
        M.native.terrain_enable(on)
    end,
    M = M,
    w = w,
    me = me,
    L = L,
})
local n, t0 = 0, 0
E2E.frame = function()
    if game.agent_is_alive(me) then game.agent_set_hit_points(me, 100, 0) end
    if n == 0 or w.time - t0 >= steps[n][1] then
        n, t0 = n + 1, w.time
        if not steps[n] then
            game.mission_cam_set_mode(0, 0, 0)
            game.key_is_down, game.mission_cam_set_position = real, real_cam
            out:close()
            local st = M.native.stats()
            local clean = st.faults == 0 and st.events_dropped == 0
            return E2E.finish(clean and 1 or 0, clean and 0 or 1)
        end
        steps[n][2]()
    end
    if steps[n][3] then steps[n][3](w.time - t0) end
    for _, q in ipairs(hold) do
        if game.agent_is_alive(q[1]) then E2E.place(q[1], q[2], q[3], 180, 0) end
    end
    record()
end
