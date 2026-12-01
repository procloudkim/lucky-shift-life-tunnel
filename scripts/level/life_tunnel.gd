extends Node3D

signal run_completed(result: Dictionary)
signal run_failed(reason: String)
signal settlement_failed(error: int)
signal fate_offered
signal fate_revived(awakening: Dictionary, source: String)
const Economy := preload("res://scripts/core/economy_service.gd")
const Player := preload("res://scripts/player/player.gd")
const PlayerScene := preload("res://scenes/player.tscn")
const AttackVisual := preload("res://scripts/player/attack_visual.gd")
const Asset := preload("res://scripts/level/asset_visual.gd")
const Hazard := preload("res://scripts/level/tunnel_hazard.gd")
const Pickup := preload("res://scripts/items/doping_pickup.gd")
const COURSE_METRES := 1440.0
# Forward metres and signed fractions of the full bridge width, grouped by encounter.
const MIDDLE_WAVES := [
	[[492, "armored", .15], [502, "occluder", -.25]],
	[[527, "swarm", .22], [535, "armored", -.15]],
	[[554, "swarm", -.22], [564, "occluder", .25], [571, "armored", -.15]],
	[[581, "swarm", -.12], [582.5, "swarm", 0], [584, "swarm", .12]],
	[[633, "armored", -.15], [643, "occluder", .25]],
	[[660, "armored", -.15], [667, "swarm", .22], [676, "armored", .15]],
	[[699, "armored", .15], [709, "occluder", -.25], [718, "armored", -.15]],
	[[728, "swarm", .12], [729.5, "swarm", 0], [731, "swarm", -.12]],
	[[770, "swarm", .22], [780, "occluder", -.25], [787, "armored", .15]],
	[[801, "armored", -.15], [808, "swarm", .22]],
	[[836, "swarm", -.22], [846, "occluder", .25], [853, "armored", -.15]],
	[[867, "swarm", -.22], [875, "armored", .15]],
	[[898, "armored", .15], [908, "occluder", -.25]],
]
@export var auto_start := true
@export var length := COURSE_METRES
@export var width_max := 12.0
@export var width_min := 4.8
const Spawns := preload("res://scripts/level/doping_spawn.gd")
@export var spawn_seed_override := -1
var run_seed := 0
var fate_rng := RandomNumberGenerator.new()
var fate_checked := false
var fate_seconds := 0.0
var fate_reason := ""
var spawn_plan: Array[Dictionary] = []
const TILE_LENGTH := 12.0
# Include the camera orbit, end of each tile, and lamp/shadow reach beyond visible meshes.
const TILT_TILES_EACH_SIDE := ceili(Asset.VISIBILITY_METRES / TILE_LENGTH) + 2

var economy: Economy
var player: Player
var tilt_angle := 0.0
var status := "idle"
var last_error := OK
var completion_metrics := {}
var sections_seen := {}
var pickups_collected := {}
var kills := 0
var tiles: Array[Dictionary] = []
var floor_body: StaticBody3D
var floor_shape: ConcavePolygonShape3D
var floor_shapes: Dictionary = {}
var floor_faces := PackedVector3Array()
var shard_models: Dictionary[bool, Node3D] = {}
var combat_materials: Array[StandardMaterial3D] = []
var warmed_weapons: Dictionary[String, bool] = {}
var _launcher_frames := {}
var warm_view: SubViewport
var software_renderer := false
var environment: Environment
@onready var track: Node3D = $Track
@onready var hazards: Node3D = $Hazards
@onready var pickups: Node3D = $Pickups
@onready var scenery: Node3D = $Scenery
@onready var gate: Area3D = $GoalGate

var progress: float:
	get: return clampf(-player.global_position.z / length, 0.0, 1.0) if player != null else 0.0
var section_index: int:
	get: return _section_at(-player.global_position.z) if player != null else 0


func _section_at(distance: float) -> int:
	return clampi(floori(distance * 3.0 / length), 0, 2)


func width_at(distance: float) -> float:
	var d := clampf(distance / length, 0.0, 1.0)
	return width_max - (width_max - width_min) * pow(d, 1.3)


