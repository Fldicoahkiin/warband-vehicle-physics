-- 由 tools/blender_export.py 生成。vphys_game.lua 启动时读取，与 vphys_config.lua 合并。
return {
    vehicles = {
        spr_vphys_crate = "vphys_crate",
        spr_vphys_flatbed = "vphys_flatbed",
        spr_vphys_log = "vphys_log",
        spr_vphys_ram = "vphys_ram",
        spr_vphys_tower = "vphys_tower",
        spr_vphys_wagon = "vphys_wagon",
        spr_vphys_wedge = "vphys_wedge",
    },
    drive = {
        vphys_flatbed = { seat = { 0, 0.6, 0.53 }, distance = 9, height = 4 },
        vphys_ram = { seat = { 0, -2.2, 0.05 }, distance = 12, height = 5 },
        vphys_wagon = { seat = { 0, 1.6, 0.79 }, animation = "anim_vphys_sit", distance = 9.5, height = 4.2 },
        vphys_wedge = { seat = { 0, -0.45, 0.84 }, distance = 10, height = 4.5 },
    },
    -- 自定义战斗开始时在玩家前方各生成一台，便于试车。随模组发布前删掉这一行。
    demo = { props = { "spr_vphys_crate", "spr_vphys_flatbed", "spr_vphys_log", "spr_vphys_ram", "spr_vphys_tower", "spr_vphys_wagon", "spr_vphys_wedge" }, count = 7 },
}
