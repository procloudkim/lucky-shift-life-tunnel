extends RefCounted

const Player := preload("res://scripts/player/player.gd")
const BladeSweep := preload("res://scripts/player/blade_sweep.gd")
const Catalog := preload("res://scripts/core/character_catalog.gd")
const Laser := preload("res://scripts/level/occluder_laser.gd")
const SWARM_APPROACH_SECONDS := 0.43
const BLADE_SWARM_APPROACH_SECONDS := 0.56
const BLADE_SWARM_ATTACK_MARGIN := 0.05
const SWARM_CONTACT_DEPTH := 0.70
const SWARM_CONTACT_WIDTH := 0.80
const AIM_YAW_LIMIT := 1.1
const AIM_SLOPE_LIMIT := tan(AIM_YAW_LIMIT)
const SHIELD_STAR_CONTACT_REACH := 0.90
const SHIELD_FRONT_CONTACT_REACH := 0.82
const LAUNCHER_PRIMARY_SPEED := 30.0
const SHIELD_CONTACT_HALF_WIDTH := 2.08
const SHIELD_FLANK_CLEARANCE := 2.8
const SHIELD_FLANK_RESERVE := 0.18
const SHIELD_LASER_LOOKAHEAD := 1.4
const SHIELD_LASER_CLEARANCE_PAD := 0.27
const LASER_CAPSULE_RADIUS := 0.32
const LASER_DODGE_CLEARANCE := 0.52
var blade_flank_blocker: Node3D
var blade_flank_side := 0.0
var blade_flank_pursuer: Node3D
var blade_flank_committed := false
var dash_down := false
var special_down := false
var dodge_target: Node3D
var dodge_lane := 0.0

