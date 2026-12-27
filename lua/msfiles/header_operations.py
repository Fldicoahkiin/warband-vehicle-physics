# 游戏脚本用到的模块系统操作码。模组已有自己的 header_operations.py 时用模组的，不用这一份。

try_for_agents = 12
try_for_prop_instances = 16
key_is_down = 70
game_in_multiplayer_mode = 419
play_sound_at_position = 599
position_get_x = 726
position_set_z_to_ground_level = 791
position_get_distance_to_terrain = 792
display_message = 1106
get_player_agent_no = 1700
agent_is_alive = 1702
agent_is_human = 1704
agent_is_ally = 1706
agent_get_position = 1710
agent_set_position = 1711
agent_get_horse = 1714
agent_get_rider = 1715
agent_deliver_damage_to_agent = 1722
agent_set_animation = 1740
agent_get_animation = 1768
agent_get_speed_modifier = 2067
agent_set_speed_modifier = 2093
get_scene_boundaries = 1799
prop_instance_is_valid = 1838
prop_instance_get_position = 1850
prop_instance_set_position = 1855
particle_system_burst = 1969
set_spawn_position = 1970
spawn_scene_prop = 1974
mission_cam_set_mode = 2001
mission_cam_set_position = 2011
set_fixed_point_multiplier = 2124
store_mission_timer_a_msec = 2365
agent_cancel_current_animation = 3322

lhs_operations = [
	agent_get_animation,
	agent_get_horse,
	agent_get_rider,
	agent_get_speed_modifier,
	get_player_agent_no,
	position_get_distance_to_terrain,
	position_get_x,
	prop_instance_get_position,
	store_mission_timer_a_msec,
	try_for_agents,
	try_for_prop_instances,
]

global_lhs_operations = [
]

can_fail_operations = [
	agent_is_alive,
	agent_is_ally,
	agent_is_human,
	key_is_down,
	game_in_multiplayer_mode,
	prop_instance_is_valid,
]
