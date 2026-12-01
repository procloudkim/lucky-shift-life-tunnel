extends Node

const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const STEP := 1.0/60.0
const BOMBER := "bomber_ember_guard"
const Hazard := preload("res://scripts/level/tunnel_hazard.gd")
const Catalog := preload("res://scripts/core/character_catalog.gd")
var fixture := Fixture.new()
var failures: PackedStringArray = []
var records := {}
var checks := 0
var standalone := true


class BlastGuard extends Hazard:
	var calls := 0

	func receive_hit(amount: float, kind_of_attack: String, contact: Dictionary = {}) -> Dictionary:
		calls += 1
		return super.receive_hit(amount, kind_of_attack, contact)


func _ready() -> void:
	if standalone: run.call_deferred()


func check(ok: bool, message: String) -> void:
	checks += 1
	if not ok: failures.append(message)


func verify() -> PackedStringArray:
	fixture.tree = get_tree()
	fixture.economy = Economy.new("user://ce04-probe.json")
	fixture.make_world(100)
	var p := fixture.spawn(fixture.economy.profile_for(BOMBER),100)
	var target := fixture.target(Vector3(0,1.5,-12))
	await fixture.ticks(2)
	p.fire_weapon()
	check(target.hits == 0,"Primary has flight time")
	check(p.try_special(),"RMB arms the sticky shot")
	var trigger := p.special_shots
	await fixture.ticks(8)
	check(p.special_shots == trigger,"RMB waits eight physics ticks")
	await fixture.ticks(1)
	check(p.special_shots == trigger+1 and is_equal_approx(p.special_left,7.0) and not p.try_special(),"Release on ninth tick, seven-second cooldown")
	for id in fixture.economy.chronicle.catalog:
		if fixture.economy.chronicle.catalog[id].weapon == "launcher":
			await remote_clicks(id, 430 if id == "bomber_ember_assault" else 60)
	await radial_case()
	await check_overlapping_blast_regions()
	records.authored_guard = {}
	for order_name in ["guard_first", "body_first", "near_body"]: await authored_sticky_guard(order_name)
	await sticky_sr_link()
	await surfaces_and_expiry()
	for state in ["guard","core","titan","sticky_guard","sticky_core"]: await armor_case(state)
	await traits_and_cancellation()
	fixture.cleanup_world()
	return failures


# Exercise the real press edge, including a complete tap between physics updates.
func remote_clicks(id: String = BOMBER, hold_ticks: int = 60) -> void:
	fixture.make_world(100)
	var p := fixture.spawn(fixture.economy.profile_for(id),100)
	p.tilt_acceleration = 0.0
	var target := fixture.target(Vector3(0,1.55,-12))
	target.set_meta("contact_damage",0.0)
	target.set_meta("contact_impulse",0.0)
	var impact_ticks: Array[int] = []
	p.attack_resolved.connect(func(_packet): impact_ticks.append(Engine.get_physics_frames()))
	await fixture.ticks(2)
	fixture.mouse(MOUSE_BUTTON_RIGHT,true)
	for tick in 90:
		await fixture.ticks(1)
		if not p.projectiles.is_empty() and p.projectiles[0].anchor != null: break
	var attached: bool = not p.projectiles.is_empty() and p.projectiles[0].owner_ref != null and p.projectiles[0].owner_ref.get_ref() == target
	check(attached,id+" sticks to the target without a second press")
	await fixture.ticks(hold_ticks)
	var held_hits := target.hits
	check(held_hits == 0 and impact_ticks.is_empty() and p.special_shots == 1,id+" holding RMB leaves one live charge")
	var cooldown := p.special_left
	check(cooldown > 0.0 if hold_ticks == 60 else is_zero_approx(cooldown),id+" reached the intended throw cooldown")
	fixture.mouse(MOUSE_BUTTON_RIGHT,false)
	await fixture.ticks(1)
	var press_tick := Engine.get_physics_frames()
	fixture.mouse(MOUSE_BUTTON_RIGHT,true)
	fixture.mouse(MOUSE_BUTTON_RIGHT,false)
	await fixture.ticks(1)
	var tap_hits := target.hits - held_hits
	var delay_ticks := impact_ticks[0] - press_tick if impact_ticks.size() == 1 else -1
	check(tap_hits == 1 and delay_ticks == 1 and p.special_shots == 1 and p.projectiles.is_empty(),id+" second tap explodes once on its first physics tick")
	check(p.special_prepare_left == 0.0 and p.special_left <= cooldown,id+" detonation adds neither windup nor cooldown")
	fixture.mouse(MOUSE_BUTTON_RIGHT,true)
	fixture.mouse(MOUSE_BUTTON_RIGHT,false)
	await fixture.ticks(12)
	check(target.hits == 1 and p.special_shots == (1 if hold_ticks == 60 else 2),id+" only a fresh eligible press can throw the next charge")
	print("BOMBER REMOTE ",id," hold_ticks=",hold_ticks," held_hits=",held_hits," tap_hits=",tap_hits," blast_events=",impact_ticks.size()," throws=",p.special_shots," delay_ticks=",delay_ticks)


