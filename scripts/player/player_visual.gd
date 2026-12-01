extends Node3D

const Attack := preload("res://scripts/player/attack_visual.gd")
var effects: Node3D
var last_attack := {}
var peak_effects := 0
var launcher_frames := {}
var effect_build_usec := 0
var effect_recycles := 0

const Asset := preload("res://scripts/level/asset_visual.gd")
const Props := preload("res://scripts/visual/prop_meshes.gd")
const ELEMENT_COLORS := {
	"ember": Color(1.0, 0.22, 0.08), "sky": Color(0.15, 0.65, 1.0),
	"abyss": Color(0.55, 0.16, 0.95), "radiance": Color(1.0, 0.85, 0.35)
}
var weapon_id := ""
var weapon_type := ""
var element_color := Color.WHITE
var recoil := 0.0
var hunter_tip: Marker3D
var held_tip: Marker3D
var staff_crystal: Node3D
var held_crystal: Node3D
var staff_cast_at := -10.0
var payload_hand: Node3D
var sword_arm: Node3D
var shield_arm: Node3D
var blade_started_at := -1.0
var blade_interval := .32
# Cut ends of the authored PHILIPP forearms, in viewmodel space.
const SWORD_ELBOW := Vector3(-.04,-.68,.42)
const SHIELD_ELBOW := Vector3(-.37,-.56,.42)
var special_release := false
var hunter_parts: Array[Dictionary] = []
var recoil_side := 0.0
var impact_left := 0.0
var clutch_left := 0.0
var reflection_left := 0.0
var wave_left := 0.0
var wave_kind := ""
var wave_origin := Vector3.ZERO
var foot_marks: Node3D
var foot_material: StandardMaterial3D
var foot_left := 0.0
var clutch_entry_blend := 0.0
var camera_blend := 0.0
var shoulder_side := 1.0
var wave: MeshInstance3D
var wave_material: StandardMaterial3D
var flash: MeshInstance3D
var glow: StandardMaterial3D
@onready var camera: Camera3D = $Camera3D
@onready var weapon: Node3D = $Camera3D/Weapon
@onready var body: Node3D = $BodyPivot
@onready var model := $BodyPivot/Model


