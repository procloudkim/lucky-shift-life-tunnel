extends RefCounted

const Course := preload("res://scenes/main.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
const Fixture := preload("res://harness/runner_smoke.gd")


func run(tree: SceneTree) -> PackedStringArray:
	var failures: PackedStringArray = []
	var directory := "user://settlement-conflict-%d-%d" % [OS.get_process_id(), get_instance_id()]
	if DirAccess.make_dir_absolute(directory) != OK:
		return PackedStringArray(["Could not create the isolated settlement fixture"])
	var path := directory.path_join("chronicle.json")
	var original := Economy.new(path)
	original.rng.seed = 26404
	var course := Course.instantiate()
	course.auto_start = false
	course.spawn_seed_override = 260816
	var auto_accept_quit := tree.auto_accept_quit
	tree.root.add_child(course)
	var ui = course.get_node("UI")
	ui.open_lobby(original)
	await wait_for_browser_lobby()
	ui.start_selected()
	var newer := Economy.new(path)
	newer.rng.seed = 8123
	if not original.active or newer.begin_draft() != OK or newer.begin_run() != OK or newer.finish_run(true) != OK:
		failures.append("Both sessions must use the same isolated save, and the newer one must settle")
	else:
		var expected := Economy.new(path).chronicle.data.duplicate(true)
		var committed := FileAccess.get_file_as_string(path)
		var fixture := Fixture.new()
		fixture.tree = tree
		var player = course.player
		player.position = Vector3(0, 0.03, -course.length + 0.8)
		player.velocity = Vector3.ZERO
		player.falling = false
		player.elapsed = 210.0
		for _tick in 60:
			await fixture.ticks(1)
			if course.status != "running":
				break
		if course.last_error != ERR_BUSY or ui.state != "RESULT" or course.status != "reward_pending":
			failures.append("A changed save must block the older settlement at the real goal gate")
		else:
			var reload_offered: bool = ui.result.return_button.text.contains("최신 기록") and not ui.result.card_button.visible
			ui.return_to_lobby()
			if ui.state != "LOBBY" or course.player != null:
				failures.append("A stale settlement must return to the lobby using the newer save")
			elif not reload_offered:
				failures.append("A stale settlement must explain how to reload and keep the new-card action unavailable")
			elif ui.economy.chronicle.data != expected or FileAccess.get_file_as_string(path) != committed:
				failures.append("Returning from a conflict must keep the newer save and its one reward")
			else:
				ui.result.return_button.pressed.emit()
				if FileAccess.get_file_as_string(path) != committed:
					failures.append("A delayed result action must never pay another reward")
				await wait_for_browser_lobby()
				ui.start_selected()
				if ui.state != "RUNNING" or ui.economy.run_id != int(expected.runs) + 1:
					failures.append("The recovered lobby must start a new run against the latest save")
	if OS.has_feature("web") and ui.state == "RUNNING":
		ui.return_to_lobby()
		await wait_for_browser_lobby()
	# In the isolated browser, RunUI owns shutdown and the profile owns the fixture files.
	if not OS.has_feature("web"):
		course.free()
		tree.auto_accept_quit = auto_accept_quit
		for file in DirAccess.get_files_at(directory):
			DirAccess.remove_absolute(directory.path_join(file))
		DirAccess.remove_absolute(directory)
	print("SAVE CONFLICT SMOKE: %d failures" % failures.size())
	return failures


func wait_for_browser_lobby() -> void:
	if OS.has_feature("web"):
		for _frame in 4:
			await RenderingServer.frame_post_draw