func step(level) -> void:
	var p=level.player
	var blade: bool = p.profile.weapon == "blade"
	var check_staff_aim: bool = p.profile.weapon == "staff"
	var target: Node3D
	var nearest := INF
	for enemy in level.hazards.get_children():
		var ahead: float = p.position.z - enemy.position.z
		var gap: float = p.position.distance_to(enemy.position)
		if not enemy.dead and ahead > -1.0 and gap < nearest:
			if check_staff_aim and not _can_aim_at(p, enemy):
				continue
			target = enemy
			nearest = gap
	var blocker: Node3D
	for enemy in level.hazards.get_children():
		var ahead: float = p.position.z - enemy.position.z
		if not enemy.dead and enemy.kind == "armored" and ahead > -2.0 and ahead < 22.0:
			blocker = enemy
			break
	var flank := _shield_flank(p, blocker) if blocker != null else 0.0
	if blade:
		if blocker == null:
			blade_flank_blocker = null
		else:
			flank = _blade_shield_flank(level, blocker, flank)
	var seal_ready: bool = blade and (p.special_left <= 0.0 or p.special_prepare_left > 0.0)
	if p.profile.weapon != "blade" or seal_ready:
		for enemy in level.hazards.get_children():
			var gap: float = p.position.distance_to(enemy.position)
			if not enemy.dead and enemy.kind == "occluder" and p.position.z > enemy.position.z and gap < minf(17.0 if seal_ready else float(p.profile.range), float(p.profile.vision)):
				if check_staff_aim and not _can_aim_at(p, enemy):
					continue
				target = enemy
				nearest = gap
				break
	if blocker != null and p.position.z > blocker.position.z and (target == null or target.kind != "occluder") and (p.profile.weapon == "blade" or p.position.z - blocker.position.z < 10.0):
		if not check_staff_aim or _can_aim_at(p, blocker):
			target = blocker
			nearest = p.position.distance_to(blocker.position)
	for enemy in level.hazards.get_children():
		if not enemy.dead and enemy.kind == "swarm" and p.position.z > enemy.position.z and p.position.distance_to(enemy.position) < 4.0:
			if check_staff_aim and not _can_aim_at(p, enemy):
				continue
			target = enemy
			nearest = p.position.distance_to(enemy.position)
			break
	if p.profile.weapon == "bow" and blocker != null:
		var flank_swarm := _swarm_cutting_off_flank(level, p, blocker, flank)
		if flank_swarm != null:
			target = flank_swarm
			nearest = p.position.distance_to(flank_swarm.position)
	if p.profile.weapon == "launcher" and blocker != null and target != null and target.laser != null:
		if _can_finish_blocking_shield(p, blocker):
			target = blocker
			nearest = p.position.distance_to(blocker.position)
	if blade and blocker != null and target == blocker and _blade_should_save_sweep(p, blocker):
		target = blade_flank_pursuer
		nearest = p.position.distance_to(target.position)
	if target != null:
		var mark := _aim_mark(target)
		var eye_height := 1.45 if p.profile.weapon == "blade" else 1.55
		var offset: Vector3 = mark - (p.global_position + Vector3(0, eye_height, 0))
		p.aim = Vector2(clampf(atan2(offset.y, Vector2(offset.x, offset.z).length()), -0.9, 0.9), clampf(-atan2(offset.x, -offset.z), -AIM_YAW_LIMIT, AIM_YAW_LIMIT))
	var fire_reach: float = p.profile.range * p.attack_size + p.forward_speed * p.attack_interval * BladeSweep.START if blade else p.profile.range
	var use_primary: bool = target != null and nearest < minf(fire_reach, p.profile.vision) and _can_fire_while_balancing(p, false)
	var lane: float = target.position.x if p.profile.weapon == "blade" and target != null and nearest < 18.0 else 0.0
	var pickup_gap: float = p.forward_speed * 2.5
	for pickup in level.pickups.get_children():
		var ahead: float = p.position.z - pickup.position.z
		if not pickup.taken and pickup.kind in ["INVINCIBLE_STAR", "GRAVITY_ANCHOR", "TITAN_HEART"] and ahead > 0 and ahead < pickup_gap:
			pickup_gap = ahead
			lane = pickup.position.x - signf(pickup.position.x) * (0.4 if p.profile.weapon == "blade" else 0.6)
	var drift: float = 0.0 if p.has_doping("GRAVITY_ANCHOR") else p.gravity * sin(p.tilt_angle) * p.resistance
	lane = _evade_telegraphs(level, lane, drift, target)
	# Keep the shield flank unless the runner can finish the dodge and return to it.
	if blocker != null and not _star_reaches_shield(p, blocker) and not (blade and _wait_for_blade_flank(p, blocker, flank, drift)):
		var limit: float = p.bridge_width * 0.5 - 0.20
		var side := signf(flank - blocker.position.x)
		var shield_gap: float = p.position.z - blocker.position.z
		var safely_past: bool = is_instance_valid(dodge_target) and shield_gap < -1.0
		var time_to_shield := (shield_gap - 1.0) / maxf(1.0, p.forward_speed)
		var can_dodge := _can_dodge_before_shield(p, side, flank, lane, drift, time_to_shield)
		if blade and not safely_past and time_to_shield <= SHIELD_LASER_LOOKAHEAD and is_instance_valid(dodge_target) and dodge_target.laser != null:
			var started_inward: bool = side * (lane - flank) < 0.0 and side * p.velocity.x < 0.0
			if can_dodge or started_inward:
				can_dodge = _blade_can_return_after_laser(p, blocker, flank, lane, drift, time_to_shield)
			if not can_dodge:
				var outside := clampf(side * maxf(side * flank, side * lane), -limit, limit)
				var farther := side * maxf(side * outside, p.bridge_width * 0.5 - 0.55)
				lane = _blade_laser_lane(p, dodge_target, outside, farther, drift, LASER_CAPSULE_RADIUS + 0.04)
				dodge_lane = lane
		if is_instance_valid(dodge_target) and dodge_target.kind == "swarm" and not can_dodge:
			var outside_swarm: float = dodge_target.position.x + side * (SWARM_CONTACT_WIDTH + 0.45)
			if side * (dodge_target.position.x - blocker.position.x) > 0.0 and (blade or absf(outside_swarm) <= limit):
				lane = side * maxf(side * lane, minf(limit, side * outside_swarm))
				# Keep this side of the swarm when the shield drops out of steering.
				if blade:
					dodge_lane = lane
		if not safely_past and not can_dodge:
			lane = side * maxf(side * lane, side * flank)
	lane = clampf(lane, -p.bridge_width * 0.5 + 0.2, p.bridge_width * 0.5 - 0.2)
	var strafe := _strafe_axis(p.position.x, p.velocity.x, lane, drift)
	if blade and is_instance_valid(dodge_target) and dodge_target.kind == "swarm":
		strafe = _finish_swarm_dodge(p, lane, drift, strafe)
	if blade and strafe == 0.0 and blocker != null and p.has_doping("GRAVITY_ANCHOR") and not _star_reaches_shield(p, blocker):
		strafe = _anchored_flank_axis(p, blocker, flank, lane)
	Input.action_release("fire")
	if use_primary and (not blade or _blade_recoil_clears_laser(p, lane, drift, strafe)):
		Input.action_press("fire")
	Input.action_release("strafe_left")
	Input.action_release("strafe_right")
	if strafe != 0.0:
		Input.action_press("strafe_left" if strafe < 0.0 else "strafe_right")
	Input.action_release("dash")
	# The approach lane can overlap the Shift prompt while the runner is still supported.
	var rescue: bool = p.falling and p.can_clutch()
	if not dash_down and rescue:
		Input.action_press("dash")
		dash_down = true
	else:
		dash_down = false
	Input.action_release("special")
	# A close mob and a visible sniper are both valid reasons to spend the seal.
	var use_seal := false
	if seal_ready and target != null:
		# Leave an imminent lethal sweep on the lead swarm, then spend the seal on the trailing pack.
		use_seal = (target.kind == "occluder" and nearest <= 17.0
			or target.kind == "swarm" and nearest < 7.0 and not _swing_can_finish_swarm(p, target, INF))
	var ranged_special: bool = p.profile.weapon != "blade" and nearest < minf(float(p.profile.range),float(p.profile.vision))
	var can_start_special: bool = target != null and p.special_left <= 0.0 and (ranged_special or use_seal)
	if not special_down and (p.bomb_armed or (can_start_special and _can_fire_while_balancing(p, true))):
		Input.action_press("special")
		special_down = true
	else:
		special_down = false


