extends RefCounted

const Course := preload("res://scenes/main.tscn")
const Economy := preload("res://scripts/core/economy_service.gd")
const Fixture := preload("res://harness/runner_smoke.gd")
const Hazard := preload("res://scripts/level/tunnel_hazard.gd")
const Parts := preload("res://scripts/ui/ui_parts.gd")
const IDS := ["knight_ember_assault","mage_radiance_gale","hunter_sky_gale","bomber_ember_guard",Economy.HIDDEN_ID]
var tree: SceneTree
var f := Fixture.new()
var failures: PackedStringArray = []
var records := []
var captures := []
var directory: String
var render := false
var course
var ui
var p
var context := ""

func check(ok: bool, message: String) -> void:
	if not ok: failures.append("RARITY-04 " + context + ": " + message)

func paint(count: int = 2) -> void:
	for i in count: await tree.process_frame

func capture(name: String) -> void:
	if not render: return
	await RenderingServer.frame_post_draw
	captures.append({"name":name,"image":tree.root.get_texture().get_image()})

func click(button: Button) -> void:
	var error: String = await preload("res://harness/native_input.gd").click(tree,button)
	check(error.is_empty(),error)

func run(scene_tree: SceneTree, native: bool = false) -> PackedStringArray:
	if native and not preload("res://harness/native_input.gd").require_isolated_desktop(scene_tree):
		return PackedStringArray(["Desktop input is not isolated"])
	tree = scene_tree
	f.tree = tree
	f.make_world(12.0)
	f.cleanup_world()
	render = native
	directory = "user://rarity-04-%d" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(directory)
	if render:
		check(DisplayServer.get_name() != "headless", "Native renderer required")
		tree.root.size = Vector2i(1280,720)
		tree.root.always_on_top = true
		tree.root.grab_focus()
	for index in IDS.size():
		await check_profile(index)
	# The same synthesis path remains bounded, and the ordinary chime resets its pitch.
	var audio := preload("res://scripts/audio/sfx_gen.gd").new()
	tree.root.add_child(audio)
	var tones := []
	for rank in range(1,6):
		audio.play_rarity(rank,"reveal")
		tones.append(audio.chime_pitch)
		for sample in audio.render_frames(10000):
			check(is_finite(sample.x) and absf(sample.x)<=0.8,"bounded rarity synthesis")
	audio.play_chime()
	check(audio.chime_pitch==1.0 and audio.chime_gain==1.0,"ordinary chime remains unchanged")
	check(tones == [0.75,0.9,1.05,1.2,1.4],"five actual tier pitches")
	audio.free()
	await paint(3)
	var folder := "res://build/validation/rarity-04"
	DirAccess.make_dir_recursive_absolute(folder)
	for shot in captures:
		check(shot.image.save_png(folder.path_join(shot.name+".png"))==OK,"capture saved")
	var count := captures.size()
	captures.clear()
	FileAccess.open(folder.path_join("native.json" if render else "ui.json"),FileAccess.WRITE).store_string(JSON.stringify({"completed":failures.is_empty(),"failures":failures,"native":render,"captures":count,"records":records,"tones":tones},"  ",true,true))
	for file in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	print("RARITY-04 %s COMPLETE: 5 tiers/weapons, real hit-ready/active/spent/end, hidden redaction, result rewards, bounded cues; %d captures, %d failures" % ["NATIVE" if render else "HEADLESS",count,failures.size()])
	return failures

