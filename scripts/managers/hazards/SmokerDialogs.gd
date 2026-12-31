# ==============================================================
# ===================== SMOKER DIALOGS =========================
# ==============================================================
# Handles the Scrap Nest / Smoker dialogue texts and sequences.
# Mirrors CritickerDialogs and BlamerDialogs; every text lives under
# the `smoker` locale dictionary and the shared bubble uses the
# `smoker` avatar.

extends RefCounted
class_name SmokerDialogs

var locale_manager = null
var audio_manager = null
var dialog_manager = null


func _init(locale = null, audio = null) -> void:
	locale_manager = locale
	audio_manager = audio


# Returns a localized text for the given key.
func get_text(key: String) -> String:
	if locale_manager != null:
		return locale_manager.get_translation(key)
	return key


# Creates the SmokerDialogManager (mirrors CritickerDialogs.init).
func init() -> void:
	dialog_manager = SmokerDialogManager.new(audio_manager, {"speakerIcon": "smoker"})
	dialog_manager.init()
	DebugLog.info("SMOKER", "[SmokerDialogs] Initialized")


# Destroys the dialog manager.
func destroy() -> void:
	if dialog_manager != null:
		dialog_manager.destroy()
		dialog_manager = null


# ======================= SEQUENCE HELPERS =======================

func _finish_and_hide(on_complete: Callable) -> void:
	if dialog_manager != null:
		dialog_manager.hide()
	if on_complete.is_valid():
		on_complete.call()


# Shows a plain list of lines, hiding the bubble when done.
func show_lines(lines: Array, on_complete: Callable = Callable()) -> void:
	if dialog_manager == null:
		init()
	if dialog_manager == null:
		if on_complete.is_valid():
			on_complete.call()
		return
	var dialogues: Array = []
	for line in lines:
		dialogues.append({"text": str(line)})
	dialog_manager.sequence(dialogues, func():
		_finish_and_hide(on_complete)
	)


# Shows one localized line and waits for the shared bubble to finish.
func show_text(text: String, on_complete: Callable = Callable()) -> void:
	show_lines([text], on_complete)


# ======================= SMOKER DIALOGUES =======================

# Infection + request (2 lines).
func show_infection(on_complete: Callable = Callable()) -> void:
	show_lines([
		get_text("smoker.infection"),
		get_text("smoker.request"),
	], on_complete)


func show_progress(on_complete: Callable = Callable()) -> void:
	show_text(get_text("smoker.progress"), on_complete)


func show_low_patience(on_complete: Callable = Callable()) -> void:
	show_text(get_text("smoker.patience_low"), on_complete)


func show_success(on_complete: Callable = Callable()) -> void:
	show_lines([
		get_text("smoker.success"),
		get_text("smoker.farewell"),
	], on_complete)


# Failure line. When a game_manager is supplied and no controller has
# already applied the penalty, the bite applies Poisoned.
func show_failure(game_manager = null, on_complete: Callable = Callable(), apply_penalty: bool = true) -> void:
	if dialog_manager == null:
		init()
	if dialog_manager == null:
		if on_complete.is_valid():
			on_complete.call()
		return

	var damage_applied: bool = false
	var first_dialogue: Dictionary = {
		"text": get_text("smoker.failure"),
		"after": func():
			if apply_penalty and game_manager != null and not damage_applied:
				damage_applied = true
				var player = null
				if game_manager.has_method("get_player"):
					player = game_manager.get_player()
				else:
					player = game_manager.get("player")
				if player != null and player.has_method("apply_poisoned"):
					player.apply_poisoned()
	}
	dialog_manager.sequence_with_callbacks([first_dialogue], func():
		_finish_and_hide(on_complete)
	)


# Reaction line for stepping into heavy_hotsmoke while attached.
func show_hotsmoke_reaction(on_complete: Callable = Callable()) -> void:
	show_text(get_text("smoker.reactions.heavy_hotsmoke"), on_complete)


# Generic reaction by suffix.
func show_reaction(reaction_key: String, on_complete: Callable = Callable()) -> void:
	show_text(get_text("smoker.reactions." + reaction_key), on_complete)
