extends RefCounted

const Player := preload("res://scripts/player/player.gd")
const PlayerScene := preload("res://scenes/player.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
const Visual := preload("res://scripts/player/player_visual.gd")
const KNIGHT := "knight_ember_assault"
const MAGE := "mage_ember_assault"
const WANDERER := "wanderer_ember_assault"
var tree: SceneTree
var world: Node3D
var economy: Economy
var directory: String
var failures: PackedStringArray = []
var _visual_cache: Array[Resource] = []
var _cache_checked := false

class Target extends StaticBody3D:
	var hits := 0
	var damage := 0.0
	var hp := 10000.0
	var last_kind := ""
	func receive_hit(amount: float, kind: String, _contact: Dictionary = {}) -> Dictionary:
		if hp <= 0.0 or not is_finite(amount) or amount < 0.0:
			return {"hp_lost": 0.0, "shattered": false}
		var previous_hp := hp
		hits += 1
		damage += amount
		hp = maxf(0.0, hp - amount)
		last_kind = kind
		if hp == 0.0:
			collision_layer = 0
		return {"hp_lost": previous_hp - hp, "shattered": hp == 0.0}


func expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


func run(scene_tree: SceneTree) -> PackedStringArray:
	tree = scene_tree
	directory = "user://tunnel-02-smoke-%d" % OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	economy = Economy.new(directory.path_join("base.json"))
	await check_binding()
	await check_balance()
	await check_failure()
	await check_clutch(KEY_SHIFT, false)
	await check_grace_limits()
	await check_attacks()
	await check_shared_speed()
	cleanup_world()
	for file in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	return failures


func make_world(width: float) -> void:
	# Keep engine-loaded source scenes alive across isolated test worlds.
	# This avoids reimporting the same licensed GLB for every numeric probe.
	if not _cache_checked:
		_cache_checked = true
		var manifest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/MANIFEST.json"))
		for entry in manifest.assets:
			var path := "res://"+str(entry.path)
			if path.ends_with(".glb") and ResourceLoader.exists(path): _visual_cache.append(load(path))
	cleanup_world()
	world = Node3D.new()
	tree.root.add_child(world)
	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	floor_body.position = Vector3(0, -0.5, -900)
	var shape := BoxShape3D.new()
	shape.size = Vector3(width, 1, 2000)
	var collider := CollisionShape3D.new()
	collider.shape = shape
	floor_body.add_child(collider)
	world.add_child(floor_body)


func cleanup_world() -> void:
	for code in [KEY_A, KEY_D, KEY_LEFT, KEY_RIGHT, KEY_SPACE, KEY_SHIFT, KEY_ALT]:
		key(code, false)
	mouse(MOUSE_BUTTON_LEFT, false)
	mouse(MOUSE_BUTTON_RIGHT, false)
	if is_instance_valid(world):
		world.free()
	world = null


func spawn(profile: Dictionary, width: float = 8.0) -> Player:
	var player := PlayerScene.instantiate() as Player
	player.bridge_width = width
	player.position.y = 0.02
	expect(player.start_run(profile) == OK, "A final Chronicle profile must start the runner")
	world.add_child(player)
	return player


func target(at: Vector3, hp: float = 10000.0) -> Target:
	var dummy := Target.new()
	dummy.position = at
	dummy.collision_layer = 2
	dummy.collision_mask = 0
	dummy.hp = hp
	var shape := BoxShape3D.new()
	shape.size = Vector3(0.6, 1.8, 0.6)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	dummy.add_child(collision)
	world.add_child(dummy)
	return dummy


# Stationary combat fixtures disable the runner's physics processing.
static func fire_and_resolve(player: Player) -> void:
	player.fire_weapon()
	while player.swing != null: player._step_blade(1.0/60.0)
	while not player.projectiles.is_empty(): player._step_projectiles(1.0/60.0)


func ticks(count: int) -> void:
	for index in count:
		await tree.physics_frame
		await tree.create_timer(0.0, false, true).timeout


func key(code: int, pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = code
	event.keycode = code
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func mouse(button: int, pressed: bool) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func check_binding() -> void:
	make_world(100.0)
	var player := spawn(economy.profile_for(KNIGHT), 100.0)
	for id in economy.chronicle.catalog:
		var card := economy.profile_for(id)
		expect(player.start_run(card) == OK and player.profile == card, "All 60 final profiles must bind without applying buffs twice")
		expect(player.presentation.weapon_id == card.weapon_id and player.presentation.weapon_type == card.weapon, "All five weapon families and 60 weapon identities must bind")
		expect(player.presentation.element_color == Visual.ELEMENT_COLORS[card.element], "All four elements must bind the correct accent")
		expect(player.presentation.weapon.find_child("RightHand", true, false) != null and player.presentation.weapon.find_child("LeftHand", true, false) != null, "Each weapon must expose both hands")
		expect(is_equal_approx(player.grace_seconds, 0.35 if card.base == "wanderer" else 0.25), "Only wanderer receives the 0.1s grace bonus")
	expect(player.start_run({}) == ERR_INVALID_DATA, "Invalid stats must not replace the live profile")
	var model_node = player.get_node("Presentation/BodyPivot/Model")
	expect(model_node.asset_path == "res://assets/char/philipp.glb", "Third-person visuals must bind the manifest character")
	if FileAccess.file_exists("res://assets/char/philipp.glb"):
		expect(is_instance_valid(model_node.model) and model_node.model.find_children("*", "MeshInstance3D", true, false).size() > 0, "Available PHILIPP must actually instantiate, not only keep a path")
		print("TUNNEL-02 visuals: PHILIPP model instantiated; 60 weapon IDs, 5 silhouettes and 4 element colors checked")
	else:
		expect(model_node.using_fallback and is_instance_valid(model_node.model) and model_node.model.find_children("*", "MeshInstance3D", true, false).size() > 0, "Public clone must render a procedural full-body fallback")
		print("TUNNEL-02 visuals: public source clone uses a renderable procedural character")
	await ticks(1)


func check_balance() -> void:
	make_world(100.0)
	var heavy := spawn(economy.profile_for(KNIGHT), 100.0)
	var light := spawn(economy.profile_for(MAGE), 100.0)
	await ticks(2)
	var measured_start := heavy.elapsed
	heavy.apply_knockback(4.0)
	light.apply_knockback(4.0)
	await ticks(60)
	expect(absf(heavy.elapsed - measured_start - 1.0) < 0.000001, "Measurement must cover exactly 60 physics ticks")
	expect(light.global_position.x > heavy.global_position.x * 1.5 and heavy.global_position.x > 0.1, "Mass/balance resistance must change real Tilt + Knockback displacement")
	print("TUNNEL-02 balance: knight %.3fm, mage %.3fm after equal impulse + 1s periodic tilt" % [heavy.global_position.x, light.global_position.x])
	make_world(100.0)
	var player := spawn(economy.profile_for(KNIGHT), 100.0)
	player.tilt_acceleration = 0.0
	key(KEY_LEFT, true)
	await ticks(30)
	key(KEY_LEFT, false)
	var left_speed := player.velocity.x
	expect(player.global_position.x < -0.1, "Left arrow must restore balance towards the left")
	key(KEY_D, true)
	await ticks(45)
	key(KEY_D, false)
	expect(player.velocity.x > 0.0 and player.velocity.x > left_speed, "D must reverse lateral momentum")
	key(KEY_A, true)
	expect(Input.get_axis("strafe_left", "strafe_right") == -1.0, "A must map to balance left")
	key(KEY_A, false)
	key(KEY_RIGHT, true)
	expect(Input.get_axis("strafe_left", "strafe_right") == 1.0, "Right arrow must map to balance right")
	key(KEY_RIGHT, false)


func check_failure() -> void:
	make_world(8.0)
	var run := Economy.new(directory.path_join("failure.json"))
	expect(run.begin_draft() == OK, "Failure fixture must draft")
	run.selected = KNIGHT
	expect(run.begin_run() == OK, "Failure fixture must enter a run")
	var player := spawn(run.character)
	var failed_events := [0]
	player.run_failed.connect(func(_reason): failed_events[0] += 1; run.finish_run(false))
	for index in 360:
		await ticks(1)
		if player.failed:
			break
	expect(player.failed and not player.active and player.global_position.y < -player.fall_depth, "No-input runner must leave the usable bridge and die below the fall line")
	expect(not run.active and run.chronicle.data.hall.is_empty(), "Fall failure must not unlock a character or give EXP")
	await ticks(5)
	expect(failed_events[0] == 1, "Run Failed must be emitted exactly once")
	print("TUNNEL-02 idle fall: failed at %.3fs, x=%.3f y=%.3f, no reward" % [player.elapsed, player.global_position.x, player.global_position.y])


func check_clutch(code: int, use_mouse: bool) -> void:
	make_world(4.0)
	var player := spawn(economy.profile_for(KNIGHT), 4.0)
	player.tilt_acceleration = 0.0
	player.global_position.x = 2.08
	player.cooldown_left = 2.0
	var victim := target(Vector3(0, 0.9, -3.0), 100.0)
	await ticks(1)
	await ticks(14)
	expect(absf(player.fall_elapsed - 14.0 / 60.0) < 0.00001, "Fixture must reach the last in-window physics tick")
	if use_mouse:
		mouse(MOUSE_BUTTON_RIGHT, true)
	else:
		key(code, true)
	await ticks(1)
	if use_mouse:
		mouse(MOUSE_BUTTON_RIGHT, false)
	else:
		key(code, false)
	expect(player.rescues == 1 and absf(player.global_position.x) < 0.01 and not player.falling, "Shift at 0.25s must return to X=0")
	expect(player.cooldown_left == 0.0 and is_equal_approx(player.third_person_left, 1.0), "Clutch must reset cooldown and enter exactly 1s of third person")
	expect(player.shots == 0 and victim.hp <= 0.0 and victim.last_kind == "clutch", "Clutch must shatter nearby targets and Shift must not fire the normal weapon")
	await ticks(12)
	expect(player.presentation.body.visible and player.camera.position.z > 4.0 and not player.presentation.weapon.visible, "Zoom-out must expose the full body and hide the first-person weapon")
	var body_origin: Vector3 = player.presentation.body.global_position
	expect(player.camera.is_position_in_frustum(body_origin + Vector3(0, 0.1, 0)) and player.camera.is_position_in_frustum(body_origin + Vector3(0, 1.8, 0)), "Third-person framing must include both feet and head")
	await ticks(48)
	await tree.create_timer(0.0, false).timeout
	expect(player.third_person_left < 0.000001 and player.camera.position.distance_to(Vector3(0, 1.55, 0)) < 0.001 and not player.presentation.body.visible, "The camera must return to first person after 60 ticks")
	print("TUNNEL-02 clutch: %s accepted at 0.250s; x=0, cooldown=0, shockwave kill, full-body framing and 1.000s return checked" % ("RMB" if use_mouse else ("Shift" if code == KEY_SHIFT else "Space")))


func check_grace_limits() -> void:
	for fixture in [[KNIGHT, 16, false], [WANDERER, 20, true], [WANDERER, 22, false]]:
		make_world(4.0)
		var player := spawn(economy.profile_for(fixture[0]), 4.0)
		player.tilt_acceleration = 0.0
		player.global_position.x = 2.08
		await ticks(1 + fixture[1])
		key(KEY_SHIFT, true)
		await ticks(1)
		key(KEY_SHIFT, false)
		expect((player.rescues == 1) == fixture[2], "Default and wanderer grace windows must accept only their exact time range")
	make_world(4.0)
	var edge := spawn(economy.profile_for(KNIGHT), 4.0)
	edge.tilt_acceleration = 0.0
	edge.global_position.x = 1.8
	edge.cooldown_left = 2.0
	await ticks(1)
	key(KEY_SHIFT, true)
	await ticks(1)
	key(KEY_SHIFT, false)
	expect(edge.rescues == 1 and absf(edge.global_position.x) < 0.01, "Dangerous edge before departure must permit a clutch even during cooldown")
	print("TUNNEL-02 grace: 0.25s default / 0.35s wanderer boundary and late-input rejection checked")


func check_attacks() -> void:
	make_world(20.0)
	var player := spawn(economy.profile_for(KNIGHT), 20.0)
	player.tilt_acceleration = 0.0
	var first := target(Vector3(0, 0.9, -1.8))
	var second := target(Vector3(0, 0.9, -3.5))
	await ticks(2)
	key(KEY_SHIFT, true)
	await ticks(1)
	key(KEY_SHIFT, false)
	expect(player.dash_left == 0.0 and player.cooldown_left == 0.0 and player.rescues == 0, "Safe-ground Shift must not grant dash or immunity")
	expect(first.hits == 0 and second.hits == 0 and not player.try_shift(), "Invalid clutch must cause no damage")
	make_world(20.0)
	var walker := spawn(economy.profile_for(KNIGHT), 20.0)
	walker.tilt_acceleration = 0.0
	var blocker := target(Vector3(-0.05, 0.9, -1.2))
	blocker.set_meta("contact_damage", 15.0)
	for tick in 20:
		await ticks(1)
		if walker.health < float(walker.profile.health):
			break
	expect(is_equal_approx(walker.health, float(walker.profile.health) - 15.0) and walker.velocity.x > 0.0, "Physical enemy collision must apply contact damage and mass-weighted knockback")
	for base in ["knight", "mage", "hunter", "bomber", "wanderer"]:
		make_world(30.0)
		var shooter := spawn(economy.profile_for(base + "_ember_assault"), 30.0)
		shooter.tilt_acceleration = 0.0
		var victim := target(Vector3(0, 0.9, -2.0))
		victim.set_meta("element", "sky")
		victim.set_meta("role", "armored")
		await ticks(2)
		mouse(MOUSE_BUTTON_LEFT, true)
		await ticks(1)
		mouse(MOUSE_BUTTON_LEFT, false)
		while shooter.swing != null or not shooter.projectiles.is_empty(): await ticks(1)
		expect(shooter.shots == 1 and victim.damage > 0.0 and absf(shooter.velocity.x) > 0.0, "Every base weapon must damage a physical target and impart lateral recoil")
		var damage_by_base := {"knight": 90.0, "mage": 40.8, "hunter": 18.0, "bomber": 147.0, "wanderer": 63.0}
		expect(is_equal_approx(victim.damage, damage_by_base[base]), "Physical attack damage must include the character's element and enemy-role affinities")
		await tree.create_timer(0.0, false).timeout
		expect(shooter.presentation.recoil > 0.0, "Firing must animate the first-person weapon")
	print("TUNNEL-02 combat: five LMB attacks/recoil, invalid safe Shift and physical contact checked")


func check_shared_speed() -> void:
	make_world(200.0)
	var boosted := Economy.new(directory.path_join("boosted.json"))
	var saved := boosted.chronicle.data.duplicate(true)
	saved.legacy_bonuses.speed = 50.0
	expect(boosted.chronicle.save(saved) == OK, "Shared speed fixture must persist through Chronicle")
	boosted = Economy.new(boosted.chronicle.path)
	expect(boosted.begin_draft() == OK, "Buffed run must draft after reload")
	boosted.selected = KNIGHT
	expect(boosted.begin_run() == OK, "Buffed final stats must be snapshotted by begin_run")
	var normal := spawn(economy.profile_for(KNIGHT), 200.0)
	var fast := spawn(boosted.character, 200.0)
	normal.tilt_acceleration = 0.0
	fast.tilt_acceleration = 0.0
	await ticks(2)
	var initial_normal := normal.global_position.z
	var initial_fast := fast.global_position.z
	mouse(MOUSE_BUTTON_LEFT, true)
	await ticks(240)
	mouse(MOUSE_BUTTON_LEFT, false)
	var normal_distance := initial_normal - normal.global_position.z
	var fast_distance := initial_fast - fast.global_position.z
	expect(absf(fast_distance / normal_distance - 1.5) < 0.001 and is_equal_approx(fast.profile.interval, normal.profile.interval / 1.5), "Persisted common speed must multiply travel and divide the attack interval by the same factor")
	expect(normal.shots == 8 and fast.shots == 12, "In 4 real physics seconds +50% shared speed must produce 8 -> 12 attacks")
	print("TUNNEL-02 shared +50%%: 4s travel %.3f -> %.3fm, LMB shots %d -> %d, interval %.6f -> %.6fs" % [normal_distance, fast_distance, normal.shots, fast.shots, normal.profile.interval, fast.profile.interval])
	boosted.finish_run(false)
