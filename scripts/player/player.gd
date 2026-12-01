extends CharacterBody3D

const Audio := preload("res://scripts/audio/sfx_gen.gd")
const InputPolicy := preload("res://scripts/core/input_policy.gd")

signal run_failed(reason: String)
signal fired(weapon: String)
signal attack_resolved(result: Dictionary)
signal hit_confirmed(feedback: String)
signal shifted(clutch: bool)
signal flip_footfall(landing: bool, point: Vector3, normal: Vector3)
signal advanced
signal damaged_from(screen_direction: Vector2)

const Catalog := preload("res://scripts/core/character_catalog.gd")
const DOPING_SECONDS := {"HASTE_ELIXIR": 8.0, "INVINCIBLE_STAR": 5.0, "TITAN_HEART": 6.0, "GRAVITY_ANCHOR": 10.0}
const RECOIL_PATTERNS := {"blade":[1.0,1.0,-0.75],"staff":[1.0,1.0,-1.0],"bow":[1.0,1.0,1.0,-1.0],"launcher":[1.0,-1.0],"rift":[1.0,1.0,-1.0,-1.0]}
const COMBO_SEED_SALT := 0xC05B0
const SURGE_SECONDS := 4.0
const SURGE_RAMP := 0.25
const BladeSweep := preload("res://scripts/player/blade_sweep.gd")
const MagicBolt := preload("res://scripts/player/magic_bolt.gd")
const LauncherRound := preload("res://scripts/player/launcher_round.gd")
var projectiles: Array[MagicBolt] = []
var _sticky_round: LauncherRound
var bomb_armed: bool:
	get: return _sticky_round != null and _sticky_round.can_detonate()
var _projectile_reservation := 0
var swing: BladeSweep

const SHIELD_REACH := 18.0
const SHIELD_RADIUS := 3.0
const SHIELD_OUTPUT := 2.0

@export var recoil_growth_k := 0.35
@export var flip_prepare_seconds := 0.10
@export var flip_flight_seconds := 1.15
@export var flip_air_control := 0.45
@export var flip_recovery_seconds := 0.65
@export var flip_cooldown_seconds := 2.4
@export var flip_landing_cap := 2.2
var flip_state := "READY"
var flip_left := 0.0
var flip_cooldown := 0.0
var flip_air_time := 0.0
var flips_started := 0
var flip_landings := 0
var last_flip_landing := {}
var flip_contact := ""
var _flip_recovery_phase := 0.0
var mastery_flip_recovered := false
var mastery_clutch := false
var _mastery_flip_guarded := false
var _mastery_landing := {}
@export var bridge_width := 8.0
@export var surface_y := 0.0
@export var tilt_acceleration := 7.5
@export var tilt_period := 6.0
@export var control_acceleration := 18.0
@export var lateral_drag := 2.0
@export var gravity := 24.0
@export var fall_depth := 3.0
@export var edge_margin := 0.35
@export var dash_duration := 0.18
@export var dash_multiplier := 3.5
@export var shockwave_radius := 4.5

var tilt_angle := 0.0
var external_tilt := false
var bridge_floor: StaticBody3D
var _motion_bounds := BoxShape3D.new()
var _motion_contact_query := PhysicsShapeQueryParameters3D.new()
var edge_exposure_time := 0.0
var doping: Dictionary = {}
var profile: Dictionary = {}
var active := false
var failed := false
var health := 0.0
var elapsed := 0.0
var kill_combo := 0
var best_combo := 0
var combo_speed_gain := 0.0
var surge_bonus := 0.0
var _catalog_speed := 0.0
var _combo_rng := RandomNumberGenerator.new()
# Each pair holds the kill time and rolled bonus. Overlapping envelopes use their maximum.
var _combo_pulses: Array[Vector2] = []
var shots := 0
var special_shots := 0
var attack_serial := 0
var special_left := 0.0
var special_prepare_left := 0.0
var _input_release_pending := false
var rescues := 0
var falling := false
var fall_elapsed := 0.0
var cooldown_left := 0.0
var dash_left := 0.0
var third_person_left := 0.0
var aim := Vector2.ZERO
var attack_left := 0.0
var _contact_left := 0.0
var fall_side := 0
var fall_from_laser := false
var laser_source_side := 0
var _laser_push_side := 0
var _laser_until := -1.0
var _unshoved_x := 0.0
var _unshoved_vx := 0.0
var _dash_hits := {}
var _clutch_from := 0.0
var _captured_mouse := false
var _fate_star_camera := false
var _fate_input_pending := false
var _shot_trace := {}
var _base_damage := 1.0
var recoil_applied := 0.0
var trait_hits := 0
var trait_ready := false
var trait_active_left := 0.0
var trait_shift_left := 0.0
var _trait_rule: Dictionary = {}
var _trait_shift_credited := false
var _shot_bonus := 0.0
var _shot_targets := {}
var _firing := false
@onready var presentation := $Presentation
@onready var camera: Camera3D = $Presentation/Camera3D
var sfx: Audio

var recoil_output: float:
	get: return _recoil_for_damage(float(profile.damage))
var resistance: float:
	get: return 80.0 / (float(profile.mass) * float(profile.balance))
var grace_seconds: float:
	get: return 0.35 if profile.get("base") == "wanderer" else 0.25
var balance_ratio: float:
	get: return global_position.x / (bridge_width * 0.5)


var forward_speed: float:
	get: return (float(profile.speed) + combo_speed_gain) * (1.0 + surge_bonus) * (1.4 if has_doping("HASTE_ELIXIR") else 1.0)
var attack_interval: float:
	get: return maxf(1.0 / 60.0, float(profile.interval) / (1.8 if has_doping("HASTE_ELIXIR") else 1.0))
var attack_size: float:
	get: return 3.0 if has_doping("TITAN_HEART") else 1.0


func credit_kill(in_middle: bool) -> void:
	if not active:
		return
	kill_combo += 1
	best_combo = maxi(best_combo, kill_combo)
	if kill_combo % 5 != 0:
		return
	var stage := mini(14, floori(kill_combo / 5.0))
	var gain := _catalog_speed * (0.04 + 0.02 * stage)
	var full_gain := clampf(12.0 - float(profile.speed), 0.0, gain)
	combo_speed_gain = full_gain + 0.25 * (gain - full_gain)
	if in_middle:
		var roll := _combo_rng.randf()
		var bonus := 0.10 if roll < 0.4 else (0.15 if roll < 0.8 else 0.20)
		_combo_pulses.append(Vector2(elapsed, bonus))


func _step_combo_surge() -> void:
	surge_bonus = 0.0
	for index in range(_combo_pulses.size() - 1, -1, -1):
		var pulse := _combo_pulses[index]
		var age := maxf(0.0, elapsed - pulse.x)
		if age >= SURGE_SECONDS:
			_combo_pulses.remove_at(index)
			continue
		var envelope := minf(1.0, minf(age, SURGE_SECONDS - age) / SURGE_RAMP)
		surge_bonus = maxf(surge_bonus, pulse.y * envelope)


func end_combo_surge() -> void:
	_combo_pulses.clear()
	surge_bonus = 0.0


func _break_combo() -> void:
	kill_combo = 0
	combo_speed_gain = 0.0
	end_combo_surge()


func has_doping(kind: String) -> bool:
	return float(doping.get(kind, 0.0)) > 0.000001


