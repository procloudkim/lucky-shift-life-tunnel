extends RefCounted

const Catalog := preload("res://scripts/core/character_catalog.gd")
const BONUS_KEYS := ["damage", "speed", "shift_cooldown", "vision", "balance"]
const GRADE_EXP := {"S": 100, "A": 70, "B": 45, "C": 25, "D": 10, "F": 0}
const GRADE_LIMITS := [90.0, 75.0, 60.0, 45.0, 30.0, 0.0]
const REFERENCE_SECONDS := 210.0
const FATE_AWAKENINGS := [
	{"id": "guardian", "title": "성광 수호 각성", "health": 0.7, "buffs": {"INVINCIBLE_STAR": 4.0, "GRAVITY_ANCHOR": 6.0}},
	{"id": "tempest", "title": "질풍 폭주 각성", "health": 0.6, "buffs": {"HASTE_ELIXIR": 6.0, "TITAN_HEART": 5.0}},
	{"id": "miracle", "title": "JACKPOT! 기적의 차원 도약", "health": 1.0, "buffs": {"INVINCIBLE_STAR": 3.0}}
]
const FATE_DEFAULTS := {"daily_free_fate_tokens": 1, "fate_shards": 0, "fate_day": "", "fate_revives_used": 0, "fate_ad_passes": 0, "fate_last_run": 0}
const MAX_NUMBER := 2147483646.0

var catalog := Catalog.generate()
var path: String
var data := {"version": 3, "legacy_bonuses": {"damage": 0.0, "speed": 0.0, "shift_cooldown": 0.0, "vision": 0.0, "balance": 0.0}, "hall": {}, "runs": 0, "clears": 0, "last_character": "", "rewarded_run": 0, "hidden_discovered": false}
var error := OK
var recovered := false
var _legacy_source := ""
var _disk_hash := ""


func _init(save_path: String = "user://chronicle.json") -> void:
	data.merge(FATE_DEFAULTS.duplicate())
	data.fate_day = Time.get_date_string_from_system(true)
	path = save_path
	_disk_hash = FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	if not FileAccess.file_exists(path) and not FileAccess.file_exists(path + ".bak"):
		return
	var source := path
	var loaded := _read(source)
	if error == ERR_UNAVAILABLE:
		return
	if loaded.is_empty():
		source = path + ".bak"
		loaded = _read(source)
		recovered = not loaded.is_empty()
	if loaded.is_empty():
		if error == OK:
			error = ERR_FILE_CORRUPT
	elif loaded.version == 2:
		_legacy_source = source
		for key in ["damage", "speed", "shift_cooldown", "vision"]:
			data.legacy_bonuses[key] = float(loaded.bonuses[key])
		for key in ["runs", "clears", "rewarded_run"]:
			data[key] = int(loaded[key])
	else:
		loaded.merge(data, false)
		data = loaded


static func required_exp(level: int) -> int:
	return floori(50.0 * pow(float(level), 1.35)) if level >= 1 else 0


static func buff(base_percent: float, level: int) -> float:
	return base_percent * (1.0 + 0.35 * pow(float(level - 1), 0.75)) if level >= 1 and is_finite(base_percent) and base_percent >= 0.0 else 0.0


static func grade_for_score(score: float) -> String:
	if not is_finite(score) or score < 0.0 or score > 100.0:
		return ""
	for index in GRADE_LIMITS.size():
		if score >= GRADE_LIMITS[index]:
			return GRADE_EXP.keys()[index]
	return "F"


static func performance(metrics: Dictionary, fate_penalty: bool = false) -> Dictionary:
	if not _number(metrics.get("time_seconds"), 0.001) or not _number(metrics.get("health_ratio"), 0.0, false, 1.0) or not _number(metrics.get("rescues"), 0.0, true):
		return {}
	if not _number(metrics.get("edge_seconds", 0.0), 0.0, false, float(metrics.time_seconds)):
		return {}
	var score := 50.0 * minf(1.0, REFERENCE_SECONDS / float(metrics.time_seconds)) + 35.0 * float(metrics.health_ratio) + 15.0 / (1.0 + float(metrics.rescues))
	var no_death_score := score
	if fate_penalty:
		score *= 0.85
	var grade := grade_for_score(score)
	if fate_penalty and grade == "S":
		grade = "A"
	return {"no_death_score": no_death_score, "fate_penalty": fate_penalty, "grade": grade, "score": score, "exp": GRADE_EXP[grade], "edge_seconds": float(metrics.get("edge_seconds", 0.0))}