func height_at(x: float) -> float:
	return -x * tan(tilt_angle)


func _ready() -> void:
	preload("res://scripts/level/windows_lobby_shaders.gd").install()
	process_physics_priority = -20
	get_tree().root.title = "LUCKY SHIFT: LIFE TUNNEL"
	var adapter := RenderingServer.get_video_adapter_name()
	var low_render_requested := "--low-render" in OS.get_cmdline_user_args()
	if OS.has_feature("web"):
		var web_adapter = JavaScriptBridge.eval("""(() => {
			const gl = document.getElementById('canvas')?.getContext('webgl2');
			const info = gl?.getExtension('WEBGL_debug_renderer_info');
			return info ? gl.getParameter(info.UNMASKED_RENDERER_WEBGL) : '';
		})()""")
		if web_adapter is String and not web_adapter.is_empty():
			adapter = web_adapter
		low_render_requested = low_render_requested or bool(JavaScriptBridge.eval(
			"new URLSearchParams(window.location.search).get('low') === '1'"))
	adapter = adapter.to_lower()
	software_renderer = ["llvmpipe", "swiftshader", "softpipe", "microsoft basic render driver", "gdi generic"].any(
		func(marker: String) -> bool: return marker in adapter)
	if software_renderer:
		get_viewport().scaling_3d_scale = 0.375
	if software_renderer or low_render_requested:
		# Skip the directional shadow pass while keeping the scene lighting and HUD.
		$Sun.shadow_enabled = false
	_setup_environment()
	_build_track()
	_build_encounters()
	_build_gate()
	if DisplayServer.get_name() != "headless":
		_prepare_shards()
	gate.body_entered.connect(_gate_entered)
	if auto_start:
		$UI.open_lobby.call_deferred()


func start_run(session: Economy, shared_audio: Player.Audio = null, book_id: String = "") -> Error:
	if player != null or status != "idle":
		return ERR_BUSY
	if not session.active or not book_id.is_empty():
		var result := session.begin_run(book_id)
		if result != OK:
			return result
	economy = session
	_build_pickups()
	fate_rng.seed = run_seed ^ 0xFA7E09
	fate_checked = false
	fate_seconds = 0.0
	fate_reason = ""
	player = PlayerScene.instantiate() as Player
	player.position = Vector3(0, 0.03, 0)
	player.bridge_floor = floor_body
	var result := player.start_run(session.character, run_seed)
	if result != OK:
		player.free()
		player = null
		return result
	player.sfx = shared_audio
	_share_launcher_frames(player.get_node("Presentation"), session.character)
	add_child(player)
	player.run_failed.connect(_failed)
	player.advanced.connect(_after_advance)
	for hazard in hazards.get_children():
		hazard.runner = player
	status = "running"
	_sync_world()
	return OK


func _setup_environment() -> void:
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var atmosphere := ProceduralSkyMaterial.new()
	atmosphere.sky_top_color = Color("#141b40")
	atmosphere.sky_horizon_color = Color("#b97266")
	atmosphere.ground_bottom_color = Color("#080e25")
	atmosphere.ground_horizon_color = Color("#684a70")
	atmosphere.sky_curve = 0.22
	atmosphere.ground_curve = 0.3
	sky.sky_material = atmosphere
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color(0.56, 0.57, 0.8)
	environment.ambient_light_energy = 0.65
	environment.fog_enabled = true
	environment.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	environment.fog_light_color = Color(0.18, 0.15, 0.28)
	environment.fog_sky_affect = 0.08
	environment.fog_density = 0.025
	environment.fog_height = -6.0
	environment.fog_height_density = 0.08
	environment.fog_depth_begin = 8.0
	environment.fog_depth_end = 32.0
	$WorldEnvironment.environment = environment


func _asset(parent: Node3D, path: String, at: Vector3, fit: Vector3, top: bool = false) -> Node3D:
	var visual := Asset.new()
	visual.asset_path = path
	visual.fit_size = fit
	visual.align_top = top
	visual.position = at
	parent.add_child(visual)
	# Static bridge props follow their parent transform without an animation callback.
	visual.set_process(false)
	return visual


