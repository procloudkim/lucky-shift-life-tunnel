extends Node3D

# Immediate-hit evidence only: no collision objects, travel simulation, or damage callbacks.
var age := 0.0
var spawned_usec := 0
var lifetime := 0.12
var result := {}
var geometry: ImmediateMesh
var model: MeshInstance3D
var materials: Array[StandardMaterial3D] = []
var outline := false
var pooled := false
const SPARK := "res://assets/prop/ce02/ART-0d85c325588b4441/SC 1/Textures/Spark.png"
var sparks: Array[Sprite3D] = []
var _release_tip: Marker3D
var _shot_color: Color
var _muzzle := Vector3.ZERO
var blast_step := 0
var blast_model: MeshInstance3D
var blast_frames: Array = []
var rift_drawn := false

func setup(shot: Dictionary, color: Color, tip: Marker3D = null, launcher_frames: Dictionary = {}) -> void:
	for spark in sparks: spark.hide()
	_release_tip = tip
	_shot_color = color
	_muzzle = shot.get("muzzle",Vector3.ZERO)
	result = shot
	lifetime = float({"blade":.12,"staff":.14,"bow":.09,"launcher":.15,"rift":.12,"enemy":.15}.get(shot.weapon,.12))
	if shot.get("action") == "special": lifetime = .18 if shot.get("shield", false) else .12
	if shot.weapon == "launcher" and shot.get("flight",false): lifetime = .24
	if shot.weapon == "rift":
		lifetime = .22 if shot.action == "special" else .13
		rift_drawn = false
		if not RenderingServer.frame_post_draw.is_connected(_rift_first_draw):
			RenderingServer.frame_post_draw.connect(_rift_first_draw,CONNECT_ONE_SHOT)
	age = 0.0
	blast_step = 0
	spawned_usec = Time.get_ticks_usec()
	show()
	set_process(true)
	if geometry == null:
		geometry = ImmediateMesh.new()
		model = MeshInstance3D.new()
		model.mesh = geometry
		model.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(model)
		for layer in 4:
			var border := layer % 2 == 0
			var material := StandardMaterial3D.new()
			material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
			# Small confirmed-hit markers remain visible over art protruding beyond its collider.
			material.no_depth_test = layer >= 2
			material.vertex_color_use_as_albedo = true
			material.cull_mode = BaseMaterial3D.CULL_DISABLED
			material.disable_fog = true
			material.render_priority = layer+1
			materials.append(material)
	blast_frames = []
	if is_instance_valid(blast_model): blast_model.hide()
	if shot.weapon == "launcher" and shot.get("flight",false) and shot.blasts.size() == 1:
		var blast: Dictionary = shot.blasts[0]
		blast_frames = launcher_frames.get(blast.radius, [])
		if not blast_frames.is_empty():
			if blast_model == null:
				blast_model = MeshInstance3D.new()
				blast_model.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				add_child(blast_model)
			var direction: Vector3 = shot.direction
			var right := direction.cross(Vector3.UP).normalized()
			blast_model.transform = Transform3D(Basis(right, right.cross(direction).normalized(), -direction), blast.origin)
			blast_model.mesh = blast_frames[0]
			for layer in 2:
				materials[layer].albedo_color.a = 1.0
				blast_model.set_surface_override_material(layer, materials[layer])
			blast_model.show()
	var spark_index := 0
	for contact in shot.contacts:
		if contact.get("region") == "guard":
			if spark_index == sparks.size():
				var texture := _spark_texture()
				if texture == null: continue
				var sprite := Sprite3D.new()
				sprite.texture = texture
				sprite.pixel_size = .82 / sprite.texture.get_width()
				sprite.billboard = BaseMaterial3D.BILLBOARD_ENABLED
				sprite.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
				sprite.modulate = Color(1.0,.73,.28)
				add_child(sprite)
				sparks.append(sprite)
			var spark := sparks[spark_index]
			spark.position = contact.point + Vector3(contact.normal)*.04
			spark.modulate.a = 1.0
			spark.show()
			spark_index += 1
	# The runner advances and the bow recoils after physics commits. Sample the visible tip
	# on the release frame, then leave the entire streak fixed in the world.
	if tip == null:
		_build_geometry(color)
	elif not RenderingServer.frame_pre_draw.is_connected(_release_frame):
		RenderingServer.frame_pre_draw.connect(_release_frame,CONNECT_ONE_SHOT)


