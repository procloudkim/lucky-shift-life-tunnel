extends SceneTree
func _initialize()->void:run.call_deferred()
func run()->void:
	var original=load("res://build/validation/combat-readability/audio-before.gd")
	var current=load("res://scripts/audio/sfx_gen.gd").new()
	var rows:=[]
	for kind in ["bow","chime","shift"]:
		var a=original.new();var b=original.new()
		for instance in [a,b]:
			if kind=="bow":instance.play_shot("bow")
			elif kind=="chime":instance.play_chime()
			else:instance.play_shift(1)
			auto_advance(instance,230)
		var continuation:float=b.render_frames(1)[0].x
		if kind=="bow":a.play_shot("bow")
		elif kind=="chime":a.play_chime()
		else:a.play_shift(1)
		var interrupted:float=a.render_frames(1)[0].x
		var clip:AudioStreamWAV=current._make_clip(kind)
		rows.append({"kind":kind,"old_retrigger_discontinuity":absf(continuation-interrupted),"new_added_first_sample":clip.data.decode_s16(0)/32767.0,"new_tail_to_silence":clip.data.decode_s16(clip.data.size()-2)/32767.0,"new_method":"independent overlapping voices; previous voice is not reset"})
		a.free();b.free()
	current.free()
	FileAccess.open("res://build/validation/combat-readability/audio-waveform.json",FileAccess.WRITE).store_string(JSON.stringify(rows,"  "))
	print("AUDIO WAVEFORM COMPLETE ",JSON.stringify(rows))
	quit()
func auto_advance(instance,count:int)->void:instance.render_frames(count)
