# ==============================================================
# ==================== CHARACTER MOVEMENT ======================
# ==============================================================
# Resolves a single step: board bounds (or continuity wrap),
# blocked tiles, height limits / fall damage, spikes, puddles,
# quicksand, pits and Mommy's smoke clearing. It only moves the character
# and applies the terrain consequences of that step.
#
# The movement is split into two phases (`prepare_next_step` and
# `resolve_step`) so the Game scene can play the visual segment first
# and apply hazards/terrain effects only when the sprite lands on the
# tile. `move_character()` runs both phases synchronously for logic
# callers and tests.
#
# Owned by CharacterController (the Node facade). Injected with
# the controller so the shared reactions (hurt / kill) and the
# scene tree (damage-flash timer) stay in one place.
#
# The order of the checks is web v1.0.2 parity: blocked tiles are
# rejected BEFORE any fall damage is applied.

extends RefCounted
class_name CharacterMovement

# CharacterController (facade that owns this helper).
var _host = null

# Tiles entered during the last top-level move (excluding the origin).
var last_move_path: Array = []

# Deferred movement session state. Commands are kept in a LIFO stack
# so automatic slide steps (puddles, ice puddles, frozen) execute in
# exactly the same order as the old recursive implementation.
var _session_active: bool = false
var _session_board: Array = []
var _session_origin_is_top: bool = false
var _session_origin_start: Vector2i = Vector2i.ZERO
var _session_actions: Array = []


func _init(host) -> void:
	_host = host


# Helper: checks if fall damage is enabled in the current save.
# Tutorial always has it on, regardless of the player setting.
func is_fall_damage_enabled() -> bool:
	if _host.game_manager != null and _host.game_manager.config.get("mode") == "tutorial":
		return true
	return _host.game_manager != null and _host.game_manager.is_fall_damage_enabled()


# Tiles entered during the last move (excluding the starting tile).
func get_last_move_path() -> Array:
	return last_move_path.duplicate()


# Move the character in a direction, handling obstacles and terrain.
# `puddle_depth` prevents infinite slides across puddles.
# `chained` marks automatic slide steps (puddle or frozen) so they don't
# start another autonomous slide. Records every visited tile so Game can
# animate puddle steps visibly.
func move_character(direction: String, board: Array, puddle_depth: int = 0, chained: bool = false) -> void:
	begin_move(direction, board, puddle_depth, chained)
	while true:
		var step: Dictionary = prepare_next_step()
		if step.is_empty():
			break
		resolve_step(step)
	finish_move()


# ======================= DEFERRED SESSION API =======================

# Starts a movement turn without applying any terrain effect yet.
# Game then alternates prepare/resolve around each visual segment.
func begin_move(direction: String, board: Array, puddle_depth: int = 0, chained: bool = false) -> void:
	var is_origin: bool = puddle_depth == 0 and not chained
	_session_active = true
	_session_board = board
	_session_origin_is_top = is_origin
	_session_origin_start = Vector2i(
		_host.character.get_pos_x(),
		_host.character.get_pos_y()
	)
	_session_actions.clear()
	if is_origin:
		last_move_path.clear()
	_session_actions.append({
		"kind": "move",
		"direction": direction,
		"depth": puddle_depth,
		"chained": chained,
		"origin": is_origin,
	})


# Returns the next physical step to animate, or {} when the movement
# (and every automatic slide) has ended. Purely plans the move; the
# only immediate effects are terminal fall failures that reject the
# step without moving the character (same as the old logic).
func prepare_next_step() -> Dictionary:
	while not _session_actions.is_empty():
		var action: Dictionary = _session_actions.pop_back()
		match str(action.get("kind", "move")):
			"ice_post":
				var character = _host.character
				if character.is_alive() \
					and Vector2i(character.get_pos_x(), character.get_pos_y()) != action["before"]:
					_queue_move(str(action["direction"]), int(action["next_depth"]), true)
				continue
			"frozen_post":
				if _host.character.is_alive():
					_host.character.add_effect("stucked", 0.0, 1)
				continue
			"move":
				var start_x: int = _host.character.get_pos_x()
				var start_y: int = _host.character.get_pos_y()
				if not bool(action.get("origin", false)):
					# The parent step already placed us on this tile.
					last_move_path.append(Vector2i(start_x, start_y))
				var planned: Dictionary = _plan_move_action(action)
				if planned.is_empty():
					continue
				return planned
	return {}


