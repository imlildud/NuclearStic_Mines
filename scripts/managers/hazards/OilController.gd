# ==============================================================
# ===================== OIL CONTROLLER =========================
# ==============================================================
# Owns Scrapland Oil combustion, the one-way 3x3 chain wave and the
# player's `fueled` effect interactions.
#
# OIL CYCLE:
#   idle -> rising (exponential 0..100) -> holding (100% for 3s)
#        -> falling (100..0) -> idle (oil itself is never consumed).
#
# PROPAGATION:
#   When an oil reaches >= 60% it ignites every oil in its 3x3 radius
#   whose fuel is still exactly 0. Oils with fuel > 0 are ignored, so
#   each wave travels in one direction and never loops back.
#   Heavy Smoke blocks ignition/propagation until heat turns it into
#   heavy_hotsmoke; hotsmoke no longer blocks and ignites its oil.
#
# IGNITION SOURCES:
#   heat tiles (chimney/fireplace), any oil with fuel > 0 (also heat),
#   heavy_hotsmoke on the tile, an adjacent oil crossing 60%, or the
#   player stepping on it with Burned. heavy_hotsmoke is not permanent:
#   without heat it cools back to normal heavy_smoke.
#
# PLAYER `fueled`:
#   60s controller-owned effect; drains 1.5x inside heavy_smoke; on a
#   heavy_hotsmoke tile it ignites the player (damage + Burned and the
#   effect is consumed); standing next to an oil with fuel >= 60% burns
#   a fueled player (consumes fueled); normal puddles clear it on step.

extends Node
class_name OilController

# ======================= CONSTANTS =======================

const MAX_FUEL: float = 100.0
const PROPAGATION_THRESHOLD: float = 60.0
const RISE_DURATION: float = 2.0
const HOLD_DURATION: float = 3.0
const FALL_DURATION: float = 2.0
# Exponential shape for the 0..100 rise: f(p) = (exp(k*p)-1)/(exp(k)-1)
# (slow start, rapid approach to 100%). 60% is crossed near p ~= 0.875.
const RISE_CURVE: float = 4.0
const EPSILON: float = 0.0001

# ======================= STATE =======================

var _game_manager = null
var _board: Array = []
# One entry per oil tile:
# {"x", "y", "tile", "phase": idle/rising/holding/falling,
#  "t": elapsed seconds in phase, "propagated": bool}
var _oils: Array = []
var _oil_lookup: Dictionary = {}
var _active: bool = false
var _audio_active: bool = false


func _init(gm = null) -> void:
	_game_manager = gm


func _process(delta: float) -> void:
	if not _active:
		return
	if _is_gameplay_paused():
		return
	advance(delta)


# ======================= LIFECYCLE =======================

# Scans a fresh board: every oil starts idle with fuel 0.
func setup_board(board: Array) -> int:
	_board = board
	_rebuild_oil_entries()
	_active = true
	for entry in _oils:
		entry["phase"] = "idle"
		entry["t"] = 0.0
		entry["propagated"] = false
		entry["tile"].set_oil_fuel(0.0)
	var changed: Dictionary = {}
	_apply_ignition_sources(changed)
	_sync_audio()
	_request_cells_refresh(changed.keys())
	return _oils.size()


# Re-adopts an existing board after regeneration / retry. Fuel stored on
# the tiles is preserved; fresh boards simply contain all zeros.
func restore_board(board: Array) -> int:
	_board = board
	_rebuild_oil_entries()
	_active = true
	for entry in _oils:
		var value: float = clampf(float(entry["tile"].get_fuel()), 0.0, MAX_FUEL)
		if value <= 0.001:
			entry["phase"] = "idle"
			entry["t"] = 0.0
			entry["propagated"] = false
		elif value >= MAX_FUEL - 0.001:
			entry["phase"] = "holding"
			entry["t"] = 0.0
			entry["propagated"] = true
		else:
			entry["phase"] = "rising"
			entry["t"] = _time_for_rising_fuel(value)
			entry["propagated"] = value >= PROPAGATION_THRESHOLD
	_sync_audio()
	_request_hud_refresh()
	return _oils.size()


# Freezes combustion and stops the loop (scoreboard / game over).
func suspend() -> void:
	_active = false
	_stop_audio()


