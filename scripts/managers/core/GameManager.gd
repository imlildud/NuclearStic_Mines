# ==============================================================
# ====================== GAME MANAGER ==========================
# ==============================================================
# Core game logic controller - orchestrates all subsystems.
#
# AUTOLOAD: This script runs as a singleton. Access it from any
# scene via `GameManager` (e.g. `GameManager.get_player()`).

extends Node

# ======================= SIGNALS =======================

# Emitted when a generic message modal must be shown.
signal show_message(message: String, on_close: Callable)

# Emitted when the scoreboard should be displayed.
signal scoreboard_requested(is_victory: bool)

# Emitted when the level-start modal should be shown.
signal level_start_requested(character_controller, config: Dictionary, board: Array)

# Emitted whenever `char_ctrl` is replaced (new session or next level).
# The Game scene listens to this to re-connect `pal_rescued`; without
# it, a controller created after Game._ready() would never trigger the
# full vision refresh when a pal is rescued.
signal char_controller_changed(controller)

# Emitted by ReversionManager when a rewind finishes (manual or on
# death). Game.gd listens to re-sync the board and snap the camera.
signal reversion_activated

# Emitted by ReversionManager.update_button_ui() with "active"/"disabled".
# HUD.gd listens to enable/disable the restart (Reversion) button.
signal reversion_button_state_changed(state_class: String, tooltip: String)

# Emitted when GameManager.board is replaced by a new Array (e.g. the
# tutorial regenerates the board on phase change). TileRenderer
# keeps the old Array by reference, so Game.gd must re-set the board.
signal board_changed

# Emitted when the tutorial wants the Yes/No wiki prompt to be shown.
# Game.gd relays this into a modal; the tutorial exposes
# confirm_manual_yes()/confirm_manual_no() for the buttons.
signal tutorial_manual_prompt(question_text: String)

# Emitted when some code changed tile visibility without replacing
# the board array (e.g. reveal_all_tiles / hide_all_tiles). Game.gd
# listens and calls board_node.refresh().
signal board_refresh_requested

# Emitted when only the HUD needs to catch up (e.g. geyser per-second
# HP / frozen effects). It never triggers a board redraw.
signal hud_refresh_requested

# ======================= STATE =======================

var config: Dictionary = {}
# Legacy display level (always increases, saved, shown in the UI). The
# board is built from DifficultyScaler.get_logical_level(current_level).
# Daily/Custom use this as their normal level.
var current_level: int = 1
# Level that is actually being played. In Legacy the level advances
# on victory before the scoreboard is shown, so `current_level` is
# already the NEXT level at that point. The scoreboard uses this one
# so the multiplier matches the board the player just cleared.
var last_played_level: int = 0
var game_input_locked: bool = false

var player = null                  # CharacterModel
var board_ctrl = null              # BaseBoardController
var char_ctrl = null               # CharacterController
var board: Array = []              # Array[Array[TileModel]]
var last_move_time: int = 0
var MOVE_DELAY: int = 200          # Milliseconds between moves
var renderer = null                # Renderer
var last_result = null             # "victory" | "gameover" | null
var tutorial_manager = null        # TutorialManager
var bubble_text = null             # BubbleText scene instance (owned by Game)
var damage_effects = null          # DamageEffects layer (fullscreen shader + sparks)
var criticker = null               # CritickerController
var blamer = null                  # BlamerController (alias of _blamer_controller)
var smoker = null                  # SmokerController (alias of _smoker_controller)
var spike_controller = null        # SpikeController
var destiny_target = null

# Managers (autoloads referenced by name)
# AudioManager, SaveManager, LocaleManager, DiscordPresence -> autoloads

# Sub-managers (instantiated)
var bundle_manager = null
var bundle_ui_manager = null
var keychain_ui_manager = null
var turn_manager = null
var scoreboard = null

