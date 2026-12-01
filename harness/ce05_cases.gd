extends Node

const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const Hazard := preload("res://scripts/level/tunnel_hazard.gd")
const Catalog := preload("res://scripts/core/character_catalog.gd")
const BASE := "wanderer_ember_assault"
const SSR := "wanderer_radiance_assault"
const HIDDEN := "wanderer_abyss_gale"
var fixture := Fixture.new()
var failures: PackedStringArray = []
var records := {}
var checks := 0
var standalone := true


func _ready() -> void:
	if standalone: run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)


func runner(id: String = BASE):
	fixture.make_world(100)
	var p := fixture.spawn(fixture.economy.profile_for(id),100)
	p.set_physics_process(false)
	return p


func wall(parent: Node3D, at: Vector3, size: Vector3) -> void:
	var body := StaticBody3D.new()
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	collider.shape = box
	body.add_child(collider)
	body.position = at
	parent.add_child(body)


func layout(special: bool) -> void:
	var p = runner()
	var width := .8 if special else .2
	var targets := []
	for at in [Vector2(0,-8),Vector2(0,-8),Vector2(.12,-17),Vector2(.62,-20),Vector2(.701,-22),Vector2(0,-55.31)]:
		targets.append(fixture.target(Vector3(at.x,1.55,at.y)))
	var narrow_cover := fixture.target(Vector3(-.59,1.55,-25))
	wall(fixture.world,Vector3(-.53,1.55,-19),Vector3(.49,4,.012))
	await fixture.ticks(2)
	var before: Vector3 = p.global_position
	p.fire_weapon(special)
	var packet: Dictionary = p.presentation.last_attack
	var counts := []
	var loss := []
	for t in targets:
		counts.append(t.hits)
		loss.append(10000.0-t.hp)
	var expected := [1,1,1,1 if special else 0,0,0]
	check(counts==expected,"Distinct overlapping owners hit once, full width and 55m cutoff "+str(counts))
	check(narrow_cover.hits==0,"Cover across only the outer lane blocks a graze")
	check(is_equal_approx(packet.width,width) and is_equal_approx(packet.origin.distance_to(packet.end),55.0),"Full cross section and reach")
	check(p.global_position==before and p.shots+p.special_shots==1,"One emission, no teleport")
	for index in targets.size():
		var expected_damage: float = expected[index]*p.profile.damage*(1.5 if special else 1.0)
		check(absf(loss[index]-expected_damage)<.001,"Actual neutral HP loss at target "+str(index))
	var axis_error := 0.0
	for point in packet.route: axis_error=maxf(axis_error,Vector3(point-packet.origin).cross(packet.direction).length())
	check(axis_error<.0001,"Path stays on reticle axis")
	if special:
		var graze: Dictionary = packet.contacts.back()
		check(graze.get("grazed",false) and absf(graze.point.x-.36)<.06,"Real off-axis contact on the surface")
	else:
		check(p.trait_hits==1,"Multiple victims charge just one primary")
	records["cut" if special else "beam"]={"hits":counts,"hp_lost":loss,"side_wall_hp":narrow_cover.damage,"axis_error_m":axis_error,"width_m":packet.width,"reach_m":packet.origin.distance_to(packet.end),"recoil":packet.recoil_impulse}


func cover_case(special: bool, titan: bool) -> void:
	var p = runner()
	if titan: p.apply_doping("TITAN_HEART")
	var front := fixture.target(Vector3(0,1.55,-9))
	var overlap := fixture.target(front.position)
	var rear := fixture.target(Vector3(0,1.55,-11))
	wall(fixture.world,Vector3(0,1.55,-10),Vector3(3,4,.012))
	await fixture.ticks(2)
	p.fire_weapon(special)
	var packet: Dictionary = p.presentation.last_attack
	check(packet.wall and absf(packet.origin.distance_to(packet.end)-9.994)<.002,"Path ends at 12mm wall")
	check(front.hits==1 and overlap.hits==1 and rear.damage==0,"Direct plus blast never duplicate or bleed across cover")
	check(is_equal_approx(front.damage,float(p.profile.damage)*(1.5 if special else 1.0)),"Titan leaves per-target output unchanged")
	check(is_equal_approx(packet.width,(.8 if special else .2)*(3 if titan else 1)),"Titan width")
	if titan: check(packet.blasts.size()==1 and is_equal_approx(packet.blasts[0].radius,7.5),"One first-contact burst")
	records["wall_%s_%s"%[str(special),str(titan)]]=[front.hits,overlap.hits,rear.damage,packet.origin.distance_to(packet.end)]


