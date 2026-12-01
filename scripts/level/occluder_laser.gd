extends Node3D

const Attack := preload("res://scripts/player/attack_visual.gd")
const WARNING := .40
const LOCK := .20
const PERIOD := 2.20
const REACH := 30.0
var crystal: Node3D
var ring: Node3D
var glow: StandardMaterial3D
var guide: MeshInstance3D
var locked := false
var origin := Vector3.ZERO
var direction := Vector3.FORWARD
var _stagger := 0.0
var _immunity := 0.0
var _pulse := 0.0
var _clock := 0.0
var _ring_scale: Vector3


func install(figure: Node3D, material: StandardMaterial3D) -> void:
	crystal = figure.find_child("VoidCrystal",true,false)
	ring = figure.find_child("RuneRing",true,false)
	_ring_scale = ring.scale
	glow = material
	if DisplayServer.get_name() == "headless": return
	guide = MeshInstance3D.new()
	var line := BoxMesh.new()
	line.size = Vector3(.026,.026,1)
	guide.mesh = line
	var ink := StandardMaterial3D.new()
	ink.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ink.albedo_color = Color("#f66a9e")
	guide.material_override = ink
	guide.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(guide)
	guide.top_level = true
	guide.hide()


func cancel() -> void:
	locked = false
	if guide != null: guide.hide()


func react(core_hit: bool, special: bool) -> void:
	if core_hit: _pulse = .16
	if special and _immunity <= 0.0:
		_stagger = .35
		_immunity = 1.0
		var enemy = get_parent()
		enemy._attack_left = maxf(enemy._attack_left,WARNING)
		cancel()


func step(delta: float) -> void:
	var enemy = get_parent()
	var runner = enemy.runner
	_clock += delta
	_pulse = maxf(0,_pulse-delta)
	_immunity = maxf(0,_immunity-delta)
	enemy.figure.position.y = -enemy.height*.5 + sin(_clock*2)*.12
	enemy.figure.force_update_transform()
	for region in enemy.hit_regions: region.force_update_transform()
	if enemy.global_position.distance_to(runner.global_position) >= REACH:
		if enemy._attack_left < WARNING: enemy._attack_left = WARNING
		cancel()
		return
	if _stagger > 0.0:
		_stagger = maxf(0,_stagger-delta)
		return
	enemy._attack_left -= delta
	var left: float = enemy._attack_left
	var charge := clampf(1.0-left/WARNING,0,1)
	glow.emission_energy_multiplier = 1.0 + charge*2.5 + _pulse*24
	ring.scale = _ring_scale*(1.0-.23*charge+_pulse*.9)
	ring.rotation.z += delta*(.8+charge*2)
	if left > WARNING: return
	if not locked:
		origin = crystal.global_position
		direction = origin.direction_to(runner.global_position + Vector3.UP)
		locked = left <= LOCK+.000001
	var ray := PhysicsRayQueryParameters3D.create(origin,origin+direction*REACH,7,[enemy.get_rid()])
	ray.hit_from_inside = true
	var hit := get_world_3d().direct_space_state.intersect_ray(ray)
	var end: Vector3 = hit.get("position",ray.to)
	if guide != null:
		guide.visible = left > 0.0
		if origin.distance_squared_to(end) > .000001:
			guide.global_transform = Transform3D(Basis.looking_at(direction).scaled_local(Vector3(1.8 if locked else 1.0,1.8 if locked else 1.0,origin.distance_to(end))), (origin+end)*.5)
			guide.material_override.albedo_color = Color("#ffe4a8") if locked else Color("#f66a9e")
	if left > .000001: return
	enemy._attack_left += PERIOD
	cancel()
	if guide != null:
		var flash := Attack.new()
		enemy.get_parent().get_parent().add_child(flash)
		var contacts := [{"point":end}] if hit.get("collider") == runner else []
		flash.setup({"origin":origin,"muzzle":origin,"direction":direction,"end":end,"weapon":"enemy","size":1.0,"route":[],"blasts":[],"contacts":contacts,"wall":not hit.is_empty(),"hit":not contacts.is_empty()},Color("#ff4268"))
	if hit.get("collider") == runner:
		var side := signf(runner.global_position.x-origin.x)
		runner.receive_contact(4.0,(side if side != 0 else 1.0)*3.0,origin,true)