func apply_doping(kind: String) -> bool:
	if not active or not DOPING_SECONDS.has(kind):
		return false
	doping[kind] = DOPING_SECONDS[kind]
	if kind in ["GRAVITY_ANCHOR", "INVINCIBLE_STAR"]:
		_mastery_flip_guarded = true
		_mastery_landing.clear()
		_laser_until = -1.0
	if kind == "GRAVITY_ANCHOR":
		velocity.x = 0.0
	if kind == "INVINCIBLE_STAR":
		_fate_star_camera = false
		_dash_hits.clear()
		_star_guard()
	sfx.play_chime()
	return true


func clear_doping() -> void:
	doping.clear()
	_fate_star_camera = false
	if is_instance_valid(sfx):
		sfx.star_active = false


func floor_height(x: float) -> float:
	return surface_y - x * tan(tilt_angle) if external_tilt else surface_y


func sync_tunnel(width: float, angle: float) -> void:
	var old_height := floor_height(global_position.x)
	var follows_floor := not falling and is_on_floor()
	bridge_width = width
	tilt_angle = angle
	external_tilt = true
	if follows_floor and absf(global_position.x) <= width * 0.5:
		global_position.y += floor_height(global_position.x) - old_height


func _star_guard() -> void:
	if not has_doping("INVINCIBLE_STAR"):
		return
	var limit := maxf(0.1, bridge_width * 0.5 - 0.05)
	if absf(global_position.x) > limit:
		var side := signf(global_position.x)
		global_position.x = side * limit
		velocity.x = -side * absf(velocity.x)
		presentation.burst("reflect")
		sfx.play_chime()
	if falling or global_position.y < floor_height(global_position.x):
		_reset_fall_cause()
		if flip_state in ["PREPARE","AIRBORNE"]: _abort_flip()
		global_position.y = floor_height(global_position.x) + 0.02
		velocity.y = 0.0
	falling = false
	fall_elapsed = 0.0


func start_run(final_profile: Dictionary, course_seed: int = 0) -> Error:
	for key in ["mass", "balance", "speed", "interval", "health", "damage", "range", "recoil", "shift_cooldown", "vision"]:
		if not final_profile.has(key) or not is_finite(float(final_profile[key])) or float(final_profile[key]) <= 0.0:
			return ERR_INVALID_DATA
	var catalog := Catalog.generate()
	if not catalog.has(final_profile.get("id", "")):
		return ERR_INVALID_DATA
	_reset_flip()
	clear_doping()
	edge_exposure_time = 0.0
	profile = final_profile.duplicate(true)
	profile.get_or_add("special_cooldown", Catalog.SPECIAL_COOLDOWNS.get(profile.get("weapon", ""), 0.0))
	_trait_rule = Catalog.RARITY_TRAITS.get(profile.get("rarity", ""), {})
	reset_traits()
	_base_damage = float(catalog[profile.id].damage)
	_catalog_speed = float(catalog[profile.id].speed)
	_combo_rng.seed = course_seed ^ COMBO_SEED_SALT
	_break_combo()
	best_combo = 0
	recoil_applied = 0.0
	health = float(profile.health)
	active = true
	failed = false
	velocity = Vector3.ZERO
	elapsed = 0.0
	shots = 0
	special_shots = 0
	attack_serial = 0
	special_left = 0.0
	clear_combat_input()
	_input_release_pending = Input.is_action_pressed("fire") or Input.is_action_pressed("special") or Input.is_action_pressed("dash") or Input.is_action_pressed("flip")
	rescues = 0
	falling = false
	fall_elapsed = 0.0
	cooldown_left = 0.0
	dash_left = 0.0
	third_person_left = 0.0
	attack_left = 0.0
	_contact_left = 0.0
	_reset_fall_cause()
	_dash_hits.clear()
	aim = Vector2.ZERO
	if is_node_ready():
		presentation.configure(profile)
		camera.far = maxf(20.0, float(profile.vision))
	return OK


func _ready() -> void:
	if sfx == null:
		sfx = Audio.new()
		sfx.name = "SFX"
		add_child(sfx)
	attack_resolved.connect(presentation.show_attack)
	flip_footfall.connect(presentation.show_footfall)
	flip_footfall.connect(func(landing: bool, _point: Vector3, _normal: Vector3): sfx.play_footfall(landing))
	if not profile.is_empty():
		presentation.configure(profile)
		camera.far = maxf(20.0, float(profile.vision))


func _unhandled_input(event: InputEvent) -> void:
	if not active:
		return
	if event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		InputPolicy.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		_captured_mouse = false
	elif event is InputEventMouseButton and event.pressed and InputPolicy.enabled() and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
		InputPolicy.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
		_captured_mouse = true
		clear_combat_input()
		get_viewport().set_input_as_handled()
	elif event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		look_by(event.relative)


func look_by(relative: Vector2) -> void:
	aim.x = clampf(aim.x - relative.y * 0.002, -0.9, 0.9)
	aim.y = clampf(aim.y - relative.x * 0.002, -1.1, 1.1)