func check_profile(index: int) -> void:
	context = IDS[index]
	print("RARITY-04 profile ", context)
	var session := Economy.new(directory.path_join("profile%d.json"%index))
	session.rng.seed = 260804+index
	course = Course.instantiate()
	course.auto_start = false
	course.spawn_seed_override = 260816
	tree.root.add_child(course)
	ui = course.get_node("UI")
	ui.open_lobby(session)
	await paint(5)
	var hidden_cell: Button = ui.lobby.cells[Economy.HIDDEN_ID]
	check(hidden_cell.disabled and hidden_cell.text=="미확인\n???" and hidden_cell.tooltip_text=="미확인 인물" and hidden_cell.get_child(0).rank==0,"undiscovered grid leaks no rank/identity")
	if index == 0:
		session.selected = Economy.HIDDEN_ID
		ui.lobby.refresh()
		check(ui.lobby.start_button.disabled and ui.lobby.preview.identity=="" and ui.lobby.rarity_label.text=="" and ui.lobby.trait_label.text=="","direct concealed selection is redacted")
		await capture("hidden-redacted")
		session.select_mode("random")
		ui.lobby.refresh()
		await paint()
		var old_id: String = session.selected
		if render: await click(ui.lobby.reroll_button)
		else: ui.lobby.reroll_button.pressed.emit()
		check(session.rerolls_left==2 and session.selected!=old_id,"actual reroll changes candidate once")
		if render: check(ui.audio.unlocked and AudioServer.get_driver_name()!="Dummy","GUI click unlocks native audio")
	var id: String = IDS[index]
	if id == Economy.HIDDEN_ID:
		session.chronicle.data.hidden_discovered = true # Access-state fixture; RARITY-03 tests discovery physics.
		check(session.select_hidden_challenge()==OK,"known hidden challenge selection")
	else: session.selected = id
	ui.lobby.refresh()
	var profile: Dictionary = session.profile_for(id)
	var tier: String = profile.rarity
	var rank := Parts.rarity_rank(tier)
	var before := session.chronicle.data.duplicate(true)
	var rng_state := session.rng.state
	var cue_count: int = ui.audio.rarity_calls
	for repeat in 12: ui.lobby.refresh()
	check(ui.audio.rarity_calls==cue_count and session.chronicle.data==before and session.rng.state==rng_state,"refresh changes neither draw/save nor repeated reveal audio")
	check(ui.lobby.rarity_label.text.contains(tier) and ui.lobby.trait_label.text.contains(Parts.trait_text(tier)),"card reports true rarity and canonical trait")
	var avatar = ui.lobby.preview.avatar
	check(avatar.rarity_rank==rank and avatar.rank_marks.get_child_count()==rank and avatar.display_profile.element==profile.element,"lobby reuses actual appearance plus matching ordinal marks")
	await paint(24 if render else 2)
	check(ui.lobby.start_button.get_global_rect().end.y<=ui.root_control.size.y+1,"rarity card keeps START inside viewport")
	check(ui.lobby.card_scroll.get_global_rect().encloses(ui.lobby.trait_label.get_global_rect()),"complete trait text above fixed buttons")
	check(ui.lobby.card_scroll.get_global_rect().encloses(ui.lobby.reward.get_global_rect()),"passive reward visible without scrolling")
	await capture("lobby-"+tier)
	ui.lobby.start_button.pressed.emit()
	await f.ticks(1)
	p = course.player
	if p == null:
		check(false,"START failed: "+ui.lobby.error_label.text)
		course.free(); course=null; ui=null
		return
	p.set_physics_process(false)
	course.set_physics_process(false)
	p.position = Vector3(0,0.03,-200)
	p.velocity = Vector3.ZERO
	p.aim = Vector2.ZERO
	p.elapsed = 8.0
	p.sync_tunnel(12.0,0.0)
	for enemy in course.hazards.get_children(): enemy.free()
	var target := Hazard.new()
	target.kind = "armored" if index==3 else "occluder"
	target.tunnel = course
	course.hazards.add_child(target)
	target.position = Vector3(0,target.height*0.5,p.position.z-(1.5 if index==0 else 9.0))
	target.hp = 1000000
	target.set_physics_process(false)
	await f.ticks(2)
	ui.hud.refresh()
	check(ui.hud.trait_icon.rank==rank and ui.hud.trait_icon.accessibility_name.contains(tier) and ui.hud.trait_phase=="charging","HUD initial identity and charge")
	var body = p.presentation.body.get_node("Model")
	check(body.rarity_rank==rank and body.rank_marks.get_child_count()==rank and body.armor_path==avatar.armor_path,"TPS/lobby geometry contract")
	await paint()
	var rect: Rect2 = ui.hud.trait_icon.get_global_rect()
	check(rect.position.x>=ui.hud.size.x*.70 and rect.end.x<ui.hud.size.x and rect.position.y>=ui.hud.size.y*.85,"trait panel outside central aim/bridge region")
	await capture("hud-"+tier+"-charge")
	if tier=="SSSR":
		for i in 2:
			p.position.x = p.bridge_width*0.5+0.02
			p.velocity.x = 1.0
			p._update_edge()
			p.fall_elapsed = 0.1
			check(p.try_shift(),"SSSR actual clutch charge")
		p.third_person_left = 0
	else:
		for shot in int(Economy.Chronicle.Catalog.RARITY_TRAITS[tier].hits): Fixture.fire_and_resolve(p)
		if tier=="SR":
			check(p.try_special(),"SR actual special preparation")
			for tick in 11:
				p._physics_process(1.0/60.0)
				await f.ticks(1)
	ui.hud.refresh()
	check(p.trait_ready and ui.hud.trait_phase=="ready","valid actions become ready once")
	check(ui.hud.trait_icon.phase=="ready" and ui.hud.trait_icon.accessibility_description.contains("100" if tier=="SSSR" else str(roundi(Economy.Chronicle.Catalog.RARITY_TRAITS[tier].bonus*100))),"ready bonus uses actual charge")
	cue_count = ui.audio.rarity_calls
	var on_lane := target.position
	target.position.x += 60.0
	await f.ticks(2)
	Fixture.fire_and_resolve(p)
	check(not p.presentation.last_attack.hit,"empty collision query is a real miss")
	target.position = on_lane
	await f.ticks(2)
	p.flip_state = "AIRBORNE"
	var shots: int = p.shots
	p.fire_weapon()
	p.flip_state = "READY"
	check(p.trait_ready and p.shots==shots and ui.audio.rarity_calls==cue_count,"miss and Alt block preserve readiness and cue count")
	for refresh in 30: ui.hud.refresh()
	check(ui.audio.rarity_calls==cue_count,"render polling cannot replay readiness sound")
	await paint(3)
	await capture("hud-"+tier+"-ready")
	p.third_person_left = 0.5
	p.presentation.animate(0.1,p.elapsed,p.aim,0.5,0,0)
	await paint(2)
	check(is_equal_approx(body.rank_material.emission_energy_multiplier,0.45),"ready mark emission is bounded")
	await capture("tps-"+tier+"-ready")
	p.third_person_left = 0
	p.presentation.animate(0.1,p.elapsed,p.aim,0,0,0)
	p.velocity = Vector3.ZERO
	var hp: float = target.hp
	Fixture.fire_and_resolve(p)
	var packet: Dictionary = p.presentation.last_attack.duplicate(true)
	check(ui.hud.mark_until>p.elapsed and ui.hud.mark in ["hit","armor","weakpoint","shatter"],"Actual enhanced contact flashes the reticle")
	check(packet.hit and packet.trait_bonus>0 and target.hp<hp,"feedback accompanies one real enhanced hit")
	check(ui.hud.trait_phase==("active" if tier=="SSR" else "charging"),"consume/active reflects gameplay")
	check(ui.audio.rarity_calls==cue_count+1,"one cue per enhanced shot/awakening, not per contact")
	for frame in 4:
		if frame in [0,1,3]: await capture("attack-"+tier+"-%d"%frame)
		await paint(1)
	if tier=="SSR":
		check(ui.hud.trait_icon.phase=="active" and ui.hud.trait_icon.accessibility_description.contains("ACTIVE"),"SSR explicit active state")
		p._step_traits(2.0); ui.hud.refresh()
		check(is_equal_approx(ui.hud.trait_icon.fill,0.5),"active bar reads physics seconds")
		await capture("hud-SSR-active-half")
		p._step_traits(2.0); ui.hud.refresh()
		check(ui.hud.trait_phase=="charging" and ui.hud.trait_icon.phase=="end","actual expiration is announced once")
		await capture("hud-SSR-end")
	else: check(ui.hud.trait_icon.phase=="spent","single enhanced hit is acknowledged")
	var preserved := [p.position,p.velocity,p.health,p.profile.duplicate(true),p.trait_hits,p.trait_ready,p.trait_active_left]
	for refresh in 30: ui.hud.refresh()
	check(preserved==[p.position,p.velocity,p.health,p.profile,p.trait_hits,p.trait_ready,p.trait_active_left],"feedback is read-only for gameplay")
	records.append({"tier":tier,"weapon":profile.weapon,"rank_marks":body.rank_marks.get_child_count(),"hud_rect":rect,"bonus":packet.trait_bonus,"contacts":packet.contacts.size(),"damage":hp-target.hp,"rarity_cues":ui.audio.rarity_calls,"voice_drops":ui.audio.voice_drops})
	if index in [0,4]: await check_results(session,index)
	else:
		p._fail("health")
		check(ui.state=="RESULT" and ui.result.identity_label.text.contains(tier) and ui.result.grade_label.text=="FAILED","failure keeps rarity distinct from result grade")
		if index==1: await capture("result-failure")
	course.free()
	course = null; ui = null; p = null
	await paint(8)

