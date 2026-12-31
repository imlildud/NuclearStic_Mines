# ==============================================================
# ========================= GAME FLOW ==========================
# ==============================================================
# Owns the game flow: pause, scoreboard, level-start modal, message
# modals and scene transitions (circle in/out, to menu or in place).
# It is the only place that shows or hides those modals and that
# rebuilds the board for the next / retry / random level.
#
# It does NOT know the input (InputManager decides if input is
# allowed) and it does NOT animate the character (CharacterAnimator)
# or move the camera (CameraController). For placing the character
# and for zone visuals it calls back into the Game scene.
#
# Owned by the Game scene: Game._ready() creates it, adds it as a
# child and calls setup(game, hud, board_node, message_modal).

extends Node
class_name GameFlow

# ======================= CONSTANTS =======================

const MAIN_MENU_SCENE := "res://scenes/menu/MainMenu.tscn"
const SCENE_TRANSITION_SCRIPT := "res://scripts/interface/transitions/SceneTransition.gd"

# ======================= STATE =======================

var _game = null            # Game scene (placement + zone visuals)
var _hud = null             # HUD (pause / scoreboard / level-start modals)
var _board_node = null      # Board (set_board, refresh)
var _message_modal = null   # MessageModal (show_message, show_question)


# ======================= SETUP =======================

func setup(game, hud, board_node, message_modal) -> void:
	_game = game
	_hud = hud
	_board_node = board_node
	_message_modal = message_modal

	# Scoreboard buttons.
	_hud.scoreboard.continue_pressed.connect(continue_level)
	_hud.scoreboard.retry_pressed.connect(retry_level)
	_hud.scoreboard.home_pressed.connect(go_home)
	_hud.scoreboard.random_pressed.connect(random_level)

	# Pause modal.
	_hud.pause_modal.continue_pressed.connect(resume_pause)
	_hud.pause_modal.exit_pressed.connect(exit_pause_to_menu)

	# Level start modal.
	_hud.level_start_modal.dismissed.connect(level_start_dismissed)


# ======================= MESSAGES =======================

func show_message(message: String, on_close: Callable) -> void:
	if _message_modal != null:
		_message_modal.show_message(message.replace("\n", "\n\n"), on_close)


func show_manual_prompt(question_text: String) -> void:
	if _message_modal == null:
		return
	var yes_text := "Yes"
	var no_text := "No"
	if GameManager.tutorial_manager != null:
		yes_text = GameManager.tutorial_manager.get_text("tutorial.phase5.yes")
		no_text = GameManager.tutorial_manager.get_text("tutorial.phase5.no")

	var on_yes := func():
		if GameManager.tutorial_manager != null:
			GameManager.tutorial_manager.confirm_manual_yes()
		else:
			GameManager.set_game_input_locked(false)
			OS.shell_open("https://github.com/imlildud/NuclearStic_Mines/wiki")

	var on_no := func():
		if GameManager.tutorial_manager != null:
			GameManager.tutorial_manager.confirm_manual_no()
		else:
			GameManager.set_game_input_locked(false)

	_message_modal.show_question(question_text, yes_text, no_text, on_yes, on_no)


# ======================= PAUSE =======================

# Shows the pause modal. Only runs when input is allowed (the
# InputManager already checked the lock and the dialog bubble).
# It locks the input itself so nothing else moves while paused.
func pause() -> void:
	GameManager.set_game_input_locked(true)
	_hud.show_pause(GameManager.char_ctrl, GameManager.config, GameManager.board)


func resume_pause() -> void:
	_hud.hide_pause()
	GameManager.set_game_input_locked(false)


func exit_pause_to_menu() -> void:
	transition_to_menu(_hud.hide_pause)


# ======================= TRANSITIONS =======================

