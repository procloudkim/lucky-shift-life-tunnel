extends RefCounted

const Chronicle := preload("res://scripts/core/chronicle_store.gd")
const HIDDEN_ID := Chronicle.Catalog.HIDDEN_ID
const UNOWNED_WEIGHT := 2.5
const RARITY_WEIGHTS := {"Normal": 55.0, "Rare": 30.0, "SR": 12.0, "SSR": 3.0}
var chronicle: Chronicle
var rng := RandomNumberGenerator.new()
var drafting := false
var active := false
var mode := "random"
var selected := ""
var character: Dictionary = {}
var last_result: Dictionary = {}
var run_id := 0
var fate_used := false
var hidden_challenge := false
var _free_rerolls := 0
var _random_candidate := ""
var rerolls_left: int:
	get:
		return _free_rerolls if mode == "random" and not hidden_challenge else 0


func _init(save_path: String = "user://chronicle.json") -> void:
	chronicle = Chronicle.new(save_path)
	rng.randomize()


func draw_weights(excluded: String = "", rarity: String = "") -> Dictionary:
	var weights := {}
	for id in chronicle.catalog:
		var tier: String = chronicle.catalog[id].rarity
		if id != excluded and tier != "SSSR" and (rarity.is_empty() or tier == rarity):
			weights[id] = 1.0 if chronicle.data.hall.has(id) else UNOWNED_WEIGHT
	return weights


func draw(excluded: String = "") -> String:
	var rarity := "SSR"
	var rarity_ticket := rng.randf() * 100.0
	for tier in RARITY_WEIGHTS:
		rarity_ticket -= float(RARITY_WEIGHTS[tier])
		if rarity_ticket < 0.0:
			rarity = tier
			break
	var weights := draw_weights(excluded, rarity)
	var ticket := rng.randf() * float(weights.values().reduce(func(total, weight): return total + weight, 0.0))
	var last := ""
	for id in weights:
		last = id
		ticket -= float(weights[id])
		if ticket < 0.0:
			return id
	return last


func _selection_error(next_mode: String, id: String) -> Error:
	if next_mode not in ["random", "hof"]:
		return ERR_INVALID_PARAMETER
	if next_mode == "hof" and not chronicle.data.hall.has(id):
		return ERR_DOES_NOT_EXIST
	return OK


func begin_draft(next_mode: String = "random", id: String = "") -> Error:
	if chronicle.error != OK:
		return chronicle.error
	if active or drafting:
		return ERR_BUSY
	var result := _selection_error(next_mode, id)
	if result != OK:
		return result
	drafting = true
	_free_rerolls = 3
	_random_candidate = ""
	last_result = {}
	return select_mode(next_mode, id)


func select_mode(next_mode: String, id: String = "") -> Error:
	if not drafting or active:
		return ERR_BUSY
	var result := _selection_error(next_mode, id)
	if result != OK:
		return result
	hidden_challenge = false
	mode = next_mode
	if mode == "random":
		if _random_candidate.is_empty():
			_random_candidate = draw()
		selected = _random_candidate
	else:
		selected = id
	return OK


func reroll() -> Error:
	if not drafting or mode != "random" or hidden_challenge or _free_rerolls <= 0:
		return ERR_UNAVAILABLE
	_random_candidate = draw(_random_candidate)
	selected = _random_candidate
	_free_rerolls -= 1
	return OK


func collection_count() -> int:
	return chronicle.data.hall.size()


func owns_character(id: String) -> bool:
	return chronicle.data.hall.has(id)


func owned_progress(id: String) -> Dictionary:
	var entry: Dictionary = chronicle.data.hall.get(id, {})
	return entry.duplicate(true)


func character_card(id: String) -> Dictionary:
	var card: Dictionary = chronicle.catalog.get(id, {})
	return card.duplicate(true)


func save_error() -> Error:
	return chronicle.error


func shared_bonuses() -> Dictionary:
	return chronicle.shared_bonuses()


func profile_for(id: String) -> Dictionary:
	var profile := character_card(id)
	if profile.is_empty():
		return {}
	# Always start from catalog stats; neither HoF b0 nor an earlier profile is scaled.
	profile.damage *= float(profile.rarity_damage_scale)
	profile.hof_level = int(chronicle.data.hall.get(id, {"level": 1}).level)
	var totals := chronicle.shared_bonuses()
	for key in ["damage", "speed", "vision", "balance"]:
		profile[key] *= 1.0 + float(totals[key]) / 100.0
	# The shared speed passive affects both forward speed and attacks.
	profile.interval = maxf(1.0 / 60.0, float(profile.interval) / (1.0 + float(totals.speed) / 100.0))
	var base_cooldown := float(Chronicle.Catalog.SPECIAL_COOLDOWNS.get(profile.weapon, 0.0))
	profile.special_cooldown = maxf(1.0 / 60.0, base_cooldown * (1.0 - float(totals.shift_cooldown) / 100.0)) if base_cooldown > 0.0 else 0.0
	profile.shift_cooldown = maxf(1.0 / 60.0, float(profile.shift_cooldown) * (1.0 - float(totals.shift_cooldown) / 100.0))
	return profile


