extends CanvasLayer

const InputPolicy := preload("res://scripts/core/input_policy.gd")

const Economy := preload("res://scripts/core/economy_service.gd")
const Parts := preload("res://scripts/ui/ui_parts.gd")
const Lobby := preload("res://scripts/ui/lobby_overlay.gd")
const HUD := preload("res://scripts/ui/tunnel_hud.gd")
const Results := preload("res://scripts/ui/result_overlay.gd")
const Audio := preload("res://scripts/audio/sfx_gen.gd")
var economy: Economy
var course
var state := "LOBBY"
var mouse_capture_requested := false
var focus_notice: Label
var focus_paused := false:
	set(value):
		focus_paused = value
		if is_instance_valid(focus_notice): focus_notice.visible = value
var closing := false
var totals_label: Label
var collection_label: Label
var account_board: PanelContainer
@onready var root_control: Control = $Root
@onready var lobby: Lobby = $Root/Lobby
@onready var hud: HUD = $Root/HUD
@onready var result: Results = $Root/Result
@onready var fate := $Root/Fate
@onready var audio: Audio = $Audio


func _ready() -> void:
	course = get_parent()
	process_mode = Node.PROCESS_MODE_ALWAYS
	if InputPolicy.enabled():
		get_tree().root.focus_exited.connect(_focus_lost)
		get_tree().root.focus_entered.connect(_focus_gained)
	if DisplayServer.get_name() != "headless":
		get_tree().auto_accept_quit = false
		get_tree().root.close_requested.connect(_close_requested)
	root_control.hide()
	account_board = PanelContainer.new()
	var board := account_board
	board.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	board.offset_left = 26
	board.offset_right = -26
	board.offset_top = 14
	var style := root_control.get_theme_stylebox("panel", "PanelContainer").duplicate() as StyleBoxFlat
	style.content_margin_top = 7
	style.content_margin_bottom = 7
	style.content_margin_left = 14
	style.content_margin_right = 14
	board.add_theme_stylebox_override("panel", style)
	root_control.add_child(board)
	focus_notice = Parts.label(root_control,"일시 정지  |  게임 창으로 돌아오면 재개",16)
	focus_notice.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP)
	focus_notice.offset_top = 30
	focus_notice.add_theme_constant_override("outline_size",4)
	focus_notice.mouse_filter = Control.MOUSE_FILTER_IGNORE
	focus_notice.hide()
	var row := HBoxContainer.new()
	board.add_child(row)
	totals_label = Parts.label(row, "", 15)
	totals_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	collection_label = Parts.label(row, "", 15)
	lobby.interacted.connect(_feedback)
	lobby.revealed.connect(_card_revealed)
	lobby.start_requested.connect(start_selected)
	result.interacted.connect(_feedback)
	result.return_requested.connect(_return_from_result)
	fate.accepted.connect(_accept_fate)
	fate.declined.connect(_decline_fate)
	course.fate_offered.connect(_offer_fate)
	course.fate_revived.connect(_revived)
	course.run_completed.connect(_completed)
	course.run_failed.connect(_failed)
	course.settlement_failed.connect(_pending)


func open_lobby(session: Economy = null, registered_id: String = "") -> void:
	if session != null:
		economy = session
	if economy == null:
		economy = Economy.new()
	var new_draft := not economy.drafting
	var code := economy.begin_draft() if new_draft else OK
	root_control.show()
	_set_state("LOBBY")
	lobby.bind(economy, new_draft and code == OK, registered_id)
	refresh_totals()
	if code != OK:
		lobby.show_error("저장 데이터를 사용할 수 없습니다: " + error_string(code))
	if lobby.browsing:
		InputPolicy.focus(lobby.stats_button)
	else:
		InputPolicy.focus(lobby.random_button if lobby.start_button.disabled else lobby.start_button)


func refresh_totals() -> void:
	totals_label.text = Parts.totals_text(economy.shared_bonuses())
	collection_label.text = "도감 %d / 60" % economy.collection_count()


func _card_revealed(tier: String) -> void:
	audio.play_rarity(Parts.rarity_rank(tier), "reveal")
	course.warm_combat_visuals(economy.character_card(economy.selected))


func _feedback() -> void:
	audio.unlock()


func start_selected(book_id: String = "") -> void:
	if state != "LOBBY" or economy == null or not economy.drafting or economy.save_error() != OK:
		return
	if book_id.is_empty() and lobby.start_button.disabled:
		return
	var code: int = course.start_run(economy, audio, book_id)
	if code != OK:
		lobby.show_error("출격할 수 없습니다: " + error_string(code))
		return
	if not book_id.is_empty():
		course.warm_combat_visuals(economy.character)
	audio.play_chime()
	hud.bind(course)
	if InputPolicy.enabled(): get_viewport().gui_release_focus()
	_set_state("RUNNING")


func _set_state(next: String) -> void:
	state = next
	account_board.visible = state in ["LOBBY", "RESULT"]
	if state != "FATE":
		fate.reset()
	lobby.visible = state == "LOBBY"
	hud.visible = state == "RUNNING"
	result.visible = state == "RESULT"
	mouse_capture_requested = state == "RUNNING"
	InputPolicy.set_mouse_mode(Input.MOUSE_MODE_CAPTURED if mouse_capture_requested else Input.MOUSE_MODE_VISIBLE)
	if state != "RUNNING" and course.has_node("LobbyCamera") and course.player == null:
		course.get_node("LobbyCamera").make_current()
	_release_input()


