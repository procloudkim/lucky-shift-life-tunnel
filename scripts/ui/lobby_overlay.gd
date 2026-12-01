extends MarginContainer

signal start_requested(book_id: String)
signal interacted
signal revealed(tier: String)
const Parts := preload("res://scripts/ui/ui_parts.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const WEAPON_NAMES := {"blade": "대검과 방패", "staff": "지팡이", "bow": "석궁", "launcher": "폭탄 발사기", "rift": "차원 칼날"}
const PRIMARY_ATTACKS := {
	"staff": "마법탄이 날아가 닿은 곳에서 작게 폭발",
	"bow": "석궁 볼트로 조준선의 첫 적을 사격",
	"launcher": "직격 폭발탄이 닿은 곳의 적을 함께 타격",
	"rift": "직선 빔으로 경로의 적을 관통"
}
var economy: Economy
var browsing := false
var inspected_id := ""
var cells := {}
var grid: GridContainer
var unknown_row: HBoxContainer
var ownership_filter: OptionButton
var rarity_filter: OptionButton
var weapon_filter: OptionButton
var reset_filters: Button
var result_count: Label
var empty_result: Label
var random_button: Button
var hof_button: Button
var reroll_button: Button
var start_button: Button
var deploy_button: Button
var deploy_note: Label
var first_goal: Label
var card_scroll: ScrollContainer
var stats_button: Button
var weapon_label: Label
var title: Label
var identity: Label
var details: Label
var reward: Label
var stats: Label
var warning: Label
var error_label: Label
var collection: Label
var preview: SubViewportContainer
var rarity_label: Label
var trait_label: Label
var card_frame: PanelContainer
var reveal_tween: Tween
var _shown := ""

class Badge extends Control:
	var base := "knight"
	var color := Color.WHITE
	var locked := false
	var rank := 0
	func _draw() -> void:
		var center := size * 0.5
		var radius := minf(size.x, size.y) * 0.38
		draw_circle(center, radius, Color(0.08, 0.18, 0.21))
		var ink := Color(0.3, 0.38, 0.42) if locked else color
		if locked:
			draw_circle(center + Vector2(0, -radius * 0.3), radius * 0.22, ink)
			draw_rect(Rect2(center + Vector2(-radius * 0.5, 0), Vector2(radius, radius * 0.6)), ink)
		elif base == "knight":
			draw_line(center + Vector2(0, radius * 0.65), center - Vector2(0, radius * 0.75), ink, 5)
			draw_line(center + Vector2(-radius * 0.45, radius * 0.25), center + Vector2(radius * 0.45, radius * 0.25), ink, 5)
		elif base == "mage":
			draw_line(center + Vector2(-radius * 0.35, radius * 0.7), center + Vector2(radius * 0.3, -radius * 0.5), ink, 5)
			draw_circle(center + Vector2(radius * 0.3, -radius * 0.5), radius * 0.25, ink)
		elif base == "hunter":
			draw_arc(center - Vector2(radius * 0.15, 0), radius * 0.7, -PI / 2, PI / 2, 24, ink, 4)
			draw_line(center + Vector2(-radius * 0.15, -radius * 0.7), center + Vector2(-radius * 0.15, radius * 0.7), ink, 2)
			draw_line(center - Vector2(radius * 0.6, 0), center + Vector2(radius * 0.8, 0), ink, 3)
		elif base == "bomber":
			draw_circle(center, radius * 0.52, ink)
			draw_line(center + Vector2(0, -radius * 0.5), center + Vector2(radius * 0.4, -radius * 0.8), ink, 4)
		else:
			draw_arc(center, radius * 0.65, 0, TAU, 32, ink, 4)
			draw_line(center - Vector2(radius * 0.8, 0), center + Vector2(radius * 0.8, 0), ink, 3)

		if not locked:
			for i in rank:
				draw_line(Vector2(center.x+(i-(rank-1)*0.5)*4, size.y-4), Vector2(center.x+(i-(rank-1)*0.5)*4, size.y-1), ink, 2)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_theme_constant_override("margin_left", 32)
	add_theme_constant_override("margin_right", 32)
	add_theme_constant_override("margin_top", 105)
	add_theme_constant_override("margin_bottom", 26)
	var layout := Parts.column(self, true)
	var heading := HBoxContainer.new()
	layout.add_child(heading)
	Parts.label(heading, "LUCKY SHIFT  /  LIFE TUNNEL", 30).size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Parts.label(heading, "A/D 균형 | LMB 공격 | RMB 특수 | Shift 기사회생 | Alt 플립", 16)
	var modes := HBoxContainer.new()
	layout.add_child(modes)
	random_button = Parts.button(modes, "현재 출격 후보", _choose_random)
	hof_button = Parts.button(modes, "전당 도감", _choose_hof)
	start_button = Parts.button(modes, "", func(): interacted.emit(); start_requested.emit(""))
	reroll_button = Parts.button(modes, "", _reroll)
	first_goal = Parts.label(layout, "", 17)
	first_goal.modulate = Color("#ffe19a")
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	layout.add_child(body)
	var card_panel := Parts.panel(body)
	card_panel.add_theme_constant_override("separation", 4)
	card_frame = card_panel.get_parent()
	card_panel.get_parent().custom_minimum_size.x = 470
	card_panel.get_parent().size_flags_horizontal = Control.SIZE_FILL
	card_scroll = ScrollContainer.new()
	card_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	card_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	card_panel.add_child(card_scroll)
	card_scroll.get_v_scroll_bar().changed.connect(_scroll_to_stats, CONNECT_DEFERRED)
	var card := Parts.column(card_scroll, true)
	card.add_theme_constant_override("separation", 5)
	var head := HBoxContainer.new()
	card.add_child(head)
	preview = preload("res://scripts/ui/character_preview.gd").new()
	head.add_child(preview)
	preview.custom_minimum_size = Vector2(108,134)
	var name_column := Parts.column(head, true)
	name_column.add_theme_constant_override("separation", 6)
	rarity_label = Parts.label(name_column, "", 22)
	title = Parts.label(name_column, "", 20)
	title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	identity = Parts.label(name_column, "", 15)
	identity.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	weapon_label = Parts.label(name_column, "", 18)
	details = Parts.label(card, "", 17)
	details.autowrap_mode = TextServer.AUTOWRAP_WORD
	trait_label = Parts.label(card, "", 16)
	trait_label.autowrap_mode = TextServer.AUTOWRAP_WORD
	reward = Parts.label(card, "", 18)
	reward.modulate = Color("#ffe19a")
	reward.autowrap_mode = TextServer.AUTOWRAP_WORD
	warning = Parts.label(card, "", 15)
	warning.autowrap_mode = TextServer.AUTOWRAP_WORD
	warning.modulate = Color("#ffb797")
	stats = Parts.label(card, "", 16)
	stats.hide()
	deploy_note = Parts.label(card_panel, "", 15)
	var actions := HBoxContainer.new()
	card_panel.add_child(actions)
	stats_button = Parts.button(actions, "상세 수치 보기", _toggle_stats)
	stats_button.toggle_mode = true
	stats_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	deploy_button = Parts.button(actions, "이 캐릭터로 출격", _deploy_inspected)
	error_label = Parts.label(card_panel, "", 15)
	error_label.modulate = Color("#ff9c8a")
	var book := Parts.panel(body)
	var book_heading := HBoxContainer.new()
	book.add_child(book_heading)
	collection = Parts.label(book_heading, "전당 도감", 22)
	collection.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	result_count = Parts.label(book_heading, "", 16)
	var filters := HBoxContainer.new()
	book.add_child(filters)
	ownership_filter = _filter_menu(filters, "보유", ["owned", "unowned"], {"owned": "보유", "unowned": "미보유"})
	rarity_filter = _filter_menu(filters, "희귀도", Economy.RARITY_WEIGHTS.keys())
	weapon_filter = _filter_menu(filters, "무기", WEAPON_NAMES.keys(), WEAPON_NAMES)
	reset_filters = Parts.button(filters, "필터 초기화", _reset_filters)
	empty_result = Parts.label(book, "조건에 맞는 인물이 없어요", 16)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	book.add_child(scroll)
	grid = GridContainer.new()
	grid.columns = 5
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 7)
	grid.add_theme_constant_override("v_separation", 7)
	scroll.add_child(grid)
	unknown_row = HBoxContainer.new()
	book.add_child(unknown_row)
	var compact_styles := {}
	for style_name in ["normal", "hover", "pressed", "disabled"]:
		var style := get_theme_stylebox(style_name, "Button").duplicate() as StyleBoxFlat
		style.content_margin_left = 32
		style.content_margin_right = 6
		style.content_margin_top = 8
		style.content_margin_bottom = 8
		compact_styles[style_name] = style
	var cards := Parts.Chronicle.Catalog.generate().values()
	cards.sort_custom(func(a: Dictionary, b: Dictionary): return String(a.name) < String(b.name))
	for entry: Dictionary in cards:
		var id: String = entry.id
		var cell := Parts.button(unknown_row if id == Economy.HIDDEN_ID else grid, "", _select_character.bind(id))
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		cell.custom_minimum_size = Vector2(106, 78)
		cell.autowrap_mode = TextServer.AUTOWRAP_WORD
		cell.add_theme_font_size_override("font_size", 13)
		cell.alignment = HORIZONTAL_ALIGNMENT_LEFT
		for style_name in compact_styles:
			cell.add_theme_stylebox_override(style_name, compact_styles[style_name])
		cell.add_theme_color_override("font_disabled_color", Color("#879ba4"))
		var icon := Badge.new()
		icon.position = Vector2(3, 14)
		icon.size = Vector2(27, 32)
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(icon)
		cells[id] = cell