# Circle transition to the main menu. The optional callable runs after
# the circle closes (e.g. hiding the scoreboard/pause modal under the black).
func transition_to_menu(before_change: Callable = Callable()) -> void:
	# Leaving an alive Legacy run: keep its per-character HP/AP.
	if GameManager.get_game_mode_manager() != null:
		GameManager.get_game_mode_manager().save_legacy_character_vitals(GameManager)
	# Leaving the game: the low-HP vignette and frozen border must not
	# follow us to the menu.
	var fx = GameManager.get_damage_effects()
	if fx != null:
		fx.set_vignette_enabled(false)
		fx.set_frozen_enabled(false)
	# Leaving the game: the radio bubble must not follow us to the menu.
	GameManager.hide_bubble_text()
	# The geyser loop must stop before the scene transition finishes.
	if GameManager.get_geyser_controller() != null:
		GameManager.get_geyser_controller().shutdown()
	if GameManager.has_method("get_chimney_controller") and GameManager.get_chimney_controller() != null:
		GameManager.get_chimney_controller().shutdown()
	if GameManager.has_method("get_blamer_controller") and GameManager.get_blamer_controller() != null:
		GameManager.get_blamer_controller().shutdown()
	if GameManager.has_method("get_smoker_controller") and GameManager.get_smoker_controller() != null:
		GameManager.get_smoker_controller().shutdown()
	if GameManager.has_method("get_heavy_smoke_controller") and GameManager.get_heavy_smoke_controller() != null:
		GameManager.get_heavy_smoke_controller().shutdown()
	if GameManager.has_method("get_oil_controller") and GameManager.get_oil_controller() != null:
		GameManager.get_oil_controller().shutdown()
	var transition = load(SCENE_TRANSITION_SCRIPT).new()
	get_tree().root.add_child(transition)
	transition.transition_to(MAIN_MENU_SCENE, before_change)


# Circle transition without changing scenes (Next/Retry/Randomize):
# close the circle, run the action, open the circle again.
func transition_in_place(action: Callable) -> void:
	var transition = load(SCENE_TRANSITION_SCRIPT).new()
	get_tree().root.add_child(transition)
	transition.transition_in_place(action)


# ======================= SCOREBOARD =======================

func show_scoreboard(is_victory: bool) -> void:
	if GameManager.scoreboard == null or _hud.scoreboard == null:
		push_error("[GameFlow] Scoreboard or Manager missing")
		return

	# LevelManager already called scoreboard.show() before emitting
	# `scoreboard_requested`, so reuse that result instead of walking
	# the whole board again.
	var scores: Dictionary = GameManager.scoreboard.get_last_scores()

	var payload: Dictionary = {
		"rescued": scores["rescuedDisplay"],
		"marked": scores["markedDisplay"],
		"size": scores["sizeDisplay"],
		"deaths": scores["deaths"],
		"failed": scores["failed"],
		"hurt": scores["hurtDisplay"],
		"total": scores["totalDisplay"],
		"grade_file": GameManager.scoreboard.get_grade_file(
			scores["total"], scores["maxTotal"]
		),
		"is_victory": is_victory,
		"buttons": GameManager.scoreboard._build_button_config(is_victory),
	}

	_hud.scoreboard.display_scores(payload)


func continue_level() -> void:
	transition_in_place(_regen_next_level)


func _regen_next_level() -> void:
	_hud.hide_scoreboard()
	_reset_fx()
	GameManager.next_level()

	_board_node.set_board(GameManager.board)
	_game._place_character()
	_refresh_vision_at_spawn()
	_board_node.refresh()
	_game.refresh_hud()

	var new_zone: String = GameManager.config.get("zone", "backyard")
	if _game.zone_visuals != null:
		if new_zone != _game.zone_visuals.current_zone:
			_game.zone_visuals.apply(new_zone)
		else:
			# Same biome, different day phase (or retry): refresh the
			# sunset/night filter without restarting the music.
			_game.zone_visuals.refresh_screen_filter()


func retry_level() -> void:
	transition_in_place(_regen_retry_level)


