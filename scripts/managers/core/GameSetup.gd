# ==============================================================
# ========================= GAME SETUP =========================
# ==============================================================
# Owns starting a new game: it builds everything a match needs,
# in order — config and level, player, board, controllers, level
# configuration, bundles, keychains, spikes, criticker, vision,
# tutorial, level-start modal and Discord presence.
#
# It operates on the GameManager that owns it (passed in _init):
# it creates the manager's per-match objects and assigns them to
# the manager's state. GameManager keeps a thin delegator so
# existing callers do not change.

extends RefCounted
class_name GameSetup

# ======================= STATE =======================

var _manager = null   # GameManager (the autoload that owns this)


# ======================= SETUP =======================

func _init(manager) -> void:
	_manager = manager


# ======================= START GAME =======================

# Starts a new game with the given configuration.
# The build up to the first `await` is synchronous (config, player,
# board, controllers, level), which is why Game._ready() can use the
# board immediately after calling this. After that it awaits the
# criticker init and the level-start modal.
func start_game(cfg: Dictionary) -> void:
	DebugLog.section("SETUP", "start_game")
	DebugLog.info("SETUP", "incoming config: %s" % _describe_config(cfg))
	# A new level discards the previous player: clear any Power buff so
	# the audio is not left sped up and the old player is not touched.
	_manager.get_power_effect().reset_session()
	_manager.get_ignorance_effect().reset_session()
	_manager.get_patience_effect().reset_session()
	var is_hardcore: bool = _setup_config(cfg)
	_setup_player()
	_setup_board_controller()
	_setup_controllers()
	_setup_level()
	_setup_bundles()
	_setup_keychains(is_hardcore)
	_setup_keychain_passives()
	_setup_spikes()
	_setup_geysers()
	_setup_chimneys()
	_setup_blamer()
	_setup_smoker()
	_setup_heavy_smoke()
	_setup_oil()
	await _setup_criticker()
	_setup_vision()
	_setup_tutorial()

	# Show level start modal (skipped for tutorial)
	if _manager.config.get("mode") != "tutorial":
		await _manager._show_level_start_modal()

	_setup_discord()
	_manager.game_input_locked = false
	var board_side: int = _manager.board.size() if not _manager.board.is_empty() else 0
	DebugLog.info("SETUP", "session ready: level=%d board=%dx%d zone=%s" % [
		_manager.current_level,
		board_side,
		board_side,
		str(_manager.config.get("zone"))
	])


# One-line description of the config used in the start log.
# Keeps the startup output in the same [NSM] format as the rest.
func _describe_config(cfg: Dictionary) -> String:
	return "mode=%s seed=%s level=%s character=%s size=%s hazards=%s obstacles=%s pals=%s zone=%s" % [
		str(cfg.get("mode")),
		str(cfg.get("seed")),
		str(cfg.get("level")),
		str(cfg.get("character")),
		str(cfg.get("size")),
		str(cfg.get("hazards")),
		str(cfg.get("obstacles")),
		str(cfg.get("pals")),
		str(cfg.get("zone"))
	]


# ======================= PHASES =======================

