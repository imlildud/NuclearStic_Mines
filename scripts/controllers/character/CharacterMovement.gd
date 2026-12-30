# ==============================================================
# ==================== CHARACTER MOVEMENT ======================
# ==============================================================
# Resolves a single step: board bounds (or continuity wrap),
# blocked tiles, height limits / fall damage, spikes, puddles,
# quicksand, pits and Mommy's smoke clearing. It only moves the character
# and applies the terrain consequences of that step.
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
# `puddle_depth` prevents infinite recursion when sliding across puddles.
# `chained` marks automatic slide steps (puddle or frozen) so they don't
# start another autonomous slide. Records every visited tile so Game can
# animate puddle steps visibly.
func move_character(direction: String, board: Array, puddle_depth: int = 0, chained: bool = false) -> void:
	var is_origin: bool = puddle_depth == 0 and not chained
	if is_origin:
		last_move_path.clear()
	var start_x: int = _host.character.get_pos_x()
	var start_y: int = _host.character.get_pos_y()
	if not is_origin:
		# The parent step already placed us on this tile.
		last_move_path.append(Vector2i(start_x, start_y))

	_move_step(direction, board, puddle_depth, chained)

	var end_x: int = _host.character.get_pos_x()
	var end_y: int = _host.character.get_pos_y()
	var end_pos := Vector2i(end_x, end_y)
	if is_origin and end_pos != Vector2i(start_x, start_y):
		if last_move_path.is_empty() or last_move_path[last_move_path.size() - 1] != end_pos:
			last_move_path.append(end_pos)


func _move_step(direction: String, board: Array, puddle_depth: int, chained: bool) -> void:
	var character = _host.character
	var boardsize: int = board.size()
	var new_x: int = character.get_pos_x()
	var new_y: int = character.get_pos_y()

	var old_x: int = character.get_pos_x()
	var old_y: int = character.get_pos_y()
	var old_tile = board[old_x][old_y]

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
			return

	var current_tile = board[character.get_pos_x()][character.get_pos_y()]
	var target_tile = board[new_x][new_y]

	# ===== TARGET TILE BLOCK CHECK =====
	# A tile that can't be entered must reject the move BEFORE any fall
	# damage is applied.
	var obst_early: String = target_tile.get_obstacletype()
	if obst_early == "chimney":
		# Chimneys cannot be climbed or entered by anyone, Scout included.
		return
	if obst_early == "natural" and character.get_ability_id() != 4:
		return
	if target_tile.get_hazardtype() in ["pipe", "geyser", "heavy_pipe"] and character.get_ability_id() != 4:
		return

	# ===== HEIGHT DIFFERENCE CHECK =====
	var height_diff: int = target_tile.get_tileheight() - current_tile.get_tileheight()

	# Ability 4 (Scout) ignores all height restrictions
	if character.get_ability_id() != 4:
		var has_ascent: bool = character.has_keychain("ascent")
		var max_climb: int = 2 if has_ascent else 1

		# Can't climb up more than max_climb levels
		if height_diff > max_climb:
			return

		# Can fall down 2 or more levels
		if height_diff < -1:
			var fall_distance: int = absi(height_diff)
			var has_descent: bool = character.has_keychain("descent")
			var has_stealth: bool = character.has_keychain("stealth")

			if has_ascent and fall_distance < 3:
				pass
			elif has_descent:
				if character.get_keychain_uses("descent") > 0:
					if not character.use_keychain("descent"):
						return
				elif not _host.pay_pact_fuel():
					return
			else:
				var fall_damage_enabled: bool = is_fall_damage_enabled()

				if fall_damage_enabled:
					var fall_damage: int = fall_distance - 1
					if has_stealth:
						fall_damage = maxi(0, fall_damage - 1)
					if fall_damage > 0:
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
							return
				else:
					return

	# ===== OBSTACLE HANDLING =====
	var obst: String = target_tile.get_obstacletype()
	var pipe: bool = target_tile.get_hazardtype() in ["pipe", "geyser", "heavy_pipe"]

	# ===== SPIKE CHECK =====
	if obst == "spikes" or obst == "ice_spikes" or obst == "scrap_spikes":
		if _host.game_manager != null and _host.game_manager.spike_controller != null:
			var spike_state: String = _host.game_manager.spike_controller.get_state_at(new_x, new_y)
			var has_stealth: bool = character.has_keychain("stealth")
			if spike_state == "on" and not has_stealth:
				character.set_pos_x(new_x)
				character.set_pos_y(new_y)
				# Spikes use the obstacle penetration from the table.
				# Desert spikes ("none") let AP/SP absorb the hit and
				# can bleed on direct HP damage; snow ice spikes always
				# add +50% frozen; scrap spikes pierce SP (AP stops them)
				# and always poison on direct HP damage.
				var spike_definition: Dictionary = BoardController.get_obstacle_definition(obst)
				var penetration: String = str(spike_definition.get("penetration", "none"))
				var hp_damage: int = _host.hurt_character(1, false, penetration)
				if obst == "ice_spikes":
					_host.apply_frozen_contact(spike_definition)
				elif hp_damage > 0:
					_host.apply_contact_effect(spike_definition, hp_damage)
				_try_frozen_slide(direction, board, puddle_depth, chained)
				return
		# OFF, PREPARED, or STEALTH → movement normal
		character.set_pos_x(new_x)
		character.set_pos_y(new_y)
		_try_frozen_slide(direction, board, puddle_depth, chained)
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
			if _has_fueled(character) and target_tile.is_heat():
				_ignite_fueled_on_heat(character)
			_extinguish_fireplace(board, new_x, new_y)
			_host.hurt_character(1, false, "none")
			_try_frozen_slide(direction, board, puddle_depth, chained)
			return
		"puddle", "ice_puddle":
			# Puddle slides one extra tile; Ice Puddle applies two
			# consecutive slide effects. Consecutive puddles keep
			# sliding until the player leaves them.
			character.set_pos_x(new_x)
			character.set_pos_y(new_y)
			# Touching a normal puddle ends burned and washes off oil.
			if character.has_method("remove_effect"):
				character.remove_effect("burned")
				character.remove_effect("fueled")
			if character.get_ability_id() != 4:
				if puddle_depth < 5:
					var before_x: int = character.get_pos_x()
					var before_y: int = character.get_pos_y()
					move_character(direction, board, puddle_depth + 1, true)
					if obst == "ice_puddle" and character.is_alive() \
						and (character.get_pos_x() != before_x or character.get_pos_y() != before_y):
						move_character(direction, board, puddle_depth + 1, true)
				else:
					character.set_hp(0)
					_host.kill_character()
			return
		"oil":
			# Oil is a puddle too: it slides one extra tile, soaks the
			# player with Fueled for 60s, lights up if the player is
			# Burned, and fire damages a player stepping on lit oil.
			character.set_pos_x(new_x)
			character.set_pos_y(new_y)
			var oil_had_fueled: bool = _has_fueled(character)
			var oil_was_burned: bool = character.has_method("has_effect") \
				and character.has_effect("burned")
			if oil_was_burned:
				var oil_ctrl = _host.game_manager.get_oil_controller() \
					if _host.game_manager != null and _host.game_manager.has_method("get_oil_controller") else null
				if oil_ctrl != null and oil_ctrl.has_method("ignite_at"):
					oil_ctrl.ignite_at(new_x, new_y)
			if target_tile.is_oil_lit():
				var hp_loss: int = _host.hurt_character(1, false, "none")
				if hp_loss > 0 and character.is_alive() and character.has_method("apply_burned"):
					character.apply_burned()
			if character.has_method("apply_fueled"):
				character.apply_fueled()
			if oil_had_fueled and target_tile.is_heat():
				_ignite_fueled_on_heat(character)
			if character.get_ability_id() != 4:
				if puddle_depth < 5:
					move_character(direction, board, puddle_depth + 1, true)
				else:
					character.set_hp(0)
					_host.kill_character()
			return
		"fragile_ice", "fragile_ice_broken":
			# First step cracks the ice; the next step opens a real pit
			# and resolves the same fall/salvation rules as a pit tile.
			character.set_pos_x(new_x)
			character.set_pos_y(new_y)
			AudioManager.play_breaking_ice_sfx()
			if obst == "fragile_ice":
				var strength: int = target_tile.get_fragile_ice_strength()
				# Stealth makes the character step lightly: the first
				# stealth step adds +2 durability, so fragile ice breaks
				# in 3 steps (4 when reinforced by nitrogen). The bonus
				# is applied once and follows the tile until it breaks.
				if character.has_keychain("stealth") \
					and not target_tile.has_fragile_ice_stealth_bonus():
					strength += 2
					target_tile.set_fragile_ice_stealth_bonus(true)
				if strength > 1:
					target_tile.set_fragile_ice_strength(strength - 1)
				else:
					target_tile.set_obstacletype("fragile_ice_broken")
				_try_frozen_slide(direction, board, puddle_depth, chained)
				return
			target_tile.set_obstacletype("pit")
			_resolve_pit(character)
			return
		"pit":
			character.set_pos_x(new_x)
			character.set_pos_y(new_y)
			_resolve_pit(character)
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
			old_tile.restore_cleared_smoke()

		# Clear smoke on new tile (normal pipe smoke or geyser smoke)
		var new_tile = board[new_x][new_y]
		if new_tile.is_smoke():
			new_tile.clear_smoke_for_mommy()

	# Frozen at 100%: every step slides one extra tile like a puddle.
	if obst != "quicksand":
		_try_frozen_slide(direction, board, puddle_depth, chained)


