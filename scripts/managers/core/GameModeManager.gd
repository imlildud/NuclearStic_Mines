# ==============================================================
# ==================== GAME MODE MANAGER ========================
# ==============================================================
# Handles Legacy, Daily, and Custom mode logic.
#
# RESPONSIBILITIES:
# - Legacy/Hardcore victory progress saving (level + keychains).
# - Legacy/Hardcore next level preparation (rebuild board).
# - Legacy/Hardcore lose handling (clear progress, maybe save Stuffed).
# - Game over dispatch.
# - Custom mode randomization.
#
# NOTE: Sub-managers of GameManager are private (prefixed with `_`).
# Use the public getters: get_keychain_manager(),
# get_level_configurator(), get_reversion_manager(), etc.

extends RefCounted
class_name GameModeManager

var game_manager = null


func _init(gm = null) -> void:
	game_manager = gm


# ======================= LEGACY =======================

# Called when the player wins in Legacy (normal or Hardcore).
# Saves progress (level + keychains) WITHOUT rebuilding the board.
# Safe to call the moment the player wins, so that Home and Continue
# both behave correctly.
func save_legacy_victory_progress(game) -> void:
	DebugLog.info("FLOW", "legacy victory: saving progress level=%d hp=%d dead_pals=%d" % [
		game.current_level, game.player.get_hp(), game.player.get_dead_pals()
	])

	# Secret level codes: nothing is persisted (no run, no record, no points).
	if game.is_debug_level_run():
		game.current_level += 1
		DebugLog.info("FLOW", "debug victory: level advanced to %d (not saved)" % game.current_level)
		return

	var is_hardcore: bool = game.is_hardcore_enabled()
	var difficulty: String = game.get_legacy_difficulty()
	var run_id: String = SaveManager.get_active_legacy_run_id()
	var player = game.player
	var keychain_manager = game.get_keychain_manager()
	var played_level: int = game.current_level

	# The character that just played owns this victory's inventory.
	if run_id != "":
		SaveManager.set_active_legacy_character(player.get_type())
		# HP/AP are per character, so a Classic roster can keep different
		# health values. Hardcore also stores them in the run character.
		SaveManager.set_legacy_character_vitals(
			run_id, player.get_type(), player.get_hp(), player.get_ap(), player.get_sp()
		)

	if is_hardcore:
		# Save hardcore keychains and uses.
		keychain_manager.save_hardcore_keychains(player)

		# Save character and health (mirror + run for per-run restore).
		SaveManager.set_hardcore_character(player.get_type())
		SaveManager.set_hardcore_health(player.get_hp())
		if run_id != "":
			SaveManager.set_legacy_run_health(run_id, player.get_hp())

		game.current_level += 1
		SaveManager.set_hardcore_level(game.current_level)
	else:
		# Normal Legacy / Pacifist. Pacifist does not move the record and
		# stops at level 100: there is no endless mode for it.
		keychain_manager.save_legacy_keychains(player)
		if difficulty == "pacifist" and played_level >= DifficultyScaler.MAX_PACIFIST_LEVEL:
			game.current_level = DifficultyScaler.MAX_PACIFIST_LEVEL
			SaveManager.set_legacy_level(game.current_level, false)
			if run_id != "":
				SaveManager.complete_legacy_run(run_id)
			DebugLog.info("FLOW", "pacifist run complete at level %d" % game.current_level)
		else:
			game.current_level += 1
			SaveManager.set_legacy_level(game.current_level, difficulty != "pacifist")

	# Keep the Passport run (source of truth for the Continue list) in
	# sync with the session. No-op outside a Passport run.
	SaveManager.record_active_legacy_run_progress(game.current_level, player.get_type())

	DebugLog.info("FLOW", "legacy level advanced to %d" % game.current_level)


# Leaving an alive Legacy session to the menu (pause exit, Home, Back).
# Saves only the per-character HP/AP: keychains still persist on
# victory/death, so quitting cannot be used to keep mid-level pickups.
func save_legacy_character_vitals(game) -> void:
	if game.config.get("mode") != "legacy" or game.is_debug_level_run():
		return
	var run_id: String = SaveManager.get_active_legacy_run_id()
	if run_id == "":
		return
	var player = game.player
	if player == null or not player.is_alive():
		return
	var difficulty: String = game.get_legacy_difficulty()
	if difficulty != "classic" and difficulty != "hardcore":
		return
	SaveManager.set_active_legacy_character(player.get_type())
	SaveManager.set_legacy_character_vitals(
		run_id, player.get_type(), player.get_hp(), player.get_ap(), player.get_sp()
	)
	if difficulty == "hardcore":
		SaveManager.set_hardcore_health(player.get_hp())
		SaveManager.set_legacy_run_health(run_id, player.get_hp())