# Full cleanup when leaving the Game scene or starting a new match.
func shutdown() -> void:
	_active = false
	_oils.clear()
	_oil_lookup.clear()
	_board = []
	_stop_audio()


# Compatibility alias used by sessions/tests that reset managers.
func reset_session() -> void:
	shutdown()


# ======================= SNAPSHOT (REVERSION) =======================

func get_snapshot() -> Dictionary:
	var cells: Array = []
	for entry in _oils:
		cells.append({
			"x": int(entry["x"]),
			"y": int(entry["y"]),
			"phase": str(entry["phase"]),
			"t": float(entry["t"]),
			"propagated": bool(entry["propagated"]),
		})
	return {"cells": cells}


func restore_snapshot(state: Dictionary, board: Array) -> void:
	_board = board
	_rebuild_oil_entries()
	_active = true
	var by_cell: Dictionary = {}
	if state is Dictionary and state.get("cells", []) is Array:
		for raw in state.get("cells", []):
			if not (raw is Dictionary):
				continue
			var key := Vector2i(int(raw.get("x", -1)), int(raw.get("y", -1)))
			by_cell[key] = raw
	var changed: Dictionary = {}
	for entry in _oils:
		var key := Vector2i(int(entry["x"]), int(entry["y"]))
		var saved = by_cell.get(key, null)
		if saved == null:
			entry["phase"] = "idle"
			entry["t"] = 0.0
			entry["propagated"] = false
			_set_entry_fuel(entry, 0.0, changed)
			continue
		var phase: String = str(saved.get("phase", "idle"))
		if phase not in ["idle", "rising", "holding", "falling"]:
			phase = "idle"
		entry["phase"] = phase
		entry["t"] = maxf(float(saved.get("t", 0.0)), 0.0)
		entry["propagated"] = bool(saved.get("propagated", false))
		_set_entry_fuel(entry, _entry_fuel(entry), changed)
	_sync_audio()
	_request_cells_refresh(changed.keys())
	_request_hud_refresh()


# ======================= QUERIES =======================

func is_active() -> bool:
	return _active

func get_oil_count() -> int:
	return _oils.size()

func has_oil_at(x: int, y: int) -> bool:
	return _oil_lookup.has(Vector2i(x, y))

func get_fuel_at(x: int, y: int) -> float:
	var entry = _oil_lookup.get(Vector2i(x, y), null)
	if entry == null:
		return 0.0
	return float(entry["tile"].get_fuel())

func get_phase_at(x: int, y: int) -> String:
	var entry = _oil_lookup.get(Vector2i(x, y), null)
	if entry == null:
		return ""
	return str(entry["phase"])

func is_burning_at(x: int, y: int) -> bool:
	var entry = _oil_lookup.get(Vector2i(x, y), null)
	if entry == null:
		return false
	return str(entry["phase"]) != "idle" or float(entry["tile"].get_fuel()) > 0.0

func is_audio_active() -> bool:
	return _audio_active


# Starts an oil burning immediately (used by stepping with Burned and
# exposed for tests). Returns true only when it was idle.
func ignite_at(x: int, y: int) -> bool:
	var entry = _oil_lookup.get(Vector2i(x, y), null)
	if entry == null:
		return false
	if str(entry["phase"]) != "idle" or float(entry["tile"].get_fuel()) > 0.0:
		return false
	var changed: Dictionary = {}
	if _tile_blocks_oil(entry["tile"], Vector2i(x, y), changed):
		return false
	_start_rising(entry, changed)
	_sync_audio()
	_request_cells_refresh(changed.keys())
	return true


# ======================= ADVANCE =======================

