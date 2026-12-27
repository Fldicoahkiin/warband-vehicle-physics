-- 键盘驾驶：run.ps1 发送真实按键，这里核对结果。依次按 V 上车、W 前进、W+D 右转、空格刹车、V 下车、W 步行。
-- 检查：能上车、能开走、站在车上不走动、能转向、能刹停、下车后能正常步行。
local M, world = E2E.M, E2E.world()
local player = world.player
local KEY = { forward = 0x11, right = 0x20, brake = 0x39 }
local down = function(key) return (game.key_is_down(key)) end

local cart
for _, v in ipairs(world.list) do
    if v.type == "cart" then cart = v end
end
local X, Y = E2E.open_field(24)
for _, v in ipairs(world.list) do
    if v ~= cart then M.teleport(v.prop, E2E.pose(X + 40, Y - 30 + v.prop % 10 * 6, 0.7, 0)) end
end
M.teleport(cart.prop, E2E.pose(X, Y, 0.7, 180))
E2E.place(player, X + 3, Y, 0)

-- 车转弯时人物会原地转身，不算走动
local turns = { [game.const.anim_turn_right] = true, [game.const.anim_turn_left] = true }
local began, standing, turning, left_at = world.time, nil, nil, nil
local got = { boarded = false, drove = false, still = true, steered = false, stopped = false, walked = false }
local function facing() return math.atan2(cart.pos.rot.f.x, cart.pos.rot.f.y) end

E2E.log("KEYS ready")
E2E.frame = function()
    local speed, animation = math.abs(cart.speed), game.agent_get_animation(0, player, 0)
    if world.driven == cart then
        got.boarded = true
        standing = standing or animation
        if down(KEY.forward) then
            if speed > 2 then got.drove = true end
            if world.time - began > 1 and animation ~= standing and not turns[animation] and got.still then
                got.still = false
                E2E.logf("KEYS moving: animation %d, %d when boarding, speed modifier %d", animation, standing, game.agent_get_speed_modifier(0, player))
            end
        end
        if down(KEY.right) then
            turning = turning or facing()
            if math.abs(math.sin(facing() - turning)) > 0.3 then got.steered = true end
        end
        if down(KEY.brake) and got.drove and speed < 0.2 then got.stopped = true end
    elseif got.boarded then
        local at = E2E.position(player)
        left_at = left_at or { x = at.x, y = at.y }
        if down(KEY.forward) and (at.x - left_at.x) ^ 2 + (at.y - left_at.y) ^ 2 > 1 then got.walked = true end
    end
    if world.time - began > 18 then
        local passed, failed = 0, 0
        for name, ok in pairs(got) do
            E2E.log("KEYS", ok and "PASS" or "FAIL", name)
            if ok then passed = passed + 1 else failed = failed + 1 end
        end
        E2E.finish(passed, failed)
    end
end