func stationary(id: String = BOMBER):
	fixture.make_world(100)
	var p := fixture.spawn(fixture.economy.profile_for(id),100)
	p.set_physics_process(false)
	return p


func wall_at(at: Vector3, size: Vector3) -> StaticBody3D:
	var wall := StaticBody3D.new()
	var collider := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	collider.shape = box
	wall.add_child(collider)
	wall.position = at
	fixture.world.add_child(wall)
	return wall


func latch(p):
	for tick in 120:
		if p.projectiles.is_empty(): break
		if p.bomb_armed: return p.projectiles[0]
		p._step_projectiles(STEP)
	check(false,"Sticky round reached the intended contact surface")
	return null


func resolve(p) -> void:
	for tick in 180:
		if p.projectiles.is_empty(): return
		if p.bomb_armed: p.try_special()
		else: p._step_projectiles(STEP)
	check(false,"All rounds resolved within three seconds")


func radial_case() -> void:
	var p = stationary()
	var main := fixture.target(Vector3(0,1.55,-12))
	await fixture.ticks(2)
	p.fire_weapon(true)
	check(not p.try_special(),"A press in flight cannot detonate or queue an explosion")
	var bolt = latch(p)
	if bolt == null: return
	check(not bolt.on_wall and bolt.owner_ref.get_ref()==main and main.hits==0 and p.bomb_armed,"Attachment arms the remote and deals zero damage")
	var attached: Vector3 = bolt.global_position
	main.position.x += .7
	main.force_update_transform()
	p._step_projectiles(STEP)
	var center: Vector3 = bolt.global_position
	check(center.is_equal_approx(attached+Vector3.RIGHT*.7),"Charge follows its surface")
	var distances := [1.05,2.275,3.49,3.55]
	var neighbors := []
	for d in distances: neighbors.append(fixture.target(center+Vector3(float(d)+.3,0,0)))
	var covered := fixture.target(center+Vector3(-1.8,0,0))
	wall_at(center+Vector3(-.62,0,0),Vector3(.012,2,1))
	await fixture.ticks(2)
	for i in 60: p._step_projectiles(STEP)
	check(main.hits == 0 and p.projectiles.size() == 1,"An early in-flight press stays discarded after attachment")
	for blocked_state in ["PREPARE","AIRBORNE"]:
		p.flip_state = blocked_state
		check(not p.try_special() and p.bomb_armed,"Flip blocks detonation during "+blocked_state)
	p.flip_state = "READY"
	var recoil: float = p.velocity.x
	var cooldown: float = p.special_left
	check(p.try_special() and p.special_left == cooldown and not p.try_special(),"Only the armed charge bypasses its active throw cooldown")
	var packet: Dictionary = p.presentation.last_attack
	var scale_damage := float(p.profile.damage)*1.6
	check(main.hits==1 and main.last_kind=="launcher" and is_equal_approx(main.damage,scale_damage),"Second press deals one full explosion")
	check(packet.end.is_equal_approx(center) and packet.blasts.size()==1 and packet.blasts[0].origin.is_equal_approx(center),"Explosion uses the final attached world point")
	check(p.velocity.x==recoil and p.projectiles.is_empty(),"Detonation adds no recoil and cannot repeat")
	var hp_loss := [main.damage]
	for i in distances.size():
		var weight := lerpf(1.0,.35,clampf((float(distances[i])/3.5-.30)/.70,0,1)) if distances[i]<=3.5 else 0.0
		check(absf(neighbors[i].damage-scale_damage*weight)<.02 and neighbors[i].hits==(1 if weight>0 else 0),"Actual HP loss at surface distance %.3fm"%distances[i])
		hp_loss.append(neighbors[i].damage)
	check(covered.hits==0 and packet.contacts.size()==4,"12mm cover and targets past the rim take no splash")
	records.radial={"surface_m":[0.0]+distances,"hp_lost":hp_loss,"covered":covered.damage,"radius":packet.blasts[0].radius,"hits_on_trigger":main.hits,"anchor_error_m":center.distance_to(packet.blasts[0].origin)}


