extends SceneTree

func _initialize() -> void:
	var late_mode := "--late-perf" in OS.get_cmdline_user_args()
	var native_mode := "--native-ce08" in OS.get_cmdline_user_args()
	var combat_mode := "--ce08" in OS.get_cmdline_user_args()
	var rarity_mode := "--rarity" in OS.get_cmdline_user_args()
	var course_mode := rarity_mode or "--course" in OS.get_cmdline_user_args()
	var output := "res://build/validation/rarity-05" if rarity_mode else ("res://build/validation/web-finish-11" if course_mode else "res://build/validation/fate-web-10")
	if combat_mode: output = "res://build/validation/ce08"
	if late_mode: output = "res://build/validation/late-perf"
	if native_mode: output = "res://build/validation/ce08-native"
	DirAccess.make_dir_recursive_absolute(output)
	# Skip the validation parent before the editor detects a nested project.godot.
	var ignore := FileAccess.open(output.get_base_dir().path_join(".gdignore"), FileAccess.WRITE)
	assert(ignore != null)
	ignore.close()
	var config := ConfigFile.new()
	assert(config.load("res://project.godot") == OK)
	config.set_value("application", "run/main_scene", "res://web_audit.tscn")
	assert(config.save(output.path_join("project.godot")) == OK)
	var entry := "web_fate.gd"
	if late_mode: entry = "late_cluster_perf.gd"
	elif native_mode: entry = "ce08_package_input.gd"
	elif combat_mode: entry = "ce08_integration.gd"
	elif rarity_mode: entry = "web_rarity.gd"
	elif course_mode: entry = "web_course.gd"
	var scene := FileAccess.open(output.path_join("web_audit.tscn"), FileAccess.WRITE)
	scene.store_string('[gd_scene load_steps=2 format=3]\n[ext_resource type="Script" path="res://%s" id="1"]\n[node name="Audit" type="Node"]\nscript = ExtResource("1")\n' % entry)
	scene.close()
	var empty_classes := ConfigFile.new()
	empty_classes.set_value("", "list", [])
	assert(empty_classes.save(output.path_join("empty_classes.cfg")) == OK)
	var pack := PCKPacker.new()
	assert(pack.pck_start(output.path_join("fixture.pck")) == OK)
	assert(pack.add_file("res://project.godot", output.path_join("project.godot")) == OK)
	assert(pack.add_file("res://web_audit.tscn", output.path_join("web_audit.tscn")) == OK)
	assert(pack.add_file("res://web_fate.gd", "res://harness/web_fate.gd") == OK)
	assert(pack.add_file("res://.godot/global_script_class_cache.cfg", output.path_join("empty_classes.cfg")) == OK)
	if native_mode:
		assert(pack.add_file("res://ce08_package_input.gd", "res://harness/ce08_package_input.gd") == OK)
		for script in ["runner_smoke.gd", "ce01_cases.gd", "ce03_cases.gd", "ce04_cases.gd", "save_conflict_smoke.gd"]:
			var path: String = "res://harness/" + script
			assert(pack.add_file(path, path) == OK)
	if late_mode:
		assert(pack.add_file("res://late_cluster_perf.gd", "res://harness/late_cluster_perf.gd") == OK)
		assert(pack.add_file("res://harness/runner_smoke.gd", "res://harness/runner_smoke.gd") == OK)
	if combat_mode:
		assert(pack.add_file("res://ce08_integration.gd", "res://harness/ce08_integration.gd") == OK)
		assert(pack.add_file("res://harness/runner_smoke.gd", "res://harness/runner_smoke.gd") == OK)
	if course_mode:
		assert(pack.add_file("res://web_course.gd", "res://harness/web_course.gd") == OK)
		assert(pack.add_file("res://harness/tunnel_pilot.gd", "res://harness/tunnel_pilot.gd") == OK)
	if rarity_mode: assert(pack.add_file("res://web_rarity.gd", "res://harness/web_rarity.gd") == OK)
	assert(pack.flush() == OK)
	print("QA bootstrap ready: ", entry, " | ", output)
	quit()
