extends SceneTree
const Fixture := preload("res://harness/runner_smoke.gd")
const Course:=preload("res://scenes/main.tscn")
const Economy:=preload("res://scripts/core/economy_service.gd")
const Hazard:=preload("res://scripts/level/tunnel_hazard.gd")
var course
var cap:=60
var reports:=[]
var captures:=[]
var frames:=[]
var measuring:=false
var last_usec:=0
var capture_only:=false
var perf_only:=false
var folder:="res://build/validation/combat-readability/render"
func _initialize() -> void:run.call_deferred()
func _process(_delta:float)->bool:
	var now:=Time.get_ticks_usec()
	if measuring and last_usec>0:frames.append((now-last_usec)/1000.0)
	last_usec=now
	return false
func wait_frames(count:int)->void:
	for i in count:await process_frame
func target(distance:float,kind:String):
	var enemy:=Hazard.new()
	enemy.kind=kind
	course.hazards.add_child(enemy)
	enemy.position=Vector3(0,enemy.height*.5,-distance)
	enemy.set_physics_process(false)
	return enemy
func run()->void:
	if not preload("res://harness/native_input.gd").require_isolated_desktop(self): return
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--fps="):cap=arg.trim_prefix("--fps=").to_int()
	capture_only="--capture-only" in OS.get_cmdline_user_args()
	perf_only="--perf-only" in OS.get_cmdline_user_args()
	Engine.max_fps=cap
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	root.size=Vector2i(1280,720)
	root.always_on_top=true
	root.grab_focus()
	folder+=("-sequence" if capture_only else "-performance")+"-%d"%cap
	DirAccess.make_dir_recursive_absolute(folder)
	var session:=Economy.new("user://combat-render-%d/unused.json"%OS.get_process_id())
	course=Course.instantiate();course.auto_start=false;course.spawn_seed_override=260816
	root.add_child(course)
	course.get_node("UI").hide()
	course.set_physics_process(false)
	# Render fixture: use real track/assets and real weapon functions; no save/settlement.
	session.selected="knight_ember_assault"
	session.active=true;session.character=session.profile_for(session.selected)
	course.start_run(session)
	var p=course.player
	p.set_physics_process(false)
	p.camera.make_current()
	for child in course.hazards.get_children():child.free()
	p.sfx.unlock()
	await wait_frames(15)
	for base in ["knight","mage","hunter","bomber","wanderer"]:
		for mode in ["base","haste","titan"]:
			p.start_run(session.profile_for(base+"_sky_assault"))
			p.set_physics_process(false)
			if mode=="haste":p.apply_doping("HASTE_ELIXIR")
			if mode=="titan":p.apply_doping("TITAN_HEART")
			course.environment.fog_density=.045 if mode=="titan" else .015
			course.environment.ambient_light_energy=.3 if mode=="titan" else 1.1
			var near:float=minf(2.0,p.profile.range*.6)
			var victim=target(near if mode=="base" else minf(12,p.profile.range*.8),"swarm" if base=="knight" else "armored")
			var second=target(near+3,"occluder") if base=="wanderer" else null
			p.third_person_left=0;p.velocity=Vector3.ZERO
			await wait_frames(3)
			Fixture.fire_and_resolve(p)
			var event:Dictionary=p.presentation.last_attack.duplicate(true)
			var saved_origin:Vector3=event.origin
			for frame in 6:
				if frame==1:
					p.third_person_left=.8
					p.position.x=1.2
				if not perf_only: await RenderingServer.frame_post_draw
				if not perf_only and frame in [0,1,2,4]:captures.append({"path":folder.path_join("%s-%s-%d.png"%[base,mode,frame]),"image":root.get_texture().get_image()})
				await process_frame
			assert(p.presentation.last_attack.origin==saved_origin,"world trace must not move with camera")
			reports.append({"base":base,"mode":mode,"event":event,"peak_effects":p.presentation.peak_effects})
			victim.free()
			if second!=null:second.free()
			p.position.x=0
			await create_timer(.25).timeout
	if not perf_only:
		for scenario in ["empty","wall"]:
			p.start_run(session.profile_for("mage_sky_assault"));p.set_physics_process(false)
			p.aim=Vector2.ZERO;p.third_person_left=0
			var wall:StaticBody3D
			if scenario=="wall":
				wall=StaticBody3D.new();wall.collision_layer=1;course.add_child(wall)
				wall.position=Vector3(0,1.4,-6)
				var collider:=CollisionShape3D.new();var box:=BoxShape3D.new();box.size=Vector3(8,3,.5);collider.shape=box;wall.add_child(collider)
				var mesh:=MeshInstance3D.new();var shape:=BoxMesh.new();shape.size=box.size;mesh.mesh=shape;wall.add_child(mesh)
			await physics_frame
			p.fire_weapon()
			assert(not p.presentation.last_attack.hit and p.presentation.last_attack.wall==(scenario=="wall"),"render miss/wall fixture")
			for frame in 5:
				await RenderingServer.frame_post_draw
				if frame in [0,1,3]:captures.append({"path":folder.path_join(scenario+"-%d.png"%frame),"image":root.get_texture().get_image()})
				await process_frame
			if wall!=null:wall.free()
			await create_timer(.25).timeout
	var sniper=target(12,"occluder")
	sniper.runner=p
	sniper._attack_left=.01
	sniper._physics_process(1.0/60.0)
	for node in course.hazards.get_children():assert(node is Hazard,"enemy trace contaminated hazard enumeration")
	if not perf_only:
		for frame in 5:
			await RenderingServer.frame_post_draw
			if frame in [0,1,3]:captures.append({"path":folder.path_join("enemy-%d.png"%frame),"image":root.get_texture().get_image()})
			await process_frame
	await wait_frames(12)
	sniper.free()
	# Same scene and capped cadence, no screenshot I/O during timing.
	p.start_run(session.profile_for("hunter_sky_assault"));p.set_physics_process(false)
	p.apply_doping("HASTE_ELIXIR")
	p.profile.interval=1.0/60.0 # Synthetic maximum attack-cap stress fixture.
	for enabled in ([] if capture_only else [false,true]):
		var before_skips:int=p.sfx._playback.get_skips()
		if not enabled:p.attack_resolved.disconnect(p.presentation.show_attack)
		else:p.attack_resolved.connect(p.presentation.show_attack)
		frames.clear();measuring=true
		var clock:=0.0
		var start:=Time.get_ticks_usec()
		while Time.get_ticks_usec()-start<3000000:
			while clock<=0:p.fire_weapon();clock+=p.attack_interval
			await process_frame
			clock-=1.0/cap
		measuring=false
		frames.sort()
		reports.append({"effects_enabled":enabled,"skips_added":p.sfx._playback.get_skips()-before_skips,"frame_ms_p50":frames[int(frames.size()*.5)],"frame_ms_p95":frames[int(frames.size()*.95)],"peak_effects":p.presentation.peak_effects,"shots":p.shots,"max_effect_build_usec":p.presentation.effect_build_usec,"pool_size":p.presentation.effects.get_child_count(),"recycles":p.presentation.effect_recycles})
	await create_timer(.5).timeout
	for effect in p.presentation.effects.get_children(): assert(not effect.visible and not effect.is_processing(),"effects expire")
	reports.append({"audio_skips_including_synchronous_image_readback":p.sfx._playback.get_skips(),"voice_drops":p.sfx.voice_drops,"clips":p.sfx.clip_calls})
	course.free();course=null
	await create_timer(.2).timeout
	var frame_count:=captures.size()
	for shot in captures:shot.image.save_png(shot.path)
	captures.clear()
	FileAccess.open(folder.path_join("report.json"),FileAccess.WRITE).store_string(JSON.stringify(reports,"  "))
	print("COMBAT RENDER COMPLETE: %d FPS cap, 5 weapons x 3 modes, %d saved frames; effects expired"%[cap,frame_count])
	quit()
