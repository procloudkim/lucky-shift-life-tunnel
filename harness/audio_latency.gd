extends SceneTree
const Synth:=preload("res://scripts/audio/sfx_gen.gd")
var audio
var capture:AudioEffectCapture
func _initialize()->void:run.call_deferred()
func run()->void:
	if not preload("res://harness/native_input.gd").require_isolated_desktop(self): return
	Engine.max_fps=120
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	AudioServer.add_bus()
	var bus:=AudioServer.bus_count-1
	AudioServer.set_bus_name(bus,"LatencyProbe")
	capture=AudioEffectCapture.new();capture.buffer_length=.5
	AudioServer.add_bus_effect(bus,capture)
	audio=Synth.new();root.add_child(audio);audio.unlock()
	audio._effects.bus="LatencyProbe"
	var rows:=[]
	for kind in ["blade","staff","bow","launcher","rift","chime","shift","heartbeat"]:
		await create_timer(.45).timeout
		capture.clear_buffer()
		var start:=Time.get_ticks_usec()
		audio._play_clip(kind)
		var found:=false
		while Time.get_ticks_usec()-start<300000:
			await process_frame
			var data:=capture.get_buffer(capture.get_frames_available())
			for i in data.size():
				if data[i].length_squared()>.00000001:
					rows.append({"kind":kind,"software_onset_observed_upper_ms":(Time.get_ticks_usec()-start)/1000.0,"capture_block_frames":data.size(),"first_sample_index":i})
					found=true;break
			if found:break
		assert(found,"effect never reached software output")
	var report:={"poll_cap":120,"measurement":"input call to first nonzero software bus frame; upper bound includes frame polling, not speaker latency","rows":rows,"skips":audio._playback.get_skips(),"voice_drops":audio.voice_drops,"device_reported_latency_ms":AudioServer.get_output_latency()*1000}
	audio.free();audio=null
	await create_timer(.15).timeout
	AudioServer.remove_bus(bus);capture=null
	FileAccess.open("res://build/validation/combat-readability/audio-latency.json",FileAccess.WRITE).store_string(JSON.stringify(report,"  "))
	print("AUDIO LATENCY COMPLETE ",JSON.stringify(report))
	quit()
