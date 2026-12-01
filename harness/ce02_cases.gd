extends Node

const Course := preload("res://scenes/main.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
const Catalog := preload("res://scripts/core/character_catalog.gd")
const Fixture := preload("res://harness/runner_smoke.gd")
const Hazard := preload("res://scripts/level/tunnel_hazard.gd")
const STEP := 1.0 / 60.0
var failures: Array[String] = []
var records := {}
var fixture := Fixture.new()
var web := false
var standalone := true
var check_count := 0


func _ready() -> void:
	if standalone: run.call_deferred()


func require(ok: bool, message: String) -> void:
	check_count += 1
	if not ok: failures.append(message)


func verify() -> PackedStringArray:
	fixture.tree = get_tree()
	for mode in ["guard","core"]: await compare(mode)
	for mode in ["guard","core"]: await running_cut(mode)
	if not web:
		await controls()
		await approach_guard(492.0, "knight_radiance_guard", false)
		await approach_guard(492.0, "hunter_ember_gale", true)
		await approach_guard(960.0, "knight_radiance_guard", false)
	return PackedStringArray(failures)


func run() -> void:
	web = OS.has_feature("web")
	await verify()
	var result := {"checks":check_count,"cases":records, "failures":failures}
	print("CE02_COMPLETE ",JSON.stringify(result))
	if web: JavaScriptBridge.eval("window.__ce02Result="+JSON.stringify(result))
	else:
		for failure in failures: push_error(failure)
		get_tree().quit(0 if failures.is_empty() else 1)


func snapshot(tag: String) -> void:
	if not web: return
	get_tree().paused = true
	await RenderingServer.frame_post_draw
	JavaScriptBridge.eval("window.__ce02Frame="+JSON.stringify(tag))
	var deadline := Time.get_ticks_msec()+20000
	while str(JavaScriptBridge.eval("window.__ce02Ack || ''")) != tag and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	require(Time.get_ticks_msec()<deadline,"capture "+tag)
	get_tree().paused = false


func compare(mode: String) -> void:
	var level = Course.instantiate()
	level.auto_start = false
	level.spawn_seed_override = 260816
	get_tree().root.add_child(level)
	var session := Economy.new("user://ce02-isolated.json")
	session.begin_draft()
	session.selected = "knight_radiance_guard"
	var ui = level.get_node("UI")
	ui.open_lobby(session)
	ui.start_selected()
	var p = level.player
	p.set_physics_process(false)
	p.set_process(false)
	level._spawn_hazard("armored",0.0,3.60,"ember")
	var h = level.hazards.get_child(-1)
	h.set_physics_process(false)
	h.set_process(false)
	p.aim = Vector2(.105,0)
	p._present(0)
	ui.hud.refresh()
	await fixture.ticks(2)
	if mode == "core":
		for i in 38:
			h.guard.step(STEP,3.6)
			await fixture.ticks(1)
		require(h.guard.state=="open" and h.guard.core.visible,"natural recovery exposes actual core")
	await snapshot(mode+"-before")
	var before: float = h.hp
	var base := float(p.profile.damage)*Catalog.matchup(p.profile,"ember","armored")
	p.fire_weapon()
	require(p.swing!=null and is_equal_approx(h.hp,before),"press has no early damage")
	var captured := false
	var contact_tick := -1
	for tick in 23:
		p.elapsed += STEP
		p._step_blade(STEP)
		p._present(STEP)
		ui.hud.refresh()
		if not captured and h.hp < before:
			captured = true
			contact_tick = tick
			var packet: Dictionary = p.swing.shot if p.swing!=null else p.presentation.last_attack
			var hit: Dictionary = packet.contacts[0]
			records[mode] = {"region":hit.get("region",""),"amount":hit.amount,"ratio":hit.amount/base,"tick":tick+1,"normal":str(hit.normal),"point":str(hit.point),"fallback":h.guard.shield_model.using_fallback or h.guard.core_model.using_fallback,"shattered":h.dead}
			require(is_equal_approx(p.sfx.hit_pitch,2100 if mode=="guard" else 2600),"surface selects actual audio cue "+mode)
			if web and mode=="guard":
				var sprite_found := false
				for fx in p.presentation.effects.get_children():
					for spark in fx.sparks:
						if spark.is_visible_in_tree() and spark.texture.resource_path.ends_with("Spark.png"): sprite_found = true
				require(sprite_found,"warehouse spark drawn by the actual guard contact")
			await snapshot(mode+"-hit")
		elif captured and tick<=contact_tick+2:
			await snapshot(mode+"-hit"+str(tick-contact_tick))
		await fixture.ticks(1)
	if not captured: await snapshot(mode+"-hit")
	await snapshot(mode+"-after")
	require(captured and records.get(mode,{}).get("region","")==mode,"actual blade region "+mode)
	require(is_equal_approx(before-h.hp,base*(.60 if mode=="guard" else 1.5)) or (h.dead and is_equal_approx(records.get(mode,{}).get("amount",-1),base*1.5)), "actual damage "+mode)
	require(p.presentation.last_attack.contacts.size()==1 and p.shots==1,"one cut, one damage "+mode)
	if mode=="core":
		p.fire_weapon(true)
		require(h.dead and h.hp==0,"separate lethal seal shatters armor")
		h.set_physics_process(true)
		for i in 8: await fixture.ticks(1)
		await snapshot("shatter")
	level.queue_free()
	await fixture.ticks(3)


func running_cut(mode: String) -> void:
	var level = Course.instantiate()
	level.auto_start = false
	level.spawn_seed_override = 260816
	get_tree().root.add_child(level)
	var session := Economy.new("user://ce02-moving.json")
	session.begin_draft()
	session.selected = "knight_radiance_guard"
	var ui = level.get_node("UI")
	ui.open_lobby(session)
	ui.start_selected()
	var p = level.player
	p.tilt_acceleration = 0.0
	p.aim.x = .105
	level._spawn_hazard("armored",0.0,8.5,"ember")
	var h = level.hazards.get_child(-1)
	h.runner = p
	await fixture.ticks(3)
	if mode=="core":
		Input.action_press("special")
		await fixture.ticks(1)
		Input.action_release("special")
		await fixture.ticks(7)
		require(p.special_shots==1 and h.guard.state=="open","running seal opens before the cut")
	for _tick in 90:
		if p.global_position.z-h.global_position.z<=4.55 or not p.active: break
		await fixture.ticks(1)
	require(p.active and p.global_position.z-h.global_position.z<=4.55,"runner reaches the attack window")
	var start: float = p.position.z
	Input.action_press("fire")
	await fixture.ticks(1)
	Input.action_release("fire")
	var actual := ""
	var travelled := 0.0
	for tick in 22:
		if p.swing!=null and not p.swing.shot.contacts.is_empty():
			var hit: Dictionary = p.swing.shot.contacts[0]
			actual = str(hit.region)
			travelled = start-p.position.z
			records["running_"+mode] = {"region":actual,"travel_m":travelled,"amount":hit.amount,"shots":p.shots}
			break
		await fixture.ticks(1)
	require(actual==mode and travelled>.25 and p.shots==1,"moving LMB "+mode+" produces "+actual)
	p._present(0)
	ui.hud.refresh()
	await snapshot("running-"+mode)
	# The last live UI owns the browser close request and WebAudio shutdown.
	if web and mode=="core": return
	level.queue_free()
	await fixture.ticks(3)


func approach_guard(at: float, hero: String, haste: bool) -> void:
	var level = Course.instantiate()
	level.auto_start = false
	level.spawn_seed_override = 260816
	get_tree().root.add_child(level)
	var session := Economy.new("user://ce02-approach.json")
	session.begin_draft()
	session.selected = hero
	level.start_run(session)
	var p = level.player
	var guard
	for enemy in level.hazards.get_children():
		if enemy.kind == "armored" and is_equal_approx(-enemy.position.z, at):
			guard = enemy
			break
	require(guard != null, "Authored guard at %sm" % at)
	if guard == null:
		level.free()
		return
	# A straight approach on the real deck isolates the guard's cue from balance input.
	p.tilt_acceleration = 0.0
	p.position = Vector3(guard.position.x, .03, guard.position.z + 18.0)
	level._sync_world()
	if haste: p.apply_doping("HASTE_ELIXIR")
	var speed: float = p.forward_speed
	var cue_gap := -1.0
	var open_gap := -1.0
	var clear_ticks := 0
	var collided := false
	var fired := false
	var results: Array = []
	p.attack_resolved.connect(func(shot): results.append_array(shot.contacts))
	for tick in 220:
		var dz: float = p.position.z - guard.position.z
		if guard.guard.state == "windup" and cue_gap < 0: cue_gap = dz
		for index in p.get_slide_collision_count():
			if p.get_slide_collision(index).get_collider() == guard: collided = true
		var core: Vector3 = guard.guard.core.global_position
		var eye: Vector3 = p.global_position + Vector3.UP * 1.45
		if guard.guard.state == "open" and dz > 0:
			if open_gap < 0: open_gap = dz
			var ray := PhysicsRayQueryParameters3D.create(eye, core, 1 | 8)
			ray.collide_with_areas = true
			var hit: Dictionary = p.get_world_3d().direct_space_state.intersect_ray(ray)
			if not collided and hit.get("collider") == guard.guard.core_region: clear_ticks += 1
			if not fired and not collided and clear_ticks >= 6 and level.section_index == 1 and dz <= (4.55 if p.profile.weapon == "blade" else 8.0):
				var offset := core - eye
				p.aim = Vector2(atan2(offset.y, Vector2(offset.x, offset.z).length()), -atan2(offset.x, -offset.z))
				fixture.mouse(MOUSE_BUTTON_LEFT, true)
				fired = true
		await fixture.ticks(1)
		if fired: fixture.mouse(MOUSE_BUTTON_LEFT, false)
		if (collided and open_gap >= 0 and p.swing == null and tick > 140) or not p.active or dz < -2.0: break
	var core_hits := results.filter(func(hit): return hit.get("region") == "core" and hit.amount > 0).size()
	print("GUARD APPROACH ", at, "m ", hero, " speed=", snappedf(speed,.001), " cue_m=", snappedf(cue_gap,.001), " open_m=", snappedf(open_gap,.001), " clear_ticks=", clear_ticks, " shots=", p.shots, " regions=", results.map(func(hit): return hit.get("region")), " core_hits=", core_hits)
	if at < 960.0:
		require(clear_ticks >= (10 if haste else 18), "Phase 2 needs a visible, shootable core before body contact at %s m/s" % speed)
		require(fired and core_hits == 1, "One basic attack can punish the Phase 2 opening")
		for i in 3: guard.guard.step(1.0, 20.0, speed)
		guard.guard.step(STEP, 8.0, speed)
		require(guard.guard.state == "guard", "Subsequent Phase 2 pushes wait for close contact")
		guard.guard.step(STEP, 2.0, speed)
		guard.guard.step(.45, 2.0, speed)
		require(guard.accept_contact() and not guard.accept_contact() and guard.get_meta("contact_damage") == 22.0, "A repeat push can still hit once at full strength")
	else:
		require(cue_gap > 0 and cue_gap <= 5.4 and guard.max_hp == 180.0, "Phase 3 keeps its original guard and 5.4m trigger")
	level.free()
	await fixture.ticks(2)


func controls() -> void:
	var econ := Economy.new("user://ce02-controls.json")
	for weapon in ["knight_radiance_guard","hunter_ember_assault"]:
		for state in ["guard","open","titan"]:
			fixture.make_world(20)
			var p = fixture.spawn(econ.profile_for(weapon))
			p.set_physics_process(false)
			var h := Hazard.new()
			h.kind = "armored"
			h.position = Vector3(0,1.7,-3.6)
			fixture.world.add_child(h)
			if state=="open": h.guard.special_hit(true)
			if state=="titan": p.apply_doping("TITAN_HEART")
			p.aim.x = .105
			await fixture.ticks(2)
			p.fire_weapon()
			while p.swing!=null: p._step_blade(STEP)
			var shot: Dictionary = p.presentation.last_attack
			var expected_region := "core" if state=="open" else "guard"
			var expected := float(p.profile.damage) * (1.0 if state=="titan" else Catalog.matchup(p.profile,"ember","armored") * (1.5 if state=="open" else .60))
			require(shot.contacts.size()==1 and shot.contacts[0].get("region")==expected_region and is_equal_approx(shot.contacts[0].amount,expected),weapon+" "+state+" "+str(shot.contacts))
			var dealt := h.max_hp - h.hp
			if state=="guard" and weapon.begins_with("knight"):
				p.fire_weapon(true)
				require(h.guard.state=="open","live knight seal opens plate")
			if state=="titan": require(shot.size==3 and shot.blasts.size()==1,"Titan footprint and one explosion "+weapon)
			records[weapon+"_"+state] = {"hits":shot.contacts.size(),"damage":dealt}
	fixture.make_world(20)
	var p = fixture.spawn(econ.profile_for("knight_radiance_guard"))
	p.set_physics_process(false)
	var targets := []
	for point in [Vector3(1.65,1.45,-1.72),Vector3(0,1.45,-3.56),Vector3(-2.22,1.45,.31),Vector3(-.55,1.45,-2.4)]:
		targets.append(fixture.target(point))
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.position=Vector3(-.55,1.45,-1.38)
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size=Vector3(1.02,3,.2)
	col.shape=box
	wall.add_child(col)
	fixture.world.add_child(wall)
	await fixture.ticks(2)
	var impulses := []
	for cut in 2:
		p.fire_weapon()
		var vx: float = p.velocity.x
		p._step_blade(p.attack_interval*.14)
		require(targets[0].hits==cut,"windup blocks early hit")
		p._step_blade(p.attack_interval*.65)
		require(p.swing==null and p.velocity.x==vx,"one output recoil even across entire active window")
		impulses.append(p.presentation.last_attack.recoil_impulse)
	records.geometry = {"side":targets[0].hits,"range":targets[1].hits,"behind":targets[2].hits,"wall":targets[3].hits,"impulses":impulses}
	require(targets[0].hits==2 and targets[1].hits==0 and targets[2].hits==0 and targets[3].hits==0,"arc, range and occlusion")
	var h := Hazard.new()
	h.kind="armored"
	fixture.world.add_child(h)
	var guard=h.guard
	guard.step(STEP,2.0)
	require(guard.state=="windup" and not h.accept_contact(),"no contact during windup")
	guard.step(.449,2.0)
	require(not h.accept_contact(),"full .45s windup")
	guard.step(.001,2.0)
	require(h.accept_contact() and not h.accept_contact(),"one contact push")
	guard.step(.15,2.0)
	require(guard.state=="open" and guard.core.visible,"natural exposure")
	guard.step(.8,2.0)
	require(guard.state=="guard" and not guard.core.visible,"exposure ends")
	guard.special_hit(false)
	guard.special_hit(true)
	require(guard.state=="stagger" and not guard.core.visible,"hunter stagger and 1s lock")
	guard.step(.35,10.0)
	guard.special_hit(true)
	require(guard.state=="guard","early restagger refused")
	guard.step(.65,10.0)
	guard.special_hit(true)
	require(guard.state=="open","seal accepted after 1s")
	# Rear hulls and simple breakable props carry no head or core bonus.
	fixture.make_world(20)
	p = fixture.spawn(econ.profile_for("knight_radiance_guard"))
	p.set_physics_process(false)
	h = Hazard.new()
	h.kind = "armored"
	h.position = Vector3(0,1.7,-2.65)
	h.rotation.y = PI
	fixture.world.add_child(h)
	await fixture.ticks(2)
	Fixture.fire_and_resolve(p)
	var rear: Dictionary = p.presentation.last_attack
	require(rear.contacts.size()==1 and rear.contacts[0].region=="body" and is_equal_approx(rear.contacts[0].amount,float(p.profile.damage)*Catalog.matchup(p.profile,"ember","armored")),"unshielded back uses body damage")
	h.free()
	var prop := fixture.target(Vector3(0,1.4,-2))
	prop.set_meta("role","armored")
	await fixture.ticks(2)
	Fixture.fire_and_resolve(p)
	require(p.presentation.last_attack.contacts[0].region=="body" and prop.hits==1,"ordinary barrier has only a body hit")
	fixture.make_world(20)
	p = fixture.spawn(econ.profile_for("knight_radiance_guard"))
	p.tilt_acceleration = 0.0
	h = Hazard.new()
	h.kind = "armored"
	h.position = Vector3(0,1.7,-2.1)
	h.runner = p
	fixture.world.add_child(h)
	var hp: float = p.health
	var tick_hit := 0
	for tick in 62:
		await fixture.ticks(1)
		if tick_hit==0 and p.health<hp: tick_hit=tick+1
	require(tick_hit>=27 and tick_hit<=39 and is_equal_approx(hp-p.health,22.0),"existing body contact after telegraph, exactly once")
	records.contact = {"first_damage_tick":tick_hit,"hp_lost":hp-p.health}
	fixture.make_world(20)
	p = fixture.spawn(econ.profile_for("knight_sky_guard"))
	p.set_physics_process(false)
	fixture.target(Vector3(0,1.45,-2.0))
	await fixture.ticks(2)
	p.trait_hits = 2
	p.fire_weapon()
	p.fire_weapon(true)
	require(p.trait_ready,"a later special prepares the SR link")
	while p.swing!=null: p._step_blade(STEP)
	require(p.presentation.last_attack.trait_bonus==0.0 and p.trait_ready,"a committed cut cannot claim the later link")
	Fixture.fire_and_resolve(p)
	require(is_equal_approx(p.presentation.last_attack.trait_bonus,.4) and not p.trait_ready,"next cut consumes the reserved SR link once")
	fixture.cleanup_world()