func _regen_retry_level() -> void:
	_hud.hide_scoreboard()
	_reset_fx()
	GameManager.retry_level()

	_board_node.set_board(GameManager.board)
	_game._place_character()
	_refresh_vision_at_spawn()
	_board_node.refresh()
	_game.refresh_hud()

	var new_zone: String = GameManager.config.get("zone", "backyard")
	if _game.zone_visuals != null:
		if new_zone != _game.zone_visuals.current_zone:
			_game.zone_visuals.apply(new_zone)
		else:
			# Same biome, different day phase (or retry): refresh the
			# sunset/night filter without restarting the music.
			_game.zone_visuals.refresh_screen_filter()


func go_home() -> void:
	transition_to_menu(_hide_scoreboard_and_reset_fx)


func _hide_scoreboard_and_reset_fx() -> void:
	_hud.hide_scoreboard()
	_reset_fx()


func _reset_fx() -> void:
	var fx = GameManager.get_damage_effects()
	if fx != null:
		fx.reset_effects()


func random_level() -> void:
	transition_in_place(_regen_random_level)


func _regen_random_level() -> void:
	_hud.hide_scoreboard()
	_reset_fx()
	GameManager.randomize_new_game()

	_board_node.set_board(GameManager.board)
	_game._place_character()
	_refresh_vision_at_spawn()
	_board_node.refresh()
	_game.refresh_hud()

	var new_zone: String = GameManager.config.get("zone", "backyard")
	if _game.zone_visuals != null:
		if new_zone != _game.zone_visuals.current_zone:
			_game.zone_visuals.apply(new_zone)
		else:
			# Same biome, different day phase (or retry): refresh the
			# sunset/night filter without restarting the music.
			_game.zone_visuals.refresh_screen_filter()


# Recalculates the full vision after a level regen. The renderer only
# draws the visible range around the camera, and after a regen the
# character spawns at the start — which can be far from where the
# player died. Without this the board near the spawn stays unrevealed
# and looks empty until the player moves. One call per regen, not
# per frame, so the full-board loop is fine here.
func _refresh_vision_at_spawn() -> void:
	if GameManager.board_ctrl == null or GameManager.player == null:
		return
	GameManager.board_ctrl.update_vision(GameManager.board, GameManager.player)


# ======================= LEVEL START MODAL =======================

func show_level_start(char_ctrl, config: Dictionary, board: Array) -> void:
	var title: String = ""
	var seed_text: String = ""
	var info: String = ""

	match config.get("mode", "legacy"):
		"legacy":
			title = "%s %d" % [LocaleManager.get_translation("game.level"), GameManager.current_level]
			seed_text = "%s%s" % [LocaleManager.get_translation("menu.punchcard.seed"), str(config.get("seed", "---"))]
			info = "%s: %d" % [LocaleManager.get_translation("game.wanted"), char_ctrl.get_total_pals()]
		"daily":
			title = Time.get_date_string_from_system()
			seed_text = "%s%s" % [LocaleManager.get_translation("menu.punchcard.seed"), str(config.get("seed", "---"))]
			info = "%s: %d" % [LocaleManager.get_translation("game.wanted"), char_ctrl.get_total_pals()]
		_:
			title = LocaleManager.get_translation("game.customMission")
			seed_text = "%s%s" % [LocaleManager.get_translation("menu.punchcard.seed"), str(config.get("seed", "---"))]
			info = "%s: %d" % [LocaleManager.get_translation("game.wanted"), char_ctrl.get_total_pals()]

	var child_types: Array = []
	for i in range(board.size()):
		for j in range(board.size()):
			var pal_type: String = board[i][j].get_pal_type()
			if pal_type != "none" and not child_types.has(pal_type):
				child_types.append(pal_type)

	GameManager.set_game_input_locked(true)
	_hud.show_level_start(title, seed_text, info, child_types)


func level_start_dismissed() -> void:
	GameManager.set_game_input_locked(false)
	if _game != null:
		_game.refresh_hud()


# ======================= BACK =======================

# Back button: plays the click sound and leaves to the menu.
# Only runs when input is allowed (the InputManager already checked).
func go_back_to_menu() -> void:
	AudioManager.play_click_sfx()
	transition_to_menu()
