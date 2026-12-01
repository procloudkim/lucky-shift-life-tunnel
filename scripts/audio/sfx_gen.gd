extends Node

const SAMPLE_RATE := 22050.0
const FEVER_NOTES := [523.25, 659.25, 783.99, 1046.5]
const NOTES := [130.8128, 155.5635, 195.9977, 233.0819, 195.9977, 155.5635, 116.5409, 155.5635]

var unlocked := false
var wind_pitch := 1.0
var wind_gain := 0.0
var chime_time := -1.0
var chime_pitch := 1.0
var chime_gain := 1.0
var rarity_calls := 0
var _rarity_voice := AudioStreamPlaybackPolyphonic.INVALID_ID
var burst_time := -1.0
var heartbeat_time := -1.0
var shot_time := -1.0
var shot_pitch := 260.0
var shot_voices: Array[Dictionary] = []
var _last_shot_at := -1.0
var _last_shot_start := 0.0
var hit_time := -1.0
var hit_pitch := 1200.0
var star_active := false
var _time := 0.0
var _wind_phase := 0.0
var _note_phase := 0.0
var _burst_power := 0.0
var _player: AudioStreamPlayer
var _playback: AudioStreamGeneratorPlayback
var _web_layers := {}
var _effects: AudioStreamPlayer
var _last_web_clip_end := 0
var _polyphony: AudioStreamPlaybackPolyphonic
var _clips := {}
var pre_limit_peak := 0.0
var limited_samples := 0
var mixed_samples := 0
var voice_drops := 0
var clip_calls := 0


func _ready() -> void:
	set_process(false)
	set_process_input(DisplayServer.get_name() != "headless")
	if DisplayServer.get_name() != "headless":
		for kind in ["blade","staff","bow","bow_pierce","staff_charge","launcher","rift","rift_cut","hit","armor","shatter","weakpoint","chime","shift","heartbeat","push_off","land"]:
			_clips[kind] = _make_clip(kind)
		if OS.has_feature("web"):
			for kind in ["music", "wind", "fever"]:
				_clips[kind] = _make_loop(kind)


func _input(event: InputEvent) -> void:
	if event.is_pressed() and (event is InputEventKey or event is InputEventMouseButton or event is InputEventScreenTouch):
		unlock()


func unlock() -> void:
	if unlocked or DisplayServer.get_name() == "headless":
		return
	if OS.has_feature("web"):
		# Browser sample playback continues while single-thread rendering blocks the mixer.
		_player = _start_loop("music")
		_web_layers.wind = _start_loop("wind", -80.0)
		_web_layers.fever = _start_loop("fever", -80.0)
		var cue := AudioStreamPlayer.new()
		cue.stream = _clips.chime
		cue.playback_type = AudioServer.PLAYBACK_TYPE_SAMPLE
		add_child(cue)
		_web_layers.rarity = cue
	else:
		var stream := AudioStreamGenerator.new()
		stream.mix_rate = SAMPLE_RATE
		stream.buffer_length = 0.16
		# Synthesize the initial ring before the mixer can request its first sample.
		var probe := stream.instantiate_playback() as AudioStreamGeneratorPlayback
		var initial := render_frames(probe.get_frames_available(), false)
		probe = null
		_player = AudioStreamPlayer.new()
		_player.stream = stream
		_player.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
		add_child(_player)
		# Start inside the first input callback so Godot can resume its WebAudio context.
		_player.stream_paused = true
		_player.play()
		_playback = _player.get_stream_playback() as AudioStreamGeneratorPlayback
		if _playback != null: _playback.push_buffer(initial)
		_player.stream_paused = false
	_effects = AudioStreamPlayer.new()
	var polyphonic := AudioStreamPolyphonic.new()
	polyphonic.polyphony = 15 if OS.has_feature("web") else 16
	_effects.stream = polyphonic
	_effects.playback_type = AudioServer.PLAYBACK_TYPE_STREAM
	add_child(_effects)
	_effects.play()
	_polyphony = _effects.get_stream_playback() as AudioStreamPlaybackPolyphonic
	unlocked = (_playback != null or not _web_layers.is_empty()) and _polyphony != null
	set_process(unlocked)
	set_process_input(not unlocked)