func _physics_process(delta: float) -> void:
	third_person_left = maxf(0.0, third_person_left - delta)
	if not active:
		return
	elapsed += delta
	if not _combo_pulses.is_empty(): _step_combo_surge()
	_step_traits(delta)
	_step_blade(delta)
	if not projectiles.is_empty(): _step_projectiles(delta)
	for kind in doping.keys():
		doping[kind] = maxf(0.0, float(doping[kind]) - delta)
		if not has_doping(kind):
			doping.erase(kind)
	_star_guard()
	cooldown_left = maxf(0.0, cooldown_left - delta)
	dash_left = maxf(0.0, dash_left - delta)
	_contact_left = maxf(0.0, _contact_left - delta)
	if falling:
		fall_elapsed += delta
	_update_edge()
	if absf(balance_ratio) >= 0.85 or falling:
		edge_exposure_time += delta
	var blocked := _fate_input_pending or _input_release_pending
	if not Input.is_action_pressed("fate_accept") and not Input.is_action_pressed("fire") and not Input.is_action_pressed("special") and not Input.is_action_pressed("flip"):
		_fate_input_pending = false
		_input_release_pending = false
	special_left = maxf(0.0, special_left - delta)
	var committed := false
	if not blocked:
		committed = Input.is_action_just_pressed("dash") and try_shift()
		if not committed and Input.is_action_just_pressed("flip"): committed = try_flip()
		if not committed and Input.is_action_just_pressed("special"): committed = try_special()
	var preparing := flip_state == "PREPARE" and is_on_floor()
	var push_normal := get_floor_normal() if preparing else Vector3.UP
	_step_flip(delta)
	if special_prepare_left > 0.0:
		special_prepare_left = maxf(0.0, special_prepare_left - delta)
		if special_prepare_left <= 0.000001:
			fire_weapon(true)
		committed = true
	if blocked or committed or special_prepare_left > 0.0 or flip_state in ["PREPARE","AIRBORNE"]:
		attack_left = maxf(0.0, attack_left - delta)
	elif Input.is_action_pressed("fire") or Input.is_action_just_pressed("fire"):
		# Carry sub-tick remainder so attack-speed buffs are not rounded to whole ticks.
		while attack_left <= 0.000001:
			fire_weapon()
			attack_left += attack_interval
		attack_left -= delta
	else:
		attack_left = maxf(0.0, attack_left - delta)
	if not external_tilt:
		tilt_angle = asin(clampf(sin(elapsed * TAU / tilt_period) * tilt_acceleration / gravity, -1.0, 1.0))
	var axis := Input.get_axis("strafe_left", "strafe_right")
	var tilt := 0.0 if has_doping("GRAVITY_ANCHOR") else gravity * sin(tilt_angle)
	if has_doping("GRAVITY_ANCHOR") and is_zero_approx(axis):
		velocity.x = 0.0
	var lateral_step := (tilt * resistance + axis * control_acceleration * float(profile.balance) * (flip_air_control if flip_state == "AIRBORNE" else 1.0)) * delta
	velocity.x += lateral_step
	if elapsed <= _laser_until:
		# Track the same steering and drag without the shove until the edge crossing.
		_unshoved_vx = move_toward(_unshoved_vx + lateral_step, 0.0, lateral_drag * delta)
		_unshoved_x += _unshoved_vx * delta
	velocity.x = move_toward(velocity.x, 0.0, lateral_drag * delta)
	velocity.y -= gravity * delta
	# Small lateral steps must accumulate when forward motion is blocked by armor.
	var escaping_armor := not is_zero_approx(axis) and is_zero_approx(velocity.z) and _touches_armored_front()
	var usual_slide_angle := wall_min_slide_angle
	if escaping_armor:
		wall_min_slide_angle = 0.0
	velocity.z = -forward_speed * (dash_multiplier if dash_left > 0.0 else 1.0)
	# Once the centre leaves the usable width, capsule overhang must not provide a hidden ledge.
	set_collision_mask_value(1, not falling)
	set_collision_mask_value(2, dash_left <= 0.0 and not falling and not has_doping("INVINCIBLE_STAR"))
	var previous := global_position
	var impact_velocity := velocity
	_order_bridge_contacts(velocity * delta)
	move_and_slide()
	if escaping_armor:
		wall_min_slide_angle = usual_slide_angle
	if preparing and flip_state == "AIRBORNE" and not is_on_floor() and global_position.y > previous.y:
		flip_footfall.emit(false, previous, push_normal)
	if flip_state == "AIRBORNE": _resolve_flip_contact(impact_velocity)
	if has_doping("GRAVITY_ANCHOR") and is_zero_approx(axis):
		global_position.x = previous.x
		velocity.x = 0.0
	_star_guard()
	if has_doping("INVINCIBLE_STAR"):
		_sweep_dash(previous, global_position, "star")
	elif dash_left > 0.0:
		_sweep_dash(previous, global_position)
	else:
		for index in get_slide_collision_count():
			var other := get_slide_collision(index).get_collider() as CollisionObject3D
			if other != null and other.get_collision_layer_value(2) and _contact_left <= 0.0:
				if other.has_method("accept_contact") and not other.accept_contact(): continue
				var direction := signf(global_position.x - other.global_position.x)
				var impulse := float(other.get_meta("contact_impulse", 4.0))
				receive_contact(float(other.get_meta("contact_damage", 10.0)), direction * impulse if direction != 0.0 else impulse, other.global_position)
	_update_edge()
	if global_position.y < floor_height(global_position.x) - fall_depth:
		_fail("fall")
	_observe_mastery_recovery(delta, axis)
	advanced.emit()


func _touches_armored_front() -> bool:
	for index in get_slide_collision_count():
		var hit := get_slide_collision(index)
		var body := hit.get_collider() as CollisionObject3D
		if body != null and body.get_meta("role", "") == "armored" and hit.get_normal().z > 0.5:
			return true
	return false


func _order_bridge_contacts(motion: Vector3) -> void:
	if not is_instance_valid(bridge_floor) or falling or not get_collision_mask_value(2):
		return
	var capsule := $CollisionShape3D.shape as CapsuleShape3D
	var padding := safe_margin * 2.0
	_motion_bounds.size = Vector3(capsule.radius * 2.0, capsule.height, capsule.radius * 2.0) + motion.abs() + Vector3.ONE * padding
	_motion_contact_query.shape = _motion_bounds
	_motion_contact_query.transform = Transform3D(Basis.IDENTITY, $CollisionShape3D.global_position + motion * 0.5)
	_motion_contact_query.collision_mask = 2
	var found := get_world_3d().direct_space_state.intersect_shape(_motion_contact_query, 16)
	if found.is_empty():
		return
	var obstacles: Array[StaticBody3D] = []
	for contact in found:
		var obstacle := contact.collider as StaticBody3D
		if obstacle != null and obstacle not in obstacles:
			obstacles.append(obstacle)
	if obstacles.is_empty():
		return
	# Registration order can affect a sweep that includes both enemies and the tilted floor.
	# Keep the local obstacles ahead of the floor when both can obstruct this move.
	obstacles.sort_custom(func(a: StaticBody3D, b: StaticBody3D) -> bool: return a.get_index() < b.get_index())
	var floor_rid := bridge_floor.get_rid()
	var space := PhysicsServer3D.body_get_space(floor_rid)
	PhysicsServer3D.body_set_space(floor_rid, RID())
	for obstacle in obstacles:
		PhysicsServer3D.body_set_space(obstacle.get_rid(), RID())
	for obstacle in obstacles:
		PhysicsServer3D.body_set_space(obstacle.get_rid(), space)
	PhysicsServer3D.body_set_space(floor_rid, space)


func _update_edge() -> void:
	var supported := absf(global_position.x) <= bridge_width * 0.5 and global_position.y >= floor_height(global_position.x) - (0.12 if external_tilt else 0.05)
	if not supported and not falling:
		fall_side = int(signf(global_position.x))
		fall_from_laser = elapsed <= _laser_until and fall_side == _laser_push_side and absf(_unshoved_x) < bridge_width * 0.5
		_laser_until = -1.0
		falling = true
		fall_elapsed = 0.0
	elif supported:
		if falling: _reset_fall_cause()
		falling = false
		fall_elapsed = 0.0


func can_clutch() -> bool:
	return active and ((falling and fall_elapsed <= grace_seconds + 0.000001) or (not falling and absf(global_position.x) >= bridge_width * 0.5 - edge_margin))


func try_shift() -> bool:
	if not active:
		return false
	if can_clutch():
		var controlled_risk := (falling or velocity.x * signf(global_position.x) >= 0.75) and not has_doping("GRAVITY_ANCHOR") and not has_doping("INVINCIBLE_STAR")
		_mastery_landing.clear()
		mastery_clutch = mastery_clutch or controlled_risk
		_trait_shift_credited = false
		if flip_state in ["PREPARE","AIRBORNE"]: _abort_flip()
		special_prepare_left = 0.0
		_clutch_from = global_position.x
		_reset_fall_cause()
		global_position.x = 0.0
		global_position.y = surface_y + 0.02
		velocity.x = 0.0
		velocity.y = 0.0
		falling = false
		fall_elapsed = 0.0
		cooldown_left = 0.0
		dash_left = 0.0
		third_person_left = 1.0
		rescues += 1
		if profile.get("rarity") == "SSSR" and not _trait_rule.is_empty() and controlled_risk:
			trait_hits = mini(2, trait_hits + 1)
			trait_ready = true
		_blast(global_position + Vector3(0, 0.9, 0), shockwave_radius, 4.0, "clutch")
		sfx.play_shift(1.0)
		sfx.play_chime()
		presentation.impact(true)
		shifted.emit(true)
		return true
	return false


