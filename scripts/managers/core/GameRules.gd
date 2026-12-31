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

# True when a puddle slide resolved its movement but the final tile
# effects (hazard, vision, victory/defeat) are waiting for the visual
# animation to reach its destination.
var _deferred_tile_resolution: bool = false


# ======================= SETUP =======================

func _init(manager) -> void:
	_manager = manager


# ======================= TURN =======================

# Handles a directional move from the player. Returns true when the
# movement was a puddle slide and its final tile effects were deferred
# until the animation reaches the destination; otherwise resolves the
# turn synchronously like before.
func handle_input(direction: String) -> bool:
	_deferred_tile_resolution = false
	if _manager.game_input_locked:
		return false
	if Time.get_ticks_msec() - _manager.last_move_time < _manager.MOVE_DELAY:
		return false
	_manager.last_move_time = Time.get_ticks_msec()

	# Burned ends immediately while standing on a puddle-family tile or
	# with frozen buildup, even if the move starts on that tile.
	_cancel_burned_if_ended()

	# Stucked (quicksand): lose the pending turns before moving again.
	if _manager.player.has_effect("stucked"):
		var stucked: Dictionary = _manager.player.get_effect("stucked")
		var stuck_turns: int = int(stucked.get("amount", 0))
		if stuck_turns > 0:
			_manager.turn_manager.increment_turn()
			if not _apply_burned_turn():
				return false
			stuck_turns -= 1
			if stuck_turns <= 0:
				_manager.player.remove_effect("stucked")
			else:
				stucked["amount"] = stuck_turns
			return false
		_manager.player.remove_effect("stucked")

	_manager.turn_manager.increment_turn()
	_manager.char_ctrl.move_character(direction, _manager.board)

	# Puddles animate their slide after movement resolves. Delay the
	# final-tile effects so hazard damage / vision reveal only happen
	# when the character visibly reaches that tile.
	if _path_has_puddle():
		_deferred_tile_resolution = true
		return true

	_resolve_tile_and_turn_end()
	return false


func has_deferred_tile_resolution() -> bool:
	return _deferred_tile_resolution


# Applies the deferred puddle-slide landing effects once the visual
# slide reaches its destination tile.
func finish_deferred_tile_resolution() -> void:
	if not _deferred_tile_resolution:
		return
	_deferred_tile_resolution = false
	_resolve_tile_and_turn_end()


func _resolve_tile_and_turn_end() -> void:
	_manager.char_ctrl.verify_tile(_manager.board)
	_apply_burned_turn()
	_manager.board_ctrl.update_vision_around_player(_manager.board, _manager.player)

	if _manager.player.is_regen():
		_manager.get_hazard_manager().regenerate(_manager)

	check_treasure_tile()
	check_tutorial_progress()
	check_victory()
	check_defeat()


# Applies the per-turn burned damage. Puddle-family tiles and any
# frozen buildup (>= 1%) cancel the effect immediately before it can
# tick. Returns false when the player died or input was locked (for
# example by Reversion auto-activation).
func _apply_burned_turn() -> bool:
	var player = _manager.player
	if player == null or not player.has_method("has_effect") or not player.has_effect("burned"):
		return true
	if player.has_method("is_alive") and not player.is_alive():
		return false
	if bool(_manager.get("game_input_locked")):
		return false
	if _has_frozen_buildup(player) or _is_on_puddle_family_tile(player):
		player.remove_effect("burned")
		return true
	# Burned ignores AP and SP (penetration "sp_ap").
	if _manager.char_ctrl != null and _manager.char_ctrl.has_method("hurt_character"):
		_manager.char_ctrl.hurt_character(1, true, "sp_ap")
	else:
		player.decrement_hp(1)
		if player.has_method("increment_damage_taken"):
			player.increment_damage_taken(1)
		if player.get_hp() <= 0:
			if player.has_method("set_alive"):
				player.set_alive(false)
			if _manager.has_method("handle_game_over"):
				_manager.handle_game_over()
	if player.has_method("is_alive") and not player.is_alive():
		return false
	if player.has_method("advance_turn_effects"):
		player.advance_turn_effects()
	return not bool(_manager.get("game_input_locked"))


# Removes burned when its cancellation conditions already hold (frozen
# buildup or standing on puddle family).
func _cancel_burned_if_ended() -> void:
	var player = _manager.player
	if player == null or not player.has_method("has_effect") or not player.has_effect("burned"):
		return
	if _has_frozen_buildup(player) or _is_on_puddle_family_tile(player):
		player.remove_effect("burned")


func _has_frozen_buildup(player) -> bool:
	if not player.has_method("get_frozen_percent"):
		return false
	return int(player.get_frozen_percent()) >= 1


func _is_on_puddle_family_tile(player) -> bool:
	var board: Array = _manager.board
	if board.is_empty():
		return false
	var px: int = int(player.get_pos_x())
	var py: int = int(player.get_pos_y())
	if px < 0 or px >= board.size() or py < 0 or py >= board[px].size():
		return false
	var tile = board[px][py]
	if tile == null:
		return false
	var obstacle: String = str(tile.get_obstacletype())
	if obstacle == "oil":
		return false
	return str(BoardController.get_obstacle_definition(obstacle).get("family", "")) == "puddle"


# True when the last movement path touched a puddle family / oil slide.
func _path_has_puddle() -> bool:
	if _manager.char_ctrl == null or not _manager.char_ctrl.has_method("get_last_move_path"):
		return false
	var path: Array = _manager.char_ctrl.get_last_move_path()
	var board: Array = _manager.board
	for raw_step in path:
		var sx: int = int(raw_step.x)
		var sy: int = int(raw_step.y)
		if sx < 0 or sx >= board.size() or sy < 0 or sy >= board.size():
			continue
		var obst: String = board[sx][sy].get_obstacletype()
		if obst == "puddle" or obst == "ice_puddle" or obst == "oil":
			return true
	return false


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


# Explicit damage-hook precedence: Blamer reacts to the fresh blood
# first (it counts as one clot, without extra HP loss), then Link
# consumes its linked pal for the same hit. Criticker's own abandonment
# happens later in CharacterTileEffects for damage hazards.
func on_player_damage() -> void:
	if _manager.has_method("get_blamer_controller"):
		var blamer = _manager.get_blamer_controller()
		if blamer != null and blamer.has_method("on_player_damage"):
			blamer.on_player_damage()
	if _manager.has_method("get_smoker_controller"):
		var smoker = _manager.get_smoker_controller()
		if smoker != null and smoker.has_method("on_player_damage"):
			smoker.on_player_damage()
	_manager.get_link_manager().on_player_damage()


# Poison hook: runs after the hit's damage hook and after poison is
# applied. Blamer drinks poisoned blood and dies without success.
func on_player_poisoned() -> void:
	if _manager.has_method("get_blamer_controller"):
		var blamer = _manager.get_blamer_controller()
		if blamer != null and blamer.has_method("on_player_poisoned"):
			blamer.on_player_poisoned()
