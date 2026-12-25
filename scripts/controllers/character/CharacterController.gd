# ==============================================================
# ==================== CHARACTER CONTROLLER ====================
# ==============================================================
# Facade the rest of the game talks to. It keeps the public API
# (`move_character`, `verify_tile`, `hurt_character`, ...) and
# delegates the detailed work to focused helpers:
#
#   CharacterMovement    -> one step: bounds, blocks, height/fall
#                          damage, spikes, puddles, pits, smoke.
#   CharacterTileEffects -> hazards on the tile you land on:
#                          mine, cactus / damage ratio, nest.
#   PalMission           -> mission counters, rescue, delivery and
#                          the victory condition.
#
# Damage reactions (hurt / kill) stay here because flags,
# criticker and the helpers all funnel through them.
#
# Behaviour is web v1.0.2 parity: this is an extraction, not a
# rules change. Two known oddities are intentionally preserved:
# the extra `increment_damage_taken(1)` after a fall and the no-op
# detection branch.

extends Node
class_name CharacterController

# ======================= SIGNALS =======================

# Emitted when the player rescues a pal on the current tile.
# Used by Game.gd to refresh the full vision after a rescue.
signal pal_rescued

# ======================= STATE =======================

var character = null              # CharacterModel
var board_controller = null       # BaseBoardController
var game_manager = null           # GameManager

var _movement = null              # CharacterMovement
var _tile_effects = null          # CharacterTileEffects
var _pal_mission = null           # PalMission

# True while Pact is paying a use with HP. That self-inflicted cost
# must not trigger the curse (break depleted keychains) or Link.
var _pact_fuel_payment: bool = false


func _init(char = null, board_ctrl = null, gm = null) -> void:
	character = char
	board_controller = board_ctrl
	game_manager = gm
	_movement = CharacterMovement.new(self)
	_tile_effects = CharacterTileEffects.new(self)
	_pal_mission = PalMission.new(self)


# Used by PalMission to emit the signal at the exact moment a pal
# is rescued (before delivery), keeping listener order unchanged.
func notify_pal_rescued() -> void:
	pal_rescued.emit()


# Helper: checks if fall damage is enabled in the current save.
func is_fall_damage_enabled() -> bool:
	return _movement.is_fall_damage_enabled()


# ======================= PACT =======================

# Pays one Pact use with 1 HP. The cost goes straight to HP (SP never
# absorbs it). Unlike Power's rebound it can kill: spending the last
# HP on a use ends the run. Warmly and Ignorance pass
# `allow_free_at_one` so a healing use at 1 HP skips the payment
# instead of killing. Safekeeping can also save the HP cost.
# Returns false when there is no Pact or when the payment was lethal
# (the action must not continue after death).
func pay_pact_fuel(allow_free_at_one: bool = false) -> bool:
	if character == null or not character.has_keychain("pact"):
		return false
	if allow_free_at_one and character.get_hp() <= 1:
		DebugLog.info("CHARACTER", "[Pact] Healing use skips the payment at 1 HP")
		return true
	# Safekeeping saves the use, so it also saves the HP it would cost.
	if character.safekeeping_saves_use():
		DebugLog.info("CHARACTER", "[Pact] Safekeeping saved the HP cost")
		return true

	_pact_fuel_payment = true
	hurt_character(1, true)
	_pact_fuel_payment = false
	DebugLog.info("CHARACTER", "[Pact] Paid a use with 1 HP")
	return character.is_alive()


# Any direct HP damage breaks every keychain Pact is keeping at 0
# uses. Damage fully absorbed by AP/SP does not count, and the Pact
# fuel payment itself is excluded by the caller.
func break_pact_keychains() -> void:
	if character == null:
		return
	if character.break_depleted_keychains() <= 0:
		return

	if game_manager != null:
		var modes = game_manager.get_flag_mode_manager() if game_manager.has_method("get_flag_mode_manager") else null
		if modes != null:
			modes.check_depleted()
		if game_manager.has_method("update_flag_ui"):
			game_manager.update_flag_ui()


# ======================= GOAL SETTERS =======================

# Set the number of goals for the current mission.
func set_character_pals(v: int) -> void:
	_pal_mission.set_pals(v)


# Tutorial overwrites only the remaining counter.
func set_remaining_pals(v: int) -> void:
	_pal_mission.set_remaining_pals(v)


# A linked pal died: one less goal for the level.
func consume_pal() -> void:
	_pal_mission.consume_pal()


# Restore both counters (Reversion snapshot).
func restore_pals(remaining: int, total: int) -> void:
	_pal_mission.restore_pals(remaining, total)


# ======================= START POSITION =======================

