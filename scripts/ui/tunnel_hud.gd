extends Control

const Parts := preload("res://scripts/ui/ui_parts.gd")
const Player := preload("res://scripts/player/player.gd")
const Badge := preload("res://scripts/ui/hud_badge.gd")
const ITEMS := {"HASTE_ELIXIR":"가속 물약", "INVINCIBLE_STAR":"무적 스타", "TITAN_HEART":"거인의 심장", "GRAVITY_ANCHOR":"중력 앵커"}
const ITEM_COLORS := [Color("#54f298"), Color("#ffe19a"), Color("#ff778f"), Color("#70bcff")]
const HIT_DURATION := 0.42
const AMBER := Color("#ffd179")
const INK := Color("#142028")

var course
var runner: Player
var route_progress := 0.0
var route_section := 0
var health_bar: ProgressBar
var health_label: Label
var balance: BalanceGauge
var balance_offset := 0.0
var clutch_prompt: Label
var skill: Badge
var flip: Badge
var trait_icon: Badge
var doping_icons := {}
var debug_label: Label
var clutch_warning := false
var incoming := Vector2.ZERO
var hit_until := -1.0
var mark := ""
var mark_until := -1.0
var pulse := 0.0
var trait_phase := ""
var _trait_key := ""
var _notice := ""
var _notice_left := 0.0


class BalanceGauge extends Control:
	var ratio := 0.0
	var edge_side := 0
	var anchored := false

	func _draw() -> void:
		var mid := size*.5
		var half := mid.x-4
		draw_line(mid-Vector2(half,0),mid+Vector2(half,0),INK,4,true)
		draw_line(mid-Vector2(half,0),mid+Vector2(half,0),Color("#c0cdd0"),1.5,true)
		draw_line(mid-Vector2(0,3),mid+Vector2(0,3),Color("#e2edee"),1.5)
		if anchored:
			draw_line(mid-Vector2(4,5),mid+Vector2(-4,5),Color("#70bcff"),2)
			draw_line(mid-Vector2(-4,5),mid+Vector2(4,5),Color("#70bcff"),2)
		var dot := mid+Vector2(clampf(ratio,-1,1)*half,0)
		draw_circle(dot,4,INK,true,-1,true)
		draw_circle(dot,2.8,Color.WHITE,true,-1,true)
		if edge_side==0: return
		# A broken ledge and a falling chevron sit beyond the position dot.
		var end := mid+Vector2(half*edge_side,0)
		var out := Vector2(edge_side,0)
		var lip := end+out*5
		var drop := lip+out*6+Vector2.DOWN*8
		var ledge := PackedVector2Array([lip-out*11+Vector2.UP*4,lip+Vector2.UP*4,lip+Vector2.DOWN*3])
		var arrow := PackedVector2Array([drop+Vector2(-3,-3),drop,drop+Vector2(3,-3)])
		for points in [ledge,arrow]:
			draw_polyline(points,INK,5,true)
			draw_polyline(points,AMBER,2.7,true)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var health := Parts.column(self)
	health.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT)
	health.offset_left = 25
	health.offset_right = 115
	health.offset_top = -57
	health.offset_bottom = -19
	health.add_theme_constant_override("separation", 1)
	health_label = Parts.label(health,"",20)
	_outline(health_label)
	health_bar = Parts.bar(health,Color("#83e9a8"))
	health_bar.custom_minimum_size.y = 4
	var sight := Control.new()
	sight.name = "Reticle"
	add_child(sight)
	sight.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	sight.offset_left = -8
	sight.offset_right = 8
	sight.offset_top = -8
	sight.offset_bottom = 8
	sight.draw.connect(func():
		var mid := sight.size*.5
		for axis in [Vector2.LEFT,Vector2.RIGHT,Vector2.UP,Vector2.DOWN]:
			sight.draw_line(mid+axis*2,mid+axis*7,INK,3)
			sight.draw_line(mid+axis*2,mid+axis*6,Color.WHITE,1)
		sight.draw_circle(mid,1,Color.WHITE))
	balance = BalanceGauge.new()
	add_child(balance)
	balance.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM)
	balance.offset_left = -62
	balance.offset_right = 62
	balance.offset_top = -36
	balance.offset_bottom = -16
	clutch_prompt = Parts.label(balance,"SHIFT",12)
	_outline(clutch_prompt)
	clutch_prompt.add_theme_color_override("font_color",AMBER)
	clutch_prompt.hide()
	var row := HBoxContainer.new()
	add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_RIGHT)
	row.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	row.offset_left = -24
	row.offset_right = -24
	row.offset_top = -54
	row.offset_bottom = -24
	row.add_theme_constant_override("separation",6)
	for kind in ITEMS:
		var icon := Badge.new()
		row.add_child(icon)
		icon.configure(kind,ITEM_COLORS[doping_icons.size()],ITEMS[kind])
		doping_icons[kind] = icon
		icon.hide()
	trait_icon = Badge.new()
	row.add_child(trait_icon)
	trait_icon.configure("trait",AMBER,"특성")
	flip = Badge.new()
	row.add_child(flip)
	flip.configure("flip",Color("#cacfe7"),"플립")
	skill = Badge.new()
	row.add_child(skill)
	for pair in [[flip,"ALT"],[skill,"RMB"]]:
		var key := Parts.label(pair[0],pair[1],10)
		_outline(key)
		key.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
		key.offset_top = 0
		key.offset_bottom = 15
		key.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	debug_label = Parts.label(self,"",15)
	debug_label.name = "Telemetry"
	debug_label.position = Vector2(22,27)
	_outline(debug_label)
	debug_label.visible = "--debug-hud" in OS.get_cmdline_user_args()
	visibility_changed.connect(func():
		if not visible:
			hit_until = -1.0
			mark_until = -1.0)
	for control in find_children("*","Control",true,false):
		control.mouse_filter = Control.MOUSE_FILTER_IGNORE


