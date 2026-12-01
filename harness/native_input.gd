extends RefCounted

# A fresh profile or a hidden window does not isolate the desktop input device.
static func require_isolated_desktop(tree: SceneTree) -> bool:
	if OS.get_environment("G005_INPUT_ISOLATED") == "1": return true
	push_error("Interactive validation is disabled. Use a separate VM/desktop, then explicitly set G005_INPUT_ISOLATED=1 there.")
	tree.quit(2)
	return false

# Shared by native UI probes; never retry a click or bypass the real button callback.
static func click(tree: SceneTree, button: Button) -> String:
	if not require_isolated_desktop(tree): return "Desktop input is not isolated"
	var until := Time.get_ticks_msec()+5000
	var rect := Rect2()
	var stable := 0
	while Time.get_ticks_msec()<until:
		await tree.process_frame
		var next := button.get_global_rect()
		stable = stable+1 if rect==next else 0
		rect = next
		if not tree.root.has_focus() or not button.is_visible_in_tree() or button.disabled or stable<2: continue
		var motion := InputEventMouseMotion.new()
		motion.position = rect.get_center(); motion.global_position = motion.position
		tree.root.push_input(motion,true)
		Input.flush_buffered_events()
		if tree.root.gui_get_hovered_control()==button: break
	if Time.get_ticks_msec()>=until: return "Native button/focus/layout not ready: "+button.text
	var received := [0]
	var observe := func(): received[0]+=1
	button.pressed.connect(observe)
	for down in [true,false]:
		var event := InputEventMouseButton.new()
		event.button_index=MOUSE_BUTTON_LEFT; event.pressed=down
		event.button_mask=MOUSE_BUTTON_MASK_LEFT if down else 0
		event.position=rect.get_center(); event.global_position=event.position
		tree.root.push_input(event,true)
		Input.flush_buffered_events()
		await tree.process_frame
	until=Time.get_ticks_msec()+5000
	while received[0]==0 and Time.get_ticks_msec()<until: await tree.process_frame
	button.pressed.disconnect(observe)
	print("Native GUI received=",received[0]," max_fps=",Engine.max_fps," rect=",rect)
	return "" if received[0]==1 else "Expected one GUI activation: "+button.text
