extends SceneTree
var audio
var phase := "candidate"
var cap := 30
var record := {}
var skips := []
var frame_ms := []
var previous_usec := 0
var capture: AudioEffectCapture
var pcm_peak := 0.0
var pcm_samples := 0
var pcm_over_limit := 0

func _initialize() -> void: run.call_deferred()
func tick(_delta: float) -> void:
	var now := Time.get_ticks_usec()
	if previous_usec>0: frame_ms.append((now-previous_usec)/1000.0)
	previous_usec = now
	if audio!=null and audio._playback!=null:
		var count: int = audio._playback.get_skips()
		if skips.is_empty() or skips.back().skips != count:
			skips.append({"at_ms":now/1000.0,"skips":count,"frame_ms":frame_ms.back() if not frame_ms.is_empty() else 0})
	if capture!=null:
		for sample in capture.get_buffer(capture.get_frames_available()):
			var peak := maxf(absf(sample.x),absf(sample.y))
			pcm_peak=maxf(pcm_peak,peak)
			pcm_samples+=1
			if peak >= 1.0: pcm_over_limit+=1
func run() -> void:
	if not preload("res://harness/native_input.gd").require_isolated_desktop(self): return
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--phase="):phase=argument.trim_prefix("--phase=")
		if argument.begins_with("--fps="):cap=argument.trim_prefix("--fps=").to_int()
	assert(phase.is_valid_identifier())
	Engine.max_fps=cap
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	capture=AudioEffectCapture.new()
	capture.buffer_length=1.0
	AudioServer.add_bus_effect(0,capture)
	audio=load("res://build/validation/combat-readability/audio-before.gd" if phase=="before" else "res://scripts/audio/sfx_gen.gd").new()
	root.add_child(audio)
	audio.unlock()
	process_frame.connect(func():tick(0))
	var phases := []
	for stage in ["startup","lobby","running","rapid","overlap"]:
		var before: int=audio._playback.get_skips()
		for frame in 120:
			if stage in ["rapid","overlap"] and frame%2==0:audio.play_shot("bow",true)
			if stage=="overlap" and frame%12==0:
				audio.play_chime();audio.play_shift(1.0);audio.play_heartbeat()
				audio.star_active=true
			await physics_frame
			await create_timer(0,false,true).timeout
		phases.append({"stage":stage,"skips_added":audio._playback.get_skips()-before})
	var total: int=audio._playback.get_skips()
	var output_latency := AudioServer.get_output_latency()
	var diagnostics := {}
	if phase != "before":
		diagnostics = {"generator_pre_limit_peak":audio.pre_limit_peak,"generator_limit_ratio":float(audio.limited_samples)/maxi(1,audio.mixed_samples),"clip_calls":audio.clip_calls,"voice_drops":audio.voice_drops}
		var boundaries := {}
		for kind in audio._clips:
			var data: PackedByteArray = audio._clips[kind].data
			boundaries[kind] = {"first":data.decode_s16(0)/32767.0,"last":data.decode_s16(data.size()-2)/32767.0}
		diagnostics.clip_boundaries = boundaries
	audio.queue_free();audio=null
	await create_timer(.15).timeout
	AudioServer.remove_bus_effect(0,AudioServer.get_bus_effect_count(0)-1)
	capture=null
	frame_ms.sort()
	record={"diagnostics":diagnostics,"pcm_sample_count":pcm_samples,"pcm_over_limit_ratio":float(pcm_over_limit)/maxi(1,pcm_samples),"phase":phase,"cap":cap,"phases":phases,"skips":total,"skip_timeline":skips,"frame_ms_p50":frame_ms[int(frame_ms.size()*.5)],"frame_ms_p95":frame_ms[int(frame_ms.size()*.95)],"frame_ms_max":frame_ms.back(),"software_output_peak":pcm_peak,"device_reported_output_latency_ms":output_latency*1000.0}
	var out:="res://build/validation/combat-readability/audio-%s-%d.json"%[phase,cap]
	FileAccess.open(out,FileAccess.WRITE).store_string(JSON.stringify(record,"  "))
	print("AUDIO AUDIT ",JSON.stringify(record))
	quit()
