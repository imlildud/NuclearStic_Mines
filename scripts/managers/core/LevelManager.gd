# ==============================================================
# ======================= LEVEL MANAGER ========================
# ==============================================================
# Owns the game lifecycle: victory and game over, advancing to
# the next level, retrying, randomizing a new game, returning to
# the menu, and the level-start modal. It is the only place that
# decides what happens when a level ends.
#
# It operates on the GameManager that owns it (passed in _init):
# it reads the manager's state (config, board, player, scoreboard)
# and emits the manager's signals. GameManager keeps thin
# delegators so existing callers do not change.

extends RefCounted
class_name LevelManager

# ======================= STATE =======================

var _manager = null   # GameManager (the autoload that owns this)


# ======================= SETUP =======================

func _init(manager) -> void:
	_manager = manager


# ======================= VICTORY / GAME OVER =======================

# Handles a victory: marks daily, saves Legacy progress, shows scoreboard.
#
# IMPORTANT: In Legacy mode, the level is advanced HERE (not on
# Continue). This makes Home and Continue both work correctly.
# `prepare_next_level()` (called on Continue) only rebuilds the board.
func handle_victory() -> void:
	_manager.game_input_locked = true
	_suspend_geysers()
	_suspend_chimneys()
	_suspend_blamer()
	_suspend_smoker()
	_suspend_heavy_smoke()
	_suspend_oil()

	# Capture the level that was actually played BEFORE Legacy advances
	# it. The scoreboard uses this for its mode/difficulty multiplier.
	_manager.last_played_level = _manager.current_level
	DebugLog.info("FLOW", "victory: mode=%s level=%d" % [
		str(_manager.config.get("mode")), _manager.current_level
	])

	if _manager.config.get("mode") == "daily":
		SaveManager.mark_daily_completed()

	# In Legacy mode, advance the level and save keychains NOW.
	# This does NOT rebuild the board (that happens on Continue).
	if _manager.config.get("mode") == "legacy":
		_manager.get_game_mode_manager().save_legacy_victory_progress(_manager)

	_manager.scoreboard.show(true)
	_manager.last_result = "victory"
	_manager.scoreboard_requested.emit(true)


# Handles a game over: marks daily failed, plays SFX, shows scoreboard.
# In Legacy mode, clears progress (level resets to 1, keychains cleared).
func handle_game_over() -> void:
	_manager.game_input_locked = true
	_suspend_geysers()
	_suspend_chimneys()
	_suspend_blamer()
	_suspend_smoker()
	_suspend_heavy_smoke()
	_suspend_oil()
	_manager.last_played_level = _manager.current_level
	DebugLog.info("FLOW", "game over: mode=%s level=%d" % [
		str(_manager.config.get("mode")), _manager.current_level
	])

	if _manager.config.get("mode") == "daily":
		SaveManager.mark_daily_failed()

	AudioManager.play_death_sfx()
	_manager.get_game_mode_manager().handle_game_over(_manager)
	_manager.scoreboard.show(false)
	_manager.last_result = "gameover"
	_manager.scoreboard_requested.emit(false)


# ======================= LEVEL ADVANCE =======================

# Advances to the next level (Legacy mode only).
# Called by the "Continue" button on the scoreboard.
# The level was ALREADY incremented in handle_victory(). Here we
# only rebuild the player, board, and controllers for the new level.
func next_level() -> void:
	DebugLog.section("FLOW", "next_level")
	DebugLog.info("FLOW", "start: mode=%s level=%d locked=%s" % [
		str(_manager.config.get("mode")), _manager.current_level, str(_manager.game_input_locked)
	])

	if _manager.config.get("mode") == "legacy":
		_manager.get_game_mode_manager().prepare_next_level(_manager)

		_manager.get_tree().call_group("scoreboard_overlay", "close")

		# The outer branch is already "legacy", so the old
		# `if mode != "tutorial"` was always true.
		await show_level_start_modal()
		_manager.game_input_locked = false

		DebugLog.info("FLOW", "end: level=%d locked=%s" % [
			_manager.current_level, str(_manager.game_input_locked)
		])

		# Update Discord presence.
		var updated_config: Dictionary = _manager.config.duplicate()
		updated_config["level"] = _manager.current_level if _manager.current_level > 0 else 1
		var presence: Dictionary = DiscordPresence.build_presence(updated_config)
		DiscordPresence.update_presence(presence["details"], presence["state"], {
			"largeImageKey": presence["largeImageKey"]
		})


# Retries the current level.
func retry_level() -> void:
	_manager.get_tree().call_group("scoreboard_overlay", "close")

	# Custom rebuilds the whole session. `start_game()` already shows
	# the level-start modal at the end, so do NOT show it again here:
	# showing it twice was the Custom retry double-modal bug.
	if _manager.config.get("mode") == "custom":
		DebugLog.info("FLOW", "retry: custom full rebuild")
		await _manager.start_game(_manager.config)
		return

	DebugLog.info("FLOW", "retry: reconfiguring board level=%d" % _manager.current_level)
	_manager.get_level_configurator().configure(_manager)
	_manager.set_player_flags_from_board()
	if _manager.spike_controller != null:
		_manager.spike_controller.destroy()
	_manager.spike_controller = SpikeController.new(_manager)
	_manager.spike_controller.register_spikes(_manager.board)
	_sync_geysers()
	_sync_chimneys()
	_sync_blamer()
	_sync_smoker()
	_sync_heavy_smoke()
	_sync_oil()
	_manager.turn_manager.reset()

	if _manager.config.get("mode") != "tutorial":
		await show_level_start_modal()
	_manager.game_input_locked = false