func play_footfall(landing: bool) -> void:
	_play_clip("land" if landing else "push_off")


func play_heartbeat() -> void:
	heartbeat_time = 0.0
	_play_clip("heartbeat")


func play_chime() -> void:
	chime_time = 0.0
	chime_pitch = 1.0
	chime_gain = 1.0
	_play_clip("chime")


func play_shift(power: float) -> void:
	burst_time = 0.0
	_burst_power = clampf(power, 0.0, 1.0)
	_play_clip("shift", 1.0, linear_to_db((0.18 + _burst_power * .12) / .3))


func play_shot(weapon: String, haste: bool = false, at: float = -1.0, special: bool = false) -> void:
	shot_time = 0.0
	var speed := 1.35 if haste and not special else 1.0
	shot_pitch = 176.0 if special else float({"blade":180,"staff":520,"bow":495,"launcher":110,"rift":700}.get(weapon,260))*speed
	var start := _time
	if at >= _last_shot_at and _last_shot_at >= 0.0:
		start = maxf(_time, _last_shot_start + at - _last_shot_at)
	_last_shot_at = at
	_last_shot_start = start
	var clip: String = {"bow":"bow_pierce","staff":"staff_charge","rift":"rift_cut"}.get(weapon,weapon) if special else weapon
	_play_clip(clip, .70 if special and weapon == "launcher" else speed)
	if _polyphony == null: shot_voices.append({"start":start,"pitch":shot_pitch,"clip":clip,"speed":speed,"duration":.20 if clip == "bow_pierce" else (.16 if clip in ["staff_charge","rift_cut"] else .10)})
	# Keep the same bounded voice budget for fast primary fire.
	if shot_voices.size() > 8: shot_voices.pop_front()


func play_bomb_cue(phase: String) -> void:
	match phase:
		"latch": _play_clip("armor",1.28,-4.0)
		"warning": _play_clip("hit",1.85,-6.0)
		"blast": _play_clip("shift",.72,-3.0)


func play_hit(kind: String) -> void:
	hit_time = 0.0
	hit_pitch = float({"hit":1300,"armor":2100,"shatter":420,"weakpoint":2600}.get(kind,1300))
	_play_clip(kind)


func _process(delta: float) -> void:
	if not _web_layers.is_empty():
		_time += delta
		_web_layers.wind.pitch_scale = wind_pitch
		_web_layers.wind.volume_db = linear_to_db(maxf(0.0001, wind_gain))
		_web_layers.fever.volume_db = 0.0 if star_active else -80.0
	elif _playback != null:
		var count := _playback.get_frames_available()
		if count > 0:
			_playback.push_buffer(render_frames(count, false))
	else:
		return
	for key in ["shot_time","hit_time","chime_time","burst_time","heartbeat_time"]:
		var age: float = get(key)
		if age >= 0.0:
			age += delta
			set(key, -1.0 if age > float({"shot_time":.1,"hit_time":.08,"chime_time":.4,"burst_time":.32,"heartbeat_time":.38}[key]) else age)