# Applies the physical move and terrain consequences of a prepared
# step. Called by Game when the animated segment reaches its tile.
func resolve_step(step: Dictionary) -> void:
	if step.is_empty():
		return
	var character = _host.character
	var board: Array = _session_board
	var action: Dictionary = step["action"]
	var direction: String = str(action["direction"])
	var puddle_depth: int = int(action["depth"])
	var chained: bool = bool(action["chained"])
	var new_x: int = int(step["to"].x)
	var new_y: int = int(step["to"].y)
	var old_x: int = int(step["from"].x)
	var old_y: int = int(step["from"].y)
	var old_tile = board[old_x][old_y]
	var obst: String = str(step["obst"])
	var pipe: bool = bool(step["pipe"])

	# ===== FALL APPLICATION =====
	var fall: Dictionary = step.get("fall", {})
	if not fall.is_empty():
		if not _resolve_fall(fall):
			return

	# ===== SPIKE CHECK =====
	if obst == "spikes":
		if _host.game_manager != null and _host.game_manager.spike_controller != null:
			var spike_state: String = _host.game_manager.spike_controller.get_state_at(new_x, new_y)
			var has_stealth: bool = character.has_keychain("stealth")
			if spike_state == "on" and not has_stealth:
				character.set_pos_x(new_x)
				character.set_pos_y(new_y)
				# Spikes use obstacle penetration ("none" for desert
				# spikes): AP/SP absorb first; only direct HP damage
				# can trigger bleeding.
				var spike_definition: Dictionary = BoardController.get_obstacle_definition(obst)
				var penetration: String = str(spike_definition.get("penetration", "none"))
				var hp_damage: int = _host.hurt_character(1, false, penetration)
				if hp_damage > 0:
					_host.apply_contact_effect(spike_definition, hp_damage)
				_queue_frozen_slide(direction, puddle_depth, chained)
				return
		# OFF, PREPARED, or STEALTH → movement normal
		character.set_pos_x(new_x)
		character.set_pos_y(new_y)
		_queue_frozen_slide(direction, puddle_depth, chained)
		return

	match obst:
		"natural":
			if character.get_ability_id() == 4:
				character.set_pos_x(new_x)
				character.set_pos_y(new_y)
			return
		"fireplace":
			# Stepping directly on a lit fireplace puts it out, clears
			# its heat cross and deals 1 damage.
			character.set_pos_x(new_x)
			character.set_pos_y(new_y)
			_extinguish_fireplace(board, new_x, new_y)
			_host.hurt_character(1, false, "none")
			_queue_frozen_slide(direction, puddle_depth, chained)
			return
		"puddle", "ice_puddle":
			# Puddle slides one extra tile; Ice Puddle applies two
			# consecutive slide effects. Consecutive puddles keep
			# sliding until the player leaves them.
			character.set_pos_x(new_x)
			character.set_pos_y(new_y)
			if character.get_ability_id() != 4:
				if puddle_depth < 5:
					if obst == "ice_puddle":
						_session_actions.append({
							"kind": "ice_post",
							"before": Vector2i(new_x, new_y),
							"direction": direction,
							"next_depth": puddle_depth + 1,
						})
					_queue_move(direction, puddle_depth + 1, true)
				else:
					character.set_hp(0)
					_host.kill_character()
			return
		"pit":
			character.set_pos_x(new_x)
			character.set_pos_y(new_y)
			if character.get_ability_id() != 4:
				# Check for Salvation keychain
				if character.has_keychain("salvation") and character.is_keychain_active("salvation"):
					if character.get_keychain_uses("salvation") > 0:
						character.use_keychain("salvation")
					elif not _host.pay_pact_fuel():
						# The payment was lethal (or there is no Pact):
						# the pit still kills, but do not kill twice.
						if character.is_alive():
							character.set_hp(0)
							_host.kill_character()
						return

					if _host.game_manager != null:
						AudioManager.play_rescue_sfx()
				else:
					character.set_hp(0)
					_host.kill_character()
			return
		"safepit":
			character.set_pos_x(new_x)
			character.set_pos_y(new_y)
			if _host.board_controller != null and _host.board_controller.game_manager != null:
				_host.board_controller.game_manager.on_tutorial_pit_fall()
			return

	if pipe:
		if character.get_ability_id() == 4:
			character.set_pos_x(new_x)
			character.set_pos_y(new_y)
		return

	# Normal movement (no obstacle)
	character.set_pos_x(new_x)
	character.set_pos_y(new_y)

	# ===== QUICKSAND: apply stucked turns =====
	if obst == "quicksand":
		var quicksand_definition: Dictionary = BoardController.get_obstacle_definition("quicksand")
		var stuck_turns: int = int(quicksand_definition.get("effect_turns", 1))
		character.add_effect("stucked", 0.0, stuck_turns)

	# ===== MOMMY SMOKE CLEARING ABILITY (Ability 3) =====
	if character.get_ability_id() == 3:
		# Restore smoke on previous tile if it was cleared by Mommy
		if old_tile.was_smoke_cleared():
			old_tile.set_smoke(true)
			old_tile.set_smoke_cleared(false)

		# Clear smoke on new tile
		var new_tile = board[new_x][new_y]
		if new_tile.is_smoke():
			new_tile.set_smoke(false)
			new_tile.set_smoke_cleared(true)

	# Frozen at 100%: every step slides one extra tile like a puddle.
	if obst != "quicksand":
		_queue_frozen_slide(direction, puddle_depth, chained)