func _shield_flank(runner, blocker) -> float:
	var limit: float = runner.bridge_width * 0.5 - 0.20
	var left: float = blocker.position.x - SHIELD_FLANK_CLEARANCE
	var right: float = blocker.position.x + SHIELD_FLANK_CLEARANCE
	var pass_left: bool = blocker.position.x >= 0.0
	if pass_left and left < -limit and right <= limit:
		pass_left = false
	elif not pass_left and right > limit and left >= -limit:
		pass_left = true
	return left if pass_left else right


func _blade_shield_flank(level, blocker, preferred: float) -> float:
	if is_instance_valid(blade_flank_blocker) and blade_flank_blocker == blocker:
		return blocker.position.x + blade_flank_side * SHIELD_FLANK_CLEARANCE
	blade_flank_blocker = blocker
	blade_flank_side = signf(preferred - blocker.position.x)
	blade_flank_pursuer = null
	blade_flank_committed = false
	var runner = level.player
	var flank := preferred
	var trail_limit := maxf(4.0, runner.forward_speed * 0.80)
	var other_lane: float = blocker.position.x - blade_flank_side * SHIELD_FLANK_CLEARANCE
	var crossing_limit: float = level.width_at(-blocker.position.z + 1.0) * 0.5 - 0.20
	for enemy in level.hazards.get_children():
		if enemy.dead or enemy.kind != "swarm":
			continue
		var behind: float = blocker.position.z - enemy.position.z
		var follows_flank: bool = blade_flank_side * (enemy.position.x - blocker.position.x) > SWARM_CONTACT_WIDTH
		if behind <= 0.0 or behind > trail_limit or not follows_flank:
			continue
		# The swarm's 4 m preparation radius can overlap the shield crossing.
		if behind <= 4.0 and absf(other_lane) <= crossing_limit:
			blade_flank_side = -blade_flank_side
			flank = other_lane
		var chase_depth := clampf(runner.position.z - enemy.position.z, 4.0, 24.0)
		var chase_seconds: float = (chase_depth - 4.0) / (runner.forward_speed + 1.2)
		if absf(enemy.position.x - flank) <= chase_seconds * 1.4 + SWARM_CONTACT_WIDTH + 0.35:
			blade_flank_pursuer = enemy
		break
	return flank


func _wait_for_blade_flank(runner, blocker, flank: float, drift: float) -> bool:
	if blade_flank_committed or not is_instance_valid(blade_flank_pursuer) or blade_flank_pursuer.dead or runner.falling:
		return false
	var remaining: float = (runner.position.z - blocker.position.z - 1.0) / maxf(1.0, runner.forward_speed)
	if remaining > 1.8:
		return true
	# Leave a lead for steering and recoil without giving the swarm the entire approach to follow.
	var projection := _forecast_lateral(runner, flank, remaining - SHIELD_FLANK_RESERVE, drift)
	var clearance: float = blade_flank_side * (projection.x - blocker.position.x)
	var can_wait := remaining > SHIELD_FLANK_RESERVE and clearance >= SHIELD_CONTACT_HALF_WIDTH + 0.30
	blade_flank_committed = not can_wait
	return can_wait


