# ==============================================================
# ===================== BLAMER CONTROLLER ======================
# ==============================================================
# Owns the Eggs / Blamer snow hazard: one grieving mosquito accuses
# the player after they step on her eggs. She sticks to the player,
# demands 3-5 blood clots scattered around the board within 30s and
# applies a timed `blame` status effect (shown by the HUD as a clock).
#
# RULES:
#   - Clots are a separate TileModel flag (`clot`), never hazardtype.
#     They render on top of fog and are collected by stepping on them.
#   - Heat tiles and boiling geyser smoke pause the patience clock.
#   - Hot geyser smoke enrages her: reaction line, 1 bleeding, she
#     leaves (no further failure penalty).
#   - Taking damage while accused makes her drink the fresh blood; it
#     counts as one clot without extra HP loss.
#   - Being poisoned makes her drink poisoned blood and die, ending
#     the accusation without success or failure penalties.
#   - Running out of patience applies 1 bleeding.
#
# Owned by GameManager (autoload) as a Node child so _process() ticks
# without a scene. Tests can instantiate it with a fake manager and
# call advance(delta) directly.
extends Node
class_name BlamerController

# ======================= CONSTANTS =======================

const PATIENCE_DURATION: float = 30.0
const LOW_PATIENCE_THRESHOLD: float = 10.0
const MIN_CLOTS: int = 3
const MAX_CLOTS: int = 5
const EPSILON: float = 0.0001

# ======================= STATE =======================

var _game_manager = null
var _board: Array = []
var _accused: bool = false
var _suspended: bool = false
var _goal: int = 0
var _collected: int = 0
var _time_left: float = 0.0
var _low_warned: bool = false
var _clot_cells: Array = []
# Damage hazard hits that can also apply a contact effect (poison) defer
# the Blamer damage reaction until the contact roll resolves, so poison
# always wins over the damage blood count for the same hit.
var _defer_contact_effect: bool = false
var _pending_contact_damage: bool = false

# Public mirror of the dialogue helper (mirrors CritickerController).
var dialogs = null
var locale_manager = null
var audio_manager = null


func _init(gm = null) -> void:
	_game_manager = gm


func _process(delta: float) -> void:
	if not _accused or _suspended:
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
	dialogs = BlamerDialogs.new(locale_manager, audio_manager)
	dialogs.init()
	DebugLog.info("BLAMER", "[BlamerController] Initialized")


func _ensure_dialogs() -> void:
	if dialogs == null:
		init()


# ======================= LIFECYCLE =======================

# Registers a freshly configured board. Any accusation from a
# previous match is cleared (its effect removed) and clot flags
# already present on the board are tracked.
func setup_board(board: Array) -> int:
	_board = board
	_accused = false
	_suspended = false
	_defer_contact_effect = false
	_pending_contact_damage = false
	_goal = 0
	_collected = 0
	_time_left = 0.0
	_low_warned = false
	var player = _current_player()
	if player != null and player.has_method("has_effect") and player.has_effect("blame"):
		if player.has_method("remove_effect"):
			player.remove_effect("blame")
	_clot_cells = _scan_board_clots(board)
	_request_hud_refresh()
	return _clot_cells.size()


# Re-adopts the clot flags stored on an existing board (Reversion).
func restore_board(board: Array) -> int:
	_board = board
	_clot_cells = _scan_board_clots(board)
	if not _accused:
		_suspended = false
	return _clot_cells.size()


# Freezes the patience clock without discarding state (game over /
# victory under the scoreboard).
func suspend() -> void:
	_suspended = true


# Full cleanup for leaving the Game scene or starting a new match.
func shutdown() -> void:
	_clear_accusation_state(true, false)
	_suspended = false
	_defer_contact_effect = false
	_pending_contact_damage = false
	_board = []
	_clot_cells.clear()


# Compatibility alias used by sessions/tests that reset managers.
func reset_session() -> void:
	shutdown()


# ======================= QUERIES =======================

func is_active() -> bool:
	return _accused and not _suspended