func _filter_menu(parent: HBoxContainer, caption: String, keys: Array, labels: Dictionary = {}) -> OptionButton:
	var menu := OptionButton.new()
	menu.accessibility_name = caption + " 필터"
	menu.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	menu.add_item(caption + " 전체")
	menu.set_item_metadata(0, "")
	for key in keys:
		menu.add_item(labels.get(key, key))
		menu.set_item_metadata(menu.item_count - 1, key)
	menu.item_selected.connect(_filter_cards)
	parent.add_child(menu)
	return menu


func _reset_filters() -> void:
	for menu in [ownership_filter, rarity_filter, weapon_filter]:
		menu.select(0)
	_filter_cards()


func _filter_cards(_index: int = 0) -> void:
	var ownership: String = ownership_filter.get_selected_metadata()
	var tier: String = rarity_filter.get_selected_metadata()
	var weapon: String = weapon_filter.get_selected_metadata()
	var count := 0
	for id in cells:
		var cell: Button = cells[id]
		if cell.get_parent() != grid:
			continue
		var card := economy.character_card(id)
		var owned := economy.owns_character(id)
		cell.visible = (
			(ownership.is_empty() or owned == (ownership == "owned"))
			and (tier.is_empty() or card.rarity == tier)
			and (weapon.is_empty() or card.weapon == weapon)
		)
		if cell.visible:
			count += 1
	result_count.text = "검색 결과 %d명" % count
	empty_result.visible = count == 0
	if not inspected_id.is_empty() and not cells[inspected_id].visible:
		inspected_id = ""
		if browsing:
			_show_card()