func sticky_sr_link() -> void:
	var p = stationary("bomber_sky_assault")
	fixture.target(Vector3(0, 1.55, -12))
	fixture.target(Vector3(1.0, 1.55, -12))
	await fixture.ticks(2)
	for i in 2:
		Fixture.fire_and_resolve(p)
	p.fire_weapon(true)
	if latch(p) == null:
		return
	check(p.trait_hits == 2 and not p.trait_ready and p.trait_shift_left == 0.0,
		"Attaching a sticky cannot credit the SR link")
	check(p.try_special(), "A fresh press detonates the SR sticky")
	var packet: Dictionary = p.presentation.last_attack
	var link_seconds: float = p.trait_shift_left
	check(packet.contacts.size() == 2 and packet.get("link_credited", false) and p.trait_hits == 2 and p.trait_ready and link_seconds == 6.0,
		"Two sticky victims grant one six-second SR link and no primary charge")
	Fixture.fire_and_resolve(p)
	var bonus: float = p.presentation.last_attack.trait_bonus
	check(is_equal_approx(bonus, .4) and not p.trait_ready and p.trait_hits == 0,
		"The next primary consumes the SR bonus once")
	print("STICKY_SR contacts=%d link_seconds=%.1f bonus=%.2f charge_after_use=%d" % [
		packet.contacts.size(), link_seconds, bonus, p.trait_hits
	])


func surfaces_and_expiry() -> void:
	var p = stationary()
	var target := fixture.target(Vector3(0,1.55,-10))
	await fixture.ticks(2)
	p.fire_weapon(true)
	var bolt = latch(p)
	if bolt == null: return
	target.position.x += .6
	target.force_update_transform()
	p._step_projectiles(STEP)
	var last: Vector3 = bolt.global_position
	target.free()
	var witness := fixture.target(last+Vector3.RIGHT)
	await fixture.ticks(2)
	var detonated: bool = p.try_special()
	var result: Dictionary = p.presentation.last_attack
	var blasts: Array = result.get("blasts", [])
	var offset_m := last.distance_to(blasts[0].origin) if blasts.size() == 1 else INF
	check(detonated and result.get("end", Vector3.INF).is_equal_approx(last) and is_zero_approx(offset_m) and witness.hits == 1,
		"Vanished host leaves a single explosion at the last attached point")
	print("STICKY_LAST_POSITION blasts=%d offset_m=%.6f witness_hits=%d" % [blasts.size(), offset_m, witness.hits])
	p = stationary()
	var wall := wall_at(Vector3(0,1.65,-6.37),Vector3(5,4,.012))
	var behind := fixture.target(wall.position+Vector3.FORWARD*.72)
	await fixture.ticks(2)
	Fixture.fire_and_resolve(p)
	var primary: Dictionary=p.presentation.last_attack
	check(primary.wall and primary.end.z>wall.position.z and behind.damage==0 and is_equal_approx(primary.blasts[0].radius,2.5),"Straight primary explodes at first thin wall, keeps range and occlusion")
	p.fire_weapon(true)
	bolt=latch(p)
	if bolt == null: return
	check(bolt.on_wall and bolt.global_position.z>wall.position.z,"Arc attaches to the near wall face")
	resolve(p)
	check(behind.hits==0 and p.presentation.last_attack.wall,"Wall still blocks a remotely triggered explosion")
	p = stationary()
	p.aim.x=.8
	p.fire_weapon(true)
	var origin: Vector3 = p.projectiles[0].shot.origin
	var previous := origin
	var total := 0.0
	var peak := previous.y
	for i in 123:
		if p.projectiles.is_empty(): break
		p._step_projectiles(STEP)
		var point: Vector3 = p.projectiles[0].global_position if not p.projectiles.is_empty() else p.presentation.last_attack.end
		total += previous.distance_to(point)
		previous=point
		peak=maxf(peak,point.y)
	check(p.projectiles.is_empty() and p.presentation.last_attack.blasts.is_empty() and absf(total-24)<.001 and peak>origin.y+4,"Unattached arc expires after 24m of travel without a blast")
	records.empty_arc_m=total


