extends SceneTree
const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const Catalog := preload("res://scripts/core/character_catalog.gd")
var f := Fixture.new()
var failures := []
var rows := []
func _initialize() -> void: run.call_deferred()
func check(ok: bool, message: String) -> void:
	if not ok: failures.append(message)
func run() -> void:
	f.tree=self
	f.economy=Economy.new("user://recoil-audit-%d/unused.json"%OS.get_process_id())
	for base in Catalog.BASES:
		for power in [1.0,2.0,10.0]:
			f.make_world(100)
			var profile := f.economy.profile_for(base.id+"_ember_assault")
			profile.damage*=power
			var p=f.spawn(profile,100)
			p.external_tilt=true
			p.tilt_angle=0
			await f.ticks(2)
			p.set_physics_process(false)
			var expected:float=1+.35*(1-exp(-(power-1)))
			check(absf(p.recoil_output-expected)<1e-9 and p.recoil_output<1.350001,"output formula/cap")
			var impulses := []
			for i in 4:
				p.velocity.x=0
				Fixture.fire_and_resolve(p)
				var pattern: Array=p.RECOIL_PATTERNS[profile.weapon]
				check(absf(p.velocity.x-profile.recoil*expected*pattern[i%pattern.size()]*p.resistance)<.000001,"once per shot/mass/balance")
				impulses.append(p.velocity.x)
			p.shots=0;p.velocity.x=0
			var victim=f.target(p.position+Vector3(0,1.2,-1.5))
			await f.ticks(2)
			Fixture.fire_and_resolve(p)
			check(is_equal_approx(p.velocity.x,impulses[0]),"hit vs miss impulse")
			victim.free()
			for immunity in ["GRAVITY_ANCHOR","INVINCIBLE_STAR","dash"]:
				p.clear_doping();p.dash_left=0;p.velocity.x=0
				if immunity=="dash":p.dash_left=.1
				else:p.apply_doping(immunity)
				Fixture.fire_and_resolve(p)
				check(p.velocity.x==0,"existing immunity: "+immunity)
			p.clear_doping();p.dash_left=0;p.velocity=Vector3.ZERO;p.shots=0
			p.set_physics_process(true)
			f.mouse(MOUSE_BUTTON_LEFT,true)
			await f.ticks(120)
			f.mouse(MOUSE_BUTTON_LEFT,false)
			var drift:float=p.position.x
			var firing_velocity:float=p.velocity.x
			var stopped_after:=0.0
			for i in 180:
				await f.ticks(1)
				if absf(p.velocity.x)<.04:
					stopped_after=(i+1)/60.0
					break
			check(stopped_after>0,"stopping fire must recover velocity")
			p.position=Vector3(0,.02,0);p.velocity=Vector3.ZERO;p.shots=0
			f.mouse(MOUSE_BUTTON_LEFT,true)
			var controlled_max:=0.0
			for i in 120:
				var command:float=-p.position.x*3-p.velocity.x
				f.key(KEY_A,command<-.1);f.key(KEY_D,command>.1)
				await f.ticks(1)
				controlled_max=maxf(controlled_max,absf(p.position.x))
			f.mouse(MOUSE_BUTTON_LEFT,false);f.key(KEY_A,false);f.key(KEY_D,false)
			check(controlled_max<1.0,"countersteer remains controllable")
			rows.append({"id":profile.id,"power":power,"scale":p.recoil_output,"impulses":impulses,"two_second_drift":drift,"firing_velocity":firing_velocity,"stop_seconds":stopped_after,"countersteer_max_x":controlled_max})
	f.cleanup_world()
	var directory := "res://build/validation/combat-readability"
	DirAccess.make_dir_recursive_absolute(directory)
	var report := FileAccess.open(directory.path_join("recoil-control.json"),FileAccess.WRITE)
	if report == null:
		push_error("Cannot write recoil audit: "+error_string(FileAccess.get_open_error()))
		quit(1)
		return
	report.store_string(JSON.stringify({"completed":true,"cases":rows.size(),"rows":rows,"failures":failures},"  "))
	for message in failures:push_error(message)
	print("RECOIL AUDIT COMPLETE: %d cases, %d failures"%[rows.size(),failures.size()])
	quit(0 if failures.is_empty() else 1)
