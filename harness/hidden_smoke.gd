extends RefCounted

const Economy := preload("res://scripts/core/economy_service.gd")
const Fixture := preload("res://harness/runner_smoke.gd")
const Course := preload("res://scenes/main.tscn")
const HIDDEN := Economy.HIDDEN_ID
const HERO := "knight_ember_guard"
const METRICS := {"time_seconds":180.0,"health_ratio":1.0,"rescues":1,"mastery_flip":true,"mastery_clutch":true}
var f := Fixture.new()
var failures: PackedStringArray = []
var records := []
var directory: String
var p

func check(ok: bool, label: String) -> void:
	if not ok: failures.append("RARITY-03: " + label)

func run(tree: SceneTree) -> PackedStringArray:
	f.tree = tree
	directory = "user://rarity-03-%d" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(directory)
	f.economy = Economy.new(directory.path_join("unused.json"))
	check_storage()
	await check_physics()
	await check_course_and_ui()
	f.cleanup_world()
	failures.append_array(f.failures)
	DirAccess.make_dir_recursive_absolute("res://build/validation/rarity-03")
	FileAccess.open("res://build/validation/rarity-03/hidden.json",FileAccess.WRITE).store_string(JSON.stringify({"completed":failures.is_empty(),"failures":failures,"records":records}, "  ",true,true))
	for name in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(name))
	DirAccess.remove_absolute(directory)
	print("RARITY-03 COMPLETE: real recoil recovery + clutch + full course, protection/Fate exclusions, discovery/challenge/ownership, retry, atomic reward and legacy owner; %d failures" % failures.size())
	return failures

func start(e: Economy, id: String = HERO) -> void:
	check(e.begin_draft() == OK, "draft")
	e.selected = id
	check(e.begin_run() == OK, "start ordinary test run")

