extends Node3D

const Asset := preload("res://scripts/level/asset_visual.gd")
const SHIELD := "res://assets/prop/ce02/ART-d28b2af017ca4749/Weapons/gLTF/Shield_2_A.glb"
const CRYSTAL := "res://assets/prop/ce02/ART-e5b2a061a4614fa9/DUNGEON EXPORT/gLTF/Other/Crystal_1.glb"
const WINDUP := .45
const PUSH := .15
const EXPOSED := .80
const CONTACT_APPROACH := 5.4
var anticipate_first_push := false
var state := "guard"
var left := 0.0
var stagger_lock := 0.0
var plate := Node3D.new()
var core := Node3D.new()
var shield_model: Node3D
var core_model: Node3D
var core_region: Area3D
var pushed := false
var impact_tween: Tween

func install(hazard: Node3D, figure: Node3D) -> void:
	hazard.set_meta("hunter_regions", true)
	for pattern in ["IronGateShield*", "EA_Bld_MetalFence*", "ShieldBackplate*", "SiegeRune*"]:
		for old in figure.find_children(pattern, "Node3D", true, false): old.hide()
	add_child(plate)
	add_child(core)
	core.position = Vector3(0, .15, .64)
	shield_model = _model(plate, SHIELD, Vector3(.32, 2.4, 2.32), PI * .5)
	shield_model.add_to_group(&"tunnel_shield_faces")
	core_model = _model(core, CRYSTAL, Vector3(.82, 1.05, .58), 0)
	var light := StandardMaterial3D.new()
	light.albedo_color = Color("#167e89")
	light.cull_mode = BaseMaterial3D.CULL_DISABLED
	light.emission_enabled = true
	light.emission = Color("#179998")
	light.emission_energy_multiplier = .35
	light.metallic = .25
	for mesh in core_model.find_children("*", "MeshInstance3D", true, false): mesh.material_override = light
	# The plate carries its hit volumes. Only the middle spans its full width.
	_region(hazard, plate, "guard", Vector3.ZERO, Vector3(2.25, 1.42, .29))
	for side in [-1, 1]:
		_region(hazard, plate, "guard", Vector3(0, side * .91, 0), Vector3(1.52, .40, .25))
	core_region = _region(hazard, core, "core", Vector3.ZERO, Vector3(.63, .87, .44))
	_region(hazard, self, "body", Vector3(0, -.60, -.08), Vector3(1.42, 1.9, .71))
	_region(hazard, self, "body", Vector3(0, .99, -.04), Vector3(.85, .78, .65))
	_pose()

func _model(mount: Node3D, path: String, size: Vector3, turn: float) -> Node3D:
	var visual := Asset.new()
	visual.asset_path = path
	visual.fit_size = size
	visual.rotation.y = turn
	visual.position.y = -size.y * .5
	mount.add_child(visual)
	return visual

func _region(hazard, mount: Node3D, kind: String, at: Vector3, size: Vector3) -> Area3D:
	var area := Area3D.new()
	area.collision_layer = 8
	area.collision_mask = 0
	area.monitoring = false
	area.position = at
	area.set_meta("hit_owner", hazard)
	area.set_meta("hit_region", kind)
	area.set_meta("shield_part_index", hazard.hit_regions.size())
	var box := BoxShape3D.new()
	box.size = size
	var collider := CollisionShape3D.new()
	collider.shape = box
	area.add_child(collider)
	mount.add_child(area)
	hazard.hit_regions.append(area)
	return area

func _pose() -> void:
	var opening := state == "open"
	var preparation := 1.0 - left / WINDUP if state == "windup" else 0.0
	plate.position = Vector3(-1.56, -.74, -.30) if opening else Vector3(0, .02 + preparation * .23, .97 + (.17 if state == "push" else -.09 * preparation))
	plate.rotation = Vector3(preparation * -.22, -.66 if opening else 0.0, .61 if opening else 0.0)
	core.visible = opening
	core_region.collision_layer = 8 if opening else 0
	for area in get_parent().hit_regions: area.force_update_transform()

func step(delta: float, distance: float, run_speed := 0.0) -> void:
	stagger_lock = maxf(0, stagger_lock - delta)
	if state == "guard":
		var approach := CONTACT_APPROACH
		if anticipate_first_push:
			# The extra travel time leaves room to read the core and begin a 3m sword sweep.
			approach = clampf(CONTACT_APPROACH + run_speed * (WINDUP + PUSH), CONTACT_APPROACH, 14.0)
		if distance > approach: return
		anticipate_first_push = false
		state = "windup"
		left = WINDUP
	else:
		left = maxf(0, left - delta)
		if left <= .000001:
			match state:
				"windup":
					state = "push"
					left = PUSH
					pushed = false
				"push":
					state = "open"
					left = EXPOSED
				_:
					state = "guard"
	_pose()

func special_hit(seal: bool) -> void:
	if stagger_lock > .000001: return
	stagger_lock = 1.0
	state = "open" if seal else "stagger"
	left = EXPOSED if seal else .35
	_pose()

func react(region: String) -> void:
	if region not in ["guard","core"] or DisplayServer.get_name()=="headless": return
	if impact_tween: impact_tween.kill()
	shield_model.rotation.z = 0.0
	core_model.scale = Vector3.ONE
	impact_tween = create_tween()
	if region=="guard":
		shield_model.rotation.z = -.045
		impact_tween.tween_property(shield_model,"rotation:z",0.0,.12)
	else:
		core_model.scale = Vector3(.90,1.08,.95)
		impact_tween.tween_property(core_model,"scale",Vector3.ONE,.14)


func take_push() -> bool:
	if state != "push" or pushed: return false
	pushed = true
	return true

func break_plate(cloud: Node3D, tween: Tween) -> void:
	shield_model.remove_from_group(&"tunnel_shield_faces")
	shield_model.reparent(cloud, true)
	tween.tween_property(shield_model, "position", shield_model.position + Vector3(-1.3, -.85, .65), .43)
	tween.tween_property(shield_model, "rotation", shield_model.rotation + Vector3(1.5, .5, -1.2), .43)
