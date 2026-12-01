extends Control

const InputPolicy := preload("res://scripts/core/input_policy.gd")

signal accepted
signal declined
const Parts := preload("res://scripts/ui/ui_parts.gd")
var course
var audio
var panel: CenterContainer
var title: Label
var detail: Label
var access: Label
var countdown: ProgressBar
var actions: HBoxContainer
var accept_button: Button
var decline_button: Button
var age := 0.0
var beat := -1
var announcing := false
var awakening := {}


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel = CenterContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(panel)
	var box := PanelContainer.new()
	box.custom_minimum_size.x = 660
	panel.add_child(box)
	var content := Parts.column(box)
	title = Parts.label(content, "FATE SHIFT!", 32)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	detail = Parts.label(content, "", 20)
	detail.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	access = Parts.label(content, "", 17)
	access.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	countdown = Parts.bar(content, Color("#ffd169"))
	countdown.max_value = 5.0
	actions = HBoxContainer.new()
	content.add_child(actions)
	accept_button = Parts.button(actions, "운명 역전  [SPACE / RMB]", func(): accepted.emit())
	decline_button = Parts.button(actions, "포기  [R]", func(): declined.emit())
	hide()


func offer(level, sound) -> void:
	course = level
	audio = sound
	announcing = false
	age = 0.0
	beat = -1
	awakening.clear()
	mouse_filter = Control.MOUSE_FILTER_STOP
	title.text = "FATE SHIFT!  결승까지 남은 거리: %.0fm" % maxf(0.0, course.length + course.player.position.z)
	detail.text = "한 런에 한 번, 5초 안에 운명을 뒤집으세요.\n성광 수호 50%  |  질풍 폭주 35%  |  차원 도약 15%"
	access.text = course.economy.chronicle.fate_access_label()
	countdown.value = course.fate_seconds
	countdown.show()
	actions.show()
	accept_button.disabled = false
	show()
	InputPolicy.focus(accept_button)
	audio.play_chime()


func announce(value: Dictionary, source: String) -> void:
	awakening = value
	announcing = true
	age = 0.0
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	# A compact top banner leaves the one-second third-person action visible.
	panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	panel.offset_top = 78
	actions.hide()
	countdown.hide()
	access.text = "일일 무료 부활권 사용" if source == "daily_free" else "[JAM FREE AD-PASS] 무료 부활"
	detail.text = "체력 %.0f%% 회복  |  %s" % [float(value.health) * 100, "전방 %.1fm 도약" % value.warp_m if value.id == "miracle" else "각성 도핑 2종 즉시 발동"]
	show()


func reset() -> void:
	hide()
	announcing = false
	awakening.clear()
	if is_instance_valid(panel):
		panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)


func _process(delta: float) -> void:
	if not visible or course == null:
		return
	age += delta
	if announcing:
		title.text = ["성광 수호", "질풍 폭주", "기적의 차원 도약"][int(age * 22) % 3] if age < 0.35 else str(awakening.title)
		if age >= 1.8:
			reset()
	else:
		countdown.value = course.fate_seconds
		var next_beat := int((5.0 - course.fate_seconds) / 0.7)
		if next_beat != beat:
			beat = next_beat
			audio.play_heartbeat()
	queue_redraw()


func _draw() -> void:
	if not visible or announcing:
		return
	var pulse := (sin(age * TAU * 1.6) + 1.0) * 0.5
	var color := Color("#ffcc58").lerp(Color("#c91d4b"), pulse)
	for inset in 8:
		color.a = (0.24 + pulse * 0.25) * (1.0 - inset / 8.0)
		draw_rect(Rect2(Vector2.ONE * inset * 5, size - Vector2.ONE * inset * 10), color, false, 5.0)


func _exit_tree() -> void:
	course = null
	audio = null
	awakening.clear()