func _outline(label: Label) -> void:
	label.add_theme_constant_override("outline_size",4)
	label.add_theme_color_override("font_outline_color",INK)


func bind(level) -> void:
	_disconnect_traits()
	course = level
	runner = level.player
	trait_phase = ""
	_trait_key = ""
	_notice = ""
	_notice_left = 0.0
	trait_icon.rank = Parts.rarity_rank(runner.profile.rarity)
	trait_icon.accessibility_name = Parts.rarity_text(runner.profile.rarity)+" 특성"
	skill.configure(runner.profile.weapon,Color("#77d9e3"),Parts.SKILLS[runner.profile.weapon])
	runner.attack_resolved.connect(_on_attack)
	runner.hit_confirmed.connect(_on_confirmed)
	runner.shifted.connect(_on_shift)
	runner.damaged_from.connect(_on_damage)
	incoming = Vector2.ZERO
	hit_until = -1.0
	mark_until = -1.0
	refresh()


func _process(delta: float) -> void:
	if visible and runner != null:
		pulse += delta
		_notice_left = maxf(0.0,_notice_left-delta)
		refresh()


func refresh() -> void:
	if runner==null: return
	var state := Parts.trait_status(runner)
	_sync_trait(state)
	route_progress = course.progress
	route_section = course.section_index
	health_label.text = "HP  %.0f" % runner.health
	health_bar.value = runner.health / float(runner.profile.health)*100
	balance.ratio = runner.balance_ratio
	balance.anchored = runner.has_doping("GRAVITY_ANCHOR")
	var star := runner.has_doping("INVINCIBLE_STAR")
	clutch_warning = runner.can_clutch() and not star
	balance.edge_side = 0
	if runner.active and not star:
		if runner.falling: balance.edge_side = runner.fall_side
		elif clutch_warning: balance.edge_side = int(signf(balance.ratio))
	_place_balance()
	balance.queue_redraw()
	clutch_prompt.visible = clutch_warning
	if clutch_warning:
		clutch_prompt.position = Vector2(balance.size.x-clutch_prompt.size.x if balance.edge_side>0 else 0.0,-16)
	if runner.bomb_armed:
		skill.show_state(1.0,"armed")
	else:
		skill.show_state(1.0-runner.special_left/maxf(.001,runner.profile.special_cooldown),"ready" if runner.special_left<=0 else "cooldown")
	flip.show_state(1.0-runner.flip_cooldown/maxf(.001,runner.flip_cooldown_seconds),"ready" if runner.flip_cooldown<=0 else "cooldown")
	for kind in ITEMS:
		var remaining := float(runner.doping.get(kind,0))
		var badge: Badge = doping_icons[kind]
		badge.visible = remaining>0
		if badge.visible: badge.show_state(remaining/float(Player.DOPING_SECONDS[kind]),"active")
	if debug_label.visible:
		var buffs := PackedStringArray()
		for kind in ITEMS:
			if doping_icons[kind].visible: buffs.append("%s %.2fs" % [ITEMS[kind],runner.doping[kind]])
		debug_label.text = "DEBUG   %s   |   구간 %d/3   %.1f / %.0fm\nX %+.2fm / ±%.2fm   기울기 %+.1f°\n측면 %+.2fm/s   전진 %.2fm/s\nRMB %.2fs   ALT %.2fs   |   %s\n%s   %s\n%s" % [Parts.time_text(runner.elapsed),course.section_index+1,course.progress*course.length,course.length,runner.position.x,runner.bridge_width*.5,rad_to_deg(runner.tilt_angle),runner.velocity.x,-runner.velocity.z,runner.special_left,runner.flip_cooldown,Parts.rarity_text(runner.profile.rarity),state.label,state.detail,"  ".join(buffs)]
	queue_redraw()