func apply_knockback(impulse: float) -> void:
	if active and dash_left <= 0.0 and not has_doping("GRAVITY_ANCHOR") and not has_doping("INVINCIBLE_STAR") and is_finite(impulse):
		if not is_zero_approx(impulse): _laser_until = -1.0
		velocity.x += impulse * resistance


func _reset_fall_cause() -> void:
	fall_side = 0
	fall_from_laser = false
	laser_source_side = 0
	_laser_until = -1.0


func receive_contact(amount: float, impulse: float, source: Variant = null, laser: bool = false) -> void:
	if not active or dash_left > 0.0 or has_doping("INVINCIBLE_STAR") or _contact_left > 0.0 or not is_finite(amount) or amount < 0.0:
		return
	var hp_before := health
	health = maxf(0.0, health - amount)
	if health < hp_before: _break_combo()
	var before := velocity.x
	apply_knockback(impulse)
	_contact_left = 0.5
	if source is Vector3 and amount > 0.0:
		var bearing: Vector3 = (source - global_position) * Vector3(1, 0, 1)
		var local := camera.global_basis.inverse() * bearing.normalized()
		var screen := Vector2(signf(local.x), 0) if absf(local.x) > 0.12 else Vector2(0, signf(local.z))
		damaged_from.emit(screen)
		if laser and not falling and not is_equal_approx(velocity.x, before):
			laser_source_side = int(signf(bearing.x))
			_laser_push_side = int(signf(velocity.x - before))
			_unshoved_x = global_position.x
			_unshoved_vx = before
			_laser_until = elapsed + 0.4
	if health <= 0.0:
		_fail("health")


func _fail(reason: String) -> void:
	if not active:
		return
	active = false
	failed = true
	_break_combo()
	clear_combat_input()
	reset_traits()
	_reset_flip()
	clear_doping()
	velocity = Vector3.ZERO
	run_failed.emit(reason)


func _process(delta: float) -> void:
	if profile.is_empty():
		return
	sfx.star_active = active and has_doping("INVINCIBLE_STAR")
	var rush := combo_speed_gain / _catalog_speed + surge_bonus if active else 0.0
	sfx.wind_pitch = 1.0 + 2.0 * rush
	sfx.wind_gain = minf(0.58, rush * 2.8)
	_present(delta)


func _present(delta: float, release_draw: bool = false) -> void:
	presentation.animate(delta, elapsed, aim, third_person_left, _clutch_from, velocity.x, 0.0 if _fate_star_camera else float(doping.get("INVINCIBLE_STAR", 0.0)), attack_size, flip_presentation(), release_draw)


func clear_combat_input() -> void:
	special_prepare_left = 0.0
	attack_left = 0.0
	_input_release_pending = true


func try_special() -> bool:
	if not active or _firing or special_prepare_left > 0.0 or flip_state in ["PREPARE","AIRBORNE"]:
		return false
	if _sticky_round != null:
		if not bomb_armed: return false
		_resolve_projectile(_sticky_round, _sticky_round.detonation_contact())
		return true
	if special_left > 0.0 or not Catalog.SPECIAL_COOLDOWNS.has(profile.weapon): return false
	special_prepare_left = {"blade":.10, "bow":.18, "staff":.18, "launcher":.15, "rift":.15}[profile.weapon]
	return true


func fire_weapon(special: bool = false) -> void:
	if not active or _firing or flip_state in ["PREPARE","AIRBORNE"] or (not special and special_prepare_left > 0.0):
		return
	if not special and profile.weapon == "blade" and swing != null: return
	if special and (_sticky_round != null or special_left > 0.0 or not Catalog.SPECIAL_COOLDOWNS.has(profile.weapon)): return
	_firing = true
	_shot_targets.clear()
	_shot_bonus = float(_trait_rule.bonus) if not special and trait_active_left > 0.0 else 0.0
	attack_serial += 1
	if special:
		special_shots += 1
		special_left = float(profile.special_cooldown)
	else:
		shots += 1
	sfx.play_shot(str(profile.weapon), has_doping("HASTE_ELIXIR"), elapsed, special)
	fired.emit(profile.weapon)
	var origin := global_position + Vector3(0.0, 1.45, 0.0)
	var direction := Basis.from_euler(Vector3(aim.x, aim.y, 0.0)) * Vector3.FORWARD
	var shield: bool = special and profile.weapon == "blade"
	if profile.weapon in ["bow","staff","launcher","rift"] or shield:
		_present(0.0,special)
		direction = -camera.global_basis.z.normalized()
		var eye := to_global(Vector3(0,1.55,0))
		# Keep the reticle ray, but measure TPS reach from the runner.
		origin = camera.global_position + direction * direction.dot(eye-camera.global_position)
	_begin_attack_trace(origin, direction, shield)
	_shot_trace.action = "special" if special else "primary"
	_shot_trace.attack_id = attack_serial
	_shot_trace.output_scale = SHIELD_OUTPUT if shield else (1.8 if special else 1.0)
	if profile.weapon in ["staff","launcher"]:
		_shot_trace.output_scale = (1.6 if profile.weapon == "launcher" else 1.5) if special else 1.0
		_launch_projectile(origin,direction,special)
		return
	if shield:
		_blast(_shot_trace.end, SHIELD_RADIUS * attack_size, SHIELD_OUTPUT, "titan" if has_doping("TITAN_HEART") else "shield")
		_finish_attack_trace()
		return
	if profile.weapon == "bow":
		_shot_trace.muzzle = presentation.bow_muzzle()
		_hunter_attack(origin, direction, special)
		_finish_attack_trace()
		return
	if profile.weapon == "blade":
		_shot_trace.reserved_bonus = _ready_trait_bonus()
		swing = BladeSweep.new(_shot_trace, attack_interval, _shot_bonus)
		_apply_shot_recoil(_shot_trace, maxf(_shot_bonus, _shot_trace.reserved_bonus))
		_shot_trace = {}
		_firing = false
		return
	_rift_attack(origin, direction, special)
	_finish_attack_trace()


func _launch_projectile(origin: Vector3, direction: Vector3, special: bool) -> void:
	var space := get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(origin,origin+direction*float(profile.range),1|2|8)
	query.collide_with_areas = true
	query.hit_from_inside = true
	var ignored: Array[RID] = []
	var aim_point := query.to
	while true:
		query.exclude = ignored
		var hit := space.intersect_ray(query)
		if hit.is_empty(): break
		if hit.collider.has_meta("hunter_regions"):
			ignored.append(hit.collider.get_rid())
			continue
		aim_point = hit.position
		break
	var launcher: bool = profile.weapon == "launcher"
	var muzzle: Vector3 = presentation.launcher_muzzle() if launcher else presentation.staff_muzzle()
	# A viewmodel can clip through cover even when the physical eye is on the near side.
	query.from = origin
	query.to = muzzle
	query.exclude = []
	if not space.intersect_ray(query).is_empty() or direction.dot(aim_point-muzzle) <= 0.0:
		muzzle = origin
	_shot_trace.origin = muzzle
	_shot_trace.direction = muzzle.direction_to(aim_point) if not muzzle.is_equal_approx(aim_point) else direction
	_shot_trace.end = muzzle
	_shot_trace.wall = false
	_shot_trace.flight = true
	_shot_trace.damage = float(profile.damage)
	_shot_trace.width = (.4 if special else .2)*attack_size
	_shot_trace.reserved_bonus = 0.0
	if not special and _projectile_reservation == 0 and _ready_trait_bonus() > 0.0:
		_projectile_reservation = attack_serial
		_shot_trace.reserved_bonus = _ready_trait_bonus()
	var bolt: MagicBolt = LauncherRound.new() if launcher else MagicBolt.new()
	add_child(bolt)
	bolt.launch(_shot_trace,_shot_bonus)
	projectiles.append(bolt)
	if launcher and special: _sticky_round = bolt as LauncherRound
	_apply_shot_recoil(_shot_trace,maxf(_shot_bonus,_shot_trace.reserved_bonus))
	_shot_trace = {}
	_firing = false


