extends StaticBody3D

signal destroyed(kind: String, player_kill: bool)
const Asset := preload("res://scripts/level/asset_visual.gd")
const Laser := preload("res://scripts/level/occluder_laser.gd")
const Player := preload("res://scripts/player/player.gd")
@export_enum("swarm", "armored", "occluder") var kind := "swarm"
var element := "ember"
var runner: Player
var tunnel
var hp := 0.0
var max_hp := 0.0
var dead := false
var height := 1.2
var _death_left := 0.18
var _attack_left := 1.5
var figure: Node3D
var _motion_clock := 0.0
var _glow: StandardMaterial3D
var _hit_left := 0.0
var _hit_direction := Vector3.ZERO
var neck: Node3D
var _neck_rest := Transform3D.IDENTITY
var _neck_axis := Vector3.RIGHT
var _neck_time := 0.0
var laser: Laser
var guard: Node3D
var swarm_state := "PURSUE"
var swarm_left := 0.0
var _stagger_guard := 0.0
var _lunge_direction := Vector3.ZERO
var hit_regions: Array[Area3D] = []


func _ready() -> void:
	collision_layer = 2
	collision_mask = 0
	set_meta("role", kind)
	set_meta("element", element)
	var size := Vector3(0.75, 1.25, 0.75)
	max_hp = 35.0
	set_meta("contact_damage", 8.0)
	set_meta("contact_impulse", 3.0)
	if kind == "armored":
		size = Vector3(3.4, 3.4, 1.0)
		max_hp = 180.0
		set_meta("contact_damage", 22.0)
		set_meta("contact_impulse", 10.0)
	elif kind == "occluder":
		size = Vector3(2.2, 3.6, 1.2)
		max_hp = 35.0
		set_meta("contact_damage", 12.0)
		set_meta("contact_impulse", 5.0)
	height = size.y
	hp = max_hp
	var shape := BoxShape3D.new()
	shape.size = size
	var collider := CollisionShape3D.new()
	collider.shape = shape
	add_child(collider)
	figure = Asset.new()
	figure.asset_path = "res://assets/char/enemy_%s.glb" % kind
	figure.fit_height = height / 1.45 if kind == "armored" else height
	figure.scale = Vector3.ONE * 1.45 if kind == "armored" else (Vector3(.85,.8,.9) if kind == "swarm" else Vector3.ONE)
	figure.position.y = -height * .5
	add_child(figure)
	_glow = null
	for mesh in figure.find_children("*","MeshInstance3D",true,false):
		for index in mesh.mesh.get_surface_count():
			var material:Material=mesh.get_active_material(index)
			if material!=null and material.resource_name=="EnemyCore":
				if _glow==null: _glow=material.duplicate()
				if kind == "swarm" and mesh.mesh.get_surface_count() == 1 and _glow.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED:
					mesh.layers = Asset.UNLIT_ENEMY_LAYER
				if mesh.material_override!=null: mesh.material_override=_glow
				else: mesh.set_surface_override_material(index,_glow)

	if _glow==null: _glow=StandardMaterial3D.new()
	if kind == "occluder":
		laser = Laser.new()
		add_child(laser)
		laser.install(figure,_glow)
		for mesh in figure.find_children("*","MeshInstance3D",true,false):
			if mesh == laser.ring or laser.ring.is_ancestor_of(mesh): continue
			_bind_region(mesh,"core" if mesh == laser.crystal or laser.crystal.is_ancestor_of(mesh) else "body")
		set_meta("hunter_regions",true)
	if kind == "armored":
		guard = preload("res://scripts/level/shield_guard.gd").new()
		add_child(guard)
		guard.install(self, figure)
	if kind == "swarm":
		for pair in [["BeastSkull","head"],["HunchedCarapace","body"]]:
			var part := figure.find_child(pair[0],true,false)
			var mesh := part as MeshInstance3D
			if mesh == null and part != null:
				mesh = part.find_children("*","MeshInstance3D",true,false).front() as MeshInstance3D
			assert(mesh != null,"Swarm attack regions must match authored skull/carapace")
			_bind_region(mesh,pair[1])
		var skull := figure.find_child("BeastSkull",true,false) as Node3D
		var rig := skull.get_parent() as Node3D
		neck = Node3D.new()
		neck.name = "Neck"
		rig.add_child(neck)
		neck.position = skull.position + Vector3(0,-.06,-.12)
		_neck_rest = neck.transform
		for part in rig.get_children():
			# Anonymous duplicate horns and eyes in the fallback sit forward of every dorsal spike.
			if part == skull or (part is MeshInstance3D and part.position.y > .5 and part.position.z > .25):
				part.reparent(neck,true)
		set_meta("hunter_regions",true)




