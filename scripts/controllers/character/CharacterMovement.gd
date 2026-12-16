# ==============================================================
# ==================== CHARACTER MOVEMENT ======================
# ==============================================================
# Resolves a single step: board bounds (or continuity wrap),
# blocked tiles, height limits / fall damage, spikes, rivers,
# pits and Mommy's smoke clearing. It only moves the character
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


func _init(host) -> void:
	_host = host


# Helper: checks if fall damage is enabled in the current save.
# Tutorial always has it on, regardless of the player setting.
func is_fall_damage_enabled() -> bool:
	if _host.game_manager != null and _host.game_manager.config.get("mode") == "tutorial":
		return true
	return _host.game_manager != null and _host.game_manager.is_fall_damage_enabled()


# Move the character in a direction, handling obstacles and terrain.
# `river_depth` prevents infinite recursion when crossing rivers.
func move_character(direction: String, board: Array, river_depth: int = 0) -> void:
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
	if obst_early == "natural" and character.get_ability_id() != 4:
		return
	if target_tile.get_hazardtype() == "pipe" and character.get_ability_id() != 4:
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
	var pipe: bool = target_tile.get_hazardtype() == "pipe"

	# ===== SPIKE CHECK =====
	if obst == "spikes":
		if _host.game_manager != null and _host.game_manager.spike_controller != null:
			var spike_state: String = _host.game_manager.spike_controller.get_state_at(new_x, new_y)
			var has_stealth: bool = character.has_keychain("stealth")
			if spike_state == "on" and not has_stealth:
				character.set_pos_x(new_x)
				character.set_pos_y(new_y)
				# Spikes ignore the soft shield.
				_host.hurt_character(1, true)
				return
		# OFF, PREPARED, or STEALTH → movement normal
		character.set_pos_x(new_x)
		character.set_pos_y(new_y)
		return

	match obst:
		"natural":
			if character.get_ability_id() == 4:
				character.set_pos_x(new_x)
				character.set_pos_y(new_y)
			return
		"river":
			character.set_pos_x(new_x)
			character.set_pos_y(new_y)
			if character.get_ability_id() != 4:
				if river_depth < 5:
					move_character(direction, board, river_depth + 1)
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