func bind(session: Economy, new_draft: bool, registered_id: String = "") -> void:
	var first_display := economy != session
	economy = session
	if first_display:
		for menu in [ownership_filter, rarity_filter, weapon_filter]:
			menu.select(0)
	_shown = ""
	browsing = economy.owns_character(registered_id)
	inspected_id = registered_id if browsing else ""
	if browsing:
		var card := economy.character_card(registered_id)
		var match_values := {ownership_filter: "owned", rarity_filter: card.rarity, weapon_filter: card.weapon}
		for menu: OptionButton in match_values:
			if menu.selected != 0 and menu.get_selected_metadata() != match_values[menu]:
				menu.select(0)
	refresh()
	if browsing:
		grid.get_parent().ensure_control_visible.call_deferred(cells[inspected_id])
	if (first_display or new_draft) and not start_button.disabled and economy.mode == "random" and not economy.hidden_challenge:
		_reveal(economy.character_card(economy.selected).rarity)


func _choose_random() -> void:
	interacted.emit()
	browsing = false
	_show_card()


func _choose_hof() -> void:
	interacted.emit()
	browsing = true
	_show_card()


func _select_character(id: String) -> void:
	interacted.emit()
	if economy.character_card(id).is_empty() or (id == Economy.HIDDEN_ID and not economy.hidden_found()):
		return
	browsing = true
	inspected_id = id
	_show_card()


