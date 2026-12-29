# ==============================================================
# ====================== AUDIO MANAGER =========================
# ==============================================================
# Handles all sound effects and music playback.
# Provides volume control, looping, and prevents audio spam.
#
# AUTOLOAD: Available as `AudioManager` from any scene.
# SFX are pooled in a small set of AudioStreamPlayer nodes to
# avoid creating/destroying players on every call.

extends Node

# ======================= STATE =======================

var sfx_enabled: bool = true
var music_volume: float = 0.5
var sfx_volume: float = 0.3

var current_music: AudioStreamPlayer = null
var music_started: bool = false

# Trackers for looping animation sounds
var is_score_animating: bool = false
var is_write_animating: bool = false
var score_audio: AudioStreamPlayer = null
var text_audio: AudioStreamPlayer = null

# Players reused for short SFX (avoids spam and allocation)
var _move_audio: AudioStreamPlayer = null
var _flag_audio: AudioStreamPlayer = null

# Single dedicated loop for all geysers (boiling/on), independent of
# the pooled SFX so many geysers still produce exactly one loop.
var geyser_audio: AudioStreamPlayer = null
var _geyser_active: bool = false
const GEYSER_SOUND_PATH := "res://assets/audio/sfx/geyser.mp3"

# Single dedicated loop while oxygen drains inside Heavy Smoke.
var oxygen_audio: AudioStreamPlayer = null
var _oxygen_active: bool = false
const OXYGEN_SOUND_PATH := "res://assets/audio/sfx/oxygen.mp3"

# Single dedicated loop while any Chimney is on, shared by every
# chimney on the board so there is never more than one instance.
var chimney_audio: AudioStreamPlayer = null
var _chimney_active: bool = false
const CHIMNEY_SOUND_PATH := "res://assets/audio/sfx/chimney.mp3"

# Single shared Oil fire loop while any oil tile has fuel > 0.
var oil_fire_audio: AudioStreamPlayer = null
var _oil_fire_active: bool = false
const OIL_FIRE_SOUND_PATH := "res://assets/audio/sfx/oilyfire.mp3"
# The source loop is loud and plays for many tiles at once, so scale it
# below the normal SFX volume.
const OIL_FIRE_VOLUME_SCALE: float = 0.5

# Pool of generic SFX players
var _sfx_pool: Array[AudioStreamPlayer] = []
const SFX_POOL_SIZE: int = 8
var _sfx_pool_index: int = 0

# Running explosion-deafness tween (see duck_after_explosion).
var _duck_tween: Tween = null

# Adrenaline (Power keychain): music and SFX play faster while active.
var adrenaline_active: bool = false
const ADRENALINE_PITCH: float = 1.3


# ======================= LIFECYCLE =======================

# Creates the SFX pool and the music player once at startup.
func _ready() -> void:
	for _i in range(SFX_POOL_SIZE):
		var p := AudioStreamPlayer.new()
		p.bus = "Master"
		add_child(p)
		_sfx_pool.append(p)

	current_music = AudioStreamPlayer.new()
	current_music.bus = "Master"
	add_child(current_music)

	geyser_audio = AudioStreamPlayer.new()
	geyser_audio.bus = "Master"
	geyser_audio.volume_db = -80.0
	add_child(geyser_audio)

	oxygen_audio = AudioStreamPlayer.new()
	oxygen_audio.bus = "Master"
	oxygen_audio.volume_db = -80.0
	add_child(oxygen_audio)

	chimney_audio = AudioStreamPlayer.new()
	chimney_audio.bus = "Master"
	chimney_audio.volume_db = -80.0
	add_child(chimney_audio)

	oil_fire_audio = AudioStreamPlayer.new()
	oil_fire_audio.bus = "Master"
	oil_fire_audio.volume_db = -80.0
	add_child(oil_fire_audio)


# ======================= SFX METHODS =======================

# Enable or disable all sound effects.
# When disabled, every playing SFX is stopped immediately.
func set_sfx_enabled(enabled: bool) -> void:
	sfx_enabled = enabled
	if not enabled:
		stop_all_sfx()


