extends Node

const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const STEP := 1.0/60.0
var fixture := Fixture.new()
var failures: PackedStringArray = []
var checks := 0
var records := {}
var standalone := true


func _ready() -> void:
	if standalone: run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)


func verify() -> PackedStringArray:
	fixture.tree = get_tree()
	fixture.economy = Economy.new("user://ce03-isolated.json")
	fixture.make_world(100)
	var p := fixture.spawn(fixture.economy.profile_for(Fixture.MAGE),100)
	var target := fixture.target(Vector3(0,1.5,-12))
	await fixture.ticks(1)
	var release_tick := Engine.get_physics_frames()
	p.attack_resolved.connect(func(_packet): records.primary_hit_tick=Engine.get_physics_frames()-release_tick,CONNECT_ONE_SHOT)
	p.fire_weapon()
	check(target.hits == 0, "Casting a staff bolt must cause zero damage at launch")
	await fixture.ticks(20)
	check(target.hits == 1, "A staff bolt reaches a target once")
	fixture.cleanup_world()
	await blast_cases()
	await pickup_aim()
	await trait_cases()
	await core_case()
	await laser_clock()
	await special_case()
	for kind in ["stay","left","right","late","cover"]: await laser_case(kind)
	return failures


func stationary(id: String):
	fixture.make_world(100)
	var p := fixture.spawn(fixture.economy.profile_for(id),100)
	p.set_physics_process(false)
	return p


func resolve(p) -> void:
	while not p.projectiles.is_empty(): p._step_projectiles(STEP)


func wall_at(at: Vector3, size: Vector3) -> StaticBody3D:
	var wall := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	wall.add_child(shape)
	wall.position = at
	fixture.world.add_child(wall)
	return wall



func pickup_aim() -> void:
	for id in [Fixture.MAGE, "bomber_ember_assault"]:
		var clear_direction := Vector3.ZERO
		var clear_amount := 0.0
		for lane in ["clear", "pickup", "wall"]:
			var p = stationary(id)
			p.aim.x = -0.065
			var enemy := preload("res://scripts/level/tunnel_hazard.gd").new()
			enemy.position = Vector3(0, 0.625, -15)
			fixture.world.add_child(enemy)
			if lane != "clear":
				var potion := preload("res://scripts/items/doping_pickup.gd").new()
				potion.position = Vector3(0, 1, -2.8)
				fixture.world.add_child(potion)
			if lane == "wall":
				wall_at(Vector3(0, 1.2, -7), Vector3(5, 3, 0.15))
			await fixture.ticks(2)
			p.fire_weapon()
			var direction: Vector3 = p.projectiles[0].shot.direction
			resolve(p)
			var shot: Dictionary = p.presentation.last_attack
			var hits: int = shot.contacts.size()
			var amount: float = shot.contacts[0].amount if hits == 1 else 0.0
			print("PICKUP_AIM %s %s hits=%d damage=%.3f hp=%.1f direction=%s" % [id, lane, hits, amount, enemy.hp, direction])
			if lane == "wall":
				check(shot.wall and hits == 0 and enemy.hp == enemy.max_hp, "%s cannot hit the swarm behind a wall" % id)
				continue
			check(hits == 1 and shot.contacts[0].target == str(enemy.get_path()) and enemy.hp < enemy.max_hp, "%s hits the same 15m swarm once on the %s lane" % [id, lane])
			if lane == "clear":
				clear_direction = direction
				clear_amount = amount
			else:
				check(direction.is_equal_approx(clear_direction) and is_equal_approx(amount, clear_amount), "%s potion preserves the clear lane trajectory and damage" % id)


