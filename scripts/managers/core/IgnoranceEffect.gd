# ==============================================================
# ===================== IGNORANCE EFFECT =======================
# ==============================================================
# Owns the Ignorance keychain punishment: -1 force for 40 seconds
# after a successful use, only when the character has at least 1
# force. The point is restored when the timer expires.
#
# Reusing Ignorance while the penalty is active refreshes the timer
# without stacking a second -1 (it is the same punishment).
#
# Owned by GameManager (autoload): it creates the node in _ready()
# so _process() can tick without a scene.

extends Node
class_name IgnoranceEffect

# ======================= CONSTANTS =======================

const DURATION: float = 40.0
const FORCE_PENALTY: int = 1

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

# Applies the -1 force penalty (or refreshes it if already active on
# the same player). Returns true when the character is debuffed.
func start(player) -> bool:
	if player == null:
		return false

	if _player != null and _player != player:
		# A different player (new level/run): forget the stale one
		# without touching its stats.
		_reset_state()

	if _active and _player == player:
		_time_left = DURATION
		player.add_effect("sedated", DURATION)
		return true

	# No penalty below 1 force, and nothing to restore later either.
	if player.get_force() < 1:
		_reset_state()
		return false

	_player = player
	_active = true
	_time_left = DURATION
	player.decrement_force(FORCE_PENALTY)
	player.add_effect("sedated", DURATION)
	DebugLog.info("FLAG", "[Ignorance] Force -%d for %ds" % [FORCE_PENALTY, int(DURATION)])
	if _game_manager != null and _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()
	return true


# ======================= TICK / END =======================

# Public so tests (and a future HUD timer) can advance it without
# waiting on the engine clock.
func advance(delta: float) -> void:
	if not _active:
		return
	_time_left -= delta
	if _player != null and _player.has_method("set_effect_time"):
		_player.set_effect_time("sedated", maxf(_time_left, 0.0))
	if _time_left <= 0.0:
		_end_effect()


func _end_effect() -> void:
	_time_left = 0.0
	var current = _current_player()
	if _player != null and _player == current:
		current.remove_effect("sedated")
	if _active and _player != null and _player == current:
		current.increment_force(FORCE_PENALTY)
		DebugLog.info("FLAG", "[Ignorance] Force penalty ended")
	if _game_manager != null and _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()
	_reset_state()


# ======================= CANCEL / RESET =======================

# Stops the effect. `cleanup` restores the force point on the current
# player; pass false when the player is being discarded anyway.
func cancel(cleanup: bool = true) -> void:
	var current = _current_player()
	if _player != null and _player == current:
		current.remove_effect("sedated")
		if cleanup and _active:
			current.increment_force(FORCE_PENALTY)
	_reset_state()


# Forgets the effect at the start of a new game or when leaving the
# Game scene: the old player is discarded, so stats are not touched.
func reset_session() -> void:
	_reset_state()


func _reset_state() -> void:
	_player = null
	_time_left = 0.0
	_active = false