func check_overlapping_blast_regions() -> void:
	records.overlapping_regions = {}
	for id in [Fixture.MAGE, "bomber_sky_assault"]:
		# X and Z offsets are fractions of the actual blast radius, guard first in the pair.
		await overlap_case(id, "guard_near", Vector2(.0625, .1875), "first", "guard")
		await overlap_case(id, "body_near", Vector2(.1875, .0625), "first", "body")
		await overlap_case(id, "equal_guard_first", Vector2(.125, .125), "first", "guard")
		await overlap_case(id, "equal_body_first", Vector2(.125, .125), "first", "guard")
		await overlap_case(id, "outer_guard", Vector2(.375, .50), "guard", "guard")
		await overlap_case(id, "outer_body", Vector2(.50, .375), "body", "body")
		await overlap_case(id, "rear_guard", Vector2(.0625, .1875), "first", "guard")
		await overlap_case(id, "direct_body", Vector2(.125, 0), "direct", "direct", "body")
		await overlap_case(id, "direct_guard", Vector2(0, .125), "first", "direct", "guard")
	for first in ["guard_first", "body_first"]:
		await overlap_case("bomber_sky_assault", "equal_primary_" + first, Vector2(.125, .125), "first", "first")
		await overlap_case("bomber_sky_assault", "equal_rear_" + first, Vector2(.125, .125), "first", "first")
	await overlap_case("bomber_sky_assault", "equal_two_plates", Vector2(.125, .125), "first", "registered")
	print("SPLASH_OVERLAP cases=%d" % records.overlapping_regions.size())


func overlap_case(id: String, layout: String, spans: Vector2, mage_winner: String, shell_winner: String, direct_region := "") -> void:
	var p = stationary(id)
	var enemy := BlastGuard.new()
	enemy.kind = "armored"
	enemy.position = Vector3(0, 3, -8)
	fixture.world.add_child(enemy)
	enemy.set_physics_process(false)
	enemy.hp = 10000.0
	# Keep the real guard and damage receiver. Isolate two small hitboxes on that one owner.
	for part in enemy.hit_regions: part.collision_layer = 0
	p.aim.y = .20
	var mage := id == Fixture.MAGE
	var remote := not mage and direct_region.is_empty() and not layout.begins_with("equal_primary_")
	p.fire_weapon(remote)
	var bolt = p.projectiles[0]
	var radius: float = bolt.blast_radius
	var center := enemy.global_position
	var impact := {"point": center, "normal": Vector3.BACK, "wall": false}
	var flight: Vector3 = bolt.shot.direction
	var rear := layout == "rear_guard" or layout.begins_with("equal_rear_")
	var depth_sign := 1.0 if rear else -1.0
	var points := {}
	var areas := {}
	var kinds := ["body", "guard"] if layout.ends_with("body_first") else ["guard", "body"]
	for kind in kinds:
		var side := Vector3(-1.0 if kind == "guard" else 1.0, 0, depth_sign)
		var offset := side * radius * (spans.x if kind == "guard" else spans.y)
		var area: Area3D = enemy.guard._region(enemy, enemy, kind, offset + side * .0625, Vector3.ONE * .125)
		areas[kind] = area
		points[area] = center + offset
	await fixture.ticks(2)

	# Shape-query ordering is opaque. Observe it independently, then exercise both roles first on ties.
	var query := PhysicsShapeQueryParameters3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	query.shape = sphere
	query.transform.origin = center
	query.collision_mask = 2 | 8
	query.collide_with_areas = true
	var ordered: Array[Area3D] = []
	for hit in enemy.get_world_3d().direct_space_state.intersect_shape(query, 128):
		if points.has(hit.collider): ordered.append(hit.collider)
	var key := "%s/%s" % [p.profile.weapon, layout]
	check(ordered.size() == 2, key + " must include both guard and body on one target")
	if ordered.size() != 2: return
	var first_registered: Area3D = areas[kinds[0]]
	if layout == "equal_two_plates":
		for part in ordered: part.set_meta("hit_region", "guard")
	elif layout.begins_with("equal_"):
		var first_kind := "guard" if layout.ends_with("guard_first") else "body"
		ordered[0].set_meta("hit_region", first_kind)
		ordered[1].set_meta("hit_region", "body" if first_kind == "guard" else "guard")
		for part in ordered: areas[part.get_meta("hit_region")] = part
	for area in ordered:
		var inside: bool = center.distance_to(points[area]) <= .30 * radius
		check(inside != layout.begins_with("outer_"), key + " exercises the intended falloff band")
	if not direct_region.is_empty():
		impact.merge({"target": enemy, "surface": areas[direct_region], "region": direct_region})

	var winner := mage_winner if mage else shell_winner
	var direct := winner == "direct"
	var selected: Area3D = first_registered if winner == "registered" else areas.get(winner, ordered[0])
	var point: Vector3 = center if direct else points[selected]
	var radial := (center + Vector3.BACK * .012).direction_to(point)
	var direction := flight if mage or direct else radial
	var region := "splash"
	if direct: region = direct_region
	elif not mage and selected.get_meta("hit_region") == "guard":
		region = "body" if rear else "guard"
	var distance := center.distance_to(point)
	var falloff := 1.0 - .65 * maxf(0, distance / radius - .30) / .70
	var base: float = p.profile.damage * (1.6 if remote else 1.0) * Catalog.matchup(p.profile, enemy.element, enemy.kind)
	var expected_damage := base * falloff * (.60 if region == "guard" else 1.0)
	var hp_before := enemy.hp
	p._resolve_projectile(bolt, impact)
	var packet: Dictionary = p.presentation.last_attack
	check(enemy.calls == 1 and packet.contacts.size() == 1, key + " applies damage to the owner once")
	if packet.contacts.size() != 1: return
	var contact: Dictionary = packet.contacts[0]
	var lost := hp_before - enemy.hp
	check(contact.region == region and Vector3(contact.point).distance_to(point) < .00001, key + " winning region and coordinate")
	check(Vector3(contact.direction).distance_to(direction) < .00001 and Vector3(contact.normal).distance_to(Vector3.BACK if direct else -radial) < .00001, key + " incoming direction and surface normal")
	check(contact.has("falloff") == (not direct), key + " direct versus splash winner")
	if contact.has("falloff"):
		check(absf(contact.falloff - falloff) < .00001 and absf(contact.distance - distance) < .00001, key + " distance and falloff")
	check(absf(lost - expected_damage) < .001 and absf(contact.amount - lost) < .001, key + " actual HP loss")
	check(packet.get("link_credited", false) == remote and p.trait_shift_left == (6.0 if remote else 0.0), key + " SR link")
	records.overlapping_regions[key] = {"first": ordered[0].get_meta("hit_region"), "first_point": points[ordered[0]],
		"point": contact.point, "direction": contact.direction, "normal": contact.normal, "region": contact.region,
		"direct": not contact.has("falloff"), "distance": contact.get("distance"), "falloff": contact.get("falloff"),
		"hp_lost": lost, "requested": contact.amount, "damage_calls": enemy.calls, "link_seconds": p.trait_shift_left}