func _build_track() -> void:
	floor_body = StaticBody3D.new()
	floor_body.collision_layer = 1
	floor_body.collision_mask = 4
	track.add_child(floor_body)
	# A single continuous collider avoids render-dependent ordering of overlapping decks.
	for segment in range(-1, ceili(length / TILE_LENGTH) + 1):
		var start := segment * TILE_LENGTH
		var end := start + TILE_LENGTH
		var a := Vector3(-width_at(start) * 0.5, 0, -start)
		var b := Vector3(width_at(start) * 0.5, 0, -start)
		var c := Vector3(width_at(end) * 0.5, 0, -end)
		var d := Vector3(-width_at(end) * 0.5, 0, -end)
		var down := Vector3(0, -0.6, 0)
		_floor_quad(a, b, c, d)
		_floor_quad(d + down, c + down, b + down, a + down)
		_floor_quad(a, d, d + down, a + down)
		_floor_quad(c, b, b + down, c + down)
		if segment == -1: _floor_quad(b, a, a + down, b + down)
		if segment == ceili(length / TILE_LENGTH): _floor_quad(d, c, c + down, d + down)
	_set_floor_projection(1.0)
	for index in range(-1, ceili(length / TILE_LENGTH) + 1):
		var distance := (index + 0.5) * TILE_LENGTH
		var width := width_at(distance)
		var pivot := Node3D.new()
		pivot.position.z = -distance
		track.add_child(pivot)
		var visual := _asset(pivot, "res://assets/prop/deck.glb", Vector3.ZERO, Vector3(width, 0.6, TILE_LENGTH + 0.16), true)
		tiles.append({"pivot": pivot, "visual": visual, "width": width})
		if index < 0:
			continue
		for side in [-1.0, 1.0]:
			var edge: float = side * (width * 0.5 + 0.45)
			var rail := _asset(pivot, "res://assets/prop/rail.glb", Vector3(edge, 0.05, 0), Vector3(10.8, 1.15, 0.22))
			rail.rotation.y = PI / 2
			_asset(pivot, "res://assets/prop/pillar.glb", Vector3(edge + side * 0.35, -1.5, -5.5), Vector3(0.85, 5.4, 1.0))
			if index % 2 == 0:
				_asset(pivot, "res://assets/prop/lamp.glb", Vector3(edge, 1.7, -5.5), Vector3(0.8, 1.2, 0.8))
				var light := OmniLight3D.new()
				light.position = Vector3(edge, 2.2, -5.5)
				light.light_color = Color("#ffba68")
				light.light_energy = 2.4
				light.omni_range = 8.0
				light.light_cull_mask &= ~Asset.UNLIT_ENEMY_LAYER
				pivot.add_child(light)
			if index % 4 == 0:
				_asset(scenery, "res://assets/env/abyss_rock.glb", Vector3(side * 18, -18.0 + float(index % 3) * 3, -distance), Vector3(18, 22, 20))
				_asset(scenery, "res://assets/env/marsh_hut.glb", Vector3(side * 20, -1, -distance - 8), Vector3(10, 13, 11))
				_asset(scenery, "res://assets/env/woodland.glb", Vector3(side * 15, -10, -distance + 9), Vector3(7, 17, 7))
		if index % 4 == 0:
			_asset(pivot, "res://assets/prop/arch.glb", Vector3(0, 3.4, -5.5), Vector3(width + 2.6, 3.6, 2.4))



func _floor_quad(a: Vector3, b: Vector3, c: Vector3, d: Vector3) -> void:
	floor_faces.append_array(PackedVector3Array([a, c, b, a, d, c]))


func _spawn_hazard(kind: String, x: float, distance: float, element: String) -> void:
	var hazard := Hazard.new()
	hazard.kind = kind
	hazard.element = element
	hazard.tunnel = self
	hazard.position = Vector3(x, 0, -distance)
	hazard.destroyed.connect(_on_hazard_destroyed)
	hazards.add_child(hazard)
	if hazard.guard != null:
		hazard.guard.anticipate_first_push = _section_at(distance) == 1
	hazard.position.y = hazard.height * 0.5


