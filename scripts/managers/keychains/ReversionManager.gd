# ==============================================================
# ==================== REVERSION MANAGER =======================
# ==============================================================
# Handles save state, rewind effect, and reversion logic.

extends RefCounted
class_name ReversionManager

const SCENE_TRANSITION_SCRIPT := "res://scripts/interface/transitions/SceneTransition.gd"

# ======================= STATE =======================

var game_manager = null
var is_rewinding: bool = false
var saved_state: Dictionary = {}


func _init(gm = null) -> void:
	game_manager = gm


# ======================= USES =======================

# Returns the maximum number of uses for the Reversion keychain.
func get_max_uses() -> int:
	return 3


# Returns the remaining uses for the given player.
func get_uses(player) -> int:
	return player.get_keychain_uses("reversion")


# Returns true if the player still has uses left (or Pact can pay).
func has_uses(player) -> bool:
	if get_uses(player) > 0:
		return true
	# Pact keeps Reversion usable at 0 uses by paying 1 HP, but only
	# while the player can actually pay. This also stops
	# auto_activate_on_death() from rewinding for free at 0 HP.
	return player.has_keychain("reversion") and player.has_keychain("pact") and player.get_hp() > 1


# ======================= SAVE STATE =======================

# Saves a complete snapshot of the player and the board.
# This is what fixes the rescued/remaining desync.
func save_state() -> void:
	var board: Array = game_manager.get_board()
	var player = game_manager.get_player()

	# --- Board snapshot: deep copy of every TileModel ---
	var board_snapshot: Array = []
	for i in range(board.size()):
		var row: Array = []
		for j in range(board.size()):
			row.append(_copy_tile(board[i][j]))
		board_snapshot.append(row)

	# --- Player snapshot ---
	var reversion_uses: int = player.get_keychain_uses("reversion")

	saved_state = {
		# Board (full deep copy)
		"board": board_snapshot,

		# Player position and stats
		"player_pos_x": player.get_pos_x(),
		"player_pos_y": player.get_pos_y(),
		"player_hp": player.get_hp(),
		"player_limit_hp": player.limithp,
		"player_broken_hp": player.get_broken_hp(),
		"player_effects": player.get_effects().duplicate(true),
		"player_ap": player.get_ap(),
		"player_sp": player.get_sp(),
		"player_flags": player.get_flags(),
		"player_force": player.get_base_force(),
		"player_rescued": player.get_rescued(),
		"player_total_rescued": player.get_total_rescued(),
		"player_damage_taken": player.get_damage_taken(),
		"player_dead_pals": player.get_dead_pals(),
		"player_failed_flags": player.get_failed_flags(),
		"player_failed_jump_flags": player.get_failed_jump_flags(),
		"player_criticized": player.is_criticized(),
		"player_criticker_goal": player.get_criticker_goal(),
		"player_criticker_progress": player.get_criticker_progress(),
		"player_regen": player.is_regen(),
		"player_alive": player.is_alive(),
		"player_keychain_uses": player.keychain_uses.duplicate(true),

		# Mission progress (the fix)
		"remaining_pals": game_manager.char_ctrl.get_remaining_pals(),
		"total_pals": game_manager.char_ctrl.get_total_pals(),

		# Reversion uses (after spending this one). Pact keeps it at 0
		# instead of going negative.
		"reversion_uses": maxi(0, reversion_uses - 1)
	}
	if game_manager.has_method("get_blamer_controller") and game_manager.get_blamer_controller() != null:
		saved_state["blamer"] = game_manager.get_blamer_controller().get_snapshot()
	if game_manager.has_method("get_smoker_controller") and game_manager.get_smoker_controller() != null:
		saved_state["smoker"] = game_manager.get_smoker_controller().get_snapshot()
	if game_manager.has_method("get_heavy_smoke_controller") and game_manager.get_heavy_smoke_controller() != null:
		saved_state["heavy_smoke"] = game_manager.get_heavy_smoke_controller().get_snapshot()
	if game_manager.has_method("get_oil_controller") and game_manager.get_oil_controller() != null:
		saved_state["oil"] = game_manager.get_oil_controller().get_snapshot()

	DebugLog.info("REVERSION", "[Reversion] State saved - rescued: %d, remaining_pals: %d, hp: %d" % [
		player.get_rescued(), saved_state["remaining_pals"], player.get_hp()
	])


