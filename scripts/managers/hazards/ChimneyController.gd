# ==============================================================
# ===================== CHIMNEY CONTROLLER ====================
# ==============================================================
# Owns the Scrapland chimney obstacle: real-time phase cycling and
# the 3x3 heat overlay it emits while active.
#
# CYCLE:
#   off (15s) -> on (5s) -> off ...
#
# PHASES:
#   off : no heat overlay (unless a lit fireplace still covers a tile).
#   on  : 3x3 radius of heat.png (height-checked), including the
#         chimney tile itself. Heat drives the existing heat synergies
#         (fragile ice weakens, stalagmite melts) and thaws frozen.
#
# The chimney cannot be climbed or stepped on, even by Scout; that
# blocker lives in CharacterMovement.
#
# A single looping chimney sound is shared by every chimney on the
# board while any chimney is on, mirroring the geyser loop.
#
# Owned by GameManager (autoload) as a Node child so _process() ticks
# without a scene. Tests can instantiate it with a fake manager and
# call advance(delta) directly.

extends Node
class_name ChimneyController

# ======================= CONSTANTS =======================

const OFF_DURATION: float = 15.0
const ON_DURATION: float = 5.0
const RADIUS: int = 1
const EPSILON: float = 0.0001

# ======================= STATE =======================

var _game_manager = null
var _board: Array = []
# One entry per chimney: {"x": int, "y": int, "state": String, "time_left": float}
var _chimneys: Array = []
var _active: bool = false
var _audio_started: bool = false


func _init(gm = null) -> void:
	_game_manager = gm


func _process(delta: float) -> void:
	if not _active:
		return
	if _is_gameplay_paused():
		return
	advance(delta)


# ======================= LIFECYCLE =======================

# Scans a freshly configured board. Every chimney starts in the off
# phase with no heat radius. Returns the number of registered chimneys.
func setup_board(board: Array) -> int:
	_board = board
	_chimneys.clear()
	_active = true

	if board is Array:
		for x in range(board.size()):
			for y in range(board[x].size()):
				var tile = board[x][y]
				if tile == null or tile.get_obstacletype() != "chimney":
					continue
				tile.set_chimney_state("off")
				_chimneys.append({
					"x": x,
					"y": y,
					"state": "off",
					"time_left": OFF_DURATION,
				})

	var changed_cells: Array = BaseBoardController.apply_chimney_heat(board)
	AudioManager.stop_chimney_loop()
	_audio_started = false
	_request_cells_refresh(changed_cells)
	return _chimneys.size()


# Re-adopts the phases stored on an existing board (used after a
# Reversion snapshot is restored in place). Timers restart at the
# beginning of each saved phase.
func restore_board(board: Array) -> int:
	_board = board
	_chimneys.clear()
	_active = true

	if board is Array:
		for x in range(board.size()):
			for y in range(board[x].size()):
				var tile = board[x][y]
				if tile == null or tile.get_obstacletype() != "chimney":
					continue
				var state: String = tile.get_chimney_state()
				if state != "off" and state != "on":
					state = "off"
				_chimneys.append({
					"x": x,
					"y": y,
					"state": state,
					"time_left": _duration_for(state),
				})

	var changed_cells: Array = BaseBoardController.apply_chimney_heat(board)
	_audio_started = false
	if _has_active_chimney():
		AudioManager.update_chimney_loop(true)
		_audio_started = AudioManager.is_chimney_loop_active()
	else:
		AudioManager.stop_chimney_loop()
	_request_cells_refresh(changed_cells)
	return _chimneys.size()


# Freezes the cycle and silences the loop without discarding the
# board reference (game over / victory under the scoreboard).
func suspend() -> void:
	_active = false
	_audio_started = false
	AudioManager.stop_chimney_loop()


# Full cleanup when leaving the Game scene or starting a new match.
func shutdown() -> void:
	_active = false
	_chimneys.clear()
	_board = []
	_audio_started = false
	AudioManager.stop_chimney_loop()


# Compatibility alias used by sessions/tests that reset managers.
func reset_session() -> void:
	shutdown()


# ======================= QUERIES =======================

func get_chimney_count() -> int:
	return _chimneys.size()


func has_chimney_at(x: int, y: int) -> bool:
	for c in _chimneys:
		if int(c["x"]) == x and int(c["y"]) == y:
			return true
	return false


func get_state_at(x: int, y: int) -> String:
	for c in _chimneys:
		if int(c["x"]) == x and int(c["y"]) == y:
			return str(c["state"])
	return ""