# Set SFX volume (0.0 to 1.0). Updates every currently playing SFX.
func set_sfx_volume(volume: float) -> void:
	sfx_volume = clampf(volume, 0.0, 1.0)
	for p in _sfx_pool:
		if p.playing:
			p.volume_db = linear_to_db(sfx_volume)
	if geyser_audio != null and geyser_audio.playing and _geyser_active:
		geyser_audio.volume_db = linear_to_db(sfx_volume)
	if oxygen_audio != null and oxygen_audio.playing and _oxygen_active:
		oxygen_audio.volume_db = linear_to_db(sfx_volume)
	if chimney_audio != null and chimney_audio.playing and _chimney_active:
		chimney_audio.volume_db = linear_to_db(sfx_volume)
	if oil_fire_audio != null and oil_fire_audio.playing and _oil_fire_active:
		oil_fire_audio.volume_db = _oil_fire_volume_db(sfx_volume)


# Adrenaline raises the pitch of the music and every SFX player, so
# the whole mix feels rushed for the duration of the Power buff.
func set_adrenaline_active(active: bool) -> void:
	adrenaline_active = active
	var pitch: float = _current_pitch()
	if current_music != null:
		current_music.pitch_scale = pitch
	for p in _sfx_pool:
		p.pitch_scale = pitch
	if geyser_audio != null:
		geyser_audio.pitch_scale = pitch
	if oxygen_audio != null:
		oxygen_audio.pitch_scale = pitch
	if chimney_audio != null:
		chimney_audio.pitch_scale = pitch
	if oil_fire_audio != null:
		oil_fire_audio.pitch_scale = pitch


func is_adrenaline_active() -> bool:
	return adrenaline_active


func _current_pitch() -> float:
	return ADRENALINE_PITCH if adrenaline_active else 1.0


# Set music volume (0.0 to 1.0). Updates the current music in real time.
func set_music_volume(volume: float) -> void:
	music_volume = clampf(volume, 0.0, 1.0)
	if current_music != null:
		current_music.volume_db = linear_to_db(music_volume)


# Mine explosion deafness: after a short delay (so the explosion bang is
# heard), drop ALL game sound to 0 and bring it back slowly to the volumes
# left in the config. Targets are read from SaveManager every time, so
# re-triggering mid-duck can never restore the wrong volume.
func duck_after_explosion(delay: float = 0.5, down_time: float = 0.3, recover_time: float = 10.0) -> void:
	if _duck_tween != null and _duck_tween.is_valid():
		_duck_tween.kill()
	var target_music: float = SaveManager.get_music_volume() / 100.0
	var target_sfx: float = SaveManager.get_sfx_volume() / 100.0
	_duck_tween = create_tween()
	_duck_tween.tween_interval(delay)
	_duck_tween.tween_method(_apply_duck_volumes.bind(target_music, target_sfx), 1.0, 0.0, down_time)
	_duck_tween.tween_method(_apply_duck_volumes.bind(target_music, target_sfx), 0.0, 1.0, recover_time)


func _apply_duck_volumes(factor: float, target_music: float, target_sfx: float) -> void:
	set_music_volume(target_music * factor)
	set_sfx_volume(target_sfx * factor)


# Play a sound effect. Returns the player used, or null if disabled.
# `loop` keeps the sound playing until explicitly stopped.
# `volume` overrides the current SFX volume for this sound only.
func play_sfx(sound_file: String, loop: bool = false, volume: float = -1.0) -> AudioStreamPlayer:
	if not sfx_enabled:
		return null
	if sfx_volume <= 0.0:
		return null

	var vol: float = volume if volume >= 0.0 else sfx_volume
	var path: String = "res://assets/audio/sfx/%s" % sound_file
	var stream: AudioStream = load(path)
	if stream == null:
		push_warning("SFX not found: " + path)
		return null

	# Looping sounds use their own duplicated stream with loop enabled,
	# so one-shot uses of the same file are not affected.
	if loop:
		var loop_stream: AudioStream = stream.duplicate()
		if loop_stream is AudioStreamMP3:
			(loop_stream as AudioStreamMP3).loop = true
		elif "loop" in loop_stream:
			loop_stream.set("loop", true)
		stream = loop_stream

	var player: AudioStreamPlayer = _get_pooled_sfx_player()
	player.stream = stream
	player.volume_db = linear_to_db(vol)
	player.pitch_scale = _current_pitch()
	player.play()

	# For looping sounds, the caller keeps the player reference.
	if loop:
		return player
	return null


