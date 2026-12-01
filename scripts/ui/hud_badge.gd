extends Control

# The same outline measures cooldown, charge or remaining lifetime.
var glyph := ""
var tint := Color.WHITE
var fill := 0.0
var phase := ""
var rank := 0
const INK := Color("#142028")
const PAPER := Color("#e7f4ef")
const SHAPES := {
	"blade":[[-6,-5,0,-7,6,-5,5,2,0,7,-5,2,-6,-5]],
	"bow":[[-7,5,6,-5,1,-5],[6,-5,5,0],[-5,-4,1,2]],
	"staff":[[-6,7,2,-2],[0,-4,3,-7,6,-4,3,-1,0,-4],[-5,-5,-3,-5],[-4,-7,-4,-3]],
	"launcher":[[-6,0,-3,-4,2,-4,5,0,4,5,0,7,-5,5,-6,0],[2,-4,3,-7,7,-6]],
	"rift":[[-7,6,0,-6,2,-5,-3,6],[0,6,7,-6]],
	"flip":[[-6,1,-5,-3,-2,-6,2,-6,6,-3,6,1,3,5,-2,6],[-2,2,-4,6,0,8]],
	"trait":[[0,-7,6,0,0,7,-6,0,0,-7]],
	"HASTE_ELIXIR":[[-6,5,0,-4,-2,-4,4,-7,0,0,3,-1,-4,7]],
	"INVINCIBLE_STAR":[[0,-7,2,-2,7,-2,3,2,5,7,0,4,-5,7,-3,2,-7,-2,-2,-2,0,-7]],
	"TITAN_HEART":[[0,7,-7,0,-6,-5,-3,-6,0,-3,3,-6,6,-5,7,0,0,7]],
	"GRAVITY_ANCHOR":[[0,-6,0,6],[-6,0,-5,4,0,7,5,4,6,0],[-3,-3,3,-3]]
}
var lines: Array[PackedVector2Array] = []


func configure(symbol: String, color: Color, title: String) -> void:
	glyph = symbol
	tint = color
	accessibility_name = title
	custom_minimum_size = Vector2(30,30)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	lines.clear()
	for stroke in SHAPES[symbol]:
		var line := PackedVector2Array()
		for i in range(0, stroke.size(), 2):
			line.append(Vector2(stroke[i],stroke[i+1]))
		lines.append(line)
	queue_redraw()


func show_state(amount: float, state: String) -> void:
	amount = clampf(amount,0,1)
	if is_equal_approx(fill,amount) and phase==state: return
	fill = amount
	phase = state
	queue_redraw()


func _draw() -> void:
	if glyph.is_empty(): return
	draw_set_transform(size*.5)
	var radius := 12.0
	draw_arc(Vector2.ZERO,radius,0,TAU,40,INK,4.5,true)
	draw_arc(Vector2.ZERO,radius,0,TAU,40,Color("#87979c"),1.0,true)
	if fill>0.001:
		draw_arc(Vector2.ZERO,radius,-PI*.5,TAU*fill-PI*.5,40,tint,2.4,true)
	var color := PAPER if phase!="cooldown" else Color("#9aa8aa")
	for line in lines:
		draw_polyline(line,INK,4.2,true)
		draw_polyline(line,color,1.8,true)
	if phase=="armed":
		for axis in [Vector2.UP, Vector2.LEFT, Vector2.RIGHT]:
			draw_line(axis*12,axis*16,PAPER,2.0,true)
	if glyph!="trait": return
	for i in rank:
		var x := (float(i) - (rank-1)*.5)*3.6
		draw_line(Vector2(x,17),Vector2(x,20),PAPER,1.7)
	if phase in ["ready","active"]:
		draw_circle(Vector2.ZERO,2.7,tint,true,-1,true)
	if phase=="active":
		for axis in [Vector2.UP,Vector2.RIGHT,Vector2.DOWN,Vector2.LEFT]:
			draw_line(axis*8,axis*15,tint,2.5,true)
	elif phase in ["spent","end"]:
		draw_arc(Vector2.ZERO,8,0,TAU,24,tint,1.2,true)