func _bind_region(mesh: MeshInstance3D, region: String) -> void:
	var area := Area3D.new()
	area.name = "HitRegion_"+region
	area.collision_layer = 8
	area.collision_mask = 0
	area.monitoring = false
	area.set_meta("hit_owner",self)
	area.set_meta("hit_region",region)
	var region_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = mesh.get_aabb().size.max(Vector3.ONE*.001)
	region_shape.shape = box
	region_shape.position = mesh.get_aabb().get_center()
	area.add_child(region_shape)
	mesh.add_child(area)
	hit_regions.append(area)

func _process(delta: float) -> void:
	if dead or kind != "armored" or DisplayServer.get_name() == "headless":
		return
	_motion_clock += delta
	_hit_left = maxf(0.0,_hit_left-delta)
	figure.position.x = sin(_hit_left*100)*_hit_left*.4
	_glow.emission_energy_multiplier = 1.0+_hit_left*24
	figure.position.y = -height*.5 + absf(sin(_motion_clock*9))*.045
	figure.rotation.y = sin(_motion_clock*4.5)*.06


func _shatter_visual() -> void:
	if DisplayServer.get_name() == "headless" or tunnel == null:
		return
	var cloud := Node3D.new()
	tunnel.scenery.add_child(cloud)
	cloud.global_position = global_position
	var tween := cloud.create_tween().set_parallel(true)
	if guard != null: guard.break_plate(cloud, tween)
	for index in 7:
		var piece := Node3D.new()
		piece.add_child(tunnel.shard_models[kind == "swarm"].duplicate(0))
		cloud.add_child(piece)
		var angle: float = index * TAU / 7
		var destination := Vector3(cos(angle)*2, .5 + sin(index*2.3), sin(angle)*2)
		tween.tween_property(piece,"position",destination,.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_OUT)
		tween.tween_property(piece,"rotation",Vector3(index,angle,index*2),.45)
		tween.tween_property(piece,"scale",Vector3.ONE*.05,.45)
	tween.chain().tween_callback(cloud.queue_free)



func receive_hit(amount: float, attack: String, contact: Dictionary = {}) -> Dictionary:
	if dead or not is_finite(amount) or amount < 0.0:
		return {"hp_lost": 0.0, "shattered": false}
	var previous_hp := hp
	hp = maxf(0.0, hp - amount)
	var hp_lost := previous_hp - hp
	_hit_left = .1
	_hit_direction = global_basis.inverse()*contact.get("direction",Vector3.ZERO)
	if neck != null and contact.get("region") == "head" and not _hit_direction.is_zero_approx():
		var local := (neck.get_parent_node_3d().global_basis.inverse()*Vector3(contact.direction)).normalized()
		_neck_axis = Vector3.UP.cross(local)
		if contact.has("point"):
			var arm := neck.get_parent_node_3d().to_local(contact.point)-neck.position
			_neck_axis.y = clampf(arm.cross(local).y/.2,-.85,.85)
		_neck_axis = _neck_axis.normalized()
		if _neck_axis.is_zero_approx(): _neck_axis = Vector3.RIGHT * signf(local.y)
		_neck_time = .16
		_update_neck(0.0)
	if kind == "swarm" and contact.get("action") == "special" and _stagger_guard <= 0.0:
		swarm_state = "STAGGER"
		swarm_left = .35
		_stagger_guard = 1.0
	if guard != null:
		guard.react(str(contact.get("region","")))
		if contact.get("action") == "special": guard.special_hit(contact.get("shield_seal", false))
	if laser != null: laser.react(contact.get("region") == "core",contact.get("action") == "special")
	var shattered := hp <= 0.0
	if shattered:
		shatter(attack, true)
	return {"hp_lost": hp_lost, "shattered": shattered}