# Returns true while the geyser loop is logically active.
func is_geyser_loop_active() -> bool:
	return _geyser_active


func is_geyser_loop_playing() -> bool:
	return geyser_audio != null and geyser_audio.playing


# Starts/refreshes the single geyser loop. Multiple geysers only ever
# reuse this one player; there is no volume fade (the visual smoke
# transitions carry the fade instead). The optional legacy argument is
# ignored and kept so older callers do not break.
func update_geyser_loop(active: bool, _fade_in: bool = false) -> void:
	if not active:
		stop_geyser_loop()
		return
	if not sfx_enabled or sfx_volume <= 0.0:
		stop_geyser_loop()
		return
	_geyser_active = true
	_ensure_geyser_player()
	if geyser_audio == null:
		return
	if geyser_audio.stream == null:
		var loaded: AudioStream = load(GEYSER_SOUND_PATH)
		if loaded == null:
			push_warning("SFX not found: " + GEYSER_SOUND_PATH)
			return
		var stream: AudioStream = loaded.duplicate()
		if stream is AudioStreamMP3:
			(stream as AudioStreamMP3).loop = true
		elif "loop" in stream:
			stream.set("loop", true)
		geyser_audio.stream = stream
	geyser_audio.pitch_scale = _current_pitch()
	geyser_audio.volume_db = linear_to_db(sfx_volume)
	if not geyser_audio.playing:
		geyser_audio.play()


# Stops the geyser loop immediately. The optional legacy argument is
# ignored; every stop is immediate now.
func stop_geyser_loop(_immediate: bool = false) -> void:
	_geyser_active = false
	if geyser_audio == null:
		return
	geyser_audio.stop()
	geyser_audio.volume_db = -80.0


func _ensure_geyser_player() -> void:
	if geyser_audio != null:
		return
	geyser_audio = AudioStreamPlayer.new()
	geyser_audio.bus = "Master"
	geyser_audio.volume_db = -80.0
	add_child(geyser_audio)


# Returns true while the oxygen loop is logically active.
func is_oxygen_loop_active() -> bool:
	return _oxygen_active


func is_oxygen_loop_playing() -> bool:
	return oxygen_audio != null and oxygen_audio.playing


# Starts/stops the looping oxygen sound while the player's oxygen drains.
func update_oxygen_loop(active: bool) -> void:
	if not active:
		stop_oxygen_loop()
		return
	if not sfx_enabled or sfx_volume <= 0.0:
		stop_oxygen_loop()
		return
	_oxygen_active = true
	_ensure_oxygen_player()
	if oxygen_audio == null:
		return
	if oxygen_audio.stream == null:
		var loaded: AudioStream = load(OXYGEN_SOUND_PATH)
		if loaded == null:
			push_warning("SFX not found: " + OXYGEN_SOUND_PATH)
			return
		var stream: AudioStream = loaded.duplicate()
		if stream is AudioStreamMP3:
			(stream as AudioStreamMP3).loop = true
		elif "loop" in stream:
			stream.set("loop", true)
		oxygen_audio.stream = stream
	oxygen_audio.pitch_scale = _current_pitch()
	oxygen_audio.volume_db = linear_to_db(sfx_volume)
	if not oxygen_audio.playing:
		oxygen_audio.play()


func stop_oxygen_loop() -> void:
	_oxygen_active = false
	if oxygen_audio == null:
		return
	oxygen_audio.stop()
	oxygen_audio.volume_db = -80.0


func _ensure_oxygen_player() -> void:
	if oxygen_audio != null:
		return
	oxygen_audio = AudioStreamPlayer.new()
	oxygen_audio.bus = "Master"
	oxygen_audio.volume_db = -80.0
	add_child(oxygen_audio)


# Returns true while the chimney loop is logically active.
func is_chimney_loop_active() -> bool:
	return _chimney_active


func is_chimney_loop_playing() -> bool:
	return chimney_audio != null and chimney_audio.playing