func configure(profile: Dictionary) -> void:
	model.configure(profile)
	weapon_id = profile.weapon_id
	weapon_type = profile.weapon
	if weapon_type == "launcher" and launcher_frames.is_empty() and DisplayServer.get_name() != "headless":
		launcher_frames = Attack.bake_launcher_frames()
	if DisplayServer.get_name() != "headless":
		if RenderingServer.frame_pre_draw.is_connected(_protect_shield_view): RenderingServer.frame_pre_draw.disconnect(_protect_shield_view)
		if model.back_ring != null: RenderingServer.frame_pre_draw.connect(_protect_shield_view)
	element_color = ELEMENT_COLORS[profile.element]
	hunter_parts.clear()
	hunter_tip = null
	held_tip = null
	staff_crystal = null
	held_crystal = null
	payload_hand = null
	staff_cast_at = -10.0
	special_release = false
	sword_arm = null
	shield_arm = null
	blade_started_at = -1.0
	for child in weapon.get_children():
		child.free()
	recoil = 0.0
	impact_left = 0.0
	clutch_left = 0.0
	reflection_left = 0.0
	wave_left = 0.0
	camera_blend = 0.0
	clutch_entry_blend = 0.0
	foot_left = 0.0
	if foot_marks != null: foot_marks.hide()
	if wave != null:
		wave.hide()
	glow = Props.material("AttackEnergy", element_color, 0.2, 2.0)
	if weapon_type == "blade":
		sword_arm = Node3D.new()
		sword_arm.name = "SwordArm"
		weapon.add_child(sword_arm)
		shield_arm = Node3D.new()
		shield_arm.name = "ShieldArm"
		weapon.add_child(shield_arm)
	var hand_mount := sword_arm if sword_arm != null else weapon
	for path in ["res://assets/prop/%s.glb" % weapon_type, "res://assets/char/hands.glb"]:
		var visual := Asset.new()
		visual.asset_path = path
		visual.preserve_origin = true
		visual.animate_character = false
		visual.name = "Hands" if path.contains("hands") else "WeaponModel"
		hand_mount.add_child(visual)
		for mesh in visual.find_children("*", "MeshInstance3D", true, false):
			mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			for surface in mesh.mesh.get_surface_count():
				var m := mesh.get_active_material(surface) as StandardMaterial3D
				if m != null and m.resource_name == "Energy":
					m = m.duplicate()
					m.albedo_color = element_color
					m.emission = element_color
					mesh.set_surface_override_material(surface, m)
	if weapon_type == "staff":
		staff_crystal = weapon.find_child("RuneCrystal",true,false)
		var mount := body.find_child("HeldWeapon",true,false)
		if mount != null: held_crystal = mount.find_child("RuneCrystal",true,false)
	if weapon_type == "launcher":
		payload_hand = body.find_child("Bomb",true,false)
	if shield_arm != null: _bind_shield_arm()
	if weapon_type == "bow":
		hunter_tip = _rail_tip(weapon)
		held_tip = _rail_tip(body.find_child("HeldWeapon",true,false))
		for part_name in ["BoltRail","RecurvedLimb-1","RecurvedLimb1","RightHand","LeftHand"]:
			var part := weapon.find_child(part_name,true,false) as Node3D
			if part != null: hunter_parts.append({"node":part,"rest":part.transform})
	var outline := [Vector2(0,.24),Vector2(.045,.05),Vector2(.2,0),Vector2(.045,-.05),Vector2(0,-.24),Vector2(-.045,-.05),Vector2(-.2,0),Vector2(-.045,.05)]
	if weapon_type == "blade":
		outline = [Vector2(-.5,-.2),Vector2(-.15,.3),Vector2(.45,.52),Vector2(.15,.25),Vector2(-.25,-.12)]
	flash = Props.part(weapon,"SlashTrail" if weapon_type == "blade" else "MuzzleFlash",Props.plate(outline,.008),glow,Vector3(0,.07,-.65))
	if sword_arm != null:
		flash.reparent(sword_arm, false)
		flash.position = Vector3(0,.48,-.04)
	if staff_crystal != null:
		flash.reparent(staff_crystal,false)
		flash.transform = Transform3D.IDENTITY
	if hunter_tip != null:
		flash.reparent(hunter_tip, false)
		flash.transform = Transform3D.IDENTITY
	flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flash.visible = false


func _bind_shield_arm() -> void:
	var blade := sword_arm.get_node("WeaponModel")
	var hands := sword_arm.get_node("Hands")
	for part in blade.find_children("Shield*", "MeshInstance3D", true, false):
		part.reparent(shield_arm)
	for part_name in ["LeftHand", "Gauntlet1"]:
		var part := hands.find_child(part_name, true, false)
		if part != null: part.reparent(shield_arm)


