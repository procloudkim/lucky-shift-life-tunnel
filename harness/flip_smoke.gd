extends RefCounted
const Fixture:=preload("res://harness/runner_smoke.gd")
const Economy:=preload("res://scripts/core/economy_service.gd")
var f:=Fixture.new()
var failures:PackedStringArray=[]
var records:=[]
var completed := false
var p
var steps: Array[bool] = []
func check(ok:bool,label:String)->void:
	if not ok:failures.append("FLIP: "+label)
func fresh(width:float=40.0,angle:float=0.0)->void:
	f.make_world(width)
	var floor_body=f.world.get_child(0)
	floor_body.rotation.z=-angle
	floor_body.position.y=-.5/cos(angle)
	p=f.spawn(f.economy.profile_for("knight_ember_assault"),width)
	p.sync_tunnel(width,angle)
	steps.clear()
	p.flip_footfall.connect(func(landing: bool, _point: Vector3, _normal: Vector3): steps.append(landing))
	await f.ticks(5)
	check(p.is_on_floor(),"fixture must settle on the bridge before Alt")
func run(tree:SceneTree)->PackedStringArray:
	completed = false
	f.tree=tree
	f.economy=Economy.new("user://flip-audit-%d/unused.json"%OS.get_process_id())
	check(InputMap.action_has_event("flip",alt_event()),"physical Alt mapping")
	for height in [1.25,3.4,5.5]:
		await fresh()
		var lead:float=p.forward_speed*(p.flip_prepare_seconds+p.flip_flight_seconds*.5)
		var enemy=f.target(Vector3(0,height*.5,-lead))
		enemy.get_child(0).shape.size=Vector3(12,height,.6)
		await f.ticks(2)
		var start_z:float=p.position.z
		# Lead is measured from the actual launch fixture, not the origin before settling.
		enemy.position.z=start_z-lead
		await f.ticks(1)
		f.mouse(MOUSE_BUTTON_LEFT,true)
		f.key(KEY_ALT,true)
		await f.ticks(1)
		check(p.flip_state=="PREPARE" and p.shots==0,"Alt edge suppresses shot immediately")
		var max_height:=0.0
		var crossings:=[]
		var airborne_shots:=0
		var contacts:=[]
		var cooldown_at_launch:float=p.flip_cooldown
		for tick in 100:
			if tick==15:
				f.key(KEY_ALT,true) # Held/repeated key cannot start another flip.
				check(not p.try_shift(),"normal dash must not overlap centre-air flip")
			if p.flip_state in ["PREPARE","AIRBORNE"]:airborne_shots=p.shots
			await f.ticks(1)
			max_height=maxf(max_height,p.position.y)
			if not p.flip_contact.is_empty() and p.flip_contact not in contacts:contacts.append(p.flip_contact)
			if absf(p.position.z-enemy.position.z)<.6:crossings.append(p.position.y)
			if p.flip_landings>0:break
		f.key(KEY_ALT,false)
		check(p.flips_started==1 and p.flip_landings==1,"one edge, one actual bridge landing")
		check(steps == [false,true],"takeoff and bridge contact each emit once including a blocked flip")
		check(airborne_shots==0 and p.shots<=1,"no airborne shots or landing backlog")
		check(not p.try_flip() and p.flip_cooldown>0,"landing recovery/cooldown blocks repeat")
		if height<4.0:
			check(not crossings.is_empty() and crossings.min()>height-.05 and p.position.z<enemy.position.z,"actual capsule clears intended enemy height")
			check(absf(max_height-p.gravity*p.flip_flight_seconds*p.flip_flight_seconds/8.0)<.2,"ballistic apex matches gravity, discrete-step tolerance")
		else:check("wall" in contacts and p.position.z>enemy.position.z,"tall body is a real blocking collision")
		records.append({"enemy_height":height,"peak_y":max_height,"crossing_feet_y":crossings,"contacts":contacts,"landing":p.last_flip_landing,"landings":p.flip_landings,"shots":p.shots,"cooldown_at_launch":cooldown_at_launch})
		await f.ticks(3)
		check(p.shots<=1,"held fire resumes without delayed volley")
		f.mouse(MOUSE_BUTTON_LEFT,false)
		await f.ticks(45)
		check(not p.failed and not p.falling and p.flip_landings==1,"settled bridge landing must not become a false fall")
	# Only a valid cliff rescue wins over a simultaneous flip.
	await fresh()
	p.position.x = p.bridge_width*.5-.1
	f.key(KEY_SHIFT,true);f.key(KEY_ALT,true)
	await f.ticks(1)
	check(p.rescues==1 and p.dash_left==0 and p.flips_started==0,"Shift priority on same tick")
	f.key(KEY_SHIFT,false);f.key(KEY_ALT,false)
	# Tilt and retained inertia are extra, bounded landing pressure, not replayed collision velocity.
	for anchor in [false,true]:
		await fresh(12,.18)
		if anchor:p.apply_doping("GRAVITY_ANCHOR")
		p.velocity.x=.8
		check(p.try_flip(),"tilted floor starts from actual bridge contact")
		for tick in 110:
			var correction:float=-p.position.x*2-p.velocity.x
			f.key(KEY_A,correction<-.15);f.key(KEY_D,correction>.15)
			await f.ticks(1)
			if p.flip_landings>0:break
		f.key(KEY_A,false);f.key(KEY_D,false)
		check(p.flip_landings==1 and not p.failed,"A/D remains available through angled landing")
		if not p.last_flip_landing.is_empty():
			check(absf(p.last_flip_landing.raw_impulse)<=p.flip_landing_cap,"landing impulse cap")
			if anchor:check(p.last_flip_landing.applied==0,"anchor suppresses landing knockback")
			records.append({"anchor":anchor,"landing":p.last_flip_landing})
	# Existing edge grace can cancel a flip, but must not reset its cooldown.
	await fresh(8)
	p.try_flip();await f.ticks(16)
	p.position.x=4.05;p._update_edge();p.fall_elapsed=.20
	var cooldown:float=p.flip_cooldown
	check(p.try_shift() and p.position.x==0 and p.rescues==1 and p.third_person_left==1,"airborne edge clutch centres once")
	check(p.flip_state=="RECOVERY" and p.flip_cooldown==cooldown,"clutch preserves flip reuse limit")
	check(steps == [false],"clutch abort emits no landing")
	# Star correction cancels aerial posture, while star TPS remains active.
	await fresh(8)
	p.try_flip();await f.ticks(14)
	p.apply_doping("INVINCIBLE_STAR");p.position.x=4.1;p.falling=true;p._star_guard()
	check(not p.falling and p.flip_state=="RECOVERY","star correction cleans airborne state")
	await f.ticks(12)
	p._process(0)
	check(p.presentation.body.visible,"star retains its own camera transition")
	check(steps == [false],"star guard emits no landing")
	# Haste expiration changes current forward speed, not the ballistic launch value.
	await fresh()
	p.apply_doping("HASTE_ELIXIR");p.doping.HASTE_ELIXIR=.2
	p.apply_doping("TITAN_HEART")
	var haste_started:bool=p.try_flip()
	await f.ticks(24)
	print("FLIP HASTE ",haste_started," state=",p.flip_state," vz=",p.velocity.z," speed=",p.profile.speed," doping=",p.doping," y=",p.position.y," landed=",p.last_flip_landing)
	check(p.flip_state=="AIRBORNE" and is_equal_approx(-p.velocity.z,p.profile.speed),"midair haste expires to original speed")
	check(p.attack_size==3 and p.profile.damage==f.economy.profile_for("knight_ember_assault").damage,"Titan leaves flip and damage scalars intact")
	p._fail("health")
	check(p.flip_state=="READY" and p.flip_cooldown==0,"death clears flip state")
	p.revive_fate({"health":.7,"buffs":{"INVINCIBLE_STAR":4.0,"GRAVITY_ANCHOR":6.0}},100)
	check(p.active and p.flip_state=="READY" and p.flip_landings==0 and p.third_person_left==1,"Fate starts without old landing/rotation")
	# Contact classification uses real shapes, including a low ceiling and an enemy's head.
	for obstacle in ["ceiling","enemy"]:
		await fresh()
		var body=f.target(Vector3(0,3.0,-4.0))
		body.collision_layer=1 if obstacle=="ceiling" else 2
		body.get_child(0).shape.size=Vector3(12,1,12) if obstacle=="ceiling" else Vector3(12,2,3)
		if obstacle=="enemy":body.position=Vector3(0,1,p.position.z-p.forward_speed*1.0)
		await f.ticks(2)
		check(p.try_flip(),"contact fixture starts on bridge")
		var seen:=false
		for tick in 180:
			await f.ticks(1)
			if p.flip_contact==obstacle:
				seen=true
				check(steps == [false],"no landing cue on "+obstacle)
				check(p.flip_landings==0,"wall/ceiling/enemy never counts as bridge landing")
			if p.flip_landings==1:break
		check(seen and p.flip_landings==1 and not p.failed,"classified obstacle followed by real bridge landing")
		records.append({"obstacle":obstacle,"seen":seen,"landing":p.last_flip_landing})
	# Missing a narrow bridge remains lethal; the visual somersault supplies no invisible rescue.
	await fresh(4.8)
	p.try_flip();await f.ticks(10);p.velocity.x=8.0
	await f.ticks(150)
	check(p.failed and p.position.y< -p.fall_depth,"narrow bridge can be missed without A/D or clutch")
	# An extreme incoming lateral velocity is capped, then resisted by the existing mass/balance.
	for id in ["knight_ember_assault","mage_ember_assault"]:
		await fresh(100)
		p.start_run(f.economy.profile_for(id));await f.ticks(5);p.try_flip();await f.ticks(10)
		p.position=Vector3(0,.06,p.position.z);p.velocity=Vector3(60,-40,0)
		await f.ticks(1)
		check(p.flip_landings==1,"extreme landing is resolved once")
		if not p.last_flip_landing.is_empty():
			check(is_equal_approx(p.last_flip_landing.raw_impulse,p.flip_landing_cap),"extreme impulse saturates at fixed cap")
			check(is_equal_approx(p.last_flip_landing.applied,p.flip_landing_cap*p.resistance),"landing cap retains character mass/balance")
			records.append({"id":id,"cap_landing":p.last_flip_landing,"resistance":p.resistance})
	await fresh()
	p.start_run(f.economy.profile_for("wanderer_abyss_gale"))
	await f.ticks(5)
	check(p.try_flip(),"free look fixture takes off")
	await f.ticks(17)
	for motion in [Vector2(-110,40), Vector2(190,-65)]:
		p.look_by(motion)
		p._present(0)
		var sight := Basis.from_euler(Vector3(p.aim.x,p.aim.y,0))*Vector3.FORWARD
		check(p.flip_state=="AIRBORNE" and (-p.camera.global_basis.z).distance_to(sight)<.00001,"airborne camera follows both look axes")
		check(absf(p.camera.rotation.z)<.00001,"body rotation never rolls the horizon")
		p.fire_weapon()
		check(p.shots==0 and not p.try_special(),"looking around cannot fire LMB or RMB in flight")
		await f.ticks(9)
	var landing_aim: Vector2 = p.aim
	for tick in 120:
		await f.ticks(1)
		if p.flip_landings>0: break
	p.fire_weapon()
	var expected := Basis.from_euler(Vector3(landing_aim.x,landing_aim.y,0))*Vector3.FORWARD
	check(p.flip_landings==1 and p.shots==1 and p.presentation.last_attack.direction.distance_to(expected)<.00001,"first landing shot uses the last airborne sightline")
	await f.ticks(50)
	p._present(0)
	check(p.aim==landing_aim and p.camera.position.distance_to(Vector3(0,1.55,0))<.001,"first person retains the final aim")
	f.cleanup_world()
	failures.append_array(f.failures)
	var folder := "res://build/validation/combat-readability"
	var code := DirAccess.make_dir_recursive_absolute(folder)
	if code != OK:
		check(false,"Report directory: "+error_string(code))
	else:
		var report := FileAccess.open(folder.path_join("flip-physics.json"),FileAccess.WRITE)
		if report == null:
			check(false,"Report open: "+error_string(FileAccess.get_open_error()))
		else:
			report.store_string(JSON.stringify({"completed":failures.is_empty(),"records":records,"failures":Array(failures)},"  "))
			report.flush()
			check(report.get_error()==OK,"Report write failed")
			report.close()
	completed = failures.is_empty()
	print("FLIP PHYSICS COMPLETE: %d failures; heights, actual landing, fire suppression, priority, control, doping and Fate"%failures.size())
	return failures
func alt_event()->InputEventKey:
	var event:=InputEventKey.new();event.physical_keycode=KEY_ALT;return event
