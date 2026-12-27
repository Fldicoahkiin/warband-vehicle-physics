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
agent_get_position = 1710
agent_set_position = 1711
agent_get_horse = 1714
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
try_for_agents = 12
agent_is_human = 1704
agent_is_ally = 1706
agent_is_active = 1712
agent_is_wounded = 1703
agent_get_rider = 1715
agent_get_party_id = 1716
agent_get_troop_id = 1718
store_agent_hit_points = 1720
agent_set_hit_points = 1721
agent_deliver_damage_to_agent = 1722
agent_set_scripted_destination = 1730
agent_set_scripted_destination_no_attack = 1748
agent_clear_scripted_mode = 1735
agent_set_speed_limit = 1736
agent_fade_out = 1749
agent_get_speed = 1689
agent_get_speed_modifier = 2067
agent_set_speed_modifier = 2093
agent_get_team = 1770
agent_set_team = 1771
agent_get_look_position = 1709
agent_set_look_target_position = 1744
agent_set_horse = 3313
spawn_horse = 1973
spawn_agent = 1972
finish_mission = 1907
set_mission_result = 1906
main_hero_fallen = 1006
store_trigger_param_1 = 2071
set_trigger_result = 2075
spawn_around_party = 1100
start_encounter = 1300
party_add_members = 1610
party_get_num_companions = 1601
party_set_flags = 1603
party_relocate_near_party = 1623
party_get_current_terrain = 1608
party_get_battle_opponent = 1680
party_is_active = 132
party_set_position = 1626
party_get_position = 1625
troop_raise_attribute = 1520
troop_raise_skill = 1521
troop_add_item = 1530
troop_equip_items = 1533
troop_set_health = 1560
store_current_scene = 2211
store_current_hours = 2270
change_screen_return = 2040
change_screen_mission = 2048
change_screen_map = 2052
jump_to_menu = 2060
set_jump_mission = 1911
jump_to_scene = 1910
scene_set_day_time = 1266
scene_set_disable_grass = 4509
scene_set_hill_height = 4511
scene_set_ruggedness = 4512
scene_set_vegetation = 4513
scene_set_region_type = 4515
scene_set_outer_terrain = 4503
heal_party = 1225
store_troop_health = 2175
party_count_companions_of_type = 1631
entry_point_get_position = 1780
get_battle_advantage = 1690
mission_get_time_speed = 2002
mission_set_time_speed = 2003
mission_enable_talk = 1935
make_screenshot = 3032
agent_set_animation = 1740
agent_get_animation = 1768
agent_get_attack_action = 1763
remove_party = 1232
disable_party = 1230
set_battle_advantage = 1691
set_party_battle_mode = 1020
modify_visitors_at_site = 1261
reset_visitors = 1262
set_visitors = 1264
party_get_slot = 521
party_set_slot = 501
get_player_agent_own_troop_kill_count = 1705
party_get_morale = 1671
mission_cam_set_aperture = 2014
mission_cam_get_aperture = 2013

lhs_operations = [
	mission_cam_get_aperture,
	store_trigger_param_1,
	agent_get_speed_modifier,
	get_player_agent_own_troop_kill_count,
	party_get_morale,
	party_get_slot,
	try_for_prop_instances,
	position_get_x,
	position_get_distance_to_terrain,
	get_player_agent_no,
	agent_get_horse,
	prop_instance_get_position,
	store_mission_timer_a_msec,
	try_for_agents,
	agent_get_rider,
	agent_get_party_id,
	agent_get_troop_id,
	store_agent_hit_points,
	agent_get_team,
	party_get_num_companions,
	party_get_current_terrain,
	party_get_battle_opponent,
	store_current_scene,
	store_current_hours,
	store_troop_health,
	party_count_companions_of_type,
	get_battle_advantage,
	mission_get_time_speed,
	agent_get_animation,
	agent_get_attack_action,
]

global_lhs_operations = [
]

can_fail_operations = [
	key_is_down,
	game_in_multiplayer_mode,
	agent_is_alive,
	prop_instance_is_valid,
	agent_is_human,
	agent_is_ally,
	agent_is_active,
	agent_is_wounded,
	main_hero_fallen,
	party_is_active,
]
