extends RefCounted
const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const Catalog := preload("res://scripts/core/character_catalog.gd")
const Hazard := preload("res://scripts/level/tunnel_hazard.gd")
var f: Fixture
var packets := []
var checks := 0
func check(ok: bool, message: String) -> void:
	checks += 1
	f.expect(ok,"CE01: "+message)
func setup(id: String = "hunter_ember_assault"):
	f.make_world(100)
	var p = f.spawn(f.economy.profile_for(id),100)
	p.set_physics_process(false)
	p.tilt_acceleration = 0.0
	p._input_release_pending = false
	packets = []
	p.attack_resolved.connect(func(packet): packets.append(packet))
	await f.ticks(2)
	return p
func step(p, count: int) -> void:
	# Press edges belong to the engine physics tick that receives them.
	p.set_physics_process(true)
	await f.ticks(count)
	p.set_physics_process(false)
func wall(z: float) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.position = Vector3(0,2,z)
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(8,4,.2)
	collider.shape = box
	body.add_child(collider)
	f.world.add_child(body)
	return body
func run(tree: SceneTree) -> PackedStringArray:
	f = Fixture.new()
	f.tree = tree
	f.economy = Economy.new("user://ce01-contract.json")
	for pair in [[50.0,2.0],[99.9,1.0/60.0],[100.0,1.0/60.0]]:
		f.economy.chronicle.data.legacy_bonuses.shift_cooldown=pair[0]
		check(is_equal_approx(f.economy.profile_for("hunter_ember_assault").special_cooldown,pair[1]),"special cooldown uses raw shared percent with one 60Hz floor")
	f.economy.chronicle.data.legacy_bonuses.shift_cooldown=0.0
	await attacks()
	await input_rules()
	await short_taps()
	await swarm_rules()
	f.cleanup_world()
	print("CE01 COMPLETE: %d checks, %d failures; actual hunter contacts, prep/piercing, traits, recoil, input and swarm states" % [checks,f.failures.size()])
	return f.failures
