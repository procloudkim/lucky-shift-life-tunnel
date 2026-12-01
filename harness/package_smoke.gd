extends SceneTree

func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var failures: PackedStringArray = []
	var unused_sky := "res://assets/env/sky.gdshader"
	if FileAccess.file_exists(unused_sky) or ResourceLoader.exists(unused_sky):
		failures.append("Release includes the unused original sky shader: " + unused_sky)
	for path in ["res://scripts/core/character_catalog.gd", "res://scripts/core/chronicle_store.gd", "res://scripts/items/doping_pickup.gd", "res://scripts/audio/sfx_gen.gd", "res://assets/char/philipp.glb", "res://assets/prop/deck.glb", "res://assets/char/hands.glb", "res://assets/prop/blade.glb", "res://assets/prop/staff.glb", "res://assets/prop/bow.glb", "res://assets/prop/launcher.glb", "res://assets/prop/rift.glb", "res://assets/prop/elixir.glb", "res://assets/prop/chalice.glb", "res://assets/prop/heart.glb", "res://assets/prop/anchor.glb", "res://assets/prop/arch.glb", "res://assets/prop/pillar.glb", "res://assets/prop/rail.glb", "res://assets/prop/lamp.glb", "res://assets/prop/shard.glb", "res://assets/env/abyss_rock.glb"]:
		if not ResourceLoader.exists(path):
			failures.append("Missing packaged resource: " + path)
	for path in ["res://scripts/player/attack_visual.gd", "res://scripts/ui/fate_overlay.gd", "res://scripts/level/doping_spawn.gd", "res://scripts/player/character_appearance.gd", "res://scripts/ui/character_preview.gd"]:
		if not ResourceLoader.exists(path): failures.append("Missing packaged resource: " + path)
	for base in ["knight", "mage", "hunter", "bomber", "wanderer"]:
		if not ResourceLoader.exists("res://assets/prop/armor_%s.glb" % base): failures.append("Missing armor kit: " + base)
	for kind in ["swarm", "armored", "occluder"]:
		if not ResourceLoader.exists("res://assets/char/enemy_%s.glb" % kind): failures.append("Missing monster: " + kind)
	for path in ["res://assets/prop/ce02/ART-d28b2af017ca4749/Weapons/gLTF/Shield_2_A.glb", "res://assets/prop/ce02/ART-0d85c325588b4441/SC 1/Textures/Spark.png", "res://assets/prop/ce02/ART-e5b2a061a4614fa9/DUNGEON EXPORT/gLTF/Other/Crystal_1.glb"]:
		if not ResourceLoader.exists(path): failures.append("Missing licensed combat resource: "+path)
	for action in ["fire","special","flip","dash"]:
		if not InputMap.has_action(action): failures.append("Missing combat input: "+action)
	if ResourceLoader.exists("res://harness/ce08_integration.gd"): failures.append("Release includes a QA fixture")
	var course = load("res://scenes/main.tscn").instantiate()
	course.auto_start = false
	root.add_child(course)
	await process_frame
	if course.length != 1440.0 or course.tiles.size() != 122 or course.tiles[0].visual.using_fallback:
		failures.append("Release must contain the real Life Tunnel assets")
	if course.get_node("UI/Root/Lobby").cells.size() != 60:
		failures.append("Release lobby must contain the 60-character collection")
	if not course.has_signal("fate_offered") or not course.has_node("UI/Root/Fate"):
		failures.append("Release must include the Fate offer state and UI")
	var directory := "user://fate-package-%d" % OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	var economy = load("res://scripts/core/economy_service.gd").new(directory.path_join("chronicle.json"))
	var ui = course.get_node("UI")
	ui.open_lobby(economy)
	ui.start_selected()
	course.player.position = Vector3(0, 0.03, -1324.8)
	course.player.receive_contact(100000, 0)
	if ui.state != "FATE" or course.status != "fate_offer": failures.append("Packaged late death must offer revival")
	ui.fate.accept_button.pressed.emit()
	if ui.state != "RUNNING" or not economy.fate_used or course.player.position.x != 0 or course.player.third_person_left != 1.0:
		failures.append("Packaged Fate acceptance must persist and revive")
	course.free()
	for name in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(name))
	DirAccess.remove_absolute(directory)
	await process_frame
	for failure in failures:
		push_error(failure)
	print("TUNNEL-05 release PCK: %d failures; dynamic scripts, actual licensed visuals, 1440m course and 60-card UI checked" % failures.size())
	quit(0 if failures.is_empty() else 1)
