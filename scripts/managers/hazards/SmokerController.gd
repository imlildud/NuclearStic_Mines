# ==============================================================
# ===================== SMOKER CONTROLLER ======================
# ==============================================================
# Owns the Scrap Nest / Smoker Scrapland hazard: a smoker grabs the
# player after they step on his nest. He sticks to the player, demands
# 6 seconds inside `heavy_smoke` within 20s and applies a timed
# `smoker` status effect (shown by the HUD as a clock).
#
# RULES:
#   - Heavy smoke (heavy_smoke) accumulates the smoke counter and
#     restores patience while the player stands inside it; reaching 6s
#     is success and he leaves.
#   - Running out of patience bites the player (applies Poisoned) and
#     he leaves.
#   - heavy_hotsmoke does not count: burned reaction, he flees without
#     biting (no Poisoned penalty).
#
# Owned by GameManager (autoload) as a Node child so _process() ticks
# without a scene. Tests can instantiate it with a fake manager and
# call advance(delta) directly.
extends Node
class_name SmokerController

# ======================= CONSTANTS =======================

const PATIENCE_DURATION: float = 20.0
const SMOKE_GOAL_DURATION: float = 6.0
const LOW_PATIENCE_THRESHOLD: float = 5.0
const EPSILON: float = 0.0001

# ======================= STATE =======================

var _game_manager = null
var _board: Array = []
var _active: bool = false
var _suspended: bool = false
var _time_left: float = 0.0
var _smoke_elapsed: float = 0.0
var _low_warned: bool = false
var _progress_shown: bool = false
var _fueled_warned: bool = false

# Public mirror of the dialogue helper (mirrors CritickerController).
var dialogs = null
var locale_manager = null
var audio_manager = null


func _init(gm = null) -> void:
	_game_manager = gm


func _process(delta: float) -> void:
	if not _active or _suspended:
		return
	if _is_gameplay_paused():
		return
	advance(delta)


# ======================= INITIALIZATION =======================

# Creates a fresh dialogue helper for this session. Safe to call on
# every new game; the previous helper (and its bubble bindings) is
# dropped so it cannot revive old waiters.
func init() -> void:
	locale_manager = null
	if _game_manager != null and _game_manager.has_method("get_locale_manager"):
		locale_manager = _game_manager.get_locale_manager()
	audio_manager = AudioManager
	if dialogs != null and dialogs.has_method("destroy"):
		dialogs.destroy()
	dialogs = SmokerDialogs.new(locale_manager, audio_manager)
	dialogs.init()
	DebugLog.info("SMOKER", "[SmokerController] Initialized")


func _ensure_dialogs() -> void:
	if dialogs == null:
		init()


# ======================= LIFECYCLE =======================

# Registers a freshly configured board. Any attachment from a
# previous match is cleared (its effect removed).
func setup_board(board: Array) -> int:
	_board = board
	_active = false
	_suspended = false
	_time_left = 0.0
	_smoke_elapsed = 0.0
	_low_warned = false
	_progress_shown = false
	_fueled_warned = false
	var player = _current_player()
	if player != null and player.has_method("has_effect") and player.has_effect("smoker"):
		if player.has_method("remove_effect"):
			player.remove_effect("smoker")
	_request_hud_refresh()
	return 0


# Re-adopts the board on an existing board (Reversion).
func restore_board(board: Array) -> int:
	_board = board
	if not _active:
		_suspended = false
	return 0


# Freezes the patience clock without discarding state (game over /
# victory under the scoreboard).
func suspend() -> void:
	_suspended = true


# Full cleanup for leaving the Game scene or starting a new match.
func shutdown() -> void:
	_clear_smoker_state(true)
	_suspended = false
	_board = []


# Compatibility alias used by sessions/tests that reset managers.
func reset_session() -> void:
	shutdown()


# ======================= QUERIES =======================

func is_active() -> bool:
	return _active and not _suspended


func is_suspended() -> bool:
	return _suspended


func get_remaining_time() -> float:
	return _time_left


func get_time_left() -> float:
	return _time_left


func get_smoke_time() -> float:
	return _smoke_elapsed


func get_smoke_progress() -> float:
	return _smoke_elapsed


func is_low_patience_warned() -> bool:
	return _low_warned


