extends RefCounted
# Authored faceted prop geometry is also the public-clone fallback when its exported GLB is absent.
static func material(name: String, color: Color, metallic: float = 0.0, energy: float = 0.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.resource_name = name
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.albedo_color = color
	m.metallic = metallic
	m.roughness = 0.3 if metallic > 0 else 0.65
	m.emission_enabled = energy > 0
	m.emission = color
	m.emission_energy_multiplier = energy
	return m


static func triangle(surface: SurfaceTool, a: Vector3, b: Vector3, c: Vector3) -> void:
	for v in [a, b, c]: surface.add_vertex(v)


static func lathe(profile: Array, sides: int = 12) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for row in profile.size() - 1:
		for step in sides:
			var a: float = TAU * step / sides
			var b: float = TAU * (step + 1) / sides
			var p: Vector2 = profile[row]
			var q: Vector2 = profile[row + 1]
			var v0 := Vector3(cos(a)*p.x, p.y, sin(a)*p.x)
			var v1 := Vector3(cos(b)*p.x, p.y, sin(b)*p.x)
			var v2 := Vector3(cos(a)*q.x, q.y, sin(a)*q.x)
			var v3 := Vector3(cos(b)*q.x, q.y, sin(b)*q.x)
			triangle(st, v0, v2, v1)
			triangle(st, v1, v2, v3)
	st.generate_normals()
	return st.commit()


static func plate(outline: Array, depth: float) -> ArrayMesh:
	var points := PackedVector2Array(outline)
	var indices := Geometry2D.triangulate_polygon(points)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for side in [-1.0, 1.0]:
		for i in range(0, indices.size(), 3):
			var a := points[indices[i]]
			var b := points[indices[i + 1]]
			var c := points[indices[i + 2]]
			if side < 0: var swap := b; b = c; c = swap
			triangle(st, Vector3(a.x,a.y,side*depth/2), Vector3(b.x,b.y,side*depth/2), Vector3(c.x,c.y,side*depth/2))
	for i in points.size():
		var p := points[i]
		var q := points[(i+1)%points.size()]
		triangle(st,Vector3(p.x,p.y,-depth/2),Vector3(q.x,q.y,-depth/2),Vector3(p.x,p.y,depth/2))
		triangle(st,Vector3(q.x,q.y,-depth/2),Vector3(q.x,q.y,depth/2),Vector3(p.x,p.y,depth/2))
	st.generate_normals()
	return st.commit()


static func part(root: Node3D, name: String, mesh: Mesh, m: Material, pos: Vector3 = Vector3.ZERO, turn: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.name = name
	node.mesh = mesh
	node.material_override = m
	node.position = pos
	node.rotation = turn
	root.add_child(node)
	return node


static func build(kind: String) -> Node3D:
	var root := Node3D.new()
	root.name = kind
	var steel := material("ForgedSteel",Color("#b5bec8"),0.82)
	var dark := material("Gunmetal",Color("#26333e"),0.72)
	var gold := material("EngravedBrass",Color("#d5a657"),0.8)
	var leather := material("Leather",Color("#442b29"))
	var glow := material("Energy",Color("#ffb96a"),0.25,1.3)
	var grip := lathe([Vector2(0,-0.28),Vector2(0.065,-0.25),Vector2(0.055,0.04),Vector2(0,0.06)])
	var gem := lathe([Vector2(0,-0.18),Vector2(0.13,0),Vector2(0.09,0.14),Vector2(0,0.25)],6)
	if kind in ["blade", "staff", "rift"]:
		part(root,"WrappedGrip",grip,leather)
		for y in range(6):
			part(root,"GripBand%d"%y,lathe([Vector2(.057,-.006),Vector2(.065,0),Vector2(.057,.012)],8),gold,Vector3(0,-.23+y*.043,0))
	match kind:
		"blade", "rift":
			var edge := plate([Vector2(-.12,.02),Vector2(-.12,.52),Vector2(0,.79),Vector2(.12,.52),Vector2(.12,.02),Vector2(0,-.02)],.055)
			part(root,"BevelledBlade",edge,steel if kind=="blade" else dark,Vector3(0,.07,-.04))
			part(root,"BladeFuller",plate([Vector2(-.035,.1),Vector2(-.035,.52),Vector2(0,.7),Vector2(.035,.52),Vector2(.035,.1)],.062),gold if kind=="blade" else glow,Vector3(0,.07,-.04))
			part(root,"SweptCrossguard",plate([Vector2(-.31,.04),Vector2(-.26,.12),Vector2(-.1,.06),Vector2(.1,.06),Vector2(.26,.12),Vector2(.31,.04),Vector2(.12,-.04),Vector2(-.12,-.04)],.09),gold)
			part(root,"Pommel",gem,gold,Vector3(0,-.31,0)).scale=Vector3.ONE*.45
			if kind=="blade":
				var shield := [Vector2(-.21,.18),Vector2(0,.3),Vector2(.21,.18),Vector2(.18,-.17),Vector2(0,-.36),Vector2(-.18,-.17)]
				part(root,"ShieldRim",plate(shield,.065),gold,Vector3(-.43,-.08,-.1),Vector3(0,.3,-.15))
				part(root,"ShieldFace",plate(shield,.072),dark,Vector3(-.43,-.08,-.1),Vector3(0,.3,-.15)).scale=Vector3(.83,.83,1.0)
				part(root,"ShieldRune",plate([Vector2(0,.12),Vector2(.07,0),Vector2(0,-.15),Vector2(-.07,0)],.08),glow,Vector3(-.43,-.08,-.06))
			else:
				for side in [-1,1]:
					part(root,"PhaseFin%d"%side,plate([Vector2(0,0),Vector2(.08,.16),Vector2(.06,.53),Vector2(0,.64)],.07),steel,Vector3(side*.16,.03,-.03)).scale.x=side
		"staff":
			part(root,"CarvedShaft",lathe([Vector2(0,-.45),Vector2(.045,-.4),Vector2(.04,.4),Vector2(.075,.43),Vector2(0,.45)]),leather)
			part(root,"RuneCrystal",gem,glow,Vector3(0,.54,0))
			for side in [-1,1]:
				part(root,"Crown%d"%side,plate([Vector2(0,0),Vector2(.19,.12),Vector2(.19,.38),Vector2(.11,.33),Vector2(.1,.16),Vector2(0,.1)],.065),gold,Vector3(0,.3,0)).scale.x=side
		"bow":
			part(root,"CrossbowStock",plate([Vector2(-.09,-.2),Vector2(-.09,.17),Vector2(.08,.24),Vector2(.11,-.14)],.7),leather,Vector3(0,-.05,-.15))
			part(root,"BoltRail",lathe([Vector2(0,-.48),Vector2(.035,-.44),Vector2(.035,.28),Vector2(0,.3)],8),steel,Vector3(0,.14,-.23),Vector3(PI/2,0,0))
			for side in [-1,1]:
				part(root,"RecurvedLimb%d"%side,plate([Vector2(0,-.05),Vector2(.29,-.1),Vector2(.49,.03),Vector2(.44,.13),Vector2(.25,.02),Vector2(0,.04)],.055),gold,Vector3(0,.12,-.49),Vector3(PI/2,0,0)).scale.x=side
			part(root,"Sight",plate([Vector2(-.06,0),Vector2(-.06,.14),Vector2(.06,.14),Vector2(.06,0)],.04),dark,Vector3(0,.16,-.35))
		"launcher":
			part(root,"BombChamber",lathe([Vector2(0,-.35),Vector2(.16,-.3),Vector2(.2,-.2),Vector2(.2,.22),Vector2(.14,.3),Vector2(.12,.36),Vector2(.09,.36),Vector2(.09,.22)],12),dark,Vector3(0,.05,-.26),Vector3(PI/2,0,0))
			for i in range(3):
				part(root,"BrassBand%d"%i,lathe([Vector2(.2,-.02),Vector2(.218,-.01),Vector2(.218,.02),Vector2(.2,.03)]),gold,Vector3(0,.05,-.08-i*.18),Vector3(PI/2,0,0))
			part(root,"TriggerGrip",grip,leather,Vector3(0,-.13,.06),Vector3(.3,0,0))
			for side in [-1,1]:
				part(root,"Grenade%d"%side,lathe([Vector2(0,-.13),Vector2(.065,-.1),Vector2(.065,.1),Vector2(.035,.16),Vector2(0,.16)],8),glow,Vector3(side*.23,-.03,-.12))
		"elixir":
			part(root,"PotionBottle",lathe([Vector2(0,-.3),Vector2(.2,-.3),Vector2(.25,-.2),Vector2(.25,.1),Vector2(.12,.25),Vector2(.09,.28),Vector2(.09,.43),Vector2(0,.43)],12),material("EmeraldGlass",Color("#287a47"),.25,.4))
			part(root,"Cork",lathe([Vector2(0,.4),Vector2(.11,.4),Vector2(.11,.5),Vector2(0,.5)],10),leather)
			part(root,"BottleSeal",plate([Vector2(-.08,-.1),Vector2(-.08,.1),Vector2(.08,.1),Vector2(.08,-.1)],.03),gold,Vector3(0,0,.25))
		"chalice":
			part(root,"GoldenChalice",lathe([Vector2(0,-.35),Vector2(.25,-.35),Vector2(.26,-.3),Vector2(.08,-.22),Vector2(.06,.02),Vector2(.3,.2),Vector2(.33,.4),Vector2(.28,.4),Vector2(.24,.23),Vector2(0,.15)],12),gold)
			part(root,"Blessing",gem,glow,Vector3(0,.4,0)).scale=Vector3.ONE*.7
		"heart":
			part(root,"HeartCrystal",plate([Vector2(0,.2),Vector2(-.13,.35),Vector2(-.31,.25),Vector2(-.3,.02),Vector2(0,-.35),Vector2(.3,.02),Vector2(.31,.25),Vector2(.13,.35)],.23),material("HeartCrystal",Color("#e84969"),.35,.7))
			for side in [-1,1]:
				part(root,"HeartClaw%d"%side,plate([Vector2(0,-.3),Vector2(.28,-.02),Vector2(.32,.12),Vector2(.22,.03)],.27),gold).scale.x=side
		"anchor":
			part(root,"GravityCore",gem,material("GravityCrystal",Color("#55bfff"),.3,1.0)).scale=Vector3.ONE*1.4
			for i in 3:
				part(root,"Gyroscope%d"%i,lathe([Vector2(.28,-.03),Vector2(.34,-.03),Vector2(.34,.03),Vector2(.28,.03)],20),gold,Vector3.ZERO,Vector3(i*PI/3,0,i*PI/4))
	return root