func _authored_guard_contacts(enemy: BlastGuard, center: Vector3, radius: float) -> Dictionary:
	var sphere := SphereShape3D.new()
	sphere.radius = radius
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform.origin = center
	query.collision_mask = 2 | 8
	query.collide_with_areas = true
	var distances := {}
	var parts := {}
	var zero_order := []
	for hit in enemy.get_world_3d().direct_space_state.intersect_shape(query, 128):
		var area := hit.collider as Area3D
		if area == null or area.get_meta("hit_owner", null) != enemy: continue
		var kind: String = area.get_meta("hit_region")
		if kind not in ["guard", "body"]: continue
		var collider := area.shape_owner_get_owner(area.shape_find_owner(hit.shape)) as CollisionShape3D
		var half: Vector3 = collider.shape.size * .5
		var point := collider.to_global(collider.to_local(center).clamp(-half, half))
		var raw := center.distance_to(point)
		if raw < float(distances.get(kind, INF)):
			distances[kind] = raw
			parts[kind] = area
		if raw == 0.0: zero_order.append(kind)
	return {"distances": distances, "parts": parts, "order": zero_order}


func authored_sticky_guard(order_name: String) -> void:
	var exact := order_name != "near_body"
	var p = stationary("bomber_sky_assault")
	var enemy := BlastGuard.new()
	enemy.kind = "armored"
	enemy.position = Vector3(.15, 1.7, -8.0 if exact else -492.0)
	fixture.world.add_child(enemy)
	enemy.set_physics_process(false)
	p.position = enemy.position + Vector3(-3.75 if exact else -3.0, 0, 4.0)
	p.position.y = .02
	var aim_point := enemy.position + Vector3(-.47, -2.05 if exact else -1.96, .275)
	var direction := Vector3(p.position + Vector3.UP * 1.55).direction_to(aim_point)
	p.aim = Vector2(asin(direction.y), atan2(-direction.x, -direction.z))
	await fixture.ticks(2)
	p.fire_weapon(true)
	var bolt = latch(p)
	if bolt == null: return
	check(bolt.owner_ref.get_ref() == enemy and bolt.anchor.get_ref().get_meta("hit_region", "") == "body"
		and enemy.hp == 180.0 and enemy.calls == 0 and p.trait_shift_left == 0.0, order_name + " latches to the undamaged authored torso")
	# Let the guard's normal windup and push run after the runner comes within reach.
	p.position.z -= 1.5
	enemy.runner = p
	enemy.set_physics_process(true)
	for tick in 45:
		await fixture.ticks(1)
		if enemy.guard.state == "open": break
	enemy.set_physics_process(false)
	var impact: Dictionary = bolt.detonation_contact()
	check(enemy.guard.state == "open" and Vector3(impact.normal).dot(enemy.global_basis.z.normalized()) > .9
		and not impact.has("target"), order_name + " opens onto a front-facing attached splash")
	var center: Vector3 = impact.point
	var sample := _authored_guard_contacts(enemy, center, bolt.blast_radius)
	if not sample.parts.has("guard") or not sample.parts.has("body"):
		check(false, order_name + " requires both authored surfaces in the physics query")
		return
	if exact:
		var guard: Area3D = sample.parts.guard
		var body: Area3D = sample.parts.body
		var wanted := ["guard", "body"] if order_name == "guard_first" else ["body", "guard"]
		# Reinsert the same RIDs to vary broadphase traversal. Keep transforms, owners and region tags.
		for pair in [[guard, body], [body, guard], [guard], [body], [body, guard], [guard, body]]:
			if sample.order == wanted: break
			for part in pair: PhysicsServer3D.area_set_space(part.get_rid(), RID())
			await fixture.ticks(1)
			for part in pair: PhysicsServer3D.area_set_space(part.get_rid(), enemy.get_world_3d().space)
			await fixture.ticks(1)
			sample = _authored_guard_contacts(enemy, center, bolt.blast_radius)
		check(sample.order == wanted and sample.distances.guard == 0.0 and sample.distances.body == 0.0,
			order_name + " must detonate with the requested real query order and two exact zero distances")
	else:
		check(sample.distances.body == 0.0 and sample.distances.guard > 0.0 and sample.distances.guard < .0001,
			"Nearer torso must not be treated as an exact tie")
	var resolved: Array[Dictionary] = []
	p.attack_resolved.connect(func(packet: Dictionary): resolved.append(packet))
	# Detonate on the sampled physics snapshot. remote_clicks() separately drives the bound RMB input.
	var detonated: bool = p.try_special()
	check(detonated and resolved.size() == 1 and resolved[0].contacts.size() == 1 and enemy.calls == 1
		and p.projectiles.is_empty(), order_name + " one re-press resolves one hit")
	if resolved.size() != 1 or resolved[0].contacts.size() != 1: return
	var contact: Dictionary = resolved[0].contacts[0]
	var links := resolved.filter(func(packet: Dictionary): return packet.get("link_credited", false)).size()
	var expected_hp := 35.49312 if exact else 0.0
	check(links == 1 and p.trait_shift_left == 6.0, order_name + " grants exactly one SR link")
	check(absf(enemy.hp - expected_hp) < .0001 and contact.region == ("guard" if exact else "splash")
		and enemy.dead == (not exact), order_name + " exact front tie blocks; strictly nearer body shatters")
	check(not contact.has("surface") and Vector3(contact.point).distance_to(center) < .00001
		and Vector3(contact.direction).dot(-Vector3(impact.normal)) > .9999,
		order_name + " records the front hit at the physical contact")
	var record := {"order": sample.order, "guard_m": sample.distances.guard, "body_m": sample.distances.body,
		"attached_local": enemy.to_local(center), "point": contact.point, "direction": contact.direction,
		"region": contact.region, "hp_after": enemy.hp, "hp_lost": 180.0 - enemy.hp, "requested": contact.amount,
		"shattered": contact.shattered, "damage_calls": enemy.calls, "sr_links": links, "link_seconds": p.trait_shift_left}
	records.authored_guard[order_name] = record
	print("STICKY_AUTHORED ", order_name, " ", JSON.stringify(record, "", true, true))


