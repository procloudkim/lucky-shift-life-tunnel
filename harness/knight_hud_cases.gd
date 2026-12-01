extends Node

const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const Course := preload("res://scenes/main.tscn")
var fixture := Fixture.new()
var tree: SceneTree
var capture_web := false
var failures := PackedStringArray()
var report := {}


func _ready() -> void:
	# This node is a main scene only in the dedicated render fixture.
	_standalone.call_deferred()


func _standalone() -> void:
	capture_web = OS.has_feature("web")
	await run(get_tree())
	if capture_web:
		JavaScriptBridge.eval("window.__knightHUDResult=" + JSON.stringify({"cases":report,"failures":Array(failures)}))
	else:
		for message in failures: push_error(message)
		get_tree().quit(0 if failures.is_empty() else 1)


func check(ok: bool, message: String) -> void:
	if not ok: failures.append("Knight/HUD: " + message)


func run(scene_tree: SceneTree) -> PackedStringArray:
	tree = scene_tree
	fixture.tree = tree
	var roster := Economy.new("user://knight-arm-roster.json")
	for id in roster.chronicle.catalog:
		if str(id).begins_with("knight_") and (not capture_web or id == "knight_radiance_guard"):
			await arm_case(str(id))
	if capture_web: await cast_on_swarm("knight_radiance_guard")
	else: await shield_cases()
	for scenario in ["source_left", "source_right", "walk", "coast", "recovered"]:
		await direction_case(scenario)
	failures.append_array(fixture.failures)
	print("KNIGHT_DIRECTION_COMPLETE ", JSON.stringify(report), " failures=", failures.size())
	return failures


func make_wall(at: Vector3, width: float) -> void:
	var wall := StaticBody3D.new()
	wall.position = at
	wall.collision_layer = 1
	var shape := BoxShape3D.new()
	shape.size = Vector3(width, 6.0, 0.18)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	wall.add_child(collider)
	fixture.world.add_child(wall)


func press_special() -> void:
	# Uses the normal physics input route without an OS mouse event.
	Input.action_press("special")
	await fixture.ticks(1)
	Input.action_release("special")
	await fixture.ticks(16)


func shield_cases() -> void:
	var economy := Economy.new("user://knight-direction-qa.json")
	var attempts := 0
	var fired := 0
	var killed := 0
	var outside_damage := 0.0
	var covered_damage := 0.0
	for id in economy.chronicle.catalog:
		if not str(id).begins_with("knight_"): continue
		attempts += 1
		fixture.make_world(24.0)
		var p = fixture.spawn(economy.profile_for(id), 24.0)
		p.tilt_acceleration = 0.0
		var group := []
		for x in [-1.0, 0.0, 1.0]:
			var target = fixture.target(Vector3(x,3.1,-12.0),35.0)
			target.set_meta("role","swarm")
			target.set_meta("element","ember")
			group.append(target)
		var outside = fixture.target(Vector3(4.6,3.1,-12),35)
		var behind = fixture.target(Vector3(2.25,3.1,-12),35)
		make_wall(Vector3(2.05,3.1,-11.1),0.72)
		await fixture.ticks(3)
		p.aim.x = atan2(3.1-p.position.y-1.45,12.0+p.position.z)
		await press_special()
		fired += int(p.special_shots == 1)
		for target in group:
			killed += int(target.hp <= 0.0)
			check(target.hits == 1 and target.hp <= 0.0, str(id) + " must kill each airborne target once")
		outside_damage += outside.damage
		covered_damage += behind.damage
		check(p.profile.hof_level == 1 and p.doping.is_empty() and p.shots == 0 and p.special_left > 5.0 and not p.try_special(), str(id) + " must make one unbuffed, cooldown-limited cast")
		check(outside.hits == 0 and behind.hits == 0, str(id) + " must respect blast boundary and cover")
	check(attempts == 12 and fired == 12 and killed == 36, "all 12 knights must clear 36 targets")
	for test in ["exposed", "front_wall", "range_cap", "hunter"]:
		fixture.make_world(24.0)
		var id := "hunter_ember_assault" if test == "hunter" else "knight_radiance_guard"
		var p = fixture.spawn(economy.profile_for(id),24.0)
		p.tilt_acceleration = 0.0
		var z := -21.5 if test == "range_cap" else -12.0
		var primary = fixture.target(Vector3(0,3.1,z),35)
		var sibling = fixture.target(Vector3(2.25,3.1,z),35)
		if test == "front_wall": make_wall(Vector3(0,3.1,-10.6),8.0)
		await fixture.ticks(3)
		p.aim.x = atan2(3.1-p.position.y-1.45,-z+p.position.z)
		await press_special()
		if test == "exposed": check(primary.hits == 1 and sibling.hits == 1,"same previously sheltered position hits with its wall removed")
		elif test == "hunter": check(p.special_shots == 1 and primary.hits == 1 and sibling.hits == 0,"hunter input control preserves piercing")
		else: check(primary.hits == 0 and sibling.hits == 0,"no hits through the impact wall or beyond cast reach: "+test)
	fixture.cleanup_world()
	var live_kills := 0
	for id in economy.chronicle.catalog:
		if str(id).begins_with("knight_"): live_kills += await cast_on_swarm(str(id))
	check(live_kills == 36, "all 12 knights must also clear the 36 production swarm actors")
	report.shield = {"knights":attempts,"casts":fired,"air_kills":killed,"live_swarm_kills":live_kills,"outside_damage":outside_damage,"covered_damage":covered_damage}