func _on_hazard_destroyed(_kind: String, player_kill: bool) -> void:
	kills += 1
	if status == "running" and player_kill:
		player.credit_kill(section_index == 1)


func _build_encounters() -> void:
	var elements := ["ember", "sky", "abyss", "radiance"]
	var wave := 0
	var middle_built := false
	for distance in range(60, int(length - 24.0), 36):
		var section := _section_at(distance)
		var width := width_at(distance)
		var side := 1.0 if wave % 2 == 0 else -1.0
		if section == 0:
			for lane in [-1.3, 0.0, 1.3]:
				_spawn_hazard("swarm", lane, distance, elements[wave % 4])
		elif section == 1:
			if not middle_built:
				for index in MIDDLE_WAVES.size():
					for slot in MIDDLE_WAVES[index]:
						var at := float(slot[0]) * length / COURSE_METRES
						var role: String = slot[1]
						var offset := 1 if role == "swarm" else (2 if role == "occluder" else 0)
						_spawn_hazard(role, float(slot[2]) * width_at(at), at, elements[(wave + index + offset) % 4])
				middle_built = true
		else:
			_spawn_hazard("armored", side * 0.25, distance, elements[wave % 4])
			_spawn_hazard("swarm", -side * 1.1, distance + 4.0, elements[(wave + 1) % 4])
			_spawn_hazard("occluder", side * width * 0.22, distance + 11.0, elements[(wave + 2) % 4])
		wave += 1


func _build_pickups() -> void:
	for item in pickups.get_children(): item.free()
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	run_seed = spawn_seed_override if spawn_seed_override >= 0 else int(rng.randi())
	var waves: Array = []
	for hazard in hazards.get_children(): waves.append({"kind": hazard.kind, "distance": -hazard.position.z})
	spawn_plan = Spawns.generate(run_seed, length, waves)
	for entry in spawn_plan:
		var pickup := Pickup.new()
		pickup.kind = entry.kind
		pickup.position = Vector3(entry.x, 1, -entry.distance)
		pickup.collected.connect(_collected)
		pickups.add_child(pickup)


func _prepare_shards() -> void:
	var library := Node3D.new()
	library.hide()
	scenery.add_child(library)
	for swarm: bool in [false, true]:
		var visual := Asset.new()
		visual.asset_path = "res://assets/prop/shard.glb"
		visual.fit_size = Vector3(.12, .15, .65)
		if swarm: visual.tint = Color(.20, .13, .16)
		library.add_child(visual)
		visual.set_process(false)
		shard_models[swarm] = visual.model


func _share_launcher_frames(visuals, profile: Dictionary) -> void:
	if profile.weapon != "launcher" or DisplayServer.get_name() == "headless":
		return
	if _launcher_frames.is_empty():
		_launcher_frames = AttackVisual.bake_launcher_frames()
	visuals.launcher_frames = _launcher_frames.duplicate()