func _step_projectiles(delta: float) -> void:
	# Resolve in launch order, including simultaneous arrivals.
	for bolt in projectiles.duplicate():
		if not active or bolt not in projectiles: break
		var impact: Dictionary = bolt.advance(delta)
		if impact.is_empty() and bolt.remaining > .000001: continue
		_resolve_projectile(bolt, impact)


func _resolve_projectile(bolt: MagicBolt, impact: Dictionary) -> void:
	_firing = true
	if bolt == _sticky_round: _sticky_round = null
	projectiles.erase(bolt)
	_shot_trace = bolt.shot
	_shot_targets = {}
	_shot_bonus = bolt.active_bonus
	if not impact.is_empty(): bolt.explode(self,impact)
	if _projectile_reservation == int(_shot_trace.attack_id): _projectile_reservation = 0
	bolt.queue_free()
	_finish_attack_trace()


func _step_blade(delta: float) -> void:
	if swing == null or delta <= 0: return
	var cut := swing
	_firing = true
	_shot_trace = cut.shot
	_shot_targets = cut.hits
	_shot_bonus = cut.bonus
	var origin := global_position + Vector3.UP*1.45
	var direction := Basis.from_euler(Vector3(aim.x, aim.y, 0))*Vector3.FORWARD
	var part := cut.sample(self, delta, origin, direction)
	cut.bonus = _shot_bonus
	if not part.route.is_empty():
		if not cut.sounded and not part.contacts.is_empty():
			_sound_contacts(part.contacts)
			cut.sounded = true
		if DisplayServer.get_name() != "headless":
			var frame := cut.shot.duplicate()
			frame.merge(part,true)
			frame.hit = not part.contacts.is_empty()
			presentation.show_sweep_frame(frame)
	if cut.finished():
		swing = null
		_finish_attack_trace()
	else:
		_shot_trace = {}
		_firing = false
	_shot_targets = {}


func _line_contacts(origin: Vector3, direction: Vector3, reach: float, radius: float) -> Array:
	if reach < .001: return []
	var rift: bool = profile.weapon == "rift"
	var shape := BoxShape3D.new()
	shape.size = Vector3(radius * 2.0, radius * 2.0, maxf(0.001,reach))
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform = Transform3D(Basis.looking_at(direction), origin + direction * reach * 0.5)
	query.collision_mask = 2 | 8
	query.collide_with_areas = true
	var space := get_world_3d().direct_space_state
	var hits := space.intersect_shape(query,128)
	if rift and hits.size()==128:
		# A query page counts hit regions; it is not a penetration limit.
		var page := hits
		var excluded: Array[RID] = []
		while page.size()==128:
			for part in page: excluded.append(part.rid)
			query.exclude = excluded
			page = space.intersect_shape(query,128)
			hits.append_array(page)
	var by_target := {}
	for hit in hits:
		var object: Node3D = hit.collider
		var target: Node3D = object.get_meta("hit_owner",object)
		if object == target and target.has_meta("hunter_regions"): continue
		var hp = target.get("hp")
		if hp == null or hp <= 0.0: continue
		var collider := object.shape_owner_get_owner(object.shape_find_owner(hit.shape)) as CollisionShape3D
		if collider == null or not collider.shape is BoxShape3D: continue
		var bounds := AABB(-collider.shape.size * 0.5,collider.shape.size)
		var start := collider.to_local(origin)
		var finish := collider.to_local(origin+direction*reach)
		var surface = bounds.intersects_segment(start,finish)
		var direct := surface != null
		var distance := 0.0
		if not direct:
			if rift:
				surface = _rift_graze(collider,bounds,query.transform.basis,origin,reach,radius)
			else:
				var padding := Vector3.ONE*radius/collider.global_basis.get_scale().abs()
				var entry = AABB(bounds.position-padding,bounds.size+padding*2.0).intersects_segment(start,finish)
				if entry != null:
					distance = origin.distance_to(collider.to_global(entry))
					surface = entry.clamp(bounds.position,bounds.end)
			if surface == null: continue
		var local_point: Vector3 = surface
		var normal := Vector3.ZERO
		var closest := INF
		for axis in 3:
			for side in [-1.0,1.0]:
				var face: float = bounds.get_center()[axis]+side*bounds.size[axis]*.5
				var gap := absf(local_point[axis]-face)
				if gap < closest:
					closest = gap
					normal = Vector3.ZERO
					normal[axis] = side
		var point := collider.to_global(local_point)
		if direct: distance = origin.distance_to(point)
		if rift:
			distance = direction.dot(point-origin)
			if distance < 0.0 or distance > reach: continue
			if not direct:
				var cover := PhysicsRayQueryParameters3D.create(point-direction*distance,point,1)
				cover.hit_from_inside = true
				if not get_world_3d().direct_space_state.intersect_ray(cover).is_empty(): continue
		var previous: Dictionary = by_target.get(target,{})
		# A bolt grazing a skull must not steal a direct carapace hit on the same animal.
		if not previous.is_empty() and ((previous.direct and not direct) or (previous.direct == direct and previous.distance <= distance)):
			continue
		# The side of a finite-width bolt can graze a surface while its centre stays on sight.
		var path_point := point if direct else origin+direction*direction.dot(point-origin)
		by_target[target] = {"target":target,"path":path_point,"direct":direct,"distance":distance,"point":point,"normal":(collider.global_basis.inverse().transposed()*normal).normalized(),"region":str(object.get_meta("hit_region","body"))}
	var contacts := by_target.values()
	contacts.sort_custom(func(a,b): return a.distance < b.distance)
	return contacts


# Find a real surface inside the cut when the reticle misses a rotated part.
func _rift_graze(collider: CollisionShape3D, bounds: AABB, axes: Basis, origin: Vector3, reach: float, radius: float) -> Variant:
	var near_point = null
	var near_depth := INF
	var to_beam := Transform3D(axes,origin).affine_inverse() * collider.global_transform
	var normal_to_beam := to_beam.basis.inverse().transposed()
	var clips := [Plane(Vector3.RIGHT,radius),Plane(Vector3.LEFT,radius),Plane(Vector3.UP,radius),Plane(Vector3.DOWN,radius),Plane(Vector3.BACK,0.0),Plane(Vector3.FORWARD,reach)]
	for axis in 3:
		var u := (axis+1)%3
		var v := (axis+2)%3
		for sign_value in [-1.0,1.0]:
			var normal := Vector3.ZERO
			normal[axis] = sign_value
			if (normal_to_beam*normal).z <= .000001: continue
			var face := PackedVector3Array()
			for corner in [Vector2(-1,-1),Vector2(1,-1),Vector2(1,1),Vector2(-1,1)]:
				var unit := normal
				unit[u] = corner.x
				unit[v] = corner.y
				face.append(to_beam * (bounds.get_center()+unit*bounds.size*.5))
			for plane in clips:
				face = Geometry3D.clip_polygon(face,plane)
				if face.is_empty(): break
			if face.is_empty(): continue
			var center := Vector3.ZERO
			for vertex in face: center += vertex
			center /= face.size()
			if -center.z < near_depth:
				near_depth = -center.z
				near_point = to_beam.affine_inverse()*center
	return near_point