# Randomizes a new game (used in sandbox/custom mode).
func randomize_new_game() -> void:
	DebugLog.info("FLOW", "randomize_new_game")
	_manager.get_game_mode_manager().randomize_new_game(_manager)

	var updated_config: Dictionary = _manager.config.duplicate()
	updated_config["level"] = _manager.current_level if _manager.current_level > 0 else 1
	var presence: Dictionary = DiscordPresence.build_presence(updated_config)
	DiscordPresence.update_presence(presence["details"], presence["state"], {
		"largeImageKey": presence["largeImageKey"]
	})


# ======================= MENU / TRANSITIONS =======================

# Returns to the main menu.
# In Legacy mode, the level was already incremented in handle_victory(),
# so we don't increment it again here.
func return_to_menu() -> void:
	# The radio bubble must not follow us to the menu (bug #5).
	# It is owned by the Game scene and freed on the scene change;
	# hide_bubble_text() hides it and stops the dialog sequences.
	_manager.hide_bubble_text()
	_manager.get_tree().change_scene_to_file("res://scenes/menu/MainMenu.tscn")


# Circle transition without changing scenes (tutorial phase change):
# close the circle, run the action, open the circle again.
# Same pattern as Game._transition_in_place (Next/Retry/Randomize).
func transition_in_place(action: Callable) -> void:
	var transition = load("res://scripts/interface/transitions/SceneTransition.gd").new()
	_manager.get_tree().root.add_child(transition)
	transition.transition_in_place(action)


# ======================= MODALS / PAUSE =======================

# Shows a generic message modal (via signal).
func show_message_modal(message: String, on_close: Callable = Callable()) -> void:
	_manager.show_message.emit(message, on_close)


# ======================= HELPERS =======================

# Called by the tutorial manager when the player falls into a pit.
func on_tutorial_pit_fall() -> void:
	if _manager.tutorial_manager != null:
		_manager.tutorial_manager.on_pit_fall()


# Re-registers geysers after the board is rebuilt for a new/retried level.
func _sync_geysers() -> void:
	if _manager.has_method("get_geyser_controller"):
		var geyser_controller = _manager.get_geyser_controller()
		if geyser_controller != null:
			geyser_controller.setup_board(_manager.board)


func _suspend_geysers() -> void:
	if _manager.has_method("get_geyser_controller"):
		var geyser_controller = _manager.get_geyser_controller()
		if geyser_controller != null:
			geyser_controller.suspend()


# Re-registers chimneys after the board is rebuilt for a new/retried level.
func _sync_chimneys() -> void:
	if _manager.has_method("get_chimney_controller"):
		var chimney_controller = _manager.get_chimney_controller()
		if chimney_controller != null:
			chimney_controller.setup_board(_manager.board)


func _suspend_chimneys() -> void:
	if _manager.has_method("get_chimney_controller"):
		var chimney_controller = _manager.get_chimney_controller()
		if chimney_controller != null:
			chimney_controller.suspend()


func _sync_blamer() -> void:
	if _manager.has_method("get_blamer_controller"):
		var blamer_controller = _manager.get_blamer_controller()
		if blamer_controller != null:
			blamer_controller.setup_board(_manager.board)


func _suspend_blamer() -> void:
	if _manager.has_method("get_blamer_controller"):
		var blamer_controller = _manager.get_blamer_controller()
		if blamer_controller != null:
			blamer_controller.suspend()


func _sync_smoker() -> void:
	if _manager.has_method("get_smoker_controller"):
		var smoker_controller = _manager.get_smoker_controller()
		if smoker_controller != null:
			smoker_controller.setup_board(_manager.board)


func _suspend_smoker() -> void:
	if _manager.has_method("get_smoker_controller"):
		var smoker_controller = _manager.get_smoker_controller()
		if smoker_controller != null:
			smoker_controller.suspend()


func _sync_heavy_smoke() -> void:
	if _manager.has_method("get_heavy_smoke_controller"):
		var smoke_controller = _manager.get_heavy_smoke_controller()
		if smoke_controller != null and smoke_controller.has_method("setup_board"):
			smoke_controller.setup_board(_manager.board)


func _suspend_heavy_smoke() -> void:
	if _manager.has_method("get_heavy_smoke_controller"):
		var smoke_controller = _manager.get_heavy_smoke_controller()
		if smoke_controller != null and smoke_controller.has_method("suspend"):
			smoke_controller.suspend()


func _sync_oil() -> void:
	if _manager.has_method("get_oil_controller"):
		var oil_controller = _manager.get_oil_controller()
		if oil_controller != null and oil_controller.has_method("setup_board"):
			oil_controller.setup_board(_manager.board)


func _suspend_oil() -> void:
	if _manager.has_method("get_oil_controller"):
		var oil_controller = _manager.get_oil_controller()
		if oil_controller != null and oil_controller.has_method("suspend"):
			oil_controller.suspend()


# Counts how many hazards exist on the board.
func get_total_hazards_on_board() -> int:
	if _manager.board.is_empty():
		return 0
	var total: int = 0
	for i in range(_manager.board.size()):
		for j in range(_manager.board.size()):
			if _manager.board[i][j].get_hazardtype() != "none":
				total += 1
	return total


# Shows the level-start modal (and resets flag mode + memory
# markers first). Awaits one frame so the modal is up before the
# caller continues.
func show_level_start_modal() -> void:
	# Flag-mode reset at EVERY level start
	_manager.set_flag_mode(0)
	_manager.reset_memory_markers()
	_manager.level_start_requested.emit(_manager.char_ctrl, _manager.config, _manager.board)
	await _manager.get_tree().process_frame