func _can_dodge_before_shield(runner, side: float, flank: float, lane: float, drift: float, time_to_shield: float) -> bool:
	if not is_instance_valid(dodge_target):
		return false
	var is_laser: bool = dodge_target.laser != null
	var timed_flank: bool = runner.profile.weapon in ["bow", "blade"] or (runner.profile.weapon == "launcher" and not is_laser)
	if not timed_flank:
		return is_laser and time_to_shield > dodge_target._attack_left + 0.28

	var dodge_seconds: float
	if is_laser:
		dodge_seconds = dodge_target._attack_left
	elif dodge_target.kind == "swarm":
		var distance_past := maxf(0.0, runner.position.z - dodge_target.position.z + SWARM_CONTACT_DEPTH)
		dodge_seconds = distance_past / maxf(1.0, runner.forward_speed)
	else:
		return false

	var return_distance := maxf(0.0, side * (flank - lane))
	var acceleration := maxf(0.1, runner.control_acceleration * float(runner.profile.balance) + side * drift - runner.lateral_drag)
	var toward_flank := minf(0.0, side * runner.velocity.x)
	var return_seconds := (sqrt(toward_flank * toward_flank + 2.0 * acceleration * return_distance) - toward_flank) / acceleration
	return time_to_shield > dodge_seconds + maxf(0.28, return_seconds)


func _anchored_flank_axis(runner, blocker, flank: float, lane: float) -> float:
	var distance: float = runner.position.z - blocker.position.z
	if runner.falling or distance <= 0.0 or distance > runner.forward_speed * SHIELD_LASER_LOOKAHEAD + SHIELD_FRONT_CONTACT_REACH:
		return 0.0
	var side := signf(flank - blocker.position.x)
	var bank := maxf(0.0, side * sin(blocker.rotation.z))
	var clearance := SHIELD_CONTACT_HALF_WIDTH + bank * 0.75
	var room: float = side * (lane - blocker.position.x)
	var lead: float = side * (runner.position.x - blocker.position.x)
	# An anchored runner stops sideways on neutral input, even with velocity to spare.
	return side if lead < clearance and room >= clearance else 0.0


func _blade_can_return_after_laser(runner, blocker, flank: float, lane: float, drift: float, remaining: float) -> bool:
	var side := signf(flank - blocker.position.x)
	if side * (lane - flank) >= 0.0:
		return true
	var inward_bank := maxf(0.0, side * sin(blocker.rotation.z))
	var clearance := SHIELD_CONTACT_HALF_WIDTH + SHIELD_LASER_CLEARANCE_PAD + inward_bank * 0.50
	var until_fire := clampf(dodge_target._attack_left, 0.0, remaining)
	if until_fire >= remaining:
		return false
	var start := Vector2(runner.position.x, runner.velocity.x)
	var at_fire := _forecast_steering(runner, start, lane, until_fire, drift)
	var at_crossing := _forecast_steering(runner, at_fire, flank, remaining - until_fire, drift)
	return side * (at_crossing.x - blocker.position.x) >= clearance


func _blade_should_save_sweep(runner, blocker) -> bool:
	if not is_instance_valid(blade_flank_pursuer) or blade_flank_pursuer.dead:
		return false
	if absf(runner.position.x - blocker.position.x) < SHIELD_CONTACT_HALF_WIDTH or _can_aim_at(runner, blocker):
		return false
	var gap: float = runner.position.z - blade_flank_pursuer.position.z - SWARM_CONTACT_DEPTH
	var closing: float = runner.forward_speed + (1.2 if blade_flank_pursuer.swarm_state == "PURSUE" else 0.0)
	# A swipe toward a passed flank would occupy the cooldown as the pursuer enters reach.
	return gap > 0.0 and gap / maxf(1.0, closing) <= runner.attack_interval * (1.0 + BladeSweep.START)