static func _spark_texture() -> Texture2D:
	if ResourceLoader.exists(SPARK): return load(SPARK) as Texture2D
	# A source checkout can launch before the editor imports the independent copy.
	if FileAccess.file_exists(SPARK):
		var raw := Image.new()
		if raw.load(SPARK)==OK: return ImageTexture.create_from_image(raw)
	return null


func _rift_first_draw() -> void:
	rift_drawn = true


func _release_frame() -> void:
	# BoneAttachment3D receives its skeleton pose after ordinary process callbacks.
	if is_instance_valid(_release_tip) and _release_tip.is_visible_in_tree():
		_muzzle = _release_tip.global_position
	_build_geometry(_shot_color)
	_release_tip = null


func _build_geometry(color: Color) -> void:
	geometry.clear_surfaces()
	for index in 4:
		if index < 2 and not blast_frames.is_empty(): continue
		if index>=2 and result.contacts.is_empty() and not result.wall: continue
		if index<2 and result.weapon=="rift" and result.origin.distance_squared_to(result.end)<.000001: continue
		outline = index % 2 == 0
		materials[index].albedo_color.a = 1.0
		geometry.surface_begin(Mesh.PRIMITIVE_TRIANGLES,materials[index])
		if index<2: _draw_path(color)
		else: _draw_contacts()
		geometry.surface_end()

func _line(a: Vector3, b: Vector3, width: float, color: Color) -> void:
	if a.distance_squared_to(b) < .000001: return
	var along := (b-a).normalized()
	var side := along.cross(Vector3.UP)
	if side.length_squared() < .001: side = along.cross(Vector3.RIGHT)
	side = side.normalized()
	var ink := Color(.008,.012,.025,.85) if outline else color.lerp(Color.WHITE,.65)
	geometry.surface_set_color(ink)
	var half_width := width * (.95 if outline else .5)
	for offset in [side*half_width,along.cross(side)*half_width]:
		for point in [a-offset,a+offset,b+offset,a-offset,b+offset,b-offset]: geometry.surface_add_vertex(point)

func _fragment(tip: Vector3, direction: Vector3, side: Vector3, length: float, width: float, color: Color) -> void:
	var shoulder := tip-direction*(length*.64)
	var end := tip-direction*length+side*width*.6
	width *= 1.35 if outline else 1.0
	geometry.surface_set_color(Color("#2f1c1a") if outline else color)
	for point in [tip,shoulder+side*width,end,tip,end,shoulder-side*width*.7]:
		geometry.surface_add_vertex(point)


func _circle(center: Vector3, u: Vector3, v: Vector3, radius: float, width: float, color: Color) -> void:
	for step in 32:
		var a := TAU*step/32.0
		var b := TAU*(step+1)/32.0
		_line(center+(u*cos(a)+v*sin(a))*radius,center+(u*cos(b)+v*sin(b))*radius,width,color)

static func bake_launcher_frames() -> Dictionary:
	var pen = new()
	var library := {}
	for radius: float in [2.5, 3.5, 7.5, 10.5]:
		var stages: Array[ImmediateMesh] = []
		for stage in 4:
			pen.geometry = ImmediateMesh.new()
			for layer in 2:
				pen.outline = layer == 0
				pen.geometry.surface_begin(Mesh.PRIMITIVE_TRIANGLES)
				pen._launcher_burst(Vector3.ZERO, Vector3.RIGHT, Vector3.UP, radius, stage)
				pen.geometry.surface_end()
			stages.append(pen.geometry)
		library[radius] = stages
	pen.free()
	return library


func _launcher_burst(center: Vector3, right: Vector3, up: Vector3, radius: float, step: int) -> void:
	var amber := Color("#ff9132")
	var progress := float(step)/3.0
	# The hot flash stays at the contact while separate fragments move towards the perimeter.
	_circle(center,right,up,minf(radius*.10,.39)*(1.0+.6*progress),.048,amber)
	for i in 12:
		var phase := TAU*i/12.0 + .17
		var ray := right*cos(phase)+up*sin(phase)
		var side := -right*sin(phase)+up*cos(phase)
		var reach := radius*(1.0 if i%3==0 else (.68 if i%3==1 else .48))
		var tip := center+ray*reach*(.57+.43*progress)
		var length := minf(.95,reach*.32)*(1.0-.53*progress)
		_fragment(tip,ray,side,length,minf(.18,length*.31),amber)
		if i%2==0:
			_fragment(center+ray*minf(.50,radius*.16),ray,side,minf(.46,radius*.15),.078,Color("#ffedab"))


