# ==============================================================
# ========================= GAME RULES =========================
# ==============================================================
# Owns the rules for a player turn: moving, checking the tile
# the player landed on (treasure, tutorial progress, victory,
# defeat), and the reversion / link keychain hooks. It is the
# only place that decides what a move causes.
#
# It operates on the GameManager that owns it (passed in _init):
# it reads the manager's state (board, player, controllers) and
# calls the manager's lifecycle methods for victory / game over.
# GameManager keeps thin delegators so existing callers do not
# change.

extends RefCounted
class_name GameRules

# ======================= STATE =======================

var _manager = null   # GameManager (the autoload that owns this)


# ======================= SETUP =======================

func _init(manager) -> void:
	_manager = manager


# ======================= TURN =======================

# Handles a directional move from the player synchronously (logic
# callers and tests). Game uses begin_move_turn/finish_move_turn around
# the visual movement segments so landing effects happen on arrival.
func handle_input(direction: String) -> void:
	var turn: Dictionary = begin_move_turn(direction)
	if not turn.get("accepted", false):
		return
	while true:
		var step: Dictionary = _manager.char_ctrl.prepare_move_step()
		if step.is_empty():
			break
		_manager.char_ctrl.resolve_move_step(step)
	finish_move_turn()


# Validates and locks in a move turn (lock/delay/stucked/turn count)
# and starts the deferred movement session. Side effects on the
# destination tile are applied only by finish_move_turn().
func begin_move_turn(direction: String) -> Dictionary:
	if _manager.game_input_locked:
		return {"accepted": false, "reason": "locked"}
	if Time.get_ticks_msec() - _manager.last_move_time < _manager.MOVE_DELAY:
		return {"accepted": false, "reason": "delay"}
	_manager.last_move_time = Time.get_ticks_msec()

	# Stucked (quicksand): lose the pending turns before moving again.
	if _manager.player.has_effect("stucked"):
		var stucked: Dictionary = _manager.player.get_effect("stucked")
		var stuck_turns: int = int(stucked.get("amount", 0))
		if stuck_turns > 0:
			_manager.turn_manager.increment_turn()
			stuck_turns -= 1
			if stuck_turns <= 0:
				_manager.player.remove_effect("stucked")
			else:
				stucked["amount"] = stuck_turns
			return {"accepted": false, "reason": "stucked"}
		_manager.player.remove_effect("stucked")

	_manager.turn_manager.increment_turn()
	_manager.char_ctrl.begin_move(direction, _manager.board)
	return {"accepted": true}


# Verifies the final tile, refreshes vision/regeneration and checks the
# level outcome once the movement animation has reached its last tile.
func finish_move_turn() -> void:
	_manager.char_ctrl.finish_move()
	_manager.char_ctrl.verify_tile(_manager.board)
	_manager.board_ctrl.update_vision_around_player(_manager.board, _manager.player)

	if _manager.player.is_regen():
		_manager.get_hazard_manager().regenerate(_manager)

	check_treasure_tile()
	check_tutorial_progress()
	check_victory()
	check_defeat()


# Checks if the player is standing on a treasure tile.
func check_treasure_tile() -> void:
	var px: int = _manager.player.get_pos_x()
	var py: int = _manager.player.get_pos_y()
	var tile = _manager.board[px][py]

	if tile.have_treasure():
		tile.set_treasure(false)
		if _manager.bundle_ui_manager != null:
			_manager.bundle_ui_manager.show_bundle_popup(px, py)


# Tutorial-only: advances to the next phase.
func check_tutorial_progress() -> void:
	if _manager.config.get("mode") != "tutorial" or _manager.tutorial_manager == null:
		return
	var tile = _manager.board[_manager.player.get_pos_x()][_manager.player.get_pos_y()]
	if tile != null and tile.is_flaggoal():
		var phase: int = _manager.board_ctrl.current_phase
		if phase < 2 or phase > 4:
			_manager.tutorial_manager.next_phase()
		elif _manager.tutorial_manager.has_method("has_flagged_correctly") and _manager.tutorial_manager.has_flagged_correctly():
			# Phases 2-4: the flaggoal step only advances once the
			# player marked the required hazards (the flag-check poll
			# shows the success message; the step itself advances,
			# like phase 1). Stepping on it without the marks is
			# handled by the poll with the "haven't marked" reset.
			_manager.tutorial_manager.next_phase()


# Checks if the player has won.
func check_victory() -> void:
	if _manager.config.get("mode") == "tutorial":
		if _manager.board_ctrl.current_phase == 5 and _manager.char_ctrl.win_condition(_manager.board):
			return
	else:
		if _manager.char_ctrl.win_condition(_manager.board):
			_manager.handle_victory()
			return


# Checks if the player has died.
func check_defeat() -> void:
	if not _manager.player.is_alive():
		_manager.game_input_locked = true
		_manager.handle_game_over()


# ======================= KEYCHAIN HOOKS =======================

# Activates the Reversion keychain.
func activate_reversion() -> bool:
	return _manager.get_reversion_manager().activate()


func set_linked_pal(b: Array) -> void:
	_manager.get_link_manager().set_linked_pal(b)


func get_linked_pal():
	return _manager.get_link_manager().get_linked_pal()


func on_player_damage() -> void:
	_manager.get_link_manager().on_player_damage()
