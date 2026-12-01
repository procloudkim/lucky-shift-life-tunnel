extends RefCounted

const Props := preload("res://scripts/visual/prop_meshes.gd")

static func group(root: Node3D, name: String) -> Node3D:
	var node := Node3D.new()
	node.name = name
	root.add_child(node)
	return node

static func ring(radius: float, thickness: float) -> ArrayMesh:
	return Props.lathe([Vector2(radius-thickness,-thickness),Vector2(radius+thickness,-thickness),Vector2(radius+thickness,thickness),Vector2(radius-thickness,thickness),Vector2(radius-thickness,-thickness)],24)

static func armor(base: String) -> Node3D:
	var root := Node3D.new()
	root.name = "Armor_" + base
	var main := Props.material("Armor", Color("#68778b"), .75 if base in ["knight","wanderer","bomber"] else .05)
	var trim := Props.material("Trim", Color("#d2af62"), .8)
	var dark := Props.material("Undercloth", Color("#101923"), .1)
	var energy := Props.material("Aura", Color("#b8e6ff"), .3, 1.5)
	var head := group(root,"Head")
	var chest := group(root,"Chest")
	var back := group(root,"Back")
	var left := group(root,"LeftShoulder")
	var right := group(root,"RightShoulder")
	var hand := group(root,"LeftHand")
	var plate := [Vector2(-.24,-.23),Vector2(-.31,.18),Vector2(-.17,.29),Vector2(.17,.29),Vector2(.31,.18),Vector2(.24,-.23),Vector2(0,-.32)]
	Props.part(chest,"Breastplate",Props.plate(plate,.25),main,Vector3(0,.13,.04))
	Props.part(chest,"ChestSigil",Props.plate([Vector2(0,.1),Vector2(.08,0),Vector2(0,-.12),Vector2(-.08,0)],.02),energy,Vector3(0,.17,.18))
	var hood := Props.lathe([Vector2(.18,-.15),Vector2(.23,-.04),Vector2(.23,.22),Vector2(.15,.33),Vector2(0,.36)],10)
	Props.part(head,"ClosedHelmet",hood,main,Vector3(0,.08,0))
	Props.part(head,"FaceVisor",Props.plate([Vector2(-.17,-.1),Vector2(-.17,.1),Vector2(.17,.1),Vector2(.17,-.1)],.05),dark,Vector3(0,.15,.22))
	Props.part(head,"VisorLight",Props.plate([Vector2(-.14,-.018),Vector2(-.14,.018),Vector2(.14,.018),Vector2(.14,-.018)],.012),energy,Vector3(0,.19,.25))
	match base:
		"knight":
			for shoulder in [left,right]:
				Props.part(shoulder,"Pauldrons",Props.lathe([Vector2(.12,-.14),Vector2(.23,-.08),Vector2(.25,.03),Vector2(.17,.15),Vector2(0,.2)],8),main)
				Props.part(shoulder,"Rim",ring(.21,.025),trim)
			for x in [-.14,0,.14]:
				Props.part(head,"CrownPoint",Props.lathe([Vector2(.045,0),Vector2(0,.22)],5),trim,Vector3(x,.39,0))
			var shield := [Vector2(-.39,.35),Vector2(0,.49),Vector2(.39,.35),Vector2(.32,-.35),Vector2(0,-.6),Vector2(-.32,-.35)]
			Props.part(hand,"TowerShield",Props.plate(shield,.12),main,Vector3(0,-.02,.16))
			Props.part(hand,"ShieldBorder",Props.plate(shield,.13),trim,Vector3(0,-.02,.16)).scale=Vector3(.9,.9,1)
			Props.part(hand,"ShieldInset",Props.plate(shield,.14),dark,Vector3(0,-.02,.16)).scale=Vector3(.8,.8,1)
			Props.part(hand,"ShieldRune",Props.plate([Vector2(0,.3),Vector2(.1,0),Vector2(0,-.4),Vector2(-.1,0)],.15),energy,Vector3(0,0,.16))
		"mage":
			Props.part(head,"WizardHat",Props.lathe([Vector2(.38,0),Vector2(.38,.045),Vector2(.23,.06),Vector2(.18,.3),Vector2(.045,.63),Vector2(0,.7)],12),main,Vector3(0,.35,0),Vector3(0,0,-.12))
			Props.part(chest,"LongRobe",Props.lathe([Vector2(.42,-.92),Vector2(.38,-.75),Vector2(.24,-.1),Vector2(.22,.18)],12),main,Vector3(0,.04,-.02))
			Props.part(back,"Cape",Props.plate([Vector2(-.28,.2),Vector2(.28,.2),Vector2(.52,-.9),Vector2(0,-1.05),Vector2(-.52,-.9)],.06),dark,Vector3(0,.18,-.2))
			Props.part(hand,"RuneOrb",Props.lathe([Vector2(0,-.16),Vector2(.16,0),Vector2(0,.22)],8),energy,Vector3(0,.22,.2))
			Props.part(hand,"OrbRing",ring(.24,.018),trim,Vector3(0,.22,.2),Vector3(.5,0,.7))
		"hunter":
			Props.part(head,"HoodPeak",Props.plate([Vector2(-.23,0),Vector2(0,.22),Vector2(.23,0)],.4),main,Vector3(0,.38,.04))
			Props.part(chest,"LeatherCoat",Props.lathe([Vector2(.32,-.62),Vector2(.29,-.4),Vector2(.21,.12)],10),main)
			Props.part(back,"Quiver",Props.lathe([Vector2(.1,-.35),Vector2(.12,.38),Vector2(.1,.4)],10),dark,Vector3(.12,.1,-.24),Vector3(0,0,-.3))
			for i in 5:
				Props.part(back,"Arrow",Props.lathe([Vector2(.009,-.25),Vector2(.009,.53),Vector2(.035,.58),Vector2(0,.65)],5),trim,Vector3(.02+i*.04,.16,-.24))
		"bomber":
			for side in [-1,1]:
				Props.part(head,"GoggleRim",ring(.09,.025),trim,Vector3(side*.11,.18,.27),Vector3(PI/2,0,0))
				Props.part(head,"GoggleLens",Props.lathe([Vector2(0,-.02),Vector2(.07,-.02),Vector2(.07,.02),Vector2(0,.02)],12),energy,Vector3(side*.11,.18,.29),Vector3(PI/2,0,0))
			Props.part(back,"PowderBarrel",Props.lathe([Vector2(.22,-.42),Vector2(.34,-.24),Vector2(.34,.3),Vector2(.23,.44)],14),main,Vector3(0,.1,-.43))
			for y in [-.2,.15,.42]: Props.part(back,"BarrelBand",ring(.34,.03),trim,Vector3(0,y,-.43))
			Props.part(hand,"Bomb",Props.lathe([Vector2(0,-.15),Vector2(.15,-.08),Vector2(.16,.13),Vector2(.06,.22),Vector2(0,.25)],10),dark,Vector3(0,0,.15))
			Props.part(hand,"Fuse",Props.lathe([Vector2(.02,0),Vector2(.01,.18)],5),energy,Vector3(0,.2,.15))
			var hammer := group(root,"RightHand")
			Props.part(hammer,"HammerGrip",Props.lathe([Vector2(.04,-.35),Vector2(.04,.5)],8),dark)
			Props.part(hammer,"HammerHead",Props.plate([Vector2(-.36,-.14),Vector2(-.44,0),Vector2(-.36,.16),Vector2(.36,.16),Vector2(.44,0),Vector2(.36,-.14)],.3),main,Vector3(0,.48,0))
			Props.part(hammer,"HammerRune",ring(.1,.024),energy,Vector3(0,.48,.17),Vector3(PI/2,0,0))
		"wanderer":
			Props.part(head,"Crest",Props.plate([Vector2(-.08,0),Vector2(-.08,.28),Vector2(.08,.28),Vector2(.08,0)],.38),dark,Vector3(0,.28,-.03))
			Props.part(back,"DimensionRing",ring(.6,.065),main,Vector3(0,.16,-.33),Vector3(PI/2,0,0))
			Props.part(back,"RingEnergy",ring(.51,.018),energy,Vector3(0,.16,-.34),Vector3(PI/2,0,0))
			for shoulder in [left,right]:
				Props.part(shoulder,"JetFin",Props.plate([Vector2(-.1,-.12),Vector2(-.17,.36),Vector2(.1,.23),Vector2(.1,-.12)],.16),main)
	return root