# Completes the movement turn, recording the final destination exactly
# like the old recursive tail did.
func finish_move() -> void:
	if not _session_active:
		return
	var end_x: int = _host.character.get_pos_x()
	var end_y: int = _host.character.get_pos_y()
	var end_pos := Vector2i(end_x, end_y)
	if _session_origin_is_top and end_pos != _session_origin_start:
		if last_move_path.is_empty() or last_move_path[last_move_path.size() - 1] != end_pos:
			last_move_path.append(end_pos)
	_session_active = false
	_session_actions.clear()
	_session_board = []


# ======================= STEP PLANNING =======================

func _plan_move_action(action: Dictionary) -> Dictionary:
	var character = _host.character
	var board: Array = _session_board
	var boardsize: int = board.size()
	var direction: String = str(action["direction"])
	var new_x: int = character.get_pos_x()
	var new_y: int = character.get_pos_y()

	var old_x: int = character.get_pos_x()
	var old_y: int = character.get_pos_y()

	# Calculate new position based on direction
	match direction:
		"Up":    new_y -= 1
		"Down":  new_y += 1
		"Left":  new_x -= 1
		"Right": new_x += 1

	var has_continuity: bool = character.has_keychain("continuity")
	if has_continuity:
		# Wrap around edges
		if new_x < 0: new_x = boardsize - 1
		elif new_x >= boardsize: new_x = 0
		if new_y < 0: new_y = boardsize - 1
		elif new_y >= boardsize: new_y = 0
	else:
		# Boundary check
		if new_x < 0 or new_x >= boardsize or new_y < 0 or new_y >= boardsize:
			return {}

	var current_tile = board[old_x][old_y]
	var target_tile = board[new_x][new_y]

	# ===== TARGET TILE BLOCK CHECK =====
	# A tile that can't be entered must reject the move BEFORE any fall
	# damage is applied.
	var obst_early: String = target_tile.get_obstacletype()
	if obst_early == "natural" and character.get_ability_id() != 4:
		return {}
	if target_tile.get_hazardtype() == "pipe" and character.get_ability_id() != 4:
		return {}

	# ===== HEIGHT DIFFERENCE CHECK =====
	var height_diff: int = target_tile.get_tileheight() - current_tile.get_tileheight()
	var fall: Dictionary = {}

	# Ability 4 (Scout) ignores all height restrictions
	if character.get_ability_id() != 4:
		var has_ascent: bool = character.has_keychain("ascent")
		var max_climb: int = 2 if has_ascent else 1

		# Can't climb up more than max_climb levels
		if height_diff > max_climb:
			return {}

		# Can fall down 2 or more levels
		if height_diff < -1:
			var fall_distance: int = absi(height_diff)
			var has_descent: bool = character.has_keychain("descent")
			var has_stealth: bool = character.has_keychain("stealth")

			if has_ascent and fall_distance < 3:
				pass
			elif has_descent:
				if character.get_keychain_uses("descent") > 0:
					fall = {"mode": "descent_use"}
				elif not character.has_keychain("pact"):
					return {}
				else:
					fall = {"mode": "descent_pact"}
			else:
				if not is_fall_damage_enabled():
					return {}
				var fall_damage: int = fall_distance - 1
				if has_stealth:
					fall_damage = maxi(0, fall_damage - 1)
				if fall_damage > 0:
					var sp_absorbed: int = mini(character.get_sp(), fall_damage)
					var hp_damage: int = fall_damage - sp_absorbed
					if hp_damage >= character.get_hp():
						# Fatal falls never move the character: resolve
						# the hit immediately, like the old step did.
						_apply_fall_damage(fall_distance)
						return {}
					fall = {"mode": "damage", "distance": fall_distance}

	return {
		"action": action,
		"from": Vector2i(old_x, old_y),
		"to": Vector2i(new_x, new_y),
		"obst": target_tile.get_obstacletype(),
		"pipe": target_tile.get_hazardtype() == "pipe",
		"fall": fall,
	}


