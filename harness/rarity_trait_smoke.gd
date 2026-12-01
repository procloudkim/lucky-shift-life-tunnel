extends RefCounted

const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const Catalog := preload("res://scripts/core/character_catalog.gd")
var f: Fixture
var failures: PackedStringArray = []
var rows := []
var clocks := []
var events := []
var victims := []
var directory: String

class Immune extends StaticBody3D:
	var attempts := 0
	var hp_reads_after_hit := 0
	var hp: float:
		get:
			if attempts > 0:
				hp_reads_after_hit += 1
			return 1000000.0

	func receive_hit(_amount: float, _kind: String, _contact: Dictionary = {}) -> Dictionary:
		attempts += 1
		return {"hp_lost": 0.0, "shattered": false}

class ObservedSwarm extends "res://scripts/level/tunnel_hazard.gd":
	var last_outcome: Dictionary

	func receive_hit(amount: float, attack: String, contact: Dictionary = {}) -> Dictionary:
		last_outcome = super.receive_hit(amount, attack, contact)
		return last_outcome

func check(ok: bool, message: String) -> void:
	if not ok: failures.append("RARITY-02: " + message)

func run(tree: SceneTree) -> PackedStringArray:
	directory = "user://rarity-02-%d" % OS.get_process_id()
	DirAccess.make_dir_recursive_absolute(directory)
	f = Fixture.new()
	f.tree = tree
	f.economy = Economy.new(directory.path_join("save.json"))
	await check_cycles()
	await check_gates()
	await check_mixed_magic_hit()
	await check_refused_sticky_link()
	await check_shift_rules()
	await check_titan()
	await check_clocks()
	f.cleanup_world()
	check(rows.size() == 60 and clocks.size() == 3, "Complete 60-profile and three scheduler samples")
	var output := "res://build/validation/rarity-02"
	DirAccess.make_dir_recursive_absolute(output)
	FileAccess.open(output.path_join("traits.json"), FileAccess.WRITE).store_string(JSON.stringify({"completed":failures.is_empty(),"failures":failures,"profiles":rows,"clocks":clocks,"physics_hz":Engine.physics_ticks_per_second,"scope":"60 stationary native-hit sequences at profile intervals, 21 Titan combinations, live 60 Hz firing with base/haste/Titan; not full-course or rendered-device acceptance"},"  ",true,true))
	for name in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(name))
	DirAccess.remove_absolute(directory)
	print("RARITY-02 COMPLETE: 60 profiles x 24 shots, 21 Titan combinations, hit-only gates, shift dedup, 3 physics clocks, resets; %d failures" % failures.size())
	return failures

func setup(id: String, target_count: int = 3):
	f.make_world(200.0)
	var p = f.spawn(f.economy.profile_for(id), 8.0)
	p.set_physics_process(false)
	p.external_tilt = true
	p.tilt_angle = 0.0
	events = []
	victims = []
	for index in target_count: victims.append(f.target(Vector3(0, 1.2, -1.2-index*.55), 100000000.0))
	p.attack_resolved.connect(func(packet): events.append(packet.duplicate(true)))
	await f.ticks(2)
	return p

func clutch(p, speed: float = 1.0, beyond: bool = true) -> void:
	p.position = Vector3(4.02 if beyond else 3.8, .02, 0)
	p.velocity = Vector3(speed,0,0)
	p._update_edge()
	p.fall_elapsed = .1 if beyond else 0.0
	check(p.try_shift(), "Actual edge clutch must succeed")
	check(p.position.x == 0.0 and p.cooldown_left == 0.0, "Trait must not change clutch physics")

func shift_hit(p) -> void:
	clutch(p)

func prime(p) -> void:
	if p.profile.rarity == "SSSR":
		clutch(p); clutch(p)
	else:
		for index in int(Catalog.RARITY_TRAITS[p.profile.rarity].hits):
			Fixture.fire_and_resolve(p)
		if p.profile.rarity == "SR": shift_hit(p)
	check(p.trait_ready, "Real actions prepare " + str(p.profile.rarity))