var _keychain_manager = null
var _reversion_manager = null
var _link_manager = null
var _flag_manager = null
var _level_configurator = null
var _game_mode_manager = null
var _hazard_manager = null
var _flag_mode_manager = null
var _level_manager = null
var _game_rules = null
var _game_setup = null
var _power_effect = null           # Power keychain timed buff (Node)
var _ignorance_effect = null       # Ignorance keychain -force debuff (Node)
var _patience_effect = null        # Ru carried patience timer (Node)
var _geyser_controller = null      # Snow geyser phase/effects controller (Node)
var _chimney_controller = null     # Scrapland chimney phase/heat controller (Node)
var _blamer_controller = null      # Eggs / Blamer accusation controller (Node)
var _smoker_controller = null      # Scrap Nest / Smoker attachment controller (Node)
var _heavy_smoke_controller = null # Scrapland Heavy Pipe oxygen/blinded controller (Node)
var _oil_controller = null          # Scrapland Oil combustion/fueled controller (Node)

# Fix for undeclared JS fields (were assigned without `var` in the original)
var _locale_manager = null         # LocaleManager
var memory_markers: int = 3


# ======================= INITIALIZATION =======================

# Called once when the autoload enters the scene tree.
# Sub-managers are created here because they need `self` as reference.
func _ready() -> void:
	turn_manager = TurnManager.new()
	_keychain_manager = KeychainManager.new(self)
	_reversion_manager = ReversionManager.new(self)
	_link_manager = LinkManager.new(self)
	_flag_manager = FlagManager.new(self)
	_level_configurator = LevelConfigurator.new(self)
	_game_mode_manager = GameModeManager.new(self)
	_hazard_manager = HazardManager.new(self)
	_flag_mode_manager = FlagModeManager.new(self)
	_level_manager = LevelManager.new(self)
	_game_rules = GameRules.new(self)
	_game_setup = GameSetup.new(self)

	# Node child so its _process() ticks the Power buff duration.
	_power_effect = PowerEffect.new(self)
	add_child(_power_effect)
	# Node child so its _process() ticks the Ignorance -force timer.
	_ignorance_effect = IgnoranceEffect.new(self)
	add_child(_ignorance_effect)
	# Node child so its _process() ticks Ru's patience timer.
	_patience_effect = PatienceEffect.new(self)
	add_child(_patience_effect)
	# Node child so its _process() ticks geyser phases and effects.
	_geyser_controller = GeyserController.new(self)
	add_child(_geyser_controller)
	# Node child so its _process() ticks chimney phases and heat radii.
	_chimney_controller = ChimneyController.new(self)
	add_child(_chimney_controller)
	# Node child so its _process() ticks the Blamer patience clock.
	_blamer_controller = BlamerController.new(self)
	add_child(_blamer_controller)
	blamer = _blamer_controller
	# Node child so its _process() ticks the Smoker patience clock.
	_smoker_controller = SmokerController.new(self)
	add_child(_smoker_controller)
	smoker = _smoker_controller
	# Node child so its _process() ticks oxygen drain/refill and the
	# fullscreen heavy smoke overlay.
	_heavy_smoke_controller = HeavySmokeController.new(self)
	add_child(_heavy_smoke_controller)
	# Node child so its _process() ticks Oil combustion, chain propagation
	# and the player's fueled timer.
	_oil_controller = OilController.new(self)
	add_child(_oil_controller)


# ======================= GAME INITIALIZATION =======================
# (Starting a game lives in GameSetup.gd now. This is a thin
# delegator so existing callers do not change.)

# Starts a new game with the given configuration.
func start_game(cfg: Dictionary) -> void:
	await _game_setup.start_game(cfg)


func set_player_flags_from_board() -> void:
	var total_hazards: int = get_total_hazards_on_board()
	player.set_flags(total_hazards)
	DebugLog.info("SETUP", "flags set from board: %d" % total_hazards)


# ======================= INPUT =======================
# (The turn rules live in GameRules.gd now. These are thin
# delegators so existing callers do not change.)