func _can_finish_blocking_shield(runner, blocker) -> bool:
	if runner.attack_left > 0.000001 or runner.special_prepare_left > 0.0:
		return false
	var distance: float = runner.position.z - blocker.position.z - SHIELD_FRONT_CONTACT_REACH
	var contact_time := distance / maxf(1.0, runner.forward_speed)
	if contact_time <= 0.0 or contact_time > SWARM_APPROACH_SECONDS:
		return false
	if absf(runner.position.x + runner.velocity.x * contact_time - blocker.position.x) > SHIELD_CONTACT_HALF_WIDTH:
		return false
	var aim := _aim_mark(blocker)
	var flight := Vector3(runner.global_position).distance_to(aim) / LAUNCHER_PRIMARY_SPEED
	if flight >= contact_time or not _can_aim_at(runner, blocker):
		return false
	var titan: bool = runner.attack_size > 1.0
	var matchup: float = 1.0 if titan else Catalog.matchup(runner.profile, blocker.element, blocker.kind)
	var facing := Vector3(runner.global_position).direction_to(aim)
	var armor_scale: float = runner._region_scale(blocker, {"direction": facing, "region": "guard"}, titan)
	return blocker.hp <= float(runner.profile.damage) * matchup * armor_scale


func _swarm_cutting_off_flank(level, runner, blocker, flank: float) -> Node3D:
	var shield_gap: float = runner.position.z - blocker.position.z
	# The next cast has to happen before centering on the narrow outside lane.
	if shield_gap <= 0.0 or shield_gap > runner.forward_speed * 0.60 or _star_reaches_shield(runner, blocker):
		return null
	var side := signf(flank - blocker.position.x)
	var edge: float = runner.bridge_width * 0.5 - 0.20
	var previous := INF
	var intercept: Node3D
	for enemy in level.hazards.get_children():
		if enemy.dead or enemy.kind != "swarm":
			continue
		var behind_shield: float = blocker.position.z - enemy.position.z
		if behind_shield <= 0.0 or behind_shield > 4.0 or behind_shield >= previous:
			continue
		if absf(enemy.position.x - flank) < SWARM_CONTACT_WIDTH and edge - side * enemy.position.x < SWARM_CONTACT_WIDTH:
			intercept = enemy
			previous = behind_shield
	return intercept


func _star_reaches_shield(runner, blocker) -> bool:
	var protected_time : float = float(runner.doping.get("INVINCIBLE_STAR", 0.0)) - runner.get_physics_process_delta_time()
	if protected_time <= 0.0:
		return false
	var speed: float = float(runner.profile.speed) + runner.combo_speed_gain
	var distance := maxf(0.0, runner.position.z - blocker.position.z - SHIELD_STAR_CONTACT_REACH)
	return speed * protected_time >= distance


func _aim_mark(target) -> Vector3:
	if target.kind == "swarm":
		return target.hit_regions[0].get_child(0).global_position
	if target.kind == "occluder":
		return target.laser.crystal.global_position
	if target.guard != null:
		return target.guard.core.global_position if target.guard.state == "open" else target.guard.plate.global_position
	return target.global_position + Vector3(0, target.height * 0.2, 0)


func _can_aim_at(runner, target) -> bool:
	# A staff bolt cannot follow a reticle clamped in front of a passed enemy.
	var offset := _aim_mark(target) - Vector3(runner.global_position)
	return offset.z < 0.0 and absf(offset.x) <= -offset.z * AIM_SLOPE_LIMIT


func _blade_swarm_body_damage(runner, swarm, titan: bool) -> float:
	var matchup: float = 1.0 if titan else Catalog.matchup(runner.profile, swarm.element, swarm.kind)
	return float(runner.profile.damage) * matchup


func _swing_can_finish_swarm(runner, swarm, seconds: float) -> bool:
	var cut: BladeSweep = runner.swing
	if cut == null or cut.hits.has(swarm.get_instance_id()):
		return false
	var available := minf(cut.interval * BladeSweep.END - cut.age, seconds)
	if available <= 0.0:
		return false
	var titan: bool = cut.shot.size > 1.0
	var damage := _blade_swarm_body_damage(runner, swarm, titan)
	damage *= 1.0 + maxf(cut.bonus, float(cut.shot.reserved_bonus))
	if damage < swarm.hp:
		return false
	# Estimate whether the moving target can enter this swing before its active window closes.
	var ahead: float = runner.position.z - swarm.position.z
	var depth := maxf(0.0, ahead - runner.forward_speed * available)
	var lateral: float = swarm.position.x - runner.position.x - runner.velocity.x * available
	var reach: float = cut.shot.reach
	return Vector2(lateral, depth).length_squared() <= reach * reach


