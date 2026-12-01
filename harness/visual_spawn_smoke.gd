extends RefCounted
const Catalog := preload("res://scripts/core/character_catalog.gd")
const Appearance := preload("res://scripts/player/character_appearance.gd")
const Preview := preload("res://scripts/ui/character_preview.gd")
const Spawns := preload("res://scripts/level/doping_spawn.gd")
const Hazard := preload("res://scripts/level/tunnel_hazard.gd")
var failures:PackedStringArray=[]
func expect(ok:bool,message:String):
	if not ok: failures.append(message)
func run(tree:SceneTree)->PackedStringArray:
	var waves:Array=[]
	for d in range(492,1400,36): waves.append({"kind":"armored","distance":float(d)})
	var plan=Spawns.generate(Spawns.TEST_SEED,1440,waves)
	expect(plan==Spawns.generate(Spawns.TEST_SEED,1440,waves),"Fixed seed must reproduce exact types and coordinates")
	expect(plan!=Spawns.generate(Spawns.TEST_SEED+1,1440,waves),"Run seed must vary layout")
	for seed_value in range(100):
		var sample=Spawns.generate(seed_value,1440,waves)
		var distribution=Spawns.distribution(sample,1440)
		expect(distribution.gap_sd>0 and distribution.edge_ratio>=.7 and distribution.clusters>0,"Non-uniform edge/cluster invariant failed for seed %d"%seed_value)
		for item in sample:
			expect(item.distance>0 and item.distance<1440 and absf(item.x)<.47*Spawns.width_at(item.distance,1440),"Spawn must be on the bridge")
	var w=Spawns.context_weights(480,1440,waves).weights
	expect(w[1]+w[2]>w[0]+w[3],"Armor approach must favor heart/star")
	w=Spawns.context_weights(1200,1440,waves).weights
	expect(w[3]>w[0] and w[3]>w[1],"Narrow tilt must favor anchor")
	w=Spawns.context_weights(100,1440,waves).weights
	expect(w[0]>w[1] and w[0]>w[2],"Swarm approach must favor haste")
	var signatures:Dictionary={}
	var mesh_ids:Dictionary={}
	var material_ids:Dictionary={}
	var expected_feature={"knight":"CrownPoint","mage":"WizardHat","hunter":"Quiver","bomber":"PowderBarrel","wanderer":"DimensionRing"}
	var preview=Preview.new()
	tree.root.add_child(preview)
	for profile in Catalog.generate().values():
		var avatar=Appearance.new()
		tree.root.add_child(avatar)
		avatar.configure(profile)
		preview.show_profile(profile)
		expect(avatar.identity==preview.avatar.identity and avatar.armor_path==preview.avatar.armor_path and avatar.school_weapon_scale==preview.avatar.school_weapon_scale,"Lobby/TPS appearance mismatch")
		expect(avatar.find_child(expected_feature[profile.base],true,false)!=null,"Archetype-specific silhouette missing: "+profile.base)
		expect(avatar.school_weapon_scale==(1.3 if profile.school=="assault" else 1.0),"Assault cosmetic weapon scale must be 1.3")
		expect(avatar.barrier.visible==(profile.school=="guard"),"Guard must expose only its hex barrier")
		var armor_color_found:=false
		for part in avatar.find_children("*","MeshInstance3D",true,false):
			for surface in part.mesh.get_surface_count():
				var material=part.get_active_material(surface)
				if material.resource_name=="PlayerArmor":
					armor_color_found=true
					expect(material.albedo_color.is_equal_approx(Appearance.COLORS[profile.element].darkened(.3)),"Element armor color must reach the actual material")
		expect(armor_color_found,"Colored armor material missing")
		var meshes=avatar.find_children("*","MeshInstance3D",true,false)
		for mesh in meshes:
			mesh_ids[mesh.mesh.get_instance_id()]=true
			for i in mesh.mesh.get_surface_count(): material_ids[mesh.get_active_material(i).get_instance_id()]=true
		if avatar.rig!=null:
			expect(avatar.find_children("*","BoneAttachment3D",true,false).size()>=5,"Gear needs live bone sockets")
		var signature="%s/%s/%s"%[avatar.armor_path,Appearance.COLORS[profile.element].to_html(),avatar.school]
		expect(not signatures.has(signature),"All 60 appearances must differ in silhouette/color/school")
		signatures[signature]=true
		avatar.free()
	for kind in ["swarm","armored","occluder"]:
		var enemy=Hazard.new()
		enemy.kind=kind
		tree.root.add_child(enemy)
		expect("philipp" not in enemy.figure.asset_path and enemy.figure.rig==null,"Enemies must not use PHILIPP or a human rig")
		for mesh in enemy.find_children("*","MeshInstance3D",true,false):
			expect(not mesh_ids.has(mesh.mesh.get_instance_id()),"Enemy/player mesh sharing is forbidden")
			for i in mesh.mesh.get_surface_count(): expect(not material_ids.has(mesh.get_active_material(i).get_instance_id()),"Enemy/player materials must be disjoint")
		enemy.free()
	preview.free()
	var directory="user://visual-08-seeds-%d"%OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	var session=load("res://scripts/core/economy_service.gd").new(directory.path_join("seed.json"))
	var course=load("res://scenes/main.tscn").instantiate()
	course.auto_start=false
	tree.root.add_child(course)
	expect(session.begin_draft()==OK,"Seed fixture draft must start")
	var draw_state:int=session.rng.state
	expect(course.start_run(session)==OK and session.rng.state==draw_state,"Spawns must not consume character lottery RNG")
	_check_swarm_lighting(course)
	var first_plan=course.spawn_plan.duplicate(true)
	var first_seed:int=course.run_seed
	expect(course.reset_run() == OK and session.drafting, "Abandoning the first run must reopen its draft")
	expect(course.start_run(session) == OK, "Retrying the draft must start another run")
	expect(first_seed!=course.run_seed and first_plan!=course.spawn_plan,"New actual run must generate a fresh seed/layout")
	course.free()
	for name in DirAccess.get_files_at(directory):DirAccess.remove_absolute(directory.path_join(name))
	DirAccess.remove_absolute(directory)
	await tree.process_frame
	print("VISUAL-08: 60 unique TPS/lobby appearances, five socketed silhouettes, disjoint monster meshes/materials; 100 seed distributions; fixed seed ",Spawns.distribution(plan,1440))
	return failures


func _check_swarm_lighting(course) -> void:
	var swarm = course.hazards.get_child(0)
	var eye_layers := 0
	var shell_layers := 0
	for mesh: MeshInstance3D in swarm.figure.find_children("*", "MeshInstance3D", true, false):
		if mesh.get_active_material(0) == swarm._glow:
			eye_layers |= mesh.layers
		else:
			shell_layers |= mesh.layers
	expect((course.player.camera.cull_mask & eye_layers) != 0, "The runner must see the swarm eyes")
	var lamps := [course.track.find_children("*", "OmniLight3D", true, false)[0],
		course.pickups.get_child(0).find_children("*", "OmniLight3D", true, false)[0]]
	for lamp: OmniLight3D in lamps:
		expect((lamp.light_cull_mask & eye_layers) == 0, "Unshaded swarm eyes must skip local lamp variants")
		expect((lamp.light_cull_mask & shell_layers) != 0, "Local lamps must keep lighting the swarm body")