func warm_combat_visuals(profile: Dictionary) -> void:
	if profile.is_empty() or shard_models.is_empty():
		return
	if warm_view != null:
		if warm_view.name == StringName(profile.weapon): return
		cancel_visual_warmup()
	if warmed_weapons.has(profile.weapon): return
	# Compatibility drivers prepare some materials on first draw. Use the actual course
	# lighting in a temporary viewport, with all sample geometry behind the lobby camera.
	var view := SubViewport.new()
	view.name = profile.weapon
	warm_view = view
	view.size = Vector2i(64, 64)
	view.world_3d = get_world_3d()
	# The intermediate 3D target selects a different tonemapping shader on Compatibility.
	view.scaling_3d_scale = get_viewport().scaling_3d_scale
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	# Keep the sample lit by the course environment, outside the playable bridge.
	# Only the final rail pass needs real course geometry in the camera frustum.
	var at := Vector3.BACK * (Asset.VISIBILITY_METRES + 40.0)
	# Draw the actual viewmodel, rescue ring and landing mark without spawning a runner.
	var shell := PlayerScene.instantiate()
	var visuals = shell.get_node("Presentation")
	shell.remove_child(visuals)
	shell.free()
	visuals.position = at
	view.add_child(visuals)
	_share_launcher_frames(visuals, profile)
	visuals.configure(profile)
	visuals.body.show()
	visuals.model.barrier.show()
	visuals.flash.show()
	visuals.burst("clutch")
	visuals.show_footfall(true, at + Vector3.UP * .1, Vector3.UP)
	var eye: Camera3D = visuals.camera
	eye.position = Vector3(0, 2.6, 4.3)
	eye.rotation.x = -.16
	eye.far = 8.0
	eye.make_current()
	visuals.weapon.position = Vector3(.45, -.4, -1.1)
	for hazard in hazards.get_children():
		if hazard.guard != null:
			# The live guard hides its core until the first close encounter.
			var core: Node3D = hazard.guard.core_model.model.duplicate(0)
			view.add_child(core)
			core.position += at + Vector3(1.2, .95, 0)
			break
	for hazard in hazards.get_children():
		if hazard.laser != null and hazard.laser.guide != null:
			var guide: MeshInstance3D = hazard.laser.guide.duplicate(0)
			guide.top_level = false
			view.add_child(guide)
			guide.position = at + Vector3(-.9, 1.1, .2)
			guide.scale = Vector3(4, 4, 1)
			guide.show()
			break
	var trace := AttackVisual.new()
	view.add_child(trace)
	var start := at + Vector3(-.5, 1.4, 1)
	var end := at + Vector3(-.5, 1.4, -1)
	trace.setup({"weapon":"bow", "origin":start, "muzzle":start, "end":end, "direction":Vector3.FORWARD, "size":1.0,
		"route":[], "contacts":[{"point":end, "region":"guard", "normal":Vector3.BACK}], "blasts":[], "wall":false, "hit":true}, Color.WHITE)
	trace.set_process(false)
	for swarm: bool in shard_models:
		var shard := shard_models[swarm].duplicate(0) as Node3D
		view.add_child(shard)
		shard.position += at + Vector3(1 if swarm else -1, 1, 0)
	var lamp := OmniLight3D.new()
	lamp.position = at + Vector3.UP
	lamp.omni_range = 4.0
	lamp.hide()
	view.add_child(lamp)
	# Warm unlit, lit, and the rail seen when TPS returns to the bridge.
	var bridge_lamp: OmniLight3D
	var bridge_lamps := track.find_children("*", "OmniLight3D", true, false)
	if not bridge_lamps.is_empty(): bridge_lamp = bridge_lamps[0]
	for pass_index in (2 if bridge_lamp == null else 3):
		await RenderingServer.frame_post_draw
		if not is_instance_valid(view) or view.is_queued_for_deletion(): return
		if pass_index == 0:
			lamp.show()
		elif pass_index == 1 and bridge_lamp != null:
			var inward := Vector3.LEFT * signf(bridge_lamp.global_position.x)
			eye.global_position = bridge_lamp.global_position + inward * 2.0 + Vector3.BACK * 1.5
	combat_materials.append_array(trace.materials)
	combat_materials.append(visuals.glow)
	combat_materials.append(visuals.wave_material)
	combat_materials.append(visuals.foot_material)
	warmed_weapons[profile.weapon] = true
	cancel_visual_warmup()


func cancel_visual_warmup() -> void:
	if warm_view == null: return
	warm_view.render_target_update_mode = SubViewport.UPDATE_DISABLED
	warm_view.queue_free()
	warm_view = null


