extends RefCounted

func run() -> PackedStringArray:
	var failures: PackedStringArray = []
	var audio := preload("res://scripts/audio/sfx_gen.gd").new()
	for kind in ["music", "wind", "fever"]:
		var clip := audio._make_loop(kind)
		var count := clip.data.size() / 2
		var longest := 0
		var silence := 0
		var peak := 0.0
		var step := 0.0
		var square := 0.0
		var previous := clip.data.decode_s16((count - 1) * 2) / 32767.0
		for index in count:
			var value := clip.data.decode_s16(index * 2) / 32767.0
			peak = maxf(peak, absf(value))
			step = maxf(step, absf(value - previous))
			square += value * value
			silence = silence + 1 if absf(value) <= 0.00001 else 0
			longest = maxi(longest, silence)
			previous = value
		if clip.loop_end != count or clip.loop_mode != AudioStreamWAV.LOOP_FORWARD or clip.mix_rate != 22050:
			failures.append("Web loop dimensions: " + kind)
		# Fever notes intentionally fade to zero every 125ms; the continuous music does not.
		var silence_limit_ms := 3.0 if kind == "fever" else 0.5
		if peak > 0.09 or step > 0.04 or sqrt(square / count) < 0.01 or longest * 1000.0 / clip.mix_rate > silence_limit_ms:
			failures.append("Web loop continuity/headroom: " + kind)
		print("WEB LOOP %s: frames=%d peak=%.6f RMS=%.6f step=%.6f silence_ms=%.4f" % [kind,count,peak,sqrt(square/count),step,longest*1000.0/clip.mix_rate])
	# New sample assets do not advance the native generator or any gameplay clock.
	if audio._time != 0 or audio.unlocked:
		failures.append("Web loop synthesis must be side-effect free")
	audio.free()
	return failures