func _draw_path(color: Color) -> void:
	var direction: Vector3 = result.direction
	var right := direction.cross(Vector3.UP).normalized()
	var up := right.cross(direction).normalized()
	var size: float = result.size
	var origin: Vector3 = result.origin
	var end: Vector3 = result.end
	var muzzle := origin + right*.32 - up*.18 + direction*minf(.45,origin.distance_to(end)*.25)
	if result.get("shield", false):
		var radius: float = result.blasts[0].radius
		var rim := PackedVector2Array([Vector2(-.68,.55),Vector2(0,.82),Vector2(.68,.55),Vector2(.59,-.15),Vector2(0,-.84),Vector2(-.59,-.15)])
		for i in rim.size():
			var a := rim[i]
			var b := rim[(i+1) % rim.size()]
			_line(end + (right*a.x + up*a.y)*radius, end + (right*b.x + up*b.y)*radius, .064*size, color)
		_line(end - up*.55*radius, end + up*.50*radius, .045*size, color)
		_circle(end, right, up, radius, .03*size, color)
		_circle(end, right, direction, radius, .02*size, color)
	elif result.weapon == "launcher" and result.get("flight",false):
		for blast in result.blasts:
			var center: Vector3 = blast.origin
			var radius: float = blast.radius
			_launcher_burst(center, right, up, radius, blast_step)
	elif result.get("flight",false):
		for blast in result.blasts:
			for petal in 6:
				var radial := right*cos(petal*TAU/6)+up*sin(petal*TAU/6)
				var side := direction.cross(radial)*.12
				var outer: Vector3 = end + radial*blast.radius
				var mid: Vector3 = end + radial*blast.radius*.53
				_line(mid-side,outer,.034*size,color)
				_line(outer,mid+side,.034*size,color)
	elif result.weapon == "rift":
		var length := origin.distance_to(end)
		var near_depth := minf(length*.35,.52 if result.action=="primary" else 1.35)
		var start := origin + direction*near_depth
		var across := (right*.84+up*.54)*float(result.width)*.5
		if result.action == "primary":
			var filament := (right*.88-up*.46)*float(result.width)*.47
			_line(start,end,.032*size,color)
			_line(start+filament,end+filament,.022*size,color)
		else:
			# Two interrupted lips and empty space between them read even straight down the cut.
			var split := (up*.84-right*.54)*float(result.width)*.15
			for side in [-1.0,1.0]:
				var tip: Vector3 = start + across*side
				for lip_side in [-1.0,1.0]:
					var shoulder: Vector3 = start + across*side*.56 + split*lip_side
					var inner: Vector3 = start + across*side*.19 + split*lip_side*.46
					_line(tip,shoulder,.032*size,color)
					_line(shoulder,inner,.021*size,color)
			var depth := near_depth
			while depth < length:
				var stride := minf(2.4+.32*depth,length-depth)
				for side in [-1.0,1.0]:
					var lip: Vector3 = across*side
					var near_edge := origin+direction*depth+lip
					var far_edge := near_edge+direction*stride*.83
					_line(near_edge,far_edge,.048*size,color)
					_line(near_edge,near_edge+direction*stride*.22-lip*.41,.031*size,color)
				depth += stride
	elif result.weapon == "blade":
		var route: Array = result.route
		for index in range(1,route.size()):
			_line(route[index-1],route[index],.026*size,color)
	else:
		var width := float({"bow":.025,"staff":.07,"launcher":.13,"enemy":.035}.get(result.weapon,.04))*size
		var previous := _muzzle if result.has("muzzle") else muzzle
		var pierce: bool = result.weapon == "bow" and result.get("action") == "special"
		for point in result.route:
			_line(previous,point,width*(1.8 if pierce else 1.0),color)
			if pierce:
				# Short exit fins make penetration legible at each actual surface.
				for side in [-1,1]:
					_line(point-direction*.38+right*.14*side,point,width,color)
			previous = point
		_line(previous,end,width*(1.8 if pierce else 1.0),color)
		if result.weapon == "launcher":
			_line(muzzle+right*.09*size,end+right*.09*size,.025*size,color)
			_line(muzzle-right*.09*size,end-right*.09*size,.025*size,color)
	for blast in result.blasts:
		if result.get("shield",false) or (result.weapon == "launcher" and result.get("flight",false)): continue
		_circle(blast.origin,right,up,blast.radius,.022*size,color)
		_circle(blast.origin,right,direction,blast.radius,.022*size,color)
