extends RefCounted

const Course := preload("res://scenes/main.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
const Chronicle := preload("res://scripts/core/chronicle_store.gd")
const Fixture := preload("res://harness/runner_smoke.gd")
var failures: PackedStringArray = []
var tree: SceneTree
var fixture: Fixture
var directory: String
var course
var ui
var session: Economy


func expect(ok: bool, message: String) -> void:
	if not ok: failures.append("FATE: " + message)


func run(scene_tree: SceneTree) -> PackedStringArray:
	tree = scene_tree
	fixture = Fixture.new()
	fixture.tree = tree
	directory = "user://fate-09-%d" % OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	check_math_and_wallet()
	course = Course.instantiate()
	course.auto_start = false
	course.spawn_seed_override = 260816
	tree.root.add_child(course)
	ui = course.get_node("UI")
	var font: Font = ui.fate.title.get_theme_font("font")
	var text_server := TextServerManager.get_primary_interface()
	expect(text_server.font_get_variation_coordinates(font.get_rids()[0]).get(text_server.name_to_tag("wght")) == 400.0, "Bundled Korean font must actually render at Regular weight")
	expect(font is FontVariation and font.base_font.resource_path == "res://assets/fonts/NotoSansKR.ttf" and font.has_char("운".unicode_at(0)) and font.has_char("명".unicode_at(0)), "Fate must ship Korean glyphs without relying on system fonts")
	session = Economy.new(directory.path_join("runs.json"))
	await start()
	await die(0.2, "health")
	expect(course.status == "failed" and ui.state == "RESULT" and not session.fate_used, "Early death must immediately fail without an offer")
	for want_offer in [false, true]:
		await start()
		var rng := RandomNumberGenerator.new()
		for seed_value in 100:
			rng.seed = seed_value
			if (rng.randf() < Chronicle.fate_offer_probability(0.55)) == want_offer:
				course.fate_rng.seed = seed_value
				break
		await die(0.55, "health")
		expect((course.status == "fate_offer") == want_offer, "Seeded mid-course roll must both offer and reject at the 35% boundary")
		if want_offer: course.decline_fate()
	for kind in ["guardian", "tempest", "miracle"]:
		await start()
		course.fate_rng.seed = seed_for(kind)
		await die(0.92, "fall" if kind == "tempest" else "health")
		expect(course.status == "fate_offer" and ui.state == "FATE" and ui.fate.visible and not ui.result.visible and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE, "Late first death must expose the clickable offer")
		var p = course.player
		var before_position: Vector3 = p.position
		var before_time: float = p.elapsed
		await fixture.ticks(30)
		expect(p.position == before_position and p.elapsed == before_time and absf(course.fate_seconds - 4.5) < 0.02, "Offer countdown must freeze the dead runner and physics clock")
		var threat = course.hazards.get_child(0)
		var destination: float = -p.position.z + (Chronicle.fate_warp(-p.position.z, course.length) if kind == "miracle" else 0.0)
		threat.position = Vector3(0, 1.0, -destination - 1.0)
		var old_uses: int = session.chronicle.data.fate_revives_used
		if kind == "guardian": fixture.key(KEY_SPACE, true)
		elif kind == "tempest": fixture.mouse(MOUSE_BUTTON_RIGHT, true)
		else: ui.fate.accept_button.pressed.emit()
		expect(ui.state == "RUNNING" and course.status == "running" and p.active and not p.failed and session.fate_used, "Space/RMB/button acceptance must resume the same run")
		expect(p.position.x == 0.0 and is_equal_approx(-p.position.z, destination) and p.third_person_left == 1.0 and p.cooldown_left == 0.0 and not p.falling, "Awakening must center, restore floor collision and start exactly one second TPS")
		var result: Dictionary = ui.fate.awakening
		expect(result.id == kind and is_equal_approx(p.health / p.profile.health, result.health) and p.doping == result.buffs and threat.dead, "Selected awakening must restore exact HP/durations and shatter nearby threats")
		expect(session.chronicle.data.fate_revives_used == old_uses + 1 and course.accept_fate() == ERR_UNAVAILABLE and session.chronicle.data.fate_revives_used == old_uses + 1, "Duplicate acceptance must not reroll or spend again")
		fixture.key(KEY_SPACE, false)
		fixture.mouse(MOUSE_BUTTON_RIGHT, false)
		await fixture.ticks(12)
		expect(p.cooldown_left == 0.0 and p.dash_left == 0.0, "Accepting Fate must not reuse the same input for a regular dash")
		expect(p.camera.position.z > 2.0 and p.presentation.body.visible, "Revive must actually render the equipped third-person body")
		await fixture.ticks(51)
		# Physics may catch up several ticks before the next presentation update.
		await tree.process_frame
		await tree.create_timer(0.0).timeout
		expect(p.third_person_left == 0.0 and absf(p.camera.position.z) < 0.01, "Fate TPS must return after one second even while a short star is active")
		p.clear_doping()
		p._contact_left = 0.0
		p.dash_left = 0.0
		p.receive_contact(100000, 0)
		expect(course.status == "failed" and ui.state == "RESULT", "Second death in the same run must fail without another offer")
	print("FATE awakenings: 70%+star4/anchor6, 60%+haste6/titan5, 100%+star3/25%-warp; Space/RMB/button; one-second TPS and one-per-run checked")
	for method in ["timeout", "restart", "button"]:
		await start()
		await die(0.92, "health")
		var uses: int = session.chronicle.data.fate_revives_used
		if method == "timeout": await fixture.ticks(301)
		elif method == "restart":
			fixture.key(KEY_R, true)
			fixture.key(KEY_R, false)
		else: ui.fate.decline_button.pressed.emit()
		expect(course.status == "failed" and ui.state == "RESULT" and session.chronicle.data.fate_revives_used == uses, "Timeout/R/decline must show failure without spending a token")
	await start()
	await die(0.92, "health")
	var saved_path: String = session.chronicle.path
	session.chronicle.path = directory.path_join("missing/runs.json")
	var uses: int = session.chronicle.data.fate_revives_used
	ui.fate.accept_button.pressed.emit()
	expect(course.status == "fate_offer" and not session.fate_used and session.chronicle.data.fate_revives_used == uses and ui.fate.access.text.contains("저장 실패"), "Save failure must leave a retryable offer without resurrection or payment")
	session.chronicle.path = saved_path
	course.fate_rng.seed = seed_for("guardian", false)
	ui.fate.accept_button.pressed.emit()
	expect(session.fate_used, "Saving again within the countdown must revive once")
	await gate()
	expect(session.last_result.won and session.last_result.new_unlock and session.last_result.fate_used and not session.last_result.fate_penalty and session.last_result.bonus_delta == session.character.b0, "Random revived clear must unlock the full Lv1 passive")
	var hero: String = session.character.id
	await start("hof", hero)
	course.fate_rng.seed = seed_for("guardian")
	await die(0.92, "health")
	ui.fate.accept_button.pressed.emit()
	await gate()
	var metrics: Dictionary = session.last_result.metrics
	var clean := Chronicle.performance(metrics)
	expect(session.last_result.fate_penalty and session.last_result.grade == "A" and session.last_result.exp_gained == 70 and is_equal_approx(session.last_result.score, float(clean.score) * 0.85), "HoF revived clear must multiply the actual score by 0.85, cap at A, award its EXP")
	expect(ui.result.reward_label.text.contains("×0.85") and session.chronicle.data.hall.size() == 1, "Result UI must disclose the penalty without extra ownership")
	expect(Economy.new(saved_path).chronicle.data.fate_revives_used == session.chronicle.data.fate_revives_used, "Usage statistics must persist")
	ui.audio.play_heartbeat()
	ui.audio.play_chime()
	for frame in ui.audio.render_frames(22050):
		expect(is_finite(frame.x) and absf(frame.x) <= 0.8, "Heartbeat/chime audio must remain bounded")
	expect(not ui.audio.unlocked if DisplayServer.get_name() == "headless" else true, "Headless must not open an audio device")
	print("FATE settlement: Random full unlock; HoF %.3f -> %.3f / A +70 EXP; timeout, decline, disk retry, wallet persistence checked" % [clean.score, session.last_result.score])
	course.free()
	course = null
	ui = null
	for name in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(name))
	DirAccess.remove_absolute(directory)
	return failures


