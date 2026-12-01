extends Node

const SEED := 260816
const HERO := "bomber_ember_gale"
const WINDOW := 96
const MODES := ["primary", "sticky", "flip", "clutch"]
var fixture
var level
var runner
var failures: Array[String] = []
var cases := {}
var events: Array = []
var positions := PackedFloat32Array()
var sample := ""
var frames := PackedInt64Array()
var previous_draw := 0
var draw_start := 0
var render_times := PackedInt64Array()
var track_draws := false
var near_count := 0
var variant := ""
var counts := {}
var stage_hash := 0


func check(ok: bool, message: String) -> void:
	if not ok: failures.append(message)


func _before_draw() -> void:
	draw_start = Time.get_ticks_usec()


func _drawn() -> void:
	var now := Time.get_ticks_usec()
	if track_draws and not sample.is_empty() and previous_draw:
		frames.append(now - previous_draw)
		render_times.append(now - draw_start)
	previous_draw = now


func run_damage(shot: Dictionary) -> void:
	if not shot.get("flight", false): return
	var hits := []
	for c in shot.contacts:
		hits.append([c.get("role",""), c.get("region",""), c.amount, str(c.get("point",Vector3.ZERO))])
	events.append(["impact", shot.action, shot.blasts.size(), hits, str(shot.end)])


func _ready() -> void:
	run.call_deferred()


func run() -> void:
	if OS.has_feature("windows"):
		var private_home := OS.get_environment("APPDATA").replace("\\","/").simplify_path()
		if OS.get_environment("G005_PRIVATE_PERF") != "1" or private_home.is_empty() or not OS.get_user_data_dir().simplify_path().begins_with(private_home+"/") or not "--no-desktop-input" in OS.get_cmdline_user_args():
			fail("Private Windows profile and synthetic input required")
			return
		if not ProjectSettings.load_resource_pack(OS.get_executable_path().get_base_dir().path_join("candidate.pck"), false):
			fail("Candidate pack missing")
			return
	elif not (OS.get_environment("G005_INPUT_ISOLATED") == "1" and DisplayServer.get_name() == "headless"):
		fail("An isolated runtime is required")
		return
	variant = OS.get_environment("G005_PERF_VARIANT")
	fixture = load("res://harness/runner_smoke.gd").new()
	fixture.tree = get_tree()
	level = load("res://scenes/main.tscn").instantiate()
	level.auto_start = false
	level.spawn_seed_override = SEED
	get_tree().root.add_child(level)
	track_draws = DisplayServer.get_name() != "headless"
	if track_draws:
		RenderingServer.frame_pre_draw.connect(_before_draw)
		RenderingServer.frame_post_draw.connect(_drawn)
	for mode in MODES:
		await course_pair(mode)
		if not failures.is_empty(): break
	var result := {"seed":SEED,"hero":HERO,"window_ticks":WINDOW,"cases":cases,"counts":counts,"failures":failures}
	if track_draws:
		result.driver = RenderingServer.get_current_rendering_driver_name()
		result.device = RenderingServer.get_video_adapter_name()
		RenderingServer.frame_pre_draw.disconnect(_before_draw)
		RenderingServer.frame_post_draw.disconnect(_drawn)
	print("LATE PERF ",JSON.stringify(result))
	if not failures.is_empty():
		fail(str(failures))
	elif track_draws: get_tree().root.close_requested.emit()
	else: get_tree().quit()


func fail(message: String) -> void:
	push_error(message)
	get_tree().quit(1)


func nearby() -> int:
	var count := 0
	for h in level.hazards.get_children():
		if not h.dead and absf(h.position.z-runner.position.z) < 30.0: count += 1
	return count


func steer(to_x: float, edge: bool) -> void:
	var correction: float = (to_x-runner.position.x)*32.0-runner.velocity.x*12.0-runner.gravity*sin(runner.tilt_angle)*runner.resistance
	var axis := 1 if edge else (0 if absf(correction)<2.1 else int(signf(correction)))
	if Input.is_action_pressed("strafe_left") != (axis < 0): fixture.key(KEY_A,axis < 0)
	if Input.is_action_pressed("strafe_right") != (axis > 0): fixture.key(KEY_D,axis > 0)