func check_storage() -> void:
	for index in 6:
		var e := Economy.new(directory.path_join("denied%d.json" % index))
		check(not e.hidden_found() and e.begin_draft() == OK, "undiscovered default")
		check(e.select_hidden_challenge() == ERR_UNAVAILABLE, "discovery required for challenge")
		e.selected = HIDDEN
		check(e.begin_run() == ERR_UNAVAILABLE and e.chronicle.data.runs == 0, "direct hidden selection cannot bypass discovery")
		e.selected = HERO
		check(e.begin_run() == OK, "ordinary entry")
		var metrics := METRICS.duplicate()
		if index == 0: metrics.mastery_flip = false
		if index == 1: metrics.mastery_clutch = false
		if index == 2: metrics.erase("mastery_flip"); metrics.erase("mastery_clutch")
		if index == 3: check(e.consume_fate_revive().error == OK, "Fate receipt")
		if index == 4: metrics.mastery_flip = "true"
		check(e.finish_run(index != 5, metrics) == OK and not e.hidden_found(), "missing/typed/Fate/death discovery exclusion %d" % index)
	var e := Economy.new(directory.path_join("atomic.json"))
	start(e)
	var before := e.chronicle.data.duplicate(true)
	var bytes := FileAccess.get_file_as_string(e.chronicle.path)
	DirAccess.make_dir_absolute(e.chronicle.path + ".tmp")
	check(e.finish_run(true,METRICS) != OK and e.active and e.chronicle.data == before, "failed write cannot publish discovery or reward")
	check(FileAccess.get_file_as_string(e.chronicle.path) == bytes, "failed write preserves save bytes")
	DirAccess.remove_absolute(e.chronicle.path + ".tmp")
	check(e.finish_run(true,METRICS) == OK and e.last_result.hidden_discovered_now, "retry commits discovery with ordinary clear")
	check(e.chronicle.data.hall.size() == 1 and not e.chronicle.data.hall.has(HIDDEN), "discovery is not ownership")
	var once := e.chronicle.data.duplicate(true)
	check(e.finish_run(true,METRICS) == OK and e.chronicle.data == once, "discovery settlement idempotent")
	e = Economy.new(e.chronicle.path)
	check(e.hidden_found() and e.begin_draft() == OK and e.reroll() == OK, "discovery reload and ordinary reroll")
	var candidate := e.selected
	var rng_state := e.rng.state
	check(e.select_hidden_challenge() == OK and e.mode == "random" and e.hidden_challenge, "challenge reuses Random settlement")
	check(e.reroll() == ERR_UNAVAILABLE and e.rng.state == rng_state, "challenge cannot reroll or consume draw RNG")
	check(e.select_mode("hof",HERO) == OK and e.select_mode("random") == OK and e.selected == candidate and e.rerolls_left == 2, "mode switches retain candidate and budget")
	for attempt in 2:
		if not e.drafting: check(e.begin_draft() == OK, "new retry draft")
		check(e.select_hidden_challenge() == OK and e.begin_run() == OK, "retry without added currency or limit")
		check(e.character.id == HIDDEN and e.finish_run(false) == OK, "failed hidden challenge")
		e = Economy.new(e.chronicle.path)
		check(e.hidden_found() and not e.chronicle.data.hall.has(HIDDEN) and e.chronicle.data.clears == 1, "failure keeps discovery, not ownership")
	check(e.begin_draft() == OK and e.select_hidden_challenge() == OK and e.begin_run() == OK, "third challenge")
	check(e.consume_fate_revive().error == OK, "challenge Fate allowed")
	check(e.finish_run(true,METRICS) == OK, "Fate challenge clear")
	check(e.last_result.new_unlock and e.last_result.exp_gained == 0 and not e.last_result.fate_penalty and not e.last_result.hidden_discovered_now, "challenge uses existing Random unlock, no discovery condition replay")
	check(is_equal_approx(e.last_result.bonus_delta,float(e.character.b0)) and e.chronicle.data.hall[HIDDEN].level == 1, "one canonical b0, no rarity multiplier")
	once = e.chronicle.data.duplicate(true)
	check(e.finish_run(true,METRICS) == OK and e.chronicle.data == once, "hidden reward paid once")
	check(e.begin_draft() == OK and e.select_hidden_challenge() == OK and e.mode == "hof" and not e.hidden_challenge, "owned hidden routes to existing HoF")
	check(e.begin_run() == OK and e.finish_run(true,{"time_seconds":180.0,"health_ratio":1.0,"rescues":0}) == OK, "owned hidden S clear")
	check(e.last_result.grade == "S" and e.last_result.exp_gained == 100 and e.last_result.level_after == 2 and e.last_result.exp_after == 50, "unchanged S EXP and growth")
	check(not e.draw_weights().has(HIDDEN), "owned hidden remains excluded from regular draw")
	var old := e.chronicle.data.duplicate(true)
	old.erase("hidden_discovered")
	old.legacy_bonuses.damage = 3.25
	old.fate_shards = 17
	var old_path := directory.path_join("old-owner.json")
	var file := FileAccess.open(old_path,FileAccess.WRITE)
	file.store_string(JSON.stringify(old)); file.close()
	bytes = FileAccess.get_file_as_string(old_path)
	var decoded: Dictionary = JSON.parse_string(bytes)
	var owner := Economy.new(old_path)
	check(owner.hidden_found() and owner.chronicle.error == OK and FileAccess.get_file_as_string(old_path) == bytes, "legacy hidden owner is recognized without rewriting")
	for key in old:
		check(owner.chronicle.data[key] == decoded[key], "legacy field retained: " + key)
	check(owner.begin_draft() == OK and owner.select_hidden_challenge() == OK and owner.mode == "hof", "legacy ownership not relocked")
	var stale := Economy.new(old_path)
	check(owner.begin_run() == OK and stale.chronicle.save(stale.chronicle.data) == ERR_BUSY, "stale save protection remains")
	check(owner.consume_fate_revive().error == OK and owner.finish_run(true,{"time_seconds":180.0,"health_ratio":1.0,"rescues":0}) == OK, "owned Fate settlement")
	check(owner.last_result.grade == "A" and owner.last_result.exp_gained == 70 and owner.last_result.fate_penalty, "owned hidden keeps A cap and 0.85 score penalty")
	old.hidden_discovered = 1
	file = FileAccess.open(directory.path_join("invalid.json"),FileAccess.WRITE)
	file.store_string(JSON.stringify(old)); file.close()
	var invalid := Economy.new(directory.path_join("invalid.json"))
	check(invalid.chronicle.error != OK and invalid.begin_draft() != OK, "invalid discovery field fails closed")
	print("RARITY-03 storage checked: exclusions, atomic retry, challenge retries, Fate unlock, one b0, legacy owner, S100/Lv2/50 and Fate A70")