# Config and level: which save the level comes from, clamped to >= 1.
# Returns whether this is a Hardcore Legacy run.
func _setup_config(cfg: Dictionary) -> bool:
	_manager.config = cfg
	_manager.game_input_locked = false

	var is_hardcore: bool = _manager.is_hardcore_enabled() and _manager.config.get("mode") == "legacy"

	if _manager.is_debug_level_run():
		# Secret level codes: start exactly at the requested display
		# level without reading or writing the save.
		_manager.current_level = maxi(int(cfg.get("level", 1)), 1)
	else:
		if is_hardcore:
			_manager.current_level = SaveManager.get_hardcore_level()
		else:
			_manager.current_level = SaveManager.get_legacy_level()

		# Safety: current_level must be at least 1.
		if _manager.current_level < 1:
			_manager.current_level = 1
			if is_hardcore:
				SaveManager.set_hardcore_level(1)
			else:
				SaveManager.set_legacy_level(1)

	# The session starts on this level; the scoreboard will use it if
	# the level advances before the score is shown (Legacy).
	_manager.last_played_level = _manager.current_level

	DebugLog.info("SETUP", "saved state: legacy_level=%d hardcore_level=%d total=%d hardcore_total=%d tutorial=%s" % [
		SaveManager.get_legacy_level(),
		SaveManager.get_hardcore_level(),
		SaveManager.get_total_points(),
		SaveManager.get_hardcore_total_points(),
		str(SaveManager.is_tutorial_completed())
	])

	DebugLog.info("SETUP", "config: mode=%s hardcore=%s level=%d" % [
		str(_manager.config.get("mode")), str(is_hardcore), _manager.current_level
	])
	return is_hardcore


# Player: created from the chosen character, dead pals reset.
func _setup_player() -> void:
	_manager.player = CharacterFactory.create_character(_manager.config.get("character", "chef"))
	_manager.player.reset_dead_pals()
	_manager.turn_manager.reset()


# Board controller — depends on mode.
func _setup_board_controller() -> void:
	match _manager.config.get("mode", "legacy"):
		"tutorial":
			_manager.board_ctrl = TutorialController.new(_manager.player)
		"test":
			var test_zone: String = str(_manager.config.get("zone", ""))
			match test_zone:
				"desert":
					_manager.board_ctrl = DesertTestController.new(_manager.player)
				"snow":
					_manager.board_ctrl = SnowTestController.new(_manager.player)
				"scrapland":
					_manager.board_ctrl = ScraplandTestController.new(_manager.player)
				_:
					_manager.board_ctrl = TestController.new(_manager.player)
			DebugLog.info("SETUP", "test mode board controller (%s)" % test_zone)
		_:
			_manager.board_ctrl = BoardController.new(_manager.player)


# Character controller and scoreboard.
# A new game can start on top of a previous session (Custom retry,
# new run), so free the old Nodes first: otherwise they stack under
# the autoload and keep receiving signals.
func _setup_controllers() -> void:
	_manager.dispose_node(_manager.char_ctrl)
	_manager.dispose_node(_manager.scoreboard)
	_manager.scoreboard = null

	var controller = CharacterController.new(_manager.player, _manager.board_ctrl, _manager)
	_manager.set_char_controller(controller)
	_manager.add_child(controller)

	_manager.scoreboard = ScoreboardManager.new(_manager)
	_manager.add_child(_manager.scoreboard)
	DebugLog.info("SETUP", "controllers ready")


# Configure level (difficulty, hazards, etc.).
func _setup_level() -> void:
	_manager.get_level_configurator().configure(_manager)


# Bundle system.
func _setup_bundles() -> void:
	_manager.bundle_manager = BundleManager.new(_manager, _manager.get_locale_manager())
	_manager.bundle_ui_manager = BundleUIManager.new(_manager, _manager.bundle_manager, AudioManager)
	_manager.bundle_ui_manager.set_locale_manager(_manager.get_locale_manager())
	_manager.keychain_ui_manager = KeychainUIManager.new(_manager, AudioManager)
	_manager.keychain_ui_manager.set_locale_manager(_manager.get_locale_manager())