func handle_input(direction: String) -> bool:
	return _game_rules.handle_input(direction)


func has_deferred_tile_resolution() -> bool:
	return _game_rules.has_deferred_tile_resolution()


func finish_deferred_tile_resolution() -> void:
	_game_rules.finish_deferred_tile_resolution()


func check_treasure_tile() -> void:
	_game_rules.check_treasure_tile()


func check_tutorial_progress() -> void:
	_game_rules.check_tutorial_progress()


func check_victory() -> void:
	_game_rules.check_victory()


func check_defeat() -> void:
	_game_rules.check_defeat()


func activate_reversion() -> bool:
	return _game_rules.activate_reversion()


func set_linked_pal(b: Array) -> void:
	_game_rules.set_linked_pal(b)


func get_linked_pal():
	return _game_rules.get_linked_pal()


func on_player_damage() -> void:
	_game_rules.on_player_damage()

func on_player_poisoned() -> void:
	_game_rules.on_player_poisoned()


# ======================= FLAG SYSTEM =======================

func handle_flag_direction(direction: String) -> Dictionary:
	if board.is_empty():
		return {}
	var result = _flag_manager.handle_flag_direction(
		direction, board, player, criticker
	)

	if result != null and result.get("jumped", false):
		char_ctrl.verify_tile(board)
		board_ctrl.update_vision_around_player(board, player)

	return result if result is Dictionary else {}


# ======================= FLAG MODE SYSTEM =======================

func get_flag_mode_manager():
	return _flag_mode_manager

func get_flag_mode() -> int:
	return _flag_mode_manager.get_flag_mode()

func set_flag_mode(mode: int) -> void:
	_flag_mode_manager.set_flag_mode(mode)

func cycle_flag_mode() -> void:
	_flag_mode_manager.cycle_mode()

func get_available_flag_modes() -> Array:
	return _flag_mode_manager.get_available_modes()

func has_flag_mode_keychain() -> bool:
	return _flag_mode_manager.has_any_mode()

func update_flag_ui() -> void:
	_flag_mode_manager.update_ui()

func reset_memory_markers() -> void:
	_flag_mode_manager.reset_memory_markers()


# ======================= SUB-MANAGER GETTERS =======================

func get_keychain_manager():
	return _keychain_manager

func get_reversion_manager():
	return _reversion_manager

func get_link_manager():
	return _link_manager

func get_flag_manager():
	return _flag_manager


func get_power_effect():
	return _power_effect


func get_ignorance_effect():
	return _ignorance_effect

func get_patience_effect():
	return _patience_effect

func get_geyser_controller():
	return _geyser_controller

func get_chimney_controller():
	return _chimney_controller

func get_blamer_controller():
	return _blamer_controller

func get_smoker_controller():
	return _smoker_controller

func get_heavy_smoke_controller():
	return _heavy_smoke_controller

func get_oil_controller():
	return _oil_controller

func get_level_configurator():
	return _level_configurator

func get_game_mode_manager():
	return _game_mode_manager

func get_hazard_manager():
	return _hazard_manager

func get_locale_manager():
	return _locale_manager


# ======================= CONTROLLER HAND-OFF =======================

# Replaces the active CharacterController and notifies the Game scene.
# Use this instead of assigning `char_ctrl` directly: the signal is
# what re-connects `pal_rescued` after a Continue/retry.
func set_char_controller(controller) -> void:
	char_ctrl = controller
	char_controller_changed.emit(controller)