func check_shot(p, bonus: float) -> Dictionary:
	var before := []
	for victim in victims: before.append(victim.damage)
	p.velocity = Vector3.ZERO
	var old_shots: int = p.shots
	Fixture.fire_and_resolve(p)
	check(p.shots == old_shots+1 and not events.is_empty(), "Exactly one real fire")
	var packet: Dictionary = events.back()
	var ids := {}
	for hit in packet.contacts:
		check(not ids.has(hit.target), "A target cannot receive duplicate piercing/blast/trait damage")
		ids[hit.target] = true
		check(absf(float(hit.amount)-float(hit.base_amount)*(1.0+bonus)) < 1e-7, "Per-target added damage budget")
	for index in victims.size():
		var actual: float = victims[index].damage-before[index]
		var expected := float(p.profile.damage)*(1.0+bonus)
		if p.profile.weapon in ["staff","launcher"] and not packet.blasts.is_empty():
			var blast: Dictionary = packet.blasts[0]
			var shape: CollisionShape3D = victims[index].get_child(0)
			var half: Vector3 = shape.shape.size * .5
			var surface := shape.to_global(shape.to_local(blast.origin).clamp(-half,half))
			var d: float = surface.distance_to(blast.origin)/float(blast.radius)
			expected *= lerpf(1.0,.35,clampf((d-.30)/.70,0,1))
		check(actual == 0.0 or absf(actual-expected) < 1e-6, "Actual HP path has one bounded damage application")
	var output := float(p.profile.damage)*(1.0+bonus)
	var raw_damage: float = f.economy.chronicle.catalog[p.profile.id].damage
	var scale := 1.0+.35*(1.0-exp(-(maxf(1.0,output/raw_damage)-1.0)))
	var pattern: Array = p.RECOIL_PATTERNS[p.profile.weapon]
	var expected: float = float(p.profile.recoil)*scale*float(pattern[old_shots%pattern.size()])*p.resistance
	# Vector3 velocity stores float32 even though scalar GDScript arithmetic uses float64.
	var stored_expected := Vector3(expected,0,0).x
	check(p.recoil_applied == stored_expected and p.velocity.x == stored_expected, "One recoil impulse from the actual enhanced output")
	check(absf(packet.trait_bonus-bonus) < 1e-9 and absf(packet.recoil_output-scale) < 1e-9, "Resolved event reports actual bonus/output")
	return {"time":p.elapsed,"bonus":packet.trait_bonus,"contacts":packet.contacts.size(),"damage":output,"recoil":p.recoil_applied,"hits":p.trait_hits,"ready":p.trait_ready,"active":p.trait_active_left}

func check_cycles() -> void:
	for id in f.economy.chronicle.catalog:
		var p = await setup(id)
		var tier: String = p.profile.rarity
		var original: Dictionary = p.profile.duplicate(true)
		var records := []
		var maximum := 0.0
		var ssr_end := -1.0
		var ssr_hits := 0
		if tier == "SSSR": clutch(p); clutch(p)
		for index in 24:
			if index > 0:
				p.elapsed += p.attack_interval
				p._step_traits(p.attack_interval)
			if tier == "SR" and index == 2: shift_hit(p)
			var bonus := 0.0
			if tier == "Normal" and index%4 == 3: bonus = .15
			if tier == "Rare" and index%6 == 5: bonus = .25
			if tier == "SR" and index == 2: bonus = .40
			if tier == "SSSR" and index == 0: bonus = 1.0
			if tier == "SSR":
				if p.elapsed < ssr_end-1e-6:
					bonus = .60
				elif ssr_hits == 6:
					bonus = .60
					ssr_end = p.elapsed+4.0
					ssr_hits = 0
				else: ssr_hits += 1
			records.append(check_shot(p,bonus))
			maximum = maxf(maximum,bonus)
		check(is_equal_approx(maximum,Catalog.RARITY_TRAITS[tier].bonus), "Every tier reaches its specified cap")
		check(p.profile == original, "Trait never mutates the stored run profile")
		rows.append({"id":id,"rarity":tier,"weapon":p.profile.weapon,"basic_dps":p.profile.damage/p.profile.interval,"max_bonus":maximum,"shots":records})

