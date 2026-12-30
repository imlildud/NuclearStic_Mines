# ==============================================================
# ====================== FLAG MANAGER ===========================
# ==============================================================
# Handles flag placement and marking logic.
#
# Modes are defined and made available by FlagModeManager (normal,
# revelation, memory, purity, softance, resistance and the keychain
# modes 6..11). This class only executes the action for the active mode.
#
# SCOUT (Ability 4) has special jump-flag behavior in Normal mode.

extends RefCounted
class_name FlagManager

var game_manager = null


func _init(gm = null) -> void:
	game_manager = gm


# ======================= MAIN DISPATCH =======================

# Handle a flag action in the given direction.
# `direction`: "Up" | "Down" | "Left" | "Right".
# Returns a Dictionary with optional `jumped`, `x`, `y` for Scout.
func handle_flag_direction(direction: String, board: Array, player, criticker) -> Dictionary:
	if board.is_empty():
		return {}

	var flag_mode: int = game_manager.get_flag_mode_manager().get_flag_mode()

	# One dispatch point: each mode returns its own result, so a
	# consumable can never fall through into a normal flag placement.
	match flag_mode:
		FlagModeManager.MODE_REVELATION:
			return handle_revelation(direction, board, player)
		FlagModeManager.MODE_MEMORY:
			return handle_memory(direction, board, player)
		FlagModeManager.MODE_PURITY:
			return handle_purity(direction, board, player)
		FlagModeManager.MODE_SOFTANCE:
			return handle_softance(player)
		FlagModeManager.MODE_RESISTANCE:
			return handle_resistance(player)
		FlagModeManager.MODE_WARMLY:
			return handle_warmly(player)
		FlagModeManager.MODE_POWER:
			return handle_power(player)
		FlagModeManager.MODE_BLESSING:
			return handle_blessing(player)
		FlagModeManager.MODE_IGNORANCE:
			return handle_ignorance(player)
		FlagModeManager.MODE_FAVOR:
			return handle_favor(player)
		FlagModeManager.MODE_SKIP:
			return handle_skip(player)
		_:
			return handle_normal_flag(direction, board, player, criticker)


# ===== REVELATION: Reveal a tile (10 uses) =====
func handle_revelation(direction: String, board: Array, player) -> Dictionary:
	var px: int = player.get_pos_x()
	var py: int = player.get_pos_y()
	var target_x: int = px
	var target_y: int = py

	match direction:
		"Up":    target_y -= 1
		"Down":  target_y += 1
		"Left":  target_x -= 1
		"Right": target_x += 1

	var size: int = board.size()
	if target_x < 0 or target_x >= size or target_y < 0 or target_y >= size:
		return {}

	var tile = board[target_x][target_y]

	# Only reveal if hidden and has uses left.
	# set_unhideable(true) is required, same as Concentration: without it
	# the next update_vision()/update_vision_around_player() re-hides the
	# tile (both first hide every non-secure, non-unhideable tile).
	if tile.is_hide() and player.can_use_keychain("revelation"):
		if player.get_keychain_uses("revelation") <= 0 and not _pay_pact_fuel(player):
			return {}
		tile.set_unhideable(true)
		tile.set_hide(false)
		player.use_keychain("revelation")

		game_manager.get_flag_mode_manager().check_depleted()
		game_manager.update_flag_ui()
		DebugLog.info("FLAG", "[Revelation] Revealed tile at %d, %d" % [target_x, target_y])
		return {"action": "revelation", "x": target_x, "y": target_y}

	return {}


