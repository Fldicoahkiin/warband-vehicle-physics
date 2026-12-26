-- 跑一遍 lua/vphys_selftest.lua 的 14 项检查：落地、驾驶、对撞、倾覆、写回、锁死、扶正。
local config, world = dofile("vphys_config.lua"), E2E.world()
config.selftest = true
world.selftest = dofile("vphys_selftest.lua")(E2E.M, world, config)

-- 自检由游戏脚本逐帧推进，结束时写出 "SELFTEST done"，run.ps1 以那一行为准。
E2E.frame = function() end
