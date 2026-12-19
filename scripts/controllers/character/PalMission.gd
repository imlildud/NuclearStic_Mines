# ==============================================================
# ======================== PAL MISSION =========================
# ==============================================================
# Owns the mission counters (total / remaining pals) and the turn
# outcomes tied to them: rescuing a pal, delivering the carried
# ones at the start tile (with Mommy's rewards) and the victory
# condition.
#
# Owned by CharacterController (the Node facade). Other systems
# must go through the controller's `set_character_pals`,
# `set_remaining_pals`, `consume_pal` and `restore_pals` instead
# of writing the counters directly.
extends RefCounted
class_name PalMission

# CharacterController (facade that owns this helper).
var _host = null

var total_pals: int = 0
var remaining_pals: int = 0


func _init(host) -> void:
	_host = host


# ======================= COUNTERS =======================

# Start a mission: total and remaining goals are the same.
func set_pals(v: int) -> void:
	remaining_pals = v
	total_pals = v


# Tutorial restores only the remaining counter (parity with the web).
func set_remaining_pals(v: int) -> void:
	remaining_pals = v


# A linked pal died: one less goal for the level.
func consume_pal() -> void:
	remaining_pals -= 1


# Reversion restores both counters from its snapshot.
func restore_pals(remaining: int, total: int) -> void:
	remaining_pals = remaining
	total_pals = total


func get_total_pals() -> int:
	return total_pals


func get_remaining_pals() -> int:
	return remaining_pals


# ======================= TURN OUTCOMES =======================

# Rescue the pal on the current tile (if any) and deliver the
# carried ones when standing on the start tile.
func handle_pals(board: Array) -> void:
	var character = _host.character
	var game_manager = _host.game_manager
	var tile = board[character.get_pos_x()][character.get_pos_y()]

	# Rescue pals if conditions are met
	if tile.get_pal_type() != "none" and tile.is_pal_alive():
		if character.get_force() > character.get_rescued():
			var pal_type: String = tile.get_pal_type()
			# Ru's patience is shorter when another pal is already
			# being carried before picking her up.
			var carrying_others: bool = character.get_rescued() > 0
			character.increment_rescue()
			tile.set_pal_type("none")
			tile.set_pal_alive(false)
			character.set_regen(true)

			# ===== RU: start the patience timer =====
			if pal_type == "ru" and game_manager != null and game_manager.has_method("get_patience_effect"):
				var patience = game_manager.get_patience_effect()
				if patience != null:
					patience.start(character, carrying_others)

			# Reset destiny target when a pal is rescued
			if game_manager != null:
				game_manager.reset_destiny_target()

			# ===== SCOUT: Convert Jump Flags to Marked =====
			if character.get_ability_id() == 4 and game_manager != null:
				var flag_manager = game_manager.get_flag_manager()
				var converted: int = flag_manager.convert_jump_flags_to_marked(board)
				if converted > 0:
					DebugLog.info("CHARACTER", "[Scout] %d Jump Flags converted to Marked" % converted)

			if game_manager != null:
				AudioManager.play_rescue_sfx()

			# Notify listeners (Game.gd uses this to refresh vision).
			_host.notify_pal_rescued()

	# Deliver rescued children at the start tile
	if tile.is_start():
		deliver_pal(board)


# Deliver rescued pals at the start tile and apply rewards.
func deliver_pal(board: Array) -> void:
	var character = _host.character
	var game_manager = _host.game_manager
	var tile = board[character.get_pos_x()][character.get_pos_y()]

	if tile.is_start() and character.get_rescued() > 0:
		var rescued: int = character.get_rescued()

		# Play deliver sound
		if game_manager != null:
			AudioManager.play_deliver_sfx()

		_apply_delivery_rewards(rescued)

		# Update mission stats
		remaining_pals -= rescued
		character.decrement_rescue(rescued)
		character.increment_total_rescued(rescued)

		# Delivering the carried pal(s) ends Ru's patience normally
		# (she was delivered, not returned to the board).
		if character.has_effect("patience"):
			character.remove_effect("patience")
			if game_manager != null and game_manager.has_method("get_patience_effect"):
				var patience = game_manager.get_patience_effect()
				if patience != null:
					patience.cancel(false)


# Favor keychain: deliver a board pal straight to the shelter, without
# carrying it. Applies the same mission counters and delivery rewards
# (Mommy) as delivering one carried pal normally.
func deliver_board_pal(board: Array, x: int, y: int) -> bool:
	if x < 0 or y < 0 or x >= board.size() or y >= board[x].size():
		return false
	var tile = board[x][y]
	if tile == null:
		return false

	var pal_type: String = tile.get_pal_type()
	# Joni (hidden pal) is immune to Favor; dead/empty tiles are not pals.
	if pal_type == "none" or pal_type == "joni" or not tile.is_pal_alive():
		return false

	tile.set_pal_type("none")
	tile.set_pal_alive(false)
	_apply_delivery_rewards(1)

	var character = _host.character
	remaining_pals = maxi(remaining_pals - 1, 0)
	character.increment_total_rescued(1)
	return true


# ===== MOMMY ABILITY (Ability 3) =====
# Each delivered pal heals 1 HP. At full HP the heal becomes 1 SP
# instead. Force still goes up by 1 per pal.
func _apply_delivery_rewards(count: int) -> void:
	var character = _host.character
	if character.get_ability_id() != 3:
		return
	for _i in range(count):
		var max_hp: int = character.get_limit_hp()
		if max_hp > 0 and character.get_hp() >= max_hp:
			character.increment_sp(1)
		else:
			character.increment_hp(1)
		character.increment_force(1)


# Check if the player has won (all goals rescued and returned to start).
func win_condition(board: Array) -> bool:
	var character = _host.character
	var has_judgment: bool = character.has_keychain("judgment")
	var current_tile = board[character.get_pos_x()][character.get_pos_y()]
	var all_rescued: bool = current_tile.is_start() and character.get_rescued() == remaining_pals

	if has_judgment:
		# Must have 0 flags remaining
		return all_rescued and character.get_flags() == 0

	return all_rescued