func get_phase_time_left_at(x: int, y: int) -> float:
	for c in _chimneys:
		if int(c["x"]) == x and int(c["y"]) == y:
			return float(c["time_left"])
	return 0.0


func is_active() -> bool:
	return _active


func has_active_chimney() -> bool:
	return _has_active_chimney()


# ======================= ADVANCE / CYCLE =======================

# Public so tests (and the engine tick) can advance the cycle without
# waiting on real time. Handles arbitrarily large deltas across
# multiple phase transitions.
func advance(delta: float) -> void:
	if not _active or delta <= 0.0:
		return
	var remaining: float = delta
	var guard: int = 0
	while remaining > 0.0 and guard < 100000:
		guard += 1
		var board: Array = _get_board()
		_prune_missing_chimneys(board)
		if _chimneys.is_empty():
			if _audio_started:
				_stop_audio()
			break

		var step: float = remaining
		for c in _chimneys:
			var t: float = maxf(float(c["time_left"]), 0.0)
			if t < step:
				step = t

		var transitions: Array = []
		for c in _chimneys:
			var left: float = maxf(float(c["time_left"]) - step, 0.0)
			c["time_left"] = left
			if left <= EPSILON:
				_transition(c, board, transitions)

		remaining = maxf(remaining - step, 0.0)
		if not transitions.is_empty():
			var changed_cells: Array = BaseBoardController.apply_chimney_heat(board)
			_handle_transitions(transitions)
			_request_cells_refresh(changed_cells)
		# Guard against a zero-length slice with no transition.
		if step <= 0.0 and transitions.is_empty():
			break


func _duration_for(state: String) -> float:
	match state:
		"on":
			return ON_DURATION
		_:
			return OFF_DURATION


func _transition(c: Dictionary, board: Array, transitions: Array) -> void:
	var from_state: String = str(c["state"])
	var to_state: String = "on" if from_state == "off" else "off"
	c["state"] = to_state
	c["time_left"] = _duration_for(to_state)

	var cx: int = int(c["x"])
	var cy: int = int(c["y"])
	if cx >= 0 and cx < board.size() and cy >= 0 and cy < board[cx].size():
		var tile = board[cx][cy]
		if tile != null:
			tile.set_chimney_state(to_state)

	transitions.append({
		"x": cx,
		"y": cy,
		"from": from_state,
		"to": to_state,
	})


func _handle_transitions(_transitions: Array) -> void:
	if _has_active_chimney():
		AudioManager.update_chimney_loop(true)
		_audio_started = AudioManager.is_chimney_loop_active()
	else:
		_stop_audio()


func _stop_audio() -> void:
	AudioManager.stop_chimney_loop()
	_audio_started = false


func _has_active_chimney() -> bool:
	for c in _chimneys:
		if str(c["state"]) == "on":
			return true
	return false


# ======================= HELPERS =======================

func _current_board() -> Array:
	return _get_board()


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


func _prune_missing_chimneys(board: Array) -> void:
	if board.is_empty() or _chimneys.is_empty():
		return
	for i in range(_chimneys.size() - 1, -1, -1):
		var c: Dictionary = _chimneys[i]
		var cx: int = int(c["x"])
		var cy: int = int(c["y"])
		if cx < 0 or cx >= board.size() or cy < 0 or cy >= board[cx].size():
			_chimneys.remove_at(i)
			continue
		var tile = board[cx][cy]
		if tile == null or tile.get_obstacletype() != "chimney":
			_chimneys.remove_at(i)


# Notifies only the sectors that own the cells whose heat overlay
# changed. GameManager resolves the active renderer and falls back
# to a full refresh only when there is no tile renderer yet.
func _request_cells_refresh(cells: Array) -> void:
	if _game_manager == null:
		return
	if _game_manager.has_method("mark_board_cells_dirty"):
		if not cells.is_empty():
			_game_manager.mark_board_cells_dirty(cells)
		if _game_manager.has_method("request_hud_refresh"):
			_game_manager.request_hud_refresh()
		return
	if _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()


# HUD-only refresh helper, kept consistent with GeyserController.
func _request_hud_refresh() -> void:
	if _game_manager == null:
		return
	if _game_manager.has_method("request_hud_refresh"):
		_game_manager.request_hud_refresh()
	elif _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()


# Kept as a compatibility fallback for callers/tests that invoke the
# old generic refresh helper.
func _request_refresh() -> void:
	if _game_manager != null and _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()
