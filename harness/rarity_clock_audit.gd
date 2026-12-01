extends SceneTree

var samples := []
var previous := 0
func _initialize() -> void: run.call_deferred()
func frame() -> void:
	var now := Time.get_ticks_usec()
	if previous > 0: samples.append((now-previous)/1000.0)
	previous = now
func run() -> void:
	var fps := 60
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fps="): fps = int(arg.trim_prefix("--fps="))
	assert(fps in [30,60,120])
	Engine.max_fps = fps
	var audit := preload("res://harness/rarity_trait_smoke.gd").new()
	audit.directory = "user://rarity-clock-%d" % OS.get_process_id()
	assert(DirAccess.make_dir_recursive_absolute(audit.directory) == OK)
	audit.f = audit.Fixture.new()
	audit.f.tree = self
	audit.f.economy = audit.Economy.new(audit.directory.path_join("test.json"))
	process_frame.connect(frame)
	await audit.check_clocks()
	process_frame.disconnect(frame)
	audit.f.cleanup_world()
	for name in DirAccess.get_files_at(audit.directory): DirAccess.remove_absolute(audit.directory.path_join(name))
	DirAccess.remove_absolute(audit.directory)
	samples.sort()
	var output := "res://build/validation/rarity-05"
	DirAccess.make_dir_recursive_absolute(output)
	FileAccess.open(output.path_join("clock-%d.json" % fps),FileAccess.WRITE).store_string(JSON.stringify({"fps_limit":fps,"process_samples":samples.size(),"p50_ms":samples[samples.size()/2],"p95_ms":samples[int(samples.size()*.95)],"clocks":audit.clocks,"failures":audit.failures,"completed":audit.failures.is_empty()},"  "))
	for error in audit.failures: push_error(error)
	print("RARITY-05 CLOCK: cap=",fps," samples=",samples.size()," failures=",audit.failures.size())
	quit(0 if audit.failures.is_empty() else 1)