# Public so tests (and the engine tick) can advance combustion without
# real time. Handles arbitrarily large deltas, phase transitions and
# chain propagation inside one call.
func advance(delta: float) -> void:
	if not _active or delta <= 0.0:
		return
	var remaining: float = delta
	var changed: Dictionary = {}
	var guard: int = 0

	while remaining > EPSILON and guard < 10000:
		guard += 1
		_apply_ignition_sources(changed)
		_extinguish_blocked_oils(changed)
		_propagate_thresholds(changed)

		var step: float = remaining
		var has_active: bool = false
		for entry in _oils:
			var phase: String = str(entry["phase"])
			if phase == "idle":
				continue
			has_active = true
			var t: float = float(entry["t"])
			if phase == "rising":
				if not bool(entry["propagated"]):
					var t60: float = _time_for_rising_fuel(PROPAGATION_THRESHOLD)
					if t < t60:
						step = minf(step, t60 - t)
				step = minf(step, maxf(RISE_DURATION - t, 0.0))
			elif phase == "holding":
				step = minf(step, maxf(HOLD_DURATION - t, 0.0))
			elif phase == "falling":
				step = minf(step, maxf(FALL_DURATION - t, 0.0))

		if not has_active:
			break
		if step <= EPSILON:
			# Process phase edges at the current point and retry; this
			# also catches just-crossed 60% thresholds.
			var progressed: bool = _finish_phase_transitions(changed)
			_propagate_thresholds(changed)
			if not progressed:
				break
			continue

		for entry in _oils:
			if str(entry["phase"]) == "idle":
				continue
			entry["t"] = float(entry["t"]) + step
			_sync_entry_fuel(entry, changed)
		_propagate_thresholds(changed)
		_finish_phase_transitions(changed)
		remaining -= step

	var player = _current_player()
	var had_fueled: bool = player != null and player.has_method("has_effect") \
		and player.has_effect("fueled")
	_process_player_fueled(delta, changed)
	var has_fueled: bool = player != null and player.has_method("has_effect") \
		and player.has_effect("fueled")
	_sync_audio()
	if not changed.is_empty():
		_request_cells_refresh(changed.keys())
	if not changed.is_empty() or had_fueled or has_fueled:
		_request_hud_refresh()


func _finish_phase_transitions(changed: Dictionary) -> bool:
	var any: bool = false
	for entry in _oils:
		var phase: String = str(entry["phase"])
		if phase == "rising" and float(entry["t"]) >= RISE_DURATION - EPSILON:
			entry["phase"] = "holding"
			entry["t"] = 0.0
			any = true
			_sync_entry_fuel(entry, changed)
		elif phase == "holding" and float(entry["t"]) >= HOLD_DURATION - EPSILON:
			entry["phase"] = "falling"
			entry["t"] = 0.0
			any = true
			_sync_entry_fuel(entry, changed)
		elif phase == "falling" and float(entry["t"]) >= FALL_DURATION - EPSILON:
			entry["phase"] = "idle"
			entry["t"] = 0.0
			entry["propagated"] = false
			any = true
			_sync_entry_fuel(entry, changed)
	return any


# ======================= IGNITION / PROPAGATION =======================

func _apply_ignition_sources(changed: Dictionary) -> void:
	var player = _current_player()
	for entry in _oils:
		if str(entry["phase"]) != "idle":
			continue
		var tile = entry["tile"]
		var cell := Vector2i(int(entry["x"]), int(entry["y"]))
		if _tile_blocks_oil(tile, cell, changed):
			continue
		var source: bool = tile.is_heat() or tile.is_heavy_hotsmoke()
		if not source and player != null:
			if int(player.get_pos_x()) == cell.x and int(player.get_pos_y()) == cell.y \
				and player.has_method("has_effect") and player.has_effect("burned"):
				source = true
		if source:
			_start_rising(entry, changed)


func _extinguish_blocked_oils(changed: Dictionary) -> void:
	for entry in _oils:
		if str(entry["phase"]) == "idle":
			continue
		var cell := Vector2i(int(entry["x"]), int(entry["y"]))
		if _tile_blocks_oil(entry["tile"], cell, changed):
			entry["phase"] = "idle"
			entry["t"] = 0.0
			entry["propagated"] = false
			_sync_entry_fuel(entry, changed)


func _propagate_thresholds(changed: Dictionary) -> void:
	for entry in _oils:
		if bool(entry["propagated"]):
			continue
		if str(entry["phase"]) != "rising" and str(entry["phase"]) != "holding":
			continue
		if _entry_fuel(entry) < PROPAGATION_THRESHOLD - EPSILON:
			continue
		entry["propagated"] = true
		_propagate_from(entry, changed)


