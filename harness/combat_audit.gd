extends SceneTree

const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const Catalog := preload("res://scripts/core/character_catalog.gd")
var fixture: Fixture
var rows := []
var tag := "candidate"
var raw_mismatch := {}
var directory := "user://combat-audit-%d" % OS.get_process_id()

class Probe extends Fixture.Target:
	var events := []
	var runner
	func receive_hit(amount: float, kind: String, contact: Dictionary = {}) -> Dictionary:
		var outcome := super.receive_hit(amount, kind, contact)
		if outcome.hp_lost > 0.0:
			events.append([runner.shots, runner.elapsed, amount, kind])
		return outcome

func _initialize() -> void:
	run.call_deferred()

func target(at: Vector3, runner, label: String) -> Probe:
	var body := Probe.new()
	body.hp = 200.0
	body.name = label
	body.position = at
	body.runner = runner
	body.collision_layer = 2
	body.collision_mask = 0
	body.set_meta("element", "radiance")
	body.set_meta("role", "armored" if label == "Armor" else "swarm")
	var collider := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(.6, 1.8, .6)
	collider.shape = shape
	body.add_child(collider)
	fixture.world.add_child(body)
	return body

func snapshot(p, victims: Array, times: Array) -> Dictionary:
	var hits := {}
	for victim in victims: hits[str(victim.name)] = {"hp": victim.hp, "events": victim.events}
	return {"shots": p.shots, "times": times, "hits": hits, "position": [p.position.x,p.position.y,p.position.z], "velocity": [p.velocity.x,p.velocity.y,p.velocity.z], "elapsed": p.elapsed, "doping": p.doping.duplicate(), "health": p.health}

func run() -> void:
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--record="): tag = argument.trim_prefix("--record=")
	if not tag.is_valid_identifier():
		push_error("Combat audit requires a valid identifier tag");quit(1);return
	var existed := FileAccess.file_exists("user://chronicle.json")
	var real_hash := FileAccess.get_sha256("user://chronicle.json") if existed else ""
	DirAccess.make_dir_recursive_absolute(directory)
	fixture = Fixture.new()
	fixture.tree = self
	fixture.economy = Economy.new(directory.path_join("save.json"))
	for base in Catalog.BASES:
		for scenario in ["empty","hit","wall","range","multiple","splash","titan","titan_wall","rapid","haste"]:
			fixture.make_world(200)
			var p = fixture.spawn(fixture.economy.profile_for(base.id + "_ember_assault"),200)
			# Preserve the pre-rarity baseline independently from the intentional trait bonuses.
			p._trait_rule = {}
			var timed: bool = scenario in ["rapid","haste"]
			p.set_physics_process(timed)
			var times := []
			p.fired.connect(func(_weapon): times.append(p.elapsed))
			var victims := []
			if scenario != "empty":
				var distance: float = float(p.profile.range)+2 if scenario == "range" else minf(2.0,float(p.profile.range)*.6)
				victims.append(target(Vector3(0,1.2,-distance),p,"Armor"))
				if scenario in ["multiple","splash","titan"]:
					victims.append(target(Vector3(0,1.2,-distance-1.5),p,"Behind"))
					victims.append(target(Vector3(1.4,1.2,-distance),p,"Side"))
					victims.append(target(Vector3(4.0,1.2,-distance),p,"FarSide"))
			if scenario in ["wall","titan_wall"]:
				var wall := StaticBody3D.new()
				wall.position = Vector3(0,1,-.9)
				wall.collision_layer = 1
				var shape := BoxShape3D.new()
				shape.size = Vector3(12,4,.2)
				var collider := CollisionShape3D.new()
				collider.shape = shape
				wall.add_child(collider)
				fixture.world.add_child(wall)
			await fixture.ticks(2)
			if scenario.begins_with("titan"): p.apply_doping("TITAN_HEART")
			if scenario == "haste": p.apply_doping("HASTE_ELIXIR")
			if timed:
				fixture.mouse(MOUSE_BUTTON_LEFT,true)
				await fixture.ticks(240)
				fixture.mouse(MOUSE_BUTTON_LEFT,false)
			else: Fixture.fire_and_resolve(p)
			rows.append({"base":base.id,"scenario":scenario,"state":snapshot(p,victims,times)})
	fixture.cleanup_world()
	for name in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(name))
	DirAccess.remove_absolute(directory)
	if FileAccess.file_exists("user://chronicle.json") != existed or (FileAccess.get_sha256("user://chronicle.json") if existed else "") != real_hash:
		push_error("Combat audit changed the real Chronicle");quit(1);return
	var output := "res://build/validation/combat-readability"
	DirAccess.make_dir_recursive_absolute(output)
	var report := JSON.stringify(rows,"  ")
	FileAccess.open(output.path_join(tag+".json"),FileAccess.WRITE).store_string(report)
	if tag != "baseline":
		var baseline: Array = JSON.parse_string(FileAccess.get_file_as_string("res://harness/fixtures/combat-baseline.json"))
		var normalized: Array = JSON.parse_string(report)
		var failures := []
		if rows.size()!=50 or baseline.size()!=50:
			push_error("Incomplete combat audit: expected 50 cases");quit(1);return
		var before_flip:Array=JSON.parse_string(FileAccess.get_file_as_string("res://harness/fixtures/combat-pre-flip.json"))
		if normalized!=before_flip:failures.append("No-Alt gameplay differs from the frozen pre-flip candidate")
		for i in rows.size():
			if raw_mismatch.is_empty() and rows[i].state.hits != baseline[i].state.hits:
				raw_mismatch = {"base":rows[i].base,"scenario":rows[i].scenario,"field":"hits","baseline":baseline[i].state.hits,"candidate":rows[i].state.hits,"serialized_equal":normalized[i].state.hits == baseline[i].state.hits,"cause":"baseline JSON rounds floats; full precision follows"}
				print("FIRST RAW COMPARISON ",JSON.stringify(raw_mismatch,"",true,true))
			for field in ["shots","times","elapsed","doping","health"]:
				if normalized[i].state[field] != baseline[i].state[field]: failures.append("%s/%s: %s" % [rows[i].base,rows[i].scenario,field])
			if rows[i].scenario not in ["rapid","haste"]:
				if normalized[i].state.hits != baseline[i].state.hits: failures.append("Stationary hit/damage changed: " + str(i))
		if not failures.is_empty():
			FileAccess.open(output.path_join(tag+"-verdict.json"),FileAccess.WRITE).store_string(JSON.stringify({"completed":false,"cases":rows.size(),"failures":failures,"raw_mismatch":raw_mismatch}))
			for failure in failures: push_error(failure)
			quit(1)
			return
	FileAccess.open(output.path_join(tag+"-verdict.json"),FileAccess.WRITE).store_string(JSON.stringify({"completed":true,"cases":rows.size(),"raw_mismatch":raw_mismatch,"player_sha256":FileAccess.get_sha256("res://scripts/player/player.gd"),"physics_hz":Engine.physics_ticks_per_second,"input":"fresh base profile, 10 scenarios, LMB for 240 ticks in rapid/haste; Alt unused"},"  ",true,true))
	print("COMBAT audit: %d cases; shots/timing, target damage, recoil/movement and doping %s" % [rows.size(), "recorded" if tag == "baseline" else "non-recoil invariants preserved (V2 permits recoil trajectories)"])
	quit()