func _build_gate() -> void:
	gate.position = Vector3(0, 2.0, -length - 0.8)
	var shape := BoxShape3D.new()
	shape.size = Vector3(width_min, 6, 1.6)
	$GoalGate/CollisionShape3D.shape = shape
	_asset(scenery, "res://assets/prop/arch.glb", Vector3(0, 0, -length), Vector3(width_min + 3.0, 8.0, 2.0))
	var ring := TorusMesh.new()
	ring.inner_radius = 1.9
	ring.outer_radius = 2.15
	var portal := MeshInstance3D.new()
	portal.mesh = ring
	portal.position = Vector3(0, 2.0, -length)
	portal.rotation.x = PI / 2.0
	var material := StandardMaterial3D.new()
	material.albedo_color = Color(0.25, 1.0, 0.75)
	# The gate and guard core are closed opaque meshes and can share the armor pass.
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.emission_enabled = true
	material.emission = material.albedo_color
	portal.material_override = material
	scenery.add_child(portal)


func _collected(kind: String) -> void:
	pickups_collected[kind] = int(pickups_collected.get(kind, 0)) + 1


func _physics_process(delta: float) -> void:
	if status == "fate_offer":
		fate_seconds = maxf(0.0, fate_seconds - delta)
		if fate_seconds <= 0.000001:
			decline_fate()
	if status == "running":
		_sync_world()


func _set_floor_projection(projection: float) -> void:
	# Match the original float32 geometry scale exactly, without quantizing physics.
	var scale := Vector3(1.0 / projection, 1, 1)
	if not floor_shapes.has(scale.x):
		# Bound retained BVHs even when custom tilt parameters stop repeating.
		if floor_shapes.size() >= 128: floor_shapes.clear()
		var shape := ConcavePolygonShape3D.new()
		shape.set_faces(Transform3D(Basis.from_scale(scale), Vector3.ZERO) * floor_faces)
		floor_shapes[scale.x] = shape
	var next_shape: ConcavePolygonShape3D = floor_shapes[scale.x]
	# Keep the broadphase slot: replacing a CollisionShape node removes and re-adds it.
	if floor_shape == null:
		PhysicsServer3D.body_add_shape(floor_body.get_rid(), next_shape.get_rid())
	else:
		PhysicsServer3D.body_set_shape(floor_body.get_rid(), 0, next_shape.get_rid())
	floor_shape = next_shape


func _sync_world() -> void:
	var factor: float = [1.0, 1.05, 1.1][section_index]
	tilt_angle = asin(clampf(sin(player.elapsed * TAU / player.tilt_period) * player.tilt_acceleration * factor / player.gravity, -0.8, 0.8))
	player.sync_tunnel(width_at(-player.global_position.z), tilt_angle)
	var projection := cos(tilt_angle)
	floor_body.rotation.z = -tilt_angle
	_set_floor_projection(projection)
	floor_body.force_update_transform()
	# Tile zero is the approach deck at -6m. Collisions still cover the entire course.
	var center := floori(-player.position.z / TILE_LENGTH) + 1
	for index in range(maxi(0, center - TILT_TILES_EACH_SIDE), mini(tiles.size(), center + TILT_TILES_EACH_SIDE + 1)):
		var tile: Dictionary = tiles[index]
		tile.pivot.rotation.z = -tilt_angle
		tile.visual.scale.x = 1.0 / projection
	for pickup in pickups.get_children():
		pickup.position.y = height_at(pickup.position.x) + 1.0
		pickup.force_update_transform()
	var sight := float(player.profile.vision)
	for hazard in hazards.get_children():
		if not hazard.dead and hazard.kind == "occluder" and player.global_position.z > hazard.position.z and player.global_position.distance_to(hazard.position) < 18.0:
			sight *= 0.6
			break
	environment.fog_depth_begin = maxf(2.0, sight * 0.25)
	environment.fog_depth_end = sight
	environment.fog_density = 0.65 / sight
	player.camera.far = maxf(80.0, sight * 2.5)
	sections_seen[section_index] = true


func _after_advance() -> void:
	if status != "running":
		return
	player.sync_tunnel(width_at(-player.global_position.z), tilt_angle)
	sections_seen[section_index] = true
	if section_index != 1: player.end_combo_surge()
	_try_gate()


func _gate_entered(body: Node3D) -> void:
	if body == player:
		_try_gate()


