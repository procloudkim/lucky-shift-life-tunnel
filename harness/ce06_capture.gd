extends Node

const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
var fixture := Fixture.new()
var frames := {}
var failures: PackedStringArray = []
var footfalls: Array[Dictionary] = []
var level
var p
var ui
var guard
var ring_meshes: Array[Node] = []
var shield_meshes: Array[Node] = []
var samples := {}
var mode := ""
var sampled_at := -1.0


func _ready() -> void:
	run.call_deferred()


func check(ok: bool, label_text: String) -> void:
	if not ok: failures.append(label_text)


func projected(meshes: Array[Node], include_stowed: bool = false) -> Rect2:
	var bounds := Rect2()
	var initial := true
	for mesh: MeshInstance3D in meshes:
		if not include_stowed and not mesh.is_visible_in_tree(): continue
		var box := mesh.get_aabb()
		for corner in 8:
			var point := mesh.to_global(box.get_endpoint(corner))
			if p.camera.is_position_behind(point): continue
			var screen: Vector2 = p.camera.unproject_position(point)
			if initial:
				bounds.position = screen
				initial = false
			else: bounds = bounds.expand(screen)
	return bounds.intersection(get_viewport().get_visible_rect())


func measure() -> void:
	if not is_instance_valid(p) or mode.is_empty() or sampled_at == p.elapsed: return
	sampled_at = p.elapsed
	if not p.presentation.body.visible: return
	var raw_ring := projected(ring_meshes,true)
	var ring := projected(ring_meshes)
	var shield := projected(shield_meshes)
	if not raw_ring.has_area() or not shield.has_area(): return
	var stats: Dictionary = samples[mode]
	stats.frames += 1
	if raw_ring.intersects(shield): stats.crossings += 1
	if ring.has_area(): stats.visible_together += 1
	var overlap := ring.intersection(shield).get_area()
	stats.max_overlap_px2 = maxf(stats.max_overlap_px2,overlap)
	if not ring.has_area(): return
	var gap := maxf(maxf(ring.position.x-shield.end.x,shield.position.x-ring.end.x),maxf(ring.position.y-shield.end.y,shield.position.y-ring.end.y))
	stats.min_gap_px = minf(stats.min_gap_px,gap)


func capture(tag: String) -> void:
	ui.hud.refresh()
	p._present(0)
	get_tree().paused = true
	await RenderingServer.frame_post_draw
	var ring := projected(ring_meshes)
	var shield := projected(shield_meshes)
	frames[tag] = {"t":p.elapsed,"state":p.flip_state,"x":p.position.x,"y":p.position.y,"pitch":p.camera.rotation.x,"yaw":p.camera.rotation.y,"roll":p.camera.rotation.z,"fov":p.camera.fov,"tps":p.presentation.body.visible,"shield_area":shield.get_area(),"ring_area":ring.get_area(),"overlap_px2":ring.intersection(shield).get_area(),"hud":ui.hud.visible}
	check(ui.hud.visible,"HUD visible at "+tag)
	JavaScriptBridge.eval("window.__ce06Frame="+JSON.stringify(tag))
	var deadline := Time.get_ticks_msec()+20000
	while str(JavaScriptBridge.eval("window.__ce06Ack || ''")) != tag and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	check(Time.get_ticks_msec()<deadline,"Compositor captured "+tag)
	get_tree().paused = false


func course(which: String, guard_distance: float) -> void:
	level = preload("res://scenes/main.tscn").instantiate()
	level.auto_start = false
	level.spawn_seed_override = 260816
	get_tree().root.add_child(level)
	var session := Economy.new("user://ce06-render-"+which+".json")
	session.begin_draft()
	session.chronicle.data.hidden_discovered = true
	session.select_hidden_challenge()
	ui = level.get_node("UI")
	ui.open_lobby(session)
	ui.audio.unlock()
	ui.start_selected()
	p = level.player
	level._spawn_hazard("armored",0.0,guard_distance,"ember")
	var hazard = level.hazards.get_child(-1)
	hazard.runner = p
	guard = hazard.guard
	hazard.hp = 10000
	ring_meshes = p.presentation.model.find_child("SocketBack",true,false).find_children("*","MeshInstance3D",true,false)
	shield_meshes = guard.shield_model.find_children("*","MeshInstance3D",true,false)
	check(not ring_meshes.is_empty() and not shield_meshes.is_empty(),"Visible back gear and guard mesh loaded")
	p.flip_footfall.connect(func(landing: bool, point: Vector3, normal: Vector3):
		footfalls.append({"land":landing,"t":p.elapsed,"clip":p.sfx.clip_calls,"point":point,"normal":normal}))
	mode = which
	sampled_at = -1.0
	samples[mode] = {"frames":0,"crossings":0,"visible_together":0,"max_overlap_px2":0.0,"min_gap_px":10000.0}
	await fixture.ticks(4)


