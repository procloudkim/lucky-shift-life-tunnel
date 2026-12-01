extends "web_course.gd"

# Release game code is mounted unchanged; this bootstrap observes real draws and a full run.
var trace_rows := []
var render_frames := 0
var render_first_usec := 0
var render_last_usec := 0
var render_steps: Array[int] = []
var observed_runner := 0
var trait_hits := 0
var trait_boosts := 0
var largest_bonus := 0.0

func prepare() -> void:
	Engine.max_fps = int(JavaScriptBridge.eval("window.__renderCap || 0"))
	if ui.state != "LOBBY": ui.return_to_lobby()
	# Seed only the lottery; the normal draw and three real rerolls still run in Economy.
	session.rng.seed = 1 # Normal candidate after three rerolls; no Shift-hit prerequisite in this course pilot.
	last_revive = {}
	tps_peak = 0.0

func _physics_process(delta: float) -> void:
	if course != null and course.player != null and observed_runner != course.player.get_instance_id():
		observed_runner = course.player.get_instance_id()
		course.player.attack_resolved.connect(_attack)
		course.player.advanced.connect(_trace)
	super._physics_process(delta)

func _attack(packet: Dictionary) -> void:
	if packet.hit: trait_hits += 1
	if packet.trait_bonus > 0: trait_boosts += 1
	largest_bonus = maxf(largest_bonus,packet.trait_bonus)

func snapshot() -> Dictionary:
	var state := super.snapshot()
	state.render_audit = {"frames":render_frames,"scale":get_viewport().scaling_3d_scale,"software":course.software_renderer,"shadow_mode":course.get_node("Sun").directional_shadow_mode,"fps":Engine.get_frames_per_second(),"active_seconds":(render_last_usec-render_first_usec)/1000000.0}
	state.rarity = {"selected":session.selected,"tier":session.profile_for(session.selected).rarity,"rerolls":session.rerolls_left,"hall":session.chronicle.data.hall.duplicate(true),"shared":session.chronicle.shared_bonuses(),"card":ui.lobby.rarity_label.text,"hidden_text":ui.lobby.cells[Economy.HIDDEN_ID].text,"hidden_tip":ui.lobby.cells[Economy.HIDDEN_ID].tooltip_text,"trait_hits":trait_hits,"trait_boosts":trait_boosts,"largest_bonus":largest_bonus,"result":session.last_result.duplicate(true)}
	if course.player != null:
		state.rarity.profile = course.player.profile.duplicate(true)
		state.rarity.hud = ui.hud.trait_icon.accessibility_description
	for pair in [["reroll_button",ui.lobby.reroll_button],["start_button",ui.lobby.start_button]]:
		var center: Vector2 = pair[1].get_global_rect().get_center()
		state[pair[0]] = [center.x,center.y]
	return state

func _tick() -> void:
	if course != null and course.status == "running":
		var now := Time.get_ticks_usec()
		if render_frames == 0: render_first_usec = now
		else: render_steps.append(now - render_last_usec)
		render_last_usec = now
		render_frames += 1
	if browser != null and course != null and not str(browser.__fateCommand).is_empty():
		var command: Dictionary = JSON.parse_string(str(browser.__fateCommand))
		if command.op == "checkpoint":
			browser.__fateCommand = ""
			get_tree().process_frame.disconnect(_tick)
			checkpoint.call_deferred()
			return
		if command.op == "fail":
			browser.__fateCommand = ""
			course.player.receive_contact(100000,0)
	super._tick()

func checkpoint() -> void:
	# Keep only this isolated test save so a new page must restore it from IndexedDB.
	course.queue_free(); course = null; ui = null; session = null
	last_revive.clear(); Course = null; Economy = null
	for frame in 15: await get_tree().process_frame
	get_tree().auto_accept_quit = true
	browser.__fateCleanup = true
	browser = null

func _trace() -> void:
	var p = course.player
	var body = course.floor_body
	var actual: Transform3D = PhysicsServer3D.body_get_state(body.get_rid(),PhysicsServer3D.BODY_STATE_TRANSFORM)
	trace_rows.append({"n":trace_rows.size()+1,"p":[p.position.x,p.position.y,p.position.z],"v":[p.velocity.x,p.velocity.y,p.velocity.z],"aim":[p.aim.x,p.aim.y],"axis":Input.get_axis("strafe_left","strafe_right"),"fire":Input.is_action_pressed("fire"),"dash":Input.is_action_pressed("dash"),"tilt":course.tilt_angle,"floor_server":actual.basis.get_euler().z,"floor_node":body.global_rotation.z,"shots":p.shots})
	if course.status == "cleared":
		browser.__trace = JSON.stringify(trace_rows)
		browser.__renderSteps = JSON.stringify(render_steps)
		p.active = false
