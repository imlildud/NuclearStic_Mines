# ==============================================================
# ======================== POWER EFFECT ========================
# ==============================================================
# Owns the Power (adrenaline syringe) timed buff: temporary
# +2 max HP, +2 force and +3 vision, a one-time +2 HP and +1 SP,
# sped-up music/SFX, and the hurt rebound + blackout when the timer
# runs out (2 HP at >2, 1 HP at exactly 2, nothing at 1).
#
# Reusing the syringe while the effect is active or while the
# character is still recovering from the crash is lethal. That
# decision lives in FlagManager.handle_power(), which asks
# can_use() first.
#
# Owned by GameManager (autoload): it creates the node in _ready()
# so _process() can tick without a scene.

extends Node
class_name PowerEffect

# ======================= CONSTANTS =======================

const HEAL_HP: int = 2
const BUFF_LIMIT_HP: int = 2
const BUFF_FORCE: int = 2
const BUFF_VISION: int = 3
const BUFF_SP: int = 1
const RECOVERY_DURATION: float = 30.0

# Uses left -> effect duration. The first syringe lasts longest.
const DURATIONS: Dictionary = {3: 30.0, 2: 15.0, 1: 8.0}

# ======================= STATE =======================

var _game_manager = null
var _player = null
var _time_left: float = 0.0
var _recovery_left: float = 0.0
var _buff_active: bool = false

var _applied_limit_hp: int = 0
var _applied_force: int = 0
var _applied_vision: int = 0


func _init(gm = null) -> void:
	_game_manager = gm


# The current player, or null when there is no game yet (tests).
func _current_player():
	if _game_manager == null or not _game_manager.has_method("get_player"):
		return null
	return _game_manager.get_player()


func _current_char_ctrl():
	if _game_manager == null:
		return null
	return _game_manager.get("char_ctrl")


func _current_damage_effects():
	if _game_manager == null or not _game_manager.has_method("get_damage_effects"):
		return null
	return _game_manager.get_damage_effects()


func _process(delta: float) -> void:
	advance(delta)


# ======================= QUERIES =======================

# A different player means a previous run/level: its effect is stale
# and must not block the new character.
func can_use(player) -> bool:
	# A mine explosion (AP/SP survive) also starts the recovery state
	# on the character, independently of this node's own timer.
	if player != null and player.has_method("has_effect") and player.has_effect("recovery"):
		return false
	if _player != null and _player != player:
		return true
	return not _buff_active and _recovery_left <= 0.0


func is_active() -> bool:
	return _buff_active


func is_recovering() -> bool:
	return _recovery_left > 0.0


func get_remaining_time() -> float:
	return _time_left


func get_recovery_time() -> float:
	return _recovery_left


# ======================= START =======================

func start(player, uses_left: int) -> void:
	if _player != null and _player != player:
		cancel(false)

	_player = player
	_buff_active = true
	_recovery_left = 0.0
	_time_left = float(DURATIONS.get(uses_left, 8.0))

	_applied_limit_hp = BUFF_LIMIT_HP
	_applied_force = BUFF_FORCE
	_applied_vision = BUFF_VISION

	# Raise the cap before healing so the two HP are not clamped away.
	player.increment_limit_hp(BUFF_LIMIT_HP)
	player.increment_hp(HEAL_HP)
	player.increment_force(BUFF_FORCE)
	player.increment_vision(BUFF_VISION)
	player.increment_sp(BUFF_SP)
	player.add_effect("power", _time_left)

	AudioManager.set_adrenaline_active(true)
	_refresh_vision(false)
	DebugLog.info("FLAG", "[Power] Adrenaline started (%ds)" % int(_time_left))


# ======================= TICK / END =======================

# Public so tests (and a future HUD timer) can advance it without
# waiting on the engine clock.
func advance(delta: float) -> void:
	if _buff_active:
		_time_left -= delta
		if _player != null and _player.has_method("set_effect_time"):
			_player.set_effect_time("power", maxf(_time_left, 0.0))
		if _time_left <= 0.0:
			_end_effect()
	elif _recovery_left > 0.0:
		_recovery_left = maxf(_recovery_left - delta, 0.0)
		if _player != null and _player.has_method("set_effect_time"):
			_player.set_effect_time("recovery", _recovery_left)
			if _recovery_left <= 0.0:
				_player.remove_effect("recovery")