func is_suspended() -> bool:
	return _suspended


func get_goal() -> int:
	return _goal


func get_collected() -> int:
	return _collected


func get_progress() -> int:
	return _collected


func get_remaining_time() -> float:
	return _time_left


func get_time_left() -> float:
	return _time_left


func get_clot_cells() -> Array:
	return _clot_cells.duplicate()


func get_clot_count() -> int:
	return _clot_cells.size()


func has_clot_at(x: int, y: int) -> bool:
	for cell in _clot_cells:
		if int(cell.x) == x and int(cell.y) == y:
			return true
	return false


func is_low_patience_warned() -> bool:
	return _low_warned


# ======================= SNAPSHOT (REVERSION) =======================

func get_snapshot() -> Dictionary:
	if not _accused:
		return {}
	return {
		"goal": _goal,
		"collected": _collected,
		"time_left": _time_left,
		"low_warned": _low_warned,
	}


func restore_snapshot(state: Dictionary, board: Array) -> void:
	_board = board
	_clot_cells = _scan_board_clots(board)
	_accused = false
	_suspended = false
	_defer_contact_effect = false
	_pending_contact_damage = false
	_goal = 0
	_collected = 0
	_time_left = 0.0
	_low_warned = false
	var player = _current_player()
	if state is Dictionary and not state.is_empty():
		_accused = true
		_goal = int(state.get("goal", 0))
		_collected = int(state.get("collected", 0))
		_time_left = float(state.get("time_left", PATIENCE_DURATION))
		_low_warned = bool(state.get("low_warned", false))
		if player != null:
			if not player.has_effect("blame"):
				if player.has_method("apply_blame"):
					player.apply_blame(PATIENCE_DURATION)
				else:
					player.add_effect("blame", PATIENCE_DURATION)
			player.set_effect_time("blame", maxf(_time_left, 0.0))
	else:
		if player != null and player.has_method("has_effect") and player.has_effect("blame"):
			player.remove_effect("blame")
	_request_hud_refresh()


# ======================= ACTIVATION =======================

# Starts the accusation: picks 3-5 valid tiles for clots, applies the
# timed `blame` effect and plays the infection dialogue.
func activate() -> bool:
	var player = _current_player()
	if player == null:
		return false

	# A fresh accusation replaces any leftovers (no stale clots).
	_clear_accusation_state(true, true)

	_accused = true
	_suspended = false
	_collected = 0
	_time_left = PATIENCE_DURATION
	_low_warned = false
	_goal = randi_range(MIN_CLOTS, MAX_CLOTS)

	var spawned: Array = _spawn_clots(_goal)
	_goal = spawned.size()
	if _goal <= 0:
		_accused = false
		return false

	if player.has_method("apply_blame"):
		player.apply_blame(PATIENCE_DURATION)
	else:
		player.add_effect("blame", PATIENCE_DURATION)
	if player.has_method("set_effect_time"):
		player.set_effect_time("blame", PATIENCE_DURATION)
	_request_cells_refresh(spawned)

	# Being poisoned when the accusation starts ends it immediately
	# without success.
	if player.has_method("has_effect") and player.has_effect("poisoned"):
		_handle_poisoned()
		return true

	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		dialogs.show_infection(_goal, func():
			_set_input_locked(false)
		)
	DebugLog.info("BLAMER", "[BlamerController] Accused player: goal=%d clots=%d" % [_goal, _clot_cells.size()])
	return true


# ======================= CLOTS =======================

func _spawn_clots(count: int) -> Array:
	var board: Array = _get_board()
	var available: Array = []
	if board is Array:
		var player = _current_player()
		var px: int = player.get_pos_x() if player != null else -1
		var py: int = player.get_pos_y() if player != null else -1
		for x in range(board.size()):
			if not (board[x] is Array):
				continue
			for y in range(board[x].size()):
				var tile = board[x][y]
				if tile == null:
					continue
				if not _is_valid_clot_tile(tile):
					continue
				if x == px and y == py:
					continue
				available.append(Vector2i(x, y))

	var selected: Array = []
	for _i in range(mini(count, available.size())):
		var index: int = randi_range(0, available.size() - 1)
		var cell: Vector2i = available[index]
		available.remove_at(index)
		var tile = board[cell.x][cell.y]
		tile.set_clot(true)
		selected.append(cell)
		_clot_cells.append(cell)
	return selected


