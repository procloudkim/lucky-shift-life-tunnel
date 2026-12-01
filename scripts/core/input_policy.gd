extends RefCounted

# Chrome --headless still uses Godot's "web" display; it is not a headless Godot runtime.
static func enabled() -> bool:
	return DisplayServer.get_name() != "headless" and "--no-desktop-input" not in OS.get_cmdline_user_args()

static func set_mouse_mode(mode: Input.MouseMode) -> void:
	if enabled(): Input.mouse_mode = mode

static func focus(control: Control) -> void:
	if enabled(): control.grab_focus()