func _deploy_inspected() -> void:
	if browsing and not inspected_id.is_empty() and not deploy_button.disabled:
		interacted.emit()
		start_requested.emit(inspected_id)


func _reroll() -> void:
	interacted.emit()
	if economy.reroll() != OK:
		show_error("리롤을 사용할 수 없습니다.")
		return
	browsing = false
	refresh()
	_reveal(economy.character_card(economy.selected).rarity)


func show_error(message: String) -> void:
	error_label.text = message
	error_label.visible = not message.is_empty()


func refresh() -> void:
	if economy == null:
		return
	collection.text = "전당 도감  %d / 60" % economy.collection_count()
	var hidden_known := economy.hidden_found()
	var hidden_cell: Button = cells[Economy.HIDDEN_ID]
	if hidden_known and hidden_cell.get_parent() == unknown_row:
		hidden_cell.reparent(grid, false)
		grid.move_child(hidden_cell, cells.keys().find(Economy.HIDDEN_ID))
		rarity_filter.add_item("SSSR")
		rarity_filter.set_item_metadata(rarity_filter.item_count - 1, "SSSR")
	elif not hidden_known and hidden_cell.get_parent() == grid:
		hidden_cell.reparent(unknown_row, false)
		if rarity_filter.get_selected_metadata() == "SSSR":
			rarity_filter.select(0)
		rarity_filter.remove_item(rarity_filter.item_count - 1)
		hidden_cell.show()
	unknown_row.visible = not hidden_known
	hidden_cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL if hidden_known else Control.SIZE_SHRINK_BEGIN
	hidden_cell.custom_minimum_size.y = 78 if hidden_known else 50
	for id in cells:
		var cell: Button = cells[id]
		var owned := economy.owns_character(id)
		var card := economy.character_card(id)
		var concealed: bool = id == Economy.HIDDEN_ID and not hidden_known
		var icon: Badge = cell.get_child(0)
		cell.disabled = concealed or economy.save_error() != OK
		cell.focus_mode = Control.FOCUS_NONE if cell.disabled else Control.FOCUS_ALL
		icon.locked = concealed
		if concealed:
			cell.text = "미확인\n???"
			cell.tooltip_text = "미확인 인물"
			cell.accessibility_name = "미확인 인물"
			cell.accessibility_description = ""
			icon.rank = 0
			icon.base = ""
			icon.color = Color.WHITE
		else:
			var status := "보유" if owned else ("히든 도전" if id == Economy.HIDDEN_ID else "미보유")
			var weapon: String = WEAPON_NAMES[card.weapon]
			cell.text = "%s\n%s | %s\n%s" % [card.name, card.rarity, status, weapon]
			cell.accessibility_name = "%s, %s, %s, %s" % [card.name, weapon, card.rarity, status]
			if owned:
				cell.accessibility_description = "Lv.%d | %s" % [economy.owned_progress(id).level, Parts.trait_text(card.rarity)]
			elif id == Economy.HIDDEN_ID:
				cell.accessibility_description = "완주하면 전당 등록, 실패해도 재도전 가능"
			else:
				cell.accessibility_description = "무작위 환생에서 이 인물로 완주하면 등록합니다."
			cell.tooltip_text = cell.accessibility_name + "\n" + cell.accessibility_description
			icon.rank = Parts.rarity_rank(card.rarity)
			icon.base = card.base
			icon.color = Parts.COLORS[card.element]
		icon.queue_redraw()
	_filter_cards()
	_show_card()