# ===== MEMORY: Place markers (a, b, c) =====
func handle_memory(direction: String, board: Array, player) -> Dictionary:
	var px: int = player.get_pos_x()
	var py: int = player.get_pos_y()
	var target_x: int = px
	var target_y: int = py

	match direction:
		"Up":    target_y -= 1
		"Down":  target_y += 1
		"Left":  target_x -= 1
		"Right": target_x += 1

	var size: int = board.size()
	if target_x < 0 or target_x >= size or target_y < 0 or target_y >= size:
		return {}

	var tile = board[target_x][target_y]

	# Toggle: if already has a marker, remove it
	if tile.has_memory_marker():
		tile.clear_memory_marker()
		game_manager.update_flag_ui()
		DebugLog.info("FLAG", "[Memory] Removed marker at %d, %d" % [target_x, target_y])
		return {"action": "memory", "x": target_x, "y": target_y}

	# Find which markers are already used on the board
	var markers: Array = ["a", "b", "c"]
	var used_markers: Array = []

	for i in range(size):
		for j in range(size):
			var marker: String = board[i][j].get_memory_marker()
			if marker != "":
				used_markers.append(marker)

	# Find the first available marker
	var available: Array = []
	for m in markers:
		if not used_markers.has(m):
			available.append(m)

	if available.is_empty():
		DebugLog.info("FLAG", "[Memory] No markers available")
		return {}

	# Place the marker
	tile.set_memory_marker(available[0])
	game_manager.memory_markers = available.size() - 1
	game_manager.update_flag_ui()
	DebugLog.info("FLAG", "[Memory] Placed marker %s at %d, %d" % [available[0], target_x, target_y])
	return {"action": "memory", "x": target_x, "y": target_y}


# ===== PURITY: Clean a damage-ratio tile (9 uses) =====
func handle_purity(direction: String, board: Array, player) -> Dictionary:
	var px: int = player.get_pos_x()
	var py: int = player.get_pos_y()
	var target_x: int = px
	var target_y: int = py

	match direction:
		"Up":    target_y -= 1
		"Down":  target_y += 1
		"Left":  target_x -= 1
		"Right": target_x += 1

	var size: int = board.size()
	if target_x < 0 or target_x >= size or target_y < 0 or target_y >= size:
		return {}

	var tile = board[target_x][target_y]

	# Only clean if the tile has a damage ratio and has uses left
	if tile.get_damageratio() and player.can_use_keychain("purity"):
		if player.get_keychain_uses("purity") <= 0 and not _pay_pact_fuel(player):
			return {}
		tile.set_damageratio(false)
		player.use_keychain("purity")

		game_manager.get_flag_mode_manager().check_depleted()
		game_manager.update_flag_ui()
		DebugLog.info("FLAG", "[Purity] Cleaned damageratio at %d, %d" % [target_x, target_y])
		return {"action": "purity", "x": target_x, "y": target_y}

	return {}

# ===== SOFTANCE: Give +1 Softpoint (consumable) =====
func handle_softance(player) -> Dictionary:
	if not _can_gain_stat(player, "softance", "sp"):
		return {}
	if player.get_keychain_uses("softance") <= 0 and not _pay_pact_fuel(player):
		return {}

	player.increment_sp(1)
	_consume_mode_charge(player, "softance")
	DebugLog.info("FLAG", "[Softance] Gave +1 SP (total: %d)" % player.get_sp())
	return {"action": "softance"}


# ===== RESISTANCE: Give +1 Armorpoint (consumable) =====
func handle_resistance(player) -> Dictionary:
	if not _can_gain_stat(player, "resistance", "ap"):
		return {}
	if player.get_keychain_uses("resistance") <= 0 and not _pay_pact_fuel(player):
		return {}

	player.increment_ap(1)
	_consume_mode_charge(player, "resistance")
	DebugLog.info("FLAG", "[Resistance] Gave +1 AP (total: %d)" % player.get_ap())
	return {"action": "resistance"}


# True when the keychain has a charge and the stat is below its cap.
# A cap of 0 means "no limit" (bare models / tests).
func _can_gain_stat(player, keychain_id: String, stat: String) -> bool:
	if not player.has_keychain(keychain_id) or not player.can_use_keychain(keychain_id):
		return false
	if stat == "sp":
		var sp_cap: int = player.get_limit_sp()
		return sp_cap <= 0 or player.get_sp() < sp_cap
	var ap_cap: int = player.get_limit_ap()
	return ap_cap <= 0 or player.get_ap() < ap_cap


