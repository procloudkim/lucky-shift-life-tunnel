extends SceneTree

const Course := preload("res://scenes/main.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
var failures: PackedStringArray = []
var course
var directory: String
var capture: AudioEffectCapture


func _initialize() -> void:
	create_timer(60.0).timeout.connect(func(): push_error("Native smoke timeout"); quit(1))
	run.call_deferred()


func expect(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)


func wait_frames(count: int) -> void:
	for index in count:
		await process_frame


func ready_when(predicate: Callable, label: String) -> bool:
	var until := Time.get_ticks_msec() + 5000
	while not predicate.call() and Time.get_ticks_msec() < until:
		await process_frame
	var ok: bool = predicate.call()
	expect(ok, label)
	return ok


func click(button: Button) -> void:
	var error: String = await preload("res://harness/native_input.gd").click(self,button)
	if not error.is_empty(): failures.append(error)


func run() -> void:
	if not preload("res://harness/native_input.gd").require_isolated_desktop(self): return
	if DisplayServer.get_name() == "headless":
		push_error("Render smoke requires a real Compatibility window")
		quit(1)
		return
	var save_exists := FileAccess.file_exists("user://chronicle.json")
	var save_hash := FileAccess.get_sha256("user://chronicle.json") if save_exists else ""
	root.size = Vector2i(1280, 720)
	root.always_on_top = true
	root.grab_focus()
	directory = "user://tunnel-05-render-%d" % OS.get_process_id()
	assert(DirAccess.make_dir_recursive_absolute(directory) == OK)
	var session := Economy.new(directory.path_join("render.json"))
	session.rng.seed = 260805
	course = Course.instantiate()
	course.auto_start = false
	course.spawn_seed_override = 260816
	root.add_child(course)
	var ui = course.get_node("UI")
	ui.open_lobby(session)
	capture = AudioEffectCapture.new()
	capture.buffer_length = 1.0
	AudioServer.add_bus_effect(0, capture)
	var effect_index := AudioServer.get_bus_effect_count(0) - 1
	await wait_frames(15)
	expect(Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Native lobby must show the mouse")
	await click(ui.lobby.reroll_button)
	expect(session.rerolls_left == 2 and ui.audio.unlocked, "A GUI mouse click must reroll and unlock native audio")
	capture.clear_buffer()
	await create_timer(0.25).timeout
	var frames := capture.get_buffer(capture.get_frames_available())
	var energy := 0.0
	for frame in frames:
		energy += frame.length_squared() * 0.5
	var rms := sqrt(energy / maxi(1, frames.size()))
	expect(rms > 0.0001 and frames.size() > 0 and AudioServer.get_driver_name() != "Dummy", "Native audio must produce real mixed frames on a non-Dummy driver")
	await click(ui.lobby.start_button)
	if not await ready_when(func(): return ui.state == "RUNNING" and course.player != null and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "Native START must capture the mouse: " + ui.lobby.error_label.text):
		await finish(effect_index, save_exists, save_hash)
		return
	# Alt needs a real floor contact, not twelve frames of an uncapped renderer.
	if not await ready_when(func(): return course.player.is_on_floor(), "Native START must reach actual floor contact"):
		await finish(effect_index, save_exists, save_hash)
		return
	print("Native START ready: state=",ui.state," physics_frames=",Engine.get_physics_frames()," elapsed=",course.player.elapsed," floor=",course.player.is_on_floor())
	# Actual Alt and lateral input must be cleared by the native focus boundary.
	for code in [KEY_ALT,KEY_D]:
		var event := InputEventKey.new();event.physical_keycode=code;event.keycode=code;event.pressed=true
		Input.parse_input_event(event)
	Input.flush_buffered_events()
	await create_timer(.15).timeout
	expect(course.player.flips_started==1,"Native Alt edge starts one flip")
	root.mode = Window.MODE_MINIMIZED
	await create_timer(0.3).timeout
	print("Native minimized: mode=%d focus=%s paused=%s state=%s" % [root.mode, root.has_focus(), paused, ui.state])
	expect(ui.focus_paused and paused and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Native minimize must pause and release input")
	var stopped_at: float = course.player.elapsed
	await create_timer(0.15).timeout
	expect(is_equal_approx(course.player.elapsed, stopped_at), "Focus loss must freeze the existing physics clock")
	root.mode = Window.MODE_WINDOWED
	root.grab_focus()
	await create_timer(0.3).timeout
	expect(not paused and not ui.focus_paused and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "Restoring focus must resume and recapture without stuck inputs")
	expect(course.player.elapsed > stopped_at and Input.get_axis("strafe_left", "strafe_right") == 0, "Forward motion must resume with cleared lateral keys")
	expect(not Input.is_action_pressed("flip"),"Focus restoration must release Alt")
	for tick in 240:
		var p=course.player
		var correction:float=-p.position.x*3-p.velocity.x
		Input.action_release("strafe_left");Input.action_release("strafe_right")
		if absf(correction)>.15:Input.action_press("strafe_left" if correction<0 else "strafe_right")
		await physics_frame
		if course.player.flip_state=="READY":break
	Input.action_release("strafe_left");Input.action_release("strafe_right")
	print("Native flip recovery: ",course.player.flip_state," landings=",course.player.flip_landings," falling=",course.player.falling," position=",course.player.position," contact=",course.player.flip_contact)
	expect(course.player.flip_landings==1 and course.player.flip_state=="READY" and not course.player.falling,"Flip resumes to one actual landing after focus restoration")
	# Endpoint fixture verifies the real result transition without changing gameplay values.
	course.player.position = Vector3(0, 0.03, -course.length + 0.5)
	course.player.velocity = Vector3.ZERO
	course.player.falling = false
	await ready_when(func(): return ui.state == "RESULT", "Native goal result ready")
	expect(ui.state == "RESULT" and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Native completion must release the mouse for results")
	await wait_frames(3)
	print("Native result rect=%s viewport=%s visible=%s" % [ui.result.return_button.get_global_rect(), root.get_visible_rect(), ui.result.return_button.is_visible_in_tree()])
	await click(ui.result.return_button)
	print("Native return state=%s mouse=%s" % [ui.state, Input.mouse_mode])
	await wait_frames(10)
	expect(ui.state == "LOBBY" and course.player == null, "Native result button must return to a clean lobby")
	await click(ui.lobby.start_button)
	if not await ready_when(func(): return ui.state == "RUNNING" and course.player != null and ui.audio.unlocked, "Second native run must reuse unlocked audio"):
		await finish(effect_index, save_exists, save_hash)
		return
	for kind in course.player.DOPING_SECONDS:
		course.player.apply_doping(kind)
	course.player.position.x = course.player.bridge_width * 0.5 + 0.1
	course.player._star_guard()
	expect(course.player.try_shift(), "Native clutch must render with doping cues")
	await wait_frames(5)
	course.player.fire_weapon()
	await wait_frames(5)
	print("TUNNEL-05 native: renderer=%s adapter=%s audio=%s frames=%d RMS=%.6f; GUI clicks, capture/release, actual minimize/restore and result return checked" % [ProjectSettings.get_setting("rendering/renderer/rendering_method"), RenderingServer.get_video_adapter_name(), AudioServer.get_driver_name(), frames.size(), rms])
	await finish(effect_index, save_exists, save_hash)


func finish(effect_index: int, save_exists: bool, save_hash: String) -> void:
	AudioServer.remove_bus_effect(0, effect_index)
	capture.clear_buffer()
	capture = null
	course.free()
	course = null
	await wait_frames(15)
	expect(FileAccess.file_exists("user://chronicle.json") == save_exists and (FileAccess.get_sha256("user://chronicle.json") if save_exists else "") == save_hash, "Native render smoke must preserve the real Chronicle")
	for file in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	for failure in failures:
		push_error(failure)
	print("TUNNEL-05 native render/audio result: %d failures; real save unchanged" % failures.size())
	quit(0 if failures.is_empty() else 1)