func _needs_blade_dodge(runner, swarm, seconds: float) -> bool:
	var middle := (BladeSweep.START + BladeSweep.END) * 0.5
	var ready := maxf(runner.attack_left, runner.special_prepare_left)
	var next_cut: float = ready + runner.attack_interval * middle
	if _blade_swarm_body_damage(runner, swarm, runner.attack_size > 1.0) < swarm.hp:
		# A body hit that leaves health cannot clear the path on its own.
		next_cut += runner.attack_interval
	if _swing_can_finish_swarm(runner, swarm, seconds):
		next_cut = minf(next_cut, maxf(0.0, runner.swing.interval * middle - runner.swing.age))
	var next_seal: float = runner.special_prepare_left if runner.special_prepare_left > 0.0 else runner.special_left + 0.10
	return seconds <= minf(next_cut, next_seal) + BLADE_SWARM_ATTACK_MARGIN


func _opening_sweep_leaves_followup(runner, target, swarm, seconds: float) -> bool:
	if target == null or target == swarm or target.kind != "swarm" or runner.swing != null or runner.attack_left > 0.000001 or runner.special_left <= seconds:
		return false
	var closing: float = runner.forward_speed + 1.2
	var reach: float = runner.profile.range * runner.attack_size
	var fire_reach: float = reach + runner.forward_speed * runner.attack_interval * BladeSweep.START
	var wait := maxf(0.0, (runner.position.z - target.position.z - fire_reach) / closing)
	var middle: float = wait + runner.attack_interval * (BladeSweep.START + BladeSweep.END) * 0.5
	var depth: float = runner.position.z - swarm.position.z - closing * middle
	return seconds < middle + runner.attack_interval and depth > reach + SWARM_CONTACT_DEPTH


func _finish_swarm_dodge(runner, lane: float, drift: float, axis: float) -> float:
	var phase: String = dodge_target.swarm_state
	if phase != "PREPARE" and phase != "LUNGE":
		return axis
	var side := signf(lane - dodge_target.position.x)
	if side * axis > 0.0:
		return axis
	var gap: float = runner.position.z - dodge_target.position.z
	var lunge: Vector3 = dodge_target._lunge_direction * 3.6 if phase == "LUNGE" else Vector3.ZERO
	var seconds := maxf(0.0, gap - SWARM_CONTACT_DEPTH) / maxf(1.0, runner.forward_speed + lunge.z)
	var clearance := SWARM_CONTACT_WIDTH + 0.28
	if seconds > 0.32 or gap < -SWARM_CONTACT_DEPTH or side * (lane - dodge_target.position.x) < clearance or side * (lane - runner.position.x) <= 0.20:
		return axis
	var outward := maxf(0.0, side * runner.velocity.x)
	var braking := maxf(0.1, runner.control_acceleration * float(runner.profile.balance) + runner.lateral_drag - side * drift)
	var stop: float = side * runner.position.x + outward * outward / (2.0 * braking)
	if stop >= runner.bridge_width * 0.5 - runner.edge_margin:
		return axis
	var predicted := _forecast_lateral(runner, lane, seconds, drift)
	var threat_x: float = dodge_target.position.x + lunge.x * seconds
	return side if side * (predicted.x - threat_x) < clearance else axis


