extends ShapeCast3D

const Props := preload("res://scripts/visual/prop_meshes.gd")
var shot: Dictionary
var remaining: float
var speed: float
var blast_radius: float
var active_bonus: float
var tail: MeshInstance3D


func launch(packet: Dictionary, active: float) -> void:
	shot = packet
	active_bonus = active
	var special: bool = shot.action == "special"
	speed = 40.0 if special else 60.0
	remaining = shot.reach
	blast_radius = (2.2 if special else 1.1) * float(shot.size)
	top_level = true
	global_transform = Transform3D(Basis.IDENTITY,shot.origin)
	enabled = false
	collision_mask = 1 | 2 | 8
	collide_with_areas = true
	var sphere := SphereShape3D.new()
	sphere.radius = float(shot.width) * 0.5
	shape = sphere
	if DisplayServer.get_name() != "headless": _show_orb(sphere.radius)


func _show_orb(radius: float) -> void:
	var energy: Material = get_parent().presentation.glow
	var mount := Node3D.new()
	add_child(mount)
	mount.basis = Basis.looking_at(shot.direction)
	var gem := Props.part(mount,"BoltCore",Props.lathe([Vector2(0,-.65),Vector2(.46,0),Vector2(0,.65)],6),energy,Vector3.ZERO)
	gem.scale = Vector3.ONE * radius
	var torus := TorusMesh.new()
	torus.inner_radius = .92
	torus.outer_radius = 1.0
	torus.rings = 20
	torus.ring_segments = 4
	var rim := Props.part(mount,"CastRadius",torus,energy,Vector3.ZERO,Vector3(PI*.37,.18,0))
	rim.scale = Vector3.ONE * radius
	tail = Props.part(mount,"Wake",SphereMesh.new(),energy,Vector3.ZERO)
	for mesh in [rim,gem,tail]: mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tail.hide()


# Check overlaps as well as swept motion. In particular, a bolt can be born touching a wall.
func advance(delta: float) -> Dictionary:
	var travel := minf(remaining, speed * delta)
	var motion := Vector3(shot.direction) * travel
	var contact := sweep(motion)
	if not contact.is_empty(): return contact
	global_position += motion
	remaining = maxf(0.0, remaining-travel)
	if tail != null:
		var length := minf(float(shot.reach)-remaining,minf(.75,shot.width*2.0))
		tail.scale = Vector3(shot.width*.16,shot.width*.16,length)
		tail.position.z = length*.5
		tail.show()
	shot.end = global_position
	return {}


func sweep(motion: Vector3) -> Dictionary:
	for displacement in [Vector3.ZERO, motion]:
		target_position = displacement
		while true:
			force_shapecast_update()
			if not is_colliding(): break
			var best := {}
			for i in get_collision_count():
				var object := get_collider(i) as CollisionObject3D
				if object == null:
					add_exception_rid(get_collider_rid(i))
					continue
				var victim: Node3D = object.get_meta("hit_owner", object)
				var wall := object.get_collision_layer_value(1)
				if not wall and ((object == victim and victim.has_meta("hunter_regions")) or not victim.has_method("receive_hit") or float(victim.get("hp")) <= 0.0):
					add_exception_rid(object.get_rid())
					continue
				# A solid surface wins simultaneous contact with a vulnerable region behind it.
				if best.is_empty() or wall:
					best = {"target":victim, "surface":object, "wall":wall, "region":object.get_meta("hit_region","body"), "point":get_collision_point(i), "normal":get_collision_normal(i)}
			if not best.is_empty():
				global_position += Vector3(displacement)*get_closest_collision_safe_fraction()
				shot.end = best.point
				return best
	return {}


func _select_splash_contact(previous: Dictionary, _distance: float, falloff: float, _surface: Node3D, _incoming: Vector3) -> Dictionary:
	if not previous.is_empty() and falloff <= float(previous.weight):
		return {}
	return {"region": "splash", "direction": shot.direction}


func explode(actor, impact: Dictionary) -> void:
	var center: Vector3 = impact.point
	var sight_origin := center + Vector3(impact.normal)*0.012
	var space := get_world_3d().direct_space_state
	shot.blasts.append({"origin":center,"radius":blast_radius})
	shot.wall = impact.wall
	var sphere := SphereShape3D.new()
	sphere.radius = blast_radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform.origin = center
	query.collision_mask = 2 | 8
	query.collide_with_areas = true
	var candidates := {}
	for hit in space.intersect_shape(query,128):
		var object: Node3D = hit.collider
		var victim: Node3D = object.get_meta("hit_owner", object)
		if not victim.has_method("receive_hit") or (object == victim and victim.has_meta("hunter_regions")): continue
		var collider := object.shape_owner_get_owner(object.shape_find_owner(hit.shape)) as CollisionShape3D
		if collider == null or not collider.shape is BoxShape3D: continue
		var half: Vector3 = collider.shape.size * 0.5
		var point := collider.to_global(collider.to_local(center).clamp(-half,half))
		var distance := center.distance_to(point)
		if distance > blast_radius: continue
		if sight_origin.distance_squared_to(point) > .000001:
			var ray := PhysicsRayQueryParameters3D.create(sight_origin,point,1)
			ray.hit_from_inside = true
			if not space.intersect_ray(ray).is_empty(): continue
		var scale_damage := lerpf(1.0,.35,clampf(inverse_lerp(.30,1.0,distance/blast_radius),0,1))
		var incoming := sight_origin.direction_to(point)
		if incoming.is_zero_approx(): incoming = -Vector3(impact.normal)
		var area := _select_splash_contact(candidates.get(victim, {}), distance, scale_damage, object, incoming)
		if area.is_empty(): continue
		area.point = point
		area.normal = -incoming
		area.distance = distance
		area.falloff = scale_damage
		area.weight = scale_damage
		area.effective = scale_damage * actor._region_scale(victim,area,shot.size > 1.0)
		candidates[victim] = area
	if not impact.wall and is_instance_valid(impact.get("target")):
		var direct := impact.duplicate()
		direct.erase("target")
		direct.erase("wall")
		direct.direction = shot.direction
		var victim: Node3D = impact.target
		var region_scale: float = actor._region_scale(victim,direct,shot.size > 1.0)
		if region_scale >= float(candidates.get(victim,{}).get("effective",0.0)):
			direct.weight = 1.0
			candidates[victim] = direct
	for victim in candidates:
		var contact: Dictionary = candidates[victim]
		var weight := float(contact.weight)
		contact.erase("weight")
		contact.erase("effective")
		contact.erase("surface")
		actor._damage(victim, float(shot.output_scale)*weight, "titan" if shot.size > 1.0 else str(shot.weapon), contact)
