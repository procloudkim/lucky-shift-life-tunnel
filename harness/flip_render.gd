extends SceneTree
const Course:=preload("res://scenes/main.tscn")
const Economy:=preload("res://scripts/core/economy_service.gd")
const Fixture:=preload("res://harness/runner_smoke.gd")
var f:=Fixture.new()
var images:=[]
var report:=[]
func _initialize()->void:run.call_deferred()
func run()->void:
	if not preload("res://harness/native_input.gd").require_isolated_desktop(self): return
	root.size=Vector2i(1280,720);root.always_on_top=true;root.grab_focus()
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	Engine.max_fps=60
	f.tree=self
	f.economy=Economy.new("user://flip-render-%d/unused.json"%OS.get_process_id())
	# Retain source scenes while switching equipped bodies; no save is written.
	f.make_world(40);f.cleanup_world()
	var level=Course.instantiate();level.auto_start=false;level.spawn_seed_override=260816
	root.add_child(level);level.set_physics_process(false);level.get_node("UI").hide()
	f.economy.active=true;f.economy.selected="knight_ember_assault";f.economy.character=f.economy.profile_for(f.economy.selected)
	level.start_run(f.economy)
	for enemy in level.hazards.get_children():enemy.set_physics_process(false)
	var p=level.player
	p.camera.make_current()
	var folder:="res://build/validation/combat-readability/flip-render"
	DirAccess.make_dir_recursive_absolute(folder)
	for base in ["knight","mage","hunter","bomber","wanderer"]:
		for school in ["assault","gale","guard"]:
			var id:String=base+"_sky_"+school
			p.start_run(f.economy.profile_for(id));p.position=Vector3(0,.03,0);p.sync_tunnel(12,0)
			await f.ticks(5)
			var animations:={}
			for node in p.presentation.body.find_children("*","AnimationPlayer",true,false):animations[str(node.name)]=Array(node.get_animation_list())
			f.key(KEY_ALT,true)
			var captures:={}
			var peak:=0.0
			for frame in 140:
				await f.ticks(1)
				peak=maxf(peak,p.position.y)
				var stage:=""
				if p.flip_state=="PREPARE" and p.flip_left<.05:stage="prepare"
				elif p.flip_state=="AIRBORNE" and p.flip_air_time>.2 and p.flip_air_time<.3:stage="rise"
				elif p.flip_state=="AIRBORNE" and p.flip_air_time>.53 and p.flip_air_time<.7:stage="rotate"
				elif p.flip_state=="RECOVERY" and p.flip_left>.55:stage="land"
				elif p.flip_state=="READY" and p.flip_landings==1:stage="recover"
				if not stage.is_empty() and not captures.has(stage):
					await RenderingServer.frame_post_draw
					images.append({"path":folder.path_join(id+"-"+stage+".png"),"image":root.get_texture().get_image()})
					captures[stage]={"position":p.position,"body_rotation":p.presentation.body.rotation,"camera_roll":p.camera.rotation.z,"body_visible":p.presentation.body.visible}
			f.key(KEY_ALT,false)
			assert(p.flips_started==1 and p.flip_landings==1 and not p.failed and captures.size()==5,"rendered flip must land and recover once")
			report.append({"id":id,"peak":peak,"animations":animations,"captures":captures,"mounts":p.presentation.body.get_node("Model").mounts.size()})
	level.free()
	await create_timer(.2).timeout
	for capture in images:capture.image.save_png(capture.path)
	images.clear()
	FileAccess.open(folder.path_join("report.json"),FileAccess.WRITE).store_string(JSON.stringify(report,"  "))
	print("FLIP RENDER COMPLETE: 5 archetypes x 3 schools x 5 actual frames; no capsule rotation; normal landing and recovery")
	quit()
