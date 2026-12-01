extends RefCounted

const Course := preload("res://scenes/main.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
const Chronicle := preload("res://scripts/core/chronicle_store.gd")
const Fixture := preload("res://harness/runner_smoke.gd")
const Pilot := preload("res://harness/tunnel_pilot.gd")
const Hazard := preload("res://scripts/level/tunnel_hazard.gd")
const Pickup := preload("res://scripts/items/doping_pickup.gd")
const Player := preload("res://scripts/player/player.gd")
var tree: SceneTree
var fixture: Fixture
var level
var directory: String
var failures: PackedStringArray = []


func expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


func run(scene_tree: SceneTree, full_course: bool = true) -> PackedStringArray:
	tree = scene_tree
	directory = "user://tunnel-03-smoke-%d" % OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	fixture = Fixture.new()
	fixture.tree = tree
	fixture.economy = Economy.new(directory.path_join("unit.json"))
	await check_width()
	await check_affinity()
	await check_haste()
	await check_star()
	await check_titan()
	await check_anchor()
	await check_pilot_detonation()
	failures.append_array(fixture.failures)
	fixture.cleanup_world()
	if full_course and failures.is_empty():
		await check_full_course()
	if is_instance_valid(level):
		level.free()
	fixture.cleanup_world()
	for file in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	return failures


func new_course(save_name: String, id: String = "knight_ember_guard"):
	var session := Economy.new(directory.path_join(save_name))
	expect(session.begin_draft() == OK, "Course must start with a valid Random draft")
	session.selected = id
	var course = Course.instantiate()
	course.auto_start = false
	course.spawn_seed_override = 260816
	tree.root.add_child(course)
	expect(course.start_run(session) == OK, "Course must bind Economy.begin_run and player.start_run")
	return course


func check_width() -> void:
	level = new_course("width.json")
	var expected := [12.0, 9.075891373117553, 4.8]
	for index in 3:
		var distance: float = [0.0, 720.0, 1440.0][index]
		level.player.position.z = -distance
		level.player.elapsed = 1.25
		level._sync_world()
		expect(absf(level.width_at(distance) - expected[index]) < 0.000001, "Width formula must match d=0/0.5/1 golden values")
		expect(is_equal_approx(level.player.bridge_width, expected[index]) and is_equal_approx(level.player.tilt_angle, level.tilt_angle), "Player bounds and tilt must synchronise with the actual tunnel")
		var tile: Dictionary = level.tiles[mini(index * 60, level.tiles.size() - 1)]
		expect(is_equal_approx(tile.pivot.rotation.z, -level.tilt_angle), "Deck visuals must retain the physical tilt")
		var actual: Transform3D = PhysicsServer3D.body_get_state(level.floor_body.get_rid(), PhysicsServer3D.BODY_STATE_TRANSFORM)
		expect(actual.is_equal_approx(level.floor_body.global_transform), "Floor collider must synchronise before the player query, without a render flush")
	for distance in [311.99, 312.0, 312.01, 335.99, 336.0, 336.01]:
		for x in [-0.4, 0.4]:
			var y: float = level.height_at(x)
			var query := PhysicsRayQueryParameters3D.create(Vector3(x, y + 1, -distance), Vector3(x, y - 1, -distance), 1)
			var hit: Dictionary = level.get_world_3d().direct_space_state.intersect_ray(query)
			expect(not hit.is_empty() and hit.collider == level.floor_body and absf(hit.position.y - y) < 0.00001 and hit.normal.y > 0.9, "312/336m seams must share one continuous upward collision surface")
	var outside := PhysicsRayQueryParameters3D.create(Vector3(7, 5, -312), Vector3(7, -5, -312), 1)
	expect(level.get_world_3d().direct_space_state.intersect_ray(outside).is_empty(), "Continuous floor must not extend invisibly beyond the bridge")
	# At a teleport destination the whole visible bridge must already match the collider.
	level.player.position.z = -720.0
	level.player.elapsed = 0.0
	level._sync_world()
	var previous := PackedFloat32Array()
	for tile in level.tiles: previous.append(tile.pivot.rotation.z)
	level.player.elapsed = 1.25
	level._sync_world()
	var updates := 0
	for index in level.tiles.size():
		var tile: Dictionary = level.tiles[index]
		if not is_equal_approx(tile.pivot.rotation.z, previous[index]): updates += 1
		if absf(tile.pivot.position.z - level.player.position.z) <= 132.0:
			expect(is_equal_approx(tile.pivot.rotation.z, -level.tilt_angle) and is_equal_approx(tile.visual.scale.x, 1.0 / cos(level.tilt_angle)), "Visible deck, rail and light pivot must have this tick's complete tilt")
	print("BRIDGE TILT changed=", updates, "/", level.tiles.size())
	expect(updates < 32, "Distant visual tiles must not enqueue per-tick transforms")
	var original_projection: float = cos(level.tilt_angle)
	var original_shape: ConcavePolygonShape3D = level.floor_shape
	var original_faces := original_shape.get_faces()
	level._set_floor_projection(original_projection)
	expect(level.floor_shape == original_shape, "Identical floor geometry must reuse its existing acceleration structure")
	level._set_floor_projection(original_projection + 0.000000000001)
	expect(level.floor_shape == original_shape, "Identical float32 transforms must share one exact cache key")
	for sample in 260:
		var projection := 0.75 + float(sample) / 2000.0
		level._set_floor_projection(projection)
		var exact: PackedVector3Array = Transform3D(Basis.from_scale(Vector3(1.0 / projection, 1, 1)), Vector3.ZERO) * level.floor_faces
		expect(level.floor_shape.get_faces() == exact, "Cached geometry must equal every original vertex, without rounding")
		expect(level.floor_shapes.size() <= 128, "Novel tilt values must not grow the geometry cache without a bound")
		expect(PhysicsServer3D.body_get_shape_count(level.floor_body.get_rid()) == 1 and PhysicsServer3D.body_get_shape(level.floor_body.get_rid(), 0) == level.floor_shape.get_rid(), "Cache turnover must preserve one live physics shape slot")
	expect(original_shape.get_faces() == original_faces, "Cache eviction and reuse must never mutate a retained shape")
	level._set_floor_projection(1.0)
	expect(level.floor_shape.get_faces() == level.floor_faces, "Lobby reset must restore the exact unprojected floor")
	level._sync_world()
	level.player.position = Vector3(0, 0.03, -720)
	await fixture.ticks(2)
	expect(absf(level.player.bridge_width - level.width_at(-level.player.position.z)) < 0.00001, "Post-movement bounds must match the current position every tick")
	expect(level.tiles.size() == 122 and level.hazards.get_child_count() > 80 and level.pickups.get_child_count() >= 12, "Full-size course must contain all three populated sections")
	var roles := {}
	for enemy in level.hazards.get_children():
		roles[enemy.get_meta("role")] = true
	expect(roles.size() == 3 and level.environment.fog_enabled and level.environment.sky != null, "Swarm, armor, occluder and fog/sky must be active")
	var first_deck = level.tiles[0].visual
	expect(first_deck.asset_path == "res://assets/prop/deck.glb", "Bridge visuals must bind the manifest asset")
	if FileAccess.file_exists("res://assets/prop/deck.glb"):
		expect(is_instance_valid(first_deck.model), "Local deck model must actually instantiate")
	else:
		expect(first_deck.using_fallback and is_instance_valid(first_deck.model) and first_deck.model.find_children("*", "MeshInstance3D", true, false).size() > 0, "Public clone must render procedural bridge geometry")
	expect(Chronicle.performance({"time_seconds": 10, "health_ratio": 1, "rescues": 0, "edge_seconds": 11}).is_empty(), "Impossible edge exposure must be rejected")
	print("TUNNEL-03 width: 12.000000 / 9.075891 / 4.800000m; 122 rotating decks, 3 threat roles and live bounds checked")
	level.free()
	level = null


func hazard(kind: String, at: Vector3, hp: float = -1.0) -> Hazard:
	var enemy := Hazard.new()
	enemy.kind = kind
	enemy.position = at
	fixture.world.add_child(enemy)
	enemy.set_physics_process(false)
	if hp > 0.0:
		enemy.hp = hp
		enemy.max_hp = hp
	return enemy


func check_affinity() -> void:
	var results := []
	for id in ["knight_ember_assault", "mage_ember_assault"]:
		fixture.make_world(100.0)
		var player := fixture.spawn(fixture.economy.profile_for(id), 100.0)
		player.tilt_acceleration = 0.0
		player.apply_doping("GRAVITY_ANCHOR")
		var armor := hazard("armored", Vector3(0, 1.7, -2.0))
		# Measure elemental affinity on an unguarded side.
		armor.rotation.y = PI
		armor.set_meta("contact_damage", 0.0)
		await fixture.ticks(2)
		fixture.mouse(MOUSE_BUTTON_LEFT, true)
		var start := player.elapsed
		var first_damage := 0.0
		for tick in 240:
			await fixture.ticks(1)
			if first_damage == 0.0 and armor.hp < armor.max_hp:
				first_damage = armor.max_hp - armor.hp
			if armor.dead:
				break
		fixture.mouse(MOUSE_BUTTON_LEFT, false)
		var count := player.shots
		var duration := player.elapsed - start
		expect(armor.dead, "Real armor must be destructible by both archetypes")
		expect(is_equal_approx(first_damage, 72.0 if id.begins_with("knight") else 32.64), "Damage must preserve the catalog's 1.2 vs 0.8 armor multipliers")
		results.append([count, duration])
	expect(results[0][0] == 3 and results[1][0] == 6 and results[0][1] < results[1][1], "Knight armor break time must beat mage with unchanged base stats")
	fixture.make_world(100.0)
	# The close-contact probe only needs a short, level deck under the shield.
	var floor_body: StaticBody3D = fixture.world.get_child(0)
	floor_body.position.z = -6.0
	floor_body.get_child(0).shape.size = Vector3(20,1,20)
	var runner := fixture.spawn(fixture.economy.profile_for("knight_ember_assault"), 100.0)
	runner.tilt_acceleration = 0.0
	var blocker := hazard("armored", Vector3(-0.05, 1.7, -1.2))
	blocker.runner = runner
	blocker.set_physics_process(true)
	for tick in 40:
		await fixture.ticks(1)
		if runner.health < float(runner.profile.health):
			break
	expect(runner.velocity.x > 6.0 and is_equal_approx(runner.health, float(runner.profile.health) - 22.0), "Unbroken armor collision must impart its stronger lateral impulse and damage")
	expect(blocker.get_meta("contact_impulse") == 10.0, "Armor impulse must reach the player's contact interface")
	print("TUNNEL-03 armor: knight %d hits / %.3fs, mage %d hits / %.3fs; collision vx=%.3f" % [results[0][0], results[0][1], results[1][0], results[1][1], runner.velocity.x])


func acquire(player: Player, kind: String) -> float:
	var item := Pickup.new()
	item.kind = kind
	item.position = player.global_position + Vector3(0, 1, -0.65)
	fixture.world.add_child(item)
	for tick in 20:
		await fixture.ticks(1)
		if player.has_doping(kind):
			break
	expect(player.has_doping(kind), "Physical Area3D pickup must apply " + kind)
	return player.elapsed + float(player.doping.get(kind, 0.0))


func wait_before_expiry(player: Player, expires: float) -> void:
	while player.elapsed < expires - 1.5 / 60.0 and player.active:
		await fixture.ticks(1)


func check_haste() -> void:
	fixture.make_world(200.0)
	var player := fixture.spawn(fixture.economy.profile_for("knight_ember_assault"), 200.0)
	player.tilt_acceleration = 0.0
	var original := player.profile.duplicate(true)
	var expires := await acquire(player, "HASTE_ELIXIR")
	var position := player.position.z
	fixture.mouse(MOUSE_BUTTON_LEFT, true)
	await fixture.ticks(120)
	fixture.mouse(MOUSE_BUTTON_LEFT, false)
	var distance := position - player.position.z
	expect(absf(distance - 21.28) < 0.01 and player.shots == 8, "Haste must yield 1.4x real travel and 1.8x attack rate")
	expect(is_equal_approx(player.attack_interval, 0.5 / 1.8), "Haste attack interval must compose with permanent stats")
	await wait_before_expiry(player, expires)
	expect(player.has_doping("HASTE_ELIXIR"), "Haste must remain active until its 8s boundary")
	await fixture.ticks(2)
	expect(not player.has_doping("HASTE_ELIXIR") and is_equal_approx(player.forward_speed, original.speed) and is_equal_approx(player.attack_interval, original.interval) and player.profile == original, "Haste expiration must restore stats without changing the permanent profile")
	print("TUNNEL-03 haste: 2s distance %.3fm, 8 shots, interval 0.277778s; 8s expiry restores profile" % distance)


func check_star() -> void:
	fixture.make_world(4.0)
	var player := fixture.spawn(fixture.economy.profile_for("knight_ember_assault"), 4.0)
	player.tilt_acceleration = 0.0
	var expires := await acquire(player, "INVINCIBLE_STAR")
	var health := player.health
	player.receive_contact(100000, 100)
	player.position.x = 2.1
	player.velocity.x = 10.0
	await fixture.ticks(1)
	expect(absf(player.position.x) <= 1.95 and player.velocity.x < 0.0 and not player.falling and player.health == health, "Star must reflect at the edge and reject all damage/knockback")
	player.position.x = 0.0
	player.velocity.x = 0.0
	var armor := hazard("armored", player.position + Vector3(0, 1.7, -1.5), 100000000.0)
	await fixture.ticks(15)
	expect(armor.dead and player.health == health and player.camera.position.z > 4.0, "Star body contact must instantly shatter arbitrary armor HP and show third person")
	await wait_before_expiry(player, expires)
	expect(player.has_doping("INVINCIBLE_STAR"), "Star must last five seconds")
	await fixture.ticks(2)
	player.receive_contact(1.0, 2.0)
	expect(not player.has_doping("INVINCIBLE_STAR") and player.health == health - 1.0, "Star expiry must remove damage immunity")
	player.position.x = 2.1
	await fixture.ticks(1)
	expect(player.falling, "Star expiry must remove fall guard")
	print("TUNNEL-03 star: edge reflection, invulnerability, 100M-HP contact shatter, third-person view and 5s expiry checked")


func check_titan() -> void:
	fixture.make_world(200.0)
	var player := fixture.spawn(fixture.economy.profile_for("hunter_ember_assault"), 200.0)
	player.tilt_acceleration = 0.0
	var primary := fixture.target(Vector3(0.5, 0.9, -3.0))
	primary.set_meta("role", "armored")
	primary.set_meta("element", "radiance")
	var secondary := fixture.target(Vector3(4, 0.9, -4.0))
	await fixture.ticks(2)
	player.fire_weapon()
	expect(primary.damage == 0.0 and secondary.damage == 0.0, "Normal projectile width must miss the off-axis armor")
	var expires := await acquire(player, "TITAN_HEART")
	player.fire_weapon()
	expect(player.attack_size == 3.0 and is_equal_approx(primary.damage, player.profile.damage) and is_equal_approx(secondary.damage, player.profile.damage), "Triple hit width must catch off-axis armor, explode and ignore affinity without tripling damage")
	await wait_before_expiry(player, expires)
	expect(player.has_doping("TITAN_HEART"), "Titan must last six seconds")
	await fixture.ticks(2)
	expect(player.attack_size == 1.0 and not player.has_doping("TITAN_HEART"), "Titan size must restore after expiry")
	print("TUNNEL-03 titan: 0.2 -> 0.6m hit width, splash reaches 4m-side target, damage unchanged; 6s expiry checked")


func check_anchor() -> void:
	fixture.make_world(200.0)
	var player := fixture.spawn(fixture.economy.profile_for("knight_ember_assault"), 200.0)
	var expires := await acquire(player, "GRAVITY_ANCHOR")
	var floor_body: Node3D = fixture.world.get_child(0)
	floor_body.rotation.z = -0.25
	player.sync_tunnel(200.0, 0.25)
	var start := player.position.x
	fixture.mouse(MOUSE_BUTTON_LEFT, true)
	while player.active and player.elapsed < expires - 1.5 / 60.0:
		player.apply_knockback(10.0)
		player.receive_contact(0.0, 10.0)
		await fixture.ticks(1)
	fixture.mouse(MOUSE_BUTTON_LEFT, false)
	var drift := absf(player.position.x - start)
	expect(player.has_doping("GRAVITY_ANCHOR") and drift < 0.000001 and player.shots > 10, "Anchor must prevent all tilt, collision and firing drift on a genuinely tilted floor")
	await fixture.ticks(2)
	player.apply_knockback(4.0)
	expect(not player.has_doping("GRAVITY_ANCHOR") and player.velocity.x > 0.0, "Anchor expiry must restore external impulses")
	player.apply_doping("HASTE_ELIXIR")
	player.start_run(fixture.economy.profile_for("knight_ember_assault"))
	expect(player.doping.is_empty(), "A new run must discard all temporary effects")
	print("TUNNEL-03 anchor: %.6fm lateral drift under tilted floor + recoil + impact; 10s expiry and next-run reset checked" % drift)


func check_pilot_detonation() -> void:
	fixture.make_world(100.0)
	var runner := fixture.spawn(fixture.economy.profile_for("bomber_ember_assault"), 100.0)
	runner.tilt_acceleration = 0.0
	var target := fixture.target(Vector3(0, 1.55, -12))
	var empty_group := Node3D.new()
	fixture.world.add_child(empty_group)
	# An attached charge needs no new aim target for its second press.
	var course := {"player": runner, "hazards": empty_group, "pickups": empty_group}
	var pilot := Pilot.new()
	await fixture.ticks(2)
	runner.fire_weapon(true)
	for tick in 90:
		if runner.bomb_armed: break
		await fixture.ticks(1)
	expect(runner.bomb_armed and runner.special_left > 0.0 and target.hits == 0, "Pilot fixture must start with a latched charge during throw cooldown")
	pilot.step(course)
	await fixture.ticks(1)
	expect(target.hits == 1 and not runner.bomb_armed and runner.special_shots == 1, "Pilot must detonate an armed charge on its next available press, even without a new target")
	print("CE08 pilot remote: hits=%d throws=%d armed=%s cooldown=%.3f" % [target.hits, runner.special_shots, runner.bomb_armed, runner.special_left])
	for action in ["fire", "special", "dash", "strafe_left", "strafe_right"]:
		Input.action_release(action)


func check_full_course() -> void:
	fixture.cleanup_world()
	level = new_course("full.json")
	var player: Player = level.player
	var visited := {}
	var pilot := Pilot.new()
	for frame in 14400:
		if level.status != "running":
			break
		pilot.step(level)
		await fixture.ticks(1)
		if not visited.has(level.section_index):
			visited[level.section_index] = true
			print("TUNNEL-03 course: section %d at %.3fs / %.1fm, health %.1f, kills %d" % [level.section_index + 1, player.elapsed, -player.position.z, player.health, level.kills])
	Input.action_release("fire")
	Input.action_release("strafe_left")
	Input.action_release("strafe_right")
	Input.action_release("dash")
	Input.action_release("special")
	expect(level.status == "cleared" and visited.size() == 3, "Real start-to-gate simulation must traverse all three sections without teleporting or changing physics")
	if level.status == "cleared":
		expect(level.progress == 1.0 and level.economy.last_result.new_unlock and level.economy.chronicle.data.hall.size() == 1, "The real goal must register Random clear in Chronicle exactly once")
		var metrics: Dictionary = level.economy.last_result.metrics
		expect(is_equal_approx(metrics.time_seconds, player.elapsed) and metrics.edge_seconds >= 0.0 and metrics.edge_seconds <= player.elapsed and metrics.rescues == player.rescues, "Goal telemetry must reach the canonical grade/reward function")
		expect(player.doping.is_empty() and not level.economy.active, "Completion must discard volatile buffs")
		var once: Dictionary = level.economy.chronicle.data.duplicate(true)
		level._try_gate()
		expect(level.economy.chronicle.data == once, "Repeated gate overlap must not duplicate rewards")
		var reloaded := Economy.new(level.economy.chronicle.path)
		expect(reloaded.chronicle.data.hall.size() == 1, "Goal reward must survive save reload")
		print("TUNNEL-03 full course PASS: %.3fs, %.3fm, health %.1f, rescues %d, edge %.3fs, kills %d, pickups %s; grade %s, persisted HoF + common buff" % [player.elapsed, -player.position.z, player.health, player.rescues, player.edge_exposure_time, level.kills, str(level.pickups_collected), level.economy.last_result.grade])
	else:
		print("TUNNEL-03 course FAILED: status=%s time=%.3f position=%s health=%.1f rescues=%d" % [level.status, player.elapsed, str(player.position), player.health, player.rescues])
	level.free()
	level = null