# Find the start tile on the board and set the character's position.
func get_start_coords(board: Array) -> void:
	var boardsize: int = board.size()
	for i in range(boardsize):
		for j in range(boardsize):
			if board[i][j].is_start():
				character.set_pos_x(i)
				character.set_pos_y(j)
				return


# ======================= MOVEMENT SYSTEM =======================

# Move the character in a direction, handling obstacles and terrain.
func move_character(direction: String, board: Array, puddle_depth: int = 0) -> void:
	_movement.move_character(direction, board, puddle_depth)


# Tiles visited during the last move (excluding the starting tile).
# Puddle chains add each intermediate tile so Game can animate the
# forced steps one by one.
func get_last_move_path() -> Array:
	return _movement.get_last_move_path()


# ======================= TILE VERIFICATION =======================

# Verify and handle tile effects when stepping on a tile.
func verify_tile(board: Array) -> void:
	if not _tile_effects.apply_hazards(board):
		return
	_pal_mission.handle_pals(board)


# ======================= PAL DELIVERY =======================

# Deliver rescued pals at the start tile and apply rewards.
func deliver_pal(board: Array) -> void:
	_pal_mission.deliver_pal(board)


# Favor keychain: deliver a board pal directly to the shelter.
func deliver_board_pal(board: Array, x: int, y: int) -> bool:
	return _pal_mission.deliver_board_pal(board, x, y)


# ======================= WIN CONDITION =======================

# Check if the player has won (all goals rescued and returned to start).
func win_condition(board: Array) -> bool:
	return _pal_mission.win_condition(board)


# ======================= MINE CRASH =======================

# Applies the mine crash: AP absorbs it, SP blackout, or death.
# Used both by an actual mine tile (a marked mine is harmless to the
# Chef) and by the Power syringe when its timer runs out.
# Returns true when the mine actually exploded (damage or armor/SP
# absorption); a Chef stepping on a marked mine returns false and the
# mine is left on the board.
func trigger_mine_effect(marked: bool = false) -> bool:
	if marked and character.get_ability_id() == 1:
		return false

	if character.get_ap() > 0:
		character.decrement_ap(1)
		character.add_effect("recovery", PowerEffect.RECOVERY_DURATION)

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
		return true

	# SP shield: a mine strips every soft point and leaves 1 HP.
	# Already at 1 HP -> it kills, even with SP left.
	if character.get_sp() > 0 and character.get_hp() > 1:
		character.set_sp(0)
		character.set_hp(1)
		character.add_effect("recovery", PowerEffect.RECOVERY_DURATION)

		if game_manager != null:
			AudioManager.play_hurt_metal_sfx()
			AudioManager.play_death_sfx()
			AudioManager.duck_after_explosion()
			# Same blackout + gradual recovery as the AP survive.
			var fx = game_manager.get_damage_effects()
			if fx != null:
				fx.play_mine_ap()
		return true

	# No armor - die. This is direct HP damage, so Pact breaks the
	# keychains kept at 0 uses (AP/SP absorption does not).
	break_pact_keychains()
	character.set_hp(0)
	kill_character()
	return true


# ======================= DAMAGE HANDLING =======================

