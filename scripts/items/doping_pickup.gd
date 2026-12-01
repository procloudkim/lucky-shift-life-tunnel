extends Area3D

signal collected(kind: String)
const Asset := preload("res://scripts/level/asset_visual.gd")
const MODELS := {"HASTE_ELIXIR":"elixir", "INVINCIBLE_STAR":"chalice", "TITAN_HEART":"heart", "GRAVITY_ANCHOR":"anchor"}
const COLORS := {"HASTE_ELIXIR": Color(0.15, 1, 0.35), "INVINCIBLE_STAR": Color(1, 0.8, 0.08), "TITAN_HEART": Color(1, 0.12, 0.23), "GRAVITY_ANCHOR": Color(0.3, 0.65, 1)}
@export_enum("HASTE_ELIXIR", "INVINCIBLE_STAR", "TITAN_HEART", "GRAVITY_ANCHOR") var kind := "HASTE_ELIXIR"
var taken := false
var visual: Node3D
var _phase := 0.0


func _ready() -> void:
	# Detect the runner without offering the pickup as a target to weapons.
	collision_layer = 0
	collision_mask = 4
	var sphere := SphereShape3D.new()
	sphere.radius = 0.5
	var collider := CollisionShape3D.new()
	collider.shape = sphere
	add_child(collider)
	visual = Node3D.new()
	add_child(visual)
	var prop := Asset.new()
	prop.asset_path = "res://assets/prop/%s.glb" % MODELS[kind]
	prop.fit_height = 0.85
	prop.position.y = -0.4
	visual.add_child(prop)
	var light := OmniLight3D.new()
	light.light_color = COLORS[kind]
	light.light_energy = 0.65
	light.omni_range = 3.0
	light.light_cull_mask &= ~Asset.UNLIT_ENEMY_LAYER
	visual.add_child(light)
	body_entered.connect(_collect)


func _collect(body: Node3D) -> void:
	if taken or not body.has_method("apply_doping"):
		return
	if body.apply_doping(kind):
		taken = true
		collected.emit(kind)
		set_deferred("monitoring", false)
		hide()
		queue_free()


func _process(delta: float) -> void:
	_phase += delta
	visual.rotation.y = _phase * 1.5
	visual.position.y = sin(_phase * 3.0) * 0.12