# Starts/stops the single shared chimney loop while any chimney is on.
# Multiple chimneys reuse the same player; no additional player is
# ever created, mirroring the geyser loop.
func update_chimney_loop(active: bool) -> void:
	if not active:
		stop_chimney_loop()
		return
	if not sfx_enabled or sfx_volume <= 0.0:
		stop_chimney_loop()
		return
	_chimney_active = true
	_ensure_chimney_player()
	if chimney_audio == null:
		return
	if chimney_audio.stream == null:
		var loaded: AudioStream = load(CHIMNEY_SOUND_PATH)
		if loaded == null:
			push_warning("SFX not found: " + CHIMNEY_SOUND_PATH)
			return
		var stream: AudioStream = loaded.duplicate()
		if stream is AudioStreamMP3:
			(stream as AudioStreamMP3).loop = true
		elif "loop" in stream:
			stream.set("loop", true)
		chimney_audio.stream = stream
	chimney_audio.pitch_scale = _current_pitch()
	chimney_audio.volume_db = linear_to_db(sfx_volume)
	if not chimney_audio.playing:
		chimney_audio.play()


func stop_chimney_loop() -> void:
	_chimney_active = false
	if chimney_audio == null:
		return
	chimney_audio.stop()
	chimney_audio.volume_db = -80.0


func _ensure_chimney_player() -> void:
	if chimney_audio != null:
		return
	chimney_audio = AudioStreamPlayer.new()
	chimney_audio.bus = "Master"
	chimney_audio.volume_db = -80.0
	add_child(chimney_audio)


# Returns true while the shared Oil fire loop is logically active.
func is_oil_fire_loop_active() -> bool:
	return _oil_fire_active


func is_oil_fire_loop_playing() -> bool:
	return oil_fire_audio != null and oil_fire_audio.playing


func _oil_fire_volume_db(volume: float) -> float:
	if volume <= 0.0:
		return -80.0
	return linear_to_db(clampf(volume * OIL_FIRE_VOLUME_SCALE, 0.0001, 1.0))


# Starts/stops the single shared Oil fire loop while any oil burns.
func update_oil_fire_loop(active: bool) -> void:
	if not active:
		stop_oil_fire_loop()
		return
	if not sfx_enabled or sfx_volume <= 0.0:
		stop_oil_fire_loop()
		return
	_oil_fire_active = true
	_ensure_oil_fire_player()
	if oil_fire_audio == null:
		return
	if oil_fire_audio.stream == null:
		var loaded: AudioStream = load(OIL_FIRE_SOUND_PATH)
		if loaded == null:
			push_warning("SFX not found: " + OIL_FIRE_SOUND_PATH)
			return
		var stream: AudioStream = loaded.duplicate()
		if stream is AudioStreamMP3:
			(stream as AudioStreamMP3).loop = true
		elif "loop" in stream:
			stream.set("loop", true)
		oil_fire_audio.stream = stream
	oil_fire_audio.pitch_scale = _current_pitch()
	oil_fire_audio.volume_db = _oil_fire_volume_db(sfx_volume)
	if not oil_fire_audio.playing:
		oil_fire_audio.play()


func stop_oil_fire_loop() -> void:
	_oil_fire_active = false
	if oil_fire_audio == null:
		return
	oil_fire_audio.stop()
	oil_fire_audio.volume_db = -80.0


func _ensure_oil_fire_player() -> void:
	if oil_fire_audio != null and is_instance_valid(oil_fire_audio):
		return
	# One shared player for every burning oil on the board.
	oil_fire_audio = AudioStreamPlayer.new()
	oil_fire_audio.bus = "Master"
	oil_fire_audio.volume_db = -80.0
	add_child(oil_fire_audio)


# Stop all currently playing SFX (music is not affected).
func stop_all_sfx() -> void:
	for p in _sfx_pool:
		if p.playing:
			p.stop()
	if score_audio != null:
		score_audio.stop()
		score_audio = null
	is_score_animating = false
	if text_audio != null:
		text_audio.stop()
		text_audio = null
	is_write_animating = false
	stop_geyser_loop()
	stop_oxygen_loop()
	stop_chimney_loop()
	stop_oil_fire_loop()
	_move_audio = null
	_flag_audio = null


