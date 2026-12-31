# ==============================================================
# ===================== SMOKER DIALOG MANAGER ==================
# ==============================================================
# Handles Smoker dialog display, typewriter animation and input
# waiting. Mirrors CritickerDialogManager / BlamerDialogManager;
# the speaker icon defaults to the scrap nest smoker's `smoker` avatar.

extends RefCounted
class_name SmokerDialogManager

# ======================= SIGNALS =======================

signal show_bubble(avatar_file: String)
signal hide_bubble
signal display_text(text: String, on_complete: Callable)
signal stop_typing

# ======================= STATE =======================

var audio_manager = null
var speaker_icon: String = "smoker"
var is_typing: bool = false
var is_visible: bool = false

# UI scene (BubbleText) bound via bind_criticker_dialog(). While it is
# null, wait_for_any_input() fires immediately so tests do not block.
var ui = null
var _pending_input_callback: Callable = Callable()
var _waiting_for_input: bool = false


func set_ui(p_ui) -> void:
	ui = p_ui


func _init(audio = null, options: Dictionary = {}) -> void:
	audio_manager = audio
	speaker_icon = options.get("speakerIcon", "smoker")


func init() -> void:
	pass


func start_avatar_animation() -> void:
	pass


func stop_avatar_animation() -> void:
	pass


func show() -> void:
	if is_visible:
		return
	is_visible = true
	show_bubble.emit(speaker_icon)
	start_avatar_animation()

	if audio_manager != null:
		audio_manager.play_sfx("criticker.mp3", false, 0.15)


func hide() -> void:
	if not is_visible:
		return
	is_visible = false
	hide_bubble.emit()
	stop_avatar_animation()
	stop_typewriter()


func stop_typewriter() -> void:
	is_typing = false
	stop_typing.emit()
	if audio_manager != null:
		audio_manager.stop_write_animation_sfx()


func start_writing_sound() -> void:
	if ui != null and audio_manager != null and not audio_manager.is_score_animating:
		audio_manager.start_write_animation_sfx()


func type_writer(text: String, on_complete: Callable = Callable()) -> void:
	show()
	stop_typewriter()
	is_typing = true
	start_writing_sound()
	# Guard completion so headless/no-UI calls finish the line at once
	# while a bound UI can still advance the typewriter normally.
	var completed: Array = [false]
	var wrapped := func():
		if completed[0]:
			return
		completed[0] = true
		if on_complete.is_valid():
			on_complete.call()
	display_text.emit(text, wrapped)
	if ui == null:
		wrapped.call()


func wait_for_any_input(callback: Callable) -> void:
	if ui == null:
		if callback.is_valid():
			callback.call()
		return
	_pending_input_callback = callback
	_waiting_for_input = true


func on_any_input_received() -> void:
	if not _waiting_for_input or not _pending_input_callback.is_valid():
		return
	_waiting_for_input = false
	var cb: Callable = _pending_input_callback
	_pending_input_callback = Callable()
	hide()
	cb.call()


func clear_waiters() -> void:
	_waiting_for_input = false
	_pending_input_callback = Callable()
	stop_typewriter()
	stop_avatar_animation()


# Sequence state lives in member vars: lambdas capture locals by value.
var _seq_dialogues: Array = []
var _seq_index: int = 0
var _seq_on_complete: Callable = Callable()
var _seq_with_callbacks: bool = false


func sequence(dialogues: Array, on_complete: Callable = Callable()) -> void:
	_start_sequence(dialogues, on_complete, false)


func sequence_with_callbacks(dialogues: Array, on_complete: Callable = Callable()) -> void:
	_start_sequence(dialogues, on_complete, true)


func _start_sequence(dialogues: Array, on_complete: Callable, with_callbacks: bool) -> void:
	_seq_dialogues = dialogues
	_seq_index = 0
	_seq_on_complete = on_complete
	_seq_with_callbacks = with_callbacks
	_seq_next()


func _seq_next() -> void:
	if _seq_index >= _seq_dialogues.size():
		clear_waiters()
		hide()
		if _seq_on_complete.is_valid():
			_seq_on_complete.call()
		return

	var d: Dictionary = _seq_dialogues[_seq_index]
	_seq_index += 1
	type_writer(d["text"], _on_seq_line_typed.bind(d))


func _on_seq_line_typed(d: Dictionary) -> void:
	if _seq_with_callbacks and d.has("after") and d["after"] is Callable:
		d["after"].call()
	wait_for_any_input(_seq_next)


func destroy() -> void:
	clear_waiters()
	hide()