# Spends one charge and switches back to Normal if the keychain ran out.
func _consume_mode_charge(player, keychain_id: String) -> void:
	player.use_keychain(keychain_id)
	game_manager.get_flag_mode_manager().check_depleted()
	game_manager.update_flag_ui()


# PACT: when a keychain is at 0 uses the action is paid with 1 HP
# instead of a charge. Returns false when no controller can apply the
# cost or when the payment was lethal (the action must then stay
# silent; Warmly is the only caller that passes allow_free_at_one).
func _pay_pact_fuel(player, allow_free_at_one: bool = false) -> bool:
	if game_manager == null:
		return false
	var char_ctrl = game_manager.get("char_ctrl")
	if char_ctrl == null or not char_ctrl.has_method("pay_pact_fuel"):
		return false
	return char_ctrl.pay_pact_fuel(allow_free_at_one)


# ===== WARMLY: Eat canned soup, heal 1 HP (1 use) =====
func handle_warmly(player) -> Dictionary:
	if not player.has_keychain("warmly") or not player.can_use_keychain("warmly"):
		return {}

	# At full HP the soup is not opened, so the charge is kept.
	var limit_hp: int = player.get_limit_hp()
	if limit_hp > 0 and player.get_hp() >= limit_hp:
		return {}

	# Charge/fuel first, heal second. Warmly is the exception: with
	# Pact at 1 HP it skips the payment, so the soup still leaves the
	# player at 2 instead of killing them.
	if player.get_keychain_uses("warmly") > 0:
		_consume_mode_charge(player, "warmly")
	elif not _pay_pact_fuel(player, true):
		return {}

	player.increment_hp(1)  # increment_hp() clamps to limit_hp
	DebugLog.info("FLAG", "[Warmly] Healed 1 HP")
	return {"action": "warmly"}

# ===== POWER: Adrenaline syringe (3 uses) =====
func handle_power(player) -> Dictionary:
	if not player.has_keychain("power") or not player.can_use_keychain("power"):
		return {}

	var effect = game_manager.get_power_effect() if game_manager != null else null
	if effect == null:
		return {}

	# Reusing the syringe while the buff is up or during recovery is
	# lethal (overdose), not a silent failure.
	if not effect.can_use(player):
		effect.overdose(player)
		return {}

	# Pact: at 0 uses the syringe is paid with 1 HP.
	if player.get_keychain_uses("power") <= 0 and not _pay_pact_fuel(player):
		return {}

	# Duration depends on the syringe's number: 30s, 15s, 8s.
	var uses_left: int = player.get_keychain_uses("power")
	effect.start(player, uses_left)
	_consume_mode_charge(player, "power")
	DebugLog.info("FLAG", "[Power] Adrenaline started")
	return {"action": "power"}

# ===== BLESSING: Break one curse bond (1 use) =====
# No equipped curse: the charge is kept and nothing happens.
# One curse: break it automatically.
# Several curses: open a menu so the player picks which bond to sever.
# Pact can pay the use with 1 HP when Blessing is at 0 charges.
const BLESSING_POPUP_SCENE := "res://scenes/menu/bundle/BlessingSelectionPopup.tscn"

func handle_blessing(player) -> Dictionary:
	if not player.has_keychain("blessing") or not player.can_use_keychain("blessing"):
		return {}

	var curses: Array = get_equipped_curses(player)
	if curses.is_empty():
		return {}

	if curses.size() == 1:
		if not _spend_blessing_charge(player):
			return {}
		_break_curse(player, curses[0])
		return {"action": "blessing"}

	# Headless/tests have no scene tree to host the menu: resolve the
	# first bond so the action still completes deterministically.
	if not (game_manager is Node):
		if not _spend_blessing_charge(player):
			return {}
		_break_curse(player, curses[0])
		return {"action": "blessing"}

	_open_blessing_menu(player, curses)
	return {}


