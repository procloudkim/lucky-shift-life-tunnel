extends "res://scripts/player/magic_bolt.gd"

const GRAVITY := Vector3.DOWN * 24.0
var motion := Vector3.ZERO
var air_left := 2.0
var anchor: WeakRef
var owner_ref: WeakRef
var local_point := Vector3.ZERO
var local_normal := Vector3.UP
var normal := Vector3.UP
var on_wall := false
var casing: Node3D
var beacon: MeshInstance3D
var wick: StandardMaterial3D
var clamps: Node3D


func launch(packet: Dictionary, active: float) -> void:
	super.launch(packet,active)
	var sticky: bool = shot.action == "special"
	speed = 24.0 if sticky else 30.0
	motion = Vector3(shot.direction)*speed + (Vector3.UP*5.0 if sticky else Vector3.ZERO)
	blast_radius = (3.5 if sticky else 2.5)*float(shot.size)


func _show_orb(radius: float) -> void:
	casing = Node3D.new()
	add_child(casing)
	var brass := Props.material("ShellBrass",Color("#a8794d"),.65)
	var iron := Props.material("ShellIron",Color("#323438"),.55)
	wick = Props.material("Fuse",Color("#ffae32"),.1,1.7)
	var hull := Props.lathe([Vector2(0,-1.4),Vector2(.67,-1.23),Vector2(.91,-.5),Vector2(.88,.67),Vector2(.44,1.15),Vector2(0,1.22)],8)
	Props.part(casing,"Casing",hull,iron,Vector3.ZERO,Vector3(PI*.5,0,0))
	var collar := TorusMesh.new()
	collar.inner_radius = .71
	collar.outer_radius = 1.0
	collar.rings = 12
	collar.ring_segments = 4
	Props.part(casing,"Band",collar,brass,Vector3(0,0,-.42),Vector3(PI*.5,0,0))
	beacon = Props.part(casing,"FuseCollar",collar,wick,Vector3(0,0,.62),Vector3(PI*.5,0,0))
	var tooth := BoxMesh.new()
	tooth.size = Vector3(.32,.56,.48)
	for i in 3:
		var angle := TAU*i/3.0
		Props.part(casing,"Lug%d"%i,tooth,brass,Vector3(sin(angle),cos(angle),0)*.94,Vector3(0,0,-angle))
	clamps = Node3D.new()
	casing.add_child(clamps)
	clamps.position.z = 1.1
	var backing := Props.part(clamps,"DarkRim",collar,iron,Vector3.ZERO,Vector3(PI*.5,0,0))
	backing.scale = Vector3.ONE*2.45
	var jaw := Props.plate([Vector2(-.28,.32),Vector2(0,-.35),Vector2(.28,.32)],.12)
	for i in 3:
		var angle := TAU*i/3.0
		Props.part(clamps,"Clamp%d"%i,jaw,wick,Vector3(-sin(angle)*2.7,cos(angle)*2.7,.20),Vector3(0,0,angle))
	clamps.hide()
	tail = Props.part(self,"Exhaust",SphereMesh.new(),Props.material("Exhaust",Color("#b98563"),.0,.15),Vector3.ZERO)
	tail.hide()
	casing.scale = Vector3.ONE * radius
	for node in find_children("*","MeshInstance3D",true,false): node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func advance(delta: float) -> Dictionary:
	if anchor != null:
		_follow_surface()
		if beacon != null:
			var pulse := .5 + .5 * cos(TAU * 1.5 * float(get_parent().elapsed))
			beacon.scale = Vector3.ONE*(1.64+.58*pulse)
			wick.emission = Color("#ff8b1b").lerp(Color("#fffbd4"),pulse)
		return {}

	var sticky: bool = shot.action == "special"
	var dt := minf(delta,air_left) if sticky else delta
	var travel := motion*dt
	if sticky:
		travel += GRAVITY*(.5*dt*dt)
		motion += GRAVITY*dt
	travel = travel.limit_length(remaining)
	var contact := sweep(travel)
	if not contact.is_empty():
		if not sticky: return contact
		var surface: Node3D = contact.surface
		anchor = weakref(surface)
		owner_ref = weakref(contact.target)
		local_point = surface.to_local(contact.point)
		normal = contact.normal if not Vector3(contact.normal).is_zero_approx() else -motion.normalized()
		local_normal = (surface.global_basis.transposed()*normal).normalized()
		on_wall = contact.wall
		global_position = contact.point
		if clamps != null:
			clamps.show()
			beacon.position.z = 1.38
			beacon.scale = Vector3.ONE*2.2
			tail.hide()
		_follow_surface()
		get_parent().sfx.play_bomb_cue("latch")
		return {}
	global_position += travel
	shot.end = global_position
	remaining = maxf(0,remaining-travel.length())
	air_left -= dt
	if sticky and air_left <= .000001: remaining = 0
	if casing != null:
		casing.basis = Basis.looking_at(motion.normalized())*Basis.from_scale(Vector3.ONE*shape.radius)
		var length := minf(float(shot.reach)-remaining,.64*sqrt(float(shot.size)))
		tail.basis = Basis.looking_at(motion.normalized())*Basis.from_scale(Vector3(.075,.075,length))
		tail.position = -motion.normalized()*length*.5
		tail.show()
	return {}


func can_detonate() -> bool:
	# A latched round stays armed at its last position even if the surface disappears.
	return anchor != null


func detonation_contact() -> Dictionary:
	_follow_surface()
	return {"point":global_position, "normal":normal, "wall":on_wall}


func _follow_surface() -> void:
	var surface := anchor.get_ref() as Node3D
	var attached_to := owner_ref.get_ref() as Node3D
	if is_instance_valid(surface) and is_instance_valid(attached_to) and not attached_to.is_queued_for_deletion() and (on_wall or float(attached_to.get("hp")) > 0):
		global_position = surface.to_global(local_point)
		normal = (surface.global_basis.inverse().transposed()*local_normal).normalized()
	shot.end = global_position
	if casing != null:
		var up := Vector3.RIGHT if absf(normal.y)>.95 else Vector3.UP
		casing.basis = Basis.looking_at(-normal,up)*Basis.from_scale(Vector3.ONE*shape.radius)
		casing.position = normal*(shape.radius*.5)


func _select_splash_contact(previous: Dictionary, distance: float, _falloff: float, surface: Node3D, incoming: Vector3) -> Dictionary:
	var previous_distance := float(previous.get("distance", INF))
	if distance > previous_distance:
		return {}
	var region := "guard" if surface.get_meta("hit_region", "body") == "guard" else "splash"
	var contact := {"region": region, "direction": incoming, "surface": surface}
	if distance == previous_distance:
		if shot.action != "special" or region != "guard" or not surface.has_meta("shield_part_index"):
			return {}
		# Only an actual front block can displace the incumbent on an exact tie.
		get_parent()._region_scale(surface.get_meta("hit_owner"), contact, shot.size > 1.0)
		if contact.region != "guard":
			return {}
		if previous.region == "guard" and int(surface.get_meta("shield_part_index")) >= int(previous.surface.get_meta("shield_part_index", -1)):
			return {}
	return contact


func explode(actor, impact: Dictionary) -> void:
	super.explode(actor,impact)
	actor.sfx.play_bomb_cue("blast")