func fresh(angle: float = 0.18) -> void:
	f.make_world(12.0)
	f.world.get_child(0).rotation.z = -angle
	f.world.get_child(0).position.y = -0.5 / cos(angle)
	p = f.spawn(f.economy.profile_for("knight_ember_assault"),12.0)
	p.sync_tunnel(12.0,angle)
	await f.ticks(5)

func steer() -> void:
	var correction: float = -p.position.x * 2.0 - p.velocity.x
	f.key(KEY_A, correction < -0.15)
	f.key(KEY_D, correction > 0.15)

func check_physics() -> void:
	for protection in ["","GRAVITY_ANCHOR","INVINCIBLE_STAR","expired","after"]:
		await fresh()
		if protection in ["GRAVITY_ANCHOR","INVINCIBLE_STAR"]: p.apply_doping(protection)
		if protection == "expired":
			p.apply_doping("INVINCIBLE_STAR")
			p.doping.INVINCIBLE_STAR = 0.1
		p.velocity.x = 0.8
		f.key(KEY_ALT,true)
		await f.ticks(1)
		f.key(KEY_ALT,false)
		for tick in 110:
			steer()
			await f.ticks(1)
			if p.flip_landings > 0: break
		check(p.flip_landings == 1 and p.last_flip_landing.get("surface") == "bridge", "real Alt floor contact " + protection)
		if protection == "after": p.apply_doping("GRAVITY_ANCHOR")
		for tick in 100:
			steer()
			await f.ticks(1)
			if p.mastery_flip_recovered: break
		check(p.mastery_flip_recovered == protection.is_empty(), "protection during flight/recovery excludes mastery " + protection)
		records.append({"protection":protection,"landing":p.last_flip_landing,"mastery":p.mastery_flip_recovered,"position":p.position,"velocity":p.velocity})
	await fresh(0.0)
	f.key(KEY_ALT,true); await f.ticks(1); f.key(KEY_ALT,false)
	await f.ticks(100)
	check(p.flip_landings == 1 and absf(p.last_flip_landing.applied) < 0.2 and not p.mastery_flip_recovered, "zero-recoil animation/landing is insufficient")
	# Boundary probes use a grounded body; preceding tests use actual landing impulses.
	p.set_physics_process(false)
	p.reset_mastery()
	for impulse in [0.1999,0.2]:
		p.last_flip_landing = {"surface":"bridge","applied":impulse}
		p._arm_mastery_recovery()
		check(p._mastery_landing.is_empty() == (impulse < 0.2), "landing impulse boundary")
	p.elapsed += 0.1
	p.position.x = 0.0; p.velocity.x = 0.0
	for tick in 9: p._observe_mastery_recovery(1.0/60.0,0.0)
	check(not p.mastery_flip_recovered, "passive friction without opposing A/D is insufficient")
	for tick in 8: p._observe_mastery_recovery(1.0/60.0,-1.0)
	check(not p.mastery_flip_recovered, "eight stable ticks are insufficient")
	p._observe_mastery_recovery(1.0/60.0,-1.0)
	check(p.mastery_flip_recovered, "nine controlled stable ticks qualify")
	for boundary in ["x","speed","expiry","shift"]:
		p.reset_mastery(); p.position.x = 0.0; p.velocity.x = 0.0
		p._arm_mastery_recovery(); p.elapsed += 0.1
		if boundary == "x": p.position.x = 12.0 * 0.5 * 0.3501
		if boundary == "speed": p.velocity.x = 0.5001
		if boundary == "expiry": p._mastery_landing.left = 1.0/60.0
		if boundary == "shift": p.position.x = p.bridge_width*.5-.1; check(p.try_shift(),"valid clutch interrupts recovery")
		for tick in 10: p._observe_mastery_recovery(1.0/60.0,-1.0)
		check(not p.mastery_flip_recovered, "unstable/expired/shift cannot substitute recovery " + boundary)
	p.reset_mastery(); p.position.x = 12.0*0.5*0.35; p.velocity.x = 0.5
	p._arm_mastery_recovery(); p.elapsed += 0.1
	for tick in 9: p._observe_mastery_recovery(1.0/60.0,-1.0)
	check(p.mastery_flip_recovered, "inclusive position and speed boundaries")
	for case in ["static","slow","threshold","grace","late","GRAVITY_ANCHOR","INVINCIBLE_STAR"]:
		p.reset_mastery(); p.clear_doping()
		p.position = Vector3(6.01 if case in ["grace","late"] else 5.8,0.02,p.position.z)
		p.velocity.x = 0.75 if case not in ["static","slow"] else (0.0 if case == "static" else 0.7499)
		p.dash_left = 0; p._update_edge()
		p.fall_elapsed = 0.25 if case == "grace" else (0.2501 if case == "late" else 0.0)
		if case in ["GRAVITY_ANCHOR","INVINCIBLE_STAR"]: p.apply_doping(case)
		p.try_shift()
		check(p.mastery_clutch == (case in ["threshold","grace"]), "clutch risk/protection/grace boundary " + case)
	p.mastery_flip_recovered = true; p.mastery_clutch = true
	p._fail("health")
	check(not p.mastery_flip_recovered and not p.mastery_clutch, "death clears mastery")
	p.revive_fate({"health":0.7,"buffs":{}},100)
	check(not p.mastery_flip_recovered and not p.mastery_clutch, "Fate does not inherit mastery")
	p.mastery_flip_recovered = true; p.mastery_clutch = true
	p.start_run(f.economy.profile_for(HERO))
	check(not p.mastery_flip_recovered and not p.mastery_clutch, "new run clears mastery")
	f.cleanup_world()
	print("RARITY-03 physics checked: real Alt, 0.20 impulse, opposite input + 0.15s stability, 2s window, 0.75 outward clutch / 0.25s grace and protection exclusions")