func attacks() -> void:
	var p = await setup()
	p.fire_weapon()
	check(not packets.back().hit and is_equal_approx(packets.back().origin.distance_to(packets.back().end),45.0),"miss keeps 45m trace")
	var a = f.target(Vector3(0,1.2,-10))
	var b = f.target(Vector3(0,1.2,-14))
	var c = f.target(Vector3(0,1.2,-18))
	await f.ticks(2)
	p.fire_weapon()
	check(a.hits==1 and b.hits==0 and c.hits==0,"primary stops at first actual target")
	var primary: Dictionary = packets.back()
	check(primary.contacts[0].region=="body" and primary.contacts[0].normal.z>.99,"surface contact includes body and normal")
	p.trait_ready = true
	p.trait_hits = 5
	check(p.try_special() and not p.try_special(),"RMB prepares once")
	await step(p,10)
	check(p.special_shots==0 and a.hits==1 and p.special_left==0.0,"preparation has no early damage or cooldown")
	await step(p,1)
	check(p.special_shots==1 and a.hits==2 and b.hits==1 and c.hits==0,"0.18s commits two distinct pierced enemies")
	var special: Dictionary = packets.back()
	check(special.action=="special" and special.attack_id>primary.attack_id and special.contacts.size()==2,"unique attack id and one event")
	check(is_equal_approx(special.contacts[0].amount,float(p.profile.damage)*1.8) and p.trait_ready and p.trait_hits==5,"special neither copies nor consumes primary bonus")
	check(is_equal_approx(special.output_damage,float(p.profile.damage)*1.8) and is_equal_approx(special.recoil_impulse,float(p.profile.recoil)*p.resistance*p._recoil_for_damage(float(p.profile.damage)*1.8)),"special output enters original recoil exactly once")
	check(is_equal_approx(p.special_left,4.0) and not p.try_special(),"four-second cooldown starts at commit")
	p.position.x = 50.05
	p._update_edge()
	check(p.try_shift() and p.special_left==4.0 and p.third_person_left==1.0,"clutch never clears special cooldown")
	p = await setup()
	a = f.target(Vector3(0,1.2,-8)); b = f.target(Vector3(0,1.2,-14))
	wall(-11)
	await f.ticks(2)
	p.try_special(); await step(p,11)
	check(a.hits==1 and b.hits==0 and packets.back().wall and packets.back().end.z>-11,"piercing ends on wall after first target")
	p = await setup()
	a = f.target(Vector3(0,1.2,-8))
	var post := wall(-3)
	post.position.x = .80
	post.get_child(0).shape.size = Vector3(.5,4,.22)
	await f.ticks(2)
	p.fire_weapon()
	check(a.hits==0 and packets.back().wall and packets.back().end.x>.5,"muzzle-side cover stops the shot even with a clear reticle")
	p = await setup()
	a = f.target(Vector3(0,1.55,-8))
	a.set_meta("hunter_regions",true)
	for name in ["head","body"]:
		var region := Area3D.new()
		region.collision_layer = 8
		region.set_meta("hit_owner",a)
		region.set_meta("hit_region",name)
		region.position = Vector3(.22,0,0) if name=="head" else Vector3(0,0,-.40)
		var collider := CollisionShape3D.new()
		var bounds := BoxShape3D.new()
		bounds.size = Vector3(.30,.30,.30)
		collider.shape = bounds
		region.add_child(collider)
		a.add_child(region)
	await f.ticks(2)
	p.fire_weapon()
	check(packets.back().contacts.size()==1 and packets.back().contacts[0].region=="body","a grazed head cannot override the directly aimed body of the same target")
	a.position.x = .22
	await f.ticks(2)
	p.fire_weapon()
	var graze: Dictionary = packets.back()
	check(graze.contacts.size()==1 and graze.contacts[0].grazed and absf(graze.end.x-graze.origin.x)<.0001 and graze.contacts[0].point.distance_to(graze.end)>.05,"a graze sparks on the surface and never redirects the bolt")
	p = await setup()
	var enemy := Hazard.new()
	enemy.position = Vector3(0,.625,-8)
	f.world.add_child(enemy)
	await f.ticks(2)
	check(enemy.hit_regions.size()==2,"authored skull and carapace define separate attack regions")
	p.aim = Vector2(-.139,0) # Fixed input for the surveyed lane, independent of the target.
	p.fire_weapon()
	check(packets.back().hit and packets.back().contacts.size()==1 and packets.back().contacts[0].region=="head","skull aim damages owner once")
	var packet: Dictionary = packets.back()
	var surface: Vector3 = packet.contacts[0].point
	check((surface-packet.origin).cross(packet.direction).length()<.0001 and surface.distance_to(packet.end)<.0001,"direct hit ends on the reticle ray at the skull surface")
	check(packet.muzzle.distance_to(p.presentation.bow_muzzle())<.0001 and p.presentation.hunter_tip.get_parent().name=="BoltRail","actual model rail is the emitted world origin")
	var neck_rest: Basis = enemy._neck_rest.basis
	check(enemy.neck.get_child_count()==5,"skull, both eyes and horns articulate together")
	for side in [-1,1]:
		var incoming := Vector3(side,0,-1).normalized()
		enemy.receive_hit(0.0,"bow",{"region":"head","direction":incoming})
		var displacement := enemy.neck.basis.y-neck_rest.y
		check((enemy.neck.get_parent_node_3d().global_basis*displacement).dot(incoming)>.1,"head follows impact on either side")
	var rig := enemy.neck.get_parent_node_3d()
	for side in [-1,1]:
		var at := rig.to_global(enemy.neck.position+Vector3(side*.16,.10,.25))
		enemy.receive_hit(0.0,"bow",{"region":"head","direction":-rig.global_basis.z.normalized(),"point":at})
		check(enemy._neck_axis.y*side>.25,"opposite sides of the skull twist in opposite directions")
	await f.ticks(12)
	check(enemy.neck.basis.is_equal_approx(neck_rest),"neck returns to rest after the impact")
	var ring := 0.0
	var dry := 0.0
	for n in range(1100,2100):
		ring += pow(p.sfx._crossbow_sample(n/22050.0,true),2)
		dry += pow(p.sfx._crossbow_sample(n/22050.0,false),2)
	check(ring>10.0*dry,"piercing resonant tail exceeds the primary tail at matched volume")
	var affinity := Catalog.matchup(p.profile,enemy.element,enemy.kind)
	check(is_equal_approx(35.0-enemy.hp,float(p.profile.damage)*affinity*1.5),"head multiplier 1.5 after unchanged affinity")
	check(is_equal_approx(p.sfx.hit_pitch,2600.0),"nonlethal weakpoint has distinct bounded audio")
	enemy.hp=10000; p.reset_traits()
	enemy.rotation.y=PI*.5
	await f.ticks(2)
	p.aim = Vector2(-.14,.039)
	p.fire_weapon()
	check(packets.back().contacts[0].region=="body" and is_equal_approx(packets.back().contacts[0].amount,float(p.profile.damage)*affinity),"body aim uses 1.0 and no random crit")
	p = await setup()
	a=f.target(Vector3(0,1.2,-8)); b=f.target(Vector3(0,1.2,-10))
	await f.ticks(2)
	p.apply_doping("TITAN_HEART"); p.try_special(); await step(p,11)
	check(a.hits==1 and b.hits==1 and is_equal_approx(packets.back().width,.6) and packets.back().blasts[0].radius==7.5,"Titan x3 size and blast do not duplicate damage")
	check(is_equal_approx(a.damage,float(p.profile.damage)*1.8),"Titan is not damage x3")
	var sr_id := ""
	for id in f.economy.chronicle.catalog:
		var profile: Dictionary = f.economy.profile_for(id)
		if profile.weapon=="bow" and profile.rarity=="SR": sr_id=id;break
	p=await setup(sr_id); a=f.target(Vector3(0,1.2,-12)); b=f.target(Vector3(0,1.2,-16))
	await f.ticks(2)
	p.fire_weapon();p.fire_weapon()
	check(not p.trait_ready and p.trait_hits==2,"SR primary hits await real special/clutch link")
	p.try_special();await step(p,11)
	check(p.trait_ready and p.trait_hits==2 and p.trait_shift_left==6.0,"special credits one six-second link regardless of target count")
	p.fire_weapon()
	check(packets.back().trait_bonus==.4 and not p.trait_ready,"linked primary consumes only its own bonus")