# Returns the unique cursed keychain ids currently equipped.
func get_equipped_curses(player) -> Array:
	var result: Array = []
	for keychain_id in player.inventory:
		if KeychainConfig.is_cursed(keychain_id) and not result.has(keychain_id):
			result.append(keychain_id)
	return result


# Spends one Blessing charge, or pays 1 HP through Pact at 0 uses.
# Returns false when the payment was impossible or lethal.
func _spend_blessing_charge(player) -> bool:
	if player.get_keychain_uses("blessing") > 0:
		player.use_keychain("blessing")
	elif not _pay_pact_fuel(player):
		return false

	if game_manager != null:
		game_manager.get_flag_mode_manager().check_depleted()
		game_manager.update_flag_ui()
	return true


# Removes one copy of the curse. Passive effects read the inventory
# live, so refreshing is enough for the curse to stop applying.
func _break_curse(player, keychain_id: String) -> void:
	player.remove_keychain_copy(keychain_id)

	# Pact was the only thing keeping 0-use copies alive: when the bond
	# breaks, those dead copies go with it instead of occupying slots.
	if keychain_id == "pact" and player.has_method("break_depleted_keychains"):
		player.break_depleted_keychains()

	if game_manager != null:
		if game_manager.has_method("refresh_keychain_effects"):
			game_manager.refresh_keychain_effects()
		var modes = game_manager.get_flag_mode_manager()
		if modes != null:
			modes.check_depleted()
			modes.update_ui()

	DebugLog.info("FLAG", "[Blessing] Curse bond broken: %s" % keychain_id)


func _open_blessing_menu(player, curses: Array) -> void:
	var popup = load(BLESSING_POPUP_SCENE).instantiate()
	game_manager.add_child(popup)
	game_manager.set_game_input_locked(true)

	var locale_manager = null
	if game_manager.has_method("get_locale_manager"):
		locale_manager = game_manager.get_locale_manager()

	popup.curse_selected.connect(_on_blessing_selected.bind(player, popup))
	popup.cancelled.connect(_on_blessing_cancelled.bind(popup))
	popup.show_popup(curses, locale_manager)


func _on_blessing_selected(keychain_id: String, player, popup) -> void:
	if is_instance_valid(popup):
		popup.queue_free()

	# Pay only after the choice, so cancelling never costs a charge.
	if not _spend_blessing_charge(player):
		game_manager.set_game_input_locked(false)
		return

	_break_curse(player, keychain_id)
	AudioManager.play_blessing_sfx()
	game_manager.set_game_input_locked(false)
	DebugLog.info("FLAG", "[Blessing] Curse bond broken")


func _on_blessing_cancelled(popup) -> void:
	if is_instance_valid(popup):
		popup.queue_free()
	game_manager.set_game_input_locked(false)

