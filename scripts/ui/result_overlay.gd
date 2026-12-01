extends CenterContainer

const InputPolicy := preload("res://scripts/core/input_policy.gd")

signal return_requested(inspect_new_card: bool)
signal interacted
const Parts := preload("res://scripts/ui/ui_parts.gd")
var heading: Label
var identity_label: Label
var result_frame: PanelContainer
var grade_label: Label
var summary: Label
var reward_label: Label
var bonus_label: Label
var level_label: Label
var exp_label: Label
var exp_bar: ProgressBar
var return_button: Button
var card_button: Button
var animation: Tween
var outcome := {}
var _exp_start := 0
var _level_start := 1


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var panel := PanelContainer.new()
	result_frame = panel
	panel.custom_minimum_size = Vector2(720, 0)
	add_child(panel)
	var content := Parts.column(panel, true)
	content.add_theme_constant_override("separation", 9)
	heading = Parts.label(content, "", 28)
	identity_label = Parts.label(content, "", 18)
	Parts.label(content, "이번 주행 성과  /  RUN GRADE", 15)
	grade_label = Parts.label(content, "", 70)
	grade_label.modulate = Color("#ffe19a")
	summary = Parts.label(content, "", 20)
	reward_label = Parts.label(content, "", 23)
	level_label = Parts.label(content, "", 21)
	exp_label = Parts.label(content, "", 17)
	exp_bar = Parts.bar(content, Color("#ffe19a"))
	bonus_label = Parts.label(content, "", 19)
	var actions := HBoxContainer.new()
	content.add_child(actions)
	return_button = Parts.button(actions, "로비로 돌아가기  [R]", _request_return.bind(false))
	card_button = Parts.button(actions, "새 카드 보기", _request_return.bind(true))
	card_button.accessibility_description = "방금 등록한 인물의 전당 카드를 엽니다."
	card_button.hide()


func _request_return(inspect_new_card: bool) -> void:
	interacted.emit()
	return_requested.emit(inspect_new_card)


func show_result(course, reason: String = "") -> void:
	_stop_animation()
	outcome = course.economy.last_result.duplicate(true)
	var player = course.player
	var profile: Dictionary = player.profile
	identity_label.text = "%s  |  희귀도 %s" % [profile.name, Parts.rarity_text(profile.rarity)]
	if outcome.get("mode") == "hof":
		identity_label.text += "  |  지정 출격 Lv.%d" % profile.hof_level
	Parts.rarity_frame(result_frame, profile.rarity)
	summary.text = "주행 %s   |   %.1f / %.0fm\n파쇄 %d   |   기사회생 %d회   |   잔여 체력 %.1f%%" % [Parts.time_text(player.elapsed), minf(course.length, -player.position.z), course.length, course.kills, player.rescues, player.health / float(player.profile.health) * 100]
	if outcome.get("show_combo_hint", false):
		summary.text += "\n5연속 처치로 질주 발동"
	card_button.visible = outcome.get("new_unlock", false)
	return_button.text = "다음 환생 (R)" if card_button.visible else "로비로 돌아가기  [R]"
	return_button.disabled = false
	InputPolicy.focus(return_button)
	if not outcome.get("won", false):
		heading.text = "환생 실패"
		grade_label.text = "FAILED"
		var cause: String = {"fall": "절벽 추락", "health": "체력 소진"}.get(reason, reason)
		if reason == "fall" and player.fall_side != 0:
			var edge := "오른쪽" if player.fall_side > 0 else "왼쪽"
			cause = edge + " 절벽 추락"
			if player.fall_from_laser:
				var source: String = {-1:"왼쪽 ", 0:"", 1:"오른쪽 "}[player.laser_source_side]
				cause = source + "레이저에 밀려 " + edge + " 절벽 추락"
		reward_label.text = "실패 원인: " + cause
		level_label.text = "이번 출격의 영구 보상은 없습니다."
		bonus_label.text = "R키로 로비에서 바로 재도전할 수 있어요."
		exp_label.hide()
		exp_bar.hide()
		return
	grade_label.text = str(outcome.grade)
	exp_label.visible = outcome.mode == "hof"
	exp_bar.visible = outcome.mode == "hof"
	if outcome.mode == "random":
		heading.text = "[NEW HALL OF FAME!]" if outcome.new_unlock else "환생 완주"
		if outcome.new_unlock and outcome.id == Parts.Chronicle.Catalog.HIDDEN_ID:
			heading.text = "[HIDDEN HALL OF FAME!]"
		reward_label.text = "새 전당 등록  |  %s" % profile.name if outcome.new_unlock else "이미 봉안된 인물입니다. 중복 패시브와 EXP는 지급하지 않아요."
		if outcome.get("fate_used", false) and outcome.new_unlock:
			reward_label.text += "\nFATE SHIFT 완주: 신규 해금과 기본 패시브 정상 지급"
		level_label.text = "수집 %d/60 → %d/60  |  전당 Lv.%d" % [outcome.collection_before, outcome.collection_after, outcome.level_after] if outcome.new_unlock else "신규 해금 없음"
	else:
		heading.text = "HALL OF FAME  /  LEVEL UP!" if outcome.level_after > outcome.level_before else "전당 출격 완주"
		reward_label.text = "%s 등급  +%d EXP" % [outcome.grade, outcome.exp_gained]
		if outcome.get("fate_penalty", false):
			reward_label.text += "\nFATE SHIFT 사용: 최종 점수 ×0.85, 최고 A등급"
		var character: Dictionary = course.economy.character
		level_label.text = "Lv.%d → Lv.%d   |   고유 패시브 +%.3f%% → +%.3f%%" % [outcome.level_before, outcome.level_after, Parts.Chronicle.buff(character.b0, outcome.level_before), Parts.Chronicle.buff(character.b0, outcome.level_after)]
		_exp_start = int(outcome.exp_before)
		_level_start = int(outcome.level_before)
		_animate_exp(0.0)
	if outcome.get("hidden_discovered_now", false):
		reward_label.text += "\n새로운 인물을 발견했습니다! 도감의 히든 도전이 열렸어요."
	if outcome.new_unlock:
		_animate_bonus(1.0)
		animation = create_tween()
		animation.tween_property(bonus_label, "self_modulate", Color.WHITE, 0.6).from(Color("#ffe19a"))
		return
	animation = create_tween().set_parallel(true)
	animation.tween_method(_animate_bonus, 0.0, 1.0, 1.0)
	if outcome.mode == "hof":
		animation.tween_method(_animate_exp, 0.0, float(outcome.exp_gained), 1.25)
	_animate_bonus(0.0)


