# ==============================================================
# ================== CHARACTER TILE EFFECTS ====================
# ==============================================================
# Applies the hazard a tile triggers when the player steps on it:
# mines, cactus / deadbush / damage-ratio (barrel toxic) tiles and
# criticker nests. Detection tiles are a placeholder (web v1.0.2 parity,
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

	# ===== NORMAL PUDDLE CLEANSES FUELED =====
	if tile.get_obstacletype() == "puddle" or tile.get_obstacletype() == "ice_puddle":
		if character.has_method("has_effect") and character.has_effect("fueled"):
			character.remove_effect("fueled")

	# ===== FUELED IGNITES ON HEAT =====
	# Stepping on a heat tile (heat overlay or lit oil) burns the oil
	# carried by Fueled: Burned is applied and Fueled is consumed.
	if character.has_method("has_effect") and character.has_effect("fueled") \
		and tile.has_method("is_heat") and tile.is_heat():
		if character.has_method("remove_effect"):
			character.remove_effect("fueled")
		if character.has_method("apply_burned"):
			character.apply_burned()

	# ----- BLAMER ENTRY HOOK (poison / hotsmoke / clot pickup) -----
	# Runs before tile hazards so poison and hotsmoke end the accusation
	# first, and a clot is collected when landing on its tile. Damage
	# reaction then fires from hurt_character() -> on_player_damage().
	var blamer = _get_blamer(game_manager)
	var was_blamed_before_entry: bool = character.is_blamed() if character.has_method("is_blamed") else character.has_effect("blame")
	if blamer != null and blamer.has_method("on_player_tile_entered"):
		blamer.on_player_tile_entered(character.get_pos_x(), character.get_pos_y())

	# ----- SMOKER ENTRY HOOK (hot smoke scare) -----
	var smoker = _get_smoker(game_manager)
	var was_smokered_before_entry: bool = character.is_smoker() if character.has_method("is_smoker") else character.has_effect("smoker")
	if smoker != null and smoker.has_method("on_player_tile_entered"):
		smoker.on_player_tile_entered(character.get_pos_x(), character.get_pos_y())

	# ----- LETHAL HAZARDS (Mine) -----
	# Chef survives a marked mine; Power's timeout reuses the same
	# crash without a tile, so the rule lives on the controller.
	# A mine is destroyed only when it actually explodes (AP/SP absorb
	# or death). A harmless marked mine stays on the board.
	if hazard_type == "mine":
		if _host.trigger_mine_effect(is_marked):
			_destroy_mine(board, tile)
		return false

	# ----- DAMAGE HAZARDS (Cactus, Armoredtus, Stalagmite, Barrel / toxic radius) -----
	if hazard_type == "cactus" or hazard_type == "armoredtus" or hazard_type == "deadbush" \
		or hazard_type == "stalagmite" or hazard_type == "barrel" \
		or hazard_type == "nitrogen_barrel" or has_damage_ratio:
		var is_stalagmite: bool = hazard_type == "stalagmite"
		var is_nitrogen_ratio: bool = has_damage_ratio and hazard_type == "none" \
			and tile.get_damageratio_kind() == "nitrogen"
		var is_frozen_contact: bool = is_stalagmite \
			or hazard_type == "nitrogen_barrel" or is_nitrogen_ratio
		# Chef survives if marked
		if ability == 1 and is_marked:
			return false

		var has_protection: bool = character.has_keychain("protection")
		var has_judgment: bool = character.has_keychain("judgment")
		if has_protection and is_marked:
			return false

		var definition: Dictionary = BoardController.get_hazard_definition(hazard_type)
		if definition.is_empty() and has_damage_ratio:
			definition = BoardController.get_hazard_definition(
				"nitrogen_barrel" if is_nitrogen_ratio else "barrel"
			)
		# Armoredtus uses "sp": AP absorbs the hit, SP does not.
		var penetration: String = str(definition.get("penetration", "none"))

		# Check if character has armor points
		if character.get_ap() > 0:
			_host.hurt_character(1, false, penetration)
			if is_frozen_contact:
				_host.apply_frozen_contact(definition)
			return false

		# Blamer defers the blood count from every damage source in this
		# tile hit until the contact roll resolves, so poison applied by
		# the same hit wins and she dies without success.
		var blamer_contact = _get_blamer(game_manager)
		var defer_blamer: bool = blamer_contact != null and blamer_contact.has_method("begin_contact_effect")
		if defer_blamer:
			blamer_contact.begin_contact_effect()

		# Criticker damage (ignores the soft shield)
		if character.is_criticized() and not has_judgment:
			character.set_criticized(false)
			_host.hurt_character(1, true)

			if game_manager != null and game_manager.criticker != null:
				game_manager.criticker.abandon()

		# Normal damage (SP absorbs it through hurt_character unless the
		# definition penetrates it). Only direct HP damage rolls
		# chance-based contact effects.
		var hp_damage: int = _host.hurt_character(1, false, penetration)
		if is_frozen_contact:
			_host.apply_frozen_contact(definition)
		else:
			_host.apply_contact_effect(definition, hp_damage)
		if defer_blamer and blamer_contact.has_method("end_contact_effect"):
			blamer_contact.end_contact_effect()
		return false

	# ===== CRITICKER NEST HANDLING =====
	if hazard_type == "nest":
		var has_stealth: bool = character.has_keychain("stealth")

		# Stealth sneaks past the nest without opening or waking it.
		if not has_stealth:
			if not character.is_criticized():
				character.set_criticized(true)

				var goal: int = randi_range(1, 5)
				character.set_criticker_goal(goal)
				character.set_criticker_progress(0)

				_open_nest(tile)

				if game_manager != null and game_manager.criticker != null:
					game_manager.criticker.activate(goal)
				return false
			else:
				_open_nest(tile)
				# Criticker hit ignores the soft shield.
				_host.hurt_character(1, true)

	# ===== EGGS / BLAMER HANDLING =====
	if hazard_type == "eggs":
		var has_stealth_eggs: bool = character.has_keychain("stealth")

		# Stealth steps around the eggs without crushing them: the tile
		# stays closed and the accusation never starts.
		if not has_stealth_eggs:
			var already_blamed: bool = was_blamed_before_entry \
				or (character.is_blamed() if character.has_method("is_blamed") else character.has_effect("blame"))

			if not already_blamed:
				_open_eggs(tile)
				var blamer_ctrl = blamer
				if blamer_ctrl != null and blamer_ctrl.has_method("activate"):
					blamer_ctrl.activate()
				elif character.has_method("apply_blame"):
					character.apply_blame()
				# A freshly triggered eggs nest consumes the step, like Nest.
				return false
			else:
				_open_eggs(tile)
				# Stepping on eggs again while accused hurts once ignoring
				# the soft shield; damage triggers the Blamer damage reaction
				# (counts as one clot).
				_host.hurt_character(1, true)

	# ===== SCRAP NEST / SMOKER HANDLING =====
	if hazard_type == "scrapnest":
		var has_stealth_scrap: bool = character.has_keychain("stealth")

		# Stealth steps around the scrap nest without waking the smoker.
		if not has_stealth_scrap:
			var already_smokered: bool = was_smokered_before_entry \
				or (character.is_smoker() if character.has_method("is_smoker") else character.has_effect("smoker"))

			if not already_smokered:
				_open_scrapnest(tile)
				var smoker_ctrl = smoker
				if smoker_ctrl != null and smoker_ctrl.has_method("activate"):
					smoker_ctrl.activate()
				elif character.has_method("apply_smoker"):
					character.apply_smoker()
				# A freshly triggered scrap nest consumes the step, like Nest.
				return false
			else:
				_open_scrapnest(tile)
				# Stepping on another scrap nest while attached hurts once
				# ignoring the soft shield.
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