func blast_cases() -> void:
	var p = stationary(Fixture.MAGE)
	var main := fixture.target(Vector3(0,1.5,-12))
	await fixture.ticks(2)
	Fixture.fire_and_resolve(p)
	var center: Vector3 = p.presentation.last_attack.end
	var inner := fixture.target(center+Vector3(.49,0,0))
	var outer := fixture.target(center+Vector3(1.35,0,0))
	var blocked := fixture.target(center-Vector3(.90,0,0))
	wall_at(center-Vector3(.48,0,0),Vector3(.025,2.0,1.0))
	await fixture.ticks(2)
	p.fire_weapon()
	resolve(p)
	var packet: Dictionary = p.presentation.last_attack
	var falloff := outer.damage/float(p.profile.damage)
	check(main.hits==2 and inner.hits==1 and outer.hits==1 and blocked.hits==0 and packet.contacts.size()==3,"One maximum candidate per target; shelter blocks splash")
	check(is_equal_approx(inner.damage,float(p.profile.damage)) and falloff > .35 and falloff < .44,"Inner 30% and near-rim falloff measured at collider surface")
	records.splash = {"inner":inner.damage/float(p.profile.damage),"outer":falloff,"covered":blocked.damage}
	p = stationary(Fixture.MAGE)
	var wall := wall_at(Vector3(0,1.4,-3.47),Vector3(4,3,.012))
	var behind := fixture.target(Vector3(0,1.4,-3.92))
	await fixture.ticks(2)
	Fixture.fire_and_resolve(p)
	packet = p.presentation.last_attack
	check(packet.wall and packet.end.z>wall.position.z and behind.hits==0,"12 mm wall between ticks blocks the bolt and the splash behind it")
	wall.free()
	behind.free()
	var distant := fixture.target(Vector3(0,1.5,-34))
	await fixture.ticks(2)
	Fixture.fire_and_resolve(p)
	packet = p.presentation.last_attack
	check(not packet.hit and not packet.wall and packet.blasts.is_empty() and distant.hits==0 and is_equal_approx(packet.origin.distance_to(packet.end),30.0),"Range expiration at 30m has zero splash")
	var moving := fixture.target(Vector3(3,1.5,-8))
	await fixture.ticks(2)
	p.fire_weapon()
	p._step_projectiles(.04)
	moving.position.x=0.35
	moving.force_update_transform()
	await fixture.ticks(1)
	resolve(p)
	check(moving.hits==1,"A target entering the already released bolt path is hit")
	p = stationary(Fixture.MAGE)
	var near := fixture.target(Vector3(.06,1.5,-.42))
	await fixture.ticks(2)
	p.fire_weapon()
	check(near.hits==0,"Near target intact at launch")
	p._step_projectiles(STEP)
	check(near.hits==1,"Near target hit on first step")
	p = stationary(Fixture.MAGE)
	main = fixture.target(Vector3(0,1.5,-10))
	await fixture.ticks(2)
	p.apply_doping("TITAN_HEART")
	p.fire_weapon(true)
	p.clear_doping()
	var lateral: float = p.velocity.x
	resolve(p)
	packet = p.presentation.last_attack
	check(is_equal_approx(packet.width,1.2) and is_equal_approx(packet.blasts[0].radius,6.6),"Condensed Titan retains its launch diameter and radius")
	check(main.hits==1 and is_equal_approx(main.damage,float(p.profile.damage)*1.5) and is_equal_approx(p.velocity.x,lateral),"Titan damage and special recoil applied exactly once")
	records.titan_special = {"width":packet.width,"radius":packet.blasts[0].radius,"output":packet.output_scale}


func trait_cases() -> void:
	var ssr := ""
	for id in fixture.economy.chronicle.catalog:
		var entry: Dictionary = fixture.economy.chronicle.catalog[id]
		if entry.weapon=="staff" and entry.rarity=="SSR": ssr=id
	var p = stationary(ssr)
	var target := fixture.target(Vector3(0,1.5,-20),100000)
	await fixture.ticks(2)
	for i in 6: Fixture.fire_and_resolve(p)
	check(p.trait_ready,"Six real hits prepare the SSR")
	var events := []
	p.attack_resolved.connect(func(hit): events.append(hit))
	p.aim.y = .7
	p.fire_weapon()
	p.aim.y = 0
	p.fire_weapon()
	check(not p.trait_active_left and events.is_empty(),"No charge consumption or resolution at emission")
	resolve(p)
	check(events.size()==2 and p.trait_ready and p.trait_active_left==0 and target.hits==7,"A miss releases the only reservation, an unreserved hit cannot steal it")
	events.clear()
	p.fire_weapon()
	p.fire_weapon()
	var impulse: float = p.velocity.x
	resolve(p)
	check(events.size()==2 and is_equal_approx(events[0].trait_bonus,.6) and events[1].trait_bonus==0 and is_equal_approx(p.trait_active_left,4.0),"Only first reserved hit starts a four-second awakening")
	check(p.velocity.x==impulse,"Delayed AoE resolution never reapplies recoil")
	p.fire_weapon()
	p._step_traits(4.0)
	resolve(p)
	check(is_equal_approx(p.presentation.last_attack.trait_bonus,.6) and p.trait_active_left==0,"Awakened release keeps its bonus in flight after expiration")
	p.fire_weapon()
	p._fail("health")
	p.revive_fate({"health":1.0,"buffs":{}},50)
	check(p.projectiles.is_empty() and not p.trait_ready and p.trait_active_left==0,"No pending bolt or charge crosses a death or Fate revival")
	for i in 15: p.fire_weapon()
	check(p.projectiles.size()==15,"Decorative effect cap cannot discard live bolts")
	p.start_run(p.profile)
	check(p.projectiles.is_empty(),"Restart clears all live bolts")