# Called when the player presses "Continue" on the scoreboard.
# Rebuilds the player, board, controllers, and config for the new level.
func prepare_next_level(game) -> void:
	var is_hardcore: bool = game.is_hardcore_enabled()
	var difficulty: String = game.get_legacy_difficulty()
	var config: Dictionary = game.config
	var keychain_manager = game.get_keychain_manager()
	var display_level: int = game.current_level
	var logical_level: int = DifficultyScaler.get_logical_level(display_level)
	var run_id: String = str(config.get("run_id", ""))

	DebugLog.section("FLOW", "prepare_next_level")
	DebugLog.info("FLOW", "start level=%d logical=%d hardcore=%s" % [
		display_level, logical_level, str(is_hardcore)
	])

	# Update config for the new level. The zone comes from the display
	# level (circuits/endless) so the wallpaper, music and tile textures
	# swap as soon as Continue rebuilds the board.
	config["level"] = display_level
	config["zone"] = DifficultyScaler.get_zone_by_level(display_level, run_id)
	if is_hardcore:
		config["goals"] = 5
		config["size"] = 12 + logical_level
		config["hazards"] = 5 + logical_level
		config["obstacles"] = 10 + logical_level
	else:
		config["size"] = logical_level
		config["hazards"] = logical_level
		config["obstacles"] = logical_level
		config["pals"] = DifficultyScaler.get_pal_count(logical_level)

	# Re-roll seed if one was set.
	if config.get("seed", null) != null:
		config["seed"] = randi_range(1, 999999999)

	# Recreate player (preserve type and vitals for the running mode).
	var current_type: String = game.player.get_type()
	var current_hp: int = game.player.get_hp()
	var current_ap: int = game.player.get_ap()
	var current_sp: int = game.player.get_sp()
	game.player = CharacterFactory.create_character(current_type)
	if is_hardcore or difficulty == "classic":
		# HP/AP/SP survive between levels. SP is a shield and a
		# consumable resource (Softance), so losing it every level
		# would silently erase the player's kit.
		game.player.set_hp(current_hp)
		game.player.set_ap(current_ap)
		game.player.set_sp(current_sp)

	# Load keychains into the new player.
	if is_hardcore:
		keychain_manager.load_hardcore_keychains(game.player)
	else:
		keychain_manager.load_legacy_keychains(game.player)

	# Recreate controllers. Free the previous CharacterController first
	# or every Continue leaves another one listening to turns under the
	# autoload. `set_char_controller` fires the signal Game listens to.
	game.dispose_node(game.char_ctrl)
	game.board_ctrl = BoardController.new(game.player)
	var controller = CharacterController.new(game.player, game.board_ctrl, game)
	game.set_char_controller(controller)
	game.add_child(controller)

	# The scoreboard for this level must use this level, not the next.
	game.last_played_level = game.current_level

	# Reconfigure the level.
	var level_configurator = game.get_level_configurator()
	level_configurator.configure(game)

	# Recreate spikes.
	if game.spike_controller != null:
		game.spike_controller.destroy()
	game.spike_controller = SpikeController.new(game)
	game.spike_controller.register_spikes(game.board)

	if game.has_method("get_geyser_controller") and game.get_geyser_controller() != null:
		game.get_geyser_controller().setup_board(game.board)
	if game.has_method("get_chimney_controller") and game.get_chimney_controller() != null:
		game.get_chimney_controller().setup_board(game.board)
	if game.has_method("get_blamer_controller") and game.get_blamer_controller() != null:
		game.get_blamer_controller().setup_board(game.board)
	if game.has_method("get_smoker_controller") and game.get_smoker_controller() != null:
		game.get_smoker_controller().setup_board(game.board)
	if game.has_method("get_heavy_smoke_controller") and game.get_heavy_smoke_controller() != null:
		game.get_heavy_smoke_controller().setup_board(game.board)
	if game.has_method("get_oil_controller") and game.get_oil_controller() != null:
		game.get_oil_controller().setup_board(game.board)

	game.turn_manager.reset()
	game.set_player_flags_from_board()
	game.game_input_locked = false

	DebugLog.info("FLOW", "level ready: level=%d hp=%d flags=%d" % [
		game.current_level, game.player.get_hp(), game.player.get_flags()
	])