func _evade_telegraphs(level, lane: float, drift: float, aim_target: Node3D) -> float:
	var runner = level.player
	var threat: Node3D
	var left := INF
	if not runner.has_doping("INVINCIBLE_STAR"):
		for hazard in level.hazards.get_children():
			var offset: Vector3 = hazard.position - runner.position
			if hazard.dead or offset.z > 0.5 or offset.z < -30.0:
				continue
			if hazard.laser != null and offset.length_squared() < 900.0 and hazard._attack_left <= 0.40 and hazard._attack_left < left:
				threat = hazard
				left = hazard._attack_left
			elif hazard.kind == "swarm":
				var eta := maxf(0.0, -offset.z - SWARM_CONTACT_DEPTH) / maxf(1.0, runner.forward_speed)
				var blade: bool = runner.profile.weapon == "blade"
				var approach_seconds := BLADE_SWARM_APPROACH_SECONDS if blade else SWARM_APPROACH_SECONDS
				var pursuing: bool = hazard.swarm_state == "PURSUE" and offset.z < 0.0 and eta <= approach_seconds
				var on_path := absf(offset.x - runner.velocity.x * eta) < SWARM_CONTACT_WIDTH
				var pursuit_eta: float = eta * runner.forward_speed / (runner.forward_speed + 1.2)
				var early_followup: bool = blade and on_path and hazard.swarm_state == "PURSUE" and pursuit_eta <= BLADE_SWARM_APPROACH_SECONDS 						and _opening_sweep_leaves_followup(runner, aim_target, hazard, pursuit_eta)
				var steering_early: bool = early_followup or (pursuing and (on_path or hazard == dodge_target))
				var close_telegraph: bool = offset.z > -4.0 and (
					(hazard.swarm_state == "PREPARE" and absf(offset.x) < SWARM_CONTACT_WIDTH)
					or (hazard == dodge_target and hazard.swarm_state in ["PREPARE", "LUNGE"]))
				if not (steering_early or close_telegraph):
					continue
				if blade and hazard != dodge_target and not early_followup and not _needs_blade_dodge(runner, hazard, eta):
					continue
				var due: float = eta if steering_early else hazard.swarm_left
				if due < left:
					threat = hazard
					left = due
	if threat == null:
		dodge_target = null
		return lane
	var limit: float = runner.bridge_width * 0.5 - 0.55
	if dodge_target != threat:
		var side := -signf(runner.position.x) if absf(runner.position.x) > 0.25 else -signf(threat.position.x)
		if is_zero_approx(side):
			side = 1.0
		var keep_lane := false
		if threat.kind == "swarm" and is_instance_valid(dodge_target) and (dodge_target.kind == "swarm" or runner.profile.weapon == "launcher"):
			var away := signf(runner.position.x - threat.position.x)
			# A second swarm can prepare as the first dies. Don't steer back across the new one.
			keep_lane = (side != away and away * runner.velocity.x > 0.0
				and away * (dodge_lane - runner.position.x) > 0.0)
		dodge_target = threat
		if not keep_lane:
			if threat.kind == "swarm":
				var separation: float = runner.position.x - threat.position.x
				var away := signf(separation)
				var already_evading: bool = runner.profile.weapon == "launcher" and away * runner.velocity.x > 0.0
				if (absf(separation) > 0.20 or already_evading) and side != away and limit - away * runner.position.x >= 1.0:
					side = away
			dodge_lane = clampf(runner.position.x + side * 1.9, -limit, limit)
			if runner.profile.weapon == "blade" and threat.laser != null and not runner.falling:
				var opposite := clampf(runner.position.x - side * 1.9, -limit, limit)
				dodge_lane = _blade_laser_lane(runner, threat, dodge_lane, opposite, drift)
	return clampf(dodge_lane, -limit, limit)


func _strafe_axis(x: float, velocity: float, lane: float, drift: float) -> float:
	var correction := (lane - x) * 32.0 - velocity * 12.0 - drift
	return signf(correction) if absf(correction) > 2.1 else 0.0


func _forecast_lateral(runner, lane: float, seconds: float, drift: float) -> Vector2:
	return _forecast_steering(runner, Vector2(runner.position.x, runner.velocity.x), lane, seconds, drift)


func _forecast_steering(runner, start: Vector2, lane: float, seconds: float, drift: float) -> Vector2:
	var dt: float = runner.get_physics_process_delta_time()
	var x := start.x
	var velocity := start.y
	var steering: float = runner.control_acceleration * float(runner.profile.balance)
	var drag: float = runner.lateral_drag
	var anchored: bool = runner.has_doping("GRAVITY_ANCHOR")
	for _tick in ceili(maxf(seconds, 0.0) / dt - 0.00001):
		var axis := _strafe_axis(x, velocity, lane, drift)
		if anchored and axis == 0.0:
			velocity = 0.0
		velocity = move_toward(velocity + (drift + axis * steering) * dt, 0.0, drag * dt)
		x += velocity * dt
	return Vector2(x, velocity)