func check_results(session: Economy, index: int) -> void:
	# Real settlement and overlay with an endpoint fixture; full course stays in existing smoke.
	course.player.position = Vector3(0,0.03,-course.length+0.4)
	course.player.velocity = Vector3.ZERO
	course.player.falling = false
	course.player.elapsed = 180
	course.player.rescues = 0
	course.player.set_physics_process(true)
	course.set_physics_process(true)
	for tick in 60:
		await f.ticks(1)
		if ui.state=="RESULT": break
	check(course.status=="cleared" and session.last_result.new_unlock,"new reward settled")
	await paint(65 if render else 2)
	ui.result._animate_bonus(1.0)
	check(ui.result.identity_label.text.contains(session.character.rarity) and ui.result.grade_label.text==session.last_result.grade,"rarity separate from S-F run grade")
	check(is_equal_approx(session.last_result.bonus_delta,float(session.character.b0)) and ui.result.bonus_label.text.contains("%.3f"%session.last_result.bonus_delta),"original permanent reward, including Normal")
	check(ui.result.get_combined_minimum_size().x<=ui.root_control.size.x and ui.result.return_button.get_global_rect().end.y<=ui.root_control.size.y+1,"results fit viewport")
	if index==4: check(ui.result.heading.text=="[HIDDEN HALL OF FAME!]","hidden first registration has distinct heading")
	await capture("result-hidden-new" if index==4 else "result-Normal-new")
	var once := session.chronicle.data.duplicate(true)
	session.finish_run(true)
	check(session.chronicle.data==once,"render/result cannot repeat rewards")
	if index == 4:
		ui.result.card_button.pressed.emit()
		await paint()
		check(ui.lobby.preview.identity == Economy.HIDDEN_ID and ui.lobby.inspected_id == Economy.HIDDEN_ID and session.mode == "random" and session.selected != Economy.HIDDEN_ID and session.rerolls_left == 3, "Hidden first enrollment opens its owned card beside the ordinary next draw")
	else:
		ui.result.return_button.pressed.emit()
		await paint()
	if index==0:
		ui.lobby.cells[IDS[0]].pressed.emit()
		ui.lobby.deploy_button.pressed.emit()
		await f.ticks(1)
		course.player.position = Vector3(0,0.03,-course.length+0.4)
		course.player.elapsed = 180
		for tick in 60:
			await f.ticks(1)
			if ui.state=="RESULT": break
		check(session.last_result.exp_gained==100 and session.last_result.level_after==2 and session.last_result.exp_after==50,"HoF S +100 / Lv2 50/127 unchanged")
		await paint(85 if render else 2)
		ui.result._stop_animation()
		ui.result._animate_exp(100); ui.result._animate_bonus(1)
		await capture("result-Normal-HoF")