func shield_case(open: bool, special: bool) -> void:
	var p = runner()
	var h := Hazard.new()
	h.kind="armored"
	h.position=Vector3(0,1.7,-10)
	fixture.world.add_child(h)
	h.set_physics_process(false)
	if open:
		h.guard.state="open"
		h.guard._pose()
	var part: Node3D = h.guard.core if open else h.guard.plate
	var dir := (Vector3(p.global_position)+Vector3.UP*1.55).direction_to(part.global_position)
	p.aim=Vector2(asin(dir.y),atan2(-dir.x,-dir.z))
	await fixture.ticks(2)
	var hp := h.hp
	p.fire_weapon(special)
	var packet: Dictionary=p.presentation.last_attack
	var neutral := float(p.profile.damage)*Catalog.matchup(p.profile,"ember","armored")*(1.5 if special else 1.0)
	check(packet.contacts.size()==1 and packet.contacts[0].region==("core" if open else "guard"),"One foremost aimed armor region")
	check(absf((hp-h.hp)/neutral-(1.5 if open else .6))<.001,"Real shield/core HP ratio")


func crowded_line(special: bool) -> void:
	var p=runner()
	var group := []
	for i in 132: group.append(fixture.target(Vector3(0,1.55,-14)))
	await fixture.ticks(2)
	p.fire_weapon(special)
	check(group.all(func(t): return t.hits==1) and p.presentation.last_attack.contacts.size()==132,"Piercing continues past one physics query page")
	records["stack_cut" if special else "stack_beam"]=p.presentation.last_attack.contacts.size()


func titan_limit(special: bool) -> void:
	var p=runner()
	p.apply_doping("TITAN_HEART")
	var front:=fixture.target(Vector3(0,1.55,-54.5))
	var side:=fixture.target(Vector3(2.0,1.55,-54.5))
	var far_target:=fixture.target(Vector3(0,1.55,-55.35))
	var beyond_blast:=fixture.target(Vector3(8.1,1.55,-54.5))
	await fixture.ticks(2)
	p.fire_weapon(special)
	check(front.hits==1 and side.hits==1 and far_target.damage==0 and beyond_blast.damage==0,"Titan connects nearby splash once and stops at the 55m end plane and blast rim")


func fringe_weakpoint() -> void:
	var p=runner()
	var owner:=fixture.target(Vector3(.52,1.55,-12))
	owner.set_meta("hunter_regions",true)
	var area:=Area3D.new()
	area.collision_layer=8
	area.collision_mask=0
	area.set_meta("hit_owner",owner)
	area.set_meta("hit_region","head")
	var shape:=CollisionShape3D.new()
	var box:=BoxShape3D.new()
	box.size=Vector3(.40,.55,.65)
	shape.shape=box
	area.add_child(shape)
	owner.add_child(area)
	owner.rotation.y=.35
	await fixture.ticks(2)
	p.fire_weapon(true)
	var shot: Dictionary=p.presentation.last_attack
	check(owner.hits==1 and is_equal_approx(owner.damage,1.5*float(p.profile.damage)) and shot.contacts[0].grazed and shot.contacts[0].region=="body","Rotated weakpoint clipped by the outer lip gets one ordinary cut")
	var pt: Vector3=shape.to_local(shot.contacts[0].point) if not shot.contacts.is_empty() else Vector3.INF
	check(pt.abs().is_equal_approx(pt.abs().min(box.size*.5)) and absf(shot.contacts[0].point.x)<=.40001,"Grazing contact lies on actual oriented box inside the cut")