func is_progress_shown() -> bool:
	return _progress_shown


# ======================= SNAPSHOT (REVERSION) =======================

func get_snapshot() -> Dictionary:
	if not _active:
		return {}
	return {
		"time_left": _time_left,
		"smoke_elapsed": _smoke_elapsed,
		"low_warned": _low_warned,
		"progress_shown": _progress_shown,
		"fueled_warned": _fueled_warned,
	}


func restore_snapshot(state: Dictionary, board: Array) -> void:
	_board = board
	_active = false
	_suspended = false
	_time_left = 0.0
	_smoke_elapsed = 0.0
	_low_warned = false
	_progress_shown = false
	_fueled_warned = false
	var player = _current_player()
	if state is Dictionary and not state.is_empty():
		_active = true
		_time_left = float(state.get("time_left", PATIENCE_DURATION))
		_smoke_elapsed = float(state.get("smoke_elapsed", 0.0))
		_low_warned = bool(state.get("low_warned", false))
		_progress_shown = bool(state.get("progress_shown", false))
		_fueled_warned = bool(state.get("fueled_warned", false))
		if player != null:
			if not player.has_effect("smoker"):
				if player.has_method("apply_smoker"):
					player.apply_smoker(PATIENCE_DURATION)
				else:
					player.add_effect("smoker", PATIENCE_DURATION)
			if player.has_method("set_effect_time"):
				player.set_effect_time("smoker", maxf(_time_left, 0.0))
	else:
		if player != null and player.has_method("has_effect") and player.has_effect("smoker"):
			player.remove_effect("smoker")
	_request_hud_refresh()


# ======================= ACTIVATION =======================

# Starts the attachment: applies the timed `smoker` effect, resets the
# smoke counter and plays the infection/request dialogue.
func activate() -> bool:
	var player = _current_player()
	if player == null:
		return false

	_clear_smoker_state(true)

	_active = true
	_suspended = false
	_time_left = PATIENCE_DURATION
	_smoke_elapsed = 0.0
	_low_warned = false
	_progress_shown = false
	_fueled_warned = false

	if player.has_method("apply_smoker"):
		player.apply_smoker(PATIENCE_DURATION)
	else:
		player.add_effect("smoker", PATIENCE_DURATION)
	if player.has_method("set_effect_time"):
		player.set_effect_time("smoker", PATIENCE_DURATION)
	_request_hud_refresh()

	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		dialogs.show_infection(func():
			_set_input_locked(false)
		)
	DebugLog.info("SMOKER", "[SmokerController] Attached to player: patience=%.1fs smoke_goal=%.1fs" % [
		PATIENCE_DURATION, SMOKE_GOAL_DURATION
	])
	return true


# ======================= PLAYER HOOKS =======================

# Called by GameRules.on_player_damage when the host takes an external
# hit. The smoker gets angry, bites (hurt_character + Poisoned) and
# leaves. Burning takes precedence and makes him flee without biting.
func on_player_damage() -> void:
	if not _active or _suspended:
		return
	var player = _current_player()
	if player == null or (player.has_method("is_alive") and not player.is_alive()):
		return
	if _has_effect(player, "burned"):
		_flee_burned()
		return
	_anger_bite()


# Called by CharacterTileEffects when the player lands on a tile.
# Burning makes him flee without biting, hot heavy smoke scares him
# away and oil (Fueled) only makes him complain while staying attached.
func on_player_tile_entered(x: int, y: int) -> void:
	if not _active or _suspended:
		return
	var player = _current_player()
	if player == null or (player.has_method("is_alive") and not player.is_alive()):
		return
	if _has_effect(player, "burned"):
		_flee_burned()
		return
	if _is_hot_smoke_at(x, y):
		_flee_hotsmoke()
		return
	if _has_effect(player, "fueled"):
		_trigger_fueled_reaction()


# ======================= TIMER / ADVANCE =======================

