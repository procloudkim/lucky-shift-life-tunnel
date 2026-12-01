extends RefCounted

const Catalog := preload("res://scripts/core/character_catalog.gd")
const Chronicle := preload("res://scripts/core/chronicle_store.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const HERO := "knight_ember_assault"
const METRICS := [
	{"time_seconds": 210.0, "health_ratio": 1.0, "rescues": 0},
	{"time_seconds": 240.0, "health_ratio": 0.7, "rescues": 1},
	{"time_seconds": 280.0, "health_ratio": 0.7, "rescues": 2},
	{"time_seconds": 420.0, "health_ratio": 0.5, "rescues": 3},
	{"time_seconds": 600.0, "health_ratio": 0.4, "rescues": 4},
	{"time_seconds": 900.0, "health_ratio": 0.1, "rescues": 5}
]
var failures: PackedStringArray = []
var directory: String


func expect(condition: bool, message: String) -> void:
	if not condition:
		failures.append(message)


func run() -> PackedStringArray:
	directory = "user://tunnel-01-smoke-%d" % OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	check_matrix()
	check_math()
	check_draws()
	check_progression()
	check_storage()
	for file in DirAccess.get_files_at(directory):
		DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	return failures


func write_text(path: String, body: String) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	expect(file != null, "Test fixture must be writable")
	if file != null:
		file.store_string(body)
		file.close()


func check_matrix() -> void:
	var matrix := Catalog.generate()
	var names := {}
	var weapons := {}
	var bases := {}
	var elements := {}
	var schools := {}
	expect(matrix.size() == 60, "Matrix must contain exactly 60 unique IDs")
	for id in matrix:
		var card: Dictionary = matrix[id]
		names[card.name] = true
		weapons[card.weapon_id] = true
		bases[card.base] = int(bases.get(card.base, 0)) + 1
		elements[card.element] = int(elements.get(card.element, 0)) + 1
		schools[card.school] = int(schools.get(card.school, 0)) + 1
		expect(id == card.id and id == "%s_%s_%s" % [card.base, card.element, card.school], "Identity must bind all three axes")
		for key in ["mass", "balance", "damage", "speed", "health", "interval", "range", "recoil", "shift_cooldown", "vision", "b0"]:
			expect(is_finite(float(card[key])) and float(card[key]) > 0.0, "All character coefficients must be finite and positive")
		expect(card.element_multipliers.size() == 4 and card.enemy_multipliers.size() == 3 and card.reward in Chronicle.BONUS_KEYS, "Each character needs enemy matchups and a passive")
	expect(names.size() == 60 and weapons.size() == 60, "Every name and weapon identity must be unique")
	expect(bases.size() == 5 and bases.values().all(func(value): return value == 12), "Each of 5 bases must have 12 variants")
	expect(elements.size() == 4 and elements.values().all(func(value): return value == 15), "Each of 4 elements must have 15 variants")
	expect(schools.size() == 3 and schools.values().all(func(value): return value == 20), "Each of 3 schools must have 20 variants")
	expect(is_equal_approx(Catalog.matchup(matrix[HERO], "sky", "armored"), 1.5), "Element and enemy-role affinity must combine")
	expect(is_equal_approx(Catalog.matchup(matrix[HERO], "radiance", "armored"), 0.96), "Element weakness must reduce damage")
	print("TUNNEL-01 matrix: 60 IDs/names/weapon identities; bases 5x12, elements 4x15, schools 3x20; positive mass/balance and affinities checked")


func check_math() -> void:
	var levels := [1, 2, 3, 4, 5, 10]
	var expected := [50, 127, 220, 324, 439, 1119]
	for index in levels.size():
		expect(Chronicle.required_exp(levels[index]) == expected[index], "ReqEXP must use floor(50 * L^1.35)")
	expect(is_equal_approx(Chronicle.buff(2.0, 1), 2.0) and is_equal_approx(Chronicle.buff(2.0, 2), 2.7), "Buff must start at b0 and grow to 1.35 b0 at Lv2")
	expect(absf(Chronicle.buff(2.0, 4) - 3.595654939) < 0.000001, "Lv4 buff must use the non-linear 0.75 power")
	var grades := ["S", "A", "B", "C", "D", "F"]
	var xp := [100, 70, 45, 25, 10, 0]
	for index in grades.size():
		var result := Chronicle.performance(METRICS[index])
		expect(result.grade == grades[index] and result.exp == xp[index], "Performance grades must map to the requested EXP")
	for boundary in [[90.0, "S", "A"], [75.0, "A", "B"], [60.0, "B", "C"], [45.0, "C", "D"], [30.0, "D", "F"]]:
		expect(Chronicle.grade_for_score(boundary[0]) == boundary[1] and Chronicle.grade_for_score(boundary[0] - 0.001) == boundary[2], "Grade boundary must be inclusive only at its lower limit")
	for invalid in [{}, {"time_seconds": 0, "health_ratio": 1, "rescues": 0}, {"time_seconds": INF, "health_ratio": 1, "rescues": 0}, {"time_seconds": 210, "health_ratio": 1.1, "rescues": 0}, {"time_seconds": 210, "health_ratio": 0.5, "rescues": 0.5}, {"time_seconds": 210, "health_ratio": 0.5, "rescues": -1}]:
		expect(Chronicle.performance(invalid).is_empty(), "Invalid performance input must be rejected")
	print("TUNNEL-01 math: ReqEXP L1/2/3/4/5/10 = ", expected, "; S/A/B/C/D/F EXP = ", xp)


func clear_random(economy: Economy, id: String) -> void:
	expect(economy.begin_draft() == OK, "Random draft must start")
	# Fixed identity fixture isolates the reward contract from the separately tested lottery.
	if id == Economy.HIDDEN_ID:
		# Collection persistence fixture; discovery itself is checked with real physics separately.
		economy.chronicle.data.hidden_discovered = true
		expect(economy.select_hidden_challenge() == OK, "Discovered hidden enters existing Random settlement")
	else:
		economy.selected = id
	expect(economy.begin_run() == OK and economy.finish_run(true) == OK, "Random clear must persist")


func check_draws() -> void:
	var economy := Economy.new(directory.path_join("draws.json"))
	expect(economy.begin_draft("hof", HERO) == ERR_DOES_NOT_EXIST and not economy.drafting, "An unowned HoF selection must not start")
	expect(economy.begin_draft("other") == ERR_INVALID_PARAMETER, "Unknown mode must be rejected")
	clear_random(economy, HERO)
	expect(economy.begin_draft() == OK and economy.rerolls_left == 3, "Random starts with three free rerolls")
	for left in [2, 1, 0]:
		var previous := economy.selected
		expect(economy.reroll() == OK and economy.selected != previous and economy.rerolls_left == left, "Reroll must change the candidate and consume one use")
	var candidate := economy.selected
	expect(economy.reroll() == ERR_UNAVAILABLE and economy.begin_draft() == ERR_BUSY, "Rerolls cannot be refilled by reopening the draft")
	expect(economy.select_mode("hof", HERO) == OK and economy.rerolls_left == 0 and economy.reroll() == ERR_UNAVAILABLE, "HoF selection has no random rerolls")
	expect(economy.select_mode("random") == OK and economy.selected == candidate and economy.rerolls_left == 0, "Mode toggling must preserve the random candidate and depleted rerolls")
	expect(economy.begin_run() == OK and economy.select_mode("hof", HERO) == ERR_BUSY, "A started run must lock the departure mode")
	var before := economy.chronicle.data.duplicate(true)
	economy.finish_run(false)
	expect(economy.chronicle.data == before, "Failed runs must not grant ownership, EXP or buffs")
	var population := economy.chronicle.data.duplicate(true)
	population.hall = {}
	var ids: Array = economy.chronicle.catalog.keys()
	for index in 30:
		population.hall[ids[index]] = {"level": 1, "exp": 0, "clears": 1, "best_grade": ""}
	population.runs = 30
	population.clears = 30
	population.rewarded_run = 30
	expect(economy.chronicle.save(population) == OK, "Weighted-draw fixture must persist")
	var weights := economy.draw_weights()
	expect(weights[ids[0]] == 1.0 and weights[ids[30]] == 2.5 and not economy.draw_weights(ids[0]).has(ids[0]), "Unowned weight must be exactly 2.5x and rerolls exclude current identity")
	economy.rng.seed = 260115
	var unowned := 0
	var observed := {}
	for sample in 20000:
		var id := economy.draw()
		observed[id] = true
		if not population.hall.has(id):
			unowned += 1
	var expected_unowned := 0.0
	for rarity in Economy.RARITY_WEIGHTS:
		var bucket := economy.draw_weights("", rarity)
		var total := 0.0
		var missing := 0.0
		for id in bucket:
			total += float(bucket[id])
			if not population.hall.has(id): missing += float(bucket[id])
		expected_unowned += float(Economy.RARITY_WEIGHTS[rarity]) / 100.0 * missing / total
	expect(observed.size() == 59 and absf(unowned / 20000.0 - expected_unowned) < 0.015, "Tier-first lottery must sample 59 non-hidden IDs with the ownership-weighted conditional probability")
	print("TUNNEL-01 draws: 59 eligible IDs, tier-first conditional unowned ", unowned, "/20000, expected ", expected_unowned, "; reroll and mode-toggle guards checked")


func check_progression() -> void:
	var economy := Economy.new(directory.path_join("progress.json"))
	clear_random(economy, HERO)
	expect(economy.last_result.new_unlock and economy.collection_count() == 1 and economy.owns_character(HERO), "First Random clear must register one character in the public view")
	var progress_view := economy.owned_progress(HERO)
	var card_view := economy.character_card(HERO)
	var original_swarm := float(card_view.enemy_multipliers.swarm)
	progress_view.level = 99
	card_view.enemy_multipliers.swarm = 0.0
	expect(economy.owned_progress(HERO).level == 1 and float(economy.character_card(HERO).enemy_multipliers.swarm) == original_swarm, "Hall progress and nested card data returned to the UI must be independent copies")
	expect(is_equal_approx(economy.chronicle.shared_bonuses().damage, 2.0), "Random unlock must open b0 once")
	clear_random(economy, HERO)
	expect(not economy.last_result.new_unlock and economy.last_result.exp_gained == 0 and economy.last_result.bonus_delta == 0, "Owned Random clear must not duplicate a passive or farm level EXP")
	for index in 4:
		expect(economy.begin_draft("hof", HERO) == OK and economy.begin_run() == OK, "Owned character must depart in HoF mode")
		var snapshot := economy.chronicle.data.duplicate(true)
		expect(economy.finish_run(true, {}) == ERR_INVALID_DATA and economy.active and economy.chronicle.data == snapshot, "HoF invalid metrics must leave reward retryable without mutation")
		expect(economy.finish_run(true, METRICS[0]) == OK, "HoF S clear must grant EXP")
		expect(not economy.last_result.new_unlock and economy.chronicle.data.hall.size() == 1, "HoF cannot acquire another character")
		var once := economy.chronicle.data.duplicate(true)
		economy.finish_run(true, METRICS[0])
		expect(economy.chronicle.data == once, "Repeated completion must not duplicate rewards")
	expect(economy.chronicle.data.hall[HERO].level == 4 and economy.chronicle.data.hall[HERO].exp == 3, "Four S clears must spend 50+127+220 EXP and leave Lv4 / 3 EXP")
	var total: float = economy.chronicle.shared_bonuses().damage
	expect(absf(total - 3.595654939) < 0.000001, "Current Lv4 contribution must replace, not stack with, previous levels")
	var fresh := Economy.new(economy.chronicle.path)
	expect(fresh.chronicle.error == OK and fresh.chronicle.data.hall[HERO].level == 4, "Level and remainder EXP must survive reload")
	for id in fresh.chronicle.catalog:
		var profile := fresh.profile_for(id)
		expect(is_equal_approx(float(profile.damage), float(fresh.chronicle.catalog[id].damage) * float(fresh.chronicle.catalog[id].rarity_damage_scale) * (1.0 + total / 100.0)), "Every one of the 60 characters must receive the shared buff")
	for index in METRICS.size():
		var grade_case := Economy.new(directory.path_join("grade-%d.json" % index))
		clear_random(grade_case, HERO)
		grade_case.begin_draft("hof", HERO)
		grade_case.begin_run()
		expect(grade_case.finish_run(true, METRICS[index]) == OK and grade_case.last_result.exp_gained == [100, 70, 45, 25, 10, 0][index], "Every grade must award its exact EXP through the saved run path")
		var entry: Dictionary = grade_case.chronicle.data.hall[HERO]
		expect(entry.level == (2 if index < 2 else 1), "Only grades crossing 50 EXP may reach Lv2 on first completion")
	var shared := Economy.new(directory.path_join("shared.json"))
	for id in [HERO, "knight_sky_guard", "mage_ember_assault", "hunter_ember_assault", "bomber_ember_assault", "wanderer_ember_assault"]:
		clear_random(shared, id)
	var shared_totals := shared.chronicle.shared_bonuses()
	for pair in [["damage", 4.31], ["speed", 1.0], ["vision", 2.0], ["balance", 1.5], ["shift_cooldown", 1.5]]:
		expect(is_equal_approx(shared_totals[pair[0]], pair[1]), "Multiple passives must add once in each account-wide category")
	for id in shared.chronicle.catalog:
		var profile := shared.profile_for(id)
		var base: Dictionary = shared.chronicle.catalog[id]
		for pair in [["damage", 1.0431], ["speed", 1.01], ["vision", 1.02], ["balance", 1.015], ["shift_cooldown", 0.985]]:
			var rarity_scale: float = base.rarity_damage_scale if pair[0] == "damage" else 1.0
			expect(is_equal_approx(profile[pair[0]], base[pair[0]] * rarity_scale * pair[1]), "All five shared effects must apply once after the separate rarity damage scale")
	shared.begin_draft("hof", HERO)
	expect(shared.begin_run() == OK and is_equal_approx(shared.character.damage, 62.586), "Departure must snapshot the final buffed stats, not the base stats")
	shared.finish_run(false)
	var collection := Economy.new(directory.path_join("collection.json"))
	for id in collection.chronicle.catalog:
		clear_random(collection, id)
	expect(collection.chronicle.data.hall.size() == 60 and Chronicle.new(collection.chronicle.path).data.hall.size() == 60, "All 60 unlocks must fit the persistent schema")
	print("TUNNEL-01 progression: Random unlock only, HoF EXP only; 4x S => Lv4 + 3 EXP; damage passive 2.000000%% -> %.6f%% applies to all 60; collection 60/60 checked" % total)


func check_storage() -> void:
	var path := directory.path_join("retry.json")
	var economy := Economy.new(path)
	economy.begin_draft()
	economy.selected = HERO
	economy.begin_run()
	DirAccess.make_dir_absolute(path + ".tmp")
	expect(economy.finish_run(true) != OK and economy.active and economy.chronicle.data.hall.is_empty(), "Write failure must keep the reward pending without a phantom unlock")
	DirAccess.remove_absolute(path + ".tmp")
	expect(economy.finish_run(true) == OK and economy.chronicle.data.hall.size() == 1, "Write retry must award exactly once")
	var hash_before := FileAccess.get_sha256(path)
	var invalid := economy.chronicle.data.duplicate(true)
	invalid.hall[HERO].exp = Chronicle.required_exp(1)
	expect(economy.chronicle.save(invalid) == ERR_INVALID_DATA and FileAccess.get_sha256(path) == hash_before, "Malformed level/EXP must never overwrite a valid save")
	invalid = economy.chronicle.data.duplicate(true)
	invalid.legacy_bonuses.damage = NAN
	expect(economy.chronicle.save(invalid) == ERR_INVALID_DATA, "Nonfinite bonuses must be rejected")
	var stale := Chronicle.new(path)
	var next := economy.chronicle.data.duplicate(true)
	next.runs += 1
	economy.chronicle.save(next)
	expect(stale.save(stale.data) == ERR_BUSY, "A stale instance must not overwrite newer progress")
	var backup_before := FileAccess.get_sha256(path + ".bak")
	write_text(path, "{broken")
	var recovered := Chronicle.new(path)
	expect(recovered.error == OK and recovered.recovered and recovered.save(recovered.data) == OK, "A valid backup must restore a corrupt primary")
	expect(FileAccess.get_sha256(path + ".bak") == backup_before, "Recovery must not replace the good backup with corrupt data")
	var bad_path := directory.path_join("bad.json")
	write_text(bad_path, "{broken")
	var bad := Chronicle.new(bad_path)
	expect(bad.error == ERR_FILE_CORRUPT and bad.save(bad.data) == ERR_FILE_CORRUPT and FileAccess.get_file_as_string(bad_path) == "{broken", "Unrecoverable data must be preserved")
	var future_path := directory.path_join("future.json")
	write_text(future_path, "{\"version\":99}")
	var future := Chronicle.new(future_path)
	expect(future.error == ERR_UNAVAILABLE and future.save(future.data) == ERR_UNAVAILABLE, "Future schemas must not be overwritten")
	var legacy := {"version": 2, "bonuses": {"damage": 4.0, "speed": 2.0, "shift_cooldown": 3.0, "vision": 4.0}, "clears": 8, "runs": 8, "last_character": 3, "rewarded_run": 8, "hall": {"gunner": {"clears": 2, "reward": "speed", "total_percent": 2.0, "first_clear_utc": "2026-11-15T00:00:00Z", "last_clear_utc": "2026-11-15T00:00:00Z"}}}
	var legacy_path := directory.path_join("legacy.json")
	var original := JSON.stringify(legacy)
	write_text(legacy_path, original)
	var migrated := Economy.new(legacy_path)
	expect(migrated.chronicle.error == OK and migrated.chronicle.data.hall.is_empty() and migrated.chronicle.shared_bonuses().damage == 4.0, "v2 must carry bonuses without fabricating 60-character ownership")
	expect(FileAccess.get_file_as_string(legacy_path) == original, "Loading a v2 save must be read-only")
	clear_random(migrated, HERO)
	expect(FileAccess.get_file_as_string(legacy_path + ".v2.json") == original and migrated.chronicle.shared_bonuses().damage == 6.0, "First v3 write must archive exact v2 bytes and preserve its common bonuses")
	var conflict_path := directory.path_join("archive-conflict.json")
	write_text(conflict_path, original)
	write_text(conflict_path + ".v2.json", "existing archive")
	var conflict := Economy.new(conflict_path)
	conflict.begin_draft()
	expect(conflict.begin_run() == ERR_ALREADY_EXISTS and FileAccess.get_file_as_string(conflict_path) == original and FileAccess.get_file_as_string(conflict_path + ".v2.json") == "existing archive", "Migration must never overwrite a different archive")
	print("TUNNEL-01 storage: v3 reload, retry, duplicate guard, invalid data, stale writes, backup recovery, future-version refusal and byte-preserving v2 archive checked")
