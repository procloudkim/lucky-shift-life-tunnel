extends Node3D

const VISIBILITY_METRES := 120.0
# Cameras and the sun still see this layer. Local lamps skip light-independent geometry.
const UNLIT_ENEMY_LAYER := 1 << 19

@export_file("*.glb", "*.gltf", "*.tscn", "*.fbx") var asset_path: String
@export var fit_size := Vector3.ZERO
@export var fit_height := 0.0
@export var tint := Color.WHITE
@export var align_top := false
@export var source_roll_degrees := 0.0

@export var animate_character := true
@export var preserve_origin := false
var rig: Skeleton3D
var bones := {}
var animation_time := 0.0
var model: Node3D
var _imported_scene: PackedScene
var using_fallback := false


func _ready() -> void:
	var has_import := ResourceLoader.exists(asset_path)
	using_fallback = not has_import and not FileAccess.file_exists(asset_path)
	if using_fallback:
		model = _fallback_model()
	elif not has_import and asset_path.get_extension() in ["glb", "gltf"]:
		var document := GLTFDocument.new()
		var state := GLTFState.new()
		if document.append_from_file(asset_path, state) != OK:
			push_error("Existing model could not be imported: " + asset_path)
			return
		model = document.generate_scene(state)
	else:
		# The live instance keeps its PackedScene in the resource cache for other visuals.
		_imported_scene = load(asset_path) as PackedScene
		if _imported_scene == null:
			push_error("Could not load model: " + asset_path)
			return
		model = _imported_scene.instantiate()
	model.rotation.z = deg_to_rad(source_roll_degrees)
	add_child(model)
	var bounds := AABB()
	for mesh: MeshInstance3D in model.find_children("*", "MeshInstance3D", true, false):
		for surface in mesh.mesh.get_surface_count():
			var material := mesh.get_active_material(surface) as StandardMaterial3D
			var atlas := ""
			if asset_path.get_file() in ["pillar.glb", "arch.glb", "rail.glb", "lamp.glb", "shard.glb"]:
				atlas = "res://assets/prop/fence_SwampArch.png"
			elif asset_path.ends_with("abyss_rock.glb"):
				atlas = "res://assets/env/woodland_EA_Woodland_Colorsheet.png"
			if tint != Color.WHITE or not atlas.is_empty():
				material = material.duplicate() if material != null else StandardMaterial3D.new()
				if not atlas.is_empty() and ResourceLoader.exists(atlas):
					material.albedo_texture = load(atlas)
				material.albedo_color *= tint
				mesh.set_surface_override_material(surface, material)
		mesh.visibility_range_end = VISIBILITY_METRES
		var relative := global_transform.affine_inverse() * mesh.global_transform
		var box := relative * mesh.get_aabb()
		bounds = box if bounds.size == Vector3.ZERO else bounds.merge(box)
	if bounds.size.y <= 0.0:
		push_error("Model has no renderable bounds: " + asset_path)
		return
	var fit := Vector3.ONE
	if fit_height > 0.0:
		fit = Vector3.ONE * fit_height / bounds.size.y
	else:
		for axis in 3:
			if fit_size[axis] > 0.0 and bounds.size[axis] > 0.0:
				fit[axis] = fit_size[axis] / bounds.size[axis]
	# Scale in parent axes after flattening the pre-rotated slope mesh.
	model.transform = Transform3D(Basis.from_scale(fit), Vector3.ZERO) * model.transform
	var origin := bounds.get_center()
	origin.y = bounds.end.y if align_top else bounds.position.y
	if not preserve_origin:
		model.position -= origin * fit
	if asset_path.contains("/char/") and not using_fallback:
		for child in model.find_children("*", "Skeleton3D", true, false):
			rig = child
			break
		if rig != null:
			for index in rig.get_bone_count():
				bones[rig.get_bone_name(index).get_slice("|", 1)] = index
			for mesh in model.find_children("I_tourist_photo_camera", "MeshInstance3D", true, false):
				mesh.hide()
			pose(0.0)