# Load keychains depending on mode.
func _setup_keychains(is_hardcore: bool) -> void:
	# Debug level runs are throwaway: never load a real run's kit.
	if _manager.is_debug_level_run():
		KeychainConfig.init_keychain_uses_for_player(_manager.player)
		return

	match _manager.config.get("mode", "legacy"):
		"legacy":
			if is_hardcore:
				_manager.get_keychain_manager().load_hardcore_keychains(_manager.player)
				var saved_char = SaveManager.get_hardcore_character()
				var saved_health = SaveManager.get_hardcore_health()
				# -1 means "no saved health" (new run). Only restore a real value.
				if saved_char != null and saved_char == _manager.config.get("character") and saved_health != null and saved_health >= 0:
					_manager.player.set_hp(saved_health)
					DebugLog.info("SETUP", "hardcore health restored: %d" % saved_health)
				# The run keeps the character's AP/SP (and HP when the
				# run state has it) on top of the Hardcore mirrors.
				_restore_run_vitals(_manager.player)
			else:
				_manager.get_keychain_manager().load_legacy_keychains(_manager.player)
				if SaveManager.get_active_legacy_difficulty() == "classic":
					_restore_run_vitals(_manager.player)

		"daily":
			var daily_seed: int = _manager.config.get("seed", Time.get_ticks_msec())
			_manager.get_keychain_manager().give_daily_keychains(_manager.bundle_manager, _manager.player, daily_seed)
			KeychainConfig.init_keychain_uses_for_player(_manager.player)

		"custom":
			_manager.get_keychain_manager().load_custom_keychains(SaveManager, _manager.player)
			KeychainConfig.init_keychain_uses_for_player(_manager.player)


# Restores the HP/AP/SP that this run character had when it last
# played. A character that never played keeps the factory stats.
func _restore_run_vitals(player) -> void:
	var run_id: String = SaveManager.get_active_legacy_run_id()
	if run_id == "":
		return
	var character: String = player.get_type()
	var vitals: Dictionary = SaveManager.get_legacy_character_vitals(run_id, character)
	var health: int = int(vitals.get("health", -1))
	var armor: int = int(vitals.get("armor", -1))
	var soft: int = int(vitals.get("soft", -1))
	if health > 0:
		player.set_hp(health)
	if armor >= 0:
		player.set_ap(armor)
	if soft >= 0:
		player.set_sp(soft)
	DebugLog.info("SETUP", "run vitals restored: %s hp=%d ap=%d sp=%d" % [
		character, player.get_hp(), player.get_ap(), player.get_sp()
	])


# Apply keychain passive effects and refresh the keychain buttons.
func _setup_keychain_passives() -> void:
	if _manager.player.has_keychain("judgment"):
		_manager.player.set_criticized(true)
		_manager.player.set_criticker_goal(9999)

	_manager.get_flag_mode_manager().update_swamp_button_ui()
	_manager.get_reversion_manager().update_button_ui()
	_manager.set_linked_pal(_manager.board)

	_manager.memory_markers = 3


# Spike controller and flag count.
func _setup_spikes() -> void:
	if _manager.spike_controller != null:
		_manager.spike_controller.destroy()
	_manager.spike_controller = SpikeController.new(_manager)
	_manager.spike_controller.register_spikes(_manager.board)

	_manager.set_player_flags_from_board()


# Geyser controller: registers every geyser on the new board (all
# start off) and resets the shared loop from any previous match.
func _setup_geysers() -> void:
	if _manager.get_geyser_controller() != null:
		_manager.get_geyser_controller().setup_board(_manager.board)


# Chimney controller: registers every chimney on the new board (all
# start off) and resets the shared loop from any previous match.
func _setup_chimneys() -> void:
	if _manager.has_method("get_chimney_controller"):
		var chimney_controller = _manager.get_chimney_controller()
		if chimney_controller != null:
			chimney_controller.setup_board(_manager.board)


# Blamer controller: registers the board, clears any accusation from a
# previous match and binds its dialog manager to the shared bubble.
func _setup_blamer() -> void:
	if _manager.has_method("get_blamer_controller"):
		var blamer = _manager.get_blamer_controller()
		if blamer != null:
			if blamer.has_method("init"):
				blamer.init()
			if blamer.has_method("setup_board"):
				blamer.setup_board(_manager.board)
			if _manager.bubble_text != null and blamer.dialogs != null and blamer.dialogs.dialog_manager != null:
				_manager.bubble_text.bind_criticker_dialog(blamer.dialogs.dialog_manager)


