extends SceneTree
const Props = preload("res://scripts/visual/prop_meshes.gd")
func _initialize(): run.call_deferred()
func save_model(model: Node3D, path: String):
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	assert(doc.append_from_scene(model,state)==OK)
	assert(doc.write_to_filesystem(state,path)==OK)
	model.free()
func run():
	for kind in ["blade","staff","bow","launcher","rift","elixir","chalice","heart","anchor"]:
		save_model(Props.build(kind),"res://assets/prop/%s.glb" % kind)
	var original=load("res://assets/char/philipp.glb").instantiate()
	var skin=original.find_child("tourist_tezt",true,false) as MeshInstance3D
	var rig=original.find_children("*","Skeleton3D",true,false)[0] as Skeleton3D
	for bone in rig.get_bone_count():
		var name: String=rig.get_bone_name(bone)
		if "f_" in name or "thumb." in name:
			rig.set_bone_pose_rotation(bone,rig.get_bone_rest(bone).basis.get_rotation_quaternion()*Quaternion(Vector3.RIGHT,.85))
	var hands=Node3D.new()
	hands.name="PHILIPPHands"
	var arrays=skin.mesh.surface_get_arrays(0)
	var vertices:PackedVector3Array=arrays[Mesh.ARRAY_VERTEX]
	var uv:PackedVector2Array=arrays[Mesh.ARRAY_TEX_UV]
	var indices:PackedInt32Array=arrays[Mesh.ARRAY_INDEX]
	var joints:PackedInt32Array=arrays[Mesh.ARRAY_BONES]
	var weights:PackedFloat32Array=arrays[Mesh.ARRAY_WEIGHTS]
	for side in [-1.0,1.0]:
		var st=SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for face in range(0,indices.size(),3):
			var keep=true
			for offset in 3:
				var point=vertices[indices[face+offset]]
				keep=keep and point.x*side>0.30 and point.y>1.0
			if not keep: continue
			for offset in 3:
				var index=indices[face+offset]
				var v=vertices[index]
				st.set_uv(uv[index])
				var posed:=Vector3.ZERO
				for j in 4:
					var bind:int=joints[index*4+j]
					var bone:int=skin.skin.get_bind_bone(bind)
					if bone<0: bone=rig.find_bone(skin.skin.get_bind_name(bind))
					posed+=(rig.get_bone_global_pose(bone)*skin.skin.get_bind_pose(bind)*v)*weights[index*4+j]
				st.add_vertex(Vector3(posed.z*side+(-.06 if side<0 else -.35),(posed.y-1.32)*1.25-(.20 if side<0 else .08)-maxf(0.0,.65-absf(posed.x))*1.2,.72-absf(posed.x)))

		st.generate_normals()
		var mesh=st.commit()
		Props.part(hands,"RightHand" if side<0 else "LeftHand",mesh,skin.get_active_material(0))
		Props.part(hands,"Gauntlet%d"%int(side),Props.lathe([Vector2(.055,-.04),Vector2(.07,-.03),Vector2(.07,.03),Vector2(.055,.04)],8),Props.material("GauntletBrass",Color("#a48552"),.7),Vector3(-.06 if side<0 else -.35,-.36 if side<0 else -.24,.22),Vector3(PI/2,0,0))
	save_model(hands,"res://assets/char/hands.glb")
	original.free()
	print("VISUAL-07: exported 9 authored detailed props and PHILIPP forearm/hand derivative")
	quit()
