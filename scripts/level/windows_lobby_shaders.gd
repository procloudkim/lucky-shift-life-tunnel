extends RefCounted

# ANGLE requests each shader by its own cache key. Only offer blobs produced
# by this engine build and this exact graphics driver on the packaging machine.
static func install() -> void:
	if not OS.has_feature("windows") or DisplayServer.get_name() == "headless":
		return
	if RenderingServer.get_current_rendering_driver_name() != "opengl3_angle":
		return
	var device := [Engine.get_version_info().hash, RenderingServer.get_video_adapter_vendor(),
		RenderingServer.get_video_adapter_name(), RenderingServer.get_video_adapter_api_version()]
	var signature := JSON.stringify(device).sha256_text()
	print_verbose("G005_LOBBY_SHADER_DEVICE ", signature)
	var shipped := OS.get_executable_path().get_base_dir().path_join("lobby_shaders").path_join(signature)
	if not DirAccess.dir_exists_absolute(shipped):
		return
	var cache := ProjectSettings.globalize_path("user://shader_cache/EGL")
	if DirAccess.make_dir_recursive_absolute(cache) != OK:
		return
	var installed := 0
	for filename in DirAccess.get_files_at(shipped):
		if filename.get_extension() != "cache":
			continue
		var target := cache.path_join(filename)
		if FileAccess.file_exists(target):
			continue
		# Publish a complete blob even if the game quits while the copy is in progress.
		var temporary := target + ".%d.tmp" % OS.get_process_id()
		if DirAccess.copy_absolute(shipped.path_join(filename), temporary) == OK:
			if not FileAccess.file_exists(target) and DirAccess.rename_absolute(temporary, target) == OK:
				installed += 1
		if FileAccess.file_exists(temporary):
			DirAccess.remove_absolute(temporary)
	print_verbose("G005_LOBBY_SHADERS_INSTALLED ", installed)