func _animate_knight(elapsed: float, release_draw: bool) -> void:
	var runner = get_parent()
	# Sample the committed shot on the physics clock, including frames drawn in TPS.
	var duration := .32 if special_release else blade_interval
	var phase := clampf((elapsed - blade_started_at) / duration, 0.0, 1.0)
	var sweep := 0.0
	var reach := 0.0
	var brace := 0.0
	if special_release:
		brace = 1.0 - smoothstep(.30, 1.0, phase)
	else:
		var side := 1.0 if runner.shots % 2 == 1 else -1.0
		sweep = side * (2.0 * smoothstep(.15,.45,phase) - 1.0) * (1.0-smoothstep(.45,.85,phase))
		reach = sin(PI * smoothstep(0.0,.72,phase))
	if runner.special_prepare_left > 0.0:
		brace = smoothstep(0.0, 1.0, 1.0-runner.special_prepare_left/.10)
	if release_draw: brace = 1.0
	var stride := sin(elapsed * 10.0)
	weapon.position += Vector3(-.50,-.01,-.04)
	var sword_turn := Vector3(.24*reach+.22*brace+.045*stride, -.30*sweep+.06*brace, .90*sweep-.34*brace)
	var sword_shift := Vector3(-.23*sweep-.04*reach+.05*brace, .20*absf(sweep)+.035*reach+.13*brace+.02*stride, -.12*absf(sweep)-.045*reach+.01*brace)
	sword_arm.transform = _forearm_pose(SWORD_ELBOW, sword_turn, sword_shift)
	var shield_turn := Vector3(.30*brace, -.24*brace, -.09*sweep+.20*brace)
	var shield_shift := Vector3(-1.38+.045*sweep+.36*brace, .18*brace-.022*stride, -.05*brace)
	shield_arm.transform = _forearm_pose(SHIELD_ELBOW, shield_turn, shield_shift)
	model.set_knight_action(sweep, reach, brace)


func _forearm_pose(elbow: Vector3, turn: Vector3, shift: Vector3) -> Transform3D:
	var rotation_basis := Basis.from_euler(turn)
	return Transform3D(rotation_basis, elbow + shift - rotation_basis * elbow)


# Bind to the foremost end of the mesh in weapon space, including imported node transforms.
func _rail_tip(model: Node3D) -> Marker3D:
	if model == null: return null
	var part := model.find_child("BoltRail",true,false)
	var tip := Marker3D.new()
	var rail := part as MeshInstance3D
	if part != null and rail == null:
		var meshes := part.find_children("*","MeshInstance3D",true,false)
		if not meshes.is_empty(): rail = meshes[0]
	if rail == null:
		# An incomplete skin can still fire from the original authored rail endpoint.
		model.add_child(tip)
		tip.position = Vector3(0,.14,-.71)
		return tip
	var relative := model.global_transform.affine_inverse() * rail.global_transform
	var bounds: AABB = relative * rail.get_aabb()
	rail.add_child(tip)
	var front := bounds.get_center()
	front.z = bounds.position.z
	tip.position = relative.affine_inverse() * front
	return tip


func staff_muzzle() -> Vector3:
	var tip := held_crystal if body.visible and held_crystal != null else staff_crystal
	return tip.global_position if tip != null else weapon.to_global(Vector3(0,.54,0))


func launcher_muzzle() -> Vector3:
	if body.visible and payload_hand != null: return payload_hand.global_position
	return flash.global_position


func bow_muzzle() -> Vector3:
	var tip := held_tip if body.visible and held_tip != null else hunter_tip
	return tip.global_position


func _ring(inner: float, outer: float) -> TorusMesh:
	var mesh := TorusMesh.new()
	mesh.inner_radius = inner
	mesh.outer_radius = outer
	return mesh


func kick(_large: bool = false, lateral_impulse: float = 0.0, special: bool = false) -> void:
	special_release = special
	if weapon_type == "staff": staff_cast_at = get_parent().elapsed
	if sword_arm != null:
		blade_started_at = get_parent().elapsed
		blade_interval = get_parent().attack_interval
	recoil = 1.0
	recoil_side = clampf(lateral_impulse,-5.0,5.0)


func impact(clutch: bool = false) -> void:
	impact_left = 0.25
	if clutch:
		clutch_entry_blend = model.flip_weight
		clutch_left = 0.45
		burst("clutch")


