extends RefCounted

const Fixture := preload("res://harness/runner_smoke.gd")
const Economy := preload("res://scripts/core/economy_service.gd")
const Catalog := preload("res://scripts/core/character_catalog.gd")
var failures: PackedStringArray = []

func expect(ok: bool, message: String) -> void:
	if not ok: failures.append(message)

func run(tree: SceneTree) -> PackedStringArray:
	var fixture := Fixture.new()
	fixture.tree = tree
	var directory := "user://combat-smoke-%d" % OS.get_process_id()
	DirAccess.make_dir_absolute(directory)
	fixture.economy = Economy.new(directory.path_join("probe.json"))
	for base in Catalog.BASES:
		fixture.make_world(100)
		var p = fixture.spawn(fixture.economy.profile_for(base.id+"_ember_assault"),100)
		p.set_physics_process(false)
		await fixture.ticks(2)
		var packets := []
		p.attack_resolved.connect(func(packet): packets.append(packet))
		Fixture.fire_and_resolve(p)
		var empty: Dictionary = packets.back()
		expect(not empty.hit and empty.contacts.is_empty() and is_equal_approx(empty.origin.distance_to(empty.end),float(p.profile.range)), "Empty attack must retain its actual direction/range: "+base.id)
		var a = fixture.target(Vector3(0,1.2,-minf(2.0,float(p.profile.range)*.6)))
		a.set_meta("role","armored")
		var b = fixture.target(Vector3(0,1.2,a.position.z-1.5))
		await fixture.ticks(2)
		Fixture.fire_and_resolve(p)
		var hit: Dictionary = packets.back()
		expect(hit.hit and hit.contacts[0].point != a.position, "Actual box surface must replace body centre: "+base.id)
		expect(packets.size()==p.shots and a.hits==1, "One resolved event and one damage application per shot: "+base.id)
		if base.weapon == "rift": expect(hit.route.size()==2 and b.hits==1, "Rift must retain both piercing contacts")
		if base.weapon in ["staff","launcher"]: expect(is_equal_approx(float(hit.blasts[0].radius),1.1 if base.weapon=="staff" else 2.5), "Keep original explosion radius")
		var damage: float = a.damage
		p.apply_doping("TITAN_HEART")
		Fixture.fire_and_resolve(p)
		var titan: Dictionary = packets.back()
		expect(titan.size==3.0 and is_equal_approx(float(titan.width),.6) and a.hits==2, "Titan widens once without duplicate damage")
		expect(is_equal_approx(float(titan.contacts[0].amount),float(p.profile.damage)) and a.damage>damage, "Titan ignores affinity but never triples damage")
		expect(is_equal_approx(float(titan.blasts[0].radius),float(p.profile.range)*1.5 if base.weapon=="blade" else (3.3 if base.weapon=="staff" else 7.5)), "Titan must report the exact blast sphere")
		p.sfx.render_frames(8192)
		expect(p.sfx.shot_voices.is_empty(), "Shot voices must expire after synthesis")
	fixture.cleanup_world()
	# A wall between the existing blade blast centre and victim must block all five weapons.
	for base in Catalog.BASES:
		fixture.make_world(100)
		var p = fixture.spawn(fixture.economy.profile_for(base.id+"_ember_assault"),100)
		p.set_physics_process(false)
		var reach: float = float(p.profile.range)
		var wall := StaticBody3D.new()
		wall.position = Vector3(0,1,-reach*.7)
		wall.collision_layer = 1
		var collider := CollisionShape3D.new()
		var shape := BoxShape3D.new()
		shape.size = Vector3(8,4,.2)
		collider.shape = shape
		wall.add_child(collider)
		fixture.world.add_child(wall)
		var victim = fixture.target(Vector3(0,1.2,-reach*.9))
		await fixture.ticks(2)
		Fixture.fire_and_resolve(p)
		var packet: Dictionary = p.presentation.last_attack
		expect(packet.wall and not packet.hit and victim.hits==0 and packet.end.z>wall.position.z, "Blocked trace must end on the near wall face: "+base.id)
	fixture.cleanup_world()
	for file in DirAccess.get_files_at(directory): DirAccess.remove_absolute(directory.path_join(file))
	DirAccess.remove_absolute(directory)
	print("COMBAT trace: five misses/hits/walls, actual surfaces, rift piercing, blast radii, Titan x3/once, bounded voice cleanup; %d failures" % failures.size())
	return failures
