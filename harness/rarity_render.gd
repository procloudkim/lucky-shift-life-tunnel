extends SceneTree
func _initialize() -> void: run.call_deferred()
func run() -> void:
	if DisplayServer.get_name() != "headless" and not preload("res://harness/native_input.gd").require_isolated_desktop(self): return
	Engine.max_fps = 60
	if DisplayServer.get_name() != "headless": DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	var test := preload("res://harness/rarity_ui_smoke.gd").new()
	var errors: PackedStringArray = await test.run(self,DisplayServer.get_name()!="headless")
	for error in errors: push_error(error)
	quit(0 if errors.is_empty() else 1)