func animate(delta: float, elapsed: float, aim: Vector2, third_left: float, from_x: float, lateral_speed: float, star_left: float = 0.0, size_multiplier: float = 1.0, flip: Dictionary = {}, release_draw: bool = false) -> void:
	recoil *= exp((-8.0 if weapon_type == "launcher" else (-10.0 if special_release else -20.0)) * delta)
	clutch_left = maxf(0.0, clutch_left - delta)
	reflection_left = maxf(0.0, reflection_left - delta)
	wave_left = maxf(0.0, wave_left - delta)
	if wave != null:
		wave.visible = wave_left > 0.0
		var duration := 0.6 if wave_kind == "clutch" else 0.4
		var radius := 7.5 if wave_kind == "titan" else 4.5
		var growth := lerpf(0.2, radius, 1.0 - wave_left / duration)
		wave.scale = Vector3(growth, 0.08, growth)
		wave.global_position = wave_origin
		wave_material.albedo_color.a = wave_left / duration
	impact_left = maxf(0.0, impact_left - delta)
	var blend := 0.0
	var phase := 1.0 - third_left
	if third_left > 0.0:
		blend = lerpf(clutch_entry_blend, 1.0, smoothstep(0.0, 0.16, phase)) * (1.0 - smoothstep(0.8, 1.0, phase))
	if star_left > 0.0:
		blend = maxf(blend, smoothstep(0.0, 0.16, 5.0 - star_left) * smoothstep(0.0, 0.2, star_left))
	var flip_blend := float(flip.get("blend",0.0)) if third_left <= 0.0 else 0.0
	blend = maxf(blend,flip_blend)
	var contact := float(flip.get("contact",0.0)) * flip_blend
	var return_x := from_x * (1.0 - smoothstep(0.0, 0.4, phase)) if third_left > 0.0 else 0.0
	# Follow the visible runner only as the lens opens; the initial FPS ray stays at the recovered centre.
	if camera_blend <= 0.0:
		var entry_x := from_x if third_left > 0.0 else global_position.x
		shoulder_side = -1.0 if entry_x > 1.0 else 1.0
	camera_blend = blend
	var orbit := Basis.IDENTITY.slerp(Basis.from_euler(Vector3(aim.x, aim.y, 0)),flip_blend)
	# Settle the shoulder before the runner lines up a post-rescue shot.
	var pan := return_x * blend * (1.0 - smoothstep(.12,.24,phase))
	camera.position = Vector3(pan, 1.55, 0) + orbit * Vector3(2.4*shoulder_side, 1.05 - .22*contact, 4.3) * blend
	camera.rotation = Vector3(aim.x - .16 * (blend-flip_blend), aim.y, sin(elapsed * 57.0) * impact_left * .018)
	if foot_left > 0.0:
		foot_left = maxf(0,foot_left-delta)
		foot_material.albedo_color.a = smoothstep(0,.20,foot_left)
		foot_marks.visible = foot_left > 0
	camera.fov = 90.0 + maxf(impact_left * 12.0, clutch_left / 0.45 * 14.0)
	body.visible = blend > 0.25
	body.position = Vector3(return_x, sin(phase * PI) * 0.25, 0.0) if third_left > 0.0 else Vector3.ZERO
	body.rotation = Vector3(0.0, sin(phase * PI) * 0.55, -signf(from_x) * sin(phase * PI) * 0.35)
	model.show_trait(get_parent().trait_ready, get_parent().trait_active_left > 0.0)
	model.stow_back_ring(blend,shoulder_side)
	model.flip_weight = flip_blend
	model.flip_tuck = float(flip.get("tuck",0.0))
	if flip_blend > 0.0:
		var correction := Input.get_axis("strafe_left","strafe_right")
		body.rotation = Vector3(-TAU*float(flip.phase),0.0,(correction*.25-clampf(lateral_speed*.035,-.2,.2))*contact)
		body.position = Vector3(0,1.0-.22*contact,0)-body.basis*Vector3(0,1.0,0)
	weapon.visible = not body.visible
	weapon.scale = Vector3.ONE * 0.62
	weapon.position = Vector3(1.05, -0.66 + sin(elapsed * 12.0) * 0.005, -1.0 + recoil * 0.07)
	weapon.rotation = Vector3(recoil * 0.12, 0.0, -lateral_speed * 0.008 + recoil_side * recoil * .025)
	if weapon_type == "rift":
		var winding: float = get_parent().special_prepare_left
		var brace := smoothstep(0.0,1.0,1.0-winding/.15) if winding > 0.0 else 0.0
		if release_draw: brace = 1.0
		var cut := recoil if special_release else 0.0
		weapon.position += Vector3(-.22-.14*brace+.12*cut,-.08-.025*brace-.05*recoil,.10*brace-.11*recoil)
		weapon.rotation += Vector3(.07*recoil,.08*brace-.19*cut,-.25*brace+.46*cut)
	if weapon_type == "staff":
		var release := 1.0-smoothstep(0.0,.28 if special_release else .16,elapsed-staff_cast_at)
		var winding: float = get_parent().special_prepare_left
		var gather := 1.0-clampf(winding/.18,0,1) if winding > 0 else 0.0
		if release_draw: gather = 1.0
		weapon.position = Vector3(.67-.19*gather,-.70+.05*gather, -1.06-.20*release+.16*gather)
		weapon.rotation = Vector3(-.20-.32*release,.04,.21*gather-.11*release)
	if weapon_type == "launcher":
		var winding: float = get_parent().special_prepare_left
		var brace := smoothstep(0.0,1.0,1.0-winding/.15) if winding > 0.0 else 0.0
		if release_draw: brace = 1.0
		weapon.position += Vector3(-.55-.08*brace, .14+.08*brace+.07*recoil, -.08+.30*recoil)
		weapon.rotation += Vector3(.18*brace+.29*recoil, .08, -.13*brace+.09*recoil)
	if sword_arm != null:
		_animate_knight(elapsed, release_draw)
	if weapon_type == "bow":
		var charge := clampf(1.0-get_parent().special_prepare_left/.18,0.0,1.0) if get_parent().special_prepare_left > 0.0 else 0.0
		var release := recoil if special_release else 0.0
		charge = maxf(charge, 1.0 if release_draw else release)
		weapon.rotation += Vector3(.07,.11,0)
		weapon.position += Vector3(-.32*charge, .19*charge+.09*release, .12*charge+.18*release)
		weapon.rotation += Vector3(.16*release, -.09*charge, .17*charge-.21*release)
		for part in hunter_parts:
			var node: Node3D = part.node
			node.transform = part.rest
			if node.name == "BoltRail": node.position.z += recoil*.13 + charge*.18 + release*.12
			elif str(node.name).begins_with("RecurvedLimb"):
				node.rotation.y += (recoil*.18-charge*.34+release*.17)*(-1 if str(node.name).ends_with("-1") else 1)
			elif node.name == "RightHand": node.rotation.x -= recoil*.25+charge*.21+release*.18
			else: node.position.z += recoil*.06+charge*.04
	if flip_blend > 0.0:
		weapon.position += Vector3(-.18,-.26,.19) * model.flip_tuck
		weapon.rotation.z -= .4 * model.flip_tuck
	if flash != null:
		flash.visible = recoil > 0.12 and (sword_arm == null or not special_release)
		flash.scale = Vector3.ONE * (.5 if weapon_type=="staff" else size_multiplier * (.55 if sword_arm != null else 1.0))