func finish_course() -> void:
	mode = ""
	ring_meshes.clear()
	shield_meshes.clear()
	level.queue_free()
	await fixture.ticks(2)


func flip_run() -> void:
	await course("flip",20.5)
	var audio_start: int = p.sfx.clip_calls
	fixture.key(KEY_ALT,true)
	await fixture.ticks(3)
	await capture("flip-prepare")
	fixture.key(KEY_ALT,false)
	for tick in 12:
		await fixture.ticks(1)
		if not footfalls.is_empty(): break
	check(footfalls.size()==1 and not footfalls[0].land,"One actual takeoff")
	await capture("flip-takeoff")
	await fixture.ticks(21)
	p.look_by(Vector2(-105,70))
	await capture("flip-left")
	await fixture.ticks(18)
	p.look_by(Vector2(185,-45))
	await capture("flip-right")
	check(p.flip_state=="AIRBORNE" and absf(frames["flip-right"].yaw-frames["flip-left"].yaw+.37)<.0001 and absf(frames["flip-right"].pitch-frames["flip-left"].pitch-.09)<.0001,"Airborne yaw and pitch match relative input")
	for tick in 75:
		await fixture.ticks(1)
		if p.flip_landings: break
	await capture("flip-landing")
	check(p.flip_landings==1 and footfalls.size()==2 and footfalls[1].land and p.presentation.foot_marks.visible,"Real landing has a ground scuff")
	check(p.sfx.unlocked and footfalls[0].clip==audio_start+1 and footfalls[1].clip==audio_start+2,"Both contact clips reached the shared Web audio player once")
	fixture.key(KEY_A,true)
	await fixture.ticks(5)
	await capture("flip-balance")
	fixture.key(KEY_A,false)
	await fixture.ticks(42)
	await capture("flip-fps")
	check(not p.presentation.body.visible and is_equal_approx(p.camera.rotation.y,-.16),"First-person exit keeps airborne yaw")
	await finish_course()


func rescue_run(side: int) -> void:
	var tag := "left" if side<0 else "right"
	await course(tag,12.5)
	p.position.x = side*(p.bridge_width*.5-.08)
	p.position.y = p.floor_height(p.position.x)+.02
	p.velocity.x = side*4.0
	for tick in 15:
		await fixture.ticks(1)
		if p.falling and p.fall_elapsed >= .05: break
	check(p.falling and p.can_clutch(),"Actual edge crossing "+tag)
	await capture(tag+"-edge")
	var rescue := {}
	p.shifted.connect(func(clutch: bool):
		if clutch: rescue.merge({"x":p.position.x,"seconds":p.third_person_left,"wave":p.presentation.wave_kind}))
	fixture.key(KEY_SHIFT,true)
	await fixture.ticks(7)
	fixture.key(KEY_SHIFT,false)
	await capture(tag+"-sweep")
	var feet: Vector3 = p.presentation.body.global_position
	check(p.camera.is_position_in_frustum(feet) and p.camera.is_position_in_frustum(feet+Vector3.UP*1.8),"Both feet and head inside sweep frame "+tag)
	check(rescue.get("seconds")==1.0 and rescue.get("x")==0.0 and rescue.get("wave")=="clutch","Immediately centered, 1s TPS and real shockwave "+tag)
	await fixture.ticks(17)
	await capture(tag+"-centre")
	check(frames[tag+"-centre"].tps and frames[tag+"-centre"].ring_area>0 and frames[tag+"-centre"].shield_area>0,"Back ring and enemy shield both on-screen "+tag)
	await fixture.ticks(38)
	await capture(tag+"-fps")
	check(not p.presentation.body.visible and p.rescues==1 and footfalls.size()==2,"One rescue, zero false landings "+tag)
	await finish_course()


func run() -> void:
	if not OS.has_feature("web"):
		var suite := preload("res://harness/flip_smoke.gd").new()
		var errors := await suite.run(get_tree())
		for error in errors: push_error(error)
		get_tree().quit(0 if suite.completed and errors.is_empty() else 1)
		return
	fixture.tree = get_tree()
	RenderingServer.frame_post_draw.connect(measure)
	await flip_run()
	await rescue_run(-1)
	await rescue_run(1)
	await course("star",11.0)
	p.apply_doping("INVINCIBLE_STAR")
	await fixture.ticks(14)
	await capture("star-shoulder")
	for name in samples:
		var stats: Dictionary = samples[name]
		check(stats.visible_together>0 and stats.max_overlap_px2==0.0,"Visible shield and back gear have disjoint bounds during "+name+": "+str(stats))
	check(samples.flip.crossings>0 and samples.left.crossings>0,"Course includes real back-gear/shield crossings")
	JavaScriptBridge.eval("window.__ce06Result="+JSON.stringify({"frames":frames,"sightlines":samples,"footfalls":footfalls,"failures":Array(failures)}))
