extends SceneTree

const Course := preload("res://scenes/main.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
const Catalog := preload("res://scripts/core/character_catalog.gd")
const Fixture := preload("res://harness/runner_smoke.gd")
var failures: PackedStringArray = []
var directory: String
var records := []
var stats := []
var stability := []
var trajectory_tradeoffs := []
var fixture: Fixture
var run_seed := 260816
var audit_tag := "final"
var sample_id := ""
var roster := false
var evidence_dir := ""


func _initialize() -> void:
	run.call_deferred()


func expect(ok: bool, message: String) -> void:
	if not ok:
		failures.append(message)


func run() -> void:
	roster = "--roster" in OS.get_cmdline_user_args()
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--sample="): sample_id = argument.trim_prefix("--sample=")
		if argument.begins_with("--seed="): run_seed = argument.trim_prefix("--seed=").to_int()
		if argument.begins_with("--tag="): audit_tag = argument.trim_prefix("--tag=")
	if not audit_tag.is_valid_identifier() or run_seed < 0:
		push_error("Audit requires an identifier tag and a non-negative seed")
		quit(1)
		return
	evidence_dir = "res://build/validation/stability-09/%s/seed-%d" % [audit_tag, run_seed]
	DirAccess.make_dir_recursive_absolute(evidence_dir)
	if "--worker" not in OS.get_cmdline_user_args():
		var output := []
		var code := OS.execute(OS.get_executable_path(), ["--headless", "--path", ProjectSettings.globalize_path("res://"), "--fixed-fps", "60", "--script", "res://harness/balance_audit.gd", "--log-file", ProjectSettings.globalize_path(evidence_dir.path_join("worker.log")), "--", "--worker", "--seed=%d" % run_seed, "--tag=" + audit_tag, "--sample=" + sample_id] + (["--roster"] if roster else []), output, true)
		for block in output:
			print(block)
		quit(code)
		return
	var existed := FileAccess.file_exists("user://chronicle.json")
	var original := FileAccess.get_sha256("user://chronicle.json") if existed else ""
	directory = "user://stability-09-%d" % OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	fixture = Fixture.new()
	fixture.tree = self
	var catalog := Catalog.generate()
	expect(catalog.size() == 60 and Engine.physics_ticks_per_second == 60 and Engine.time_scale == 1.0, "Preserve 60 identities and real 1/60 physics steps")
	for id in catalog:
		var previous := {}
		var previous_drift := INF
		for tier in 3:
			var session := make_session(id, tier, "stats")
			var profile := session.profile_for(id)
			expect(18.0 * float(profile.balance) + 2.0 > 8.25 * 80.0 / (float(profile.mass) * float(profile.balance)), id + " tilt overpowers full countersteer")
			stats.append({"id": id, "tier": tier, "rarity": profile.rarity, "trait": Catalog.RARITY_TRAITS[profile.rarity], "mass": profile.mass, "balance": profile.balance, "damage": profile.damage, "speed": profile.speed, "interval": profile.interval, "cooldown": profile.shift_cooldown, "vision": profile.vision, "matchups": profile.enemy_multipliers, "shared": session.chronicle.shared_bonuses()})
			if not previous.is_empty():
				for key in ["damage", "speed", "balance", "vision"]:
					expect(float(profile[key]) >= float(previous[key]), id + " stat regression: " + key)
				expect(profile.interval <= previous.interval and profile.shift_cooldown <= previous.shift_cooldown, id + " cooldown/attack regression")
			fixture.make_world(100.0)
			var probe = fixture.spawn(profile, 100.0)
			await fixture.ticks(2)
			var start_x: float = probe.position.x
			probe.apply_knockback(4.0)
			await fixture.ticks(60)
			var drift: float = probe.position.x - start_x
			expect(drift <= previous_drift + 0.000001, id + " equal-input physical stability regressed")
			stability.append({"id": id, "tier": tier, "drift_m": drift})
			previous_drift = drift
			previous = profile
	fixture.cleanup_world()
	var ids: Array = catalog.keys() if roster else []
	if not roster:
		for base in Catalog.BASES:
			for school in Catalog.SCHOOLS: ids.append("%s_ember_%s" % [base.id,school.id])
	for id in ids:
		if not sample_id.is_empty() and id != sample_id: continue
		var previous := {}
		for tier in (1 if roster else 3):
			var result := await simulate(id, tier)
			records.append(result)
			expect(not result.get("fate_used",false), "Balance must never use revival to hide a failed route")
			expect(result.cleared, "%s tier %d failed at %.1fm (%s)" % [id, tier, result.distance, result.reason])
			if not previous.is_empty() and previous.cleared and result.cleared:
				expect(result.seconds <= previous.seconds + 1.0 / 60.0, "%s tier %d slower: %.3f -> %.3f" % [id, tier, previous.seconds, result.seconds])
				if result.health_ratio < previous.health_ratio - 0.000001 or result.rescues > previous.rescues or result.edge_seconds > previous.edge_seconds + 1.0 / 60.0:
					trajectory_tradeoffs.append({"id": id, "tier": tier, "health_change": result.health_ratio - previous.health_ratio, "rescue_change": result.rescues - previous.rescues, "edge_change": result.edge_seconds - previous.edge_seconds})
			previous = result
			write_report()
	expect(FileAccess.file_exists("user://chronicle.json") == existed and (FileAccess.get_sha256("user://chronicle.json") if existed else "") == original, "Real Chronicle changed")
	expect(records.size() == ((60 if roster else 45) if sample_id.is_empty() else (1 if roster else 3)), "Audit sample count must be complete")
	write_report()
	for name in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(name))
	DirAccess.remove_absolute(directory)
	for message in failures:
		push_error(message)
	print("STABILITY-09 balance: 60 stats/equal-force probes x 3 tiers; %d full 1440m no-revive runs; %d failures" % [records.size(), failures.size()])
	print("Trajectory tradeoffs (phase/pickup changes, not equal-input stability): ", trajectory_tradeoffs)
	quit(0 if failures.is_empty() else 1)