func show_attack(result: Dictionary) -> void:
	last_attack = result
	if result.get("flight",false) and result.blasts.is_empty(): return
	if not result.get("sweep",false): show_sweep_frame(result)


func show_sweep_frame(result: Dictionary) -> void:
	if DisplayServer.get_name() == "headless": return
	if not is_instance_valid(effects):
		effects = Node3D.new()
		effects.name = "AttackEffects"
		get_parent().get_parent().add_child(effects)
	var started := Time.get_ticks_usec()
	var effect: Node3D
	for candidate in effects.get_children():
		if not candidate.visible:
			effect = candidate
			break
	if effect == null:
		if effects.get_child_count() < 12:
			effect = Attack.new()
			effect.pooled = true
			effects.add_child(effect)
		else:
			effect = effects.get_child(0)
			for candidate in effects.get_children():
				if candidate.age > effect.age: effect = candidate
			effect_recycles += 1
	var tip: Marker3D = held_tip if body.visible and held_tip != null else hunter_tip
	effect.setup(result, element_color, tip if result.weapon == "bow" else null, launcher_frames)
	var active_count := 0
	for candidate in effects.get_children():
		if candidate.visible: active_count += 1
	peak_effects = maxi(peak_effects, active_count)
	effect_build_usec = maxi(effect_build_usec,Time.get_ticks_usec()-started)