# Smoker controller: registers the board, clears any attachment from a
# previous match and binds its dialog manager to the shared bubble.
func _setup_smoker() -> void:
	if _manager.has_method("get_smoker_controller"):
		var smoker = _manager.get_smoker_controller()
		if smoker != null:
			if smoker.has_method("init"):
				smoker.init()
			if smoker.has_method("setup_board"):
				smoker.setup_board(_manager.board)
			if _manager.bubble_text != null and smoker.dialogs != null and smoker.dialogs.dialog_manager != null:
				_manager.bubble_text.bind_criticker_dialog(smoker.dialogs.dialog_manager)


# Heavy Smoke controller: resets oxygen, blindness and the overlay for
# the new match before any player tick can run.
func _setup_heavy_smoke() -> void:
	if _manager.has_method("get_heavy_smoke_controller"):
		var smoke_controller = _manager.get_heavy_smoke_controller()
		if smoke_controller != null and smoke_controller.has_method("setup_board"):
			smoke_controller.setup_board(_manager.board)


# Oil controller: registers every Oil tile and resets combustion state
# (and the shared fire loop) for the new match.
func _setup_oil() -> void:
	if _manager.has_method("get_oil_controller"):
		var oil_controller = _manager.get_oil_controller()
		if oil_controller != null and oil_controller.has_method("setup_board"):
			oil_controller.setup_board(_manager.board)


# Criticker (tutorial dialogs). Async: waits for its init.
func _setup_criticker() -> void:
	if _manager.get_locale_manager() != null and _manager.criticker == null:
		_manager.criticker = CritickerController.new(_manager, _manager.get_locale_manager(), AudioManager)
		await _manager.criticker.init()
	if _manager.criticker != null:
		# Bind the shared bubble so nest dialogs actually show. The
		# bind guards double-connections, so this is safe every game.
		# The bubble is owned by the Game scene (set via
		# set_bubble_text before start_game); if it is null the
		# dialogs stay silent instead of crashing.
		if _manager.bubble_text != null and _manager.criticker.dialogs != null and _manager.criticker.dialogs.dialog_manager != null:
			_manager.bubble_text.bind_criticker_dialog(_manager.criticker.dialogs.dialog_manager)


# Vision and board-to-manager link.
func _setup_vision() -> void:
	_manager.board_ctrl.update_vision(_manager.board, _manager.player)
	_manager.board_ctrl.set_game_manager(_manager)


# Tutorial: create the manager (nobody else does — it was always
# null) and bind the shared bubble to its dialog manager, then
# start phase 1. Without this, start_phase_* only emit
# start_dialogue_sequence into the void and nothing shows.
func _setup_tutorial() -> void:
	if _manager.config.get("mode") == "tutorial":
		if _manager.tutorial_manager == null:
			_manager.tutorial_manager = TutorialManager.new(_manager, AudioManager, _manager.get_locale_manager())
		_manager.tutorial_manager.current_phase = 1
		if _manager.bubble_text != null and _manager.tutorial_manager.dialog_manager != null:
			_manager.bubble_text.bind_tutorial_dialog(_manager.tutorial_manager.dialog_manager)
		# Relay the tutorial's manual-prompt signal through the
		# GameManager so Game.gd can show the Yes/No modal (parity
		# with the JS `showManualButtons` overlay).
		if not _manager.tutorial_manager.manual_prompt_requested.is_connected(_manager._on_tutorial_manual_prompt):
			_manager.tutorial_manager.manual_prompt_requested.connect(_manager._on_tutorial_manual_prompt)
		_manager.tutorial_manager.init()


# Update Discord presence.
func _setup_discord() -> void:
	var presence: Dictionary = DiscordPresence.build_presence(_manager.config)
	DiscordPresence.update_presence(presence["details"], presence["state"], {
		"largeImageKey": presence["largeImageKey"]
	})
