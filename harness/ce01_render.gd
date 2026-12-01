extends Node
const Course := preload("res://scenes/main.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
const Hazard := preload("res://scripts/level/tunnel_hazard.gd")

var level
var ui
var p
var enemies := []
var events := []
var busy := false

func _ready() -> void:
	if not OS.has_feature("web"):
		get_tree().quit(2)
		return
	level = Course.instantiate()
	level.auto_start = false
	level.spawn_seed_override = 260816
	add_child(level)
	ui = level.get_node("UI")
	var session := Economy.new("user://ce01-render.json")
	session.begin_draft()
	session.selected = "hunter_ember_assault"
	ui.open_lobby(session)
	await RenderingServer.frame_post_draw
	var center: Vector2 = ui.lobby.start_button.get_global_rect().get_center()
	JavaScriptBridge.eval("window.__ce01Start="+JSON.stringify([center.x,center.y]))

func _process(_delta: float) -> void:
	if busy or ui == null or ui.state != "RUNNING": return
	if p == null:
		p = level.player
		p.set_physics_process(false)
		level.set_physics_process(false)
		for hazard in level.hazards.get_children(): hazard.free()
		for pickup in level.pickups.get_children(): pickup.free()
		JavaScriptBridge.eval("window.__ce01Ready=true")
	var command: String = JavaScriptBridge.eval("window.__ce01Command || ''")
	if command.is_empty(): return
	JavaScriptBridge.eval("window.__ce01Command=''")
	busy = true
	if command == "shutdown": shutdown()
	else: capture_case(JSON.parse_string(command))

func button(index: MouseButton, down: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = index
	event.pressed = down
	Input.parse_input_event(event)
	Input.flush_buffered_events()

func record(shot: Dictionary) -> void:
	var sight: Control = ui.hud.find_child("Reticle",true,false)
	var center := sight.get_global_rect().get_center()
	var projected: Vector2 = p.camera.unproject_position(shot.end)
	var contacts := []
	for contact in shot.contacts:
		var mark: Vector2 = p.camera.unproject_position(contact.point)
		contacts.append({"grazed":contact.get("grazed",false),"reticle_px":center.distance_to(mark),"region":contact.get("region",""),"shattered":contact.shattered,"point":str(contact.point)})
	events.append({"action":shot.action,"time":shot.time,"contacts":contacts,"wall":shot.wall,
		"reticle_px":center.distance_to(projected),"commit_muzzle":str(shot.muzzle),"hud":sight.is_visible_in_tree(),
		"tps":p.presentation.body.visible,"camera_yaw":p.camera.rotation.y,"aim":str(p.aim),"size":shot.size,"recoil":shot.recoil_impulse})

	if shot.contacts.size() == 1 and shot.contacts[0].shattered:
		var source: Node3D = level.shard_models[shot.contacts[0].role == "swarm"]
		var mesh: MeshInstance3D = source.find_children("*","MeshInstance3D",true,false)[0]
		var cloud: Node3D = level.scenery.get_child(-1)
		var shared := 0
		for fragment in cloud.get_children():
			var pieces := fragment.find_children("*","MeshInstance3D",true,false)
			if not pieces.is_empty() and pieces[0].mesh == mesh.mesh and pieces[0].get_active_material(0) == mesh.get_active_material(0):
				shared += 1
		events.back().shared_fragments = shared

func capture_case(request: Dictionary) -> void:
	Engine.max_fps = int(request.cap)
	var kind: String = request.kind
	for enemy in enemies:
		if is_instance_valid(enemy): enemy.free()
	enemies.clear()
	events.clear()
	p.start_run(level.economy.profile_for("hunter_ember_assault"))
	p.position = Vector3(0,.03,0)
	for index in 2:
		var enemy := Hazard.new()
		if index == 1: enemy.kind = "armored"
		var offset := 2.6 if kind == "miss" else (1.1 if kind == "right" else (-1.1 if kind == "left" else 0.0))
		enemy.position = Vector3(offset,1.7 if index == 1 else .625,-6.0-index*3)
		if kind == "special" and index == 0: enemy.position.z -= 1.5
		if kind == "swarm": enemy.position.z += 2.5
		if kind == "body": enemy.rotation.y = PI*.5
		level.hazards.add_child(enemy)
		if kind == "kill": enemy.hp = 1
		enemy.tunnel = level
		if kind == "swarm": enemy.runner = p
		enemies.append(enemy)
	var wall: StaticBody3D
	if kind == "wall":
		wall = StaticBody3D.new()
		wall.collision_layer = 1
		wall.position = Vector3(0,1.5,-3)
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(3,3,.3)
		shape.shape = box
		wall.add_child(shape)
		var prop := preload("res://scripts/level/asset_visual.gd").new()
		prop.asset_path = "res://assets/prop/gate.glb"
		prop.fit_size = box.size
		wall.add_child(prop)
		level.add_child(wall)
	if kind == "haste": p.apply_doping("HASTE_ELIXIR")
	if kind == "titan": p.apply_doping("TITAN_HEART")
	if kind in ["tps","tps_center"]:
		p.apply_doping("INVINCIBLE_STAR")
		p.set_physics_process(true)
		for tick in 12: await get_tree().physics_frame
		p.set_physics_process(false)
	await get_tree().physics_frame
	await get_tree().physics_frame
	await RenderingServer.frame_post_draw
	# Fixed hand inputs. Neither target transforms nor hit-region coordinates feed aiming.
	var motion := InputEventMouseMotion.new()
	var dx := -22 if kind == "body" else (95 if kind=="right" else (-95 if kind=="left" else 0))
	if kind in ["tps","tps_center"]: dx = -26
	var dy := int({"tps":16,"tps_center":-30}.get(kind,90))
	motion.relative = Vector2(dx,dy)
	Input.parse_input_event(motion)
	Input.flush_buffered_events()
	var observed: Vector2 = p.aim
	p.attack_resolved.connect(record)
	p.set_physics_process(true)
	var trigger := MOUSE_BUTTON_RIGHT if kind == "special" else MOUSE_BUTTON_LEFT
	button(trigger,true)
	var samples := []
	var images := []
	var last := Time.get_ticks_usec()
	var count := 70 if kind == "swarm" else (32 if kind == "haste" else 18)
	for frame in count:
		await RenderingServer.frame_post_draw
		if frame == 1 and kind != "haste": button(trigger,false)
		var now := Time.get_ticks_usec()
		var effects := 0
		if is_instance_valid(p.presentation.effects):
			for fx in p.presentation.effects.get_children():
				if not fx.visible: continue
				effects += 1
				if events.is_empty() or fx.result.attack_id != p.attack_serial or events.back().has("muzzle_px"): continue
				var verts: PackedVector3Array = fx.geometry.surface_get_arrays(0)[Mesh.ARRAY_VERTEX]
				var start: Vector3 = fx.to_global((verts[0]+verts[1])*.5)
				var tip: Vector3 = p.presentation.bow_muzzle()
				var sight: Control = ui.hud.find_child("Reticle",true,false)
				events.back().drawn_end_px = sight.get_global_rect().get_center().distance_to(p.camera.unproject_position(fx.result.end))
				events.back().muzzle_m = start.distance_to(tip)
				events.back().muzzle_px = p.camera.unproject_position(start).distance_to(p.camera.unproject_position(tip))
		var head_bend := 0.0
		var phase := "gone"
		if is_instance_valid(enemies[0]):
			head_bend = enemies[0].neck.quaternion.angle_to(Quaternion.IDENTITY)
			phase = enemies[0].swarm_state
		samples.append({"frame":frame,"ms":(now-last)/1000.0,"effects":effects,"tps":p.presentation.body.visible,
			"swarm":phase,"neck_rad":head_bend,"weapon_x":p.presentation.weapon.position.x,"shots":events.size()})
		last = now
		if frame in [0,1,3,5,8,9,10,11,12,15] or (kind=="swarm" and frame%10==0):
			images.append(Marshalls.raw_to_base64(get_viewport().get_texture().get_image().save_png_to_buffer()))
	button(trigger,false)
	p.set_physics_process(false)
	p.attack_resolved.disconnect(record)
	if is_instance_valid(wall): wall.free()
	var result := {"kind":kind,"cap":request.cap,"events":events,"samples":samples,"images":images,
		"motion":[dx,dy],"aim":[observed.x,observed.y],"attack_interval":p.attack_interval,"peak_effects":p.presentation.peak_effects}
	JavaScriptBridge.eval("window.__ce01Result="+JSON.stringify(result))
	busy = false

func shutdown() -> void:
	level.queue_free()
	level = null
	p = null
	enemies.clear()
	for frame in 15: await get_tree().process_frame
	get_tree().auto_accept_quit = true
	JavaScriptBridge.eval("window.__ce01Cleanup=true")