func direction_case(scenario: String) -> void:
	var course = Course.instantiate()
	course.auto_start = false
	course.spawn_seed_override = 260816
	tree.root.add_child(course)
	var session := Economy.new("user://knight-direction-" + scenario + ".json")
	session.rng.seed = 26404
	var ui = course.get_node("UI")
	ui.open_lobby(session)
	ui.start_selected()
	var p = course.player
	p.tilt_acceleration = 0.0
	await fixture.ticks(4)
	ui.hud.refresh()
	check(not ui.hud.clutch_warning and not ui.account_board.visible and ui.hud.incoming == Vector2.ZERO, "clean start: "+scenario)
	check(not ui.hud.trait_icon.get_global_rect().intersects(ui.hud.health_label.get_global_rect()), "health and trait labels have separate space")
	if scenario == "source_left": await photograph("calm")
	var side := -1 if scenario == "source_right" else 1
	var shooter := scenario.begins_with("source_") or scenario == "recovered"
	if scenario != "recovered":
		p.position.x = side * (p.bridge_width * 0.5 - 0.07)
	p.position.y = p.floor_height(p.position.x) + 0.02
	p.velocity.x = 0.0
	p.force_update_transform()
	var start_hp: float = p.health
	var emitter
	if shooter:
		course._spawn_hazard("occluder",-2.5*side,11.0,"ember")
		emitter = course.hazards.get_child(-1)
		emitter.runner = p
		emitter._attack_left = 0.04
	if scenario == "walk": Input.action_press("strafe_right")
	var captured_edge := false
	var first_hit := -1
	var incoming_x := 0
	var edge_side := 0
	var shove := 0.0
	for tick in (200 if scenario == "recovered" else 90):
		await fixture.ticks(1)
		if scenario == "recovered" and tick == 65: Input.action_press("strafe_right")
		if ui.state == "RESULT": break
		ui.hud.refresh()
		if shooter and first_hit < 0 and p.health < start_hp:
			first_hit = tick + 1
			shove = p.velocity.x
			incoming_x = int(ui.hud.incoming.x)
			check(incoming_x == -side and ui.hud.hit_until > p.elapsed, "actual source bearing and active arc: "+scenario)
			emitter.runner = null
		if ui.hud.clutch_prompt.visible:
			edge_side = ui.hud.balance.edge_side
			check(ui.hud.clutch_warning and edge_side == side and p.can_clutch(), "correct side while rescue is available: "+scenario)
			if not captured_edge and ((shooter and first_hit > 0) or not shooter):
				captured_edge = true
				if scenario in ["source_left", "source_right", "walk"]: await photograph(scenario+"-edge")
	Input.action_release("strafe_right")
	var loss: float = start_hp - p.health
	var label: String = ui.result.reward_label.text if ui.state == "RESULT" else ""
	check(captured_edge, "edge must be reached: "+scenario)
	if shooter: check(is_equal_approx(loss,4.0) and shove*side > 0, "real laser damage and lateral push: "+scenario)
	else: check(is_zero_approx(loss) and ui.hud.incoming == Vector2.ZERO, "no incoming damage cue from walking: "+scenario)
	if scenario == "coast":
		check(ui.state == "RUNNING", "unforced coast stays on the bridge")
	else:
		var expected := "오른쪽 절벽 추락" if side > 0 else "왼쪽 절벽 추락"
		check(ui.state == "RESULT" and course.fate_reason == "fall" and label.contains(expected), "correct fall edge: "+scenario)
		if scenario.begins_with("source_"):
			var from := "왼쪽" if side > 0 else "오른쪽"
			check(p.fall_from_laser and label.contains(from+" 레이저에 밀려"), "attributed laser fall: "+scenario)
		else: check(not p.fall_from_laser and not label.contains("레이저"), "independent fall is not a laser death: "+scenario)
		if scenario in ["source_left", "source_right", "walk"]: await photograph(scenario+"-result")
	report[scenario] = {"hit_tick":first_hit,"incoming":incoming_x,"edge":edge_side,"hp_lost":loss,"shove":snappedf(shove,.001),"ui":ui.state,"result":label}
	# The last live UI owns the normal browser close handler and audio drain.
	if capture_web and scenario == "recovered": return
	course.queue_free()
	await fixture.ticks(3)