# Called when the player loses in Legacy.
# Pacifist keeps everything; Classic loses the character (and its kit)
# but not the level, and loses the whole run when the last character
# dies; Hardcore loses the whole run.
func handle_legacy_lose(game) -> void:
	DebugLog.info("FLOW", "legacy lose: current_level=%d saved_level=%d" % [
		game.current_level, SaveManager.get_legacy_level()
	])

	# Debug level runs are throwaway: no run is deleted and the save
	# (levels, records, keychains) stays exactly as it was.
	if game.is_debug_level_run():
		DebugLog.info("FLOW", "debug lose: save untouched")
		return

	var difficulty: String = game.get_legacy_difficulty()
	var run_id: String = SaveManager.get_active_legacy_run_id()
	var player = game.player
	var keychain_manager = game.get_keychain_manager()

	# No active Passport run: keep the old reset behaviour. Normal play
	# always comes through the Passport, so this is only a safety net.
	if run_id == "":
		_handle_legacy_lose_without_run(game, game.is_hardcore_enabled())
		return

	# The character that just died owns this session's inventory.
	SaveManager.set_active_legacy_character(player.get_type())

	match difficulty:
		"pacifist":
			# No keychain loss and no level reset. Persist what was
			# picked up in this level so death does not eat it.
			keychain_manager.save_legacy_keychains(player)
			SaveManager.touch_legacy_run(run_id)
			DebugLog.info("FLOW", "pacifist death: run kept at level %d" % game.current_level)

		"classic":
			SaveManager.mark_legacy_character_dead(run_id, player.get_type())
			var alive: Array = SaveManager.get_legacy_alive_characters(run_id)
			if alive.is_empty():
				# Last character: the run is lost. Delete it instead of
				# reviving the roster at level 1, and do not hand it back
				# to the menu (there is nothing left to continue).
				SaveManager.delete_legacy_run(run_id)
				game.current_level = 1
				SaveManager.clear_legacy_progress()
				DebugLog.info("FLOW", "classic run lost: no characters left, run deleted")
			else:
				# Stuffed: save the other keychains for the survivors.
				if player.has_keychain("stuffed"):
					var keychains_to_save: Array = []
					for id in player.inventory:
						if id != "stuffed":
							keychains_to_save.append(id)
					if not keychains_to_save.is_empty():
						SaveManager.set_run_stuffed_keychains(run_id, keychains_to_save)
						DebugLog.info("FLOW", "stuffed classic saved: %s" % str(keychains_to_save))

				DebugLog.info("FLOW", "classic death: %s dead, level kept at %d" % [
					player.get_type(), game.current_level
				])
				# Back on the menu, reopen this run's punchcard so the
				# player can continue with the next living character.
				SaveManager.request_legacy_run_launch(run_id)

		"hardcore":
			# Dying with the chosen character loses the whole run.
			SaveManager.delete_legacy_run(run_id)
			game.current_level = 1
			SaveManager.clear_hardcore_all()
			SaveManager.clear_hardcore_progress()
			DebugLog.info("FLOW", "hardcore death: run deleted")

		_:
			_handle_legacy_lose_without_run(game, game.is_hardcore_enabled())

	DebugLog.info("FLOW", "legacy lose done: current_level=%d saved_level=%d" % [
		game.current_level, SaveManager.get_legacy_level()
	])


# Safety net for a Legacy session without a Passport run.
func _handle_legacy_lose_without_run(game, is_hardcore: bool) -> void:
	DebugLog.warn("FLOW", "legacy loss without an active Passport run")
	game.current_level = 1
	if is_hardcore:
		SaveManager.clear_hardcore_all()
		SaveManager.clear_hardcore_progress()
	else:
		SaveManager.clear_legacy_progress()


# ======================= GENERIC =======================

# Called by GameManager.handle_game_over.
# Dispatches to mode-specific lose logic.
func handle_game_over(game) -> void:
	if game.config.get("mode") == "legacy":
		handle_legacy_lose(game)


# ======================= RANDOMIZE =======================

# Randomizes the config for a new Custom game and restarts.
func randomize_new_game(game) -> void:
	if game.config.get("mode") != "custom":
		return

	var new_seed: int = randi_range(1, 999999999)
	var random: Callable = game.create_seeded_random(new_seed)

	var chars: Array = ["chef", "mosquito", "mommy", "scout"]
	var character: String = chars[floori(random.call() * chars.size())]

	var sizes: Array = [8, 12, 16, 20, 24]
	var size: int = sizes[floori(random.call() * sizes.size())]

	var hazards_list: Array = [1, 5, 8, 12, 20, 30]
	var hazards: int = hazards_list[floori(random.call() * hazards_list.size())]

	var obstacles_list: Array = [1, 3, 5, 10, 15, 30]
	var obstacles: int = obstacles_list[floori(random.call() * obstacles_list.size())]

	var goals: int = floori(random.call() * 5.0) + 1

	game.config["seed"] = new_seed
	game.config["character"] = character
	game.config["size"] = size
	game.config["hazards"] = hazards
	game.config["obstacles"] = obstacles
	game.config["goals"] = goals

	DebugLog.info("FLOW", "custom randomize: seed=%d character=%s size=%d hazards=%d obstacles=%d goals=%d" % [
		new_seed, character, size, hazards, obstacles, goals
	])

	if game.spike_controller != null:
		game.spike_controller.destroy()
	game.spike_controller = SpikeController.new(game)
	game.spike_controller.register_spikes(game.board)
	game.turn_manager.reset()

	game.get_tree().call_group("scoreboard_overlay", "close")
	game.start_game(game.config)