func _is_valid_clot_tile(tile) -> bool:
	if tile.is_start():
		return false
	if tile.get_hazardtype() != "none":
		return false
	var obstacle: String = str(tile.get_obstacletype())
	if obstacle != "none" and obstacle != "":
		return false
	if tile.get_pal_type() != "none":
		return false
	if tile.have_treasure():
		return false
	if tile.has_clot():
		return false
	if tile.is_heat():
		return false
	if tile.is_smoke():
		return false
	if tile.get_damageratio():
		return false
	if tile.get_detectionratio():
		return false
	return true


# Called by CharacterTileEffects when the player lands on a tile.
# Precedence: poison death > hotsmoke enrage > clot pickup. The tile's
# own hazard/damage hook runs afterwards from CharacterTileEffects.
func on_player_tile_entered(x: int, y: int) -> void:
	if not _accused or _suspended:
		return
	var player = _current_player()
	if player == null or (player.has_method("is_alive") and not player.is_alive()):
		return
	if player.has_method("has_effect") and player.has_effect("poisoned"):
		_handle_poisoned()
		return
	if _is_on_hot_smoke(player):
		_enrage_hotsmoke()
		return
	var tile = _get_tile(x, y)
	if tile != null and tile.has_clot():
		collect_clot_at(x, y)


# Collects the clot at the given cell: clears only that cell (dirty
# only its sector), advances progress and shows the right line.
func collect_clot_at(x: int, y: int) -> bool:
	if not _accused or _suspended:
		return false
	var tile = _get_tile(x, y)
	if tile == null or not tile.has_clot():
		return false
	_play_crunch_sfx()
	tile.set_clot(false)
	_remove_clot_cell(Vector2i(x, y))
	_request_cells_refresh([Vector2i(x, y)])

	_collected += 1
	_request_hud_refresh()
	if _collected >= _goal:
		_finish_with_success(true)
	else:
		_ensure_dialogs()
		if dialogs != null:
			_set_input_locked(true)
			dialogs.show_progress(_goal - _collected, func():
				_set_input_locked(false)
			)
	return true


# ======================= PLAYER HOOKS =======================

# Marks the start of a damage hazard hit that can also roll a poison
# contact effect. Blamer defers its damage reaction until
# end_contact_effect(), letting poison win if it applies on the same hit.
func begin_contact_effect() -> void:
	_defer_contact_effect = true
	_pending_contact_damage = false


# Resolves the deferred damage reaction when the contact effect roll is
# done and did not poison the player.
func end_contact_effect() -> void:
	_defer_contact_effect = false
	var pending: bool = _pending_contact_damage
	_pending_contact_damage = false
	if pending:
		# Re-run the regular damage resolver so hotsmoke/poison/alive
		# precedence still applies after a non-poison contact roll.
		on_player_damage()


# Called by GameRules.on_player_damage (through GameManager) when the
# player takes an external hit. Blamer reacts before Link and after
# Criticker's own abandonment (which lives in CharacterTileEffects).
func on_player_damage() -> void:
	if _defer_contact_effect:
		_pending_contact_damage = true
		return
	if not _accused or _suspended:
		return
	var player = _current_player()
	if player == null or (player.has_method("is_alive") and not player.is_alive()):
		return
	if _is_on_hot_smoke(player):
		_enrage_hotsmoke()
		return
	if player.has_method("has_effect") and player.has_effect("poisoned"):
		_handle_poisoned()
		return
	_apply_damage_blood()