# Public so tests (and the engine tick) can advance the clocks without
# waiting on real time. Heavy smoke accumulates the goal and restores
# patience; heavy_hotsmoke makes him flee; patience expiring bites with
# Poisoned.
func advance(delta: float) -> void:
	if not _active or _suspended or delta <= 0.0:
		return
	var player = _current_player()
	if player == null:
		return
	if player.has_method("is_alive") and not player.is_alive():
		return
	if _has_effect(player, "burned"):
		_flee_burned()
		return
	if _is_on_hot_smoke(player):
		_flee_hotsmoke()
		return
	if _has_effect(player, "fueled"):
		_trigger_fueled_reaction()
	else:
		_fueled_warned = false

	var in_heavy_smoke: bool = _is_on_heavy_smoke(player)
	if in_heavy_smoke:
		_smoke_elapsed = minf(_smoke_elapsed + delta, SMOKE_GOAL_DURATION)
		_time_left = minf(_time_left + delta, PATIENCE_DURATION)
	else:
		_time_left = maxf(_time_left - delta, 0.0)
	_sync_effect_time(player)

	if in_heavy_smoke and _smoke_elapsed >= SMOKE_GOAL_DURATION - EPSILON:
		_finish_with_success()
		return
	if _time_left <= EPSILON:
		fail()
		return

	if in_heavy_smoke and not _progress_shown and _smoke_elapsed > 0.0:
		_progress_shown = true
		_ensure_dialogs()
		if dialogs != null:
			_set_input_locked(true)
			dialogs.show_progress(func():
				_set_input_locked(false)
			)
	if not _low_warned and _time_left <= LOW_PATIENCE_THRESHOLD:
		_low_warned = true
		_ensure_dialogs()
		if dialogs != null:
			_set_input_locked(true)
			dialogs.show_low_patience(func():
				_set_input_locked(false)
			)


func _sync_effect_time(player) -> void:
	if player != null and player.has_method("set_effect_time"):
		player.set_effect_time("smoker", maxf(_time_left, 0.0))


func _flee_hotsmoke() -> void:
	if not _active:
		return
	DebugLog.info("SMOKER", "[SmokerController] Burned by heavy_hotsmoke; fleeing")
	_clear_smoker_state(true)
	_request_hud_refresh()
	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		dialogs.show_hotsmoke_reaction(func():
			_set_input_locked(false)
		)


func _flee_burned() -> void:
	if not _active:
		return
	DebugLog.info("SMOKER", "[SmokerController] Host is burning; fleeing without biting")
	_clear_smoker_state(true)
	_request_hud_refresh()
	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		dialogs.show_burned_reaction(func():
			_set_input_locked(false)
		)


func _trigger_fueled_reaction() -> void:
	if _fueled_warned:
		return
	_fueled_warned = true
	DebugLog.info("SMOKER", "[SmokerController] Host smells of oil; staying attached")
	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		dialogs.show_fueled_reaction(func():
			_set_input_locked(false)
		)


func _anger_bite() -> void:
	if not _active:
		return
	DebugLog.info("SMOKER", "[SmokerController] Angered by damage; biting and leaving")
	var player = _current_player()
	_clear_smoker_state(true)
	_bite_player(player)
	_request_hud_refresh()
	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		dialogs.show_player_hurt_reaction(func():
			_set_input_locked(false)
		)


func _bite_player(player) -> void:
	if player == null:
		return
	if player.has_method("is_alive") and not player.is_alive():
		return
	if player.has_method("get_hp") and player.get_hp() <= 0:
		return
	_hurt_player(player)
	if player.has_method("is_alive") and not player.is_alive():
		return
	if player.has_method("get_hp") and player.get_hp() <= 0:
		return
	if player.has_method("apply_poisoned"):
		player.apply_poisoned()
	elif player.has_method("add_effect"):
		player.add_effect("poisoned", CharacterModel.POISON_DURATION)


func _hurt_player(player) -> void:
	var char_ctrl = null
	if _game_manager != null and typeof(_game_manager) == TYPE_OBJECT:
		char_ctrl = _game_manager.get("char_ctrl")
	if char_ctrl != null and char_ctrl.has_method("hurt_character") \
		and char_ctrl.get("character") == player:
		# The smoker's bite ignores the soft shield.
		char_ctrl.hurt_character(1, true)
		return
	if player == null:
		return
	if player.has_method("decrement_hp"):
		player.decrement_hp(1)
	if player.has_method("increment_damage_taken"):
		player.increment_damage_taken(1)
	if player.has_method("get_hp") and player.get_hp() <= 0:
		if player.has_method("set_alive"):
			player.set_alive(false)
		if _game_manager != null and _game_manager.has_method("handle_game_over"):
			_game_manager.handle_game_over()