# Stop all audio, including music.
func stop_all_audio() -> void:
	stop_all_sfx()
	if current_music != null:
		current_music.stop()
	current_music = null
	music_started = false


# Play movement sound. Prevents spam if the previous move sound
# is still playing.
func play_move_sfx() -> void:
	if _move_audio != null and _move_audio.playing:
		return
	_move_audio = play_sfx("move.mp3", false, 0.5)


# Play flag placement sound.
func play_flag_sfx() -> void:
	_flag_audio = play_sfx("flag.mp3", false, 0.5)


# Play the canned soup drink sound (Warmly). The asset is much quieter
# than the other SFX (peak ~-28 dB), so it plays at full linear volume
# to sit next to flag.mp3 instead of disappearing under it.
func play_soup_drink_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("soupdrinked.mp3", false, 1.0)


# Play the adrenaline syringe sound (Power). The asset peaks at 0 dB,
# so it sits fine at the same volume as flag.mp3.
func play_power_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("powered.mp3", false, 0.5)


# Play the Ignorance keychain sound. The asset peaks at -0.1 dB, so
# it sits fine at the same volume as powered.mp3.
func play_ignorance_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("ignoranced.mp3", false, 0.5)


# Play the Favor keychain sound. The asset is quiet (mean -35.5 dB,
# peak -16.1 dB), so it plays at 0.8 like resistanceequiped.mp3.
func play_favor_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("favored.mp3", false, 0.8)


# Play the Skip keychain sound. The asset peaks at -4.8 dB, so it sits
# at the same volume as the other one-use keychain sounds.
func play_skip_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("skiped.mp3", false, 0.5)


# Play the Purity keychain sound. The asset is very quiet (peak
# -34.2 dB, RMS -55.4 dB), so it gets a +12 dB boost (linear 4.0) to
# sit closer to the other one-use keychain sounds.
func play_purity_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("purified.mp3", false, 4.0)


# Play the Blessing keychain sound. The asset peaks at -6.9 dB, so it
# sits next to the other one-use keychain sounds at 0.5.
func play_blessing_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("blessed.mp3", false, 0.5)


# Play the equipment sound used when Resistance or Softance is consumed.
func play_resistance_equipped_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("resistanceequiped.mp3", false, 0.8)


# Play death sound.
func play_death_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("death.mp3", false, 0.5)


# Play rescue sound (when picking up a child).
func play_rescue_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("rescued.mp3", false, 0.4)


# Play rewind sound (when using Reversion).
func play_rewind_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("rewind.mp3", false, 0.4)


# Play deliver sound (when delivering children to the start).
func play_deliver_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("deliver.mp3", false, 0.4)


# Play hurt sound (when taking damage).
func play_hurt_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("hurt.mp3", false, 0.4)


# Play armor hurt sound (when Mommy takes damage).
func play_hurt_metal_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("hurtMetal.mp3", false, 0.4)


# Play crunch sound (when stepping on a nest).
func play_crunch_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("crunch.mp3", false, 0.35)


# Play breaking ice sound (when stepping on fragile ice).
func play_breaking_ice_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("breakingice.mp3", false, 0.5)


# Play hover sound for UI buttons.
func play_hover_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("hover.mp3", false, 0.2)


# Play click sound for UI buttons.
func play_click_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("active.mp3", false, 0.3)


# Play grade reveal sound.
func play_grade_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("grade.mp3", false, 0.5)


# Play the zone welcome banner sting.
func play_banner_sfx() -> void:
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	play_sfx("bannerzone.mp3", false, 0.5)


# Start the looping score animation sound.
func start_score_animation_sfx() -> void:
	if is_score_animating:
		return
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	is_score_animating = true
	score_audio = play_sfx("score.mp3", true, 0.3)


# Stop the score animation sound.
func stop_score_animation_sfx() -> void:
	if score_audio != null:
		score_audio.stop()
		score_audio = null
	is_score_animating = false


# Start the looping text animation sound.
func start_write_animation_sfx() -> void:
	if is_write_animating:
		return
	if not sfx_enabled or sfx_volume <= 0.0:
		return
	text_audio = play_sfx("writing.mp3", true, 0.3)
	is_write_animating = text_audio != null