func _animate_exp(gain: float) -> void:
	var level := _level_start
	var value := _exp_start + roundi(gain)
	while value >= Parts.Chronicle.required_exp(level):
		value -= Parts.Chronicle.required_exp(level)
		level += 1
	exp_bar.value = float(value) / Parts.Chronicle.required_exp(level) * 100
	exp_label.text = "Lv.%d   EXP %d / %d   (+%d)" % [level, value, Parts.Chronicle.required_exp(level), roundi(gain)]


func _animate_bonus(progress: float) -> void:
	var key: String = outcome.reward
	var before: float = outcome.bonuses_before[key]
	var after: float = outcome.bonuses_after[key]
	bonus_label.text = "전 캐릭터 공통 %s  +%.3f%% → +%.3f%%\n이번 영구 상승분  +%.3f%%" % [Parts.BONUS_NAMES[key], before, lerpf(before, after, progress), outcome.bonus_delta]


func show_pending(error: int, reload_conflict: bool = false) -> void:
	_stop_animation()
	outcome = {}
	card_button.hide()
	identity_label.text = ""
	Parts.rarity_frame(result_frame, "")
	if reload_conflict:
		heading.text = "다른 실행에서 진행 기록을 갱신했어요"
		grade_label.text = "RELOAD"
		summary.text = "최신 기록을 불러와 로비로 돌아갑니다."
		reward_label.text = "이 판의 보상은 저장되지 않았습니다."
		level_label.text = ""
		bonus_label.text = ""
		return_button.text = "최신 기록으로 돌아가기  [R]"
	else:
		heading.text = "완주 보상 저장 대기"
		grade_label.text = "RETRY"
		summary.text = "보상 저장을 마치면 결산 화면으로 넘어갑니다."
		reward_label.text = "저장 오류: " + error_string(error)
		level_label.text = "보상은 아직 확정되지 않았습니다."
		bonus_label.text = "R키 또는 아래 버튼으로 저장을 재시도하세요."
		return_button.text = "보상 저장 재시도  [R]"
	exp_bar.hide()
	exp_label.hide()
	return_button.disabled = false
	InputPolicy.focus(return_button)


func _stop_animation() -> void:
	if animation != null and animation.is_valid():
		animation.kill()
	animation = null
	if is_instance_valid(bonus_label): bonus_label.self_modulate = Color.WHITE


func _exit_tree() -> void:
	_stop_animation()
	result_frame = null
	outcome.clear()