# Counts the fresh blood as one less clot needed (-1 goal) and plays the
# reaction (or success when it completes the debt). No extra HP loss is
# applied here.
func _apply_damage_blood() -> void:
	if not _accused or _suspended:
		return
	var player = _current_player()
	if player == null or (player.has_method("is_alive") and not player.is_alive()):
		return
	_goal = maxi(_goal - 1, 0)
	_request_hud_refresh()
	var finished: bool = _goal <= 0 or _collected >= _goal
	DebugLog.info("BLAMER", "[BlamerController] Took blood from player damage (goal=%d collected=%d)" % [_goal, _collected])
	if finished:
		_clear_accusation_state(true, true)
		_ensure_dialogs()
		if dialogs != null:
			_set_input_locked(true)
			var lines: Array = [
				dialogs.get_text("mosquito.reactions.player_hurt"),
				dialogs.get_text("mosquito.success.main"),
				dialogs.get_text("mosquito.success.farewell"),
			]
			dialogs.show_lines(lines, func():
				_set_input_locked(false)
			)
	else:
		_ensure_dialogs()
		if dialogs != null:
			_set_input_locked(true)
			dialogs.show_damage_reaction(func():
				_set_input_locked(false)
			)


# Called by CharacterController.apply_contact_effect after poison is
# applied. Poison takes the blood and kills the mosquito without
# success, even if the same hit also damaged the player.
func on_player_poisoned() -> void:
	if _defer_contact_effect:
		_pending_contact_damage = false
	if not _accused or _suspended:
		return
	_handle_poisoned()


func _handle_poisoned() -> void:
	if not _accused:
		return
	DebugLog.info("BLAMER", "[BlamerController] Poisoned blood; mosquito dies")
	_clear_accusation_state(true, true)
	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		dialogs.show_poison_reaction(func():
			_set_input_locked(false)
		)


func _enrage_hotsmoke() -> void:
	if not _accused:
		return
	DebugLog.info("BLAMER", "[BlamerController] Enraged by hot geyser smoke")
	var player = _current_player()
	_clear_accusation_state(true, true)
	# Enraged mother lands one direct hit through hurt_character
	# (ignoring Armor and Soft points), then applies one bleeding.
	if player != null and (not player.has_method("is_alive") or player.is_alive()) \
		and (not player.has_method("get_hp") or player.get_hp() > 0):
		_hurt_player(player)
	if player != null and player.has_method("apply_bleeding"):
		player.apply_bleeding()
	_request_hud_refresh()
	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		dialogs.show_hotsmoke_reaction(func():
			_set_input_locked(false)
		)


# ======================= TIMER / ADVANCE =======================

# Public so tests (and the engine tick) can advance patience without
# waiting on real time. Heat and boiling geyser smoke pause it; hot
# smoke ends the accusation; expiring hits then applies 1 bleeding.
func advance(delta: float) -> void:
	if not _accused or _suspended or delta <= 0.0:
		return
	var player = _current_player()
	if player == null:
		return
	if player.has_method("is_alive") and not player.is_alive():
		return
	if player.has_method("has_effect") and player.has_effect("poisoned"):
		_handle_poisoned()
		return
	if _is_on_hot_smoke(player):
		_enrage_hotsmoke()
		return
	if _is_on_pause_tile(player):
		_sync_effect_time(player)
		return

	_time_left = maxf(_time_left - delta, 0.0)
	_sync_effect_time(player)
	if _time_left <= EPSILON:
		fail()
		return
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
		player.set_effect_time("blame", maxf(_time_left, 0.0))


# Applies the Blamer's direct hit through the character controller when
# available; bare test models take the same HP hit.
func _hurt_player(player) -> void:
	var char_ctrl = null
	if _game_manager != null and typeof(_game_manager) == TYPE_OBJECT:
		char_ctrl = _game_manager.get("char_ctrl")
	if char_ctrl != null and char_ctrl.has_method("hurt_character") \
		and char_ctrl.get("character") == player:
		char_ctrl.hurt_character(1, true, "sp_ap")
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


func _play_crunch_sfx() -> void:
	if audio_manager != null and audio_manager.has_method("play_crunch_sfx"):
		audio_manager.play_crunch_sfx()
	else:
		AudioManager.play_crunch_sfx()


