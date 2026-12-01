extends "res://scripts/level/asset_visual.gd"

const Props := preload("res://scripts/visual/prop_meshes.gd")
const Parts := preload("res://scripts/ui/ui_parts.gd")
const Actors := preload("res://scripts/visual/actor_meshes.gd")
const COLORS := {"ember": Color("#ee4936"), "sky": Color("#b1e6ff"), "abyss": Color("#9036d4"), "radiance": Color("#ffcb55")}
const SLOTS := {"Head":"head", "Chest":"spine", "Back":"spine", "LeftShoulder":"upper_arm.L", "RightShoulder":"upper_arm.R", "LeftHand":"hand.L", "RightHand":"hand.R"}
var flip_weight := 0.0
var flip_tuck := 0.0
var back_ring: Node3D
var ring_bounds := AABB()
var ring_rest := Transform3D.IDENTITY
var blade_sweep := 0.0
var blade_reach := 0.0
var shield_brace := 0.0
var fallback_sword: Node3D
var fallback_shield: Node3D
var identity := ""
var school := ""
var armor_path := ""
var school_weapon_scale := 1.0
var mounts: Array[Node3D] = []
var effects: Node3D
var aura: Node3D
var barrier: Node3D
var ghost_meshes: Array[MeshInstance3D] = []
const TRAIL_INTERVAL := 0.12
const TRAIL_DURATION := 0.30
var afterimages: Array[Dictionary] = []
var next_afterimage := 0
var trail_clock := 0.0
var display_profile: Dictionary = {}
var rarity_rank := 0
var rank_material: StandardMaterial3D
var rank_marks: Node3D

func _init():
	asset_path="res://assets/char/philipp.glb"
	fit_height=1.8

func _ready() -> void:
	super._ready()
	if not display_profile.is_empty(): configure(display_profile)

