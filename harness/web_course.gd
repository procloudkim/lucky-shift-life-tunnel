extends "web_fate.gd"

# Only the test bootstrap contains the pilot; game code comes from the unchanged release PCK.
var pilot
var frames := 0
var group_probe_passed := false
var group_sum := 0
var visited := {}
var checks: PackedStringArray = []
var first_distance := -1.0
var previous_distance := 0.0
var maximum_step := 0.0
var fps_min := INF
var fps_max := 0.0
var audio_start := -1
var audio_skips := 0
var audio_calls := 0
var audio_drops := 0


func setup() -> void:
	process_physics_priority = -10
	directory = "user://web-course-audit"
	pilot = load("res://harness/tunnel_pilot.gd").new()
	# Exercise empty and nonempty groups; the old single-thread template leaks both at quit.
	for count in [0, 1, 64]:
		var group_id := WorkerThreadPool.add_group_task(func(index): group_sum += index + 1, count)
		assert(WorkerThreadPool.is_group_task_completed(group_id))
		assert(WorkerThreadPool.get_group_processed_element_count(group_id) == count)
		WorkerThreadPool.wait_for_group_task_completion(group_id)
	group_probe_passed = group_sum == 2081
	super.setup()


func _physics_process(delta: float) -> void:
	if course == null or course.status != "running":
		return
	var p = course.player
	if ui.audio._playback != null:
		if audio_start < 0: audio_start = ui.audio._playback.get_skips()
		audio_skips = ui.audio._playback.get_skips()-audio_start
	audio_calls = ui.audio.clip_calls
	audio_drops = ui.audio.voice_drops
	if frames == 0:
		first_distance = -p.position.z
	if Engine.physics_ticks_per_second != 60 or Engine.time_scale != 1.0 or absf(delta - 1.0 / 60.0) > 0.000001:
		if checks.is_empty(): checks.append("Physics timing changed")
	frames += 1
	maximum_step = maxf(maximum_step, -p.position.z - previous_distance)
	previous_distance = -p.position.z
	if not visited.has(course.section_index):
		visited[course.section_index] = {"distance": -p.position.z, "seconds": p.elapsed}
	pilot.step(course)
	fps_min = minf(fps_min, Engine.get_frames_per_second())
	fps_max = maxf(fps_max, Engine.get_frames_per_second())


func snapshot() -> Dictionary:
	var result := super.snapshot()
	var persisted = load("res://scripts/core/economy_service.gd").new(session.chronicle.path) if course.status == "cleared" else null
	result.course_audit = {"frames": frames, "first_distance": first_distance, "maximum_step": maximum_step, "visited": visited, "checks": checks, "fps_min": fps_min, "fps_max": fps_max, "length": course.length, "seed": course.run_seed, "character": session.selected, "kills": course.kills, "pickups": course.pickups_collected, "fate_used": session.fate_used, "result": session.last_result, "hall_size": session.chronicle.data.hall.size(), "persisted_hall_size": persisted.chronicle.data.hall.size() if persisted != null else 0, "shared_bonuses": session.chronicle.shared_bonuses(), "group_probe_passed": group_probe_passed, "audio": {"start_skips":audio_start,"course_skips":audio_skips,"clip_calls":audio_calls,"voice_drops":audio_drops}}
	return result