func armor_case(state: String) -> void:
	var p = stationary()
	var h := Hazard.new()
	h.kind="armored"
	h.position=Vector3(0,1.7,-10)
	fixture.world.add_child(h)
	h.set_physics_process(false)
	h.hp=10000
	var opened := state in ["core","sticky_core"]
	if opened:
		h.guard.state="open"
		h.guard.left=.8
		h.guard._pose()
	var hit_part: Node3D = h.guard.core if opened else h.guard.plate
	var dir: Vector3 = (p.global_position+Vector3.UP*1.55).direction_to(hit_part.global_position)
	p.aim=Vector2(asin(dir.y),atan2(-dir.x,-dir.z))
	if state=="titan": p.apply_doping("TITAN_HEART")
	await fixture.ticks(2)
	var sticky := state.begins_with("sticky")
	p.fire_weapon(sticky)
	p.clear_doping()
	resolve(p)
	var result: Dictionary=p.presentation.last_attack
	var contact: Dictionary = result.contacts[0] if not result.contacts.is_empty() else {}
	var expected := {"guard":.6,"core":1.5,"titan":1.0,"sticky_guard":.6,"sticky_core":1.0}
	var neutral := float(p.profile.damage)*(1.6 if sticky else 1.0)
	var base := neutral*(1.0 if state=="titan" else Catalog.matchup(p.profile,"ember","armored"))
	var actual := (10000.0-h.hp)/base
	check(result.contacts.size()==1 and absf(actual-float(expected[state]))<.001,"One actual "+state+" damage multiplier")
	if state=="titan": check(is_equal_approx(result.blasts[0].radius,7.5) and is_equal_approx(result.width,.6),"Titan triples reach of the blast and diameter without tripling damage")
	records[state]={"actual":actual,"region":contact.get("region","miss"),"hp_lost":10000-h.hp}