func _place_balance() -> void:
	var floor_plane := Plane(Vector3(tan(runner.tilt_angle),1,0).normalized(),Vector3(0,runner.floor_height(0),0))
	var side := 1.0 if balance.ratio>=0 else -1.0
	var slots: Array[float] = [0.0,side*190,-side*190,side*270,-side*270]
	if absf(balance.ratio)>=.82 or runner.falling:
		# Keep the warning on the danger side throughout a forward-facing cliff exit.
		var held := balance_offset if balance_offset*side>=110 else side*270
		slots = [held,side*270,side*190,side*110,0.0,-side*270]
	for offset in slots:
		if _over_bridge_edge(offset,floor_plane): continue
		if offset!=balance_offset:
			balance_offset = offset
			balance.offset_left = offset-62
			balance.offset_right = offset+62
		return


func _over_bridge_edge(offset: float, floor_plane: Plane) -> bool:
	# Project the small HUD footprint onto the banked deck, including the SHIFT label.
	var low := Vector2(INF,INF)
	var high := Vector2(-INF,-INF)
	for dx in [-76,76]:
		for dy in [-56,-12]:
			var uv := Vector2(size.x*.5+offset+dx,size.y+dy)
			var point = floor_plane.intersects_ray(runner.camera.global_position,runner.camera.project_ray_normal(uv))
			if point==null: continue
			var half: float = course.width_at(-point.z)*.5
			var gaps := Vector2(point.x-half,point.x+half)
			low = low.min(gaps)
			high = high.max(gaps)
	# The lips of the visible deck and its side rails straddle the physical edge.
	return (low.x<=.48 and high.x>=-.48) or (low.y<=.48 and high.y>=-.48)


func _draw() -> void:
	if runner==null: return
	_draw_doping()
	var mid := size*.5
	if mark_until>runner.elapsed:
		if mark=="armor":
			for side in [-1,1]:
				var x: Vector2 = mid+Vector2(side*10,0)
				_stroke(PackedVector2Array([x+Vector2(-3*side,-4),x+Vector2(0,-4),x+Vector2(0,4),x+Vector2(-3*side,4)]),Color("#c5dfff"))
		else:
			var color := AMBER if mark=="weakpoint" else Color.WHITE
			for diag in [Vector2(-1,-1),Vector2(1,-1),Vector2(-1,1),Vector2(1,1)]:
				_stroke(PackedVector2Array([mid+diag*5,mid+diag*8]),color)
			if mark=="weakpoint":
				_stroke(PackedVector2Array([mid+Vector2(-4,-11),mid+Vector2(0,-15),mid+Vector2(4,-11)]),color)
	for i in 3:
		var start := Vector2(mid.x-62+43*i,16)
		var end := start+Vector2(38,0)
		draw_line(start,end,INK,4)
		draw_line(start,end,Color("#91a4a8") if i==route_section else Color("#606c74"),2)
		var fraction := clampf(route_progress*3-i,0,1)
		if fraction>0: draw_line(start,start+Vector2(38*fraction,0),Color("#84dfce"),3)
		if i==route_section: draw_circle(start+Vector2(38*fraction,0),2.5,Color.WHITE,true,-1,true)
	if hit_until<=runner.elapsed or incoming.is_zero_approx(): return
	var intensity := clampf((hit_until-runner.elapsed)/HIT_DURATION,0,1)
	var edge := mid+incoming*(mid-Vector2(15,15))
	var tangent := Vector2(-incoming.y,incoming.x)
	var arc := PackedVector2Array()
	for i in 17:
		var u := (i-8)/8.0
		arc.append(edge+tangent*u*minf(64,size.y*.105)-incoming*u*u*11)
	draw_polyline(arc,Color(.12,.035,.05,intensity),9,true)
	draw_polyline(arc,Color(1,.25,.29,intensity),4.5,true)
	for side in [-1,1]:
		var tick: Vector2 = edge+tangent*side*6
		draw_line(tick,tick-incoming*9,Color(1,.77,.72,intensity),2.5,true)


