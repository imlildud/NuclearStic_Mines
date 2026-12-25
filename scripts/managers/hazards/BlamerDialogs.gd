# ==============================================================
# ===================== BLAMER DIALOGS =========================
# ==============================================================
# Handles the Eggs / Blamer dialogue texts and sequences.
# Mirrors CritickerDialogs; every text lives under the `mosquito`
# locale dictionary and the shared bubble uses the `blame` avatar.

extends RefCounted
class_name BlamerDialogs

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


# Creates the BlamerDialogManager (mirrors CritickerDialogs.init).
func init() -> void:
	dialog_manager = BlamerDialogManager.new(audio_manager, {"speakerIcon": "blame"})
	dialog_manager.init()
	DebugLog.info("BLAMER", "[BlamerDialogs] Initialized")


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


# ======================= BLAMER DIALOGUES =======================

# Infection / accusation intro (3 lines, {goal} replaced).
func show_infection(goal: int, on_complete: Callable = Callable()) -> void:
	var step3: String = get_text("mosquito.infection.step3").replace("{goal}", str(goal))
	show_lines([
		get_text("mosquito.infection.step1"),
		get_text("mosquito.infection.step2"),
		step3,
	], on_complete)


# Progress line when a clot is collected. `remaining` is how many are
# still left to find (0 means the final clot was just handed over).
func show_progress(remaining: int, on_complete: Callable = Callable()) -> void:
	var key: String = "mosquito.progress.last_clot" if remaining <= 0 else "mosquito.progress.clot_found"
	var text: String = get_text(key)
	if remaining > 0:
		text = text.replace("{remaining}", str(remaining))
	show_text(text, on_complete)


func show_low_patience(on_complete: Callable = Callable()) -> void:
	show_text(get_text("mosquito.progress.patience_low"), on_complete)


func show_success(on_complete: Callable = Callable(), prefix_key: String = "") -> void:
	var lines: Array = []
	if prefix_key != "":
		lines.append(get_text(prefix_key))
	lines.append(get_text("mosquito.success.main"))
	lines.append(get_text("mosquito.success.farewell"))
	show_lines(lines, on_complete)


# Failure lines. When a game_manager is supplied and no controller has
# already applied the penalty, the first line applies 1 bleeding.
func show_failure(game_manager = null, on_complete: Callable = Callable(), apply_penalty: bool = true) -> void:
	if dialog_manager == null:
		init()
	if dialog_manager == null:
		if on_complete.is_valid():
			on_complete.call()
		return

	var damage_applied: bool = false
	var first_dialogue: Dictionary = {
		"text": get_text("mosquito.failure.main"),
		"after": func():
			if apply_penalty and game_manager != null and not damage_applied:
				damage_applied = true
				var player = null
				if game_manager.has_method("get_player"):
					player = game_manager.get_player()
				else:
					player = game_manager.get("player")
				if player != null and player.has_method("apply_bleeding"):
					player.apply_bleeding()
	}
	var second_dialogue: Dictionary = {
		"text": get_text("mosquito.failure.damage")
	}
	dialog_manager.sequence_with_callbacks([first_dialogue, second_dialogue], func():
		_finish_and_hide(on_complete)
	)


# Abandonment/provocation lines (kept for parity with Criticker).
func show_damage_abandon(on_complete: Callable = Callable()) -> void:
	show_lines([
		get_text("mosquito.damage.main"),
		get_text("mosquito.damage.farewell"),
	], on_complete)


# Reaction line for taking damage while accused.
func show_damage_reaction(on_complete: Callable = Callable()) -> void:
	show_text(get_text("mosquito.reactions.player_hurt"), on_complete)


# Reaction line for being poisoned while accused.
func show_poison_reaction(on_complete: Callable = Callable()) -> void:
	show_text(get_text("mosquito.reactions.player_poisoned"), on_complete)


# Reaction line for stepping into geyser hotsmoke while accused.
func show_hotsmoke_reaction(on_complete: Callable = Callable()) -> void:
	show_text(get_text("mosquito.reactions.geyser_hotsmoke"), on_complete)


# Generic reaction by suffix (e.g. "player_hurt").
func show_reaction(reaction_key: String, on_complete: Callable = Callable()) -> void:
	show_text(get_text("mosquito.reactions." + reaction_key), on_complete)