func cast_on_swarm(character_id: String) -> int:
	var course = Course.instantiate()
	course.auto_start = false
	course.spawn_seed_override = 260816
	tree.root.add_child(course)
	var session := Economy.new("user://knight-direction-cast.json")
	session.begin_draft()
	session.selected = character_id
	var ui = course.get_node("UI")
	ui.open_lobby(session)
	ui.start_selected()
	var p = course.player
	p.tilt_acceleration = 0.0
	var group := []
	for x in [-1.0, 0.0, 1.0]:
		course._spawn_hazard("swarm", x, 12.0, "ember")
		var body = course.hazards.get_child(-1)
		body.position.y = 3.1
		body.set_physics_process(false)
		body.force_update_transform()
		group.append(body)
	await fixture.ticks(3)
	p.aim.x = atan2(3.1-p.position.y-1.45,12.0+p.position.z)
	Input.action_press("special")
	await fixture.ticks(1)
	Input.action_release("special")
	for tick in 12:
		await fixture.ticks(1)
		if p.special_shots == 1: break
	var kills := group.filter(func(body): return body.dead).size()
	check(p.special_shots == 1 and kills == 3, character_id + " must clear three airborne swarm actors with one shield seal")
	await photograph("shield")
	course.queue_free()
	await fixture.ticks(3)
	return kills