func _propagate_from(source_entry: Dictionary, changed: Dictionary) -> void:
	var sx: int = int(source_entry["x"])
	var sy: int = int(source_entry["y"])
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			if dx == 0 and dy == 0:
				continue
			var nx: int = sx + dx
			var ny: int = sy + dy
			var target = _oil_lookup.get(Vector2i(nx, ny), null)
			if target == null:
				continue
			if str(target["phase"]) != "idle":
				continue
			var target_tile = target["tile"]
			if float(target_tile.get_fuel()) > 0.0:
				continue
			if _tile_blocks_oil(target_tile, Vector2i(nx, ny), changed):
				continue
			_start_rising(target, changed)


func _start_rising(entry: Dictionary, _changed: Dictionary) -> void:
	entry["phase"] = "rising"
	entry["t"] = 0.0
	entry["propagated"] = false


# Heavy smoke blocks oil fire; heat touching it converts it into
# heavy_hotsmoke, which no longer blocks (and ignites its own oil).
func _tile_blocks_oil(tile, cell: Vector2i, changed: Dictionary) -> bool:
	if not tile.is_heavy_smoke() or tile.is_heavy_hotsmoke():
		return false
	if tile.is_heat():
		tile.set_heavy_hotsmoke(true)
		changed[cell] = true
		return false
	return true


# ======================= PLAYER FUELED =======================

func _process_player_fueled(delta: float, changed: Dictionary) -> void:
	var player = _current_player()
	if player == null or not player.has_method("has_effect"):
		return
	if not player.has_effect("fueled"):
		return
	if player.has_method("is_alive") and not player.is_alive():
		return

	var px: int = int(player.get_pos_x())
	var py: int = int(player.get_pos_y())
	var tile = _tile_at(px, py)

	# Heavy hotsmoke ignites a fueled player: fire damage + Burned and
	# the carried oil is consumed.
	if tile != null and tile.has_method("is_heavy_hotsmoke") and tile.is_heavy_hotsmoke():
		_consume_fueled(player)
		_fire_hit_player(player, true)
		return

	# Standing on any heat tile (including a lit oil, which is heat)
	# burns the carried oil: Burned is applied and Fueled is consumed.
	if tile != null and tile.has_method("is_heat") and tile.is_heat():
		_consume_fueled(player)
		if player.has_method("apply_burned"):
			player.apply_burned()
		return

	# Standing next to an oil at >= 60% makes the fueled player count as
	# a neighboring oil and catches fire (consumes fueled).
	for entry in _oils:
		var ex: int = int(entry["x"])
		var ey: int = int(entry["y"])
		if ex == px and ey == py:
			continue
		if absi(ex - px) > 1 or absi(ey - py) > 1:
			continue
		if _entry_fuel(entry) < PROPAGATION_THRESHOLD - EPSILON:
			continue
		_consume_fueled(player)
		if player.has_method("apply_burned"):
			player.apply_burned()
		return

	# Otherwise the 60s clock drains, 1.5x faster inside heavy_smoke.
	var left: float = float(player.get_effect_time("fueled"))
	var rate: float = 1.0
	if tile != null and tile.has_method("is_heavy_smoke") and tile.is_heavy_smoke():
		rate = 1.5
	left -= delta * rate
	if left <= 0.0:
		_consume_fueled(player)
	else:
		player.set_effect_time("fueled", left)


func _consume_fueled(player) -> void:
	if player.has_method("remove_effect"):
		player.remove_effect("fueled")


# Applies a fire hit to the player. `force_burn` is used by hot smoke
# (Burned + damage); lit-oil stepping uses the HP-damage rule in
# CharacterMovement.
func _fire_hit_player(player, force_burn: bool) -> void:
	var hp_damage: int = 1
	var char_ctrl = _current_char_ctrl()
	if char_ctrl != null and char_ctrl.has_method("hurt_character"):
		var dealt = char_ctrl.hurt_character(1, false, "none")
		hp_damage = int(dealt) if dealt != null else 0
	elif player.has_method("decrement_hp"):
		player.decrement_hp(1)
		if player.has_method("increment_damage_taken"):
			player.increment_damage_taken(1)
	if force_burn or hp_damage > 0:
		if player.has_method("is_alive") and player.is_alive() and player.has_method("apply_burned"):
			player.apply_burned()