# Detaches and frees a Node from a previous session.
# `queue_free()` alone keeps the node (and its signal connections)
# alive until the end of the frame, so detach it first. Without this
# every Continue/retry left another CharacterController under the
# autoload listening to turns.
func dispose_node(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var parent = node.get_parent()
	if parent != null:
		parent.remove_child(node)
	node.queue_free()


# Level used for score calculations. See `last_played_level`.
func get_played_level() -> int:
	return last_played_level if last_played_level > 0 else current_level


# ======================= GETTERS =======================

func get_board() -> Array:
	return board

func get_player():
	return player

func get_zone() -> String:
	return config.get("zone", "")

func get_destiny_target(b: Array):
	destiny_target = _keychain_manager.get_destiny_target(b, destiny_target)
	return destiny_target

func reset_destiny_target() -> void:
	destiny_target = null


# ======================= SETTERS =======================

func set_renderer(r) -> void:
	renderer = r

func set_tutorial_manager(tm) -> void:
	tutorial_manager = tm


# Sets the BubbleText reference (the node itself is created and owned
# by the Game scene — see Game._ready). GameManager only keeps this
# reference to bind the dialog managers during start_game().
func set_bubble_text(bubble) -> void:
	bubble_text = bubble


# Hides the radio bubble (bug #5) and stops every dialog sequence, or
# a click in the menu would advance it and the next line would show
# the bubble again. The bubble node itself is owned by the Game scene
# and is freed when the scene changes; this only hides it and clears
# the waiters, then drops the reference (the node is gone after the
# scene change, so GameManager must not keep pointing at it).
# Also clears the criticker waiters, not just the tutorial ones — a
# nest sequence left waiting would otherwise revive the same way.
func hide_bubble_text() -> void:
	if bubble_text != null:
		bubble_text.hide()
	if tutorial_manager != null and tutorial_manager.dialog_manager != null:
		tutorial_manager.dialog_manager.clear_any_input_waiters()
	if criticker != null and criticker.dialogs != null and criticker.dialogs.dialog_manager != null:
		criticker.dialogs.dialog_manager.clear_waiters()
	if _blamer_controller != null and _blamer_controller.dialogs != null and _blamer_controller.dialogs.dialog_manager != null:
		_blamer_controller.dialogs.dialog_manager.clear_waiters()
	if _smoker_controller != null and _smoker_controller.dialogs != null and _smoker_controller.dialogs.dialog_manager != null:
		_smoker_controller.dialogs.dialog_manager.clear_waiters()
	bubble_text = null


# True while a radio dialogue is showing on screen (tutorial or criticker).
# Used to block pause/back while a dialogue is up (bug #5 follow-up).
func is_bubble_text_visible() -> bool:
	return bubble_text != null and bubble_text.visible


# True while the tutorial is waiting for the player to take a real step
# (waitForMove line). InputManager uses it to allow movement even while
# the bubble is visible, or the waitForMove line deadlocks.
func is_waiting_for_move() -> bool:
	if tutorial_manager != null and tutorial_manager.dialog_manager != null:
		return tutorial_manager.dialog_manager.is_waiting_for_move()
	return false


# Instances the shared DamageEffects layer once (child of this autoload,
# so it survives scene changes) and returns it. Same pattern as BubbleText.
func get_damage_effects():
	if damage_effects != null:
		return damage_effects
	if not ResourceLoader.exists("res://scripts/interface/game/DamageEffects.gd"):
		push_warning("[GameManager] DamageEffects.gd not found at res://scripts/interface/game/, damage effects will not show")
		return null
	damage_effects = load("res://scripts/interface/game/DamageEffects.gd").new()
	add_child(damage_effects)
	return damage_effects

func set_game_input_locked(locked: bool) -> void:
	game_input_locked = locked

func set_locale_manager(lm) -> void:
	_locale_manager = lm

func is_fall_damage_enabled() -> bool:
	return SaveManager.is_fall_damage_enabled()

func is_hardcore_enabled() -> bool:
	# The session config is authoritative for Legacy (a debug Pacifist
	# run must not inherit a Hardcore save flag). Daily/Custom keep the
	# old save-backed behaviour.
	if config.get("mode") == "legacy" and config.has("difficult"):
		return str(config.get("difficult")) == "hardcore"
	return SaveManager.is_hardcore_enabled()


# Difficulty of the current Legacy session (pacifist/classic/hardcore).
# Debug level runs carry it in the config and never touch the save.
func get_legacy_difficulty() -> String:
	if config.get("mode") == "legacy" and config.has("difficult"):
		var from_config: String = str(config.get("difficult"))
		if from_config in ["pacifist", "classic", "hardcore"]:
			return from_config
	return SaveManager.get_active_legacy_difficulty()


# A level code (lvl10 ... lvl120) starts a throwaway Pacifist session.
# It must never save a run, a record or points.
func is_debug_level_run() -> bool:
	return bool(config.get("debug", false)) and config.get("mode") == "legacy"

func get_text(key: String) -> String:
	if _locale_manager != null:
		return _locale_manager.get_translation(key)
	return key


# ======================= DELEGATED METHODS =======================
# (The game lifecycle lives in LevelManager.gd now. These are thin
# delegators so existing callers do not change.)

func handle_victory() -> void:
	_level_manager.handle_victory()


func handle_game_over() -> void:
	_level_manager.handle_game_over()


func next_level() -> void:
	_level_manager.next_level()


func retry_level() -> void:
	_level_manager.retry_level()


func randomize_new_game() -> void:
	_level_manager.randomize_new_game()


func return_to_menu() -> void:
	_level_manager.return_to_menu()


func transition_in_place(action: Callable) -> void:
	_level_manager.transition_in_place(action)


func show_message_modal(message: String, on_close: Callable = Callable()) -> void:
	_level_manager.show_message_modal(message, on_close)


func on_tutorial_pit_fall() -> void:
	_level_manager.on_tutorial_pit_fall()


func get_total_hazards_on_board() -> int:
	return _level_manager.get_total_hazards_on_board()


# ======================= UTILITY METHODS =======================

func create_seeded_random(seed_value: int) -> Callable:
	return SeededRandom.create(seed_value)


# ======================= INTERNAL HELPERS =======================

func _show_level_start_modal() -> void:
	await _level_manager.show_level_start_modal()


# Asks the renderer to redraw without replacing the board array.
func request_refresh() -> void:
	board_refresh_requested.emit()


# HUD-only refresh: Game.gd listens and calls refresh_hud() without
# touching any board sector.
func request_hud_refresh() -> void:
	hud_refresh_requested.emit()


# Returns the TileRenderer that owns the board sectors. `renderer` is
# normally the Board scene node (which exposes `tile_layer`), but tests
# and future callers may set a TileRenderer directly.
func get_tile_renderer():
	if renderer == null:
		return null
	if renderer.has_method("mark_sector_dirty") or renderer.has_method("refresh_all"):
		return renderer
	var layer = renderer.get("tile_layer")
	if layer != null:
		return layer
	return renderer


# Marks only the sectors that own `cells` dirty. Falls back to a full
# board refresh when there is no sector-aware renderer yet.
func mark_board_cells_dirty(cells: Array) -> void:
	if cells.is_empty():
		return
	var tile_renderer = get_tile_renderer()
	if tile_renderer != null and tile_renderer.has_method("mark_sector_dirty"):
		for cell in cells:
			tile_renderer.mark_sector_dirty(cell)
		return
	request_refresh()


# Applies live keychain passives immediately after equipping or trashing
# one mid-level. Glassy/Trifecta vision and Trifecta limits are computed
# from the inventory, so the board and HUD only need to be refreshed;
# normalize_limits() drops current HP/AP/SP back under the new caps if a
# passive was removed.
func refresh_keychain_effects() -> void:
	if player == null:
		return
	if player.has_method("normalize_limits"):
		player.normalize_limits()
	if board_ctrl != null and not board.is_empty():
		board_ctrl.update_vision(board, player)
	board_refresh_requested.emit()
	update_flag_ui()


# Relay: TutorialManager's manual_prompt_requested -> GameManager
# signal consumed by Game.gd to build the Yes/No modal.
func _on_tutorial_manual_prompt(question_text: String) -> void:
	tutorial_manual_prompt.emit(question_text)