func arm_sample(p, frame: String) -> Dictionary:
	p._present(0)
	var view = p.presentation
	var hand := view.weapon.find_child("RightHand", true, false) as MeshInstance3D
	var grip := view.weapon.find_child("WrappedGrip", true, false) as MeshInstance3D
	var shield := view.weapon.find_child("ShieldFace", true, false) as MeshInstance3D
	var tip := view.weapon.find_child("BevelledBlade", true, false) as MeshInstance3D
	var cam: Transform3D = p.camera.global_transform.affine_inverse()
	var viewport_size: Vector2 = p.get_viewport().get_visible_rect().size
	var hilt_uv: Vector2 = p.camera.unproject_position(grip.to_global(grip.get_aabb().get_center())) / viewport_size
	var blade_tip: Vector2 = p.camera.unproject_position(tip.to_global(Vector3(0,tip.get_aabb().end.y,0)))
	var tip_uv := blade_tip / viewport_size
	check(Rect2(.05,.30,.90,.67).has_point(hilt_uv), "%s hilt in frame %s" % [frame,hilt_uv])
	check(Rect2(.03,.22,.94,.73).has_point(tip_uv), "%s blade tip in frame %s" % [frame,tip_uv])
	if not view.weapon.find_child("Hands",true,false).using_fallback:
		for palm in [hand, view.weapon.find_child("LeftHand",true,false)]:
			var box: AABB = palm.get_aabb()
			var elbow := Vector3(box.get_center().x,box.position.y,box.end.z)
			var sleeve_y: float = p.camera.unproject_position(palm.to_global(elbow)).y / viewport_size.y
			check(sleeve_y >= 1.0, "%s %s sleeve ends below frame, y=%.3f" % [frame,palm.name,sleeve_y])
	await photograph(frame)
	return {"hand":cam * hand.to_global(hand.get_aabb().get_center()),
		"sword":cam.basis * grip.global_basis, "hold":hand.global_transform.affine_inverse() * grip.global_transform,
		"shield":cam * shield.to_global(shield.get_aabb().get_center()),
		"tip":blade_tip}


func wrist_at_fixed_stride(p, model, socket: Node3D, bone_name: String = "hand.R") -> Vector3:
	p._present(0)
	if model.rig == null: return model.to_local(socket.global_position)
	model.pose(.2)
	var bone: Transform3D = model.rig.get_bone_global_pose(model.bones[bone_name])
	var wrist: Vector3 = model.to_local(model.rig.to_global(bone.origin))
	model.pose(model.animation_time)
	return wrist