func _blade_laser_lane(runner, threat, preferred: float, opposite: float, drift: float, margin := LASER_DODGE_CLEARANCE) -> float:
	var timer: float = threat._attack_left
	var first := _forecast_lateral(runner, preferred, timer, drift)
	var source_x: float = threat.laser.origin.x if threat.laser.locked else threat.laser.crystal.global_position.x
	var follows_ray: bool = (preferred - runner.position.x) * (source_x - runner.position.x) > 0.0
	var first_clearance := _laser_shot_clearance(runner, threat, preferred, first.x, timer, drift)
	if first_clearance >= (LASER_DODGE_CLEARANCE if follows_ray else LASER_CAPSULE_RADIUS):
		return preferred
	var other := _forecast_lateral(runner, opposite, timer, drift)
	var side := signf(other.x)
	var braking := maxf(0.1, runner.control_acceleration * float(runner.profile.balance) + runner.lateral_drag - side * drift)
	var outward := maxf(0.0, side * other.y)
	var stop := absf(other.x) + outward * outward / (2.0 * braking)
	if stop >= runner.bridge_width * 0.5 - runner.edge_margin * 0.5:
		return preferred
	var clearance := _laser_shot_clearance(runner, threat, opposite, other.x, timer, drift)
	return opposite if clearance >= margin and clearance > first_clearance else preferred


func _laser_shot_clearance(runner, threat, lane: float, shot_x: float, timer: float, drift: float, initial := Vector2.INF) -> float:
	var laser: Laser = threat.laser
	var shot_z: float = runner.global_position.z - runner.forward_speed * timer
	if laser.locked:
		if absf(laser.direction.z) < 0.001:
			return INF
		var travel := (shot_z - laser.origin.z) / laser.direction.z
		return absf(shot_x - laser.origin.x - laser.direction.x * travel) if travel >= 0.0 else INF
	var origin: Vector3 = laser.crystal.global_position
	var until_lock := maxf(0.0, timer - Laser.LOCK)
	var start := initial if initial.is_finite() else Vector2(runner.position.x, runner.velocity.x)
	var lock_point := _forecast_steering(runner, start, lane, until_lock, drift)
	var lock_z: float = runner.global_position.z - runner.forward_speed * until_lock
	if shot_z <= origin.z or lock_z <= origin.z:
		return INF
	# Once locked, the intersection at the runner's depth continues moving toward the crystal.
	var ray_x := origin.x + (lock_point.x - origin.x) * (shot_z - origin.z) / (lock_z - origin.z)
	return absf(shot_x - ray_x)


func _blade_recoil_clears_laser(runner, lane: float, drift: float, axis: float) -> bool:
	if runner.attack_left > 0.000001 or is_zero_approx(axis) or runner.has_doping("GRAVITY_ANCHOR"):
		return true
	if not is_instance_valid(dodge_target) or dodge_target.laser == null:
		return true
	var pattern: Array = Player.RECOIL_PATTERNS["blade"]
	var direction: float = pattern[runner.shots % pattern.size()]
	if direction * axis >= 0.0:
		return true
	var push: float = direction * runner.profile.recoil * runner.recoil_output * runner.resistance
	var start := Vector2(runner.position.x, runner.velocity.x + push)
	var until_fire: float = dodge_target._attack_left
	var at_fire := _forecast_steering(runner, start, lane, until_fire, drift)
	return _laser_shot_clearance(runner, dodge_target, lane, at_fire.x, until_fire, drift, start) >= LASER_CAPSULE_RADIUS + 0.04


func _can_fire_while_balancing(runner, special: bool) -> bool:
	if runner.falling:
		return false
	if runner.has_doping("GRAVITY_ANCHOR") or runner.has_doping("INVINCIBLE_STAR"):
		return true
	var side := signf(runner.position.x)
	var pattern: Array = Player.RECOIL_PATTERNS[runner.profile.weapon]
	var shot: int = runner.special_shots if special else runner.shots
	if side * float(pattern[shot % pattern.size()]) <= 0.0:
		return true
	var outward := maxf(0.0, runner.velocity.x * side)
	var outward_tilt: float = runner.gravity * sin(runner.tilt_angle) * runner.resistance * side
	var braking := maxf(0.1, runner.control_acceleration * float(runner.profile.balance) + runner.lateral_drag - outward_tilt)
	# Keep a physics tick and part of the recovery prompt distance in reserve for recoil.
	var stop_distance: float = outward * runner.get_physics_process_delta_time() + outward * outward / (2.0 * braking)
	return absf(runner.position.x) + stop_distance + runner.edge_margin * 0.25 < runner.bridge_width * 0.5
