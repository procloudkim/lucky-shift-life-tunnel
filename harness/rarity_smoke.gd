extends RefCounted

const Catalog := preload("res://scripts/core/character_catalog.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const Chronicle := preload("res://scripts/core/chronicle_store.gd")
const Fixture := preload("res://harness/runner_smoke.gd")
const Hazard := preload("res://scripts/level/tunnel_hazard.gd")
const Spawns := preload("res://scripts/level/doping_spawn.gd")
const TIERS := ["Normal", "Rare", "SR", "SSR", "SSSR"]
const COUNTS := {"Normal": 24, "Rare": 20, "SR": 10, "SSR": 5, "SSSR": 1}
const BANDS := {"Rare": [1.15, 1.30], "SR": [1.45, 1.65], "SSR": [1.90, 2.10], "SSSR": [2.50, 2.80]}
var failures: PackedStringArray = []
var directory: String
var table := []
var battles := []
var lottery := {}
var hidden_id := ""
var fixture: Fixture

func expect(ok: bool, label: String) -> void:
	if not ok: failures.append("RARITY-01: " + label)

func run(tree: SceneTree) -> PackedStringArray:
	directory = "user://rarity-01-%d" % OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	var session := Economy.new(directory.path_join("fresh.json"))
	check_catalog(session)
	check_lottery(session)
	check_storage()
	fixture = Fixture.new()
	fixture.tree = tree
	fixture.economy = Economy.new(directory.path_join("combat.json"))
	await check_damage()
	fixture.cleanup_world()
	expect(table.size() == 60 and battles.size() == 180, "Incomplete profile/battle case count")
	var output := "res://build/validation/rarity-01"
	DirAccess.make_dir_recursive_absolute(output)
	FileAccess.open(output.path_join("report.json"), FileAccess.WRITE).store_string(JSON.stringify({"completed": failures.is_empty(), "profiles": table, "lottery": lottery, "battles": battles, "failures": failures, "scope": "Base rarity only; conditional traits disabled in this bench. Stationary neutral target bench resets motion each physics tick, preserves fire scheduling and native hit path."}, "  "))
	for file in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	print("RARITY-01 COMPLETE: %d profiles, %d native-hit battles, 50000 tier-first draws, old saves/owned hidden/retries; %d failures" % [table.size(), battles.size(), failures.size()])
	return failures

func check_catalog(session: Economy) -> void:
	var frozen: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://harness/fixtures/rarity-base-catalog.json"))
	var base_catalog: Dictionary = frozen.characters
	var counts := {}
	var normal_dps := {}
	var ssr_elements := {}
	var ssr_schools := {}
	expect(base_catalog.size() == 60 and session.chronicle.catalog.size() == 60, "60 original IDs required")
	for id in session.chronicle.catalog:
		var card: Dictionary = session.chronicle.catalog[id]
		expect(base_catalog.has(id), "Original ID missing: " + id)
		for key in base_catalog[id]:
			var before = base_catalog[id][key]
			expect(absf(float(card[key]) - float(before)) < 1e-10 if before is float else card[key] == before, "Base field changed: %s.%s" % [id, key])
		counts[card.rarity] = int(counts.get(card.rarity, 0)) + 1
		if card.rarity == "Normal": normal_dps[card.base] = maxf(float(normal_dps.get(card.base, 0.0)), float(card.damage) / float(card.interval))
		if card.rarity == "SSSR": hidden_id = id
		if card.rarity == "SSR":
			ssr_elements[card.element] = true
			ssr_schools[card.school] = true
	expect(counts == COUNTS, "Exact 24/20/10/5/1 rarity counts")
	expect(ssr_elements.size() == 4 and ssr_schools.size() == 3, "SSR must span all elements and schools")
	for base in Catalog.BASES:
		var per_base := {}
		var normal_schools := {}
		for card in session.chronicle.catalog.values():
			if card.base != base.id: continue
			per_base[card.rarity] = int(per_base.get(card.rarity, 0)) + 1
			if card.rarity == "Normal": normal_schools[card.school] = true
		expect(per_base.get("Rare") == 4 and per_base.get("SR") == 2 and per_base.get("SSR") == 1 and normal_schools.size() == 3, "Per-archetype allocation: " + str(base.id))
	for id in session.chronicle.catalog:
		var card: Dictionary = session.chronicle.catalog[id]
		var profile := session.profile_for(id)
		var dps := float(profile.damage) / float(profile.interval)
		var ratio := dps / float(normal_dps[card.base])
		if card.rarity == "Normal":
			expect(profile.damage == card.damage and profile.interval == card.interval and card.rarity_damage_scale == 1.0, "Normal keeps complete base combat: " + id)
		else:
			var band: Array = BANDS[card.rarity]
			expect(ratio >= band[0] - 1e-9 and ratio <= band[1] + 1e-9, "Sustained DPS band: " + id)
		for key in ["mass", "balance", "speed", "interval", "health", "range", "recoil", "b0", "shift_cooldown", "vision"]:
			expect(profile[key] == card[key], "Rarity changed non-damage base value: %s.%s" % [id, key])
		expect(profile.hof_level == 1 and not profile.has("run_grade"), "Rarity, initial HoF level and unearned run grade are distinct")
		var repeated := session.profile_for(id)
		profile.damage *= 10.0
		expect(session.profile_for(id) == repeated and session.chronicle.catalog[id].damage == card.damage, "Fresh profile must prevent repeated rarity application")
		session.chronicle.data.legacy_bonuses.damage = 12.5
		session.chronicle.data.legacy_bonuses.speed = 20.0
		var grown := session.profile_for(id)
		expect(absf(float(grown.damage) - float(repeated.damage) * 1.125) < 1e-9 and absf(float(grown.interval) - float(card.interval) / 1.2) < 1e-9 and grown.b0 == card.b0, "Common bonuses apply once, rarity never changes b0")
		session.chronicle.data.legacy_bonuses.damage = 0.0
		session.chronicle.data.legacy_bonuses.speed = 0.0
		table.append({"id": id, "rarity": card.rarity, "base": card.base, "element": card.element, "school": card.school, "base_stats": base_catalog[id], "profile": repeated, "neutral_dps": dps, "normal_max_dps": normal_dps[card.base], "dps_ratio": ratio, "traits_enabled_in_benchmark": false})

func check_lottery(session: Economy) -> void:
	expect(Economy.RARITY_WEIGHTS == {"Normal":55.0,"Rare":30.0,"SR":12.0,"SSR":3.0}, "Exact tier probability contract")
	var spawn_before := Spawns.generate(260816, 1440.0, [])
	var expected_unowned := {}
	for tier in Economy.RARITY_WEIGHTS:
		var ids: Array = session.draw_weights("", tier).keys()
		for index in floori(ids.size() * 0.5): session.chronicle.data.hall[ids[index]] = {"level": 1, "exp": 0, "clears": 1, "best_grade": ""}
		var owned := floori(ids.size() * 0.5)
		expected_unowned[tier] = (ids.size() - owned) * 2.5 / (owned + (ids.size() - owned) * 2.5)
		var weights := session.draw_weights("", tier)
		for id in weights:
			expect(weights[id] == (1.0 if session.chronicle.data.hall.has(id) else 2.5), "Conditional ownership weight")
		expect(not session.draw_weights(str(ids[0]), tier).has(ids[0]), "Reroll excludes previous inside its tier")
	var clone := Economy.new(directory.path_join("clone.json"))
	clone.chronicle.data = session.chronicle.data.duplicate(true)
	var full := Economy.new(directory.path_join("full.json"))
	for id in full.chronicle.catalog: full.chronicle.data.hall[id] = {"level": 1, "exp": 0, "clears": 1, "best_grade": ""}
	var empty := Economy.new(directory.path_join("empty.json"))
	for sample in [session, clone, full, empty]: sample.rng.seed = 260116
	for index in 1000:
		var id := session.draw()
		expect(id == clone.draw(), "Equal seed/ownership must reproduce IDs")
		var tier: String = session.chronicle.catalog[id].rarity
		expect(full.chronicle.catalog[full.draw()].rarity == tier and empty.chronicle.catalog[empty.draw()].rarity == tier, "Ownership must not alter the rarity roll sequence")
	var observed := {}
	var missing := {}
	var seen := {}
	session.rng.seed = 260117
	for index in 50000:
		var id := session.draw()
		var tier: String = session.chronicle.catalog[id].rarity
		observed[tier] = int(observed.get(tier, 0)) + 1
		if not session.chronicle.data.hall.has(id): missing[tier] = int(missing.get(tier, 0)) + 1
		seen[id] = true
	for tier in Economy.RARITY_WEIGHTS:
		var p := float(Economy.RARITY_WEIGHTS[tier]) / 100.0
		expect(absf(float(observed[tier]) / 50000.0 - p) < 6.0 * sqrt(p * (1.0 - p) / 50000.0), "Tier probability within six binomial standard errors: " + tier)
		var q: float = expected_unowned[tier]
		expect(absf(float(missing[tier]) / float(observed[tier]) - q) < 6.0 * sqrt(q * (1.0 - q) / float(observed[tier])), "Unowned probability inside tier: " + tier)
	expect(seen.size() == 59 and not seen.has(hidden_id) and not session.draw_weights().has(hidden_id), "Hidden ID excluded even when owned")
	expect(Spawns.generate(260816, 1440.0, []) == spawn_before, "Lottery must not consume spawn RNG")
	var draft := Economy.new(directory.path_join("draft.json"))
	draft.chronicle.data.hall[hidden_id] = {"level": 1, "exp": 0, "clears": 1, "best_grade": ""}
	expect(draft.begin_draft() == OK and draft.rerolls_left == 3, "Three rerolls on a fresh session")
	for left in [2, 1, 0]:
		var prior := draft.selected
		expect(draft.reroll() == OK and draft.selected != prior and draft.rerolls_left == left, "Reroll edge/count")
		var current := draft.selected
		expect(draft.select_mode("hof", hidden_id) == OK and draft.select_mode("random") == OK and draft.selected == current and draft.rerolls_left == left, "Mode switch keeps the candidate and budget")
	expect(draft.reroll() == ERR_UNAVAILABLE and draft.begin_draft() == ERR_BUSY, "Exhausted/reopened draft must not reset")
	lottery = {"samples": 50000, "observed": observed, "unowned": missing, "expected_unowned": expected_unowned, "reproduced_draws": 1000, "eligible": seen.size(), "ownership_invariant_tiers": true, "spawn_rng_unchanged": true}
	print("RARITY lottery: ", JSON.stringify(lottery))

func check_storage() -> void:
	var session := Economy.new(directory.path_join("old.json"))
	var old := session.chronicle.data.duplicate(true)
	old.hall[hidden_id] = {"level": 2, "exp": 37, "clears": 3, "best_grade": "A"}
	old.runs = 7; old.clears = 3; old.rewarded_run = 6; old.last_character = hidden_id
	old.legacy_bonuses.damage = 7.5; old.legacy_bonuses.speed = 2.0
	old.daily_free_fate_tokens = 0; old.fate_shards = 19; old.fate_revives_used = 2; old.fate_ad_passes = 1; old.fate_last_run = 5
	var original := JSON.stringify(old)
	FileAccess.open(session.chronicle.path, FileAccess.WRITE).store_string(original)
	var pre_fate := old.duplicate(true)
	for key in Chronicle.FATE_DEFAULTS: pre_fate.erase(key)
	var old_path := directory.path_join("pre-fate.json")
	var pre_fate_bytes := JSON.stringify(pre_fate)
	FileAccess.open(old_path, FileAccess.WRITE).store_string(pre_fate_bytes)
	var defaults := Chronicle.new(old_path)
	expect(defaults.error == OK and defaults.data.daily_free_fate_tokens == 1 and defaults.data.fate_shards == 0 and defaults.data.hall[hidden_id].level == 2 and FileAccess.get_file_as_string(old_path) == pre_fate_bytes, "Missing optional fields get defaults without rewriting or relocking old ownership")
	var loaded := Economy.new(session.chronicle.path)
	expect(loaded.chronicle.error == OK and loaded.chronicle.data == JSON.parse_string(original) and FileAccess.get_file_as_string(session.chronicle.path) == original, "Loading old v3 must preserve bytes, ownership, levels, legacy, wallet and reward counters")
	expect(loaded.begin_draft("hof", hidden_id) == OK and loaded.begin_run() == OK and loaded.character.rarity == "SSSR" and loaded.character.hof_level == 2, "Previously owned hidden remains available for HoF")
	var before := loaded.chronicle.data.duplicate(true)
	DirAccess.make_dir_absolute(loaded.chronicle.path + ".tmp")
	var metrics := {"time_seconds": 210.0, "health_ratio": 1.0, "rescues": 0}
	expect(loaded.finish_run(true, metrics) != OK and loaded.active and loaded.chronicle.data == before, "Failed hidden HoF settlement stays retryable")
	DirAccess.remove_absolute(loaded.chronicle.path + ".tmp")
	expect(loaded.finish_run(true, metrics) == OK and loaded.last_result.run_grade == "S" and loaded.last_result.grade == "S" and loaded.last_result.rarity == "SSSR", "Run grade and rarity use separate fields without breaking existing callers")
	expect(loaded.chronicle.data.hall[hidden_id].level == 3 and loaded.chronicle.data.hall[hidden_id].exp == 10, "Existing HoF formula/EXP: Lv2 37 + 100 becomes Lv3 10")
	var once := loaded.chronicle.data.duplicate(true)
	loaded.finish_run(true, metrics)
	expect(loaded.chronicle.data == once and once.fate_shards == 19 and once.fate_last_run == 5, "No duplicate reward or wallet mutation")
	var card: Dictionary = loaded.chronicle.catalog[hidden_id]
	expect(absf(float(loaded.chronicle.shared_bonuses()[card.reward]) - (float(old.legacy_bonuses[card.reward]) + Chronicle.buff(card.b0, 3))) < 1e-9, "SSSR rarity never multiplies permanent b0/Buff(L)")
	var reward := Economy.new(directory.path_join("new.json"))
	var rare_id := ""
	for id in reward.chronicle.catalog:
		if reward.chronicle.catalog[id].rarity == "SSR": rare_id = id; break
	expect(reward.begin_draft() == OK, "Random draft")
	reward.selected = rare_id
	expect(reward.begin_run() == OK and reward.finish_run(true) == OK and reward.last_result.new_unlock, "Random SSR uses the existing unlock path")
	expect(is_equal_approx(reward.last_result.bonus_delta, reward.character.b0), "SSR Random reward is exactly b0")
	expect(reward.begin_draft() == OK, "New actual run renews draft budget")
	reward.selected = rare_id
	expect(reward.rerolls_left == 3 and reward.begin_run() == OK and reward.finish_run(true) == OK and reward.last_result.bonus_delta == 0.0 and reward.last_result.exp_gained == 0, "Duplicate Random unlock keeps existing no-extra-reward rule")

func check_damage() -> void:
	for id in fixture.economy.chronicle.catalog:
		var profile := fixture.economy.profile_for(id)
		for scenario in ["single", "swarm", "armored"]:
			fixture.make_world(100.0)
			var player := fixture.spawn(profile, 100.0)
			# This RARITY-01 bench measures base output; traits have their own active-hit audit.
			player._trait_rule = {}
			player.set_physics_process(false)
			player.external_tilt = true
			player.tilt_angle = 0.0
			var enemies := []
			for index in (3 if scenario == "swarm" else 1):
				var enemy := Hazard.new()
				enemy.kind = "armored" if scenario == "armored" else "swarm"
				enemy.position = Vector3(0, 1.2, -1.5 - index * 0.25)
				fixture.world.add_child(enemy)
				enemy.set_physics_process(false)
				if enemy.kind == "swarm":
					# Aim at the exposed carapace for the neutral damage comparison.
					enemy.rotation.y = PI if profile.weapon == "blade" else PI*.5
					enemy.position.y += 1.47-enemy.hit_regions[1].get_child(0).global_position.y
				if profile.weapon in ["blade","launcher","rift"] and enemy.kind == "armored":
					enemy.rotation.y = PI
				if profile.weapon in ["staff","launcher"] and scenario == "swarm":
					# This neutral-output bench places all three shells inside the full-damage centre.
					enemy.position.z = -1.5
					enemy.position.x = (index-1)*.06
				enemy.set_meta("element", ""); enemy.set_meta("role", "")
				enemies.append(enemy)
			await fixture.ticks(2)
			var contacts := []
			var shot_times := []
			var recoil := []
			player.attack_resolved.connect(func(event): contacts.append(event.contacts.duplicate(true)); shot_times.append(event.time); recoil.append(event.recoil_impulse))
			fixture.mouse(MOUSE_BUTTON_LEFT, true)
			player.set_physics_process(true)
			for tick in 600:
				# Stationary neutral-fire bench only; the actual fire scheduler and hit path run at 60 Hz.
				player.position = Vector3(0, .02, 0); player.velocity = Vector3.ZERO
				await fixture.ticks(1)
				if enemies.all(func(enemy): return enemy.dead): break
			fixture.mouse(MOUSE_BUTTON_LEFT, false)
			while player.swing != null or not player.projectiles.is_empty(): await fixture.ticks(1)
			player.set_physics_process(false)
			expect(enemies.all(func(enemy): return enemy.dead), "%s/%s did not destroy native targets" % [id, scenario])
			var damage_hits := 0
			for hit_group in contacts:
				var ids := {}
				for contact in hit_group:
					expect(not ids.has(contact.target) and absf(float(contact.amount) - float(profile.damage)) < 1e-8, "Neutral damage/once-per-target: %s/%s" % [id, scenario])
					ids[contact.target] = true; damage_hits += 1
			var expected_recoil := 1.0 + .35 * (1.0 - exp(-(maxf(1.0, float(profile.damage) / float(fixture.economy.chronicle.catalog[id].damage)) - 1.0)))
			expect(absf(player.recoil_output - expected_recoil) < 1e-9 and contacts.size() == player.shots, "Rarity output uses the existing recoil formula once per shot")
			for index in recoil.size():
				var pattern: Array = player.RECOIL_PATTERNS[profile.weapon]
				var expected_impulse := float(profile.recoil) * expected_recoil * float(pattern[index % pattern.size()]) * player.resistance
				expect(absf(float(recoil[index]) - expected_impulse) < 1e-6, "Actual rarity recoil is applied once, independent of target count")
			battles.append({"id": id, "base": profile.base, "rarity": profile.rarity, "scenario": scenario, "hp_per_target": 180 if scenario == "armored" else 35, "shots": player.shots, "times": shot_times, "damage_hits": damage_hits, "damage": profile.damage, "interval": profile.interval, "recoil": recoil, "ttk": shot_times.back() - shot_times.front() if not shot_times.is_empty() else -1.0})
	for base in Catalog.BASES:
		for scenario in ["single", "swarm", "armored"]:
			var prior_best := INF
			for tier in TIERS:
				var rows := battles.filter(func(row): return row.base == base.id and row.scenario == scenario and row.rarity == tier)
				if rows.is_empty(): continue
				var best := INF
				var worst := 0.0
				for row in rows: best = minf(best, row.ttk); worst = maxf(worst, row.ttk)
				expect(worst <= prior_best + 1.0 / 60.0 + 1e-8, "Neutral destruction-time reversal: %s/%s/%s %.4f > %.4f" % [base.id, scenario, tier, worst, prior_best])
				prior_best = best