func _hunter_attack(origin: Vector3, direction: Vector3, special: bool) -> void:
	var contacts := _line_contacts(origin,direction,origin.distance_to(_shot_trace.end),.1*attack_size)
	# A crossbow beside a pillar can have a blocked muzzle and a clear sightline.
	var muzzle: Vector3 = _shot_trace.muzzle
	var first: Vector3 = _shot_trace.end if contacts.is_empty() else contacts[0].path
	var space := get_world_3d().direct_space_state
	for segment in [[origin,muzzle],[muzzle,first]]:
		var obstruction := space.intersect_ray(PhysicsRayQueryParameters3D.create(segment[0],segment[1],1))
		if not obstruction.is_empty():
			_shot_trace.end = obstruction.position
			_shot_trace.wall = true
			return
	var entry_from := muzzle
	var pierced := 0
	var scale_damage := 1.8 if special else 1.0
	for contact in contacts:
		var target: Node3D = contact.target
		if float(target.get("hp")) <= 0.0: continue
		pierced += 1
		var impact: Dictionary = contact.duplicate()
		impact.erase("target")
		impact.erase("distance")
		impact.erase("direct")
		impact.erase("path")
		impact.grazed = not contact.direct
		impact.direction = entry_from.direction_to(contact.path)
		entry_from = contact.path
		_shot_trace.route.append(contact.path)
		var limit := 2 if special else 1
		if pierced >= limit:
			_shot_trace.end = contact.path
			_shot_trace.wall = false
		var kind := "titan" if has_doping("TITAN_HEART") else "bow"
		_damage(target,scale_damage,kind,impact)
		if has_doping("TITAN_HEART"):
			_blast(contact.point,2.5*attack_size,scale_damage,"titan")
		if pierced >= limit: break


func _region_scale(target: Node3D, impact: Dictionary, titan: bool) -> float:
	var region: String = impact.get("region","body")
	if region == "guard" and Vector3(impact.direction).dot(target.global_basis.z.normalized()) > -.10:
		region = "body"
		impact.region = region
	return 1.5 if region in ["head","core"] else (.60 if region == "guard" and not titan else 1.0)


func _damage(target: Object, multiplier: float, kind: String, impact: Dictionary = {}) -> void:
	if not is_instance_valid(target) or not target.has_method("receive_hit"):
		return
	var tracing := not _shot_trace.is_empty()
	var id := target.get_instance_id()
	if tracing and _shot_targets.has(id):
		return
	if tracing: _shot_targets[id] = true
	var affinity := 1.0 if kind == "titan" else Catalog.matchup(profile, str(target.get_meta("element", "")), str(target.get_meta("role", "")))
	var region_scale := _region_scale(target,impact,kind == "titan")
	var base_amount := float(_shot_trace.get("damage",profile.damage)) * multiplier * affinity * region_scale
	var primary: bool = tracing and _shot_trace.action == "primary"
	var ready_bonus := float(_shot_trace.reserved_bonus) if _shot_trace.has("reserved_bonus") else _ready_trait_bonus()
	var bonus := maxf(_shot_bonus, ready_bonus) if primary else 0.0
	var amount := base_amount * (1.0 + bonus)
	var contact := {}
	if tracing:
		var point = impact.point if impact.has("point") else _visual_contact(target, _shot_trace.origin)
		contact = {"point": point, "target": str(target.get_path()), "role": str(target.get_meta("role", "")), "amount": amount, "base_amount": base_amount}
		contact.merge(impact, true)
		contact.action = _shot_trace.action
		contact.attack_id = _shot_trace.attack_id
		contact.shield_seal = _shot_trace.shield
	var outcome: Dictionary = target.receive_hit(amount, kind, contact)
	if outcome.hp_lost <= 0.0:
		return
	if tracing:
		if primary and trait_ready and ready_bonus > 0.0:
			trait_active_left = float(_trait_rule.seconds)
			trait_ready = false
			trait_hits = 0
			trait_shift_left = 0.0
		_shot_bonus = bonus
		contact.shattered = outcome.shattered
		_shot_trace.contacts.append(contact)
	var special_link: bool = tracing and _shot_trace.action == "special" and not _shot_trace.get("link_credited",false)
	if special_link or (kind in ["dash", "clutch"] and not _trait_shift_credited):
		if special_link: _shot_trace.link_credited = true
		else: _trait_shift_credited = true
		if profile.get("rarity") == "SR" and not _trait_rule.is_empty() and not trait_ready:
			trait_shift_left = 6.0
			trait_ready = trait_hits >= int(_trait_rule.hits)


func _blast(origin: Vector3, radius: float, multiplier: float, kind: String) -> void:
	if not _shot_trace.is_empty():
		_shot_trace.blasts.append({"origin": origin, "radius": radius})
	var shape := SphereShape3D.new()
	shape.radius = radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform.origin = origin
	query.collision_mask = 2
	var seen := {}
	var shield: bool = _shot_trace.get("shield", false)
	for hit in get_world_3d().direct_space_state.intersect_shape(query, 128):
		var target := hit.collider as Node3D
		if target != null and not seen.has(target.get_instance_id()):
			seen[target.get_instance_id()] = true
			if _shot_targets.has(target.get_instance_id()) and not _shot_trace.is_empty(): continue
			if shield or _shot_trace.get("sweep",false) or _shot_trace.get("weapon") == "rift":
				var caster: Vector3 = _shot_trace.origin
				if _shot_trace.weapon == "rift":
					var surface = _visual_contact(target,caster)
					if surface == null: continue
					var depth := Vector3(_shot_trace.direction).dot(surface-caster)
					if depth < 0.0 or depth > caster.distance_to(_shot_trace.end): continue
				if shield and caster.distance_squared_to(target.global_position) > SHIELD_REACH * SHIELD_REACH: continue
				var sight := PhysicsRayQueryParameters3D.create(caster, target.global_position, 1)
				sight.hit_from_inside = true
				if not get_world_3d().direct_space_state.intersect_ray(sight).is_empty(): continue
			var wall := PhysicsRayQueryParameters3D.create(origin, target.global_position, 1)
			wall.hit_from_inside = shield or _shot_trace.get("weapon") == "rift"
			if get_world_3d().direct_space_state.intersect_ray(wall).is_empty():
				_damage(target, multiplier, kind)


func _sweep_dash(from: Vector3, to: Vector3, kind: String = "dash") -> void:
	var shape := BoxShape3D.new()
	shape.size = Vector3(1.3 + absf(to.x - from.x), 2.0, absf(to.z - from.z) + 0.8)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = shape
	query.transform.origin = (from + to) * 0.5 + Vector3(0.0, 1.0, 0.0)
	query.collision_mask = 2
	for hit in get_world_3d().direct_space_state.intersect_shape(query, 128):
		var target: Object = hit.collider
		var id := target.get_instance_id()
		if not _dash_hits.has(id):
			_dash_hits[id] = true
			if kind == "star" and target.has_method("shatter"):
				target.shatter("star", true)
			else:
				_damage(target, 4.0, "dash")