func _screen_box(at: Transform3D, box: AABB) -> Rect2:
	var rect := Rect2()
	for i in 8:
		var p := camera.unproject_position(at * box.get_endpoint(i))
		rect = Rect2(p,Vector2.ZERO) if i == 0 else rect.expand(p)
	return rect


func _protect_shield_view() -> void:
	if not body.is_visible_in_tree() or not camera.is_current(): return
	var ring: Node3D = model.back_ring
	var gear := _screen_box(ring.global_transform,model.ring_bounds).grow(2)
	for face in get_tree().get_nodes_in_group(&"tunnel_shield_faces"):
		if not face.is_visible_in_tree(): continue
		var size: Vector3 = face.fit_size
		var centre: Vector3 = face.to_global(Vector3.UP*size.y*.5)
		if camera.is_position_behind(centre) or centre.distance_squared_to(camera.global_position) > camera.far*camera.far: continue
		# The fitted shield model is rooted at its feet, including when the bearer opens it.
		var box := AABB(Vector3(-size.x*.5,0,-size.z*.5),size)
		if gear.intersects(_screen_box(face.global_transform,box)):
			ring.hide()
			return
	ring.show()


func show_footfall(landing: bool, point: Vector3, normal: Vector3) -> void:
	if DisplayServer.get_name() == "headless": return
	if foot_marks == null:
		foot_marks = Node3D.new()
		add_child(foot_marks)
		foot_marks.top_level = true
		foot_material = Props.material("SoleContact",Color.WHITE,0)
		foot_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		foot_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		var stroke := Props.plate([Vector2(-.055,-.36),Vector2(.015,-.5),Vector2(.075,.35),Vector2(-.02,.46)],.018)
		for side in [-1,1]:
			var mark := Props.part(foot_marks,"Scuff%d"%side,stroke,foot_material,Vector3(.33*side,0,0),Vector3(-PI/2,.27*side,0))
			mark.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	foot_left = .26 if landing else .18
	var right := normal.cross(Vector3.BACK).normalized()
	var pose := Basis(right,normal,right.cross(normal))
	foot_marks.global_transform = Transform3D(pose,point + normal*.045)
	foot_marks.scale *= 1.35 if landing else .8
	foot_material.albedo_color = Color("#ffda87") if landing else Color("#dce6ff")
	foot_marks.show()


func _exit_tree() -> void:
	launcher_frames.clear()
	if RenderingServer.frame_pre_draw.is_connected(_protect_shield_view): RenderingServer.frame_pre_draw.disconnect(_protect_shield_view)
	hunter_parts.clear()
	last_attack = {}
	if is_instance_valid(effects): effects.queue_free()
	effects = null
	wave = null
	wave_material = null
	flash = null
	glow = null


func burst(kind: String) -> void:
	if wave == null:
		wave = MeshInstance3D.new()
		wave.mesh = _ring(0.92, 1.0)
		wave_material = StandardMaterial3D.new()
		wave_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		wave_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		wave.material_override = wave_material
		wave.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(wave)
	wave_kind = kind
	wave_left = 0.6 if kind == "clutch" else 0.4
	wave_origin = global_position + Vector3(0, 0.2, 0)
	wave_material.albedo_color = Color("#ffe19a") if kind == "reflect" else (Color("#ff778f") if kind == "titan" else Color("#71ffe2"))
	wave.visible = true
	if kind == "reflect":
		reflection_left = 0.35