func render_frames(count: int, include_effects: bool = true) -> PackedVector2Array:
	var frames := PackedVector2Array()
	frames.resize(count)
	for index in count:
		var beat := _time / 0.45
		var note: float = NOTES[int(beat) % NOTES.size()]
		_note_phase = fposmod(_note_phase + note / SAMPLE_RATE, 1.0)
		var music := sin(_note_phase * TAU) * pow(sin(fposmod(beat, 1.0) * PI), 2.0) * 0.055
		music += sin(_time * TAU * 65.4064) * 0.025
		_wind_phase = fposmod(_wind_phase + 173.0 * wind_pitch / SAMPLE_RATE, 1.0)
		var wind := sin(_wind_phase * TAU) + 0.5 * sin(_wind_phase * TAU * 7.0)
		wind += 0.25 * sin(_wind_phase * TAU * 13.0)
		var sample := music + wind * wind_gain * 0.045
		if star_active:
			var fever_note: float = FEVER_NOTES[int(_time * 8) % 4]
			sample += sin(_time * TAU * fever_note) * 0.035 * pow(sin(fposmod(_time * 8, 1.0) * PI), 2)
		if include_effects and heartbeat_time >= 0.0:
			var beat_age := heartbeat_time if heartbeat_time < 0.14 else heartbeat_time - 0.14
			sample += sin(beat_age * TAU * 68.0) * minf(1.0, beat_age / 0.004) * exp(-beat_age * 38.0) * 0.2
			heartbeat_time += 1.0 / SAMPLE_RATE
			if heartbeat_time > 0.38:
				heartbeat_time = -1.0
		for voice in (shot_voices if include_effects else []):
			var age: float = _time - voice.start
			if age < 0.0: continue
			if voice.clip in ["bow","bow_pierce"]:
				sample += _crossbow_sample(age*float(voice.speed),voice.clip == "bow_pierce")
			elif voice.clip == "rift_cut" and age < .16:
				sample += _rift_cut(age)
			elif voice.clip == "staff_charge" and age < .16:
				sample += _staff_charge(age)
			elif age < 0.1:
				sample += sin(age*TAU*float(voice.pitch))*minf(1.0,age/.003)*exp(-age*65)*.12
		if include_effects and not shot_voices.is_empty() and _time - float(shot_voices[0].start) >= float(shot_voices[0].duration): shot_voices.pop_front()
		if include_effects and hit_time >= 0.0:
			sample += sin(hit_time*TAU*hit_pitch)*sin(hit_time*TAU*170)*exp(-hit_time*70)*.07
			hit_time += 1.0/SAMPLE_RATE
			if hit_time > .08: hit_time = -1.0
		if include_effects and shot_time >= 0.0:
			shot_time += 1.0/SAMPLE_RATE
			if shot_time > .1: shot_time = -1.0
		if include_effects and chime_time >= 0.0:
			var attack := minf(chime_time / 0.005, 1.0)
			sample += attack * exp(-chime_time * 12.0) * 0.19 * chime_gain * (sin(chime_time * TAU * 1046.5 * chime_pitch) + 0.5 * sin(chime_time * TAU * 1568.0 * chime_pitch))
			chime_time += 1.0 / SAMPLE_RATE
			if chime_time > 0.4:
				chime_time = -1.0
		if include_effects and burst_time >= 0.0:
			var attack := minf(burst_time / 0.003, 1.0)
			var phase := TAU * (190.0 * burst_time - 180.0 * burst_time * burst_time)
			sample += attack * exp(-burst_time * 17.0) * (0.18 + _burst_power * 0.12) * sin(phase)
			burst_time += 1.0 / SAMPLE_RATE
			if burst_time > 0.32:
				burst_time = -1.0
		pre_limit_peak = maxf(pre_limit_peak,absf(sample))
		mixed_samples += 1
		if absf(sample) > .8: limited_samples += 1
		sample = clampf(sample, -0.8, 0.8)
		frames[index] = Vector2(sample, sample)
		_time += 1.0 / SAMPLE_RATE
	return frames


func _start_loop(kind: String, volume_db: float = 0.0) -> AudioStreamPlayer:
	var layer := AudioStreamPlayer.new()
	layer.stream = _clips[kind]
	layer.playback_type = AudioServer.PLAYBACK_TYPE_SAMPLE
	layer.volume_db = volume_db
	add_child(layer)
	layer.play()
	return layer