# Resolves a pit fall after the character has been placed on the tile.
# Scout ignores it; Salvation (or Pact fuel) can save the fall.
func _resolve_pit(character) -> void:
	if character.get_ability_id() == 4:
		return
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


# A lit fireplace is extinguished when stepped on: its obstacle art
# switches to fireplace_off and every tile of its heat cross loses heat
# unless another lit fireplace still covers it.
func _extinguish_fireplace(board: Array, x: int, y: int) -> void:
	BaseBoardController.extinguish_fireplace(board, x, y)


func _has_fueled(character) -> bool:
	return character != null and character.has_method("has_effect") \
		and character.has_effect("fueled")


# Carried oil (Fueled) catches fire on contact with heat: Burned is
# applied and Fueled is consumed.
func _ignite_fueled_on_heat(character) -> void:
	if character.has_method("remove_effect"):
		character.remove_effect("fueled")
	if character.has_method("apply_burned"):
		character.apply_burned()


# Frozen (100%) applies the puddle effect to every step: one automatic
# extra step in the same direction. Terrain on that extra tile resolves
# normally (puddles chain, hazards are checked on the final tile).
func _try_frozen_slide(direction: String, board: Array, puddle_depth: int, chained: bool) -> void:
	if chained:
		return
	var character = _host.character
	if character == null or not character.is_alive():
		return
	if character.get_ability_id() == 4:
		return
	if not character.has_method("is_frozen") or not character.is_frozen():
		return
	move_character(direction, board, puddle_depth, true)
	# Finishing a frozen puddle-like step leaves the player stuck for
	# one turn.
	if character.is_alive():
		character.add_effect("stucked", 0.0, 1)
