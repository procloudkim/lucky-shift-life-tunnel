extends RefCounted

const Chronicle := preload("res://scripts/core/chronicle_store.gd")
const BONUS_NAMES := {"damage": "공격력", "speed": "이속/공속", "shift_cooldown": "특수 스킬 쿨감", "vision": "시야", "balance": "균형 안정성"}
const BASE_NAMES := {"knight": "기사", "mage": "마도사", "hunter": "사냥꾼", "bomber": "폭파광", "wanderer": "차원방랑자"}
const ELEMENT_NAMES := {"ember": "홍련", "sky": "창공", "abyss": "심연", "radiance": "성광"}
const SKILLS := {
	"blade": "방패 문장 | 조준 지점의 지상과 공중 적을 함께 강타",
	"staff": "응축 폭발 | 응축탄이 부딪힌 곳에서 폭발",
	"bow": "집중 관통 | 일직선의 적을 최대 둘까지 꿰뚫는 볼트",
	"launcher": "점착 폭탄 | 적이나 벽에 붙인 뒤 다시 우클릭해 기폭",
	"rift": "공간 절단 | 넓은 절단면 안의 적을 타격"
}
const SCHOOL_NAMES := {"assault": "맹공", "gale": "질풍", "guard": "수호"}
const COLORS := {"ember": Color("#ff795e"), "sky": Color("#66dbff"), "abyss": Color("#b39aff"), "radiance": Color("#ffe19a")}


static func label(parent: Node, text: String, font_size: int = 18) -> Label:
	var node := Label.new()
	node.text = text
	node.add_theme_font_size_override("font_size", font_size)
	parent.add_child(node)
	return node


static func button(parent: Node, text: String, action: Callable) -> Button:
	var node := Button.new()
	node.text = text
	node.custom_minimum_size.y = 42
	node.pressed.connect(action)
	parent.add_child(node)
	return node


static func bar(parent: Node, color: Color) -> ProgressBar:
	var node := ProgressBar.new()
	node.show_percentage = false
	node.custom_minimum_size = Vector2(0, 8)
	var fill := StyleBoxFlat.new()
	fill.bg_color = color
	node.add_theme_stylebox_override("fill", fill)
	parent.add_child(node)
	return node


static func column(parent: Node, expand: bool = false) -> VBoxContainer:
	var node := VBoxContainer.new()
	if expand:
		node.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(node)
	return node


static func panel(parent: Node) -> VBoxContainer:
	var box := PanelContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(box)
	return column(box, true)


static func time_text(seconds: float) -> String:
	var milliseconds := maxi(0, floori(seconds * 1000.0))
	return "%02d:%02d.%03d" % [milliseconds / 60000, (milliseconds / 1000) % 60, milliseconds % 1000]


static func totals_text(totals: Dictionary) -> String:
	var values := PackedStringArray()
	for key in BONUS_NAMES:
		values.append("%s +%.2f%%" % [BONUS_NAMES[key], float(totals[key])])
	return "전 캐릭터 공통  |  " + "   /   ".join(values)


static func rarity_rank(tier: String) -> int:
	return ["Normal","Rare","SR","SSR","SSSR"].find(tier) + 1


static func rarity_text(tier: String) -> String:
	return "%s  %s" % [tier, ["","I","II","III","IV","V"][rarity_rank(tier)]]


static func rarity_frame(panel: PanelContainer, tier: String) -> void:
	var style := panel.get_theme_stylebox("panel", "PanelContainer").duplicate() as StyleBoxFlat
	var width := mini(3, rarity_rank(tier))
	style.border_width_left = width
	style.border_width_right = width
	style.border_width_top = width
	style.border_width_bottom = width
	style.border_color = Color("#b5d6df")
	panel.add_theme_stylebox_override("panel", style)


static func trait_text(tier: String) -> String:
	var rule: Dictionary = Chronicle.Catalog.RARITY_TRAITS[tier]
	var reward := "다음 명중 +%.0f%%" % (float(rule.bonus)*100.0)
	match tier:
		"Normal": return "연속 타격 | 유효 공격 %d회 → %s" % [rule.hits,reward]
		"Rare": return "예고된 강타 | 유효 공격 %d회 → %s" % [rule.hits,reward]
		"SR": return "위상 연계 | 유효 공격 %d회\n특수/기사회생 적중 + 6초 → %s" % [rule.hits,reward]
		"SSR": return "각성 | 유효 공격 %d회로 준비\n다음 명중부터 %.1f초 공격 +%.0f%%" % [rule.hits,rule.seconds,float(rule.bonus)*100]
		"SSSR": return "위험 전환 | 보호 없는 기사회생으로 충전\n1회 +50%% / 2회 %s" % reward
	return ""


static func trait_status(player) -> Dictionary:
	var tier: String = player.profile.rarity
	var rule: Dictionary = Chronicle.Catalog.RARITY_TRAITS[tier]
	if not player.active:
		return {"phase":"idle","key":"idle","label":"특성 대기","detail":"","fill":0.0}
	if player.trait_active_left > 0.0:
		return {"phase":"active","key":"active","label":"각성 ACTIVE  +%.0f%%" % (rule.bonus*100),"detail":"남은 %.2fs" % player.trait_active_left,"fill":player.trait_active_left/float(rule.seconds)}
	if player.trait_ready:
		var bonus: float = float(rule.bonus)*(player.trait_hits/2.0 if tier=="SSSR" else 1.0)
		return {"phase":"ready","key":"ready:%.2f"%bonus,"label":"준비 READY  +%.0f%%"%(bonus*100),"detail":"다음 명중부터 %.1f초 각성"%rule.seconds if tier=="SSR" else "다음 명중에 강화 | 허공 발사 유지","fill":player.trait_hits/2.0 if tier=="SSSR" else 1.0}
	var detail := "유효 공격 %d / %d" % [player.trait_hits,rule.hits]
	if tier == "SR":
		detail += " | 연계 적중 %.1fs" % player.trait_shift_left if player.trait_shift_left>0 else " | 특수/기사회생 적중 필요"
	if tier == "SSSR": detail = "보호 없는 기사회생 %d / 2" % player.trait_hits
	return {"phase":"charging","key":"charging","label":"특성 CHARGE","detail":detail,"fill":float(player.trait_hits)/float(rule.hits)}