# ======================= ENTRY HELPERS =======================

func _rebuild_oil_entries() -> void:
	_oils.clear()
	_oil_lookup.clear()
	if not ( _board is Array):
		return
	for x in range(_board.size()):
		if not (_board[x] is Array):
			continue
		for y in range(_board[x].size()):
			var tile = _board[x][y]
			if tile == null or not tile.has_method("is_oil") or not tile.is_oil():
				continue
			var entry: Dictionary = {
				"x": x,
				"y": y,
				"tile": tile,
				"phase": "idle",
				"t": 0.0,
				"propagated": false,
			}
			_oils.append(entry)
			_oil_lookup[Vector2i(x, y)] = entry


func _entry_fuel(entry: Dictionary) -> float:
	var phase: String = str(entry["phase"])
	var t: float = float(entry["t"])
	if phase == "idle":
		return 0.0
	if phase == "holding":
		return MAX_FUEL
	if phase == "falling":
		return MAX_FUEL * clampf(1.0 - t / FALL_DURATION, 0.0, 1.0)
	return _fuel_for_rising(t)


func _fuel_for_rising(t: float) -> float:
	var p: float = clampf(t / RISE_DURATION, 0.0, 1.0)
	if p <= 0.0:
		return 0.0
	if p >= 1.0:
		return MAX_FUEL
	var denom: float = exp(RISE_CURVE) - 1.0
	return MAX_FUEL * (exp(RISE_CURVE * p) - 1.0) / denom


func _time_for_rising_fuel(fuel: float) -> float:
	var clamped: float = clampf(fuel, 0.0, MAX_FUEL)
	if clamped <= 0.0:
		return 0.0
	if clamped >= MAX_FUEL:
		return RISE_DURATION
	var denom: float = exp(RISE_CURVE) - 1.0
	var value: float = 1.0 + (clamped / MAX_FUEL) * denom
	if value <= 1.0:
		return 0.0
	return clampf(log(value) / RISE_CURVE, 0.0, 1.0) * RISE_DURATION


func _sync_entry_fuel(entry: Dictionary, changed: Dictionary) -> void:
	_set_entry_fuel(entry, _entry_fuel(entry), changed)


func _set_entry_fuel(entry: Dictionary, value: float, changed: Dictionary) -> void:
	var tile = entry["tile"]
	var clamped: float = clampf(value, 0.0, MAX_FUEL)
	var before: float = float(tile.get_fuel())
	if absf(before - clamped) > EPSILON:
		tile.set_oil_fuel(clamped)
		changed[Vector2i(int(entry["x"]), int(entry["y"]))] = true


func _tile_at(x: int, y: int):
	var board: Array = _get_board()
	if board.is_empty() or x < 0 or x >= board.size():
		return null
	if not (board[x] is Array) or y < 0 or y >= board[x].size():
		return null
	return board[x][y]


# ======================= AUDIO / REFRESH =======================

func _has_burning_oil() -> bool:
	for entry in _oils:
		if str(entry["phase"]) != "idle" or float(entry["tile"].get_fuel()) > 0.0:
			return true
	return false


func _sync_audio() -> void:
	# AudioManager owns one shared loop for all burning oils: the count
	# of burning tiles never spawns or layers extra players.
	if _active and _has_burning_oil():
		AudioManager.update_oil_fire_loop(true)
		_audio_active = AudioManager.is_oil_fire_loop_active()
	else:
		_stop_audio()


func _stop_audio() -> void:
	AudioManager.stop_oil_fire_loop()
	_audio_active = false


func _request_cells_refresh(cells: Array) -> void:
	if _game_manager == null:
		return
	if _game_manager.has_method("mark_board_cells_dirty"):
		if not cells.is_empty():
			_game_manager.mark_board_cells_dirty(cells)
		return
	if _game_manager.has_method("request_refresh") and not cells.is_empty():
		_game_manager.request_refresh()


func _request_hud_refresh() -> void:
	if _game_manager == null:
		return
	if _game_manager.has_method("request_hud_refresh"):
		_game_manager.request_hud_refresh()
	elif _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()


# ======================= GM ACCESS =======================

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
