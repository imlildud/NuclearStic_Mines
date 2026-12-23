# ==============================================================
# ===================== GEYSER CONTROLLER ======================
# ==============================================================
# Owns the snow geyser hazard: real-time phase cycling and the
# per-second effects on the player.
#
# CYCLE:
#   off (5s) -> boiling (10s) -> on (5s) -> off ...
#
# PHASES:
#   off     : no radius, no smoke overlay.
#   boiling : 3x3 radius (height-checked) of geyser_smoke. While the
#             player stands inside, every second removes 20 percentage
#             points from the accumulated frozen meter.
#   on      : the 3x3 radius becomes geyser_hotsmoke. While the
#             player stands inside, every second deals 1 HP damage
#             ignoring AP/SP and removes 40 frozen percentage points
#             (double boiling's rate). On the 2nd damage tick inside,
#             applies burned for 3 player turns.
#
# A single looping geyser sound is shared by every geyser on the
# board while any geyser is boiling/on. The visual smoke fade lives in
# TileRenderer (geyser_smoke / geyser_hotsmoke crossfades).
#
# Owned by GameManager (autoload): it creates the node in _ready()
# so _process() can tick without a scene. Tests can instantiate it
# with a fake manager and call advance(delta) directly.

extends Node
class_name GeyserController

# ======================= CONSTANTS =======================

const OFF_DURATION: float = 5.0
const BOILING_DURATION: float = 10.0
const ON_DURATION: float = 5.0
# Frozen is an accumulated 0-100 percentage, so boiling subtracts 20
# percentage points per second (same scale as the fireplace's -5).
# Hot smoke removes frozen at double speed (40 per second).
const BOILING_FROZEN_REDUCTION: int = 20
const ON_FROZEN_REDUCTION: int = BOILING_FROZEN_REDUCTION * 2
const ON_DAMAGE: int = 1
const RADIUS: int = 1
const TICK_INTERVAL: float = 1.0
const EPSILON: float = 0.0001

# ======================= STATE =======================

var _game_manager = null
var _board: Array = []
# One entry per geyser: {"x": int, "y": int, "state": String, "time_left": float}
var _geysers: Array = []
var _active: bool = false
var _boil_accum: float = 0.0
var _hot_accum: float = 0.0
var _hot_tick_count: int = 0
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

# Scans a freshly configured board. Every geyser starts in the off
# phase with no radius. Returns the number of registered geysers.
func setup_board(board: Array) -> int:
	_board = board
	_geysers.clear()
	_boil_accum = 0.0
	_hot_accum = 0.0
	_hot_tick_count = 0
	_active = true

	if board is Array:
		for x in range(board.size()):
			for y in range(board[x].size()):
				var tile = board[x][y]
				if tile == null or tile.get_hazardtype() != "geyser":
					continue
				tile.set_geyser_state("off")
				tile.set_smoke_cleared(false)
				tile.cleared_smoke = false
				tile.cleared_geyser_smoke = ""
				_geysers.append({
					"x": x,
					"y": y,
					"state": "off",
					"time_left": OFF_DURATION,
				})

	var changed_cells: Array = BaseBoardController.apply_geyser_radius(board)
	AudioManager.stop_geyser_loop()
	_audio_started = false
	_request_cells_refresh(changed_cells)
	return _geysers.size()


# Re-adopts the phases stored on an existing board (used after a
# Reversion snapshot is restored in place). Timers restart at the
# beginning of each saved phase.
func restore_board(board: Array) -> int:
	_board = board
	_geysers.clear()
	_boil_accum = 0.0
	_hot_accum = 0.0
	_hot_tick_count = 0
	_active = true

	if board is Array:
		for x in range(board.size()):
			for y in range(board[x].size()):
				var tile = board[x][y]
				if tile == null or tile.get_hazardtype() != "geyser":
					continue
				var state: String = tile.get_geyser_state()
				if state != "off" and state != "boiling" and state != "on":
					state = "off"
				_geysers.append({
					"x": x,
					"y": y,
					"state": state,
					"time_left": _duration_for(state),
				})

	var changed_cells: Array = BaseBoardController.apply_geyser_radius(board)
	_audio_started = false
	if _has_active_geyser():
		AudioManager.update_geyser_loop(true)
		_audio_started = AudioManager.is_geyser_loop_active()
	else:
		AudioManager.stop_geyser_loop()
	_request_cells_refresh(changed_cells)
	return _geysers.size()


# Freezes the cycle and silences the loop without discarding the
# board reference (game over / victory under the scoreboard).
func suspend() -> void:
	_active = false
	_boil_accum = 0.0
	_hot_accum = 0.0
	_hot_tick_count = 0
	_audio_started = false
	AudioManager.stop_geyser_loop()