func shared_bonuses(state: Dictionary = {}) -> Dictionary:
	if state.is_empty():
		state = data
	var totals: Dictionary = state.legacy_bonuses.duplicate(true)
	for id in state.hall:
		var character: Dictionary = catalog[id]
		totals[character.reward] += buff(float(character.b0), int(state.hall[id].level))
	return totals


static func _number(value: Variant, minimum: float, integer: bool = false, maximum: float = MAX_NUMBER) -> bool:
	if not (value is float or value is int):
		return false
	var number := float(value)
	return is_finite(number) and number >= minimum and number <= maximum and (not integer or number == floor(number))


func _read(file_path: String) -> Dictionary:
	var file := FileAccess.open(file_path, FileAccess.READ)
	if file == null or file.get_length() > 65536:
		return {}
	var parser := JSON.new()
	if parser.parse(file.get_as_text()) != OK or not parser.data is Dictionary:
		return {}
	var value: Dictionary = parser.data
	if not _number(value.get("version"), 2.0, true, 3.0):
		error = ERR_UNAVAILABLE
		return {}
	return value if (_valid_v2(value) if value.version == 2 else _valid(value)) else {}


func _valid(value: Dictionary) -> bool:
	if value.get("version") != 3 or not value.get("legacy_bonuses") is Dictionary or not value.get("hall") is Dictionary:
		return false
	if value.has("combo_hint_seen") and not value.combo_hint_seen is bool:
		return false
	if value.has("hidden_discovered") and not value.hidden_discovered is bool:
		return false
	if not _valid_counters(value):
		return false
	if value.has("fate_day"):
		if not _valid_fate_day(value.fate_day):
			return false
		for key in FATE_DEFAULTS:
			if key != "fate_day" and not _number(value.get(key), 0.0, true, 1.0 if key == "daily_free_fate_tokens" else MAX_NUMBER):
				return false
		if value.fate_last_run > value.runs or value.fate_revives_used > value.runs or value.fate_ad_passes > value.fate_revives_used:
			return false
	elif FATE_DEFAULTS.keys().any(func(key): return value.has(key)):
		return false
	for key in BONUS_KEYS:
		if not _number(value.legacy_bonuses.get(key), 0.0):
			return false
	if not _valid_counters(value) or not value.get("last_character") is String:
		return false
	if value.last_character != "" and not catalog.has(value.last_character):
		return false
	if value.hall.size() > 60:
		return false
	var registered_clears := 0
	for id in value.hall:
		if not catalog.has(id) or not value.hall[id] is Dictionary:
			return false
		var entry: Dictionary = value.hall[id]
		if not _number(entry.get("level"), 1.0, true) or not _number(entry.get("exp"), 0.0, true) or not _number(entry.get("clears"), 1.0, true):
			return false
		if entry.level > entry.clears + 1 or entry.exp >= required_exp(int(entry.level)) or entry.get("best_grade") not in ["", "S", "A", "B", "C", "D", "F"]:
			return false
		registered_clears += int(entry.clears)
	return registered_clears <= int(value.clears)


static func _valid_counters(value: Dictionary) -> bool:
	for key in ["runs", "clears", "rewarded_run"]:
		if not _number(value.get(key), 0.0, true):
			return false
	return value.clears <= value.runs and value.rewarded_run <= value.runs


static func _valid_v2(value: Dictionary) -> bool:
	if not value.get("bonuses") is Dictionary or not _valid_counters(value) or not _number(value.get("last_character"), -1.0, true, 3.0):
		return false
	for key in ["damage", "speed", "shift_cooldown", "vision"]:
		if not _number(value.bonuses.get(key), 0.0):
			return false
	if not value.get("hall", {}) is Dictionary or value.get("hall", {}).size() > 4:
		return false
	for id in value.get("hall", {}):
		if id not in ["breaker", "gunner", "blaster", "prism"] or not value.hall[id] is Dictionary:
			return false
		var entry: Dictionary = value.hall[id]
		if not _number(entry.get("clears"), 1.0, true) or not _number(entry.get("total_percent"), 0.0) or entry.get("reward") not in ["damage", "speed", "shift_cooldown", "vision"]:
			return false
		if entry.clears > value.clears:
			return false
		for key in ["first_clear_utc", "last_clear_utc"]:
			if not entry.get(key) is String or entry[key].length() != 20:
				return false
	return true