func configure(profile: Dictionary) -> void:
	back_ring = null
	fallback_sword = null
	fallback_shield = null
	set_knight_action(0.0, 0.0, 0.0)
	display_profile=profile.duplicate(true)
	if model==null: return
	for mount in mounts: mount.free()
	mounts.clear()
	ghost_meshes.clear()
	afterimages.clear()
	next_afterimage = 0
	trail_clock = 0.0
	if is_instance_valid(effects): effects.free()
	identity=profile.id
	school=profile.school
	school_weapon_scale=1.3 if school=="assault" else 1.0
	var color: Color=COLORS[profile.element]
	var undercloth:=Props.material("PlayerUndercloth",color.darkened(.72),.15)
	for mesh in model.find_children("*","MeshInstance3D",true,false): mesh.material_override=undercloth
	var kit=load("res://scripts/level/asset_visual.gd").new()
	armor_path="res://assets/prop/armor_%s.glb"%profile.base
	kit.asset_path=armor_path
	kit.preserve_origin=true
	add_child(kit)
	var armor:=Props.material("PlayerArmor",color.darkened(.3),.75 if profile.base in ["knight","bomber","wanderer"] else .08)
	var trim:=Props.material("PlayerTrim",color.lightened(.4),.8)
	var energy:=Props.material("PlayerAura",color,.2,1.8)
	for mesh in kit.find_children("*","MeshInstance3D",true,false):
		if mesh.material_override!=null:
			mesh.material_override={"Armor":armor,"Trim":trim,"Aura":energy}.get(mesh.material_override.resource_name,mesh.material_override)
		for index in mesh.mesh.get_surface_count():
			var material: Material=mesh.get_active_material(index)
			if material.resource_name=="Armor": mesh.set_surface_override_material(index,armor)
			elif material.resource_name=="Trim": mesh.set_surface_override_material(index,trim)
			elif material.resource_name=="Aura": mesh.set_surface_override_material(index,energy)
	for slot in SLOTS:
		var part=kit.find_child(slot,true,false)
		if part!=null:
			part.get_parent().remove_child(part)
			_mount(part,slot)
			if slot=="Back" and profile.base=="wanderer":
				back_ring = part
				ring_rest = part.transform
				ring_bounds = AABB()
				for mesh: MeshInstance3D in part.find_children("*","MeshInstance3D",true,false):
					var box: AABB = (part.global_transform.affine_inverse()*mesh.global_transform)*mesh.get_aabb()
					ring_bounds = ring_bounds.merge(box) if ring_bounds.has_volume() else box
	kit.free()
	if profile.base!="bomber":
		var held=load("res://scripts/level/asset_visual.gd").new()
		held.asset_path="res://assets/prop/%s.glb"%profile.weapon
		held.preserve_origin=true
		held.name="HeldWeapon"
		_mount(held,"RightHand")
		for mesh in held.find_children("*","MeshInstance3D",true,false):
			if mesh.name.begins_with("Shield"): mesh.hide()
			if mesh.material_override!=null and mesh.material_override.resource_name=="Energy": mesh.material_override=energy
			for index in mesh.mesh.get_surface_count():
				if mesh.get_active_material(index).resource_name=="Energy": mesh.set_surface_override_material(index,energy)
	effects=Node3D.new()
	effects.name="ElementAndSchool"
	add_child(effects)
	rarity_rank = Parts.rarity_rank(profile.rarity)
	rank_marks = Node3D.new()
	rank_marks.name = "RarityInsignia"
	effects.add_child(rank_marks)
	rank_material = Props.material("RaritySilver",Color("#d3e5e8"),.7,.22)
	var head_top := fit_height
	for mount in mounts:
		if mount.name == "SocketHead":
			for mesh: MeshInstance3D in mount.find_children("*","MeshInstance3D",true,false):
				var bounds := (global_transform.affine_inverse()*mesh.global_transform)*mesh.get_aabb()
				head_top = maxf(head_top,bounds.end.y)
	var mark := Props.plate([Vector2(0,.075),Vector2(.035,0),Vector2(0,-.075),Vector2(-.035,0)],.012)
	for index in rarity_rank:
		var x: float = (index-(rarity_rank-1)*.5)*.11
		var mesh := Props.part(rank_marks,"Rank%d"%index,mark,rank_material,Vector3(x,head_top+.18,0))
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	aura=Props.part(effects,"FootAura",Actors.ring(.47,.018),energy,Vector3(0,.05,0))
	for i in 4:
		var angle:float=i*TAU/4
		Props.part(effects,"ElementRune",Props.plate([Vector2(0,.12),Vector2(.055,0),Vector2(0,-.12),Vector2(-.055,0)],.02),energy,Vector3(cos(angle)*.5,.08,sin(angle)*.5),Vector3(PI/2,0,angle))
	barrier=Node3D.new()
	barrier.name="GuardHexBarrier"
	barrier.visible=school=="guard"
	effects.add_child(barrier)
	var shield_mat:=Props.material("PlayerBarrier",Color(color, .45),.0,1.0)
	shield_mat.transparency=BaseMaterial3D.TRANSPARENCY_ALPHA
	for i in 6:
		var angle:float=i*TAU/6
		var a:=Vector2(cos(angle),sin(angle))*.78
		var b:=Vector2(cos(angle+TAU/6),sin(angle+TAU/6))*.78
		var normal:=(b-a).orthogonal().normalized()*.018
		Props.part(barrier,"HexEdge",Props.plate([a+normal,b+normal,b-normal,a-normal],.025),shield_mat,Vector3(0,1.05,.28))
	for mesh in model.find_children("*","MeshInstance3D",true,false):
		if mesh.skin==null and mesh.visible and (back_ring==null or not back_ring.is_ancestor_of(mesh)):
			ghost_meshes.append(mesh)
	if school == "gale" and DisplayServer.get_name() != "headless":
		for i in ceili(TRAIL_DURATION / TRAIL_INTERVAL):
			var ghost := Node3D.new()
			ghost.name = "GaleAfterimage%d" % i
			ghost.top_level = true
			ghost.hide()
			effects.add_child(ghost)
			var ink := Props.material("GaleAfterimage", Color(color, .26), .0, 1.0)
			ink.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			var copies: Array[MeshInstance3D] = []
			for source in ghost_meshes:
				var copy := MeshInstance3D.new()
				copy.mesh = source.mesh
				copy.material_override = ink
				copy.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				ghost.add_child(copy)
				copies.append(copy)
			afterimages.append({"node":ghost, "ink":ink, "copies":copies, "remaining":0.0})

func stow_back_ring(blend: float, shoulder: float) -> void:
	if back_ring == null: return
	var fold := Basis(Vector3.UP, shoulder * .90 * blend).scaled_local(Vector3.ONE * lerpf(1.0,.52,blend))
	var pose_transform := ring_rest * Transform3D(fold,Vector3(0,-.06,0)*blend)
	if not back_ring.transform.is_equal_approx(pose_transform): back_ring.transform = pose_transform


func _mount(part: Node3D, slot: String) -> void:
	var bone:String=SLOTS[slot]
	var attachment:Node3D
	var anchor:=Vector3(0,1.1,0)
	if rig!=null and bones.has(bone):
		var index:int=bones[bone]
		anchor=rig.get_bone_global_pose(index).origin
		attachment=BoneAttachment3D.new()
		attachment.bone_name=rig.get_bone_name(index)
		rig.add_child(attachment)
		attachment.on_skeleton_update()
	else:
		attachment=Node3D.new()
		add_child(attachment)
		anchor={"Head":Vector3(0,1.5,0),"Chest":Vector3(0,1,0),"Back":Vector3(0,1,0),"LeftShoulder":Vector3(.2,1.3,0),"RightShoulder":Vector3(-.2,1.3,0),"LeftHand":Vector3(.3,.9,0),"RightHand":Vector3(-.3,.9,0)}[slot]
	if slot=="Back": anchor.y+=.2
	if slot.ends_with("Hand"): anchor.z+=.15
	attachment.name="Socket"+slot
	attachment.add_child(part)
	var desired:=Transform3D(Basis.IDENTITY,anchor)
	if attachment is BoneAttachment3D:
		part.transform = rig.get_bone_global_pose(bones[bone]).affine_inverse() * desired
	else:
		attachment.position = anchor
		part.transform = Transform3D.IDENTITY
		if display_profile.weapon == "blade":
			if slot == "RightHand": fallback_sword = attachment
			if slot == "LeftHand": fallback_shield = attachment
	if slot.ends_with("Hand"): part.scale*=school_weapon_scale
	mounts.append(attachment)

