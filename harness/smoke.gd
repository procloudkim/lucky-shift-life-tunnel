extends SceneTree

func _initialize() -> void:
	run.call_deferred()


func run() -> void:
	var failures: PackedStringArray = []
	var save_exists := FileAccess.file_exists("user://chronicle.json")
	var save_hash := FileAccess.get_sha256("user://chronicle.json") if save_exists else ""
	var entry := load(ProjectSettings.get_setting("application/run/main_scene")) as PackedScene
	if entry == null or not entry.can_instantiate():
		failures.append("The core rebuild entry scene must load")
	if Engine.physics_ticks_per_second != 60 or ProjectSettings.get_setting("rendering/renderer/rendering_method") != "gl_compatibility":
		failures.append("Preserve Compatibility and 60 Hz")
	var presets := ConfigFile.new()
	if presets.load("res://export_presets.cfg") != OK or presets.get_value("preset.0.options", "variant/thread_support", true) != false:
		failures.append("Preserve single-thread Web export")
	var core := preload("res://harness/tunnel_core.gd").new()
	failures.append_array(core.run())
	var rarity := preload("res://harness/rarity_smoke.gd").new()
	failures.append_array(await rarity.run(self))
	var traits := preload("res://harness/rarity_trait_smoke.gd").new()
	failures.append_array(await traits.run(self))
	var hidden := preload("res://harness/hidden_smoke.gd").new()
	failures.append_array(await hidden.run(self))
	var rarity_ui := preload("res://harness/rarity_ui_smoke.gd").new()
	failures.append_array(await rarity_ui.run(self))
	var fate := preload("res://harness/fate_smoke.gd").new()
	failures.append_array(await fate.run(self))
	var runner := preload("res://harness/runner_smoke.gd").new()
	failures.append_array(await runner.run(self))
	var ce01 := preload("res://harness/ce01_cases.gd").new()
	failures.append_array(await ce01.run(self))
	var ce02 := preload("res://harness/ce02_cases.gd").new()
	ce02.standalone = false
	root.add_child(ce02)
	failures.append_array(await ce02.verify())
	ce02.free()
	var ce03 := preload("res://harness/ce03_cases.gd").new()
	ce03.standalone = false
	root.add_child(ce03)
	failures.append_array(await ce03.verify())
	ce03.free()
	var ce04 := preload("res://harness/ce04_cases.gd").new()
	ce04.standalone = false
	root.add_child(ce04)
	failures.append_array(await ce04.verify())
	ce04.free()
	var ce05 := preload("res://harness/ce05_cases.gd").new()
	ce05.standalone = false
	root.add_child(ce05)
	failures.append_array(await ce05.verify())
	ce05.free()
	var knight_hud := preload("res://harness/knight_hud_cases.gd").new()
	failures.append_array(await knight_hud.run(self))
	knight_hud.free()
	var combat := preload("res://harness/combat_smoke.gd").new()
	failures.append_array(await combat.run(self))
	var flip := preload("res://harness/flip_smoke.gd").new()
	failures.append_array(await flip.run(self))
	if not flip.completed:
		failures.append("Flip smoke did not complete successfully; inspect its report/error log")
	var combo := preload("res://harness/combo_smoke.gd").new()
	failures.append_array(await combo.run(self))
	combo.free()
	var tunnel := preload("res://harness/tunnel_smoke.gd").new()
	failures.append_array(await tunnel.run(self))
	var interface := preload("res://harness/ui_smoke.gd").new()
	failures.append_array(await interface.run(self))
	var save_conflict := preload("res://harness/save_conflict_smoke.gd").new()
	failures.append_array(await save_conflict.run(self))
	var polish := preload("res://harness/polish_smoke.gd").new()
	failures.append_array(await polish.run(self))
	var visuals := preload("res://harness/visual_smoke.gd").new()
	failures.append_array(await visuals.run(self))
	var appearances := preload("res://harness/visual_spawn_smoke.gd").new()
	failures.append_array(await appearances.run(self))
	failures.append_array(preload("res://harness/web_audio_smoke.gd").new().run())
	var audio := preload("res://scripts/audio/sfx_gen.gd").new()
	root.add_child(audio)
	audio.unlock()
	if audio.unlocked:
		failures.append("Headless audio must not open a device")
	for frame in audio.render_frames(2048):
		if not is_finite(frame.x) or absf(frame.x) > 0.8:
			failures.append("Preserved procedural audio must remain bounded")
			break
	audio.free()
	if FileAccess.file_exists("user://chronicle.json") != save_exists or (FileAccess.get_sha256("user://chronicle.json") if save_exists else "") != save_hash:
		failures.append("Smoke must preserve the real user Chronicle byte for byte")
	if failures.is_empty():
		print("G005 TUNNEL-01/02/03/04/05 + FATE-09 smoke PASS: real save unchanged; lobby/HUD/Random-HoF results and R retry; full Life Tunnel, four volatile pickups, width and rewards; runner physics, clutch, camera, combat, shared speed; 60 identities, unowned 2.5x lottery, 3 rerolls, Random/HoF tradeoff, S-F EXP, exact growth formulas, shared stats, persistence and v2 preservation")
	else:
		for failure in failures:
			push_error(failure)
	quit(0 if failures.is_empty() else 1)