# Full cleanup when leaving the Game scene or starting a new match.
func shutdown() -> void:
	_active = false
	_geysers.clear()
	_board = []
	_boil_accum = 0.0
	_hot_accum = 0.0
	_hot_tick_count = 0
	_audio_started = false
	AudioManager.stop_geyser_loop()


# Compatibility alias used by sessions/tests that reset managers.
func reset_session() -> void:
	shutdown()


# ======================= QUERIES =======================

func get_geyser_count() -> int:
	return _geysers.size()


func has_geyser_at(x: int, y: int) -> bool:
	for g in _geysers:
		if int(g["x"]) == x and int(g["y"]) == y:
			return true
	return false


func get_state_at(x: int, y: int) -> String:
	for g in _geysers:
		if int(g["x"]) == x and int(g["y"]) == y:
			return str(g["state"])
	return ""


func get_phase_time_left_at(x: int, y: int) -> float:
	for g in _geysers:
		if int(g["x"]) == x and int(g["y"]) == y:
			return float(g["time_left"])
	return 0.0


func is_active() -> bool:
	return _active


func has_active_geyser() -> bool:
	return _has_active_geyser()


# ======================= ADVANCE / CYCLE =======================

# Public so tests (and the engine tick) can advance the cycle without
# waiting on real time. Handles arbitrarily large deltas across
# multiple phase transitions and per-second effect ticks.
func advance(delta: float) -> void:
	if not _active or delta <= 0.0:
		return
	var remaining: float = delta
	var guard: int = 0
	while remaining > 0.0 and guard < 100000:
		guard += 1
		var board: Array = _get_board()
		_prune_missing_geysers(board)
		if _geysers.is_empty():
			if _audio_started:
				_stop_audio()
			break

		var step: float = remaining
		for g in _geysers:
			var t: float = maxf(float(g["time_left"]), 0.0)
			if t < step:
				step = t

		# Apply continuous per-second effects for this slice under the
		# phases currently active.
		_tick_effects(step)

		var transitions: Array = []
		for g in _geysers:
			var left: float = maxf(float(g["time_left"]) - step, 0.0)
			g["time_left"] = left
			if left <= EPSILON:
				_transition(g, board, transitions)

		remaining = maxf(remaining - step, 0.0)
		if not transitions.is_empty():
			var changed_cells: Array = BaseBoardController.apply_geyser_radius(board)
			_handle_transitions(transitions)
			_request_cells_refresh(changed_cells)
		# Guard against a zero-length slice with no transition.
		if step <= 0.0 and transitions.is_empty():
			break


func _duration_for(state: String) -> float:
	match state:
		"boiling":
			return BOILING_DURATION
		"on":
			return ON_DURATION
		_:
			return OFF_DURATION


func _transition(g: Dictionary, board: Array, transitions: Array) -> void:
	var from_state: String = str(g["state"])
	var to_state: String = "off"
	match from_state:
		"off":
			to_state = "boiling"
		"boiling":
			to_state = "on"
		"on":
			to_state = "off"
		_:
			to_state = "off"

	g["state"] = to_state
	g["time_left"] = _duration_for(to_state)

	var gx: int = int(g["x"])
	var gy: int = int(g["y"])
	if gx >= 0 and gx < board.size() and gy >= 0 and gy < board[gx].size():
		var tile = board[gx][gy]
		if tile != null:
			tile.set_geyser_state(to_state)

	transitions.append({
		"x": gx,
		"y": gy,
		"from": from_state,
		"to": to_state,
	})


func _handle_transitions(_transitions: Array) -> void:
	if _has_active_geyser():
		AudioManager.update_geyser_loop(true)
		_audio_started = AudioManager.is_geyser_loop_active()
	else:
		_stop_audio()


func _stop_audio() -> void:
	AudioManager.stop_geyser_loop()
	_audio_started = false


func _has_active_geyser() -> bool:
	for g in _geysers:
		var state: String = str(g["state"])
		if state == "boiling" or state == "on":
			return true
	return false


# ======================= PER-SECOND EFFECTS =======================

func _tick_effects(step: float) -> void:
	if step <= 0.0:
		return
	var player = _current_player()
	if player == null or not player.is_alive():
		_boil_accum = 0.0
		_hot_accum = 0.0
		_hot_tick_count = 0
		return

	# The tile overlay already resolves radius, height and overlapping
	# geysers with hot smoke winning over boiling smoke. A tile whose
	# smoke was cleared by Mommy has no overlay, so it is safe as well.
	var phase: String = _effective_smoke_phase_at_player(player)

	if phase == "on":
		_hot_accum += step
		while _hot_accum >= TICK_INTERVAL - EPSILON and player.is_alive():
			_hot_accum = maxf(_hot_accum - TICK_INTERVAL, 0.0)
			_hot_tick_count += 1
			_damage_player(player)
			if player.is_alive():
				# Hot smoke thaws frozen at double the boiling rate.
				_reduce_frozen(player, ON_FROZEN_REDUCTION)
			# On the 2nd damage tick (2 seconds inside) hot smoke applies
			# burned for 3 turns.
			if _hot_tick_count == 2 and player.is_alive():
				_apply_burned(player)
		_boil_accum = 0.0
	else:
		_hot_accum = 0.0
		_hot_tick_count = 0

	if phase == "boiling" and player.is_alive():
		_boil_accum += step
		while _boil_accum >= TICK_INTERVAL - EPSILON and player.is_alive():
			_boil_accum = maxf(_boil_accum - TICK_INTERVAL, 0.0)
			_reduce_frozen(player, BOILING_FROZEN_REDUCTION)
	else:
		_boil_accum = 0.0