func _toggle_stats() -> void:
	stats.visible = stats_button.button_pressed
	stats_button.text = "상세 수치 접기" if stats.visible else "상세 수치 보기"
	if stats.visible:
		_scroll_to_stats.call_deferred()
	else:
		card_scroll.scroll_vertical = 0


func _scroll_to_stats() -> void:
	if stats.is_visible_in_tree():
		card_scroll.scroll_vertical = ceili(card_scroll.get_v_scroll_bar().max_value)


func _show_card() -> void:
	show_error("")
	var concealed := economy.selected == Economy.HIDDEN_ID and not economy.hidden_found()
	var target := economy.character_card(economy.selected) if not concealed else {}
	var has_target := not target.is_empty()
	var can_start := economy.drafting and economy.save_error() == OK
	start_button.disabled = not can_start or not has_target
	start_button.text = "%s  |  이 후보로 출격 R" % target.name if has_target else "출격 대상 없음"
	first_goal.visible = can_start and has_target and economy.mode == "random" and economy.collection_count() == 0 and not economy.hidden_challenge
	first_goal.text = "첫 등록 목표  |  %s 출격 후 1,440m를 완주하세요. 전당에 등록되고 모든 캐릭터가 %s +%.2f%%를 얻어요." % [target.name, Parts.BONUS_NAMES[target.reward], target.b0] if first_goal.visible else ""
	reroll_button.visible = economy.mode == "random" and not economy.hidden_challenge
	reroll_button.text = "무료 리롤  %d / 3" % economy.rerolls_left
	reroll_button.disabled = economy.rerolls_left <= 0 or not can_start
	random_button.modulate = Color("#8babb2") if browsing else Color.WHITE
	hof_button.modulate = Color.WHITE if browsing else Color("#8babb2")
	var id := inspected_id if browsing else economy.selected
	var owned := economy.owns_character(id)
	var hidden_known := id == Economy.HIDDEN_ID and economy.hidden_found()
	var challenge := hidden_known and not owned
	var show_deploy := browsing and (owned or challenge)
	deploy_note.visible = show_deploy
	deploy_button.visible = show_deploy
	deploy_button.disabled = not show_deploy or not can_start
	deploy_button.text = "히든 도전" if challenge else "이 캐릭터로 출격"
	deploy_note.text = "첫 완주 시 전당 등록" if challenge else "완주 성적에 따라 전당 EXP"
	var hof_sortie := (browsing and owned) or (not browsing and economy.mode == "hof")
	warning.text = ""
	warning.hide()
	var card := target if id == economy.selected else economy.character_card(id)
	var readable := not card.is_empty() and (id != Economy.HIDDEN_ID or hidden_known)
	stats_button.visible = readable
	if not readable or id != _shown:
		stats_button.set_pressed_no_signal(false)
		_toggle_stats()
	if not readable:
		_stop_reveal()
		rarity_label.text = ""
		trait_label.text = ""
		weapon_label.text = ""
		_shown = ""
		Parts.rarity_frame(card_frame, "")
		title.text = "열람할 카드를 선택하세요" if browsing else "출격 데이터 확인 필요"
		identity.text = "무작위 환생으로 첫 인물을 봉안하세요." if economy.collection_count() == 0 else ""
		details.text = ""
		reward.text = ""
		stats.text = ""
		preview.show_profile({})
		if id == Economy.HIDDEN_ID:
			title.text = "미확인 인물"
			identity.text = ""
		return
	var profile := economy.profile_for(id)
	if id != _shown:
		_stop_reveal()
		rarity_label.modulate.a = 1.0
		Parts.rarity_frame(card_frame, card.rarity)
		preview.show_profile(profile)
		_shown = id
	rarity_label.text = Parts.rarity_text(card.rarity) + "  희귀도"
	trait_label.text = "희귀도 특성  |  " + Parts.trait_text(card.rarity)
	title.text = ("열람 중  " if browsing else "출격 후보  ") + str(card.name)
	identity.text = "%s / %s / %s" % [Parts.BASE_NAMES[card.base], Parts.ELEMENT_NAMES[card.element], Parts.SCHOOL_NAMES[card.school]]
	weapon_label.text = "무기  |  " + str(WEAPON_NAMES[card.weapon])
	var primary: String = "전방 %.0fm를 대검으로 베기" % profile.range if card.weapon == "blade" else PRIMARY_ATTACKS[card.weapon]
	details.text = "좌클릭  %s\n우클릭  %s" % [primary, Parts.SKILLS[card.weapon]]
	if hof_sortie:
		var entry := economy.owned_progress(card.id)
		reward.text = "완주 보상  |  성적(S~F)에 따라 전당 EXP\n전당 Lv.%d (%d / %d EXP)  |  공통 %s +%.3f%%" % [entry.level, entry.exp, Parts.Chronicle.required_exp(entry.level), Parts.BONUS_NAMES[card.reward], Parts.Chronicle.buff(card.b0, entry.level)]
		warning.text = "지정 출격 시 신규 캐릭터 획득 불가"
	elif owned:
		reward.text = "무작위 중복 완주  |  추가 패시브 0%, 전당 EXP 0"
	else:
		reward.text = "첫 등록 보상  |  전 캐릭터 공통 %s +%.2f%%" % [Parts.BONUS_NAMES[card.reward], card.b0]
		if challenge:
			warning.text = "도전 완주 시 전당 등록, 실패해도 재도전 가능"
		elif browsing:
			warning.text = "무작위 환생에서 이 인물로 완주하면 등록돼요."
	warning.visible = not warning.text.is_empty()
	stats.text = "\n".join([
		"질량 %.1fkg  |  균형 %.3f" % [profile.mass, profile.balance],
		"적 상성  군집 x%.2f  중장갑 x%.2f  교란 x%.2f" % [profile.enemy_multipliers.swarm, profile.enemy_multipliers.armored, profile.enemy_multipliers.occluder],
		"원소  홍련 x%.2f  창공 x%.2f  심연 x%.2f  성광 x%.2f" % [profile.element_multipliers.ember, profile.element_multipliers.sky, profile.element_multipliers.abyss, profile.element_multipliers.radiance],
		"최종 배율  |  공격 x%.3f  이동 x%.3f  공속 x%.3f" % [profile.damage / card.damage, profile.speed / card.speed, card.interval / profile.interval],
		"균형 x%.3f  시야 x%.3f  |  희귀도 공격 보정 x%.2f" % [profile.balance / card.balance, profile.vision / card.vision, profile.rarity_damage_scale],
		"전진 %.2fm/s  |  발사 간격 %.3f초" % [profile.speed, profile.interval],
		"특수 스킬 쿨타임 %.3f초" % profile.special_cooldown
	])


func _exit_tree() -> void:
	_stop_reveal()
	card_frame = null
	economy = null
	cells.clear()


func _reveal(tier: String) -> void:
	_stop_reveal()
	if not browsing:
		rarity_label.modulate.a = 0.35
		reveal_tween = create_tween()
		reveal_tween.tween_property(rarity_label, "modulate:a", 1.0, 0.18 + 0.04*Parts.rarity_rank(tier))
	revealed.emit(tier)


func _stop_reveal() -> void:
	if reveal_tween != null and reveal_tween.is_valid(): reveal_tween.kill()
	reveal_tween = null