func start(mode: String = "random", id: String = "knight_ember_guard") -> void:
	if course.status != "idle":
		expect(course.reset_run() == OK, "Reset must release a previous run")
	if not session.drafting: expect(session.begin_draft(mode, id) == OK, "Draft must initialize")
	else: expect(session.select_mode(mode, id) == OK, "Mode must bind")
	if mode == "random": session.selected = id
	ui.open_lobby(session)
	ui.start_selected()
	await fixture.ticks(2)


func die(progress: float, reason: String) -> void:
	var p = course.player
	p.position = Vector3(0, 0.03, -course.length * progress)
	p.elapsed = 200.0
	p.clear_doping()
	p.dash_left = 0.0
	p._contact_left = 0.0
	if reason == "fall":
		p.position.x = course.width_at(-p.position.z) * 0.5 + 1
		p.position.y = -6
		await fixture.ticks(1)
	else:
		p.receive_contact(100000, 0)


func gate() -> void:
	# Endpoint fixture only; balance_audit separately covers complete no-death runs.
	course.player.position = Vector3(0, 0.03, -course.length + 0.5)
	course.player.velocity = Vector3.ZERO
	course.player.elapsed = 210.0
	course.player.clear_doping()
	for tick in 30:
		await fixture.ticks(1)
		if course.status != "running": break
	expect(course.status == "cleared", "Actual gate must settle a revived run")