func pose(time: float) -> void:
	if rig == null:
		return
	var stride := sin(time * 10.0) * 0.55
	for side in ["L", "R"]:
		var sign_side := 1.0 if side == "L" else -1.0
		_set_bone("upper_arm." + side, Vector3(stride * -sign_side, 0, -sign_side * 1.25))
		_set_bone("forearm." + side, Vector3(-0.7, 0, 0))
		_set_bone("thigh." + side, Vector3(stride * sign_side, 0, 0))
		_set_bone("shin." + side, Vector3(maxf(0.0, -stride * sign_side) * 1.2, 0, 0))
	_set_bone("spine", Vector3(0.12, 0, sin(time * 10.0) * 0.035))


func _set_bone(bone: String, turn: Vector3) -> void:
	if bones.has(bone):
		var index: int = bones[bone]
		# Bone pose replaces the rest rotation; compose the authored rig orientation first.
		rig.set_bone_pose_rotation(index, rig.get_bone_rest(index).basis.get_rotation_quaternion() * Quaternion.from_euler(turn))


func _process(delta: float) -> void:
	if rig == null or not animate_character or DisplayServer.get_name() == "headless":
		return
	animation_time += delta
	pose(animation_time)


func _fallback_model() -> Node3D:
	var prop_kind := asset_path.get_file().get_basename()
	if prop_kind.begins_with("armor_"):
		return load("res://scripts/visual/actor_meshes.gd").armor(prop_kind.trim_prefix("armor_"))
	if prop_kind.begins_with("enemy_"):
		return load("res://scripts/visual/actor_meshes.gd").monster(prop_kind.trim_prefix("enemy_"))
	if prop_kind in ["blade", "staff", "bow", "launcher", "rift", "elixir", "chalice", "heart", "anchor"]:
		return preload("res://scripts/visual/prop_meshes.gd").build(prop_kind)
	if prop_kind in ["Shield_2_A","Crystal_1"]:
		var fallback := Node3D.new()
		var props := preload("res://scripts/visual/prop_meshes.gd")
		if prop_kind == "Shield_2_A":
			var face := props.plate([Vector2(-.5,.42),Vector2(0,.52),Vector2(.5,.42),Vector2(.42,-.2),Vector2(0,-.54),Vector2(-.42,-.2)],.12)
			props.part(fallback,"ShieldPlate",face,props.material("Steel",Color("#555c65"),.64),Vector3.ZERO,Vector3(0,PI*.5,0))
		else:
			props.part(fallback,"Crystal",props.lathe([Vector2(0,-.48),Vector2(.33,-.2),Vector2(.27,.26),Vector2(0,.55)],6),props.material("Crystal",Color("#54e8de")))
		return fallback
	if prop_kind == "hands":
		var hands := Node3D.new()
		var props := preload("res://scripts/visual/prop_meshes.gd")
		for side in [-1, 1]:
			props.part(hands, "RightHand" if side > 0 else "LeftHand", props.lathe([Vector2(0,-.2),Vector2(.06,-.2),Vector2(.07,.08),Vector2(0,.1)],8), props.material("Gloves",Color("#493832")), Vector3(0 if side > 0 else -.27,-.16,.08),Vector3(PI/2,0,0))
		return hands
	var result := Node3D.new()
	var visual := MeshInstance3D.new()
	var color := Color(0.28, 0.46, 0.4)
	if asset_path.contains("/char/"):
		var capsule := CapsuleMesh.new()
		capsule.radius = 0.32
		capsule.height = 1.8
		visual.mesh = capsule
		color = Color(0.7, 0.78, 0.8)
	elif asset_path.contains("woodland"):
		var cone := CylinderMesh.new()
		cone.top_radius = 0.0
		cone.bottom_radius = 1.0
		cone.height = 3.0
		visual.mesh = cone
	else:
		var box := BoxMesh.new()
		box.size = Vector3.ONE
		visual.mesh = box
		color = Color(0.3, 0.24, 0.19)
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	visual.mesh.surface_set_material(0, material)
	result.add_child(visual)
	return result


func _exit_tree() -> void:
	_imported_scene = null
	rig = null
	bones.clear()
	model = null