func check_gates() -> void:
	var p = await setup("hunter_ember_gale")
	prime(p)
	var ready_shots: int = p.shots
	for state in ["PREPARE","AIRBORNE"]:
		p.flip_state = state
		for index in 20: p.fire_weapon()
		check(p.shots == ready_shots and p.trait_ready, "Alt-blocked attempts consume no shots, charge or enhancement")
	p.flip_state = "READY"
	for target in victims: target.collision_layer = 0
	await f.ticks(2)
	p.fire_weapon()
	check(p.trait_ready and events.back().contacts.is_empty() and events.back().trait_bonus == 0.0, "Ready miss cannot spend or activate")
	var shield := immune_target(Vector3(0,1.2,-2))
	await f.ticks(2)
	p.fire_weapon()
	check(shield.hp == 1000000.0 and p.trait_ready and not events.back().hit, "Rejected damage is not a valid hit")
	shield.free()
	for target in victims: target.collision_layer = 2
	var wall := StaticBody3D.new()
	wall.collision_layer = 1; wall.position = Vector3(0,1.2,-.7)
	var shape := CollisionShape3D.new(); shape.shape = BoxShape3D.new(); shape.shape.size = Vector3(8,6,.2)
	wall.add_child(shape); f.world.add_child(wall)
	await f.ticks(2)
	p.fire_weapon()
	check(p.trait_ready and not events.back().hit and events.back().wall, "Terrain blocks damage, charge and enhancement consumption")
	wall.free(); await f.ticks(2)
	var before: int = p.shots
	p.attack_resolved.connect(func(_packet):
		if p.shots < before+3: p.fire_weapon())
	check_shot(p,.25)
	check(p.shots == before+1 and p.trait_hits == 0 and not p.trait_ready, "Enhanced hits cannot charge themselves or recursively fire")
	p.trait_hits = 5; p.trait_ready = true
	p._fail("health")
	check(p.trait_hits == 0 and not p.trait_ready and p.trait_active_left == 0.0, "Death clears traits")
	p.revive_fate({"health":.7,"buffs":{"INVINCIBLE_STAR":4.0,"GRAVITY_ANCHOR":6.0}},100)
	check(p.active and p.trait_hits == 0 and p.trait_active_left == 0.0, "Fate cannot carry prepared effects")
	p.trait_ready = true; p.trait_active_left = 4.0
	p.start_run(p.profile)
	check(not p.trait_ready and p.trait_active_left == 0.0, "Restart clears traits")

func immune_target(at: Vector3) -> Immune:
	var shield := Immune.new()
	shield.collision_layer = 2
	shield.position = at
	var collider := CollisionShape3D.new()
	collider.shape = BoxShape3D.new()
	shield.add_child(collider)
	f.world.add_child(shield)
	return shield

func check_mixed_magic_hit() -> void:
	var p = await setup(Fixture.MAGE, 0)
	var enemy := ObservedSwarm.new()
	enemy.position = Vector3(0, 1.0, -10)
	f.world.add_child(enemy)
	enemy.hp = 5.0
	var skull: Vector3 = enemy.hit_regions[0].get_child(0).global_position
	var immune := immune_target(skull + Vector3(.45, 0, .35))
	var direction: Vector3 = (p.global_position + Vector3.UP * 1.55).direction_to(skull)
	p.aim = Vector2(asin(direction.y), atan2(-direction.x, -direction.z))
	var course := preload("res://scripts/level/life_tunnel.gd").new()
	course.player = p
	course.status = "running"
	enemy.destroyed.connect(course._on_hazard_destroyed)
	await f.ticks(2)

	Fixture.fire_and_resolve(p)
	var packet: Dictionary = events.back()
	var contact: Dictionary = packet.contacts[0] if packet.contacts.size() == 1 else {}
	var requested: float = contact.get("amount", 0.0)
	var lost: float = enemy.last_outcome.get("hp_lost", 0.0)
	check(immune.attempts == 1 and immune.hp_reads_after_hit == 0,
		"The same blast reaches the immune once and trusts its rejection")
	check(events.size() == 1 and packet.blasts.size() == 1 and packet.hit and contact.get("target") == str(enemy.get_path()),
		"Only the dying swarm is a confirmed hit")
	check(lost == 5.0 and enemy.hp == 0.0 and requested > lost,
		"Overkill preserves requested damage and reports precisely five HP lost")
	check(enemy.last_outcome.get("shattered", false) and contact.get("shattered", false),
		"The attack reports the swarm's own shatter result")
	check(p.trait_hits == 1, "One mixed staff explosion charges the primary trait once")
	var repeat_hit := enemy.receive_hit(100.0, "staff")
	check(repeat_hit == {"hp_lost": 0.0, "shattered": false} and course.kills == 1 and p.kill_combo == 1,
		"Hitting the destroyed swarm again cannot earn a second kill or combo")
	print("HIT_OUTCOME contacts=%d shattered=%d combo=%d trait=%d hp_lost=%.1f requested=%.3f refused=%d hp_rereads=%d" % [
		packet.contacts.size(), course.kills, p.kill_combo, p.trait_hits, lost, requested, immune.attempts, immune.hp_reads_after_hit
	])
	course.free()