func input_rules() -> void:
	var p=await setup()
	check(not p.try_shift(),"safe-ground Shift cannot dash")
	f.key(KEY_SPACE,true);await step(p,2);f.key(KEY_SPACE,false)
	check(p.shots==0 and p.special_shots==0 and p.dash_left==0,"Space has no running action")
	f.mouse(MOUSE_BUTTON_RIGHT,true);await step(p,11)
	check(p.special_shots==1,"RMB starts one committed special")
	await step(p,245)
	check(p.special_shots==1,"holding RMB never repeats after cooldown")
	f.mouse(MOUSE_BUTTON_RIGHT,false);await step(p,1)
	f.mouse(MOUSE_BUTTON_RIGHT,true);await step(p,2)
	p.clear_combat_input();await step(p,15)
	check(p.special_shots==1 and p.special_prepare_left==0,"focus/reset cancels uncommitted preparation without cost")
	f.mouse(MOUSE_BUTTON_RIGHT,false);await step(p,1)
	f.key(KEY_SHIFT,true);f.mouse(MOUSE_BUTTON_LEFT,true);await step(p,1)
	check(p.shots==1,"invalid Shift does not swallow primary")
	f.key(KEY_SHIFT,false);f.mouse(MOUSE_BUTTON_LEFT,false)
	p=await setup();await step(p,6)
	f.key(KEY_ALT,true);f.mouse(MOUSE_BUTTON_RIGHT,true);f.mouse(MOUSE_BUTTON_LEFT,true);await step(p,1)
	check(p.flip_state=="PREPARE" and p.special_prepare_left==0 and p.shots==0,"valid flip wins over special and primary")
	await step(p,10)
	check(p.shots==0 and p.special_shots==0,"airborne attacks are neither committed nor queued")
	p=await setup();p.try_special();p.position.x=50.05;p._update_edge()
	check(p.try_shift() and p.special_prepare_left==0 and p.special_left==0,"clutch cancels prep before cost")
	p._fail("health");f.mouse(MOUSE_BUTTON_RIGHT,true)
	p.revive_fate({"health":.7,"buffs":{}},100)
	await step(p,20)
	check(p.special_shots==0 and p.special_left==0,"Fate acceptance held RMB cannot leak into combat")
	f.mouse(MOUSE_BUTTON_RIGHT,false);await step(p,1)
	f.mouse(MOUSE_BUTTON_RIGHT,true);await step(p,11)
	check(p.special_shots==1,"new RMB press after release works after Fate")
	p=await setup()
	for code in [KEY_SHIFT,KEY_SPACE]:
		var event:=InputEventKey.new();event.physical_keycode=code
		check(InputMap.event_is_action(event,"fate_accept"),"Fate retains keyboard acceptance")