static func rock(root: Node3D, name: String, pos: Vector3, size: Vector3, color: Color) -> Node3D:
	var asset = load("res://scripts/level/asset_visual.gd").new()
	asset.name=name
	asset.asset_path="res://assets/env/abyss_rock.glb"
	asset.fit_size=size
	asset.position=pos
	asset.tint=color
	root.add_child(asset)
	return asset

static func monster(kind: String) -> Node3D:
	var root := Node3D.new()
	root.name="Enemy_"+kind
	var iron := Props.material("EnemyIron",Color("#30323d"),.75)
	var skin := Props.material("EnemyCarapace",Color("#30101b"),.2)
	var core := Props.material("EnemyCore",Color("#a834ee") if kind=="occluder" else Color("#ff2514"),.1,.65)
	core.shading_mode=BaseMaterial3D.SHADING_MODE_UNSHADED
	var horn := Props.lathe([Vector2(.09,0),Vector2(.065,.18),Vector2(0,.45)],7)
	if kind=="swarm":
		rock(root,"HunchedCarapace",Vector3(0,.3,-.18),Vector3(.62,.55,.85),Color("#461722"))
		rock(root,"BeastSkull",Vector3(0,.39,.36),Vector3(.45,.33,.45),Color("#210a11"))
		for side in [-1,1]:
			Props.part(root,"Horn",horn,iron,Vector3(side*.15,.64,.34),Vector3(.2,0,-side*.55))
			Props.part(root,"RedEye",Props.plate([Vector2(-.07,-.03),Vector2(-.05,.03),Vector2(.07,.02),Vector2(.04,-.04)],.035),core,Vector3(side*.13,.59,.59))
			for z in [-.34,.29]:
				var leg := group(root,"ClawLeg")
				leg.position=Vector3(side*.26,.3,z)
				Props.part(leg,"BentLeg",Props.plate([Vector2(-.07,0),Vector2(-.14,-.17),Vector2(-.12,-.3),Vector2(.12,-.3),Vector2(.07,-.2),Vector2(.07,0)],.12),skin)
			for z in [-.42,-.19,.03]: Props.part(root,"DorsalSpike",horn,iron,Vector3(side*.12,.7,z),Vector3(-.55,0,side*.3)).scale=Vector3.ONE*.6
	elif kind=="armored":
		rock(root,"GolemTorso",Vector3(0,.8,0),Vector3(1.1,1.1,.6),Color("#383442"))
		rock(root,"GolemHead",Vector3(0,1.85,0),Vector3(.58,.55,.48),Color("#272330"))
		for side in [-1,1]:
			rock(root,"StoneLeg",Vector3(side*.34,0,0),Vector3(.47,.9,.47),Color("#211e2b"))
			rock(root,"StoneShoulder",Vector3(side*.65,1.3,0),Vector3(.5,.65,.55),Color("#211e2b"))
			Props.part(root,"RedEye",Props.plate([Vector2(-.1,-.025),Vector2(-.1,.025),Vector2(.1,.025),Vector2(.1,-.025)],.04),core,Vector3(side*.15,2.17,.27))
		var gate=load("res://scripts/level/asset_visual.gd").new()
		gate.name="IronGateShield"
		gate.asset_path="res://assets/prop/rail.glb"
		gate.fit_size=Vector3(2.0,2.15,.22)
		gate.position=Vector3(0,.1,.48)
		gate.tint=Color("#706979")
		root.add_child(gate)
		Props.part(root,"ShieldBackplate",Props.plate([Vector2(-.9,0),Vector2(-.9,1.8),Vector2(0,2.1),Vector2(.9,1.8),Vector2(.9,0)],.15),iron,Vector3(0,.15,.4))
		Props.part(root,"SiegeRune",Props.plate([Vector2(0,0),Vector2(-.13,.8),Vector2(0,1.6),Vector2(.13,.8)],.05),core,Vector3(0,.3,.64))
	else:
		Props.part(root,"VoidCrystal",Props.lathe([Vector2(0,-.55),Vector2(.35,0),Vector2(0,.65)],7),core,Vector3(0,1.3,0))
		for side in [-1,1]:
			Props.part(root,"RaggedWing",Props.plate([Vector2(0,0),Vector2(.8,.45),Vector2(.95,-.8),Vector2(.55,-.56),Vector2(.7,-1.25),Vector2(.12,-.8)],.15),iron,Vector3(side*.18,1.8,-.13)).scale.x=side
		Props.part(root,"WraithCowl",Props.lathe([Vector2(.46,0),Vector2(.5,.3),Vector2(.18,.62),Vector2(0,.7)],9),iron,Vector3(0,1.45,-.18))
		Props.part(root,"RuneRing",ring(.8,.045),core,Vector3(0,1.3,.12),Vector3(PI/2,0,0))
		for side in [-1,1]: Props.part(root,"RuneBlade",Props.plate([Vector2(0,0),Vector2(.12,.28),Vector2(0,.52),Vector2(-.12,.28)],.04),core,Vector3(side*.9,1.2,.12))
	return root