func fail() -> void:
	if not _active:
		return
	DebugLog.info("SMOKER", "[SmokerController] Patience ran out; biting and leaving")
	var player = _current_player()
	_clear_smoker_state(true)
	_bite_player(player)
	_request_hud_refresh()
	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		var on_failure_done := func():
			_set_input_locked(false)
		dialogs.show_failure(_game_manager, on_failure_done, false)


func complete() -> void:
	if not _active:
		return
	_finish_with_success()


func _finish_with_success() -> void:
	_clear_smoker_state(true)
	var player = _current_player()
	_sync_effect_time(player)
	_request_hud_refresh()
	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		dialogs.show_success(func():
			_set_input_locked(false)
		)


# Cancels the attachment without dialogue or penalty (level reset,
# reversion to a clean state, tests).
func cancel(clear_effect: bool = true) -> void:
	_clear_smoker_state(clear_effect)


# ======================= CLEANUP HELPERS =======================

func _clear_smoker_state(clear_effect: bool) -> void:
	_active = false
	_time_left = 0.0
	_smoke_elapsed = 0.0
	_low_warned = false
	_progress_shown = false
	_fueled_warned = false

	var player = _current_player()
	if clear_effect and player != null and player.has_method("has_effect"):
		if player.has_effect("smoker"):
			player.remove_effect("smoker")
			if player.has_method("set_effect_time"):
				player.set_effect_time("smoker", 0.0)


# ======================= TILE HELPERS =======================

func _has_effect(player, effect_id: String) -> bool:
	return player != null and player.has_method("has_effect") and player.has_effect(effect_id)


func _is_on_heavy_smoke(player) -> bool:
	var tile = _tile_at_player(player)
	if tile == null or not tile.has_method("is_heavy_smoke"):
		return false
	if tile.has_method("was_smoke_cleared") and tile.was_smoke_cleared():
		return false
	if tile.has_method("is_heavy_hotsmoke") and tile.is_heavy_hotsmoke():
		return false
	return tile.is_heavy_smoke()


func _is_on_hot_smoke(player) -> bool:
	var tile = _tile_at_player(player)
	return _is_hot_smoke_tile(tile)


func _is_hot_smoke_at(x: int, y: int) -> bool:
	return _is_hot_smoke_tile(_get_tile(x, y))


func _is_hot_smoke_tile(tile) -> bool:
	if tile == null or not tile.has_method("is_heavy_hotsmoke"):
		return false
	if tile.has_method("was_smoke_cleared") and tile.was_smoke_cleared():
		return false
	return tile.is_heavy_hotsmoke()


func _tile_at_player(player):
	if player == null:
		return null
	return _get_tile(player.get_pos_x(), player.get_pos_y())


func _get_tile(x: int, y: int):
	var board: Array = _get_board()
	if not (board is Array) or board.is_empty():
		return null
	if x < 0 or x >= board.size() or not (board[x] is Array):
		return null
	if y < 0 or y >= board[x].size():
		return null
	return board[x][y]


# ======================= MANAGER HELPERS =======================

func _get_board() -> Array:
	if _game_manager != null and _game_manager.has_method("get_board"):
		var b = _game_manager.get_board()
		if b is Array and not b.is_empty():
			return b
	return _board


func _current_player():
	if _game_manager == null or not _game_manager.has_method("get_player"):
		return null
	return _game_manager.get_player()


func _set_input_locked(locked: bool) -> void:
	if _game_manager != null and _game_manager.has_method("set_game_input_locked"):
		_game_manager.set_game_input_locked(locked)


func _is_gameplay_paused() -> bool:
	if _game_manager == null:
		return false
	var locked = _game_manager.get("game_input_locked")
	if typeof(locked) == TYPE_BOOL and locked:
		return true
	var player = _current_player()
	if player != null and player.has_method("is_alive") and not player.is_alive():
		return true
	return false


func _request_hud_refresh() -> void:
	if _game_manager == null:
		return
	if _game_manager.has_method("request_hud_refresh"):
		_game_manager.request_hud_refresh()
	elif _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()