# A stepped mine is gone: hazard cleared, its marked state removed and
# every tile's adjacency count recomputed so no ghost hazardcounts stay.
func _destroy_mine(board: Array, tile) -> void:
	tile.set_hazardtype("none")
	tile.set_marked(false)
	tile.set_flagged(false)
	tile.set_jumpflagged(false)
	if not tile.is_heat():
		tile.set_unhideable(false)
	BaseBoardController.recalculate_hazard_count(board)


# A nest opens when stepped: marked/jump-marked visuals give way to
# the open nest icon.
func _open_nest(tile) -> void:
	tile.set_hazardtype("nest_open")
	tile.set_marked(false)
	tile.set_flagged(false)
	tile.set_jumpflagged(false)
	if not tile.is_heat():
		tile.set_unhideable(false)


# Eggs open when stepped: marked/jump-marked visuals give way to the
# open eggs icon (same opening rules as Nest).
func _open_eggs(tile) -> void:
	AudioManager.play_crunch_sfx()
	tile.set_hazardtype("eggs_open")
	tile.set_marked(false)
	tile.set_flagged(false)
	tile.set_jumpflagged(false)
	if not tile.is_heat():
		tile.set_unhideable(false)


# Scrap nest opens when stepped: marked/jump-marked visuals give way to
# the open scrapnest icon (same opening rules as Nest).
func _open_scrapnest(tile) -> void:
	AudioManager.play_crunch_sfx()
	tile.set_hazardtype("scrapnest_open")
	tile.set_marked(false)
	tile.set_flagged(false)
	tile.set_jumpflagged(false)
	if not tile.is_heat():
		tile.set_unhideable(false)


# Resolves the Smoker controller from GameManager or a test fake.
func _get_smoker(gm):
	if gm == null:
		return null
	if gm.has_method("get_smoker_controller"):
		return gm.get_smoker_controller()
	if typeof(gm) == TYPE_OBJECT:
		return gm.get("smoker")
	return null


# Resolves the Blamer controller from GameManager or a test fake.
func _get_blamer(gm):
	if gm == null:
		return null
	if gm.has_method("get_blamer_controller"):
		return gm.get_blamer_controller()
	if typeof(gm) == TYPE_OBJECT:
		return gm.get("blamer")
	return null