func begin_run(book_id: String = "") -> Error:
	var id := selected if book_id.is_empty() else book_id
	if not drafting or not chronicle.catalog.has(id):
		return ERR_UNAVAILABLE
	var sortie_mode := mode
	var challenge := hidden_challenge
	if not book_id.is_empty():
		challenge = id == HIDDEN_ID and not chronicle.data.hall.has(id)
		sortie_mode = "random" if challenge else "hof"
	var result := _selection_error(sortie_mode, id)
	if result != OK:
		return result
	if id == HIDDEN_ID and sortie_mode != "hof":
		if chronicle.data.hall.has(id) or not hidden_found() or not challenge:
			return ERR_UNAVAILABLE
	var next := chronicle.data.duplicate(true)
	next.runs = int(next.runs) + 1
	next.last_character = id
	result = chronicle.save(next)
	if result != OK:
		return result
	selected = id
	mode = sortie_mode
	hidden_challenge = challenge
	character = profile_for(id)
	run_id = int(next.runs)
	active = true
	fate_used = false
	drafting = false
	return OK


func has_save_conflict() -> bool:
	return chronicle.has_changed_on_disk()


func reload_save() -> void:
	if active:
		return
	chronicle = Chronicle.new(chronicle.path)
	drafting = false
	last_result.clear()


func abandon_run() -> void:
	if not active:
		return
	active = false
	drafting = true
	select_mode("random")


func finish_run(won: bool, metrics: Dictionary = {}) -> Error:
	if not active:
		return OK
	var show_combo_hint: bool = metrics.get("combo_earned", false) == true and not chronicle.data.get("combo_hint_seen", false)
	if not won:
		active = false
		last_result = {"won": false, "mode": mode, "id": character.id, "rarity": character.rarity, "run_grade": "", "new_unlock": false, "exp_gained": 0, "bonus_delta": 0.0}
		if show_combo_hint:
			last_result.show_combo_hint = true
			var seen := chronicle.data.duplicate(true)
			seen.combo_hint_seen = true
			return chronicle.save(seen)
		return OK
	if int(chronicle.data.rewarded_run) >= run_id:
		active = false
		return OK
	var performance := Chronicle.performance(metrics, mode == "hof" and fate_used) if mode == "hof" or not metrics.is_empty() else {}
	if (mode == "hof" or not metrics.is_empty()) and performance.is_empty():
		return ERR_INVALID_DATA
	var next := chronicle.data.duplicate(true)
	if show_combo_hint: next.combo_hint_seen = true
	var id: String = character.id
	var owned: bool = next.hall.has(id)
	if mode == "hof" and not owned:
		return ERR_DOES_NOT_EXIST
	var entry: Dictionary = next.hall.get(id, {"level": 1, "exp": 0, "clears": 0, "best_grade": ""}).duplicate(true)
	var level_before := int(entry.level) if owned else 0
	var exp_before := int(entry.exp)
	var gained := int(performance.exp) if mode == "hof" else 0
	entry.exp = int(entry.exp) + gained
	while int(entry.exp) >= Chronicle.required_exp(int(entry.level)):
		entry.exp = int(entry.exp) - Chronicle.required_exp(int(entry.level))
		entry.level = int(entry.level) + 1
	entry.clears = int(entry.clears) + 1
	if mode == "hof" and (entry.best_grade == "" or Chronicle.GRADE_EXP[performance.grade] > Chronicle.GRADE_EXP[entry.best_grade]):
		entry.best_grade = performance.grade
	next.hall[id] = entry
	next.clears = int(next.clears) + 1
	next.rewarded_run = run_id
	var flip = metrics.get("mastery_flip", false)
	var clutch = metrics.get("mastery_clutch", false)
	var discovered_now: bool = not hidden_found() and id != HIDDEN_ID and not fate_used and flip is bool and flip and clutch is bool and clutch
	if discovered_now: next.hidden_discovered = true
	var before := chronicle.shared_bonuses()
	var after := chronicle.shared_bonuses(next)
	var reward: String = character.reward
	var outcome := {"won": true, "mode": mode, "id": id, "new_unlock": not owned, "grade": performance.get("grade", ""), "score": performance.get("score", 0.0), "exp_gained": gained, "level_before": level_before, "level_after": entry.level, "exp_before": exp_before, "exp_after": entry.exp, "reward": reward, "bonus_delta": float(after[reward]) - float(before[reward]), "bonuses_before": before, "bonuses_after": after, "metrics": metrics.duplicate(true), "fate_used": fate_used, "fate_penalty": mode == "hof" and fate_used}
	outcome.collection_before = chronicle.data.hall.size()
	outcome.collection_after = next.hall.size()
	outcome.show_combo_hint = show_combo_hint
	# Keep the existing grade field for current UI callers; rarity is a separate axis.
	outcome.run_grade = outcome.grade
	outcome.rarity = character.rarity
	outcome.hidden_discovered_now = discovered_now
	outcome.hidden_challenge = hidden_challenge
	var result := chronicle.save(next)
	if result == OK:
		last_result = outcome
		active = false
	return result


func consume_fate_revive() -> Dictionary:
	if not active or fate_used:
		return {"error": ERR_UNAVAILABLE}
	var receipt := chronicle.consume_fate_revive(run_id)
	if receipt.error == OK:
		fate_used = true
	return receipt


func hidden_found() -> bool:
	return chronicle.data.get("hidden_discovered", false) or chronicle.data.hall.has(HIDDEN_ID)


func select_hidden_challenge() -> Error:
	if not drafting or active: return ERR_BUSY
	if chronicle.error != OK: return chronicle.error
	if chronicle.data.hall.has(HIDDEN_ID): return select_mode("hof", HIDDEN_ID)
	if not hidden_found(): return ERR_UNAVAILABLE
	# Reuse Random settlement without replacing the ordinary draft candidate or rerolls.
	mode = "random"
	selected = HIDDEN_ID
	hidden_challenge = true
	return OK
