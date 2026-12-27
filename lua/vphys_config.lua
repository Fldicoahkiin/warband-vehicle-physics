-- 与游戏侧有关的设置。物理参数在 vphys.ini。
return {
    -- 在哪些任务模板里启用。
    templates = { "mst_quick_battle_battle" },

    -- 场景 prop 名 -> vphys.ini 中的 [vehicle.<名称>]。任务开始时自动注册场景里的这些 prop。
    vehicles = {
        spr_cart = "cart",                               -- 双轮马车，450 kg
        spr_prison_cart = "prison_cart",                 -- 四轮囚车，2400 kg
        spr_winery_wine_cart_small_empty = "handcart",   -- 小推车，120 kg
    },

    -- 任务开始时在玩家身旁生成载具，用于没有载具的场景。count 设为 0 关闭。
    -- 按 props 的顺序依次取用，数量超过时从头循环。
    demo = { props = { "spr_cart", "spr_prison_cart", "spr_winery_wine_cart_small_empty", "spr_cart" }, count = 4 },

    -- 自动驾驶自检：在游戏内依次执行落地、驾驶、对撞、倾覆并写入 vphys.log。
    -- true 时自动选场地；也可写成 { x = 217, y = 184 } 指定场地中心，单位 m。
    selftest = false,

    terrain = {
        spacing = 1.0,         -- m，高度采样间距
        obstacle_height = 0.6, -- m，地面查询高出地形这么多时视为建筑或障碍
        max_samples = 160000,  -- 采样点上限，超出时自动加大间距
        clear_radius = 4.5,    -- m，载具周围不提取障碍，避免把载具自身当成障碍，应大于原点到车身最远处的距离
    },

    keys = {                   -- DirectInput 扫描码，任何时候都有效
        toggle = 0x4e,         -- 小键盘 +   登上最近的载具，再按一次下车
        forward = 0x48,        -- 小键盘 8
        backward = 0x50,       -- 小键盘 2
        left = 0x4b,           -- 小键盘 4
        right = 0x4d,          -- 小键盘 6
        brake = 0x4c,          -- 小键盘 5
        reset = 0x52,          -- 小键盘 0   扶正正在驾驶的载具，没有驾驶时扶正最近的
    },
    foot_keys = {              -- 另一组按键。骑马时无效，因为 W/A/S/D 还控制着马。V、B 在战团默认键位里没有占用
        toggle = 0x2f,         -- V
        forward = 0x11,        -- W
        backward = 0x1f,       -- S
        left = 0x1e,           -- A
        right = 0x20,          -- D
        brake = 0x39,          -- 空格
        reset = 0x30,          -- B
    },
    start_hint = "vphys: press V next to a vehicle to drive it",            -- 进入战场时显示；nil 关闭
    hint = "W/S drive, A/D steer, Space brake, B set upright, V get off",  -- 上车时显示，改了 foot_keys 要一起改；nil 关闭
    take_distance = 12.0,      -- m，可接管的最大距离

    sounds = {
        collision_light = "snd_hit_wood_wood",
        collision_heavy = "snd_shield_broken",
        overturned = "snd_body_fall_big",
        recovered = "snd_hit_wood_wood",
        heavy_impulse = 2500,  -- N*s，达到此冲量用重击音效
        min_interval = 0.15,   -- s，同一载具两次音效的最小间隔
    },

    -- 接管载具后的视角与乘坐。
    drive = {
        camera = true,         -- 镜头跟在车后；false 保持玩家视角
        distance = 9.0,        -- m，镜头到车的水平距离
        height = 4.0,          -- m，镜头高出车的高度
        ride = true,           -- 玩家站到车上随车移动，倾覆时落地并放开载具
        seat = { 0, 0.3, 0.45 }, -- m，站立点在 prop 局部坐标中的位置，坐姿时是双脚的位置
        animation = nil,       -- 驾驶时的动作名，例如 "anim_vphys_sit"；nil 为站立
        vehicles = {           -- 按载具类型覆盖上面的值，没写的沿用
            prison_cart = { distance = 13.0, height = 6.0, seat = { 0, -0.6, 3.15 } },
            handcart = { distance = 7.5, height = 3.2, seat = { 0.05, -0.1, 0.42 } },
        },
    },

    -- 载具撞到人和马。判定在 DLL 里，这里只决定后果。
    agents = {
        enabled = true,
        radius = 5.0,          -- m，检查载具周围多大范围内的人马，应大于车长的一半加马身长
        human = { 0.3, 0.3, 0.9, 80 },   -- 半宽、半长、半高（m）、质量（kg）
        horse = { 0.4, 1.1, 1.0, 500 },
        min_speed = 3.0,       -- m/s，载具自身撞向对方的速度低于此值时没有后果，人马撞上停着的车也是如此
        damage = 15.0,         -- 每超出 min_speed 1 m/s 的伤害，护甲之前。10 m/s 撞击为 105
        hurt_allies = false,   -- 同伴是否受伤；不受伤时仍会被撞倒
        interval = 1.0,        -- s，同一个人或马两次被撞的最小间隔
        push_time = 0.6,       -- s，被撞者在这段时间内被推向车的侧前方，避免被车碾上来带走
        push_side = 4.0,       -- m/s，向侧面推开的速度
        human_animation = "anim_strike_fall_back_rise",
        horse_animation = "anim_horse_rear",
        human_sound = "snd_blunt_hit",
        horse_sound = "snd_neigh",
    },

    effects = {                -- 粒子名，设为 nil 关闭
        dust = "psys_game_hoof_dust",      -- 行驶扬尘
        dust_speed = 2.5,                  -- m/s，超过此速度才扬尘
        dust_interval = 0.3,               -- s
        dust_strength = 6,                 -- 百分比，占粒子系统满发射量
        impact = "psys_dummy_smoke",       -- 撞击尘土
        impact_strength = 8,
        debris = "psys_dummy_straw",       -- 撞击碎屑
        debris_strength = 25,
        full_impulse = 4000,               -- N*s，达到此冲量时用满以上浓度
    },

    debug = false,             -- true 时每 10 秒把运行统计写入日志
}