func arm_hidden(p) -> void:
	for i in 2:
		p.position.x=p.bridge_width*.5
		p.velocity.x=1.0
		check(p.try_shift(),"Unprotected edge clutch")
	check(p.trait_hits==2 and p.trait_ready,"Two real clutches prime the hidden shot")


func empowerment(id: String) -> void:
	var p=runner(id)
	var first := fixture.target(Vector3(0,1.55,-11),100000)
	var second := fixture.target(first.position,100000)
	await fixture.ticks(2)
	if id==HIDDEN: arm_hidden(p)
	else:
		for i in 6: p.fire_weapon()
		check(p.trait_ready,"Six confirmed primary hits prime SSR")
	var before := [first.damage,second.damage,p.velocity.x]
	p.fire_weapon()
	var packet: Dictionary = p.presentation.last_attack
	var bonus := 1.0 if id==HIDDEN else .6
	check(is_equal_approx(packet.trait_bonus,bonus) and packet.contacts.size()==2,"One enhanced shot for two bodies")
	for i in 2:
		check(is_equal_approx([first,second][i].damage-float(before[i]),float(p.profile.damage)*(1+bonus)),"Enhanced cap per victim")
	check(absf(float(p.velocity.x)-float(before[2])-packet.recoil_impulse)<.00001,"One physical recoil for both contacts")


func verify() -> PackedStringArray:
	fixture.tree=get_tree()
	fixture.economy=Economy.new("user://ce05-check.json")
	for special in [false,true]:
		await layout(special)
		await crowded_line(special)
		await titan_limit(special)
		for titan in [false,true]: await cover_case(special,titan)
		for open in [false,true]: await shield_case(open,special)
	await fringe_weakpoint()
	await empowerment(SSR)
	await empowerment(HIDDEN)
	var p=runner()
	p.set_physics_process(true)
	await fixture.ticks(2)
	check(p.try_special(),"RMB starts preparation")
	await fixture.ticks(8)
	check(p.special_shots==0,"No cut before nine physics ticks")
	await fixture.ticks(1)
	check(p.special_shots==1 and is_equal_approx(p.special_left,5.0) and not p.try_special(),"Ninth tick commits and starts a five-second cooldown")
	check(p.sfx.shot_voices.back().clip=="rift_cut","RMB emits its own split sound")
	await fixture.ticks(1)
	p.fire_weapon()
	check(p.sfx.shot_voices.back().clip=="rift","LMB keeps its thin pulse")
	fixture.cleanup_world()
	return failures


func capture(tag: String, p) -> void:
	get_tree().paused=true
	await RenderingServer.frame_post_draw
	var visible_effects := 0
	if is_instance_valid(p.presentation.effects):
		for effect in p.presentation.effects.get_children():
			if effect.visible and effect.result.get("weapon")=="rift": visible_effects+=1
	records.frames[tag]={"active_rifts":visible_effects,"elapsed":p.elapsed,"tps":p.presentation.body.visible}
	JavaScriptBridge.eval("window.__ce05Frame="+JSON.stringify(tag))
	var deadline := Time.get_ticks_msec()+20000
	while str(JavaScriptBridge.eval("window.__ce05Ack || ''"))!=tag and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	check(Time.get_ticks_msec()<deadline,"Compositor captured "+tag)
	get_tree().paused=false


