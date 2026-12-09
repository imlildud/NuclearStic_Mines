# ==============================================================
# ======================= INPUT MANAGER ========================
# ==============================================================
# Receives all player input (keyboard, touch-pad / HUD buttons) and
# translates it into game actions.
#
# It does NOT know the board or the character: it calls Game's action
# methods (move, flag, pause...) and Game reaches GameManager's logic
# (handle_input, handle_flag_direction) through them.
#
# Owned by the Game scene: Game._ready() creates it, adds it as a
# child and calls setup(self, hud).

extends Node
class_name InputManager

# ======================= CONSTANTS =======================

# Throttles for the flag / swamp actions (moved from Game.gd).
const FLAG_DELAY: float = 0.15
const SWAMP_DELAY: float = 0.3

# ======================= STATE =======================

var _game = null            # Game scene (owns the actions)
var _hud = null             # HUD (emits the button signals)

var _last_flag_time: float = 0.0
var _last_swamp_time: float = 0.0


# ======================= SETUP =======================

# game: the Game scene. hud: the HUD node. The GameManager autoload
# is reached directly (it owns the input lock and the bubble check).
func setup(game, hud) -> void:
	_game = game
	_hud = hud
	_hud.move_requested.connect(_on_move_requested)
	_hud.flag_requested.connect(_on_flag_requested)
	_hud.swamp_requested.connect(_on_swamp_requested)
	_hud.restart_requested.connect(_on_restart_requested)
	_hud.pause_requested.connect(_on_pause_requested)
	_hud.back_requested.connect(_on_back_requested)


# ======================= INPUT =======================

# Keyboard: WASD/arrows move and flag, F cycles flag mode, R rewinds,
# ESC pauses. Only unhandled keys reach here (a focused Control, like
# a modal button, eats its own keys first). Each action checks its own
# gate: movement has its own (it is allowed during a tutorial
# waitForMove), the rest use the general one.
func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	match event.keycode:
		KEY_W: _on_move_requested("Up")
		KEY_S: _on_move_requested("Down")
		KEY_A: _on_move_requested("Left")
		KEY_D: _on_move_requested("Right")
		KEY_UP: _on_flag_requested("Up")
		KEY_DOWN: _on_flag_requested("Down")
		KEY_LEFT: _on_flag_requested("Left")
		KEY_RIGHT: _on_flag_requested("Right")
		KEY_F: _on_swamp_requested()
		KEY_R: _on_restart_requested()
		KEY_ESCAPE: _on_pause_requested()


# True while the game accepts player input: not locked and no radio
# dialogue on screen. The bubble check matters because the first
# tutorial dialogue unlocks the game input between lines, so the
# lock alone does not block input there (bug #5 follow-up).
func _is_input_allowed() -> bool:
	if GameManager.game_input_locked:
		return false
	if GameManager.is_bubble_text_visible():
		return false
	return true


# Movement is allowed when input is allowed, OR when the tutorial is
# waiting for a real step: the bubble is visible then, but the step
# is exactly what the dialog waits for, so blocking it deadlocks the
# first tutorial phase.
func _is_move_allowed() -> bool:
	if GameManager.game_input_locked:
		return false
	if GameManager.is_bubble_text_visible() and not GameManager.is_waiting_for_move():
		return false
	return true


# ======================= ACTIONS (from keyboard / HUD) =======================

func _on_move_requested(direction: String) -> void:
	if not _is_move_allowed():
		return
	if _game != null:
		_game._move(direction)


func _on_flag_requested(direction: String) -> void:
	if not _is_input_allowed():
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if now - _last_flag_time < FLAG_DELAY:
		return
	_last_flag_time = now
	if _game != null:
		_game._handle_flag(direction)


func _on_swamp_requested() -> void:
	if not _is_input_allowed():
		return
	var now: float = Time.get_ticks_msec() / 1000.0
	if now - _last_swamp_time < SWAMP_DELAY:
		return
	_last_swamp_time = now
	if _game != null:
		_game._cycle_flag_mode()


func _on_restart_requested() -> void:
	if not _is_input_allowed():
		return
	if _game != null:
		_game._reversion()


func _on_pause_requested() -> void:
	if not _is_input_allowed():
		return
	if _game != null:
		_game._pause()


func _on_back_requested() -> void:
	if not _is_input_allowed():
		return
	if _game != null:
		_game._on_back_pressed()