func _effective_smoke_phase_at_player(player) -> String:
	var board: Array = _get_board()
	if board.is_empty():
		return ""
	var px: int = player.get_pos_x()
	var py: int = player.get_pos_y()
	if px < 0 or px >= board.size() or py < 0 or py >= board[px].size():
		return ""
	var tile = board[px][py]
	if tile == null or not tile.has_method("get_geyser_smoke_state"):
		return ""
	return str(tile.get_geyser_smoke_state())


func _damage_player(player) -> void:
	if player == null or not player.is_alive():
		return
	var char_ctrl = _current_char_ctrl()
	if char_ctrl != null and char_ctrl.has_method("hurt_character") \
		and char_ctrl.get("character") == player:
		# sp_ap bypasses both Armor and Soft points.
		char_ctrl.hurt_character(ON_DAMAGE, true, "sp_ap")
	else:
		# Bare model / test fallback: direct HP damage, same bypass.
		player.decrement_hp(ON_DAMAGE)
		if player.has_method("increment_damage_taken"):
			player.increment_damage_taken(ON_DAMAGE)
		if player.has_method("break_depleted_keychains"):
			player.break_depleted_keychains()
		if player.get_hp() <= 0:
			if player.has_method("set_alive"):
				player.set_alive(false)
			if _game_manager != null and _game_manager.has_method("handle_game_over"):
				_game_manager.handle_game_over()
	_request_hud_refresh()


func _reduce_frozen(player, amount: int = BOILING_FROZEN_REDUCTION) -> void:
	if player == null or not player.has_method("get_frozen_percent"):
		return
	var before: int = int(player.get_frozen_percent())
	if before <= 0:
		return
	var after: int = maxi(before - amount, 0)
	if player.has_method("reduce_frozen"):
		player.reduce_frozen(mini(amount, before))
	elif player.has_method("set_frozen_percent"):
		player.set_frozen_percent(after)
	_request_hud_refresh()


# Applies burned on the 2nd hot-smoke damage tick. Puddle-family tiles
# and frozen >= 1% cancel it immediately (CharacterModel.apply_burned
# also rejects/clears it when frozen is active).
func _apply_burned(player) -> void:
	if player == null or not player.is_alive():
		return
	if _is_player_on_puddle_family_tile(player):
		if player.has_method("remove_effect"):
			player.remove_effect("burned")
		_request_hud_refresh()
		return
	if player.has_method("get_frozen_percent") \
		and int(player.get_frozen_percent()) >= 1:
		if player.has_method("remove_effect"):
			player.remove_effect("burned")
		_request_hud_refresh()
		return
	if player.has_method("apply_burned"):
		player.apply_burned(CharacterModel.BURNED_TURNS)
	elif player.has_method("add_effect"):
		player.add_effect("burned", float(CharacterModel.BURNED_TURNS), CharacterModel.BURNED_TURNS)
	_request_hud_refresh()


func _is_player_on_puddle_family_tile(player) -> bool:
	var board: Array = _get_board()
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
	return str(BoardController.get_obstacle_definition(obstacle).get("family", "")) == "puddle"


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


func _current_char_ctrl():
	if _game_manager == null:
		return null
	return _game_manager.get("char_ctrl")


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


func _prune_missing_geysers(board: Array) -> void:
	if board.is_empty() or _geysers.is_empty():
		return
	for i in range(_geysers.size() - 1, -1, -1):
		var g: Dictionary = _geysers[i]
		var gx: int = int(g["x"])
		var gy: int = int(g["y"])
		if gx < 0 or gx >= board.size() or gy < 0 or gy >= board[gx].size():
			_geysers.remove_at(i)
			continue
		var tile = board[gx][gy]
		if tile == null or tile.get_hazardtype() != "geyser":
			_geysers.remove_at(i)


# Notifies only the sectors that own the cells whose geyser smoke
# overlay changed. GameManager resolves the active renderer and falls
# back to a full refresh only when there is no tile renderer yet.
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


# HUD-only refresh for per-second geyser effects (HP / frozen changes).
# Never asks the board to redraw all its sectors.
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