# Stop the text animation sound.
func stop_write_animation_sfx() -> void:
	if text_audio != null:
		text_audio.stop()
		text_audio = null
	is_write_animating = false


# ======================= MUSIC METHODS =======================

# Load and play the music for the given zone.
# `auto_start` begins playback immediately (requires user interaction
# on some platforms, but desktop Godot plays right away).
func play_music(zone: String, auto_start: bool = false) -> void:
	_stop_current_music()

	var music_file: String = ""
	match zone:
		"desert":     music_file = "desert.mp3"
		"snow":       music_file = "snow.mp3"
		"scrapland":  music_file = "scrapland.mp3"
		"roots":      music_file = "roots.mp3"
		"glowyland":  music_file = "glowyland.mp3"
		"ash":        music_file = "ash.mp3"
		"backyard":   music_file = "backyard.mp3"
		_:            return

	var path: String = "res://assets/audio/music/%s" % music_file
	var stream: AudioStream = load(path)
	if stream == null:
		push_warning("Music not found: " + path)
		return

	current_music.stream = stream
	current_music.volume_db = linear_to_db(music_volume)
	current_music.pitch_scale = _current_pitch()

	if auto_start:
		start_music()


# Start playing the current music.
func start_music() -> void:
	if music_started:
		return
	if current_music != null and current_music.stream != null:
		current_music.play()
		music_started = true


# Stop music and reset it.
func stop_music() -> void:
	if current_music != null:
		current_music.stop()
	music_started = false


# Pause music without resetting its position.
func pause_music() -> void:
	if current_music != null:
		current_music.stream_paused = true


# Resume paused music.
func resume_music() -> void:
	if current_music != null and music_started:
		current_music.stream_paused = false


# ======================= MENU MUSIC =======================

# Load and optionally play the menu music.
func play_menu_music(auto_start: bool = false) -> void:
	_stop_current_music()

	var stream: AudioStream = load("res://assets/audio/music/menu.mp3")
	if stream == null:
		push_warning("Menu music not found")
		return

	current_music.stream = stream
	current_music.volume_db = linear_to_db(music_volume)
	current_music.pitch_scale = _current_pitch()

	if auto_start:
		start_music()


# ======================= CONFIG MUSIC =======================

# Load and optionally play the configuration menu music.
func play_config_music(auto_start: bool = false) -> void:
	_stop_current_music()

	var stream: AudioStream = load("res://assets/audio/music/configs.mp3")
	if stream == null:
		push_warning("Config music not found")
		return

	current_music.stream = stream
	current_music.volume_db = linear_to_db(music_volume)
	current_music.pitch_scale = _current_pitch()

	if auto_start:
		start_music()


# ======================= UTILITY =======================

# Returns true if music is currently playing.
func is_music_playing() -> bool:
	return music_started and current_music != null and current_music.playing


# Force-update every volume. Useful after loading settings.
func update_all_volumes() -> void:
	for p in _sfx_pool:
		if p.playing:
			p.volume_db = linear_to_db(sfx_volume)
	if geyser_audio != null and geyser_audio.playing and _geyser_active:
		geyser_audio.volume_db = linear_to_db(sfx_volume)
	if oxygen_audio != null and oxygen_audio.playing and _oxygen_active:
		oxygen_audio.volume_db = linear_to_db(sfx_volume)
	if chimney_audio != null and chimney_audio.playing and _chimney_active:
		chimney_audio.volume_db = linear_to_db(sfx_volume)
	if oil_fire_audio != null and oil_fire_audio.playing and _oil_fire_active:
		oil_fire_audio.volume_db = _oil_fire_volume_db(sfx_volume)
	if current_music != null and current_music.playing:
		current_music.volume_db = linear_to_db(music_volume)


# ======================= INTERNAL HELPERS =======================

# Returns the next available SFX player from the pool (round-robin).
func _get_pooled_sfx_player() -> AudioStreamPlayer:
	var player: AudioStreamPlayer = _sfx_pool[_sfx_pool_index]
	_sfx_pool_index = (_sfx_pool_index + 1) % SFX_POOL_SIZE
	return player


# Stops and resets the current music so a new one can play.
func _stop_current_music() -> void:
	if current_music != null:
		current_music.stop()
		current_music.stream = null
	music_started = false
