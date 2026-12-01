extends SceneTree
func _initialize() -> void:
	create_timer(40.0).timeout.connect(func(): push_error("CE01 watchdog expired"); quit(2))
	run.call_deferred()
func run() -> void:
	var suite := preload("res://harness/ce01_cases.gd").new()
	var failures: PackedStringArray = await suite.run(self)
	for failure in failures: push_error(failure)
	quit(0 if failures.is_empty() else 1)
