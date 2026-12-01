extends Node

# Browser-only bootstrap mounts the unchanged release PCK; only death setup and observations are scripted.
var Course
var Economy
var course
var ui
var session
var browser
var last_revive := {}
var revive_count := 0
var directory := "user://web-fate-audit"
var real_save_hash := ""
var real_save_exists := false
var tps_peak := 0.0


func _ready() -> void:
	if not ProjectSettings.load_resource_pack("/index.pck", false):
		push_error("Release PCK failed to mount")
		return
	Course = load("res://scenes/main.tscn")
	Economy = load("res://scripts/core/economy_service.gd")
	setup.call_deferred()


func setup() -> void:
	browser = JavaScriptBridge.get_interface("window")
	real_save_exists = FileAccess.file_exists("user://chronicle.json")
	real_save_hash = FileAccess.get_sha256("user://chronicle.json") if real_save_exists else ""
	DirAccess.make_dir_recursive_absolute(directory)
	session = Economy.new(directory.path_join("chronicle.json"))
	course = Course.instantiate()
	course.auto_start = false
	course.spawn_seed_override = 260816
	get_tree().root.add_child(course)
	ui = course.get_node("UI")
	ui.open_lobby(session)
	course.fate_revived.connect(_revived)
	prepare()
	get_tree().process_frame.connect(_tick)
	browser.__fateJSON = JSON.stringify(snapshot())


func _tick() -> void:
	if browser == null or course == null:
		return
	var raw: String = str(browser.__fateCommand)
	if not raw.is_empty():
		browser.__fateCommand = ""
		var command: Dictionary = JSON.parse_string(raw)
		match command.op:
			"prepare": prepare()
			"die": die(str(command.kind), str(command.get("reason", "health")))
			"doping": course.player.apply_doping(str(command.kind))
			"second_death":
				course.player.receive_contact(100000, 0)
			"shutdown":
				get_tree().process_frame.disconnect(_tick)
				shutdown.call_deferred()
				return
	if course.player != null:
		tps_peak = maxf(tps_peak, course.player.camera.position.z)
	browser.__fateJSON = JSON.stringify(snapshot())
	return


func prepare() -> void:
	if ui.state != "LOBBY": ui.return_to_lobby()
	session.selected = "knight_ember_guard"
	ui.lobby.bind(session)
	last_revive = {}
	tps_peak = 0.0


func die(kind: String, reason: String) -> void:
	var rng := RandomNumberGenerator.new()
	for value in 1000:
		rng.seed = value
		rng.randf()
		if Economy.Chronicle.fate_awakening(rng.randf()).id == kind:
			course.fate_rng.seed = value
			break
	var p = course.player
	p.position = Vector3(0, 0.03, -1324.8)
	p.elapsed = 200.0
	p.clear_doping()
	p.dash_left = 0.0
	p._contact_left = 0.0
	course._sync_world()
	if reason == "fall":
		p.position.x = course.width_at(-p.position.z) * 0.5 + 1
		p.position.y = -6
	else:
		p.receive_contact(100000, 0)


func _revived(awakening: Dictionary, source: String) -> void:
	revive_count += 1
	last_revive = runner_snapshot()
	last_revive.awakening = awakening.duplicate(true)
	last_revive.source = source
	last_revive.uses = session.chronicle.data.fate_revives_used


func runner_snapshot() -> Dictionary:
	var p = course.player
	return {"x": p.position.x, "vx":p.velocity.x, "distance": -p.position.z, "health_ratio": p.health / p.profile.health, "buffs": p.doping.duplicate(), "tps": p.third_person_left, "camera_z": p.camera.position.z, "body_visible": p.presentation.body.visible, "active": p.active, "cooldown": p.cooldown_left, "dash": p.dash_left, "elapsed": p.elapsed, "flip_state":p.flip_state,"flips":p.flips_started,"landings":p.flip_landings,"y":p.position.y,"shots":p.shots,"flip_cooldown":p.flip_cooldown,"flip_held":Input.is_action_pressed("flip"),"audio_time": ui.audio._time, "heartbeat": ui.audio.heartbeat_time, "chime": ui.audio.chime_time, "burst": ui.audio.burst_time}


func snapshot() -> Dictionary:
	var result := {"ui": ui.state, "focus_paused":ui.focus_paused, "status": course.status, "offer_visible": ui.fate.visible and not ui.fate.announcing, "result_visible": ui.result.visible, "seconds": course.fate_seconds, "title": ui.fate.title.text, "access": ui.fate.access.text, "audio_unlocked": ui.audio.unlocked, "font_path": ui.fate.title.get_theme_font("font").base_font.resource_path, "font_weight": TextServerManager.get_primary_interface().font_get_variation_coordinates(ui.fate.title.get_theme_font("font").get_rids()[0]).get(TextServerManager.get_primary_interface().name_to_tag("wght")), "korean_glyphs": ui.fate.title.get_theme_font("font").has_char("운".unicode_at(0)) and ui.fate.title.get_theme_font("font").has_char("명".unicode_at(0)), "revive_count": revive_count, "last_revive": last_revive, "tps_peak": tps_peak, "uses": session.chronicle.data.fate_revives_used, "free_tokens": session.chronicle.data.daily_free_fate_tokens, "ad_passes": session.chronicle.data.fate_ad_passes}
	for pair in [["random_button", ui.lobby.random_button], ["accept_button", ui.fate.accept_button]]:
		var rect: Rect2 = pair[1].get_global_rect()
		result[pair[0]] = [rect.get_center().x, rect.get_center().y]
	if course.player != null: result.runner = runner_snapshot()
	return result


func shutdown() -> void:
	course.queue_free()
	course = null
	ui = null
	session = null
	last_revive.clear()
	Course = null
	Economy = null
	for frame in 15: await get_tree().process_frame
	# The save is already isolated in a disposable browser profile.
	# Do not delete its directory while the final IndexedDB transaction is draining.
	var unchanged := FileAccess.file_exists("user://chronicle.json") == real_save_exists and (FileAccess.get_sha256("user://chronicle.json") if real_save_exists else "") == real_save_hash
	# The UI owned close_requested and disabled auto-quit; the fixture has now freed it.
	get_tree().auto_accept_quit = true
	browser.__fateCleanup = unchanged
	browser = null
	if not unchanged: push_error("Browser audit changed the real Chronicle")