# Creates a shallow copy of a TileModel.
# TileModel only contains value types (bool, int, String, Array, Dictionary),
# so a shallow field-by-field copy is enough.
func _copy_tile(tile) -> TileModel:
	var copy := TileModel.new()
	copy.hide = tile.hide
	copy.unhideable = tile.unhideable
	copy.start = tile.start
	copy.flaggoal = tile.flaggoal
	copy.pal_alive = tile.pal_alive
	copy.pal_type = tile.pal_type
	copy.secure = tile.secure
	copy.securehidden = tile.securehidden
	copy.flagged = tile.flagged
	copy.jumpflagged = tile.jumpflagged
	copy.marked = tile.marked
	copy.treasure = tile.treasure
	copy.clot = tile.clot
	copy.memory_marker = tile.memory_marker
	copy.height = tile.height
	copy.obstacletype = tile.obstacletype
	copy.spike_state = tile.spike_state
	copy.fragile_ice_strength = tile.fragile_ice_strength
	copy.fragile_ice_stealth_bonus = tile.fragile_ice_stealth_bonus
	copy.fuel = tile.fuel
	copy.oil_barrel_owner = tile.oil_barrel_owner
	copy.heat = tile.heat
	copy.chimney_state = tile.chimney_state
	copy.hazardcount = tile.hazardcount
	copy.smoke = tile.smoke
	copy.heavy_smoke = tile.heavy_smoke
	copy.heavy_hotsmoke = tile.heavy_hotsmoke
	copy.flammable = tile.flammable
	copy.smoke_cleared = tile.smoke_cleared
	copy.cleared_smoke = tile.cleared_smoke
	copy.cleared_heavy_smoke = tile.cleared_heavy_smoke
	copy.cleared_heavy_hotsmoke = tile.cleared_heavy_hotsmoke
	copy.cleared_geyser_smoke = tile.cleared_geyser_smoke
	copy.geyser_state = tile.geyser_state
	copy.geyser_smoke = tile.geyser_smoke
	copy.damageratio = tile.damageratio
	copy.damageratio_kind = tile.damageratio_kind
	copy.detectionratio = tile.detectionratio
	copy.hazardtype = tile.hazardtype
	copy.hazardlive = tile.hazardlive
	return copy


# ======================= RESTORE STATE =======================

