extends SceneTree


func _initialize() -> void:
	var manifest = JSON.parse_string(FileAccess.get_file_as_string("res://assets/MANIFEST.json"))
	if not manifest is Dictionary or not manifest.has("assets"):
		push_error("Cannot generate notices without the asset manifest")
		quit(1)
		return
	var text := FileAccess.get_file_as_string("res://LICENSE") + "\nASSET CREDITS\n"
	for asset in manifest.assets:
		text += "\n%s | %s\n%s\n%s\n" % [asset.id, asset.author, asset.origin, asset.license]
	text += "\nNOTO SANS KR (SIL OPEN FONT LICENSE 1.1)\n" + FileAccess.get_file_as_string("res://assets/fonts/OFL.txt")
	text += "\nPROCEDURAL AUDIO\nMusic and sound effects: LUCKY SHIFT: LIFE TUNNEL, synthesized in scripts/audio/sfx_gen.gd.\n"
	text += "\nCUSTOM WEB ENGINE\nGodot 4.7 commit 5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88 (MIT).\nSingle-thread WorkerThreadPool group cleanup patch: harness/patches/godot47-single-thread-groups.patch.\nWeb native sample loops and bounded position reports: harness/patches/godot47-web-sample-loops.patch.\nReproducible build: harness/build_web_template.ps1; Emscripten 4.0.20; SCons 4.10.0; threads=no, production=yes, lto=thin.\nUpstream source: https://github.com/godotengine/godot/tree/5b4e0cb0fd279832bbdd69fed5354d4e5ad26f88\n"
	text += "\nGODOT ENGINE\n" + Engine.get_license_text()
	text += "\nGODOT THIRD-PARTY COPYRIGHTS\n" + JSON.stringify(Engine.get_copyright_info(), "\t")
	var licenses := Engine.get_license_info()
	for name in licenses:
		text += "\n\n%s\n%s" % [name, licenses[name]]
	for directory in ["res://build/web", "res://build/win"]:
		var error := DirAccess.make_dir_recursive_absolute(directory)
		if error != OK:
			push_error("Cannot create notice directory: " + directory)
			quit(1)
			return
		var file := FileAccess.open(directory.path_join("NOTICES.txt"), FileAccess.WRITE)
		if file == null:
			push_error("Cannot write notices: " + directory)
			quit(1)
			return
		file.store_string(text)
	print("Distribution notices: %d assets, Godot MIT and %d third-party license texts" % [manifest.assets.size(), licenses.size()])
	quit()