func traits_and_cancellation() -> void:
	var ssr := ""
	for id in fixture.economy.chronicle.catalog:
		var profile: Dictionary=fixture.economy.chronicle.catalog[id]
		if profile.weapon=="launcher" and profile.rarity=="SSR": ssr=id
	var p=stationary(ssr)
	var target := fixture.target(Vector3(0,1.55,-10),100000)
	await fixture.ticks(2)
	for i in 6: Fixture.fire_and_resolve(p)
	check(p.trait_ready,"Six real base hits prepare the bomber SSR")
	var events := []
	p.attack_resolved.connect(func(packet): events.append(packet))
	p.fire_weapon()
	p.fire_weapon()
	var recoil: float=p.velocity.x
	resolve(p)
	check(events.size()==2 and is_equal_approx(events[0].trait_bonus,.6) and is_zero_approx(events[1].trait_bonus) and is_equal_approx(p.trait_active_left,4.0) and p.velocity.x==recoil,"Single launch reservation, one awakening and no impact recoil")
	var before: float = target.hp
	p.apply_doping("TITAN_HEART")
	p.fire_weapon(true)
	var bolt = latch(p)
	if bolt == null: return
	p.clear_doping()
	resolve(p)
	var packet: Dictionary=p.presentation.last_attack
	check(is_equal_approx(packet.blasts[0].radius,10.5) and is_equal_approx(packet.width,1.2) and absf(before-target.hp-float(p.profile.damage)*1.6)<.01,"Sticky Titan retains launch radius and neutral output after expiry")
	p.special_left=0
	p.fire_weapon(true)
	bolt=latch(p)
	if bolt == null: return
	before=target.hp
	p._fail("health")
	p.revive_fate({"health":1.0,"buffs":{}},30)
	for i in 52: p._step_projectiles(STEP)
	check(target.hp==before and p.projectiles.is_empty() and not p.trait_ready,"Death and Fate discard the latched round")
	p.fire_weapon()
	p.start_run(p.profile)
	check(p.projectiles.is_empty(),"No flight survives a new run")


func capture(tag: String, point: Vector3, p) -> void:
	get_tree().paused=true
	await RenderingServer.frame_post_draw
	var pixel: Vector2=p.camera.unproject_position(point)
	records.frames[tag]={"x":pixel.x,"y":pixel.y,"z":point.z}
	JavaScriptBridge.eval("window.__ce04Frame="+JSON.stringify(tag))
	var deadline := Time.get_ticks_msec()+20000
	while str(JavaScriptBridge.eval("window.__ce04Ack || ''")) != tag and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	check(Time.get_ticks_msec()<deadline,"Captured "+tag)
	get_tree().paused=false