func check_refused_sticky_link() -> void:
	var p = await setup("bomber_sky_assault", 1)
	for i in 2: Fixture.fire_and_resolve(p)
	check(p.trait_hits == 2 and not p.trait_ready and p.trait_shift_left == 0.0,
		"Two primary hits leave the SR waiting for a special link")
	victims[0].free()
	victims.clear()
	events.clear()
	var immune := immune_target(Vector3(0, 1.55, -10))
	await f.ticks(2)
	p.fire_weapon(true)
	for tick in 120:
		if p.bomb_armed or p.projectiles.is_empty(): break
		p._step_projectiles(1.0 / 60.0)
	check(p.bomb_armed and immune.attempts == 0 and events.is_empty(),
		"Attaching to the immune target neither damages nor resolves the attack")
	var detonated: bool = p.try_special()
	check(detonated and events.size() == 1, "The remote press resolves exactly one attack")
	if events.size() != 1: return
	var packet: Dictionary = events[0]
	var linked: bool = packet.get("link_credited", false)
	check(packet.blasts.size() == 1 and immune.attempts == 1 and not packet.hit and packet.contacts.is_empty(),
		"A real blast reaches the only target once and records its refusal")
	check(not linked and p.trait_shift_left == 0.0 and p.trait_hits == 2 and not p.trait_ready,
		"Refused blast grants no SR link and preserves both primary hits")
	print("STICKY_SR_REFUSED blasts=%d attempts=%d hits=%d links=%d seconds=%.1f primary_hits=%d" % [
		packet.blasts.size(), immune.attempts, packet.contacts.size(), int(linked), p.trait_shift_left, p.trait_hits
	])