# ===== IGNORANCE: Heal up to 60% max HP + skip blackout (3 uses) =====
func handle_ignorance(player) -> Dictionary:
	if not player.has_keychain("ignorance") or not player.can_use_keychain("ignorance"):
		return {}

	# Ignorance can be spent in two situations: to heal while below
	# 60% max HP, or to skip a mine/Power blackout even at full health.
	# Both spend one use; neither is free.
	var fx = null
	if game_manager != null and game_manager.has_method("get_damage_effects"):
		fx = game_manager.get_damage_effects()
	var blackout_active: bool = fx != null and fx.has_method("is_blackout_active") and fx.is_blackout_active()

	var limit_hp: int = player.get_limit_hp()
	# 60% is calculated from the ORIGINAL max HP (including passives,
	# ignoring broken hearts), rounded down (e.g. 5 -> 3, 7 -> 4,
	# 10 -> 6). Broken hearts still cap the actual heal: they cannot be
	# restored, so the target is clamped to the effective limit.
	var original_limit_hp: int = limit_hp
	if player.has_method("get_original_limit_hp"):
		original_limit_hp = player.get_original_limit_hp()
	var heal_target: int = int(floor(float(original_limit_hp) * 60.0 / 100.0)) if original_limit_hp > 0 else 0
	heal_target = mini(heal_target, limit_hp)
	var healed: bool = heal_target > 0 and player.get_hp() < heal_target
	# The recovery effect can outlive (or lack) the visual blackout.
	var recovering: bool = player.has_effect("recovery") if player.has_method("has_effect") else false

	if not healed and not blackout_active and not recovering:
		return {}

	# Pact: at 0 uses Ignorance is paid with 1 HP. Like Warmly, at
	# 1 HP the use is free so the payment cannot kill before the heal
	# (or the blackout skip) applies.
	if player.get_keychain_uses("ignorance") <= 0 and not _pay_pact_fuel(player, true):
		return {}

	if healed:
		player.set_hp(heal_target)
	if blackout_active and fx.has_method("skip_blackout"):
		fx.skip_blackout()

	# Ignorance instantly clears the recovery state (mine explosion or
	# Power crash): the Power timeout is gone and the syringe can be
	# used again right away.
	player.remove_effect("recovery")
	if game_manager != null and game_manager.has_method("get_power_effect"):
		var power_effect = game_manager.get_power_effect()
		if power_effect != null and power_effect.has_method("clear_recovery"):
			power_effect.clear_recovery()

	# Punishment: -1 force for 40s (only if the character has force
	# to lose). It is a debuff, not a mine or hit.
	var effect = null
	if game_manager != null and game_manager.has_method("get_ignorance_effect"):
		effect = game_manager.get_ignorance_effect()
	if effect != null:
		effect.start(player)

	_consume_mode_charge(player, "ignorance")
	DebugLog.info("FLAG", "[Ignorance] Used (healed=%s, blackout=%s)" % [str(healed), str(blackout_active)])
	return {"action": "ignorance"}

# ===== FAVOR: Nearest pal delivered to shelter (6 uses) =====
func handle_favor(player) -> Dictionary:
	if not player.has_keychain("favor") or not player.can_use_keychain("favor"):
		return {}
	if game_manager == null:
		return {}

	var board = game_manager.get_board()
	if not (board is Array) or board.is_empty():
		return {}

	var target: Dictionary = _find_favor_target(board)
	if target.is_empty():
		return {}

	var char_ctrl = game_manager.get("char_ctrl")
	if char_ctrl == null or not char_ctrl.has_method("deliver_board_pal"):
		return {}

	# Pact: at 0 uses Favor is paid with 1 HP before delivering.
	if player.get_keychain_uses("favor") <= 0 and not _pay_pact_fuel(player):
		return {}
	if not char_ctrl.deliver_board_pal(board, int(target["x"]), int(target["y"])):
		return {}

	if game_manager.has_method("reset_destiny_target"):
		game_manager.reset_destiny_target()

	# Same hazard reshuffle a normal rescue triggers. It also refreshes
	# full vision and clears the regen flag.
	var hazard_manager = null
	if game_manager.has_method("get_hazard_manager"):
		hazard_manager = game_manager.get_hazard_manager()
	if hazard_manager != null:
		hazard_manager.regenerate(game_manager)

	_consume_mode_charge(player, "favor")
	DebugLog.info("FLAG", "[Favor] Pal delivered")

	# Flag actions do not run the move rules: if this delivery completes
	# the level while already at the shelter, resolve victory now.
	if game_manager.has_method("check_victory") and char_ctrl.win_condition(board):
		game_manager.check_victory()

	return {"action": "favor", "x": int(target["x"]), "y": int(target["y"])}