func render_course(mode: String) -> void:
	var level=preload("res://scenes/main.tscn").instantiate()
	level.auto_start=false
	level.spawn_seed_override=260816
	get_tree().root.add_child(level)
	var session:=Economy.new("user://ce05-render-"+mode+".json")
	session.begin_draft()
	if mode=="hidden":
		session.chronicle.data.hidden_discovered=true
		session.select_hidden_challenge()
	else: session.selected=SSR if mode=="awakened" else BASE
	var ui=level.get_node("UI")
	ui.open_lobby(session)
	ui.start_selected()
	var p=level.player
	level._spawn_hazard("armored",0.0,11.0,"ember")
	var shield=level.hazards.get_child(-1)
	shield.runner=p
	shield.hp=10000
	level._spawn_hazard("armored",.45,18.5,"sky")
	level.hazards.get_child(-1).runner=p
	level._spawn_hazard("occluder",4.6,14.0,"abyss")
	var flier=level.hazards.get_child(-1)
	flier.runner=p
	if mode=="cover":
		var size:=Vector3(1.4,2.0,.9)
		wall(level,Vector3(0,1,-8),size)
		level._asset(level,"res://assets/prop/pillar.glb",Vector3(0,0,-8),size)
	await fixture.ticks(2)
	if mode=="awakened":
		p.set_physics_process(false)
		for i in 6:
			p.fire_weapon()
			await fixture.ticks(ceili(p.attack_interval*60))
		p.set_physics_process(true)
		check(p.trait_ready,"SSR armed by six actual impacts")
	if mode=="hidden":
		arm_hidden(p)
		await fixture.ticks(15)
		p._present(0)
		# Set the test sightline once against the actual over-shoulder camera.
		var sight: Vector3=p.camera.global_position.direction_to(shield.guard.plate.global_position)
		p.aim=Vector2(asin(sight.y)+.16,atan2(-sight.x,-sight.z))
	flier._attack_left=.44
	await fixture.ticks(4)
	ui.hud.refresh()
	await capture(mode+"-before",p)
	var key: String="special" if mode in ["cut","cover"] else "fire"
	if key=="fire": await fixture.ticks(8)
	var hp: float=shield.hp
	var flier_hp: float=flier.hp
	Input.action_press(key)
	var packet: Dictionary=await p.attack_resolved
	Input.action_release(key)
	ui.hud.refresh()
	await capture(mode+"-release",p)
	check(ui.hud.visible and records.frames[mode+"-release"].active_rifts>0,"HUD-on release and on-screen rift "+mode)
	if mode=="cover":
		check(packet.wall and packet.contacts.is_empty() and shield.hp==hp and absf(packet.end.z+7.55)<.003,"The visible pillar stops the cut at its front and preserves both shield bearers")
	else: check(shield.hp<hp,"Actual shield HP loss "+mode)
	check(flier.hp==flier_hp,"Off-axis flier remains unharmed "+mode)
	check(flier.laser.guide.visible,"Enemy sightline still active "+mode)
	var bonus: float=packet.trait_bonus
	check(is_equal_approx(bonus,1.0 if mode=="hidden" else (.6 if mode=="awakened" else 0.0)),"Earned output during capture "+mode)
	records[mode]={"hp_lost":hp-shield.hp,"off_axis_hp_lost":flier_hp-flier.hp,"end_z":packet.end.z,"hits":packet.contacts.size(),"width":packet.width,"trait_bonus":bonus,"tps":p.presentation.body.visible,"enemy_guide":flier.laser.guide.visible}
	for i in 24:
		await get_tree().process_frame
		if not p.presentation.effects.get_children().any(func(effect): return effect.visible and effect.result.get("weapon")=="rift"): break
	await capture(mode+"-clear",p)
	check(records.frames[mode+"-clear"].active_rifts==0,"World afterimage expires "+mode)
	if mode=="hidden": return
	level.queue_free()
	await fixture.ticks(2)


func run() -> void:
	if OS.has_feature("web"):
		fixture.tree=get_tree()
		records.frames={}
		for mode in ["beam","cut","cover","awakened","hidden"]: await render_course(mode)
		JavaScriptBridge.eval("window.__ce05Result="+JSON.stringify({"cases":records,"failures":Array(failures)}))
		return
	await verify()
	print("CE05_COMPLETE ",JSON.stringify({"checks":checks,"cases":records,"failures":Array(failures)}))
	for failure in failures: push_error(failure)
	get_tree().quit(0 if failures.is_empty() else 1)