func check_shift_rules() -> void:
	var p = await setup("mage_abyss_assault")
	Fixture.fire_and_resolve(p)
	Fixture.fire_and_resolve(p)
	check(p.trait_hits == 2 and not p.trait_ready, "SR attacks alone do not bypass the combo")
	shift_hit(p)
	check(p.trait_ready and p.trait_shift_left == 6.0, "SR real shift hit completes the combo without Alt")
	p._sweep_dash(Vector3.ZERO,Vector3(0,0,-3))
	check(p.trait_hits == 2, "Many targets/ticks in one dash cannot stack charge")
	check_shot(p,.4)
	p.reset_traits(); p.cooldown_left = 0.0
	shift_hit(p)
	p._step_traits(2.0)
	var late_target := f.target(Vector3(0,1.2,-5),1000000.0)
	await f.ticks(2)
	p._sweep_dash(Vector3(0,0,-4),Vector3(0,0,-6))
	check(late_target.hits == 1 and p.trait_shift_left == 4.0, "A later new target in the same dash cannot refresh SR link time")
	p._step_traits(4.0)
	Fixture.fire_and_resolve(p)
	Fixture.fire_and_resolve(p)
	check(not p.trait_ready and p.trait_shift_left == 0.0, "Expired SR link cannot prepare an attack")
	p = await setup("wanderer_abyss_gale")
	p.fire_weapon()
	check(p.trait_hits == 0, "SSSR cannot farm ordinary hits")
	clutch(p,0.0,false)
	check(p.trait_hits == 0, "Static edge press is not controlled risk")
	clutch(p,.749,false)
	check(p.trait_hits == 0, "SSSR outward-risk threshold excludes 0.749 m/s")
	clutch(p,.75,false)
	check(p.trait_hits == 1, "SSSR outward-risk threshold includes 0.75 m/s")
	check_shot(p,.5)
	for kind in ["GRAVITY_ANCHOR","INVINCIBLE_STAR"]:
		p.apply_doping(kind); clutch(p)
		check(p.trait_hits == 0, "Protected clutch cannot charge SSSR")
		p.clear_doping()
	clutch(p); clutch(p); clutch(p)
	check(p.trait_hits == 2, "SSSR caps at two controlled clutches")
	check_shot(p,1.0)
	check(p.trait_hits == 0 and not p.trait_ready, "SSSR full charge consumed once")
	p = await setup("hunter_abyss_guard")
	prime(p)
	for target in victims: target.collision_layer = 0
	await f.ticks(2)
	p._step_traits(20.0); p.fire_weapon()
	check(p.trait_ready and p.trait_active_left == 0.0, "Prepared SSR waits indefinitely for actual contact")
	for target in victims: target.collision_layer = 2
	await f.ticks(2)
	check_shot(p,.6)
	check(p.trait_active_left == 4.0, "SSR activation starts on the first enhanced hit")
	p._step_traits(4.0-1.0/60.0)
	check_shot(p,.6)
	p._step_traits(1.0/60.0)
	check_shot(p,0.0)
	check(p.trait_active_left == 0.0 and p.trait_hits == 1, "SSR 4s boundary expires and resumes ordinary charging")

func check_titan() -> void:
	var used := {}
	for id in f.economy.chronicle.catalog:
		var card: Dictionary = f.economy.chronicle.catalog[id]
		var key: String = card.base+"/"+card.rarity
		if used.has(key): continue
		used[key] = true
		var p = await setup(id)
		p.apply_doping("TITAN_HEART")
		prime(p)
		for target in victims:
			target.set_meta("role","armored"); target.set_meta("element","sky")
		var count: int = p.shots
		check_shot(p,Catalog.RARITY_TRAITS[card.rarity].bonus)
		check(events.back().size == 3.0 and p.shots == count+1 and p.doping.TITAN_HEART == 6.0, "Titan changes size, not damage or duration")
		check(events.back().contacts.size() == 3, "Titan overlap hits all three probes exactly once")
	check(used.size() == 21,"Five bases x four tiers plus hidden Titan coverage")

func check_clocks() -> void:
	for doping in ["", "HASTE_ELIXIR", "TITAN_HEART"]:
		var p = await setup("hunter_abyss_guard")
		prime(p)
		if not doping.is_empty(): p.apply_doping(doping)
		events = []
		var ticks := [0]
		p.advanced.connect(func():
			ticks[0] += 1
			p.position = Vector3(0,.02,0); p.velocity = Vector3.ZERO
			if ticks[0] == 360: p.set_physics_process(false))
		f.mouse(MOUSE_BUTTON_LEFT,true)
		p.set_physics_process(true)
		while ticks[0] < 360: await f.tree.physics_frame
		f.mouse(MOUSE_BUTTON_LEFT,false)
		var timeline := []
		for event in events: timeline.append([event.time,event.trait_bonus,event.output_damage,event.recoil_impulse,event.contacts.size()])
		check(events.size() == 1+floori((6.0-1.0/60.0+1e-6)/p.attack_interval),"Physics clock preserves exact base/haste shot cadence")
		check(absf(p.elapsed-6.0) < 1e-8, "Trait timing uses 360 physics ticks")
		check(events[0].trait_bonus == .6, "First actual fire starts prepared SSR")
		for event in events:
			if event.time < 4.0: check(event.trait_bonus == .6, "SSR interval remains enhanced")
			if event.time > 4.02 and event.time < 4.0+p.attack_interval: check(event.trait_bonus == 0.0,"Expired SSR does not extend with render rate")
		clocks.append({"doping":doping,"shots":events.size(),"elapsed":p.elapsed,"timeline":timeline})