# Picks the alive, unrescued pal nearest to the start tile (shelter).
# Joni (hidden pal) is skipped because he is immune to Favor; dead
# pals (pal_alive == false) are not valid targets either. Distance is
# Manhattan (orthogonal steps); ties go to the first in board order.
func _find_favor_target(board: Array) -> Dictionary:
	var start_x: int = -1
	var start_y: int = -1
	var size: int = board.size()
	for x in range(size):
		for y in range(board[x].size()):
			if board[x][y] != null and board[x][y].is_start():
				start_x = x
				start_y = y
				break
		if start_x != -1:
			break
	if start_x == -1:
		return {}

	var best: Dictionary = {}
	var best_distance: int = 1 << 30
	for x in range(size):
		for y in range(board[x].size()):
			var tile = board[x][y]
			if tile == null:
				continue
			var pal_type: String = tile.get_pal_type()
			if pal_type == "none" or pal_type == "joni" or not tile.is_pal_alive():
				continue
			var dist: int = absi(x - start_x) + absi(y - start_y)
			if dist < best_distance:
				best_distance = dist
				best = {"x": x, "y": y, "type": pal_type}
	return best

# ===== SKIP: Skip the level, pals not rescued (1 use) =====
# Ends the level as a victory right where it is: whatever was already
# rescued or marked counts, and every pal still on the board is left
# behind (their counters are not touched). This calls the same victory
# path as a normal clear, so Legacy advances and saves the run.
func handle_skip(player) -> Dictionary:
	if not player.has_keychain("skip") or not player.can_use_keychain("skip"):
		return {}
	if game_manager == null or not game_manager.has_method("handle_victory"):
		return {}

	# Pact: at 0 uses Skip is paid with 1 HP.
	if player.get_keychain_uses("skip") <= 0 and not _pay_pact_fuel(player):
		return {}

	# Consume before handling the victory: Legacy saves the keychains
	# during handle_victory(), so the spent Skip must already be gone
	# from the inventory or the save would restore it.
	_consume_mode_charge(player, "skip")
	DebugLog.info("FLAG", "[Skip] Level skipped")

	game_manager.handle_victory()
	return {"action": "skip"}