func core_case() -> void:
	var p = stationary(Fixture.MAGE)
	var h := preload("res://scripts/level/tunnel_hazard.gd").new()
	h.kind = "occluder"
	h.position = Vector3(0,1.8,-13)
	fixture.world.add_child(h)
	h.hp = 10000
	await fixture.ticks(2)
	var direction: Vector3 = (p.global_position+Vector3.UP*1.55).direction_to(h.laser.crystal.global_position)
	p.aim = Vector2(asin(direction.y),atan2(-direction.x,-direction.z))
	Fixture.fire_and_resolve(p)
	var packet: Dictionary = p.presentation.last_attack
	var base := float(p.profile.damage)*preload("res://scripts/core/character_catalog.gd").matchup(p.profile,"ember","occluder")
	check(packet.contacts.size()==1 and packet.contacts[0].region=="core" and is_equal_approx(10000-h.hp,base*1.5),"Exposed authored crystal takes exactly one direct 1.5x hit")
	records.core = {"contacts":packet.contacts.size(),"ratio":(10000-h.hp)/base}


func special_case() -> void:
	fixture.make_world(100)
	var p := fixture.spawn(fixture.economy.profile_for(Fixture.MAGE),100)
	p.tilt_acceleration = 0.0
	var target := fixture.target(Vector3(0,1.5,-16))
	await fixture.ticks(2)
	Input.action_press("special")
	await fixture.ticks(10)
	check(p.special_shots==0 and target.hits==0,"RMB charges across ten physics ticks")
	await fixture.ticks(1)
	Input.action_release("special")
	check(p.special_shots==1 and is_equal_approx(p.special_left,6.0) and target.hits==0,"Eleventh tick releases one condensed bolt and starts the six-second cooldown")
	await fixture.ticks(30)
	var packet: Dictionary = p.presentation.last_attack
	check(target.hits==1 and is_equal_approx(packet.width,.4) and is_equal_approx(packet.blasts[0].radius,2.2) and is_equal_approx(target.damage,float(p.profile.damage)*1.5),"RMB reaches target with the approved damage and radius")
	records.special = {"release_tick":11,"width":packet.width,"radius":packet.blasts[0].radius}


func laser_clock() -> void:
	var p = stationary(Fixture.MAGE)
	var h := preload("res://scripts/level/tunnel_hazard.gd").new()
	h.kind = "occluder"
	h.position = Vector3(0,1.8,-18)
	h.runner = p
	fixture.world.add_child(h)
	var previous: float = h._attack_left
	var shots: Array[int] = []
	var first_warning := 0
	var first_lock := 0
	for tick in range(1,226):
		await fixture.ticks(1)
		if first_warning==0 and h._attack_left<=.400001: first_warning=tick
		if first_lock==0 and h.laser.locked: first_lock=tick
		if h._attack_left>previous: shots.append(tick)
		previous=h._attack_left
	check(shots.size()==2 and shots[1]-shots[0]==132,"Two emissions 132 physics ticks apart")
	check(not shots.is_empty() and shots[0]-first_warning==24 and shots[0]-first_lock==12,"24 warning ticks, last 12 fixed")
	records.laser_clock={"emissions":shots,"warning":first_warning,"lock":first_lock}
	fixture.cleanup_world()


func laser_case(kind: String) -> void:
	fixture.make_world(100)
	var player := fixture.spawn(fixture.economy.profile_for(Fixture.MAGE),100)
	player.tilt_acceleration = 0.0
	var enemy := preload("res://scripts/level/tunnel_hazard.gd").new()
	enemy.kind = "occluder"
	enemy.position = Vector3(0,1.8,-25)
	enemy.runner = player
	fixture.world.add_child(enemy)
	if kind == "cover":
		var wall := fixture.target(Vector3(0,1.4,-19))
		wall.collision_layer = 1
		wall.scale = Vector3(3,3,.10)
	var before := player.health
	await fixture.ticks(68)
	var key := "strafe_left" if kind == "left" else "strafe_right"
	if kind in ["left","right"]: Input.action_press(key)
	await fixture.ticks(11)
	if kind == "late": Input.action_press(key)
	var locked: Vector3 = enemy.laser.direction
	await fixture.ticks(9)
	check(enemy.laser.locked and enemy.laser.direction.is_equal_approx(locked),"World direction stays locked: "+kind)
	await fixture.ticks(3)
	Input.action_release(key)
	records["laser_"+kind] = {"damage":before-player.health,"x":player.position.x}
	check(is_equal_approx(before-player.health,4.0 if kind in ["stay","late"] else 0.0), "Occluder last 0.2s lock: "+kind)
	fixture.cleanup_world()