func short_taps() -> void:
	f.make_world(100.0)
	var p := f.spawn(f.economy.profile_for("hunter_ember_assault"), 100.0)
	await f.ticks(12)
	check(p.is_on_floor(), "Short taps start on the bridge")
	f.mouse(MOUSE_BUTTON_LEFT, true)
	f.mouse(MOUSE_BUTTON_LEFT, false)
	await f.ticks(24)
	f.mouse(MOUSE_BUTTON_RIGHT, true)
	f.mouse(MOUSE_BUTTON_RIGHT, false)
	await f.ticks(24)
	f.key(KEY_ALT, true)
	f.key(KEY_ALT, false)
	await f.ticks(90)
	print("SUBTICK primary=%d special=%d flips=%d landings=%d" % [p.shots, p.special_shots, p.flips_started, p.flip_landings])
	check(p.shots == 1, "One LMB tap between physics updates fires exactly once")
	check(p.special_shots == 1, "One RMB tap between physics updates commits exactly one special")
	check(p.flips_started == 1 and p.flip_landings == 1, "One Alt tap between physics updates takes off and lands exactly once")

	f.mouse(MOUSE_BUTTON_LEFT, true)
	f.mouse(MOUSE_BUTTON_LEFT, false)
	p.clear_combat_input()
	var before := p.shots
	await f.ticks(3)
	check(p.shots == before, "Clearing combat input drops a pending tap")

func swarm_rules() -> void:
	var p=await setup()
	var enemy:=Hazard.new();enemy.position=Vector3(0,.625,-3)
	enemy.runner=p;f.world.add_child(enemy)
	await f.ticks(2)
	check(enemy.swarm_state=="PREPARE","close swarm visibly prepares before lunge")
	var before:=enemy.position
	enemy.receive_hit(1.0,"bow")
	await f.ticks(10)
	check(enemy.swarm_state=="PREPARE" and enemy.position==before,"basic flinch does not cancel timed preparation")
	await f.ticks(8)
	check(enemy.swarm_state=="LUNGE","swarm lunge starts after .30 seconds")
	var from:=enemy.position
	await f.ticks(10)
	check(absf(enemy.position.z-from.z)>.5,"lunge moves physically at 3.6m/s")
	enemy.receive_hit(1.0,"bow",{"action":"special"})
	check(enemy.swarm_state=="STAGGER" and enemy.swarm_left==.35,"special staggers for .35s")
	await f.ticks(4)
	var left:=enemy.swarm_left
	enemy.receive_hit(1.0,"bow",{"action":"special"})
	check(enemy.swarm_left==left,"one-second immunity prevents stagger refresh")