# ===== NORMAL FLAG =====
func handle_normal_flag(direction: String, board: Array, player, criticker) -> Dictionary:
	var px: int = player.get_pos_x()
	var py: int = player.get_pos_y()
	var ability_id: int = player.get_ability_id()

	var target_x: int = px
	var target_y: int = py
	var jump_x: int = px
	var jump_y: int = py

	match direction:
		"Up":    target_y -= 1; jump_y -= 2
		"Down":  target_y += 1; jump_y += 2
		"Left":  target_x -= 1; jump_x -= 2
		"Right": target_x += 1; jump_x += 2

	var size: int = board.size()
	if target_x < 0 or target_x >= size or target_y < 0 or target_y >= size:
		return {}

	var tile = board[target_x][target_y]

	# ===== SCOUT ABILITY (Ability 4) =====
	if ability_id == 4:
		return handle_scout_flag(player, board, tile, target_x, target_y, jump_x, jump_y)

	# ===== OTHER CHARACTERS =====
	if ability_id == 1 and tile.is_flagged():
		return {}
	# Normal rule: only hidden, unmarked tiles can be flagged.
	# Combo rule (Revelation): a revealed tile that actually has a hazard
	# (hazard != "none") can also be flagged, even though it is not hidden.
	# Revealed safe tiles (hazard == "none") still cannot be flagged.
	var tile_has_hazard: bool = tile.get_hazardtype() != "none"
	if (not tile.is_hide() and not tile_has_hazard) or tile.is_marked():
		return {}

	if tile.is_flagged():
		tile.set_flagged(false)
		player.increment_flags()
		return {"action": "removed", "x": target_x, "y": target_y, "texture": "flagged"}

	if player.get_flags() <= 0:
		return {}

	tile.set_flagged(true)
	player.decrement_flags()

	var is_chef: bool = ability_id == 1
	var is_criticized: bool = player.is_criticized()
	var has_judgment: bool = player.has_keychain("judgment")
	var has_hazard: bool = tile.get_hazardtype() != "none"
	var did_mark: bool = false

	# Judgment or Chef or Criticized: auto-mark on correct hazard
	if (is_chef or is_criticized or has_judgment) and has_hazard:
		did_mark = true
		tile.set_marked(true)
		tile.set_flagged(false)

		# Concentration logic: reveal 3x3
		var has_concentration: bool = player.has_keychain("concentration")
		if has_concentration:
			_reveal_concentration_3x3(board, target_x, target_y, size)
			DebugLog.info("FLAG", "[Concentration] Revealed 3x3 around marked hazard")

		# Progress criticker (only for normal Criticized, not Judgment)
		if is_criticized and not has_judgment and criticker != null:
			var current_progress: int = player.get_criticker_progress()
			var goal: int = player.get_criticker_goal()
			var new_progress: int = criticker.mark_progress(current_progress, goal)
			player.set_criticker_progress(new_progress)

			if new_progress >= goal:
				player.set_criticized(false)

	# Wrong flag on Judgment = damage
	if has_judgment and not has_hazard:
		if game_manager != null and game_manager.char_ctrl != null:
			game_manager.char_ctrl.hurt_character()
		tile.set_flagged(false)
		player.increment_flags()  # Return the flag

		# OBLIVION: Remove a marked hazard
		if player.has_keychain("oblivion"):
			remove_marked_hazard(board)
		return {}

	# Wrong flag on normal Criticized
	if is_criticized and not has_hazard and not has_judgment:
		player.set_criticized(false)
		if criticker != null:
			criticker.fail()

		# OBLIVION: Remove a marked hazard
		if player.has_keychain("oblivion"):
			remove_marked_hazard(board)
		return {}

	if did_mark:
		return {"action": "marked", "x": target_x, "y": target_y, "texture": "flagged"}

	return {"action": "placed", "x": target_x, "y": target_y, "texture": "flagged"}


# Handles Scout's jump-flag logic: place jump flags, jump over them,
# and auto-mark on hazards if Criticized/Judgment.
func handle_scout_flag(player, board: Array, tile, target_x: int, target_y: int, jump_x: int, jump_y: int) -> Dictionary:
	var size: int = board.size()
	var is_criticized: bool = player.is_criticized()
	var has_judgment: bool = player.has_keychain("judgment")
	var has_hazard: bool = tile.get_hazardtype() != "none"

	# ===== PLACE JUMP FLAG =====
	# Same Revelation combo as normal flags: revealed hazard tiles can
	# receive a jump flag even though they are not hidden anymore.
	if (tile.is_hide() or has_hazard) and not tile.is_jumpflagged():
		if player.get_flags() > 0:
			tile.set_jumpflagged(true)
			player.decrement_flags()

			# ===== CRITICIZED or JUDGMENT: Immediately mark if on hazard =====
			if (is_criticized or has_judgment) and has_hazard:
				tile.set_marked(true)
				DebugLog.info("FLAG", "[Scout] Criticized/Judgment: Jump Flag instantly marked")

				# ===== CONCENTRATION: Reveal 3x3 =====
				var has_concentration: bool = player.has_keychain("concentration")
				if has_concentration:
					_reveal_concentration_3x3(board, target_x, target_y, size)
					DebugLog.info("FLAG", "[Concentration] Revealed 3x3 around marked Jump Flag")

				# ===== PROGRESS CRITICKER (only for normal Criticized, not Judgment) =====
				if is_criticized and not has_judgment:
					var criticker = game_manager.criticker
					if criticker != null:
						var current_progress: int = player.get_criticker_progress()
						var goal: int = player.get_criticker_goal()
						var new_progress: int = criticker.mark_progress(current_progress, goal)
						player.set_criticker_progress(new_progress)

						if new_progress >= goal:
							player.set_criticized(false)
				return {"action": "marked", "x": target_x, "y": target_y, "texture": "jumpflag"}

			# ===== JUDGMENT: Wrong flag on empty tile =====
			if has_judgment and not has_hazard:
				if game_manager != null and game_manager.char_ctrl != null:
					game_manager.char_ctrl.hurt_character()
				tile.set_jumpflagged(false)
				player.increment_flags()

				# Oblivion: remove a marked hazard
				if player.has_keychain("oblivion"):
					remove_marked_hazard(board)

				DebugLog.info("FLAG", "[Scout] Judgment triggered on wrong flag")
				return {}

			return {"action": "placed", "x": target_x, "y": target_y, "texture": "jumpflag"}
		return {}

	# ===== JUMP =====
	if tile.is_jumpflagged():
		if jump_x >= 0 and jump_x < size and jump_y >= 0 and jump_y < size:
			player.set_pos_x(jump_x)
			player.set_pos_y(jump_y)
			return {"action": "jumped", "jumped": true, "x": jump_x, "y": jump_y}
		else:
			DebugLog.info("FLAG", "[Scout] Jump out of bounds, blocked")
			return {"jumped": false}

	return {"jumped": false}