func _stroke(line: PackedVector2Array,color: Color) -> void:
	draw_polyline(line,INK,3.5,true)
	draw_polyline(line,color,1.5,true)


func _on_confirmed(feedback: String) -> void:
	mark = feedback
	mark_until = runner.elapsed+.12


func _on_damage(direction: Vector2) -> void:
	incoming = direction
	hit_until = runner.elapsed+HIT_DURATION
	queue_redraw()


func _exit_tree() -> void:
	_disconnect_traits()
	runner = null
	course = null
	doping_icons.clear()

func _draw_doping() -> void:
	if runner == null:
		return
	if runner.has_doping("HASTE_ELIXIR"):
		for side in [-1.0, 1.0]:
			for index in 9:
				var y := fposmod(float(index) / 9.0 + pulse * 0.7, 1.0) * size.y
				var x := 24.0 if side < 0.0 else size.x - 24.0
				draw_line(Vector2(x, y), Vector2(x + side * 48.0, y + 65.0), Color(0.22, 1.0, 0.52, 0.5), 2)
	if runner.has_doping("INVINCIBLE_STAR"):
		var strength: float = 0.12 + 0.07 * sin(pulse * 9.0) + runner.presentation.reflection_left
		for index in 5:
			var inset := float(index) * 7.0
			draw_rect(Rect2(inset, inset, size.x - inset * 2, size.y - inset * 2), Color(1, 0.78, 0.2, strength * 0.4), false, 7)


func _disconnect_traits() -> void:
	if not is_instance_valid(runner): return
	if runner.attack_resolved.is_connected(_on_attack): runner.attack_resolved.disconnect(_on_attack)
	if runner.hit_confirmed.is_connected(_on_confirmed): runner.hit_confirmed.disconnect(_on_confirmed)
	if runner.shifted.is_connected(_on_shift): runner.shifted.disconnect(_on_shift)
	if runner.damaged_from.is_connected(_on_damage): runner.damaged_from.disconnect(_on_damage)


func _sync_trait(state: Dictionary) -> void:
	if state.key!=_trait_key:
		if state.phase in ["ready","active"]:
			_notice_left = 0
			runner.sfx.play_rarity(trait_icon.rank,state.phase)
		elif trait_phase=="active" and runner.active:
			_notice = "end"
			_notice_left = .7
			runner.sfx.play_rarity(trait_icon.rank,"end")
	_trait_key = state.key
	trait_phase = state.phase
	trait_icon.accessibility_description = state.label+"  "+state.detail
	trait_icon.show_state(state.fill,_notice if _notice_left>0 else trait_phase)


func _on_attack(packet: Dictionary) -> void:
	_sync_trait(Parts.trait_status(runner))
	if float(packet.get("trait_bonus",0))>0 and runner.trait_active_left<=0:
		_notice = "spent"
		_notice_left = .6
		trait_icon.show_state(trait_icon.fill,_notice)
		runner.sfx.play_rarity(trait_icon.rank,"spent")


func _on_shift(_clutch: bool) -> void:
	_sync_trait(Parts.trait_status(runner))
