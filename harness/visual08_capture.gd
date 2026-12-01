extends SceneTree
const Course=preload("res://scenes/main.tscn")
const Economy=preload("res://scripts/core/economy_service.gd")
const Hazard=preload("res://scripts/level/tunnel_hazard.gd")
var course
func _initialize(): run.call_deferred()
func frames(count:int):
	for i in count: await process_frame
func shot(name:String):
	await frames(8)
	await RenderingServer.frame_post_draw
	assert(root.get_texture().get_image().save_png("res://build/validation/visual-08/%s.png"%name)==OK)
	print("CAPTURE ",name)
func run():
	if not preload("res://harness/native_input.gd").require_isolated_desktop(self): return
	assert(DisplayServer.get_name()!="headless")
	var save_exists=FileAccess.file_exists("user://chronicle.json")
	var save_hash=FileAccess.get_sha256("user://chronicle.json") if save_exists else ""
	var directory="user://visual-08-%d"%OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	root.size=Vector2i(1280,720)
	root.grab_focus()
	var session=Economy.new(directory.path_join("capture.json"))
	course=Course.instantiate()
	course.auto_start=false
	course.spawn_seed_override=260816
	root.add_child(course)
	var ui=course.get_node("UI")
	ui.open_lobby(session)
	for id in ["knight_ember_assault","mage_sky_guard","hunter_abyss_gale","bomber_radiance_assault","wanderer_abyss_guard"]:
		session.selected=id
		ui.lobby.refresh()
		await shot("lobby_"+id.get_slice("_",0))
	ui.start_selected()
	var p=course.player
	p.set_physics_process(false)
	p.set_process(false)
	course.set_physics_process(false)
	for enemy in course.hazards.get_children(): enemy.free()
	var cluster_distance:float=0.0
	for item in course.spawn_plan:
		if item.cluster:
			cluster_distance=item.distance
			break
	assert(cluster_distance>0.0)
	var distance:float=cluster_distance-8.0
	for i in 3:
		var enemy=Hazard.new()
		enemy.kind=["swarm","armored","occluder"][i]
		enemy.position=Vector3([-1.5,1.5,-1.5][i],0,-distance-[5,12,17][i])
		enemy.tunnel=course
		course.hazards.add_child(enemy)
		enemy.position.y=enemy.height*.5
		enemy.set_physics_process(false)
	for id in ["knight_ember_assault","mage_sky_guard","hunter_abyss_gale","bomber_radiance_assault","wanderer_abyss_guard"]:
		p.start_run(session.profile_for(id))
		p.position=Vector3(0,.03,-distance)
		course._sync_world()
		p.presentation.animate(0,1.0,Vector2.ZERO,.5,0,0)
		ui.hud.refresh()
		for i in 12:
			p.presentation.body.position.x=sin(i*.25)*.15
			p.position.z=-distance-i*.06
			await frames(1)
		await shot("tps_"+id.get_slice("_",0))
	p.presentation.animate(0,1.0,Vector2.ZERO,0,0,0)
	await shot("fps_enemies")
	course.free()
	await frames(12)
	for name in DirAccess.get_files_at(directory):DirAccess.remove_absolute(directory.path_join(name))
	DirAccess.remove_absolute(directory)
	assert(FileAccess.file_exists("user://chronicle.json")==save_exists)
	assert((FileAccess.get_sha256("user://chronicle.json") if save_exists else "")==save_hash)
	print("VISUAL-08 native TPS/lobby captures; isolated save unchanged")
	quit()
