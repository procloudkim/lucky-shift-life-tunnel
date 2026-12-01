extends RefCounted

const ARC := deg_to_rad(110.0)
const START := .15
const END := .45
var shot: Dictionary
var hits := {}
var bonus := 0.0
var age := 0.0
var interval: float
var side: float
var previous_origin: Vector3
var previous_direction: Vector3
var sounded := false

func _init(packet: Dictionary, seconds: float, active_bonus: float) -> void:
	shot = packet
	interval = seconds
	bonus = active_bonus
	side = 1.0 if int(shot.shot) % 2 == 1 else -1.0
	previous_origin = shot.origin
	previous_direction = shot.direction
	shot.sweep = true

func sample(actor, delta: float, origin: Vector3, direction: Vector3) -> Dictionary:
	var before := age
	age += delta
	var part := {"route": [], "contacts": [], "blasts": [], "wall": false}
	var start := maxf(before, interval * START)
	var end := minf(age, interval * END)
	if end > start:
		var p0 := inverse_lerp(interval*START, interval*END, start)
		var p1 := inverse_lerp(interval*START, interval*END, end)
		var steps := maxi(1, ceili((p1-p0)*ARC/.035))
		var first_contact: int = shot.contacts.size()
		var first_blast: int = shot.blasts.size()
		var space: PhysicsDirectSpaceState3D = actor.get_world_3d().direct_space_state
		var query := PhysicsRayQueryParameters3D.new()
		query.collision_mask = 1|2|8
		query.collide_with_areas = true
		query.hit_from_inside = true
		for i in range(steps+1):
			var t := float(i)/steps
			var f := clampf(inverse_lerp(before, age, lerpf(start,end,t)),0,1)
			var pivot := previous_origin.lerp(origin,f)
			var forward := previous_direction.slerp(direction,f).normalized()
			var right := forward.cross(Vector3.UP).normalized()
			var angle := (lerpf(p0,p1,t)-.5)*ARC*side
			var axis := (right + right.cross(forward)*.13).normalized()
			var radial := (forward*cos(angle)+axis*sin(angle)).normalized()
			var tip := pivot+radial*float(shot.reach)
			query.from = pivot
			query.to = tip
			var ignored: Array[RID] = []
			while true:
				query.exclude = ignored
				var hit := space.intersect_ray(query)
				if hit.is_empty(): break
				var obj: CollisionObject3D = hit.collider
				if obj.get_collision_layer_value(1):
					tip = hit.position
					part.end = tip
					shot.wall = true
					part.wall = true
					break
				ignored.append(obj.get_rid())
				var target: Node3D = obj.get_meta("hit_owner",obj)
				if (obj == target and target.has_meta("hunter_regions")) or hits.has(target.get_instance_id()): continue
				if not target.has_method("receive_hit"): continue
				var region: String = obj.get_meta("hit_region","body")
				var contact := {"region":region,"point":hit.position,"normal":hit.normal,"direction":radial,"tangent":side*(axis*cos(angle)-forward*sin(angle))}
				var titan: bool = shot.size > 1.0
				actor._damage(target,1.0,"titan" if titan else "blade",contact)
				if titan and shot.blasts.is_empty():
					actor._blast(hit.position, float(shot.reach)*.5, 1.0,"titan")
			part.route.append(tip)
		if finished() and shot.size > 1 and shot.blasts.is_empty():
			var radius := float(shot.reach)*.5
			var center := origin + direction*minf(radius,origin.distance_to(shot.end))
			actor._blast(center,radius,1.0,"titan")
		part.contacts = shot.contacts.slice(first_contact)
		part.blasts = shot.blasts.slice(first_blast)
		shot.route.append_array(part.route)
	previous_origin = origin
	previous_direction = direction
	return part

func finished() -> bool:
	return age + .000001 >= interval * END