func make_session(id: String, tier: int, suffix: String) -> Economy:
	var session := Economy.new(directory.path_join("%s-%d-%s.json" % [id, tier, suffix]))
	if tier > 0:
		for card_id in session.chronicle.catalog:
			var card: Dictionary = session.chronicle.catalog[card_id]
			if tier == 1 and (card.element != "ember" or card.school != "guard"):
				continue
			session.chronicle.data.hall[card_id] = {"level": tier, "exp": 50 if tier == 2 else 0, "clears": tier, "best_grade": "S"}
		session.chronicle.data.clears = session.chronicle.data.hall.size() * tier
		session.chronicle.data.runs = session.chronicle.data.clears
		session.chronicle.data.rewarded_run = session.chronicle.data.runs
	return session


func simulate(id: String, tier: int) -> Dictionary:
	var session := make_session(id, tier, "run")
	expect(session.begin_draft() == OK, "Audit draft must initialise")
	if id == Economy.HIDDEN_ID:
		session.chronicle.data.hidden_discovered = true
		expect(session.select_hidden_challenge()==OK,"Discovered hidden may enter its existing challenge")
	else: session.selected = id
	var level = Course.instantiate()
	level.auto_start = false
	level.spawn_seed_override = run_seed
	root.add_child(level)
	var code: int = level.start_run(session)
	expect(code == OK, "Audit start error: " + error_string(code))
	if code != OK:
		level.free()
		return {"id": id, "tier": tier, "cleared": false, "seconds": 0.0, "distance": 0.0, "reason": error_string(code)}
	var distribution: Dictionary = level.Spawns.distribution(level.spawn_plan, level.length)
	expect(distribution.gap_sd > 0.0 and distribution.edge_ratio >= 0.7, "Audit requires non-uniform spawns and at least 70% edge bait")
	var runner = level.player
	var starting_shared := session.chronicle.shared_bonuses()
	if tier == 0:
		expect(runner.profile.hof_level == 1 and starting_shared.values().all(func(v): return v == 0),"Lv1 audit must start without account buffs")
	# Skip render updates but keep the sniper crystal and guard plate as live aim points.
	for node in level.find_children("*", "", true, false): node.set_process(false)
	var events: Array = []
	for pickup in level.pickups.get_children(): pickup.collected.connect(record_pickup.bind(events, runner, pickup))
	var pilot := preload("res://harness/tunnel_pilot.gd").new()
	for tick in 18000:
		if level.status != "running":
			break
		pilot.step(level)
		var health_before: float = runner.health
		var rescues_before: int = runner.rescues
		var edge_before: float = runner.edge_exposure_time
		var context := snapshot(runner) if absf(runner.balance_ratio) >= 0.80 else {}
		await fixture.ticks(1)
		if runner.health < health_before:
			var event := snapshot(runner)
			event.kind = "hurt"
			event.amount = health_before - runner.health
			event.threats = []
			for enemy in level.hazards.get_children():
				if not enemy.dead and enemy.position.distance_to(runner.position) < 32:
					event.threats.append({"role": enemy.kind, "x": enemy.position.x, "d": -enemy.position.z, "hp": enemy.hp, "attack_left": enemy._attack_left})
			events.append(event)
		if runner.rescues > rescues_before:
			var clutch := snapshot(runner)
			clutch.kind = "clutch"
			events.append(clutch)
		if runner.edge_exposure_time > edge_before:
			if not events.is_empty() and events.back().kind == "edge" and runner.elapsed - float(events.back().last_time) < 0.04:
				events.back().seconds += 1.0 / 60.0
				events.back().last_time = runner.elapsed
			else:
				if context.is_empty(): context = snapshot(runner)
				context.kind = "edge"
				context.seconds = 1.0 / 60.0
				context.last_time = runner.elapsed
				events.append(context)
		expect(absf(runner.get_physics_process_delta_time() - 1.0 / 60.0) < 0.000001, "Audit physics delta drift")
	for action in ["fire", "special", "dash", "flip", "strafe_left", "strafe_right"]:
		Input.action_release(action)
	var result := {"rarity":runner.profile.rarity, "level":runner.profile.hof_level, "starting_shared":starting_shared, "shots":runner.shots, "seed": run_seed, "events": events, "spawn": distribution, "id": id, "tier": tier, "cleared": level.status == "cleared", "fate_used": session.fate_used, "seconds": runner.elapsed, "distance": -runner.position.z, "health_ratio": runner.health / float(runner.profile.health), "rescues": runner.rescues, "edge_seconds": runner.edge_exposure_time, "kills": level.kills, "pickups": level.pickups_collected.duplicate(), "reason": level.status}
	print("BALANCE %s tier=%d clear=%s t=%.3f health=%.3f rescues=%d edge=%.3f distance=%.1f" % [id, tier, result.cleared, result.seconds, result.health_ratio, result.rescues, result.edge_seconds, result.distance])
	print("PICKUPS ", result.pickups)
	level.free()
	await process_frame
	return result



func write_report() -> void:
	var report := FileAccess.open(evidence_dir.path_join("balance.json"), FileAccess.WRITE)
	report.store_string(JSON.stringify({"roster":roster,"completed":failures.is_empty() and records.size() == ((60 if sample_id.is_empty() else 1) if roster else (45 if sample_id.is_empty() else 3)),"seed": run_seed, "sample": sample_id, "stats": stats, "equal_force_stability": stability, "runs": records, "trajectory_tradeoffs": trajectory_tradeoffs, "failures": failures}, "\t"))
	report.close()


func snapshot(runner) -> Dictionary:
	return {"time": runner.elapsed, "d": -runner.position.z, "x": runner.position.x, "vx": runner.velocity.x, "width": runner.bridge_width, "tilt": runner.tilt_angle, "speed": runner.forward_speed, "health": runner.health, "doping": runner.doping.duplicate(), "axis": Input.get_axis("strafe_left", "strafe_right"), "dash_left": runner.dash_left, "cooldown": runner.cooldown_left}


func record_pickup(kind: String, events: Array, runner, pickup) -> void:
	var event := snapshot(runner)
	event.kind = "pickup"
	event.item = kind
	event.item_d = -pickup.position.z
	event.item_x = pickup.position.x
	events.append(event)