func _rift_attack(origin: Vector3, direction: Vector3, special: bool) -> void:
	var width := (.8 if special else .2) * attack_size
	var output := 1.5 if special else 1.0
	_shot_trace.width = width
	_shot_trace.output_scale = output
	var contacts := _line_contacts(origin,direction,origin.distance_to(_shot_trace.end),width*.5)
	var titan := has_doping("TITAN_HEART")
	for contact in contacts:
		_shot_trace.route.append(contact.path)
		var region: String = contact.region
		if not contact.direct and region in ["head","core"]: region = "body"
		var impact := {"point":contact.point,"normal":contact.normal,"direction":direction,"grazed":not contact.direct,"region":region}
		_damage(contact.target,output,"titan" if titan else "rift",impact)
	if titan and not contacts.is_empty():
		_blast(contacts[0].point,2.5*attack_size,output,"titan")


func _visual_contact(target: Node3D, origin: Vector3) -> Variant:
	# Damage selects body centres; presentation intersects the actual oriented box instead.
	for collider in target.find_children("*", "CollisionShape3D", true, false):
		if collider.shape is BoxShape3D:
			var size: Vector3 = collider.shape.size
			var point = AABB(-size * 0.5, size).intersects_segment(collider.to_local(origin), Vector3.ZERO)
			if point != null: return collider.to_global(point)
	var ray := PhysicsRayQueryParameters3D.create(origin, target.global_position, 2)
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	return hit.get("position") if hit.get("collider") == target else null


func _begin_attack_trace(origin: Vector3, direction: Vector3, shield: bool = false) -> void:
	var reach := SHIELD_REACH if shield else float(profile.range) * (attack_size if profile.weapon == "blade" else 1.0)
	var end := origin + direction * reach
	var blocked := false
	if profile.weapon not in ["staff","launcher"]:
		var ray := PhysicsRayQueryParameters3D.create(origin, end, 3 if shield else 1)
		ray.hit_from_inside = shield or profile.weapon == "rift"
		var impact := get_world_3d().direct_space_state.intersect_ray(ray)
		if not impact.is_empty():
			blocked = not shield or impact.collider.get_collision_layer_value(1)
			end = impact.position
			if shield and blocked: end += Vector3(impact.normal)*.02
	_shot_trace = {"origin": origin, "direction": direction, "end": end, "wall": blocked, "shield": shield, "weapon": str(profile.weapon), "element": str(profile.element), "size": attack_size, "width": 0.2 * attack_size, "reach": reach, "time": elapsed, "shot": shots, "route": [], "contacts": [], "blasts": []}


func _finish_attack_trace() -> void:
	var result := _shot_trace
	_shot_trace = {}
	result.hit = not result.contacts.is_empty()
	result.rarity = profile.get("rarity", "")
	result.trait_bonus = _shot_bonus
	if not result.has("recoil_output"): _apply_shot_recoil(result, _shot_bonus)
	if result.action == "primary" and result.hit and is_zero_approx(_shot_bonus) and not _trait_rule.is_empty() and not trait_ready and profile.get("rarity") != "SSSR":
		trait_hits = mini(int(_trait_rule.hits), trait_hits + 1)
		trait_ready = trait_hits >= int(_trait_rule.hits) and (profile.get("rarity") != "SR" or trait_shift_left > 0.0)
	if not result.get("sweep",false): _sound_contacts(result.contacts)
	attack_resolved.emit(result)
	_firing = false


func _apply_shot_recoil(result: Dictionary, bonus: float) -> void:
	result.output_damage = float(profile.damage) * float(result.get("output_scale",1.0)) * (1.0 + bonus)
	result.recoil_output = _recoil_for_damage(result.output_damage)
	var pattern: Array = RECOIL_PATTERNS[profile.weapon]
	var previous_lateral := velocity.x
	apply_knockback(float(profile.recoil) * result.recoil_output * float(pattern[((special_shots if result.action == "special" else shots)-1)%pattern.size()]))
	recoil_applied = velocity.x - previous_lateral
	result.recoil_impulse = recoil_applied
	presentation.kick(has_doping("TITAN_HEART"), recoil_applied, result.action == "special")


func _sound_contacts(contacts: Array) -> void:
	var feedback := ""
	for contact in contacts:
		if contact.shattered: feedback = "shatter"
		elif feedback != "shatter" and contact.get("region","") in ["core","head"]: feedback = "weakpoint"
		elif feedback not in ["shatter","weakpoint"] and (contact.get("region","") == "guard" or (not contact.has("region") and contact.role == "armored")): feedback = "armor"
		elif feedback.is_empty(): feedback = "hit"
	if not feedback.is_empty():
		hit_confirmed.emit(feedback)
		sfx.play_hit(feedback)


func _exit_tree() -> void:
	if is_instance_valid(sfx):
		sfx.wind_gain = 0.0
		sfx.wind_pitch = 1.0
	reset_mastery()
	reset_traits()
	if _captured_mouse:
		InputPolicy.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_dash_hits.clear()


func revive_fate(awakening: Dictionary, distance: float) -> void:
	if active or not failed:
		return
	reset_traits()
	_reset_flip()
	clear_doping()
	global_position = Vector3(0.0, surface_y + 0.03, -distance)
	velocity = Vector3.ZERO
	falling = false
	fall_elapsed = 0.0
	failed = false
	active = true
	health = float(profile.health) * float(awakening.health)
	cooldown_left = 0.0
	dash_left = 0.0
	attack_left = 0.0
	_contact_left = 0.0
	_reset_fall_cause()
	_dash_hits.clear()
	third_person_left = 1.0
	_clutch_from = 0.0
	set_collision_mask_value(1, true)
	set_collision_mask_value(2, true)
	for kind in awakening.buffs:
		apply_doping(kind)
		doping[kind] = float(awakening.buffs[kind])
	_fate_star_camera = true
	# The browser acceptance edge can still be just_pressed in the next physics tick.
	special_left = 0.0
	clear_combat_input()
	_fate_input_pending = true
	presentation.impact(true)
	sfx.play_shift(1.0)
	sfx.play_chime()


func try_flip() -> bool:
	if not active or flip_state != "READY" or flip_cooldown > 0.0 or dash_left > 0.0 or falling or not is_on_floor():
		return false
	if absf(balance_ratio) > 1.0 or absf(global_position.y-floor_height(global_position.x)) > .15:
		return false
	var bridge_contact := false
	for index in get_slide_collision_count():
		var hit := get_slide_collision(index)
		var collider := hit.get_collider() as CollisionObject3D
		if collider != null and collider.get_collision_layer_value(1) and hit.get_normal().dot(Vector3.UP) > .7: bridge_contact = true
	if not bridge_contact: return false
	_mastery_landing.clear()
	_mastery_flip_guarded = has_doping("GRAVITY_ANCHOR") or has_doping("INVINCIBLE_STAR")
	special_prepare_left = 0.0
	flip_state = "PREPARE"
	flip_left = flip_prepare_seconds
	flip_cooldown = flip_cooldown_seconds
	flip_air_time = 0.0
	flip_contact = ""
	last_flip_landing = {}
	flips_started += 1
	attack_left = 0.0
	return true