func _try_gate() -> void:
	if status != "running" or player.failed or player.falling or progress < 1.0 or not gate.overlaps_body(player):
		return
	completion_metrics = {"time_seconds": player.elapsed, "health_ratio": player.health / float(player.profile.health), "rescues": player.rescues, "edge_seconds": player.edge_exposure_time, "mastery_flip": player.mastery_flip_recovered, "mastery_clutch": player.mastery_clutch}
	completion_metrics.combo_earned = player.best_combo >= 5
	player.active = false
	player.velocity = Vector3.ZERO
	player.clear_doping()
	player.reset_traits()
	player.reset_mastery()
	status = "reward_pending"
	settle_completion()


func settle_completion() -> void:
	if status != "reward_pending":
		return
	last_error = economy.finish_run(true, completion_metrics)
	if last_error == OK:
		status = "cleared"
		run_completed.emit(economy.last_result)
	else:
		settlement_failed.emit(last_error)
		if not has_settlement_conflict():
			push_error("Completion reward remains pending: %s" % error_string(last_error))


func _failed(reason: String) -> void:
	if status != "running":
		return
	fate_reason = reason
	if not fate_checked:
		fate_checked = true
		var chance := Economy.Chronicle.fate_offer_probability(progress)
		if chance > 0.0 and (fate_rng.randf() < chance or chance == 1.0):
			status = "fate_offer"
			fate_seconds = 5.0
			fate_offered.emit()
			return
	_end_failure(reason)


func _end_failure(reason: String) -> void:
	status = "failed"
	last_error = economy.finish_run(false, {"combo_earned": player.best_combo >= 5})
	run_failed.emit(reason)


func has_settlement_conflict() -> bool:
	return status == "reward_pending" and last_error == ERR_BUSY and economy.has_save_conflict()


func reset_run(reload_conflict: bool = false) -> Error:
	var pending := status == "reward_pending"
	if pending and (not reload_conflict or not has_settlement_conflict()):
		return ERR_BUSY
	if economy != null:
		economy.abandon_run()
		if pending:
			economy.reload_save()
	if is_instance_valid(player):
		player.active = false
		player.free()
	player = null
	for group in [hazards, pickups]:
		for child in group.get_children():
			child.free()
	status = "idle"
	fate_seconds = 0.0
	fate_checked = false
	last_error = OK
	tilt_angle = 0.0
	kills = 0
	completion_metrics.clear()
	sections_seen.clear()
	pickups_collected.clear()
	floor_body.rotation.z = 0.0
	_set_floor_projection(1.0)
	floor_body.force_update_transform()
	for tile in tiles:
		tile.pivot.rotation.z = 0.0
		tile.visual.scale.x = 1.0
	_build_encounters()
	$LobbyCamera.make_current()
	return OK




func _exit_tree() -> void:
	if environment != null:
		environment.sky = null
		$WorldEnvironment.environment = null
	environment = null
	tiles.clear()
	shard_models.clear()
	combat_materials.clear()
	warmed_weapons.clear()
	_launcher_frames.clear()
	floor_body = null
	floor_shape = null
	floor_shapes.clear()
	floor_faces.clear()
	player = null
	economy = null


func decline_fate() -> void:
	if status == "fate_offer":
		fate_seconds = 0.0
		_end_failure(fate_reason)


func accept_fate() -> Error:
	if status != "fate_offer" or fate_seconds <= 0.0:
		return ERR_UNAVAILABLE
	var receipt := economy.consume_fate_revive()
	if receipt.error != OK:
		return receipt.error
	var awakening := Economy.Chronicle.fate_awakening(fate_rng.randf())
	var distance := clampf(-player.global_position.z, 0.0, length)
	if awakening.id == "miracle":
		distance += Economy.Chronicle.fate_warp(distance, length)
	awakening.warp_m = distance + player.global_position.z
	player.revive_fate(awakening, distance)
	_sync_world()
	for hazard in hazards.get_children():
		if not hazard.dead and hazard.global_position.distance_to(player.global_position + Vector3(0, 0.9, 0)) <= player.shockwave_radius:
			hazard.shatter("fate")
	fate_seconds = 0.0
	status = "running"
	fate_revived.emit(awakening, str(receipt.source))
	return OK
