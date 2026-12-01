extends Node

const Course := preload("res://scenes/main.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
const Player := preload("res://scripts/player/player.gd")
const Enemy := preload("res://scripts/level/tunnel_hazard.gd")
const HUNTER := "hunter_sky_gale"
# Each checkpoint keeps the real fifth target and the next two authored choices alive.
const FORKS := [[527, 554, 564, 34], [731, 770, 780, 54], [808, 836, 846, 59]]
const THINK_TICKS := 36
var tree: SceneTree
var course
var session: Economy
var failures := PackedStringArray()
var samples: Array[Dictionary] = []
var directory: String
var capture := false


func _ready() -> void:
	standalone.call_deferred()


func standalone() -> void:
	capture = OS.has_feature("web")
	await run(get_tree())
	if capture:
		JavaScriptBridge.eval("window.__comboResult=" + JSON.stringify({"samples":samples, "failures":Array(failures)}))
	else:
		for message in failures: push_error(message)
		get_tree().quit(0 if failures.is_empty() else 1)


func check(value: bool, message: String) -> void:
	if not value: failures.append("Combo: " + message)


func run(scene_tree: SceneTree) -> PackedStringArray:
	tree = scene_tree
	directory = "user://combo-audit-%d" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(directory)
	session = Economy.new(directory.path_join("account.json"))
	# Twelve earned hunter passives at level 3, including the deployed character.
	for card in session.chronicle.catalog.values():
		if card.base == "hunter":
			session.chronicle.data.hall[card.id] = {"level":3, "exp":0, "clears":3, "best_grade":"S"}
	session.chronicle.data.runs = 36
	session.chronicle.data.clears = 36
	course = Course.instantiate()
	course.auto_start = false
	tree.root.add_child(course)
	course.spawn_seed_override = jackpot_seed()
	if not capture: await rules()
	for row in FORKS:
		for haste in ([false] if capture else [false, true]):
			for choice in (["occluder"] if capture else ["observe", "swarm", "occluder"]):
				await checkpoint(row, choice, haste)
	# The Web quit request must reach the live course's audio-draining close handler.
	if not capture:
		course.free()
		course = null
	for file in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	print("COMBO_MIDDLE_COMPLETE ", JSON.stringify(samples), " failures=", failures.size())
	return failures


func jackpot_seed() -> int:
	var rng := RandomNumberGenerator.new()
	for seed_value in 100:
		rng.seed = seed_value ^ Player.COMBO_SEED_SALT
		if rng.randf() >= 0.8: return seed_value
	return -1


func start() -> void:
	var ui = course.get_node("UI")
	ui.open_lobby(session)
	ui.lobby.cells[HUNTER].pressed.emit()
	ui.lobby.deploy_button.pressed.emit()
	check(course.status == "running" and course.player.profile.id == HUNTER and ui.hud.visible, "real HoF run and HUD")
	await tree.physics_frame


func reset() -> void:
	for action in ["fire", "strafe_left", "strafe_right"]: Input.action_release(action)
	course.get_node("UI").return_to_lobby()
	await tree.physics_frame


func rules() -> void:
	await start()
	var p: Player = course.player
	var counts := [0,0,0]
	var kinds := {"swarm":0, "armored":0, "occluder":0}
	for e in course.hazards.get_children():
		var section: int = course._section_at(-e.position.z)
		counts[section] += 1
		if section == 1: kinds[e.kind] += 1
	check(course.length == 1440 and counts == [36,33,39] and kinds == {"swarm":13,"armored":13,"occluder":7}, "course census")
	for pair in [[479.99,0],[480,1],[959.99,1],[960,2]]:
		check(course._section_at(pair[0]) == pair[1], "exact middle boundary")
	var actors: Array[Node] = course.hazards.get_children()
	p.fire_weapon()
	check(p.kill_combo == 0, "empty fire")
	actors[0].receive_hit(1.0, "bow")
	check(p.kill_combo == 0, "living enemy")
	for i in 5: actors[i].receive_hit(1000.0, "bow")
	actors[0].receive_hit(1000.0, "bow")
	actors[5].shatter("fate")
	check(p.kill_combo == 5 and p.best_combo == 5 and course.kills == 6 and p._combo_pulses.is_empty(), "five unique direct kills, no early burst or Fate credit")
	var base := float(session.chronicle.catalog[HUNTER].speed)
	var permanent := float(p.profile.speed)
	var interval := p.attack_interval
	var first_full := clampf(12.0 - permanent, 0.0, base * .06)
	check(is_equal_approx(p.combo_speed_gain, first_full + (base * .06 - first_full) * .25), "first five use catalog speed and the HoF threshold")
	for amount in range(6,109):
		p.credit_kill(false)
		if amount in [10, 35, 65, 70, 108]:
			var gain := base * float({10:.08,35:.18,65:.30,70:.32,108:.32}[amount])
			var full := clampf(12.0 - permanent,0.0,gain)
			check(is_equal_approx(p.forward_speed, permanent + full + (gain-full)*.25), "sustained speed at " + str(amount))
	check(p.attack_interval == interval and p.profile.speed == permanent, "combo affects only forward travel")
	p.receive_contact(0.0, 0.0)
	check(p.kill_combo == 108, "zero damage preserves combo")
	p._contact_left = 0.0
	p.apply_doping("INVINCIBLE_STAR")
	p.receive_contact(3.0, 0.0)
	check(p.kill_combo == 108, "protected contact preserves combo")
	p.clear_doping()
	p.receive_contact(3.0, 0.0)
	check(p.kill_combo == 0 and p.forward_speed == permanent, "actual HP loss resets speed")
	var t0 := p.elapsed
	for i in 5: p.credit_kill(true)
	for pair in [[0,0],[.125,.10],[.25,.20],[3.75,.20],[3.875,.10],[4,0]]:
		p.elapsed = t0 + float(pair[0])
		p._step_combo_surge()
		check(absf(p.surge_bonus - float(pair[1])) < .00001, "four-second envelope at " + str(pair[0]))
	var rolls := [0,0,0]
	for i in 5000:
		for k in 5: p.credit_kill(true)
		var rolled := p._combo_pulses.back().y as float
		rolls[roundi(rolled*20)-2] += 1
		p.end_combo_surge()
	check(absf(rolls[0]/5000.0-.4)<.025 and absf(rolls[1]/5000.0-.4)<.025 and absf(rolls[2]/5000.0-.2)<.025, "40/40/20 distribution")
	for i in 10: p.credit_kill(true)
	p.elapsed += .3
	p._step_combo_surge()
	check(p.surge_bonus > .09 and p.surge_bonus <= .20001, "overlapping rolls do not stack")
	p.position.z = -960
	course._after_advance()
	check(p.surge_bonus == 0 and p._combo_pulses.is_empty(), "bonus ends at the third sector")
	# Finish by actual HP damage in the first section, where no Fate offer can interrupt.
	p.position.z = -20
	p._contact_left = 0.0
	p.receive_contact(p.health,0)
	var result = course.get_node("UI").result
	check(result.summary.text.contains("5연속 처치") and Economy.new(session.chronicle.path).chronicle.data.get("combo_hint_seen",false), "first earned debrief survives save reload")
	print("COMBO_RULES counts=", counts, " kinds=", kinds, " rolls=", rolls, " HoF speed=", session.chronicle.shared_bonuses().speed)
	await reset()
	await start()
	check(course.player.kill_combo == 0 and course.player.best_combo == 0, "fresh run")
	for i in 5: course.player.credit_kill(false)
	course.player.receive_contact(course.player.health,0)
	check(not result.summary.text.contains("5연속 처치"), "hint shown once")
	await reset()


func point(enemy: Enemy) -> Vector3:
	if not enemy.hit_regions.is_empty():
		return (enemy.hit_regions[0].get_child(0) as CollisionShape3D).global_position
	return enemy.global_position + Vector3.UP * enemy.height * .12


func visible_point(p: Player, enemy: Enemy) -> Vector2:
	if not is_instance_valid(enemy) or enemy.dead: return Vector2(-1,-1)
	var at := point(enemy)
	var cam := p.camera
	if cam.is_position_behind(at) or cam.global_position.distance_to(at) > course.environment.fog_depth_end: return Vector2(-1,-1)
	var uv := cam.unproject_position(at) / cam.get_viewport().get_visible_rect().size
	if not Rect2(.08,.15,.84,.68).has_point(uv): return Vector2(-1,-1)
	var sight := PhysicsRayQueryParameters3D.create(cam.global_position, at, 3, [p.get_rid()])
	var hit := p.get_world_3d().direct_space_state.intersect_ray(sight)
	if not hit.is_empty() and hit.collider != enemy: return Vector2(-1,-1)
	return uv


func steer(p: Player) -> void:
	var lane := 0.0
	var nearest := 20.0
	for enemy in course.hazards.get_children():
		var ahead: float = p.position.z-enemy.position.z
		if enemy.kind == "armored" and not enemy.dead and ahead > -2.0 and ahead < nearest:
			nearest = ahead
			lane = enemy.position.x - signf(enemy.position.x)*2.85
	var correction := 32.0*(lane-p.position.x) - 12.0*p.velocity.x - p.gravity*sin(p.tilt_angle)*p.resistance
	for action in ["strafe_left","strafe_right"]: Input.action_release(action)
	if absf(correction)>2.1: Input.action_press("strafe_left" if correction<0 else "strafe_right")


func aim_and_fire(p: Player, enemy: Enemy) -> void:
	var offset := point(enemy) - p.camera.global_position
	var desired := Vector2(atan2(offset.y, Vector2(offset.x,offset.z).length()), -atan2(offset.x,-offset.z))
	p.aim = p.aim.move_toward(desired, deg_to_rad(180)/60.0)
	if p.aim.distance_to(desired) < .012: Input.action_press("fire")
	else: Input.action_release("fire")


func checkpoint(row: Array, choice: String, haste: bool) -> void:
	await start()
	var p: Player = course.player
	var targets := {}
	var count := 0
	for e in course.hazards.get_children():
		var z := -e.position.z as float
		if z < float(row[0]) - .01:
			if count < int(row[3]):
				e.receive_hit(e.hp,"bow")
				count += 1
			else: e.shatter("checkpoint")
		elif z == float(row[0]) or z == float(row[1]) or z == float(row[2]):
			targets[z] = e
	check(count == row[3] and targets.size()==3, "checkpoint includes the authored trigger and alternatives")
	var trigger: Enemy = targets[float(row[0])]
	var swarm: Enemy = targets[float(row[1])]
	var laser: Enemy = targets[float(row[2])]
	p.position = Vector3(0,.03,-float(row[0])+9.0)
	p.force_update_transform()
	course._sync_world()
	if haste: p.apply_doping("HASTE_ELIXIR")
	var longest := 0
	var streak := 0
	var fired_at := -1.0
	var boost_at := -1.0
	var peak_speed := 0.0
	var sep := 1.0
	var picked: Enemy = swarm if choice=="swarm" else laser
	var killed := false
	var selecting := false
	for frame in 370:
		await tree.physics_frame
		if not p.active: break
		steer(p)
		if boost_at < 0:
			if is_instance_valid(trigger) and not trigger.dead:
				aim_and_fire(p,trigger)
				continue
			boost_at = p.elapsed
			p.aim = Vector2.ZERO
			Input.action_release("fire")
		if selecting:
			if not is_instance_valid(picked) or picked.dead:
				killed = p.surge_bonus > 0.0 and p.elapsed-boost_at <= 4.0
				break
			aim_and_fire(p,picked)
		else:
			p._present(0.0)
			var a := visible_point(p,swarm)
			var b := visible_point(p,laser)
			var apart := a.distance_to(b)
			if a.x >= 0 and b.x >= 0 and apart >= .025 and p.surge_bonus >= .1999:
				streak += 1
				longest = maxi(longest,streak)
				sep = minf(sep,apart)
				peak_speed = maxf(peak_speed,p.forward_speed)
				if streak == THINK_TICKS and choice != "observe":
					if capture: await photograph(str(row[1]))
					fired_at = p.elapsed-boost_at
					selecting = true
					aim_and_fire(p,picked)
			else: streak = 0
		if p.elapsed-boost_at > 4.1: break
	var label := "%s/%s/%s" % [row[1],choice,haste]
	check(longest >= THINK_TICKS, label+" must show two distinct, unobstructed targets for 0.60s at full +20%")
	check(choice=="observe" or killed, label+" must kill the selected real enemy before boost ends")
	var other := laser if choice=="swarm" else swarm
	check(choice=="observe" or (is_instance_valid(other) and not other.dead), label+" must leave the alternative alive")
	samples.append({"fork":row[1],"choice":choice,"haste":haste,"both_s":snappedf(longest/60.0,.001),"chosen_after_burst_s":snappedf(fired_at,.001),"killed":killed,"speed_mps":snappedf(peak_speed,.01),"min_screen_gap":snappedf(sep,.001)})
	await reset()


func photograph(tag: String) -> void:
	tree.paused = true
	await RenderingServer.frame_post_draw
	JavaScriptBridge.eval("window.__comboFrame="+JSON.stringify(tag))
	var until := Time.get_ticks_msec()+20000
	while str(JavaScriptBridge.eval("window.__comboAck || ''")) != tag and Time.get_ticks_msec()<until:
		await tree.process_frame
	check(Time.get_ticks_msec()<until, "render acknowledgement " + tag)
	tree.paused = false