# Restores the player, board, and mission progress from the snapshot.
# Returns true on success.
func restore_state() -> bool:
	if saved_state.is_empty():
		push_warning("[Reversion] No state to restore")
		return false

	var player = game_manager.get_player()

	# --- 1. Restore the board IN PLACE (FIX) ---
	# TileRenderer keeps a reference to this same Array (set_board does
	# board = new_board) and Game._reversion() only calls refresh(), so
	# assigning a brand-new Array would leave the renderer drawing the
	# OLD board. Mutating the existing Array keeps every holder in sync.
	var board: Array = game_manager.board
	board.clear()
	for i in range(saved_state["board"].size()):
		var row: Array = []
		for j in range(saved_state["board"].size()):
			row.append(_copy_tile(saved_state["board"][i][j]))
		board.append(row)

	# --- 2. Restore the player ---
	# Rewind returns the player to the start tile, NOT to the snapshot position. The snapshot
	# position is kept in saved_state only as a fallback.
	if game_manager.char_ctrl != null:
		game_manager.char_ctrl.get_start_coords(game_manager.board)
	else:
		player.set_pos_x(saved_state["player_pos_x"])
		player.set_pos_y(saved_state["player_pos_y"])

	# Clear any current effect first: a poisoned player blocks healing,
	# so restoring HP must not depend on the post-hit effects.
	if player.has_method("clear_effects"):
		player.clear_effects()

	if saved_state.has("player_limit_hp"):
		player.set_limit_hp(int(saved_state.get("player_limit_hp", player.limithp)))
	if saved_state.has("player_broken_hp") and player.has_method("set_broken_hp"):
		player.set_broken_hp(int(saved_state.get("player_broken_hp", 0)))
	player.set_hp(maxi(1, saved_state["player_hp"]))
	player.set_ap(saved_state["player_ap"])
	player.set_sp(int(saved_state.get("player_sp", 0)))
	player.set_flags(saved_state["player_flags"])
	player.set_force(saved_state["player_force"])
	player.set_rescued(saved_state["player_rescued"])
	player.total_rescued = saved_state["player_total_rescued"]
	player.set_damage_taken(saved_state["player_damage_taken"])
	player.set_dead_pals(saved_state["player_dead_pals"])
	player.set_failed_flags(saved_state["player_failed_flags"])
	player.set_failed_jump_flags(saved_state["player_failed_jump_flags"])
	player.set_criticized(saved_state["player_criticized"])
	player.set_criticker_goal(saved_state["player_criticker_goal"])
	player.set_criticker_progress(saved_state["player_criticker_progress"])
	player.set_regen(saved_state["player_regen"])
	player.set_alive(saved_state["player_alive"])
	if saved_state.has("player_effects") and player.has_method("set_effects"):
		player.set_effects(saved_state.get("player_effects", []).duplicate(true))
	player.keychain_uses = saved_state["player_keychain_uses"].duplicate(true)
	player.sync_keychain_uses()

	if player.has_keychain("reversion"):
		player.set_active_keychain_uses("reversion", saved_state["reversion_uses"])

	# Rewind discards the carried state (including Ru's patience clock)
	# so an old timer cannot return Ru later or decrement rescued.
	if player.has_method("remove_effect"):
		player.remove_effect("patience")
	if game_manager.has_method("get_patience_effect"):
		var patience = game_manager.get_patience_effect()
		if patience != null:
			patience.cancel(false)

	# --- 3. Restore mission progress (the fix) ---
	game_manager.char_ctrl.restore_pals(saved_state["remaining_pals"], saved_state["total_pals"])

	# Re-adopt the restored geyser phases/radii and timers.
	if game_manager.has_method("get_geyser_controller"):
		var geyser_controller = game_manager.get_geyser_controller()
		if geyser_controller != null:
			geyser_controller.restore_board(game_manager.board)

	# Re-adopt the restored chimney phases/radii and timers.
	if game_manager.has_method("get_chimney_controller"):
		var chimney_controller = game_manager.get_chimney_controller()
		if chimney_controller != null:
			chimney_controller.restore_board(game_manager.board)

	# Restore the Blamer accusation/clots from the same snapshot.
	if game_manager.has_method("get_blamer_controller"):
		var blamer_controller = game_manager.get_blamer_controller()
		if blamer_controller != null:
			var blamer_state = saved_state.get("blamer", {})
			if blamer_state is Dictionary:
				blamer_controller.restore_snapshot(blamer_state, game_manager.board)

	# Restore the Smoker attachment/patience/smoke progress snapshot.
	if game_manager.has_method("get_smoker_controller"):
		var smoker_controller = game_manager.get_smoker_controller()
		if smoker_controller != null:
			var smoker_state = saved_state.get("smoker", {})
			if smoker_state is Dictionary:
				smoker_controller.restore_snapshot(smoker_state, game_manager.board)

	# Restore oxygen, blindness and the fullscreen smoke overlay.
	if game_manager.has_method("get_heavy_smoke_controller") and game_manager.get_heavy_smoke_controller() != null:
		var smoke_controller = game_manager.get_heavy_smoke_controller()
		if smoke_controller.has_method("restore_snapshot"):
			var smoke_state = saved_state.get("heavy_smoke", {})
			if smoke_state is Dictionary:
				smoke_controller.restore_snapshot(smoke_state, game_manager.board)

	# Restore oil fuel/combustion phases.
	if game_manager.has_method("get_oil_controller") and game_manager.get_oil_controller() != null:
		var oil_controller = game_manager.get_oil_controller()
		if oil_controller.has_method("restore_snapshot"):
			var oil_state = saved_state.get("oil", {})
			if oil_state is Dictionary:
				oil_controller.restore_snapshot(oil_state, game_manager.board)

	DebugLog.info("REVERSION", "[Reversion] State restored - rescued: %d, remaining_pals: %d, hp: %d" % [
		player.get_rescued(), saved_state["remaining_pals"], player.get_hp()
	])
	return true


# ======================= ACTIVATE REVERSION =======================