func arm_case(character_id: String) -> void:
	var level = Course.instantiate()
	level.auto_start = false
	level.spawn_seed_override = 260816
	tree.root.add_child(level)
	var session := Economy.new("user://knight-arm-motion.json")
	session.begin_draft()
	session.selected = character_id
	var ui = level.get_node("UI")
	ui.open_lobby(session)
	ui.start_selected()
	var p = level.player
	p.tilt_acceleration = 0.0
	await fixture.ticks(3)
	var rest := await arm_sample(p, "arm-rest")
	var grip_error := 0.0
	var cuts := []
	for swing in [1,2]:
		while p.attack_left > .00001: await fixture.ticks(1)
		Input.action_press("fire")
		await fixture.ticks(1)
		Input.action_release("fire")
		var prefix := "arm-cut%d-" % swing
		var first := await arm_sample(p, prefix+"0")
		await fixture.ticks(3)
		var middle := await arm_sample(p, prefix+"3")
		var apex_tick := ceili(p.attack_interval*.45*60)
		var rest_tick := ceili(p.attack_interval*.85*60)
		await fixture.ticks(apex_tick-3)
		var follow := await arm_sample(p, prefix+"apex")
		await fixture.ticks(4)
		var recover := await arm_sample(p, prefix+"recover")
		await fixture.ticks(rest_tick-apex_tick-4)
		var settled := await arm_sample(p, prefix+"rest")
		for sample in [first, middle, follow, recover, settled]:
			grip_error = maxf(grip_error, rest.hold.origin.distance_to(sample.hold.origin))
			check(rest.hold.basis.is_equal_approx(sample.hold.basis), "wrist holds the sword orientation: "+character_id)
		cuts.append(float(follow.hand.x) - float(first.hand.x))
		var degrees := rad_to_deg(first.sword.orthonormalized().get_rotation_quaternion().angle_to(follow.sword.orthonormalized().get_rotation_quaternion()))
		check(absf(cuts[-1]) > .24 and degrees > 55, "visible cut moves the actual right forearm and turns the sword: "+character_id)
		check(settled.hand.distance_to(rest.hand) < .09 and follow.tip.distance_to(first.tip) > 130, "full sweep and return: "+character_id)
		check(p.shots == swing, "one primary per press")
	check(cuts[0] * cuts[1] < 0.0 and grip_error < .0001, "alternate cuts with stable grip: "+character_id)
	Input.action_press("special")
	await fixture.ticks(1)
	Input.action_release("special")
	await fixture.ticks(3)
	var windup := await arm_sample(p, "arm-brace")
	while p.special_shots == 0 and p.special_prepare_left > 0: await fixture.ticks(1)
	var seal := await arm_sample(p, "arm-seal")
	await fixture.ticks(5)
	var extend := await arm_sample(p, "arm-seal5")
	var shield_rise: float = maxf(windup.shield.y,extend.shield.y) - rest.shield.y
	check(p.special_shots == 1 and shield_rise > .17 and seal.hand.distance_to(rest.hand) > .09, "shield leads and sword hand braces on RMB: "+character_id)
	await fixture.ticks(22)
	var back := await arm_sample(p, "arm-back")
	check(back.hand.distance_to(rest.hand) < .09 and back.shield.distance_to(rest.shield) < .09, "release guard on recovery")
	p.apply_doping("INVINCIBLE_STAR")
	await fixture.ticks(16)
	p._present(0)
	var model = p.presentation.body.get_node("Model")
	var held := model.find_child("HeldWeapon", true, false) as Node3D
	var palm := held.get_parent() as Node3D
	await photograph("arm-tps-rest")
	Input.action_press("fire")
	await fixture.ticks(1)
	Input.action_release("fire")
	var tps_start := wrist_at_fixed_stride(p, model, palm)
	await photograph("arm-tps-cut")
	await fixture.ticks(ceili(p.attack_interval*.45*60))
	var tps_end := wrist_at_fixed_stride(p, model, palm)
	await photograph("arm-tps-follow")
	var tps_m := tps_start.distance_to(tps_end)
	check(p.presentation.body.visible and p.shots == 3 and tps_m > .12, "TPS sword wrist moves independently of running: "+character_id)
	report.get_or_add("arms", {})[character_id] = {"first_dx":snappedf(cuts[0],.001),"second_dx":snappedf(cuts[1],.001),
		"shield_rise":snappedf(shield_rise,.001),"grip_error_m":grip_error,"tps_sweep":snappedf(tps_m,.001)}
	if character_id == "knight_radiance_guard":
		p.apply_doping("GRAVITY_ANCHOR")
		for tick in 370:
			if p.special_left <= 0.0 or not p.active: break
			await fixture.ticks(1)
		p.apply_doping("INVINCIBLE_STAR")
		await fixture.ticks(16)
		var guard_socket := model.find_child("SocketLeftHand",true,false) as Node3D
		var before_sword := wrist_at_fixed_stride(p, model, palm)
		var before_guard := wrist_at_fixed_stride(p, model, guard_socket, "hand.L")
		await photograph("arm-tps-guard-rest")
		Input.action_press("special")
		await fixture.ticks(1)
		Input.action_release("special")
		while p.special_prepare_left > 0.0: await fixture.ticks(1)
		var sword_m := before_sword.distance_to(wrist_at_fixed_stride(p, model, palm))
		var shield_m := before_guard.distance_to(wrist_at_fixed_stride(p, model, guard_socket, "hand.L"))
		check(p.special_shots == 2 and p.presentation.body.visible and sword_m > .07 and shield_m > .12, "TPS sword braces and shield strikes on a real second RMB")
		report.arms[character_id].tps_cast_sword = snappedf(sword_m,.001)
		report.arms[character_id].tps_cast_shield = snappedf(shield_m,.001)
		await photograph("arm-tps-seal")
	level.queue_free()
	await fixture.ticks(3)


func photograph(tag: String) -> void:
	if not capture_web: return
	tree.paused = true
	await RenderingServer.frame_post_draw
	JavaScriptBridge.eval("window.__knightHUDFrame=" + JSON.stringify(tag))
	var deadline := Time.get_ticks_msec() + 15000
	while str(JavaScriptBridge.eval("window.__knightHUDAck || ''")) != tag and Time.get_ticks_msec() < deadline:
		await tree.process_frame
	check(Time.get_ticks_msec() < deadline, "renderer acknowledgement: "+tag)
	tree.paused = false