func _end_effect() -> void:
	_time_left = 0.0
	var current = _current_player()

	if _player != null and _player == current:
		_player.remove_effect("power")
		_remove_buffs(_player)

	_buff_active = false
	AudioManager.set_adrenaline_active(false)

	if _player != null and _player == current:
		_refresh_vision(true)
		# Recovery starts before the blackout so a game-over cancel
		# during the visual can clear it.
		_recovery_left = RECOVERY_DURATION
		_player.add_effect("recovery", RECOVERY_DURATION)
		DebugLog.info("FLAG", "[Power] Adrenaline ended")
		if current.is_alive():
			# Rebound: hurt the character (never below 1 HP) with the
			# normal damage feedback, then play the blackout visual.
			# It is NOT a mine step (no mine rules, no death).
			_apply_punishment(_player)
			var fx = _current_damage_effects()
			if fx != null:
				fx.play_power_crash()
	else:
		# The character was replaced (new level/run): just forget it.
		_reset_state()


# ======================= CANCEL =======================

# Stops the effect. `cleanup` removes the buffs from the current
# player; pass false when the player is being discarded anyway.
func cancel(cleanup: bool = true) -> void:
	var current = _current_player()
	if cleanup and current != null and current.has_method("remove_effect"):
		current.remove_effect("power")
		current.remove_effect("recovery")
	if cleanup and _buff_active and _player != null and _player == current:
		_remove_buffs(_player)
	if _buff_active:
		AudioManager.set_adrenaline_active(false)
		_refresh_vision(true)
	_reset_state()


# Ignorance instantly removes the recovery state, so the next Power
# use is allowed again (and its blackout visual is skipped by the
# caller).
func clear_recovery() -> void:
	_recovery_left = 0.0
	var target = _current_player()
	if target == null:
		target = _player
	if target != null and target.has_method("remove_effect"):
		target.remove_effect("recovery")


# Forgets the effect at the start of a new game. The previous player
# and board are already gone, so it only restores the audio and state.
func reset_session() -> void:
	if _buff_active:
		AudioManager.set_adrenaline_active(false)
	_reset_state()


# Reusing the syringe while the effect is active or during recovery
# is lethal: no mine rules, no shield, straight death. The buff is
# removed first so a Reversion save leaves a normal character.
func overdose(_player = null) -> void:
	DebugLog.info("FLAG", "[Power] Overdose")
	cancel(true)
	var char_ctrl = _current_char_ctrl()
	if char_ctrl != null:
		char_ctrl.kill_character()


# ======================= HELPERS =======================

func _remove_buffs(player) -> void:
	if _applied_limit_hp != 0:
		player.decrement_limit_hp(_applied_limit_hp)
	if _applied_force != 0:
		player.decrement_force(_applied_force)
	if _applied_vision != 0:
		player.decrement_vision(_applied_vision)
	_applied_limit_hp = 0
	_applied_force = 0
	_applied_vision = 0


# Rebound when the effect ends: >2 HP loses 2, exactly 2 HPs loses 1,
# 1 HP loses nothing (never kills). The hit goes straight to HP (the
# syringe's SP is a shield against hazards, not against the rebound)
# and plays the normal hurt feedback: sound, sprite flash, blood sparks
# and damage_taken. It also removes the +1 SP granted by the syringe
# (never below 0), without skipping the HP damage.
func _apply_punishment(player) -> void:
	var hp: int = player.get_hp()
	if hp <= 1:
		return
	var damage: int = 2 if hp > 2 else 1

	if player.get_sp() > 0:
		player.decrement_sp(1)

	var char_ctrl = _current_char_ctrl()
	if char_ctrl != null and char_ctrl.get("character") == player:
		char_ctrl.hurt_character(damage, true)
		return

	# Fallback when there is no controller (bare model/tests): same
	# visible hurt feedback without the controller pipeline.
	# The rebound is real damage, so Pact breaks the 0-use keychains.
	player.break_depleted_keychains()
	player.decrement_hp(damage)
	player.increment_damage_taken(damage)
	AudioManager.play_hurt_sfx()
	var fx = _current_damage_effects()
	if fx != null:
		fx.play_damage()


func _reset_state() -> void:
	_player = null
	_time_left = 0.0
	_recovery_left = 0.0
	_buff_active = false
	_applied_limit_hp = 0
	_applied_force = 0
	_applied_vision = 0


func _refresh_vision(full: bool) -> void:
	if _game_manager == null:
		return
	var board_ctrl = _game_manager.get("board_ctrl")
	var board = _game_manager.get("board")
	var player = _current_player()
	if board_ctrl == null or player == null or board is not Array or board.is_empty():
		return
	if full:
		board_ctrl.update_vision(board, player)
	else:
		board_ctrl.update_vision_around_player(board, player)
	if _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()
