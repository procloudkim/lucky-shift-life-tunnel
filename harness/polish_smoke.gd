extends RefCounted

const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
var failures: PackedStringArray = []


func expect(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)


func run(tree: SceneTree) -> PackedStringArray:
	var fixture := Fixture.new()
	fixture.tree = tree
	var directory := "user://master-polish-%d" % OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	fixture.economy = Economy.new(directory.path_join("visual.json"))
	fixture.make_world(100)
	var player = fixture.spawn(fixture.economy.profile_for("knight_ember_assault"), 100)
	player.set_physics_process(false)
	player.set_process(false)
	var tops := []
	for base in ["knight", "mage", "hunter", "bomber", "wanderer"]:
		player.start_run(fixture.economy.profile_for(base + "_ember_assault"))
		player.presentation.animate(0, 0, Vector2.ZERO, 0, 0, 0)
		var top := INF
		for mesh in player.presentation.weapon.find_children("*", "MeshInstance3D", true, false):
			if not mesh.visible:
				continue
			var box: AABB = mesh.get_aabb()
			for corner in 8:
				var point: Vector2 = player.camera.unproject_position(mesh.to_global(box.get_endpoint(corner)))
				top = minf(top, point.y / tree.root.get_visible_rect().size.y)
		tops.append(top)
		expect(top > 0.55, "Weapon must leave the top 55 percent of playfield clear: " + base)
	var sniper := preload("res://scripts/level/tunnel_hazard.gd").new()
	sniper.kind = "occluder"
	sniper.position = Vector3(0, 1.8, -35)
	sniper.runner = player
	fixture.world.add_child(sniper)
	sniper.set_physics_process(false)
	player.profile.vision = 60.0
	var attack_clock: float = sniper._attack_left
	sniper._physics_process(0.1)
	expect(sniper._attack_left == attack_clock, "Vision buffs must never expand enemy attack range")
	sniper.free()
	player.bridge_width = 8.0
	player.position.x = 3.8
	expect(player.try_shift(), "Clutch must activate at the existing cliff edge")
	expect(absf(player.position.x) < 0.000001 and player.third_person_left == 1.0 and player.cooldown_left == 0, "Polish must preserve clutch physics")
	player.presentation.animate(0, 0, Vector2.ZERO, 1, 3.8, 0)
	expect(player.camera.fov == 104 and player.presentation.wave.visible and player.presentation.wave_kind == "clutch", "Clutch FOV and world shockwave must start together")
	expect(player.sfx.chime_time == 0 and player.sfx.burst_time == 0, "Clutch chime and impact must start together")
	player.apply_doping("HASTE_ELIXIR")
	player.fire_weapon()
	var fast_pitch: float = player.sfx.shot_pitch
	player.clear_doping()
	player.fire_weapon()
	expect(fast_pitch > player.sfx.shot_pitch, "Haste must raise the rapid-fire tone")
	player.apply_doping("INVINCIBLE_STAR")
	player.position.x = 4.2
	player.velocity.x = 5.0
	player._star_guard()
	player._process(0)
	expect(player.velocity.x < 0 and player.presentation.reflection_left > 0 and player.sfx.star_active, "Star reflection must flash, chime and enable fever audio")
	player.clear_doping()
	expect(not player.sfx.star_active, "Ending a run must clear fever audio")
	# The weapon sweep above ends on wanderer; select the blade fixture explicitly.
	player.start_run(fixture.economy.profile_for("knight_ember_assault"))
	player.apply_doping("TITAN_HEART")
	Fixture.fire_and_resolve(player)
	expect(player.presentation.last_attack.size == 3.0 and player.presentation.last_attack.blasts.size() == 1 and is_equal_approx(float(player.presentation.last_attack.blasts[0].radius), float(player.profile.range) * 1.5) and player.attack_size == 3.0, "Titan blade must show its actual attack centre/radius without changing attack-size math")
	player.sfx.star_active = true
	player.sfx.play_chime()
	player.sfx.play_shift(1.0)
	var energy := 0.0
	for frame in player.sfx.render_frames(8192):
		expect(is_finite(frame.x) and absf(frame.x) <= 0.8, "Combined procedural cues must remain finite and bounded")
		energy += frame.length_squared()
	expect(energy > 1.0 and not player.sfx.unlocked, "Headless synthesis must produce signal without opening a device")
	player.presentation.animate(1.0, 1.0, Vector2.ZERO, 0, 0, 0)
	expect(not player.presentation.wave.visible and player.camera.fov == 90 and player.presentation.recoil < 0.000001, "Transient effects and recoil must settle")
	fixture.cleanup_world()
	await fixture.check_clutch(KEY_SHIFT, false)
	failures.append_array(fixture.failures)
	fixture.cleanup_world()
	for name in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(name))
	DirAccess.remove_absolute(directory)
	print("MASTER-POLISH-06 feel: weapon top fractions %s; clutch FOV 104->90, 1s camera, shockwave/chime, 4 doping cues, bounded synth and Shift grace checked" % str(tops))
	return failures