func _step_flip(delta: float) -> void:
	flip_cooldown = maxf(0.0,flip_cooldown-delta)
	if flip_state == "PREPARE":
		if falling:
			_abort_flip()
			return
		flip_left = maxf(0.0,flip_left-delta)
		if flip_left <= .000001:
			flip_state = "AIRBORNE"
			velocity.y = gravity*flip_flight_seconds*.5
	elif flip_state == "AIRBORNE":
		flip_air_time += delta
	elif flip_state == "RECOVERY":
		flip_left = maxf(0.0,flip_left-delta)
		if flip_left <= .000001: flip_state = "READY"


func _resolve_flip_contact(incoming: Vector3) -> void:
	for index in get_slide_collision_count():
		var hit := get_slide_collision(index)
		var collider := hit.get_collider() as CollisionObject3D
		if collider == null: continue
		var up := hit.get_normal().dot(Vector3.UP)
		if up < -.7:
			flip_contact = "ceiling"
		elif up <= .7:
			flip_contact = "wall"
		elif collider.get_collision_layer_value(2):
			flip_contact = "enemy"
		elif collider.get_collision_layer_value(1) and incoming.y < 0.0 and not falling:
			flip_contact = "bridge"
			# Godot can report a deep recovery contact when a fast capsule starts inside
			# its safe margin. Separate along that real floor normal before edge checks.
			# No floor hit means no correction; cliff position and velocity stay unassisted.
			var capsule := $CollisionShape3D.shape as CapsuleShape3D
			var support := global_position+Vector3.UP*capsule.radius-hit.get_normal()*capsule.radius
			var penetration := (hit.get_position()-support).dot(hit.get_normal())+safe_margin
			if penetration > safe_margin*2.0:
				global_position += hit.get_normal()*minf(penetration,hit.get_depth()+safe_margin)
			var descent := maxf(0.0,-incoming.y)/(gravity*flip_flight_seconds*.5)
			# Additional landing impulse only; move_and_slide already resolved contact velocity.
			var impulse := clampf(descent*(incoming.x*.22+sin(tilt_angle)*1.6),-flip_landing_cap,flip_landing_cap)
			var before := velocity.x
			apply_knockback(impulse)
			last_flip_landing = {"incoming":incoming,"tilt":tilt_angle,"raw_impulse":impulse,"applied":velocity.x-before,"position":global_position,"surface":"bridge"}
			_arm_mastery_recovery()
			flip_landings += 1
			_flip_recovery_phase = float(flip_presentation().get("phase",0.0))
			flip_state = "RECOVERY"
			flip_left = flip_recovery_seconds
			flip_footfall.emit(true, hit.get_position(), hit.get_normal())
			return


func _abort_flip() -> void:
	_mastery_landing.clear()
	_flip_recovery_phase = float(flip_presentation().get("phase",0.0))
	flip_state = "RECOVERY"
	flip_left = flip_recovery_seconds
	flip_air_time = flip_flight_seconds
	attack_left = 0.0


func _reset_flip() -> void:
	reset_mastery()
	flip_state = "READY"
	flip_left = 0.0
	flip_cooldown = 0.0
	flip_air_time = 0.0
	flips_started = 0
	flip_landings = 0
	flip_contact = ""
	_flip_recovery_phase = 0.0
	last_flip_landing = {}


func flip_presentation() -> Dictionary:
	if flip_state == "READY" or not active: return {}
	var blend := 1.0
	var phase := 0.0
	var tuck := 0.0
	if flip_state == "PREPARE":
		blend = smoothstep(0.0,1.0,1.0-flip_left/flip_prepare_seconds)
		tuck = blend*.7
	elif flip_state == "AIRBORNE":
		phase = smoothstep(.04,.90,clampf(flip_air_time/flip_flight_seconds,0.0,1.0))
		tuck = minf(1.0,.7*(1.0-phase)+.6*sin(phase*PI))
	else:
		blend = smoothstep(0.0,.3,flip_left)
		phase = lerpf(_flip_recovery_phase,1.0 if _flip_recovery_phase>=.5 else 0.0,smoothstep(0.0,.18,flip_recovery_seconds-flip_left))
		tuck = .3*flip_left/flip_recovery_seconds
	var contact := 0.0
	if flip_state == "RECOVERY" and not last_flip_landing.is_empty():
		contact = 1.0 - smoothstep(0.0, .26, flip_recovery_seconds - flip_left)
		tuck = maxf(tuck, .9 * contact)
	return {"blend":blend,"phase":phase,"tuck":tuck,"contact":contact}


func _recoil_for_damage(output_damage: float) -> float:
	return 1.0 + recoil_growth_k * (1.0 - exp(-(maxf(1.0, output_damage / _base_damage) - 1.0)))


func _ready_trait_bonus() -> float:
	if not trait_ready or _trait_rule.is_empty(): return 0.0
	return float(_trait_rule.bonus) * (trait_hits / 2.0 if profile.get("rarity") == "SSSR" else 1.0)


func _step_traits(delta: float) -> void:
	trait_active_left = maxf(0.0, trait_active_left - delta)
	trait_shift_left = maxf(0.0, trait_shift_left - delta)
	if trait_active_left < 0.000001: trait_active_left = 0.0
	if trait_shift_left < 0.000001: trait_shift_left = 0.0


func reset_traits() -> void:
	swing = null
	for bolt in projectiles: bolt.queue_free()
	projectiles.clear()
	_sticky_round = null
	_projectile_reservation = 0
	trait_hits = 0
	trait_ready = false
	trait_active_left = 0.0
	trait_shift_left = 0.0
	_trait_shift_credited = false
	_shot_bonus = 0.0
	_shot_targets.clear()
	_shot_trace.clear()
	_firing = false


func _arm_mastery_recovery() -> void:
	_mastery_landing.clear()
	if mastery_flip_recovered or _mastery_flip_guarded or last_flip_landing.get("surface") != "bridge": return
	if absf(float(last_flip_landing.applied)) < 0.20: return
	_mastery_landing = {"impulse": float(last_flip_landing.applied), "time": elapsed, "left": 2.0, "steered": false, "stable": 0.0}


func _observe_mastery_recovery(delta: float, axis: float) -> void:
	if _mastery_landing.is_empty(): return
	if not active or falling or has_doping("GRAVITY_ANCHOR") or has_doping("INVINCIBLE_STAR"):
		_mastery_landing.clear()
		return
	_mastery_landing.left -= delta
	if _mastery_landing.left <= 0.0:
		_mastery_landing.clear()
		return
	# Only post-contact countersteering counts; a replayed pose or Shift teleport cannot qualify.
	if elapsed <= float(_mastery_landing.time): return
	if axis * signf(float(_mastery_landing.impulse)) < 0.0: _mastery_landing.steered = true
	var stable: bool = _mastery_landing.steered and is_on_floor() and absf(balance_ratio) <= 0.35 and absf(velocity.x) <= 0.5
	_mastery_landing.stable = float(_mastery_landing.stable) + delta if stable else 0.0
	if float(_mastery_landing.stable) + 0.000001 >= 0.15:
		mastery_flip_recovered = true
		_mastery_landing.clear()


func reset_mastery() -> void:
	mastery_flip_recovered = false
	mastery_clutch = false
	_mastery_flip_guarded = false
	_mastery_landing.clear()