func _make_loop(kind: String) -> AudioStreamWAV:
	var duration: float = {"music":3.6, "wind":1.0, "fever":0.5}[kind]
	var count := roundi(duration * SAMPLE_RATE)
	var data := PackedByteArray()
	data.resize(count * 2)
	var note_phase := 0.0
	for index in count:
		var t := index / SAMPLE_RATE
		var value := 0.0
		if kind == "music":
			var beat := t / 0.45
			note_phase = fposmod(note_phase + float(NOTES[int(beat) % NOTES.size()]) / SAMPLE_RATE, 1.0)
			value = sin(note_phase * TAU) * pow(sin(fposmod(beat, 1.0) * PI), 2.0) * 0.055
			value += sin(t * TAU * 65.4064) * 0.025
			# The bass period does not divide the phrase; taper only its loop boundary.
			value *= minf(1.0, minf(index, count - 1 - index) / (SAMPLE_RATE * 0.008))
		elif kind == "wind":
			var phase := t * TAU * 173.0
			value = (sin(phase) + 0.5 * sin(phase * 7) + 0.25 * sin(phase * 13)) * 0.045
		else:
			var note: float = FEVER_NOTES[int(t * 8) % 4]
			value = sin(t * TAU * note) * 0.035 * pow(sin(fposmod(t * 8, 1.0) * PI), 2)
		data.encode_s16(index * 2, roundi(value * 32767))
	var clip := AudioStreamWAV.new()
	clip.format = AudioStreamWAV.FORMAT_16_BITS
	clip.mix_rate = int(SAMPLE_RATE)
	clip.loop_mode = AudioStreamWAV.LOOP_FORWARD
	clip.loop_end = count
	clip.data = data
	return clip


func _staff_charge(t: float) -> float:
	return (sin(TAU*(210*t+900*t*t))+.36*sin(TAU*630*t))*minf(t/.007,1.0)*exp(-t*31)*.12


func _play_clip(kind: String, pitch: float = 1.0, volume_db: float = 0.0) -> int:
	if _polyphony != null and _clips.has(kind):
		clip_calls += 1
		var voice := _polyphony.play_stream(_clips[kind],0.0,volume_db,pitch,AudioServer.PLAYBACK_TYPE_SAMPLE if OS.has_feature("web") else AudioServer.PLAYBACK_TYPE_STREAM)
		if voice == AudioStreamPlaybackPolyphonic.INVALID_ID:
			voice_drops += 1
		elif OS.has_feature("web"):
			var duration := float(_clips[kind].get_length())/pitch
			_last_web_clip_end = maxi(_last_web_clip_end,Time.get_ticks_usec()+ceili(duration*1000000.0))
		return voice
	return AudioStreamPlaybackPolyphonic.INVALID_ID


# The single latch and string snap give way to a second, lower resonant impulse on a pierce.
func _crossbow_sample(t: float, pierce: bool) -> float:
	if t >= (.20 if pierce else .10): return 0.0
	var snap := sin(TAU*(1370*t-1700*t*t)) + .55*sin(TAU*2280*t)
	var sample := snap*minf(t/.0015,1.0)*exp(-115*t)*.085
	if pierce:
		var tail := maxf(0.0,t-.025)
		sample += minf(tail/.004,1.0)*exp(-26*tail)*(.15*sin(TAU*176*tail)+.055*sin(TAU*351*tail))
	else:
		sample += .065*minf(t/.002,1.0)*exp(-56*t)*sin(TAU*495*t)
	return sample * clampf(((.20 if pierce else .10)-t)/.008,0.0,1.0)


static func _rift_cut(t: float) -> float:
	var split := maxf(t-.040,0.0)
	return .12*sin(TAU*(410.0*t-760.0*t*t))*minf(t/.003,1.0)*exp(-t*38.0) + .10*sin(TAU*205.0*split)*minf(split/.004,1.0)*exp(-split*33.0)