func input(mode: String, pressed: bool) -> void:
	match mode:
		"primary": fixture.mouse(MOUSE_BUTTON_LEFT,pressed)
		"sticky": fixture.mouse(MOUSE_BUTTON_RIGHT,pressed)
		"flip": fixture.key(KEY_ALT,pressed)
		"clutch": fixture.key(KEY_SHIFT,pressed)


func course_pair(mode: String) -> void:
	var session = load("res://scripts/core/economy_service.gd").new("user://late-"+mode+".json")
	session.rng.seed = SEED
	check(session.begin_draft() == OK, "draft")
	session.selected = HERO
	var ui = level.get_node("UI")
	frames.clear()
	render_times.clear()
	sample = "lobby"
	previous_draw = Time.get_ticks_usec()
	ui.open_lobby(session)
	ui.audio.unlock()
	# Let the game's lobby warmup finish; no QA screenshot or GPU readback.
	await fixture.ticks(30)
	sample = ""
	var lobby_max_us := 0
	for duration in frames: lobby_max_us = maxi(lobby_max_us, duration)
	var audio_script = load("res://scripts/audio/sfx_gen.gd")
	var new_audio := [0]
	var watch_audio := func(n: Node):
		if n.get_script()==audio_script: new_audio[0] += 1
	get_tree().node_added.connect(watch_audio)
	var dispatch := Time.get_ticks_usec()
	ui.start_selected()
	var dispatch_us := Time.get_ticks_usec()-dispatch
	get_tree().node_added.disconnect(watch_audio)
	runner = level.player
	check(ui.state=="RUNNING" and ui.hud.visible and runner.profile.id==HERO,mode+" dispatch")
	check(level.hazards.get_child_count()==108 and level.spawn_plan.size()==level.pickups.get_child_count(),mode+" production spawns")
	var asset_script = load("res://scripts/level/asset_visual.gd")
	var decor := 0
	for parent in [level.track,level.scenery]:
		for item in parent.find_children("*","Node3D",true,false):
			if item.get_script()==asset_script and item.is_processing(): decor += 1
	counts[mode] = {"lobby_max_us":lobby_max_us,"dispatch_us":dispatch_us,"new_audio":new_audio[0],"hazards":level.hazards.get_child_count(),"pickups":level.spawn_plan.size(),"decor_callbacks":decor}
	var ghost_ids: Array = []
	if variant == "after" and track_draws:
		check(decor==0 and new_audio[0]==0 and runner.sfx==ui.audio,mode+" static and audio ownership")
		for slot in runner.presentation.model.afterimages: ghost_ids.append(slot.node.get_instance_id())
		check(ghost_ids.size()==3 and runner.presentation.launcher_frames.size()==4,mode+" visual pools")
	# The checkpoints position only the runner. All course actors and pickups remain live.
	runner.position = Vector3(0, .03, -1048)
	runner.elapsed = 126.0
	level._sync_world()
	runner.position.y = runner.floor_height(runner.position.x)+.03
	runner.attack_resolved.connect(run_damage)
	runner.flip_footfall.connect(func(land: bool, point: Vector3, _normal: Vector3): events.append(["land" if land else "takeoff",str(point)]))
	runner.shifted.connect(func(clutch: bool): events.append(["shift",clutch,str(runner.position)]))
	stage_hash = hash(level.spawn_plan)
	for repetition in 2:
		var wave := 1068.0 if repetition==0 else (1140.0 if mode=="sticky" else 1104.0)
		# Reuse the same live runner and effect pools. Approach a second intact wave
		# from an equivalent checkpoint after the real weapon cooldown elapses.
		if repetition:
			if mode=="sticky":
				runner.position = Vector3(0,0,-12)
				level._sync_world()
				while runner.special_left>0 and runner.active:
					steer(0,false)
					await fixture.ticks(1)
			runner.position = Vector3(0,0,-wave+24.0)
			level._sync_world()
			runner.position.y = runner.floor_height(0)+.03
		var target
		for h in level.hazards.get_children():
			if h.kind=="armored" and is_equal_approx(-h.position.z,wave): target=h
		if not is_instance_valid(target):
			failures.append(mode+" missing authored armored target")
			break
		var lane := 2.45 if mode=="clutch" else 0.0
		var pressed := false
		for tick in 1000:
			if not runner.active: break
			var near_wave: bool = -runner.position.z >= wave-(12.0 if mode=="clutch" else 17.0)
			var edge := mode=="clutch" and near_wave
			steer(lane,edge)
			if near_wave and (mode!="clutch" or runner.falling and runner.can_clutch()):
				var dir: Vector3 = runner.camera.global_position.direction_to(target.global_position)
				if mode in ["primary","sticky"]:
					runner.aim = Vector2(asin(dir.y),atan2(-dir.x,-dir.z))
				if mode=="flip" and not runner.is_on_floor():
					await fixture.ticks(1)
					continue
				pressed = true
				break
			await fixture.ticks(1)
		if not pressed:
			failures.append(mode+" could not reach input "+str(repetition)+" at "+str(runner.position))
			break
		near_count = nearby()
		check(near_count>=3,mode+" needs a real nearby cluster")
		sample = mode+("-first" if repetition==0 else "-repeat")
		events.clear()
		positions.clear()
		frames.clear()
		render_times.clear()
		var at: Vector3 = runner.position
		var before := Vector3i(runner.shots+runner.special_shots,runner.flip_landings,runner.rescues)
		input(mode,true)
		for tick in WINDOW:
			if tick==1: input(mode,false)
			if mode=="sticky" and runner.get("bomb_armed")==true:
				input(mode,true)
				input(mode,false)
			if mode!="clutch" or tick>0: steer(0,false)
			await fixture.ticks(1)
			positions.append_array(PackedFloat32Array([runner.position.x,runner.position.y,runner.position.z,runner.velocity.x,runner.velocity.y,runner.velocity.z,runner.health]))
		# Include the submitted final action frame before sorting the wall-clock samples.
		if track_draws: await RenderingServer.frame_post_draw
		var key := sample
		sample = ""
		var after := Vector3i(runner.shots+runner.special_shots,runner.flip_landings,runner.rescues)
		var expected := Vector3i(1,0,0) if mode in ["primary","sticky"] else (Vector3i(0,1,0) if mode=="flip" else Vector3i(0,0,1))
		check(runner.active and after-before==expected,key+" action failed "+str(after-before))
		if mode in ["primary","sticky"]:
			check(events.any(func(e): return e[0]=="impact" and e[2]>0 and e[3].any(func(hit): return hit[2]>0)),key+" needs damaging explosion "+str(events))
		var sorted := frames.duplicate()
		sorted.sort()
		if track_draws: check(frames.size()>=WINDOW-2 and frames.size()<=WINDOW+2,key+" draw count")
		cases[key] = {"p50_us":sorted[sorted.size()/2] if sorted.size() else 0,"p95_us":sorted[floori((sorted.size()-1)*.95)] if sorted.size() else 0,"max_us":sorted[-1] if sorted.size() else 0,"us":Array(frames),"render_us":Array(render_times),"nearby":near_count,"at":str(at),"events":events.duplicate(true),"trajectory":hash(positions),"spawn_plan":stage_hash}
		if variant == "after" and track_draws:
			var profile_visual = runner.presentation
			check(profile_visual.model.afterimages.map(func(slot): return slot.node.get_instance_id())==ghost_ids,key+" ghost slots changed")
			if mode in ["primary","sticky"]:
				var radius := 2.5 if mode=="primary" else 3.5
				var reused: bool = profile_visual.effects.get_children().any(func(fx): return is_instance_valid(fx.blast_model) and fx.blast_model.mesh in profile_visual.launcher_frames[radius])
				check(reused,key+" cached explosion stage")
			else: check(profile_visual.model.trail_clock>0.0,key+" visible TPS afterimage")
		print("LATE CASE ",key," at ",at," near ",near_count," events ",events," max_us ",cases[key].max_us)
		if not failures.is_empty(): break
	fixture.cleanup_world()
	fixture.key(KEY_R,true)
	await fixture.ticks(1)
	fixture.key(KEY_R,false)
	await fixture.ticks(2)
	check(ui.state=="LOBBY",mode+" return")
