extends Node

const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
var fixture := Fixture.new()
var level
var hud
var p
var guard
var frames := {}
var failures: PackedStringArray = []


func _ready() -> void:
	run.call_deferred()


func check(ok: bool, message: String) -> void:
	if not ok: failures.append(message)


func capture(tag: String) -> void:
	p._present(0)
	hud.refresh()
	get_tree().paused = true
	await RenderingServer.frame_post_draw
	var size_px: Vector2 = hud.size
	var bounds: Rect2 = hud.balance.get_global_rect()
	var edges := []
	var overlaps := 0
	for side in [-1,1]:
		var edge_points := []
		for step in range(1,166):
			var metres := step*.2
			var z: float = p.position.z-metres
			var x: float = side*level.width_at(-z)*0.5
			var point := Vector3(x,level.height_at(x),z)
			if p.camera.is_position_in_frustum(point):
				var projected: Vector2 = p.camera.unproject_position(point)
				edge_points.append([projected.x,projected.y])
				if bounds.grow(2).has_point(projected): overlaps += 1
		edges.append(edge_points)
	var protected := 0
	for point: Vector3 in [guard.global_position+Vector3.UP*1.4,Vector3(0,level.height_at(0),p.position.z-3.0)]:
		if p.camera.is_position_in_frustum(point):
			protected += 1
			check(not bounds.grow(2).has_point(p.camera.unproject_position(point)), "Target or forward landing area covered at "+tag)
	var telemetry = hud.find_child("Telemetry",true,false)
	frames[tag] = {"edge_overlaps":overlaps,"protected_points":protected,"debug":telemetry!=null and telemetry.visible,"tick":roundi(p.elapsed*60),"position":[p.position.x,p.position.y,p.position.z],"hp":p.health,"fall":p.falling,"edge":hud.balance.edge_side,"clutch":hud.clutch_prompt.visible,"hit":hud.hit_until>p.elapsed,"source":hud.incoming.x,"bounds":[bounds.position.x,bounds.position.y,bounds.size.x,bounds.size.y],"viewport":[size_px.x,size_px.y],"edges":edges}
	check(hud.is_visible_in_tree() and not bounds.has_point(size_px*0.5),"HUD and clear reticle at "+tag)
	JavaScriptBridge.eval("window.__ce07Frame="+JSON.stringify(tag))
	var deadline := Time.get_ticks_msec()+30000
	while str(JavaScriptBridge.eval("window.__ce07Ack || ''"))!=tag and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	check(Time.get_ticks_msec()<deadline,"Missing captured frame "+tag)
	get_tree().paused = false


func scene(kind: String, side: int) -> void:
	level = preload("res://scenes/main.tscn").instantiate()
	level.auto_start = false
	level.spawn_seed_override = 260816
	get_tree().root.add_child(level)
	var economy := Economy.new("user://ce07-hud.json")
	economy.rng.seed = 26404
	var ui = level.get_node("UI")
	ui.open_lobby(economy)
	ui.audio.unlock()
	ui.start_selected()
	hud = ui.hud
	p = level.player
	level._spawn_hazard("armored",0.25,19.0,"ember")
	guard = level.hazards.get_child(-1)
	await fixture.ticks(4)
	var hp_before: float = p.health
	var tag := kind if side==0 else kind+("-left" if side<0 else "-right")
	if kind=="walk" or kind=="cross":
		p.position.x = side*(p.bridge_width*.5-.07)
		p.position.y = p.floor_height(p.position.x)+.02
		p.force_update_transform()
	if kind=="laser" or kind=="cross":
		var shooter_side := -side if kind=="cross" else side
		level._spawn_hazard("occluder",shooter_side*2.5,11.0,"ember")
		var emitter = level.hazards.get_child(-1)
		emitter.runner = p
		emitter._attack_left = .04
		for tick in 60:
			await fixture.ticks(1)
			if p.health<hp_before: break
		emitter.runner = null
		check(is_equal_approx(hp_before-p.health,4.0) and int(hud.incoming.x)==shooter_side,"Real laser HP and source: "+tag)
	if kind=="walk" or kind=="cross":
		var action := "strafe_left" if side<0 else "strafe_right"
		if kind=="walk": Input.action_press(action)
		for tick in 40:
			if p.falling: break
			await fixture.ticks(1)
		if kind=="walk": Input.action_release(action)
		check(p.falling and p.fall_side==side and p.can_clutch(),"Real cliff departure and grace: "+tag)
	check((p.health<hp_before)==(kind in ["laser","cross"]),"No invented damage: "+tag)
	await capture(tag+"-first")
	await fixture.ticks(3)
	await capture(tag+"-next")
	if kind=="calm":
		hud.modulate.a = 0.0
		await capture("calm-world")
		hud.modulate.a = 1.0
	if kind=="laser":
		await fixture.ticks(26)
		await capture(tag+"-clear")
	if kind=="walk":
		while p.can_clutch() and p.active: await fixture.ticks(1)
		await capture(tag+"-expired")
	if kind!="cross" and "--debug-hud" not in OS.get_cmdline_user_args():
		level.queue_free()
		await fixture.ticks(2)


func run() -> void:
	fixture.tree = get_tree()
	await scene("calm",0)
	if "--debug-hud" not in OS.get_cmdline_user_args():
		for side in [-1,1]: await scene("laser",side)
		for side in [-1,1]: await scene("walk",side)
		await scene("cross",1)
	JavaScriptBridge.eval("window.__ce07Result="+JSON.stringify({"frames":frames,"failures":Array(failures)}))