func _resolve_fall(fall: Dictionary) -> bool:
	var character = _host.character
	match str(fall.get("mode", "")):
		"descent_use":
			if not character.use_keychain("descent"):
				return false
		"descent_pact":
			if not _host.pay_pact_fuel():
				return false
		"damage":
			_apply_fall_damage(int(fall.get("distance", 0)))
			if not character.is_alive():
				return false
	return true


# Exact fall damage block from the old `_move_step` (kept in one place
# so a fatal fall planned before animation applies the same effects).
func _apply_fall_damage(fall_distance: int) -> void:
	var character = _host.character
	var has_stealth: bool = character.has_keychain("stealth")
	var fall_damage: int = fall_distance - 1
	if has_stealth:
		fall_damage = maxi(0, fall_damage - 1)
	if fall_damage <= 0:
		return

	# Hard falls are HP damage, so SP absorbs its part.
	var sp_absorbed: int = 0
	if character.get_sp() > 0:
		sp_absorbed = mini(character.get_sp(), fall_damage)
		character.decrement_sp(sp_absorbed)
	var hp_damage: int = fall_damage - sp_absorbed
	if hp_damage > 0:
		character.decrement_hp(hp_damage)
		character.increment_damage_taken(hp_damage)
		# Direct HP damage breaks the keychains Pact
		# keeps at 0; SP absorption does not.
		_host.break_pact_keychains()

	# Play the hit feedback (metal spark when SP took it).
	if _host.game_manager != null:
		var fx = _host.game_manager.get_damage_effects()
		if hp_damage > 0:
			AudioManager.play_hurt_sfx()
			if fx != null:
				fx.play_damage()
		elif sp_absorbed > 0:
			AudioManager.play_hurt_metal_sfx()
			if fx != null:
				fx.play_ap_damage()

	# Trigger visual damage flash only on real HP loss.
	if hp_damage > 0:
		character.set_damage_flash(true)
		_host.get_tree().create_timer(0.15).timeout.connect(func():
			if character != null:
				character.set_damage_flash(false)
		)
	character.increment_damage_taken(1)

	if character.get_hp() <= 0:
		_host.kill_character()


# ======================= QUEUE HELPERS =======================

func _queue_move(direction: String, puddle_depth: int, chained: bool) -> void:
	_session_actions.append({
		"kind": "move",
		"direction": direction,
		"depth": puddle_depth,
		"chained": chained,
		"origin": false,
	})


# Frozen (100%) applies the puddle effect to every step: one automatic
# extra step in the same direction. Terrain on that extra tile resolves
# normally (puddles chain, hazards are checked on the final tile).
func _queue_frozen_slide(direction: String, puddle_depth: int, chained: bool) -> void:
	if chained:
		return
	var character = _host.character
	if character == null or not character.is_alive():
		return
	if character.get_ability_id() == 4:
		return
	if not character.has_method("is_frozen") or not character.is_frozen():
		return
	_session_actions.append({"kind": "frozen_post"})
	# Finishing a frozen puddle-like step leaves the player stuck for
	# one turn.
	_queue_move(direction, puddle_depth, true)


# A lit fireplace is extinguished when stepped on: its obstacle art
# switches to fireplace_off and every tile of its heat cross loses heat
# unless another lit fireplace still covers it.
func _extinguish_fireplace(board: Array, x: int, y: int) -> void:
	var size: int = board.size()
	if x < 0 or x >= size or y < 0 or y >= size:
		return
	board[x][y].set_obstacletype("fireplace_off")
	var offsets: Array = BoardController.FIREPLACE_HEAT_OFFSETS
	for off in offsets:
		var nx: int = x + off.x
		var ny: int = y + off.y
		if nx < 0 or nx >= size or ny < 0 or ny >= size:
			continue
		board[nx][ny].set_heat(_has_lit_fireplace_near(board, nx, ny, offsets))


func _has_lit_fireplace_near(board: Array, x: int, y: int, offsets: Array) -> bool:
	var size: int = board.size()
	for off in offsets:
		var nx: int = x + off.x
		var ny: int = y + off.y
		if nx < 0 or nx >= size or ny < 0 or ny >= size:
			continue
		if board[nx][ny].get_obstacletype() == "fireplace":
			return true
	return false