# ===== SCOUT: Convert Jump Flags to Marked Jump Flags =====
# Returns the number of flags converted.
func convert_jump_flags_to_marked(board: Array) -> int:
	var converted_count: int = 0

	for i in range(board.size()):
		for j in range(board.size()):
			var tile = board[i][j]
			if tile.is_jumpflagged() and tile.get_hazardtype() != "none":
				tile.set_jumpflagged(true)
				tile.set_marked(true)
				converted_count += 1

	return converted_count


# ===== OBLIVION: Remove a random marked hazard =====
func remove_marked_hazard(board: Array) -> void:
	var marked_hazards: Array = []

	# Collect all marked hazards
	for i in range(board.size()):
		for j in range(board.size()):
			var tile = board[i][j]
			if tile.is_marked() and tile.get_hazardtype() != "none":
				marked_hazards.append({"x": i, "y": j, "tile": tile})

	if marked_hazards.is_empty():
		DebugLog.info("FLAG", "[Oblivion] No marked hazards to remove")
		return

	# Pick a random marked hazard
	var random_entry = marked_hazards[randi_range(0, marked_hazards.size() - 1)]

	# Remove the mark (marked hazards are unhideable while marked)
	random_entry["tile"].set_marked(false)
	if not random_entry["tile"].is_heat():
		random_entry["tile"].set_unhideable(false)

	# Also remove flag if present (cleanup)
	if random_entry["tile"].is_flagged():
		random_entry["tile"].set_flagged(false)

	DebugLog.info("FLAG", "[Oblivion] Removed mark at (%d, %d)" % [random_entry["x"], random_entry["y"]])


# ======================= INTERNAL HELPERS =======================

# Reveals the 3x3 area around the given coordinates, skipping tiles
# that have a hazard, pit, or spikes. Used by Concentration keychain.
func _reveal_concentration_3x3(board: Array, cx: int, cy: int, size: int) -> void:
	var directions: Array = [
		[-1,-1], [-1,0], [-1,1],
		[0,-1],  [0,0],  [0,1],
		[1,-1],  [1,0],  [1,1]
	]

	for d in directions:
		var nx: int = cx + d[0]
		var ny: int = cy + d[1]

		if nx >= 0 and nx < size and ny >= 0 and ny < size:
			var adjacent_tile = board[nx][ny]

			# Skip tiles with hazards (already visible)
			if adjacent_tile.get_hazardtype() != "none":
				continue

			# Skip pits and spikes (visual-only)
			var obstacle_type: String = adjacent_tile.get_obstacletype()
			if obstacle_type == "pit" or obstacle_type == "spikes" \
				or obstacle_type == "ice_spikes" or obstacle_type == "scrap_spikes":
				continue

			adjacent_tile.set_unhideable(true)
			adjacent_tile.set_hide(false)
