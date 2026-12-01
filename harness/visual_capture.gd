extends SceneTree
const Course = preload("res://scenes/main.tscn")
const Economy = preload("res://scripts/core/economy_service.gd")
const Pickup = preload("res://scripts/items/doping_pickup.gd")
var course
var directory: String
func _initialize(): run.call_deferred()
func frames(count: int):
	for i in count: await process_frame
func capture(name: String):
	await frames(4)
	await RenderingServer.frame_post_draw
	var code=root.get_texture().get_image().save_png("res://build/validation/visual-07/%s.png" % name)
	assert(code==OK)
	print("CAPTURE ",name," ",root.size)
func run():
	if not preload("res://harness/native_input.gd").require_isolated_desktop(self): return
	assert(DisplayServer.get_name()!="headless")
	var actual_exists=FileAccess.file_exists("user://chronicle.json")
	var actual_hash=FileAccess.get_sha256("user://chronicle.json") if actual_exists else ""
	root.size=Vector2i(1280,720)
	root.grab_focus()
	directory="user://visual-07-%d"%OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	course=Course.instantiate()
	course.auto_start=false
	course.spawn_seed_override=260816
	root.add_child(course)
	var session=Economy.new(directory.path_join("capture.json"))
	session.begin_draft()
	session.selected="knight_ember_assault"
	var ui=course.get_node("UI")
	ui.open_lobby(session)
	ui.start_selected()
	var p=course.player
	p.set_physics_process(false)
	p.set_process(false)
	course.set_physics_process(false)
	for enemy in course.hazards.get_children(): enemy.set_physics_process(false)
	await frames(12)
	for base in ["knight","mage","hunter","bomber","wanderer"]:
		p.start_run(session.profile_for(base+"_ember_assault"))
		p.position=Vector3(0,.03,-49)
		course._sync_world()
		p.presentation.animate(0,0,Vector2.ZERO,0,0,0)
		ui.hud.refresh()
		await capture(base)
		p.presentation.kick()
		p.presentation.animate(0,0,Vector2.ZERO,0,0,0)
		await capture(base+"_attack")
	p.position=Vector3(0,.03,-590)
	course._sync_world()
	p.presentation.animate(0,0,Vector2.ZERO,0,0,0)
	ui.hud.refresh()
	await capture("armored")
	for distance in [1150.0,1432.0]:
		p.position=Vector3(0,.03,-distance)
		course._sync_world()
		ui.hud.refresh()
		await capture("section3" if distance<1400 else "goal")
	p.start_run(session.profile_for("knight_ember_assault"))
	p.position=Vector3(0,.03,-49)
	course._sync_world()
	p.presentation.animate(0,1.5,Vector2.ZERO,.5,0,0)
	ui.hud.refresh()
	await capture("third_person")
	p.position.x=p.bridge_width*.5-.05
	assert(p.try_shift())
	p.presentation.animate(.2,1.5,Vector2.ZERO,.8,p.bridge_width*.5-.05,0)
	await capture("clutch")
	p.presentation.animate(0,0,Vector2.ZERO,0,0,0)
	for i in 4:
		var pickup=Pickup.new()
		pickup.kind=p.DOPING_SECONDS.keys()[i]
		pickup.position=Vector3((i-1.5)*1.2,1.0,-52.2)
		course.pickups.add_child(pickup)
	await capture("pickups")
	var enemy=course.hazards.get_child(0)
	p.position=Vector3(0,.03,enemy.position.z+3)
	course._sync_world()
	await capture("enemy_pose")
	enemy.set_physics_process(true)
	enemy.shatter("visual-capture")
	await frames(3)
	await capture("shatter")
	p.start_run(session.profile_for("knight_ember_assault"))
	p.position=Vector3(0,.03,-49)
	p.set_physics_process(true)
	p.set_process(true)
	course.set_physics_process(true)
	for hazard in course.hazards.get_children(): hazard.set_physics_process(true)
	await create_timer(2.0).timeout
	await capture("live_run")
	course.free()
	course=null
	await frames(10)
	for name in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(name))
	DirAccess.remove_absolute(directory)
	assert(FileAccess.file_exists("user://chronicle.json")==actual_exists)
	assert((FileAccess.get_sha256("user://chronicle.json") if actual_exists else "")==actual_hash)
	print("VISUAL-07 native viewport captures PASS; isolated save unchanged")
	quit()