func _process(delta: float) -> void:
	super._process(delta)
	for slot in afterimages:
		if slot.remaining <= 0.0: continue
		slot.remaining = maxf(0.0, slot.remaining - delta)
		slot.ink.albedo_color.a = .26 * slot.remaining / TRAIL_DURATION
		if slot.remaining == 0.0: slot.node.hide()
	if effects==null or DisplayServer.get_name()=="headless" or not is_visible_in_tree(): return
	# Face each insignia toward this viewport's camera with the same lit metal as the armor.
	var eye := get_viewport().get_camera_3d()
	if eye != null:
		var facing := eye.global_basis.orthonormalized()
		for i in rank_marks.get_child_count():
			var mark := rank_marks.get_child(i) as MeshInstance3D
			if not mark.global_basis.is_equal_approx(facing):
				mark.global_basis = facing
	aura.rotation.y+=delta*.6
	aura.scale=Vector3.ONE*(1.0+sin(animation_time*3)*.04)
	barrier.rotation.y=sin(animation_time)*.1
	if afterimages.is_empty(): return
	trail_clock -= delta
	if trail_clock > 0.0: return
	trail_clock = TRAIL_INTERVAL
	var slot := afterimages[next_afterimage]
	next_afterimage = (next_afterimage + 1) % afterimages.size()
	for i in ghost_meshes.size():
		slot.copies[i].global_transform = ghost_meshes[i].global_transform
	slot.ink.albedo_color.a = .26
	slot.remaining = TRAIL_DURATION
	slot.node.show()

func _exit_tree() -> void:
	afterimages.clear()
	mounts.clear()
	ghost_meshes.clear()
	effects=null
	aura=null
	barrier=null
	display_profile.clear()
	rank_material = null
	rank_marks = null
	super._exit_tree()


func set_knight_action(sweep: float, reach: float, brace: float) -> void:
	blade_sweep = sweep
	blade_reach = reach
	shield_brace = brace
	if fallback_sword != null:
		fallback_sword.rotation = Vector3(-.8*reach+.4*brace, -.7*sweep, 1.1*sweep)
		fallback_sword.position = Vector3(-.3, .9, .15) + Vector3(.34*sweep, .19*reach+.17*brace, .25*reach)
	if fallback_shield != null:
		fallback_shield.rotation = Vector3(-.4*brace, .3*brace, .16*sweep)
		fallback_shield.position = Vector3(.3, .9, .15) + Vector3(-.1*brace, .32*brace, .25*brace)


func _turn_running_bone(bone: String, turn: Vector3) -> void:
	if bones.has(bone):
		var index: int = bones[bone]
		rig.set_bone_pose_rotation(index, rig.get_bone_pose_rotation(index) * Quaternion.from_euler(turn))


func pose(time: float) -> void:
	super.pose(time)
	if rig == null: return
	if display_profile.get("weapon") == "blade":
		_turn_running_bone("upper_arm.R", Vector3(-1.15*blade_reach-.50*shield_brace, .85*blade_sweep, .95*blade_sweep))
		_turn_running_bone("forearm.R", Vector3(.52*blade_reach-.55*shield_brace, .25*blade_sweep, .40*blade_sweep))
		_set_bone("hand.R", Vector3(-.35*blade_reach+.20*shield_brace,.23*blade_sweep,.46*blade_sweep) * (1.0-flip_weight))
		_turn_running_bone("upper_arm.L", Vector3(-1.08*shield_brace, -.24*shield_brace, -.43*shield_brace))
		_turn_running_bone("forearm.L", Vector3(-.47*shield_brace, 0, .20*shield_brace))
	if flip_weight <= 0.0: return
	var turns := {"spine":Vector3(.35*flip_tuck,0,0)}
	for side in ["L","R"]:
		var sign_side := 1.0 if side == "L" else -1.0
		turns["upper_arm."+side] = Vector3(-.3-.48*flip_tuck,0,-sign_side*(.8-.5*flip_tuck))
		turns["forearm."+side] = Vector3(-.55-.95*flip_tuck,0,0)
		turns["thigh."+side] = Vector3(-1.3*flip_tuck + sign_side*.28*(1.0-flip_tuck),0,0)
		turns["shin."+side] = Vector3(1.8*flip_tuck,0,0)
	for bone in turns:
		if bones.has(bone):
			var index:int = bones[bone]
			var desired := rig.get_bone_rest(index).basis.get_rotation_quaternion()*Quaternion.from_euler(turns[bone])
			rig.set_bone_pose_rotation(index,rig.get_bone_pose_rotation(index).slerp(desired,flip_weight))


func show_trait(ready: bool, active: bool) -> void:
	if rank_material == null: return
	rank_material.emission_energy_multiplier = 0.75 if active else (0.45 if ready else 0.22)