func check_course_and_ui() -> void:
	var session := Economy.new(directory.path_join("course.json"))
	var course = Course.instantiate()
	course.auto_start = false
	course.spawn_seed_override = 260816
	f.tree.root.add_child(course)
	var ui = course.get_node("UI")
	ui.open_lobby(session)
	check(ui.lobby.cells[HIDDEN].disabled and ui.lobby.cells[HIDDEN].text == "미확인\n???", "undiscovered UI conceals identity")
	session.selected = HERO
	ui.lobby.refresh()
	ui.lobby.start_button.pressed.emit()
	p = course.player
	await f.ticks(5)
	f.key(KEY_ALT,true); await f.ticks(1); f.key(KEY_ALT,false)
	for tick in 150:
		steer()
		await f.ticks(1)
		if p.mastery_flip_recovered: break
	f.key(KEY_A,false); f.key(KEY_D,false)
	check(p.mastery_flip_recovered and not p.has_doping("GRAVITY_ANCHOR") and not p.has_doping("INVINCIBLE_STAR"), "course: actual unprotected Alt control")
	records.append({"course_landing":p.last_flip_landing,"recovery_at":p.elapsed,"x":p.position.x,"vx":p.velocity.x})
	# Reach the actual edge through input, without changing position, impulse or course.
	f.key(KEY_D,true)
	for tick in 180:
		await f.ticks(1)
		if p.can_clutch(): break
	f.key(KEY_D,false)
	f.key(KEY_SHIFT,true); await f.ticks(1); f.key(KEY_SHIFT,false)
	check(p.mastery_clutch and p.rescues == 1 and not p.failed, "course: Shift at the real outward cliff risk")
	var pilot := preload("res://harness/tunnel_pilot.gd").new()
	for tick in 14400:
		if course.status != "running": break
		pilot.step(course)
		await f.ticks(1)
	for action in ["fire","special","flip","strafe_left","strafe_right","dash"]: Input.action_release(action)
	check(course.status == "cleared" and course.sections_seen.size() == 3 and not session.fate_used, "full unmodified 1440m no-Fate discovery run")
	check(session.hidden_found() and not session.chronicle.data.hall.has(HIDDEN), "gate stores discovery separately from hidden ownership")
	if course.status == "cleared":
		check(session.last_result.metrics.mastery_flip and session.last_result.metrics.mastery_clutch and session.last_result.hidden_discovered_now, "real gate carries both observed actions")
		check(ui.state == "RESULT" and ui.result.reward_label.text.contains("발견"), "result explains challenge availability")
		records.append({"course":session.last_result.metrics,"distance":-p.position.z,"kills":course.kills,"grade":session.last_result.grade})
		print("RARITY-03 FULL COURSE: %.3fs, %.3fm, HP %.1f, rescues %d, kills %d, discovered %s" % [p.elapsed,-p.position.z,p.health,p.rescues,course.kills,str(session.hidden_found())])
		await press_r()
		check(not ui.lobby.cells[HIDDEN].disabled and ui.lobby.cells[HIDDEN].text.contains("히든 도전"), "discovered slot opens challenge")
		var ordinary := session.selected
		ui.lobby.cells[HIDDEN].pressed.emit()
		check(not session.hidden_challenge and session.selected == ordinary and ui.lobby.preview.identity == HIDDEN and ui.lobby.deploy_button.text == "히든 도전", "Discovered card displays a challenge without selecting it")
		ui.lobby.deploy_button.pressed.emit()
		check(session.hidden_challenge and session.mode == "random" and session.character.id == HIDDEN, "Explicit challenge starts its existing profile and Random settlement")
		await f.ticks(1)
		course.player.receive_contact(100000,0)
		check(ui.state == "RESULT" and not session.chronicle.data.hall.has(HIDDEN), "challenge failure without reward")
		await press_r()
		ui.lobby.cells[HIDDEN].pressed.emit()
		ui.lobby.deploy_button.pressed.emit()
		await f.ticks(1)
		check(session.hidden_challenge and course.player.profile.id == HIDDEN and not course.player.mastery_flip_recovered, "UI retry keeps discovery and resets actions")
		# Endpoint fixture verifies hidden settlement/UI; the prior run traverses all 1440m.
		course.player.position = Vector3(0,0.03,-course.length+0.8)
		course.player.velocity = Vector3.ZERO
		course.player.elapsed = 210.0
		for tick in 60:
			await f.ticks(1)
			if course.status != "running": break
		check(course.status == "cleared" and session.last_result.new_unlock and session.last_result.exp_gained == 0 and is_equal_approx(session.last_result.bonus_delta,float(session.character.b0)), "hidden endpoint registers once with original b0")
		await press_r()
		ui.lobby.cells[HIDDEN].pressed.emit()
		check(session.mode == "random" and not session.hidden_challenge and ui.lobby.reward.text.contains("Lv.1") and ui.lobby.deploy_button.text == "이 캐릭터로 출격", "New owner can inspect the registered card")
		ui.lobby.deploy_button.pressed.emit()
		check(session.mode == "hof" and session.character.id == HIDDEN and not session.hidden_challenge, "Owned hidden character now deploys in HoF")
		var reloaded := Economy.new(session.chronicle.path)
		check(reloaded.hidden_found() and reloaded.chronicle.data.hall.has(HIDDEN), "discovery and ownership survive reload")
	else:
		print("RARITY-03 COURSE FAILED: %s %s time %.3f health %.1f actions %s/%s" % [course.status,str(p.position),p.elapsed,p.health,str(p.mastery_flip_recovered),str(p.mastery_clutch)])
	course.free()
	await f.ticks(2)

func press_r() -> void:
	f.key(KEY_R,true); await f.ticks(1); f.key(KEY_R,false)
	await f.tree.create_timer(0.0,false).timeout