func has_changed_on_disk() -> bool:
	var current_hash := FileAccess.get_sha256(path) if FileAccess.file_exists(path) else ""
	return current_hash != _disk_hash


func save(next: Dictionary) -> Error:
	if error != OK:
		return error
	if not _valid(next) or not next.has("fate_day"):
		return ERR_INVALID_DATA
	if has_changed_on_disk():
		return ERR_BUSY
	var file := FileAccess.open(path + ".tmp", FileAccess.WRITE)
	if file == null:
		return FileAccess.get_open_error()
	file.store_string(JSON.stringify(next))
	file.flush()
	var result := file.get_error()
	file.close()
	if result != OK:
		return result
	if not _legacy_source.is_empty():
		var archive := path + ".v2.json"
		if FileAccess.file_exists(archive):
			if FileAccess.get_sha256(archive) != FileAccess.get_sha256(_legacy_source):
				return ERR_ALREADY_EXISTS
		else:
			result = DirAccess.copy_absolute(_legacy_source, archive)
			if result != OK:
				return result
	# Keep a valid backup when recovering a corrupt primary.
	if FileAccess.file_exists(path) and not recovered:
		result = DirAccess.copy_absolute(path, path + ".bak")
		if result != OK:
			return result
	result = DirAccess.rename_absolute(path + ".tmp", path)
	if result == OK:
		data = next.duplicate(true)
		recovered = false
		_legacy_source = ""
		_disk_hash = FileAccess.get_sha256(path)
	return result


static func fate_offer_probability(progress: float) -> float:
	if not is_finite(progress) or progress < 0.55 or progress >= 1.0:
		return 0.0
	if progress >= 0.9:
		return 1.0
	return clampf(0.35 + 0.65 * pow((progress - 0.55) / 0.45, 0.6), 0.0, 1.0)


static func fate_awakening(roll: float) -> Dictionary:
	return FATE_AWAKENINGS[0 if roll < 0.5 else (1 if roll < 0.85 else 2)].duplicate(true)


static func fate_warp(distance: float, course_length: float) -> float:
	var remaining := maxf(0.0, course_length - distance)
	return minf(minf(remaining * 0.25, 100.0), maxf(0.0, remaining - 25.0))


func fate_access_label() -> String:
	var fresh_day := Time.get_date_string_from_system(true) > str(data.fate_day)
	return "일일 무료 부활권 1개" if fresh_day or data.daily_free_fate_tokens > 0 else "[JAM FREE AD-PASS] 무료, 광고 없음"


func consume_fate_revive(run: int) -> Dictionary:
	if run <= 0 or run != int(data.runs) or run <= int(data.fate_last_run) or run <= int(data.rewarded_run):
		return {"error": ERR_UNAVAILABLE}
	var next := data.duplicate(true)
	var today := Time.get_date_string_from_system(true)
	if today > str(next.fate_day):
		next.fate_day = today
		next.daily_free_fate_tokens = 1
	var source := "daily_free"
	if next.daily_free_fate_tokens > 0:
		next.daily_free_fate_tokens -= 1
	else:
		# Jam access never charges shards or calls an ad/payment provider.
		source = "JAM FREE AD-PASS"
		next.fate_ad_passes += 1
	next.fate_revives_used += 1
	next.fate_last_run = run
	return {"error": save(next), "source": source}


static func _valid_fate_day(value: Variant) -> bool:
	if not value is String or value.length() != 10:
		return false
	var parts: PackedStringArray = value.split("-")
	if parts.size() != 3 or parts[0].length() != 4 or parts[1].length() != 2 or parts[2].length() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int() or not parts[2].is_valid_int():
		return false
	var year := int(parts[0])
	var month := int(parts[1])
	var day := int(parts[2])
	if year < 1 or month < 1 or month > 12 or day < 1 or value != "%04d-%02d-%02d" % [year, month, day]:
		return false
	var leap := year % 4 == 0 and (year % 100 != 0 or year % 400 == 0)
	return day <= [31, 29 if leap else 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31][month - 1]