# Apply damage to the character. SP acts as a shield: damage is taken
# from SP first and only the leftover reaches HP. Spikes and criticker
# pass `bypass_sp = true` because they ignore the shield.
#
# `penetration` comes from hazard/obstacle tables:
#   "none"  -> AP and SP absorb it
#   "sp"    -> bypasses SP, AP still absorbs
#   "sp_ap" -> bypasses AP and SP
# Legacy callers leave it empty, which keeps the old SP-only shield.
# Returns the direct HP damage dealt (used by bleeding/poison rolls).
func hurt_character(amount: int = 1, bypass_sp: bool = false, penetration: String = "") -> int:
	var has_judgment: bool = character.has_keychain("judgment")
	var has_oblivion: bool = character.has_keychain("oblivion")

	# AP absorbs the whole hit unless the attack penetrates armor.
	if penetration in ["none", "sp"] and character.get_ap() > 0:
		character.decrement_ap(1)
		if game_manager != null:
			AudioManager.play_hurt_metal_sfx()
			var ap_fx = game_manager.get_damage_effects()
			if ap_fx != null:
				ap_fx.play_ap_damage()
		return 0

	var sp_absorbs: bool = not bypass_sp
	if penetration == "none":
		sp_absorbs = true
	elif penetration == "sp" or penetration == "sp_ap":
		sp_absorbs = false

	var sp_absorbed: int = 0
	if sp_absorbs and character.get_sp() > 0:
		sp_absorbed = mini(character.get_sp(), amount)
		character.decrement_sp(sp_absorbed)

	var hp_damage: int = amount - sp_absorbed
	if hp_damage > 0:
		character.decrement_hp(hp_damage)
		character.increment_damage_taken(hp_damage)
		# Only direct HP damage breaks the keychains Pact keeps at 0
		# uses. Damage fully absorbed by AP/SP does not count, and the
		# Pact fuel payment is not an external hit either.
		if not _pact_fuel_payment:
			break_pact_keychains()

	if game_manager != null:
		var fx = game_manager.get_damage_effects()
		if hp_damage > 0:
			AudioManager.play_hurt_sfx()
			if fx != null:
				fx.play_damage()
		elif sp_absorbed > 0:
			# The soft shield took the hit: metal spark, no HP flash.
			AudioManager.play_hurt_metal_sfx()
			if fx != null:
				fx.play_ap_damage()

	if hp_damage > 0:
		character.set_damage_flash(true)
		get_tree().create_timer(0.15).timeout.connect(func():
			if character != null:
				character.set_damage_flash(false)
		)

	# If Judgment, stay criticized (not on Pact's own fuel payment)
	if has_judgment and not _pact_fuel_payment:
		character.set_criticized(true)

	if has_oblivion and not _pact_fuel_payment and game_manager != null:
		var board: Array = game_manager.get_board()
		var flag_manager = game_manager.get_flag_manager()
		if not board.is_empty() and flag_manager != null and flag_manager.has_method("remove_marked_hazard"):
			flag_manager.remove_marked_hazard(board)

	# ===== LINK: Kill linked pal on damage =====
	# Pact's own fuel payment is not an external hit.
	if game_manager != null and not _pact_fuel_payment:
		game_manager.on_player_damage()

	if character.get_hp() <= 0:
		kill_character()

	return hp_damage


# Applies the frozen buildup from a hazard/obstacle table entry
# (stalagmite, nitrogen barrel/radius, ice spikes): adds effect_amount
# percent. Reaching 100% the first time applies one turn of stucked.
func apply_frozen_contact(definition: Dictionary) -> void:
	if character == null or definition.is_empty():
		return
	var amount: int = int(definition.get("effect_amount", 0))
	if amount <= 0 or not character.has_method("add_frozen"):
		return
	if character.add_frozen(amount):
		character.add_effect("stucked", 0.0, 1)


# Applies a hazard/obstacle table effect only when the hit dealt direct
# HP damage. Fortune replaces the base chance, Protection zeroes it.
func apply_contact_effect(definition: Dictionary, hp_damage: int) -> bool:
	if hp_damage <= 0 or character == null or definition.is_empty():
		return false
	var effect_id: String = str(definition.get("effect", ""))
	if effect_id == "" or character.has_keychain("protection"):
		return false
	var chance: float = float(definition.get("effect_chance", 0.0))
	if character.has_keychain("fortune"):
		chance = float(definition.get("fortune_chance", chance))
	if chance <= 0.0 or randf() > chance:
		return false
	match effect_id:
		"bleeding":
			return character.apply_bleeding()
		"poisoned":
			character.apply_poisoned(float(definition.get("effect_duration", CharacterModel.POISON_DURATION)))
			# Blamer poison hook: after any damage hook of the same hit,
			# the poisoned blood kills her and ends the accusation.
			if game_manager != null and game_manager.has_method("on_player_poisoned"):
				game_manager.on_player_poisoned()
			return true
	return false


# Kill the character and trigger game over.
func kill_character() -> void:
	# ===== CHECK FOR REVERSION AUTO-ACTIVATE =====
	if game_manager != null:
		var reversion_manager = game_manager.get_reversion_manager()
		if reversion_manager != null and reversion_manager.auto_activate_on_death():
			DebugLog.info("CHARACTER", "[KillCharacter] Reversion activated, preventing death")
			return

	DebugLog.info("CHARACTER", "[KillCharacter] Killing character")
	character.set_alive(false)
	character.increment_damage_taken(10)

	if game_manager != null:
		# Real death (Reversion did not save us): the screen darkens
		# and stays dark, the game over screen takes it from here.
		var fx = game_manager.get_damage_effects()
		if fx != null:
			fx.play_death()
		game_manager.handle_game_over()
	else:
		push_error("[KillCharacter] CRITICAL: No game_manager!")


# ======================= GETTERS =======================

func get_total_pals() -> int:
	return _pal_mission.get_total_pals()

func get_remaining_pals() -> int:
	return _pal_mission.get_remaining_pals()

func get_rescued_pals() -> int:
	return character.get_rescued()
