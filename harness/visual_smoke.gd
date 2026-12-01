extends RefCounted
const Course = preload("res://scenes/main.tscn")
const Asset = preload("res://scripts/level/asset_visual.gd")
var failures: PackedStringArray=[]
func expect(ok:bool,message:String):
	if not ok: failures.append(message)
func run(tree:SceneTree)->PackedStringArray:
	var manifest=JSON.parse_string(FileAccess.get_file_as_string("res://assets/MANIFEST.json"))
	var bound:=0
	for entry in manifest.assets:
		if not entry.path.ends_with(".glb"): continue
		var asset=Asset.new()
		asset.asset_path="res://"+entry.path
		tree.root.add_child(asset)
		# Cached meshes outlive this fixture; keep override RIDs alive until its instances detach.
		var held_materials:Array[Material]=[]
		var meshes=asset.find_children("*","MeshInstance3D",true,false)
		expect(not meshes.is_empty(),"Asset needs renderable geometry: "+entry.path)
		if FileAccess.file_exists(asset.asset_path) or ResourceLoader.exists(asset.asset_path):
			expect(not asset.using_fallback,"Existing asset must never fall back: "+entry.path)
			for mesh in meshes:
				expect(mesh.mesh is ArrayMesh,"Existing asset must use imported geometry: "+entry.path)
				for i in mesh.mesh.get_surface_count():
					expect(mesh.get_active_material(i)!=null,"Imported surfaces need actual materials")
					held_materials.append(mesh.get_active_material(i))
			bound+=1
		if asset.rig!=null:
			asset.pose(.35)
			var rig=asset.rig
			var arm:int=asset.bones["upper_arm.L"]
			expect(rig.get_bone_pose_rotation(arm).angle_to(rig.get_bone_rest(arm).basis.get_rotation_quaternion())>.8,"PHILIPP must leave T-pose")
			var head:Vector3=rig.get_bone_global_pose(asset.bones["head"]).origin
			var foot:Vector3=rig.get_bone_global_pose(asset.bones["foot.L"]).origin
			expect(head.y-foot.y>1.0,"Rest-composed gait must preserve full body height")
		asset.free()
		held_materials.clear()
	var deck_path := "res://assets/prop/deck.glb"
	var course=Course.instantiate()
	course.auto_start=false
	tree.root.add_child(course)
	if ResourceLoader.exists(deck_path):
		expect(ResourceLoader.has_cached(deck_path), "The live bridge must retain its shared deck scene")
	expect(course.environment.sky.sky_material is ProceduralSkyMaterial and course.environment.fog_sky_affect<.2,"Sky gradient must survive foreground fog")
	expect(course.find_children("*","OmniLight3D",true,false).size()>100,"Architecture needs local lamp and pickup lighting")
	expect(course.scenery.find_children("*","CollisionObject3D",true,false).is_empty(),"Scenery must not change physics")
	for enemy in course.hazards.get_children():
		for mesh in enemy.find_children("*","MeshInstance3D",true,false):
			expect(not mesh.mesh is SphereMesh,"No enemy sphere dummy")
	course.free()
	await tree.process_frame
	print("VISUAL-07 binding: %d actual GLBs; imported materials, posed rig, skyline, lamps, no enemy spheres or scenery collisions"%bound)
	return failures
