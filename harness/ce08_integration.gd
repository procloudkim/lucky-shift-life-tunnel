extends Node

const BASES := ["knight", "mage", "hunter", "bomber", "wanderer"]
const DOSES := ["base", "HASTE_ELIXIR", "TITAN_HEART"]
var fixture
var live_course
var rows := {}
var failures: PackedStringArray = []
var timings: Array[int] = []
var sampling := false
var last_frame := 0
var contacts := 0
var capture_dir := ""


func _ready() -> void:
	run.call_deferred()


func _process(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if sampling and last_frame: timings.append(now-last_frame)
	last_frame = now if sampling else 0


func check(ok: bool, label: String) -> void:
	if not ok: failures.append(label)


func capture(tag: String) -> void:
	if not OS.has_feature("web") and capture_dir.is_empty(): return
	sampling = false
	last_frame = 0
	get_tree().paused = true
	await RenderingServer.frame_post_draw
	if not capture_dir.is_empty():
		check(get_viewport().get_texture().get_image().save_png(capture_dir.path_join(tag+".png"))==OK,"Save frame "+tag)
		get_tree().paused = false
		sampling = true
		return
	JavaScriptBridge.eval("window.__ce08Frame="+JSON.stringify(tag))
	var deadline := Time.get_ticks_msec()+30000
	while str(JavaScriptBridge.eval("window.__ce08Ack || ''"))!=tag and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	check(Time.get_ticks_msec()<deadline,"Compositor timeout "+tag)
	get_tree().paused = false
	sampling = true


func resolved(result: Dictionary) -> void:
	contacts += result.contacts.size()


func exercise(base: String, dose: String) -> void:
	var tag := base+"-"+dose
	if live_course==null:
		live_course = load("res://scenes/main.tscn").instantiate()
		live_course.auto_start = false
		live_course.spawn_seed_override = 260816
		get_tree().root.add_child(live_course)
	var level = live_course
	var session = load("res://scripts/core/economy_service.gd").new("user://ce08-"+tag+".json")
	check(session.begin_draft()==OK,tag+" draft")
	session.selected = base+"_ember_assault"
	var ui = level.get_node("UI")
	ui.open_lobby(session)
	ui.audio.unlock()
	# Build the firing lane before START so normal spawn binding activates both enemies.
	for enemy in level.hazards.get_children(): enemy.free()
	level._spawn_hazard("swarm",0,3.5,"abyss")
	var near_enemy = level.hazards.get_child(-1)
	level._spawn_hazard("armored",4.5,26.0,"ember")
	ui.start_selected()
	for pickup in level.pickups.get_children(): pickup.free()
	var p = level.player
	var hud = ui.hud
	if dose=="TITAN_HEART": level.environment.fog_density *= 1.5
	if dose!="base": check(p.apply_doping(dose),tag+" pickup")
	hud.refresh()
	check(ui.state=="RUNNING" and hud.visible and hud.skill.glyph==p.profile.weapon and not hud.debug_label.visible,tag+" combat HUD")
	if dose!="base": check(hud.doping_icons[dose].visible,tag+" active dose icon")
	contacts = 0
	p.attack_resolved.connect(resolved)
	var clutch := {}
	p.shifted.connect(func(rescue: bool):
		if rescue: clutch.merge({"x":p.position.x,"seconds":p.third_person_left}))
	var peak_projectiles := 0
	var airborne := false
	var edge := false
	var rescue_tick := -100
	var shift_pressed := false
	var seen_tps := false
	var blocked_shots := -1
	var blocked_specials := -1
	var turn := 0
	timings.clear()
	sampling = true
	for tick in 630:
		if not p.active: break
		if tick < 300 or tick > 345 or edge:
			var correction: float = -p.position.x*32.0-p.velocity.x*12.0-p.gravity*sin(p.tilt_angle)*p.resistance
			var next := 0 if absf(correction)<2.1 else int(signf(correction))
			if next!=turn:
				fixture.key(KEY_A,next<0)
				fixture.key(KEY_D,next>0)
				turn = next
		# End the near-target exercise before testing a grounded flip on the bridge.
		if tick==86 and is_instance_valid(near_enemy): near_enemy.queue_free()
		if base=="bomber" and tick>54 and p.bomb_armed:
			fixture.mouse(MOUSE_BUTTON_RIGHT,true)
			fixture.mouse(MOUSE_BUTTON_RIGHT,false)
		match tick:
			4, 90: fixture.mouse(MOUSE_BUTTON_LEFT,true)
			49, 130: fixture.mouse(MOUSE_BUTTON_LEFT,false)
			52: fixture.mouse(MOUSE_BUTTON_RIGHT,true)
			54: fixture.mouse(MOUSE_BUTTON_RIGHT,false)
			140: fixture.key(KEY_ALT,true)
			143: fixture.key(KEY_ALT,false)
			160:
				airborne = p.flip_state=="AIRBORNE"
				blocked_shots = p.shots
				blocked_specials = p.special_shots
				p.look_by(Vector2(8,-3))
				fixture.mouse(MOUSE_BUTTON_LEFT,true)
				fixture.mouse(MOUSE_BUTTON_RIGHT,true)
			162:
				fixture.mouse(MOUSE_BUTTON_LEFT,false)
				fixture.mouse(MOUSE_BUTTON_RIGHT,false)
				check(airborne and p.shots==blocked_shots and p.special_shots==blocked_specials,tag+" airborne attack block")
			300:
				# Lighter characters can already have needed a real rescue after a body hit.
				if not edge:
					fixture.key(KEY_A,false)
					fixture.key(KEY_D,false)
					turn = 0
					p.position.x = p.bridge_width*.5-.08
					p.position.y = p.floor_height(p.position.x)+.02
					p.velocity.x = 4.0
		await fixture.ticks(1)
		peak_projectiles = maxi(peak_projectiles,p.projectiles.size())
		if shift_pressed:
			fixture.key(KEY_SHIFT,false)
			shift_pressed = false
		if not edge and p.falling:
			hud.refresh()
			edge = p.can_clutch() and hud.balance.edge_side==1 and hud.clutch_prompt.visible
			fixture.key(KEY_SHIFT,true)
			shift_pressed = true
			rescue_tick = tick
		if not clutch.is_empty() and p.presentation.body.visible: seen_tps = true
		if tick-rescue_tick in [6,7]: await capture(tag+"-clutch-"+str(tick-rescue_tick))
		if tick in [6,7,67,68,161,162]:
			await capture(tag+"-"+str(tick))
	sampling = false
	last_frame = 0
	fixture.cleanup_world()
	hud.refresh()
	var live_effects := 0
	if is_instance_valid(p.presentation.effects):
		for effect in p.presentation.effects.get_children():
			if effect.visible: live_effects += 1
	check(p.active and p.elapsed>=10.0 and p.shots>0 and p.special_shots==1,tag+" both attack releases")
	check(p.flip_landings==1 and edge and seen_tps and p.rescues==1 and clutch.get("x")==0.0 and clutch.get("seconds")==1.0,tag+" flip landing and physical edge rescue")
	check(not p.presentation.body.visible and not hud.clutch_prompt.visible and not hud.balance.get_global_rect().has_point(hud.size*.5),tag+" FPS HUD restored with clear reticle")
	check(p.projectiles.is_empty() and live_effects==0,tag+" effects drained")
	timings.sort()
	var n := timings.size()
	rows[tag] = {"primary":p.shots,"special":p.special_shots,"contacts":contacts,"landings":p.flip_landings,"rescues":p.rescues,"edge":edge,"tps":seen_tps,"tick":roundi(p.elapsed*60),"projectile_peak":peak_projectiles,"effect_peak":p.presentation.peak_effects,"remaining":p.projectiles.size()+live_effects,"frames":n,"p50_us":timings[(n-1)/2] if n else 0,"p95_us":timings[floori((n-1)*.95)] if n else 0}
	print("CE08 RUN ",tag," ",JSON.stringify(rows[tag]))
	# Use the same R return as a player. The world and its graphics/audio owners survive.
	fixture.key(KEY_R,true)
	await fixture.ticks(1)
	fixture.key(KEY_R,false)
	await fixture.ticks(2)
	check(ui.state=="LOBBY" and not hud.visible,tag+" returned to lobby")


func run() -> void:
	if OS.has_feature("web") and not ProjectSettings.load_resource_pack("/index.pck", false):
		push_error("CE08 release pack mount failed")
		return
	if OS.has_feature("windows") and OS.has_environment("G005_CAPTURE_DIR"):
		capture_dir = OS.get_environment("G005_CAPTURE_DIR")
		var appdata := OS.get_environment("APPDATA").replace("\\","/").simplify_path()
		var pack := OS.get_executable_path().get_base_dir().path_join("candidate.pck")
		if appdata.is_empty() or not OS.get_user_data_dir().simplify_path().begins_with(appdata+"/") or not ProjectSettings.load_resource_pack(pack,false):
			push_error("Expected private Windows profile and candidate pack")
			get_tree().quit(2)
			return
	fixture = load("res://harness/runner_smoke.gd").new()
	fixture.tree = get_tree()
	for base in BASES:
		for dose in DOSES: await exercise(base,dose)
	for base in BASES:
		check(rows[base+"-HASTE_ELIXIR"].primary>rows[base+"-base"].primary,base+" faster fire")
	var result := {"cases":rows,"failures":Array(failures)}
	print("CE08 INTEGRATION ",JSON.stringify(result))
	if OS.has_feature("web"):
		JavaScriptBridge.eval("window.__ce08Result="+JSON.stringify(result))
	else:
		for error in failures: push_error(error)
		if failures.is_empty() and DisplayServer.get_name()!="headless": get_tree().root.close_requested.emit()
		else: get_tree().quit(0 if failures.is_empty() else 1)