func fail() -> void:
	if not _accused:
		return
	DebugLog.info("BLAMER", "[BlamerController] Patience ran out")
	var player = _current_player()
	_clear_accusation_state(true, true)
	# Timeout hits with hurt_character first, then applies one bleeding.
	if player != null and (not player.has_method("is_alive") or player.is_alive()) \
		and (not player.has_method("get_hp") or player.get_hp() > 0):
		_hurt_player(player)
	if player != null and player.has_method("apply_bleeding"):
		player.apply_bleeding()
	_request_hud_refresh()
	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		# The bleeding penalty is applied above, so the dialog must
		# not apply it a second time.
		var on_failure_done := func():
			_set_input_locked(false)
		dialogs.show_failure(_game_manager, on_failure_done, false)


func complete() -> void:
	if not _accused:
		return
	_finish_with_success(false)


func _finish_with_success(prefix_last_clot: bool) -> void:
	_clear_accusation_state(true, true)
	var player = _current_player()
	_sync_effect_time(player)
	_ensure_dialogs()
	if dialogs != null:
		_set_input_locked(true)
		var prefix_key: String = "mosquito.progress.last_clot" if prefix_last_clot else ""
		var on_success_done := func():
			_set_input_locked(false)
		dialogs.show_success(on_success_done, prefix_key)


# Cancels the accusation without dialogue or penalty (level reset,
# reversion to a clean state, tests).
func cancel(clear_effect: bool = true, clear_clots: bool = true) -> void:
	_clear_accusation_state(clear_effect, clear_clots)


# ======================= CLEANUP HELPERS =======================

func _clear_accusation_state(clear_effect: bool, clear_clots: bool = true) -> void:
	_accused = false
	_goal = 0
	_collected = 0
	_time_left = 0.0
	_low_warned = false

	var player = _current_player()
	if clear_effect and player != null and player.has_method("has_effect"):
		if player.has_effect("blame"):
			player.remove_effect("blame")
			if player.has_method("set_effect_time"):
				player.set_effect_time("blame", 0.0)

	if clear_clots:
		var cells: Array = _clear_all_clots()
		if not cells.is_empty():
			_request_cells_refresh(cells)
	_clot_cells.clear()


func _clear_all_clots() -> Array:
	var cells: Array = []
	var board: Array = _get_board()
	if board is Array:
		for x in range(board.size()):
			if not (board[x] is Array):
				continue
			for y in range(board[x].size()):
				var tile = board[x][y]
				if tile != null and tile.has_clot():
					tile.set_clot(false)
					cells.append(Vector2i(x, y))
	else:
		for cell in _clot_cells:
			cells.append(cell)
	return cells


func _scan_board_clots(board: Array) -> Array:
	var cells: Array = []
	if board is Array:
		for x in range(board.size()):
			if not (board[x] is Array):
				continue
			for y in range(board[x].size()):
				var tile = board[x][y]
				if tile != null and tile.has_clot():
					cells.append(Vector2i(x, y))
	return cells


func _remove_clot_cell(cell: Vector2i) -> void:
	for i in range(_clot_cells.size() - 1, -1, -1):
		if _clot_cells[i] == cell:
			_clot_cells.remove_at(i)


# ======================= TILE HELPERS =======================

func _is_on_hot_smoke(player) -> bool:
	var tile = _tile_at_player(player)
	if tile == null or not tile.has_method("get_geyser_smoke_state"):
		return false
	return str(tile.get_geyser_smoke_state()) == "on"


func _is_on_pause_tile(player) -> bool:
	var tile = _tile_at_player(player)
	if tile == null:
		return false
	if tile.is_heat():
		return true
	if tile.has_method("get_geyser_smoke_state") and str(tile.get_geyser_smoke_state()) == "boiling":
		return true
	return false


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


func _request_hud_refresh() -> void:
	if _game_manager == null:
		return
	if _game_manager.has_method("request_hud_refresh"):
		_game_manager.request_hud_refresh()
	elif _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()