# Activates Reversion: saves the current state, spends a use,
# and restores the snapshot without regenerating the board.
# Returns true if it activated.
func activate() -> bool:
	var game = game_manager
	var player = game.get_player()

	if not player.has_keychain("reversion") or not has_uses(player):
		DebugLog.info("REVERSION", "[Reversion] Not available (no keychain or no uses left)")
		return false

	if is_rewinding:
		DebugLog.info("REVERSION", "[Reversion] Already rewinding")
		return false

	# Pact: at 0 uses the rewind is paid with 1 HP. Pay before the
	# snapshot so the restored HP already includes the cost.
	var pact_fuel: bool = get_uses(player) <= 0
	if pact_fuel:
		var char_ctrl = game.get("char_ctrl")
		if char_ctrl == null or not char_ctrl.has_method("pay_pact_fuel") or not char_ctrl.pay_pact_fuel():
			DebugLog.info("REVERSION", "[Reversion] Pact could not pay the use")
			return false

	is_rewinding = true

	# ===== 1. SAVE STATE (full snapshot) =====
	save_state()

	# ===== 2. SPEND USE =====
	if not pact_fuel:
		player.use_keychain("reversion")

	# ===== 3. CIRCLE TRANSITION (rewind) =====
	# The restore happens with the circle fully closed (hidden), not
	# now: the circle closes, the world is restored, then it opens into
	# the restored present. Same proven circle transition as the menu,
	# no extra shader. Input stays locked until the transition ends,
	# so no move can land on the pre-restore board mid-transition.
	game_manager.game_input_locked = true
	# Rewind clears any damage effect still on screen (the mine
	# blur/dark): going back in time means the hit never happened.
	var fx = game_manager.get_damage_effects()
	if fx != null:
		fx.reset_effects()
	if AudioManager != null:
		AudioManager.play_rewind_sfx()
	var transition_script = load(SCENE_TRANSITION_SCRIPT)
	if transition_script != null:
		var transition = transition_script.new()
		transition.transition_finished.connect(_on_rewind_finished, CONNECT_ONE_SHOT)
		game_manager.get_tree().root.add_child(transition)
		transition.transition_in_place(Callable(self, "_on_rewind_peak"))
	else:
		push_error("[Reversion] SceneTransition script not found at " + SCENE_TRANSITION_SCRIPT)
		_on_rewind_peak()
		_on_rewind_finished()
	DebugLog.info("REVERSION", "[Reversion] Rewind started")
	return true


# Runs with the circle fully closed (hidden): restores the snapshot,
# re-syncs vision/UI, and tells the Game scene to re-sync the board and
# snap the camera to the start tile.
func _on_rewind_peak() -> void:
	var game = game_manager
	var player = game.get_player()
	var ok: bool = restore_state()
	if not ok:
		return
	game.board_ctrl.update_vision(game.board, player)
	game.board_ctrl.update_vision_around_player(game.board, player)

	game.update_flag_ui()
	game.get_flag_mode_manager().update_swamp_button_ui()
	update_button_ui()

	# v2: tell the Game scene the rewind happened, so it can re-sync the
	# board and snap the camera to the start tile. This also covers the
	# auto-activate-on-death path, where Game._reversion() never runs.
	if game_manager.has_signal("reversion_activated"):
		game_manager.reversion_activated.emit()
	DebugLog.info("REVERSION", "[Reversion] State restored at rewind peak")


# Runs when the circle transition ends: unlocks input and allows the
# next rewind. The transition node is a child of the tree root, so it
# survives scene changes and this always runs.
func _on_rewind_finished() -> void:
	# Reversion can't be equipped in the tutorial, so unlocking here
	# can't break the tutorial's own input lock.
	game_manager.game_input_locked = false
	is_rewinding = false
	DebugLog.info("REVERSION", "[Reversion] Rewind complete")


# ======================= AUTO ACTIVATE ON DEATH =======================

# Called when the player dies: if they have Reversion with uses left,
# activates it to prevent the death.
func auto_activate_on_death() -> bool:
	var game = game_manager
	var player = game.get_player()

	if not player.has_keychain("reversion") or not has_uses(player):
		return false

	DebugLog.info("REVERSION", "[Reversion] Auto-activating on death")
	return activate()


# ======================= UI BUTTON =======================

# Emits the button state. The UI scene listens and updates the icon.
func update_button_ui() -> void:
	var player = game_manager.get_player()
	if player == null:
		_emit_button_state("disabled", "Reversion (not available)")
		return

	var has_reversion: bool = player.has_keychain("reversion")
	var uses: int = get_uses(player)
	var has_uses_left: bool = has_uses(player)

	if has_reversion and has_uses_left:
		var label: String = "Reversion (%d uses left)" % uses
		if uses <= 0:
			label = "Reversion (Pact: 1 HP per use)"
		_emit_button_state("active", label)
	elif has_reversion and not has_uses_left:
		_emit_button_state("disabled", "Reversion (no uses left)")
	else:
		_emit_button_state("disabled", "Reversion (not available)")


# Emits the button state to the UI.
func _emit_button_state(state_class: String, tooltip: String) -> void:
	# The UI scene connects to this signal.
	if game_manager.has_signal("reversion_button_state_changed"):
		game_manager.reversion_button_state_changed.emit(state_class, tooltip)


# ======================= KEYBOARD SHORTCUT =======================

# Handles the "R" key press to activate Reversion.
func handle_key_press(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo:
		if event.keycode == KEY_R:
			activate()