func seed_for(kind: String, offer_draw: bool = true) -> int:
	var rng := RandomNumberGenerator.new()
	for value in 1000:
		rng.seed = value
		if offer_draw: rng.randf()
		if Chronicle.fate_awakening(rng.randf()).id == kind: return value
	return -1


func check_math_and_wallet() -> void:
	expect(Chronicle.fate_offer_probability(0.2) == 0.0 and Chronicle.fate_offer_probability(0.549999) == 0.0 and Chronicle.fate_offer_probability(1.0) == 0.0, "Offer must exclude early deaths and completed runs")
	for d in [0.55, 0.65, 0.8, 0.899]:
		expect(is_equal_approx(Chronicle.fate_offer_probability(d), 0.35 + 0.65 * pow((d - 0.55) / 0.45, 0.6)), "Offer probability must match the prescribed curve")
	expect(Chronicle.fate_offer_probability(0.9) == 1.0 and Chronicle.fate_offer_probability(0.92) == 1.0, "Last 144m must be guaranteed")
	var rng := RandomNumberGenerator.new()
	rng.seed = 909
	var counts := {"guardian": 0, "tempest": 0, "miracle": 0}
	for index in 10000: counts[Chronicle.fate_awakening(rng.randf()).id] += 1
	for index in 3:
		var id: String = ["guardian", "tempest", "miracle"][index]
		expect(absf(counts[id] / 10000.0 - [0.5, 0.35, 0.15][index]) < 0.02, "Seeded roulette distribution drift")
	for sample in [[800.0, 100.0], [1324.8, 28.8], [1410.0, 5.0], [1430.0, 0.0]]:
		expect(is_equal_approx(Chronicle.fate_warp(sample[0], 1440), sample[1]), "Warp must preserve the 100m and 25m-before-goal caps")
	var perfect := {"time_seconds": 180.0, "health_ratio": 1.0, "rescues": 0}
	expect(Chronicle.performance(perfect).score == 100.0 and Chronicle.performance(perfect).exp == 100 and Chronicle.performance(perfect, true).score == 85.0 and Chronicle.performance(perfect, true).grade == "A", "No-death score must remain 100/S; revived perfect score must be 85/A")
	var path := directory.path_join("legacy-v3.json")
	var legacy := Chronicle.new(path).data.duplicate(true)
	for key in Chronicle.FATE_DEFAULTS: legacy.erase(key)
	var file := FileAccess.open(path, FileAccess.WRITE)
	file.store_string(JSON.stringify(legacy))
	file.close()
	var store := Chronicle.new(path)
	expect(store.error == OK and store.data.daily_free_fate_tokens == 1 and store.data.hall == legacy.hall, "Old v3 saves must gain one free token without changing progression")
	var next := store.data.duplicate(true)
	next.runs = 1
	next.fate_shards = 7
	expect(store.save(next) == OK and store.consume_fate_revive(1).source == "daily_free", "First accepted revive must spend the free token")
	expect(store.consume_fate_revive(1).error != OK, "Run receipt must prevent repeated spending")
	next = store.data.duplicate(true)
	next.runs = 2
	expect(store.save(next) == OK and store.consume_fate_revive(2).source == "JAM FREE AD-PASS" and store.data.fate_shards == 7, "Jam fallback must be free and leave future shards untouched")
	next = store.data.duplicate(true)
	next.runs = 3
	next.fate_day = Time.get_date_string_from_unix_time(int(Time.get_unix_time_from_system()) - 86400)
	expect(store.save(next) == OK and store.consume_fate_revive(3).source == "daily_free" and store.data.fate_revives_used == 3 and store.data.fate_ad_passes == 1, "UTC day rollover must replenish once and persist cumulative uses")
	next = store.data.duplicate(true)
	for key in Chronicle.FATE_DEFAULTS: next.erase(key)
	expect(store.save(next) == ERR_INVALID_DATA, "Saving must not silently erase an existing wallet")
	for bad in ["2026-13-01", "2026-02-30", "not-a-date"]:
		next = store.data.duplicate(true)
		next.fate_day = bad
		expect(store.save(next) == ERR_INVALID_DATA, "Malformed wallet dates must be rejected without engine warnings")
	print("FATE math: offer 0/35%%-curve/100%%, roulette 10000 draws %s, warp caps and v3 wallet migration/free/pass/day rollover checked" % str(counts))
