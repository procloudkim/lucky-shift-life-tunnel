extends SubViewportContainer
const Appearance := preload("res://scripts/player/character_appearance.gd")
var viewport:SubViewport
var avatar:Appearance
var identity:=""
func _ready() -> void:
	custom_minimum_size=Vector2(140,190)
	mouse_filter=Control.MOUSE_FILTER_IGNORE
	stretch=true
	viewport=SubViewport.new()
	viewport.size=Vector2i(280,380)
	viewport.own_world_3d=true
	viewport.transparent_bg=true
	viewport.render_target_update_mode=SubViewport.UPDATE_WHEN_VISIBLE
	add_child(viewport)
	var camera:=Camera3D.new()
	camera.position=Vector3(0,1.3,3.7)
	camera.projection=Camera3D.PROJECTION_ORTHOGONAL
	camera.size=3.05
	viewport.add_child(camera)
	var light:=DirectionalLight3D.new()
	light.rotation_degrees=Vector3(-30,-25,0)
	light.light_energy=2.0
	viewport.add_child(light)
	var env:=WorldEnvironment.new()
	env.environment=Environment.new()
	env.environment.ambient_light_source=Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color=Color(.7,.75,.85)
	env.environment.ambient_light_energy=.65
	viewport.add_child(env)
	avatar=Appearance.new()
	avatar.rotation.y=-.4
	viewport.add_child(avatar)
func show_profile(profile:Dictionary) -> void:
	visible=not profile.is_empty()
	if profile.is_empty(): identity="";return
	identity=profile.id
	if avatar.display_profile != profile:
		avatar.configure(profile)
func _exit_tree() -> void:
	avatar=null
	viewport=null