func render_course(mode: String) -> void:
	var level = preload("res://scenes/main.tscn").instantiate()
	level.auto_start=false
	level.spawn_seed_override=260816
	get_tree().root.add_child(level)
	var session := Economy.new("user://ce04-render.json")
	session.begin_draft()
	session.selected=BOMBER
	var ui=level.get_node("UI")
	ui.open_lobby(session)
	ui.start_selected()
	var p=level.player
	var sticky := mode in ["sticky","titan"]
	level._spawn_hazard("armored" if sticky else "swarm",0.0,17.0 if sticky else 12.0,"ember")
	var h=level.hazards.get_child(-1)
	h.runner=p
	for x in [-2.4,2.7]:
		level._spawn_hazard("swarm",x,18.4 if sticky else 15.2,"abyss")
		level.hazards.get_child(-1).runner=p
	if mode=="haste": p.apply_doping("HASTE_ELIXIR")
	if mode=="titan": p.apply_doping("TITAN_HEART")
	await fixture.ticks(3)
	var hp: float=h.hp
	if sticky:
		p.aim=Vector2(.092,0)
	else:
		var chest: Node3D=h.figure.find_child("HunchedCarapace",true,false)
		var dir: Vector3=(p.global_position+Vector3.UP*1.55).direction_to(chest.global_position)
		p.aim=Vector2(asin(dir.y),atan2(-dir.x,-dir.z))
	var key := "special" if sticky else "fire"
	Input.action_press(key)
	for i in 12:
		await fixture.ticks(1)
		if not p.projectiles.is_empty(): break
	Input.action_release(key)
	check(not p.projectiles.is_empty(),"Real release "+mode)
	if p.projectiles.is_empty(): return
	var bolt=p.projectiles[0]
	await fixture.ticks(4)
	ui.hud.refresh()
	await capture(mode+"-flight",bolt.global_position,p)
	if sticky:
		for i in 80:
			if p.projectiles.is_empty() or p.bomb_armed: break
			await fixture.ticks(1)
		var attached: bool=p.bomb_armed
		check(attached and bolt.owner_ref.get_ref()==h and h.hp==hp,"Physically latched to shield without HP loss "+mode)
		if not attached: return
		await capture(mode+"-latched",bolt.global_position,p)
		await fixture.ticks(12)
		ui.hud.refresh()
		check(ui.hud.skill.phase=="armed","HUD shows remote detonation "+mode)
		await capture(mode+"-armed",bolt.global_position,p)
		fixture.mouse(MOUSE_BUTTON_RIGHT,true)
		fixture.mouse(MOUSE_BUTTON_RIGHT,false)
	var ticks := 0
	while not p.projectiles.is_empty() and ticks<120:
		await fixture.ticks(1)
		ticks+=1
	ui.hud.refresh()
	var packet: Dictionary=p.presentation.last_attack
	check(packet.get("hit",false) and h.hp<hp and packet.blasts.size()==1,"Live explosion "+mode)
	if packet.get("blasts",[]).is_empty(): return
	var center: Vector3=packet.blasts[0].origin
	await capture(mode+"-blast",center,p)
	records[mode]={"radius":packet.blasts[0].radius,"damage":hp-h.hp,"world_x":center.x,"world_y":center.y,"world_z":center.z,"contacts":packet.contacts.size()}
	if not sticky:
		var before: int=p.shots
		Input.action_press("fire")
		await fixture.ticks(90)
		Input.action_release("fire")
		records[mode].held_shots=p.shots-before
	# A real live run owns the browser close notification until the engine exits.
	if mode=="titan": return
	level.queue_free()
	await fixture.ticks(2)


func run() -> void:
	if OS.has_feature("web"):
		fixture.tree=get_tree()
		records.frames={}
		for mode in ["primary","haste","sticky","titan"]: await render_course(mode)
		check(records.get("haste",{}).get("held_shots",0)>records.get("primary",{}).get("held_shots",0),"Actual haste cadence")
		JavaScriptBridge.eval("window.__ce04Result="+JSON.stringify({"cases":records,"failures":Array(failures)}))
		return
	await verify()
	print("CE04_COMPLETE ",JSON.stringify({"checks":checks,"cases":records,"failures":Array(failures)}))
	for failure in failures: push_error(failure)
	get_tree().quit(0 if failures.is_empty() else 1)
