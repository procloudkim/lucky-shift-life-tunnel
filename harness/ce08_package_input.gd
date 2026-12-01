extends Node


func _ready() -> void:
	run.call_deferred()


func key(pressed: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = KEY_R
	event.keycode = KEY_R
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func run() -> void:
	var appdata := OS.get_environment("APPDATA").replace("\\","/").simplify_path()
	var save := OS.get_user_data_dir().simplify_path()
	var pack := OS.get_executable_path().get_base_dir().path_join("candidate.pck")
	if OS.has_feature("web"):
		pack = "/index.pck"
	elif appdata.is_empty() or not save.begins_with(appdata + "/"):
		push_error("Expected a private Windows profile")
		get_tree().quit(2)
		return
	if "--no-desktop-input" not in OS.get_cmdline_user_args() or not ProjectSettings.load_resource_pack(pack, false):
		push_error("Expected isolated save and packaged candidate before loading any game scene")
		get_tree().quit(2)
		return
	print("CE08 PRIVATE SAVE ",save)
	if "--save-conflict-only" in OS.get_cmdline_user_args():
		var save_conflict = load("res://harness/save_conflict_smoke.gd").new()
		var save_failures: PackedStringArray = await save_conflict.run(get_tree())
		if not save_failures.is_empty():
			for failure in save_failures: push_error(failure)
			get_tree().quit(1)
		elif OS.has_feature("web"):
			JavaScriptBridge.get_interface("window").__packagedInputPassed = true
		else:
			get_tree().quit()
		return
	var session = load("res://scripts/core/economy_service.gd").new("user://ce08-native.json")
	var failures := await check_taps_and_aim(session)
	if not failures.is_empty():
		for failure in failures: push_error(failure)
		get_tree().quit(1)
		return
	var game = load("res://scenes/main.tscn").instantiate()
	game.auto_start = false
	get_tree().root.add_child(game)
	var ui = game.get_node("UI")
	session.rng.seed = 260816
	session.begin_draft()
	session.selected = "wanderer_ember_assault"
	ui.open_lobby(session)
	if DisplayServer.get_name() != "headless":
		# Change the selection before its first draw, as a rapid reroll can do.
		session.selected = "mage_ember_assault"
		ui.lobby.bind(session, true)
		for base in ["knight", "mage", "hunter", "bomber", "wanderer"]:
			session.selected = base + "_ember_assault"
			ui.lobby.bind(session, true)
			for i in 4: await RenderingServer.frame_post_draw
			var weapon: String = session.chronicle.catalog[session.selected].weapon
			if not game.warmed_weapons.has(weapon):
				push_error("Missing lobby warmup for " + weapon)
				get_tree().quit(1)
				return
		var count: int = game.combat_materials.size()
		ui.lobby.reroll_button.pressed.emit()
		session.selected = "wanderer_ember_assault"
		ui.lobby.bind(session, true)
		await get_tree().process_frame
		if game.warmed_weapons.size() != 5 or game.combat_materials.size() != count or not game.find_children("*", "SubViewport", false, false).is_empty():
			push_error("Repeated lobby warmup or temporary viewport survived")
			get_tree().quit(1)
			return
		print("LOBBY WARMUP 5 weapons, repeated draw reused, temporary viewports=0")
	for i in 4: await get_tree().process_frame
	print("CE08 NATIVE LOBBY ",ui.state)
	var lobby: bool = ui.state=="LOBBY" and ui.lobby.cells.size()==60
	key(true)
	await get_tree().physics_frame
	key(false)
	for i in 3: await get_tree().physics_frame
	if not lobby or ui.state!="RUNNING":
		push_error("Packaged lobby or R start failed")
		get_tree().quit(1)
		return
	print("CE08 NATIVE RUNNING ",game.player.profile.weapon)
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_LEFT
	button.pressed = true
	Input.parse_input_event(button)
	Input.flush_buffered_events()
	for i in 8: await get_tree().physics_frame
	button.pressed = false
	Input.parse_input_event(button)
	Input.flush_buffered_events()
	var fired: bool = game.player.shots>0 and ui.hud.visible and ui.hud.skill.glyph==game.player.profile.weapon
	print("CE08 NATIVE FIRE ",game.player.shots)
	key(true)
	await get_tree().physics_frame
	key(false)
	var ok: bool = fired and ui.state=="LOBBY"
	if not ok:
		push_error("Packaged attack or return to lobby failed")
		get_tree().quit(1)
		return
	for i in 4: await get_tree().process_frame
	print("CE08 PACKAGED INPUT PASS ", DisplayServer.get_name(), " / ", RenderingServer.get_video_adapter_name())
	if OS.has_feature("web"):
		JavaScriptBridge.get_interface("window").__packagedInputPassed = true
	elif DisplayServer.get_name() == "headless":
		get_tree().quit()
	else:
		get_tree().root.close_requested.emit()


func check_taps_and_aim(session) -> PackedStringArray:
	# Load the test scripts only after the release pack supplies their gameplay dependencies.
	var taps = load("res://harness/ce01_cases.gd").new()
	taps.f = load("res://harness/runner_smoke.gd").new()
	taps.f.tree = get_tree()
	taps.f.economy = session
	await taps.short_taps()
	taps.f.cleanup_world()
	var aim = load("res://harness/ce03_cases.gd").new()
	aim.standalone = false
	aim.fixture = taps.f
	add_child(aim)
	await aim.pickup_aim()
	taps.f.cleanup_world()
	var bombs = load("res://harness/ce04_cases.gd").new()
	bombs.standalone = false
	bombs.fixture = taps.f
	add_child(bombs)
	await bombs.remote_clicks()
	taps.f.cleanup_world()
	var failures: PackedStringArray = taps.f.failures + aim.failures + bombs.failures
	bombs.free()
	if taps.checks < 5 or aim.checks < 8:
		failures.append("Incomplete short-tap or 15 m aim checks")
	print("PACKAGED TAP/AIM checks=", taps.checks, "+", aim.checks, " failures=", failures.size())
	aim.free()
	return failures
