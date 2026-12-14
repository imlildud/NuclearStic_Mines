# ==============================================================
# ================== CHARACTER TILE EFFECTS ====================
# ==============================================================
# Applies the hazard a tile triggers when the player steps on it:
# mines, cactus / deadbush / damage-ratio tiles and criticker
# nests. Detection tiles are a placeholder (web v1.0.2 parity,
# the branch does nothing).
#
# Owned by CharacterController (the Node facade). Returns whether
# the turn continues to pal rescue / delivery: a hazard that
# consumes the step (mine, damage tile, a freshly triggered nest)
# stops the rest of `verify_tile`, exactly like the original
# returns did.
extends RefCounted
class_name CharacterTileEffects

# CharacterController (facade that owns this helper).
var _host = null


func _init(host) -> void:
	_host = host


# Apply the hazards of the tile the character is standing on.
# Returns false when the hazard consumed the turn, true when the
# caller should continue with pal rescue / delivery.
func apply_hazards(board: Array) -> bool:
	var character = _host.character
	var game_manager = _host.game_manager
	var tile = board[character.get_pos_x()][character.get_pos_y()]
	var ability: int = character.get_ability_id()

	var hazard_type: String = tile.get_hazardtype()
	var is_marked: bool = tile.is_marked()
	var has_damage_ratio: bool = tile.get_damageratio()
	var has_detection_ratio: bool = tile.get_detectionratio()

	# ----- LETHAL HAZARDS (Mine) -----
	if hazard_type == "mine":
		# Ability 1 (Chef) survives if mine is marked
		if ability == 1 and is_marked:
			return false

		# Check if character has armor points
		if character.get_ap() > 0:
			character.decrement_ap(1)

			if game_manager != null:
				AudioManager.play_hurt_metal_sfx()
				AudioManager.play_death_sfx()
				AudioManager.duck_after_explosion()
				# Mine explosion survived with AP: gray flash on the
				# character + red sparks, screen goes blurry and recovers
				# little by little (web triggerMineFlash).
				var fx = game_manager.get_damage_effects()
				if fx != null:
					fx.play_mine_ap()
			return false

		# SP shield: a mine strips every soft point and leaves 1 HP.
		# Already at 1 HP -> it kills, even with SP left.
		if character.get_sp() > 0 and character.get_hp() > 1:
			character.set_sp(0)
			character.set_hp(1)

			if game_manager != null:
				AudioManager.play_hurt_metal_sfx()
				AudioManager.play_death_sfx()
				AudioManager.duck_after_explosion()
				# Same blackout + gradual recovery as the AP survive.
				var fx = game_manager.get_damage_effects()
				if fx != null:
					fx.play_mine_ap()
			return false

		# No armor - die
		character.set_hp(0)
		_host.kill_character()
		return false

	# ----- DAMAGE HAZARDS (Cactus, Deadbush, Radioactive radius) -----
	if hazard_type == "cactus" or hazard_type == "deadbush" or has_damage_ratio:
		# Chef survives if marked
		if ability == 1 and is_marked:
			return false

		var has_protection: bool = character.has_keychain("protection")
		var has_judgment: bool = character.has_keychain("judgment")
		if has_protection and is_marked:
			return false

		# Check if character has armor points
		if character.get_ap() > 0:
			character.decrement_ap(1)

			if game_manager != null:
				AudioManager.play_hurt_metal_sfx()
				# Armor absorbs the hit: gray flash + red metal sparks.
				var fx = game_manager.get_damage_effects()
				if fx != null:
					fx.play_ap_damage()
			return false

		# Criticker damage (ignores the soft shield)
		if character.is_criticized() and not has_judgment:
			character.set_criticized(false)
			_host.hurt_character(1, true)

			if game_manager != null and game_manager.criticker != null:
				game_manager.criticker.abandon()

		# Normal damage (SP absorbs it through hurt_character)
		_host.hurt_character()
		return false

	# ===== CRITICKER NEST HANDLING =====
	if hazard_type == "nest":
		var has_stealth: bool = character.has_keychain("stealth")

		if not character.is_criticized() and not has_stealth:
			character.set_criticized(true)

			var goal: int = randi_range(1, 5)
			character.set_criticker_goal(goal)
			character.set_criticker_progress(0)

			tile.set_hazardtype("nest_open")

			if game_manager != null and game_manager.criticker != null:
				game_manager.criticker.activate(goal)
			return false
		else:
			tile.set_hazardtype("nest_open")
			if not has_stealth:
				# Criticker hit ignores the soft shield.
				_host.hurt_character(1, true)

	# ----- DETECTION HAZARDS (SpiderMine, Bandit, Sandsnake) -----
	# Placeholder: the web version has the same no-op branch.
	if has_detection_ratio:
		if ability == 2 and randi_range(0, 3) == 0:
			# Mosquito ability has chance to avoid detection
			pass
		elif ability != 2:
			# Normal detection behavior
			pass

	return true