func _completed(_outcome: Dictionary) -> void:
	if economy == null:
		return
	_set_state("RESULT")
	refresh_totals()
	result.show_result(course)
	audio.play_rarity(Parts.rarity_rank(_outcome.rarity), "unlock" if _outcome.new_unlock else "end")


func _failed(reason: String) -> void:
	if economy == null:
		return
	_set_state("RESULT")
	result.show_result(course, reason)


func _pending(error: int) -> void:
	if economy == null:
		return
	_set_state("RESULT")
	result.show_pending(error, course.has_settlement_conflict())


func _return_from_result(inspect_new_card: bool) -> void:
	if state != "RESULT":
		return
	var saved := economy.last_result
	if inspect_new_card and (course.status != "cleared" or not saved.get("new_unlock", false)):
		return
	return_to_lobby(saved.id if inspect_new_card else "")


func return_to_lobby(registered_id: String = "") -> void:
	if state == "LOBBY":
		return
	var reload_conflict: bool = course.has_settlement_conflict()
	if course.status == "reward_pending" and not reload_conflict:
		course.settle_completion()
		return
	result._stop_animation()
	hud.runner = null
	hud.course = null
	var code: int = course.reset_run(reload_conflict)
	if code == OK:
		open_lobby(null, registered_id)


func _input(event: InputEvent) -> void:
	if closing or economy == null or not root_control.visible or focus_paused:
		return
	if state == "FATE":
		if event.is_action_pressed("fate_accept") and not event.is_echo():
			get_viewport().set_input_as_handled()
			_accept_fate()
		elif event.is_action_pressed("restart") and not event.is_echo():
			get_viewport().set_input_as_handled()
			_decline_fate()
		return
	if event.is_action_pressed("restart") and not event.is_echo():
		get_viewport().set_input_as_handled()
		_feedback()
		if state == "LOBBY":
			start_selected()
		else:
			return_to_lobby()


func _process(_delta: float) -> void:
	if state not in ["RUNNING", "FATE"] or not InputPolicy.enabled():
		return
	var window := get_tree().root
	# Windows may keep reporting focus while minimized, without a focus signal.
	if window.mode == Window.MODE_MINIMIZED and not focus_paused:
		_focus_lost()
	elif focus_paused and window.mode != Window.MODE_MINIMIZED and window.has_focus():
		_focus_gained()


func _focus_lost() -> void:
	if not InputPolicy.enabled(): return
	_release_input()
	InputPolicy.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if state in ["RUNNING", "FATE"]:
		focus_paused = true
		get_tree().paused = true


func _focus_gained() -> void:
	if not InputPolicy.enabled(): return
	if get_tree().root.mode == Window.MODE_MINIMIZED:
		return
	if focus_paused:
		focus_paused = false
		get_tree().paused = false
	_release_input()
	if state == "RUNNING" and InputPolicy.enabled():
		# Browsers require a fresh click for pointer lock after focus returns.
		InputPolicy.set_mouse_mode(Input.MOUSE_MODE_VISIBLE if OS.has_feature("web") else Input.MOUSE_MODE_CAPTURED)
	else:
		InputPolicy.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func _release_input() -> void:
	if is_instance_valid(course) and is_instance_valid(course.player): course.player.clear_combat_input()
	for action in ["fire", "special", "fate_accept", "dash", "flip", "strafe_left", "strafe_right"]:
		Input.action_release(action)


func _exit_tree() -> void:
	if focus_paused:
		get_tree().paused = false
	InputPolicy.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	economy = null
	course = null
	if is_instance_valid(root_control):
		root_control.theme = null


func _offer_fate() -> void:
	if economy == null:
		return
	_set_state("FATE")
	fate.offer(course, audio)


func _accept_fate() -> void:
	if state != "FATE":
		return
	audio.unlock()
	var code: int = course.accept_fate()
	if code != OK:
		fate.access.text = "부활권 저장 실패: %s  |  남은 시간 내 재시도" % error_string(code)


func _decline_fate() -> void:
	if state == "FATE":
		_feedback()
		course.decline_fate()


func _revived(awakening: Dictionary, source: String) -> void:
	if economy == null:
		return
	if InputPolicy.enabled(): get_viewport().gui_release_focus()
	_set_state("RUNNING")
	fate.announce(awakening, source)


func _close_requested() -> void:
	if closing:
		return
	closing = true
	course.cancel_visual_warmup()
	get_tree().paused = true
	InputPolicy.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	# Native WebAudio one-shots finish on the browser clock, independently of scene pause.
	var tail := audio.remaining_web_clip_seconds()
	if tail > 0.0: await get_tree().create_timer(tail,true,false,true).timeout
	audio.shutdown()
	# Drain deferred player frees and mixer updates even below 10 rendered FPS.
	await get_tree().process_frame
	await get_tree().process_frame
	# WebAudio must consume the stop command before the engine destroys its mixer.
	await get_tree().create_timer(0.1, true).timeout
	get_tree().quit()