func shatter(_attack: String, player_kill: bool = false) -> void:
	if dead:
		return
	dead = true
	if laser != null: laser.cancel()
	hp = 0.0
	collision_layer = 0
	for region in hit_regions: region.collision_layer = 0
	destroyed.emit(kind, player_kill)
	_shatter_visual()


func accept_contact() -> bool:
	return guard == null or guard.take_push()


func _update_neck(delta: float) -> void:
	_neck_time = maxf(0.0,_neck_time-delta)
	var t := 1.0-_neck_time/.16
	var bend := (1.0-smoothstep(.15,1.0,t)) * lerpf(.42,1.0,smoothstep(0,.15,t))
	neck.basis = Basis(_neck_axis,bend*.62)*_neck_rest.basis
	hit_regions[0].force_update_transform()


func _physics_process(delta: float) -> void:
	if _neck_time > 0.0: _update_neck(delta)
	if dead:
		if laser != null:
			laser.crystal.position.y += delta*2.5
			laser.ring.position.y -= delta*2.0
			laser.ring.rotate_x(delta*7)
		_death_left -= delta
		scale = Vector3.ONE * maxf(0.01, _death_left / 0.18)
		if _death_left <= 0.0:
			queue_free()
		return
	if runner == null or not runner.active or absf(position.z - runner.global_position.z) > 65.0:
		if laser != null and _attack_left <= Laser.WARNING:
			_attack_left = Laser.WARNING
			laser.cancel()
		return
	if guard != null: guard.step(delta, global_position.distance_to(runner.global_position), runner.forward_speed)
	if kind == "swarm":
		_step_swarm(delta)
	if tunnel != null:
		position.x = clampf(position.x, -tunnel.width_at(-position.z) * 0.5 + 0.5, tunnel.width_at(-position.z) * 0.5 - 0.5)
		position.y = tunnel.height_at(position.x) + height * 0.5
		rotation.z = -tunnel.tilt_angle
	# Queries use this physics tick, independent of render notification flushes.
	force_update_transform()
	if laser != null: laser.step(delta)

func _step_swarm(delta: float) -> void:
	_motion_clock += delta
	_hit_left = maxf(0.0,_hit_left-delta)
	_stagger_guard = maxf(0.0,_stagger_guard-delta)
	swarm_left = maxf(0.0,swarm_left-delta)
	var distance := position.distance_to(runner.global_position)
	if swarm_state == "PURSUE":
		if distance < 4.0:
			swarm_state = "PREPARE"
			swarm_left = .30
		elif distance < 24.0:
			position.x = move_toward(position.x,runner.global_position.x,delta*1.4)
			position.z = move_toward(position.z,runner.global_position.z,delta*1.2)
	elif swarm_state == "PREPARE" and swarm_left <= .000001:
		swarm_state = "LUNGE"
		swarm_left = .25
		_lunge_direction = (runner.global_position-position)*Vector3(1,0,1)
		_lunge_direction = _lunge_direction.normalized()
	elif swarm_state == "LUNGE":
		position += _lunge_direction*3.6*delta
		if swarm_left <= .000001:
			swarm_state = "RECOVER"
			swarm_left = .45
	elif swarm_state in ["RECOVER","STAGGER"] and swarm_left <= .000001:
		swarm_state = "PURSUE"
	figure.position = Vector3(0,-height*.5,0) + _hit_direction * sin(_hit_left*PI/.1)*.055
	figure.position.y += absf(sin(_motion_clock*9))*.025
	figure.rotation.x = -.38 if swarm_state == "PREPARE" else (-.05 if swarm_state == "LUNGE" else -.22)
	figure.rotation.x -= sin(_hit_left*PI/.1)*.12
	figure.rotation.z = sin(_hit_left*PI/.1)*.14
	_glow.emission_energy_multiplier = 2.0 if swarm_state == "PREPARE" else 1.0+_hit_left*16
	figure.force_update_transform()
	for region in hit_regions: region.force_update_transform()



func _exit_tree() -> void:
	hit_regions.clear()
	_glow = null
	figure = null
	runner = null
	tunnel = null
