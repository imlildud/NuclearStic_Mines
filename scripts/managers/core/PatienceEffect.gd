# ==============================================================
# ======================= PATIENCE EFFECT ======================
# ==============================================================
# Owns Ru's carried patience: a random timer (5-10s when Ru is the
# only carried pal, 3-5s when the player already carries others)
# shown as the `patience` status effect.
#
# When the timer runs out, Ru leaves the carried list (rescued -1,
# which frees her force slot) and is put back on the tile where the
# player is standing, alive and ready to be rescued again. Delivering
# her at the start tile cancels the timer normally.
#
# Owned by GameManager (autoload): it creates the node in _ready()
# so _process() can tick without a scene.

extends Node
class_name PatienceEffect

# ======================= CONSTANTS =======================

const MIN_SOLO: float = 5.0
const MAX_SOLO: float = 10.0
const MIN_WITH_OTHERS: float = 3.0
const MAX_WITH_OTHERS: float = 5.0

# ======================= STATE =======================

var _game_manager = null
var _player = null
var _time_left: float = 0.0
var _active: bool = false


func _init(gm = null) -> void:
	_game_manager = gm


# The current player, or null when there is no game yet (tests).
func _current_player():
	if _game_manager == null or not _game_manager.has_method("get_player"):
		return null
	return _game_manager.get_player()


func _process(delta: float) -> void:
	advance(delta)


# ======================= QUERIES =======================

func is_active() -> bool:
	return _active


func get_remaining_time() -> float:
	return _time_left


# ======================= START =======================

# Starts (or refreshes) Ru's patience. `carrying_others` is whether
# the player already carried another pal before picking Ru up.
# Returns the chosen duration in seconds.
func start(player, carrying_others: bool = false) -> float:
	if player == null:
		return 0.0

	if _player != null and _player != player:
		_reset_state()

	_player = player
	_active = true
	if carrying_others:
		_time_left = randf_range(MIN_WITH_OTHERS, MAX_WITH_OTHERS)
	else:
		_time_left = randf_range(MIN_SOLO, MAX_SOLO)

	if player.has_method("add_effect"):
		player.add_effect("patience", _time_left)
	DebugLog.info("FLAG", "[Patience] Ru picked up (%ds, carrying_others=%s)" % [
		int(round(_time_left)), str(carrying_others)
	])
	return _time_left


# ======================= TICK / END =======================

# Public so tests (and the HUD timer) can advance it without waiting
# on the engine clock.
func advance(delta: float) -> void:
	if not _active:
		return
	_time_left -= delta
	if _player != null and _player.has_method("set_effect_time"):
		_player.set_effect_time("patience", maxf(_time_left, 0.0))
	if _time_left <= 0.0:
		_expire()


func _expire() -> void:
	var player = _player
	_time_left = 0.0
	_active = false
	if player != null and player.has_method("remove_effect"):
		player.remove_effect("patience")

	var current = _current_player()
	if player == null or player != current or not player.is_alive():
		_reset_state()
		return

	_return_ru_to_board(player)
	DebugLog.info("FLAG", "[Patience] Ru ran out of patience and is back on the board")
	_reset_state()


# Takes one rescued pal off the carried count and drops Ru alive on
# the player's current tile. Freeing the rescued slot restores the
# force point the HUD showed as used.
func _return_ru_to_board(player) -> void:
	if player.get_rescued() > 0:
		player.decrement_rescue(1)

	if _game_manager == null or not _game_manager.has_method("get_board"):
		return
	var board = _game_manager.get_board()
	if not (board is Array) or board.is_empty():
		return

	var x: int = player.get_pos_x()
	var y: int = player.get_pos_y()
	if x < 0 or x >= board.size() or y < 0 or y >= board[0].size():
		return
	var tile = board[x][y]
	if tile == null:
		return

	# Never overwrite another living pal in the same tile.
	if tile.get_pal_type() == "none" or not tile.is_pal_alive():
		tile.set_pal_type("ru")
		tile.set_pal_alive(true)

	if _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()


# ======================= CANCEL / RESET =======================

# Stops the timer without returning Ru to the board (delivery,
# reversion or leaving the level). `cleanup` removes the effect from
# the current player; pass false when the player is being discarded.
func cancel(cleanup: bool = true) -> void:
	if cleanup:
		var current = _current_player()
		var target = current if current != null else _player
		if target != null and target.has_method("remove_effect"):
			target.remove_effect("patience")
	_reset_state()


# Forgets the timer at the start of a new game / leaving the Game
# scene without touching the discarded player or board.
func reset_session() -> void:
	_reset_state()


func _reset_state() -> void:
	_player = null
	_time_left = 0.0
	_active = false