func snapshot(tag: String) -> void:
	get_tree().paused = true
	await RenderingServer.frame_post_draw
	JavaScriptBridge.eval("window.__ce03Frame="+JSON.stringify(tag))
	var deadline := Time.get_ticks_msec()+18000
	while str(JavaScriptBridge.eval("window.__ce03Ack || ''")) != tag and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	check(Time.get_ticks_msec()<deadline,"Captured "+tag)
	get_tree().paused = false


func render_course(mode: String) -> void:
	var level = preload("res://scenes/main.tscn").instantiate()
	level.auto_start = false
	level.spawn_seed_override = 260816
	get_tree().root.add_child(level)
	var session := Economy.new("user://ce03-render.json")
	session.begin_draft()
	session.selected = "mage_sky_assault"
	var ui = level.get_node("UI")
	ui.open_lobby(session)
	ui.start_selected()
	var p = level.player
	level._spawn_hazard("occluder",0.0,25.0 if mode=="laser" else 14.0,"abyss")
	var h = level.hazards.get_child(-1)
	h.runner = p
	h.hp = 10000
	h.max_hp = h.hp
	if mode == "haste": p.apply_doping("HASTE_ELIXIR")
	if mode == "titan": p.apply_doping("TITAN_HEART")
	await fixture.ticks(3)
	if mode == "laser":
		h._attack_left = .65
		while h._attack_left>.39: await fixture.ticks(1)
		var hp: float = p.health
		await snapshot("laser-track")
		Input.action_press("strafe_right")
		while not h.laser.locked: await fixture.ticks(1)
		var fixed: Vector3 = h.laser.direction
		await snapshot("laser-lock")
		while h._attack_left<1.0: await fixture.ticks(1)
		Input.action_release("strafe_right")
		await snapshot("laser-dodge")
		check(p.health==hp and h.laser.direction.is_equal_approx(fixed),"Visible laser, actual dodge")
		records.laser={"damage":hp-p.health,"x":p.position.x}
		level.queue_free()
		await fixture.ticks(2)
		return
	# Fixed sightline for this encounter; the camera never tracks the target after release.
	var aim_from: Vector3 = p.global_position+Vector3.UP*1.55
	var dir: Vector3 = aim_from.direction_to(h.laser.crystal.global_position)
	p.aim = Vector2(asin(dir.y),atan2(-dir.x,-dir.z))
	var key := "special" if mode=="titan" else "fire"
	Input.action_press(key)
	for _tick in 16:
		await fixture.ticks(1)
		if not p.projectiles.is_empty(): break
	Input.action_release(key)
	check(not p.projectiles.is_empty() and h.hp==10000,"Visible cast has not hit yet "+mode)
	if p.projectiles.is_empty(): return
	var path := []
	for index in 3:
		if not p.projectiles.is_empty(): path.append(p.projectiles[0].global_position.z)
		ui.hud.refresh()
		await snapshot(mode+"-flight"+str(index))
		await fixture.ticks(1)
	check(path.size()==3 and path[0]>path[1] and path[1]>path[2],"Three distinct flight positions "+mode)
	if mode == "titan": p.apply_doping("INVINCIBLE_STAR")
	for _tick in 35:
		if p.projectiles.is_empty(): break
		await fixture.ticks(1)
	ui.hud.refresh()
	await snapshot(mode+"-impact")
	var result: Dictionary = p.presentation.last_attack
	check(result.get("hit",false) and h.hp<10000,"Visible staff impact "+mode)
	if mode=="titan": check(p.presentation.body.visible,"Projectile reaches its target in TPS")
	records[mode] = {"z":path,"contacts":result.get("contacts",[]).size(),"hp_lost":10000-h.hp,"radius":result.blasts[0].radius if not result.get("blasts",[]).is_empty() else 0,"tps":p.presentation.body.visible}
	if mode != "titan":
		# Measure one second of real held fire while the runner is moving.
		var before: int = p.shots
		Input.action_press("fire")
		await fixture.ticks(60)
		Input.action_release("fire")
		records[mode].held_shots = p.shots-before
	if mode == "titan": return
	level.queue_free()
	await fixture.ticks(2)


func run() -> void:
	if OS.has_feature("web"):
		fixture.tree = get_tree()
		for mode in ["base","haste","laser","titan"]: await render_course(mode)
		if records.has("haste") and records.has("base"):
			check(records.haste.held_shots>records.base.held_shots,"Haste produces additional actual shots")
		JavaScriptBridge.eval("window.__ce03Result="+JSON.stringify({"cases":records,"failures":Array(failures)}))
		return
	await verify()
	print("CE03_COMPLETE ",JSON.stringify({"checks":checks,"cases":records,"failures":Array(failures)}))
	for failure in failures: push_error(failure)
	get_tree().quit(0 if failures.is_empty() else 1)