func _make_clip(kind: String) -> AudioStreamWAV:
	var duration := float({"bow_pierce":.20,"staff_charge":.16,"rift_cut":.16,"chime":.4,"shift":.32,"heartbeat":.38,"land":.15,"push_off":.11,"hit":.08,"armor":.08,"shatter":.08,"weakpoint":.08}.get(kind,.1))
	var count := ceili(duration*SAMPLE_RATE)+1
	var data := PackedByteArray()
	data.resize(count*2)
	for index in count:
		var t := index/SAMPLE_RATE
		var value := 0.0
		if kind == "chime":
			value = minf(t/.005,1.0)*exp(-t*12)*.19*(sin(t*TAU*1046.5)+.5*sin(t*TAU*1568))
		elif kind == "shift":
			value = minf(t/.003,1.0)*exp(-t*17)*.3*sin(TAU*(190*t-180*t*t))
		elif kind == "push_off":
			value = .12*sin(TAU*(220*t+1300*t*t))*sin(TAU*560*t)*minf(t/.012,1.0)*exp(-t*27)
		elif kind == "land":
			value = minf(t/.003,1.0)*(.25*sin(TAU*(115*t-190*t*t))*exp(-t*28)+.06*sin(TAU*870*t)*exp(-t*95))
		elif kind == "heartbeat":
			# Sum both pulses continuously instead of replacing the first at 140ms.
			for offset in [0.0,.14]:
				var age: float = t-offset
				if age>=0: value+=sin(age*TAU*68)*minf(1.0,age/.004)*exp(-age*38)*.2
		elif kind in ["bow","bow_pierce"]:
			value = _crossbow_sample(t,kind == "bow_pierce")
		elif kind == "rift_cut": value = _rift_cut(t)
		elif kind == "staff_charge": value = _staff_charge(t)
		elif kind in ["hit","armor","shatter","weakpoint"]:
			var pitch: float={"hit":1300,"armor":2100,"shatter":420,"weakpoint":2600}[kind]
			value=sin(t*TAU*pitch)*sin(t*TAU*170)*exp(-t*70)*.07
		else:
			var pitch: float={"blade":180,"staff":520,"bow":920,"launcher":110,"rift":700}[kind]
			value=sin(t*TAU*pitch)*minf(1.0,t/.003)*exp(-t*65)*.12
		value *= clampf((duration-t)/.008,0.0,1.0)
		data.encode_s16(index*2,int(round(value*32767)))
	var clip := AudioStreamWAV.new()
	clip.format=AudioStreamWAV.FORMAT_16_BITS
	clip.mix_rate=int(SAMPLE_RATE)
	clip.data=data
	return clip


func _exit_tree() -> void:
	shutdown()


func remaining_web_clip_seconds() -> float:
	return maxf(0.0,(_last_web_clip_end-Time.get_ticks_usec())/1000000.0)


func shutdown() -> void:
	shot_voices.clear()
	_last_shot_at = -1.0
	hit_time = -1.0
	set_process(false)
	set_process_input(false)
	if is_instance_valid(_player):
		_player.stop()
		_player.stream = null
		_player.queue_free()
	for layer in _web_layers.values():
		layer.stop()
		layer.stream = null
		layer.queue_free()
	_web_layers.clear()
	if is_instance_valid(_effects):
		if OS.has_feature("web") and _polyphony != null: _polyphony.stop()
		_effects.stop()
		_effects.stream = null
		_effects.queue_free()
	_rarity_voice = AudioStreamPlaybackPolyphonic.INVALID_ID
	_polyphony = null
	_effects = null
	_clips.clear()
	_playback = null
	_player = null
	unlocked = false
	star_active = false


func play_rarity(rank: int, event: String) -> void:
	if rank < 1 or rank > 5: return
	rarity_calls += 1
	chime_time = 0.0
	chime_pitch = [0.75,0.9,1.05,1.2,1.4][rank-1] * float({"active":1.15,"spent":0.92,"end":0.7,"unlock":1.1}.get(event,1.0))
	chime_gain = 0.42
	if not _web_layers.is_empty():
		# A dedicated slot safely replaces even an already-ended Web sample; total SFX voices stay 16.
		var cue: AudioStreamPlayer = _web_layers.rarity
		cue.pitch_scale = chime_pitch
		cue.volume_db = linear_to_db(chime_gain)
		cue.play()
		clip_calls += 1
		return
	# One quiet cue voice replaces the previous one, regardless of targets hit.
	if _polyphony != null and _rarity_voice != AudioStreamPlaybackPolyphonic.INVALID_ID:
		_polyphony.stop_stream(_rarity_voice)
	_rarity_voice = _play_clip("chime",chime_pitch,linear_to_db(chime_gain))