func _draw_contacts() -> void:
	var direction:Vector3=result.direction
	var right:=direction.cross(Vector3.UP).normalized()
	var up:=right.cross(direction).normalized()
	var end:Vector3=result.end
	for contact in result.contacts:
		if contact.point == null: continue
		var hit_color := Color("#fff4a8") if contact.get("shattered",false) else (Color("#ffad49") if contact.get("role","") == "armored" else Color("#e8fcff"))
		var radius := .26 if contact.get("shattered",false) else .12
		if result.weapon == "launcher": radius *= float(contact.get("falloff",1.0))
		var point: Vector3 = contact.point
		if contact.get("grazed",false):
			var axis: Vector3 = result.origin + direction*direction.dot(point-result.origin)
			_line(axis,point,.018,hit_color)
		if result.weapon == "rift":
			var notch := (right*.84+up*.54)*(.34 if result.action == "special" else .17)
			_line(point-notch,point+notch,.03,hit_color)
		if contact.get("region","") == "head":
			_circle(point,right,up,.17,.025,Color("#fff4a8"))
			for side in [-1,1]:
				_line(point+right*.22*side-up*.07,point+right*.30*side,.025,hit_color)
				_line(point+right*.30*side,point+right*.22*side+up*.07,.025,hit_color)
		elif contact.get("region") == "guard":
			var tangent: Vector3 = contact.get("tangent",right)
			point += Vector3(contact.normal)*.04
			for i in 4:
				var streak := (tangent+(i-1.5)*up*.57).normalized()
				_line(point+streak*.075, point+streak*(.36+.13*(i%2)),.034,Color("#ffa136"))
		elif contact.get("region") == "core" or (not contact.has("region") and contact.get("role")=="armored"):
			if contact.get("region") == "core":
				for i in 4:
					var axis := right*cos(i*PI*.5)+up*sin(i*PI*.5)
					_line(point+axis*.25,point+axis*.42,.032,Color("#35ece2"))
				radius = .22
				hit_color = Color("#4cfff3")
			for index in 4:
				var a := PI*.5*index
				var b := PI*.5*(index+1)
				_line(point+(right*cos(a)+up*sin(a))*radius,point+(right*cos(b)+up*sin(b))*radius,.025,hit_color)
		else:
			_line(point-right*radius-up*radius,point+right*radius+up*radius,.025,hit_color)
			_line(point-right*radius+up*radius,point+right*radius-up*radius,.025,hit_color)
		if contact.get("shattered",false):
			for index in 8:
				var radial := right*cos(index*TAU/8)+up*sin(index*TAU/8)
				_line(point+radial*.16,point+radial*.4,.024,hit_color)
	if result.wall and not result.hit:
		_line(end-right*.14,end+right*.14,.04,Color("#ff684e"))
		_line(end-up*.14,end+up*.14,.04,Color("#ff684e"))

func _process(delta: float) -> void:
	if RenderingServer.frame_pre_draw.is_connected(_release_frame): return
	# The prior render interval predates a physics-fired shot; never age it before its birth.
	if result.weapon == "rift":
		if rift_drawn: age += delta
	else:
		age = (Time.get_ticks_usec()-spawned_usec)/1000000.0
	if result.weapon == "launcher" and result.get("flight",false) and age < lifetime:
		var step := mini(3,floori(age/lifetime*4.0))
		if step != blast_step:
			blast_step = step
			if blast_frames.is_empty(): _build_geometry(_shot_color)
			else: blast_model.mesh = blast_frames[step]
	var alpha := maxf(0.0,1.0-age/lifetime)
	for material in materials: material.albedo_color.a = alpha
	for spark in sparks: spark.modulate.a = alpha
	if age >= lifetime:
		if pooled:
			hide()
			set_process(false)
			result = {}
		else: queue_free()

func _exit_tree() -> void:
	if RenderingServer.frame_post_draw.is_connected(_rift_first_draw):
		RenderingServer.frame_post_draw.disconnect(_rift_first_draw)
	if RenderingServer.frame_pre_draw.is_connected(_release_frame):
		RenderingServer.frame_pre_draw.disconnect(_release_frame)
	blast_frames = []
	if is_instance_valid(blast_model): blast_model.mesh = null
	if is_instance_valid(model): model.mesh = null
	geometry = null
	materials.clear()
	result = {}
