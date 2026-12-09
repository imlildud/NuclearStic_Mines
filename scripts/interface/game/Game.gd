# ==============================================================
# ========================= GAME ===============================
# ==============================================================
# Game scene. Orchestrates the entire game session.
#
# CHARACTER RENDERING (hybrid system):
#   - Static state: the player is drawn inside TileRenderer._draw(),
#     so mountains with a greater `y` correctly overlap the player.
#   - Animated state (during movement): a temporary Sprite2D with a
#     high z_index is used by Game.gd, so the player is rendered
#     ON TOP of everything while moving. When the animation finishes,
#     the Sprite2D is hidden and the static player is drawn again.
#   - The Sprite2D uses the same scale and offset as the static player
#     (via TileRenderer.get_player_visual_transform()), so there is no
#     "pop" between states.
#
# The camera follows the temporary Sprite2D during the animation.

extends Node2D

const MAIN_MENU_SCENE := "res://scenes/menu/MainMenu.tscn"
const BUBBLE_TEXT_SCENE := "res://scenes/game/BubbleText.tscn"
const WALLPAPER_PATH := "res://assets/hud/game/wallpaper/%s.png"

# --- Damage flash ---
const DAMAGE_FLASH_DURATION: float = 0.15

@onready var board_node: Node2D = $Board
@onready var camera: Camera2D = $Camera
@onready var hud = $HUD
@onready var background: TextureRect = $BackgroundLayer/Background
@onready var anim_sprite: Sprite2D = $AnimationLayer/AnimSprite
@onready var delirium_layer: CanvasLayer = $DeliriumLayer
@onready var delirium_rect: ColorRect = $DeliriumLayer/DeliriumRect
@onready var delirium_mat: ShaderMaterial = delirium_rect.material as ShaderMaterial

var message_modal: MessageModal = null
# The dialog bubble (tutorial radio + criticker). Owned by THIS scene
# (piece #1 of the Game/GameManager refactor): it used to be a child
# of the GameManager autoload, so it survived scene changes and
# followed the player to the menu (bug #5). As a child of Game it is
# freed automatically when the scene changes. GameManager only keeps
# a reference to bind the dialog managers during start_game().
var bubble_text: BubbleText = null
# Input manager (piece #2 of the refactor): owns all player input
# (keyboard, HUD buttons, delays, input lock / dialog checks).
# Game no longer receives raw input directly.
var input_manager: InputManager = null
# Camera + character animation (piece #3 of the refactor): the camera
# and the movement animation used to live here, mixed with input and
# modals. Now each has its own clear file. (_is_scout_jump is gone:
# it was only written, never read.)
var camera_controller: CameraController = null
var animator: CharacterAnimator = null
# Game flow: pause, scoreboard, level-start modal, message modals and
# scene transitions. Game no longer shows or hides those modals
# directly.
var flow: GameFlow = null
var _current_zone: String = ""
var _delirium_active: bool = false
var _delirium_tween: Tween = null


# ======================= LIFECYCLE =======================

func _ready() -> void:
	var config: Dictionary = GameManager.config
	if config.is_empty():
		push_error("[Game] No config found. Returning to menu.")
		get_tree().change_scene_to_file(MAIN_MENU_SCENE)
		return

	# Camera + character animation (piece #3 of the refactor): each
	# has its own file now. The animator hides the temp sprite in
	# setup, so there is no manual `anim_sprite.visible = false` here.
	camera_controller = CameraController.new()
	add_child(camera_controller)
	camera_controller.setup(camera)
	animator = CharacterAnimator.new()
	add_child(animator)
	animator.setup(anim_sprite, board_node)
	animator.animation_finished.connect(_on_animation_finished)

	# Modal overlay (message + Yes/No). UI logic lives in MessageModal.gd.
	message_modal = MessageModal.new()
	add_child(message_modal)

	# Game flow (pause, scoreboard, level start, transitions). It owns
	# the modal and transition code, so the GameManager and HUD signals
	# connect to it directly. It must exist BEFORE start_game(): the
	# first LevelStartModal is emitted from inside start_game.
	flow = GameFlow.new()
	add_child(flow)
	flow.setup(self, hud, board_node, message_modal)

	# Connect GameManager signals FIRST — start_game() emits
	# level_start_requested (via _show_level_start_modal), and connecting
	# afterwards misses the very first LevelStartModal (punchcard -> game).
	# Next/retry/random worked because the connects already existed then.
	GameManager.scoreboard_requested.connect(flow.show_scoreboard)
	GameManager.level_start_requested.connect(flow.show_level_start)
	GameManager.reversion_activated.connect(_on_reversion_activated)
	GameManager.board_changed.connect(_on_board_changed)
	GameManager.show_message.connect(flow.show_message)
	GameManager.tutorial_manual_prompt.connect(flow.show_manual_prompt)
	GameManager.board_refresh_requested.connect(_on_board_refresh_requested)

	# Dialog bubble (tutorial radio + criticker). Created and owned by
	# this scene (piece #1 of the refactor) so it dies with the scene
	# instead of following the player to the menu. It must exist BEFORE
	# start_game(): the tutorial init starts the first dialogue, and
	# the dialog managers need the bubble bound first or the lines
	# emit into the void and nothing shows.
	if ResourceLoader.exists(BUBBLE_TEXT_SCENE):
		bubble_text = load(BUBBLE_TEXT_SCENE).instantiate()
		add_child(bubble_text)
		GameManager.set_bubble_text(bubble_text)
	else:
		push_warning("[Game] BubbleText.tscn not found at res://scenes/game/, dialogs will not show")

	GameManager.start_game(config)
	GameManager.set_renderer(board_node)

	board_node.set_board(GameManager.board)
	var tile_layer = board_node.tile_layer if board_node != null else null
	if tile_layer != null and tile_layer.has_method("set_render_margin"):
		tile_layer.set_render_margin(SaveManager.get_render_distance())
	_place_character()
	camera_controller.make_current()

	# Damage effects layer (fullscreen shader + sparks). The character
	# sprite tells it where the sparks burst from. Reset so a previous
	# game's death blackout never leaks into a new game.
	var fx = GameManager.get_damage_effects()
	if fx != null:
		fx.set_character_sprite(anim_sprite)
		fx.reset_effects()
		fx.set_vignette_enabled(true)

	# HUD setup.
	hud.set_game(self)
	# Input manager (piece #2): it owns the keyboard and the HUD
	# buttons (move / flag / swamp / restart / pause / back), the
	# action delays and the input-allowed checks. Game only performs
	# the actions it is asked for.
	input_manager = InputManager.new()
	add_child(input_manager)
	input_manager.setup(self, hud)
	if GameManager.has_signal("reversion_button_state_changed"):
		GameManager.reversion_button_state_changed.connect(hud._on_reversion_button_state_changed)
	_setup_delirium_filter()

	# Scoreboard / pause / level-start buttons are connected by the
	# flow (GameFlow.setup), not here.


	# Connect CharacterController signals.
	if GameManager.char_ctrl != null:
		GameManager.char_ctrl.pal_rescued.connect(refresh_vision_after_rescue)


	# Background + music per biome.
	var zone: String = config.get("zone", "backyard")
	_apply_zone_visuals(zone)


func _process(_delta: float) -> void:
	if hud != null:
		hud.update()
		_update_delirium_filter()


# ======================= ZONE VISUALS =======================

func _apply_zone_visuals(zone: String) -> void:
	_set_background(zone)
	AudioManager.play_music(zone, true)
	_current_zone = zone


func _set_background(zone: String) -> void:
	var wallpaper_path: String = WALLPAPER_PATH % zone
	print("[Game] Setting background: ", wallpaper_path)

	if not ResourceLoader.exists(wallpaper_path):
		push_warning("[Game] Wallpaper not found: " + wallpaper_path)
		return

	background.texture = load(wallpaper_path)
	print("[Game] Background texture set: ", background.texture)


# ======================= VISION REFRESH =======================

func refresh_vision_after_move() -> void:
	if GameManager.board_ctrl == null or GameManager.player == null:
		return
	GameManager.board_ctrl.update_vision_around_player(GameManager.board, GameManager.player)
	board_node.refresh()


func refresh_vision_after_rescue() -> void:
	if GameManager.board_ctrl == null or GameManager.player == null:
		return
	GameManager.board_ctrl.update_vision(GameManager.board, GameManager.player)
	board_node.refresh()


# ======================= BOARD REFRESH =======================
# (Message modals, pause, scoreboard, level start and transitions
# live in GameFlow.gd now. This file only refreshes the board.)


func _on_board_refresh_requested() -> void:
	if board_node != null:
		board_node.refresh()


# ======================= MOVEMENT =======================
# (Input lives in InputManager.gd now — piece #2 of the refactor.
# This file only performs the actions it is asked for.)

func _move(direction: String) -> void:
	# Only the animation guard stays here: the input lock and the
	# dialog check live in InputManager now (piece #2). The move
	# delay and the lock are also enforced by GameManager.handle_input.
	if animator != null and animator.is_animating:
		return

	var old_pos := Vector2i(
		GameManager.player.get_pos_x(),
		GameManager.player.get_pos_y()
	)

	GameManager.handle_input(direction)

	var new_pos := Vector2i(
		GameManager.player.get_pos_x(),
		GameManager.player.get_pos_y()
	)

	if old_pos == new_pos:
		board_node.refresh()
		return

	AudioManager.play_move_sfx()
	animator.animate_character(old_pos, new_pos, false)


# The movement animation lives in CharacterAnimator.gd now (piece #3).
# When it finishes it emits animation_finished(end_world) and Game
# moves the camera there and refreshes the vision.
func _on_animation_finished(end_world: Vector2) -> void:
	if camera_controller != null:
		camera_controller.follow_to(end_world)
	refresh_vision_after_move()


# Places the character at the current position (no animation).
# The animator hides the temp sprite and restores the static player;
# the camera snaps there instantly.
func _place_character() -> void:
	var tile_pos := Vector2i(
		GameManager.player.get_pos_x(),
		GameManager.player.get_pos_y()
	)

	if animator != null:
		animator.place_character()
	if camera_controller != null:
		camera_controller.snap_to(board_node.tile_to_world(tile_pos))


# ======================= FLAG HANDLING =======================

func _handle_flag(direction: String) -> void:
	# Only the player guard stays here: the input lock and the
	# dialog check live in InputManager now (piece #2).
	if GameManager.player == null:
		return

	var old_pos := Vector2i(
		GameManager.player.get_pos_x(),
		GameManager.player.get_pos_y()
	)
	var is_scout: bool = GameManager.player.get_ability_id() == 4

	GameManager.handle_flag_direction(direction)

	AudioManager.play_flag_sfx()

	var new_pos := Vector2i(
		GameManager.player.get_pos_x(),
		GameManager.player.get_pos_y()
	)

	if is_scout and old_pos != new_pos:
		if animator != null:
			animator.animate_character(old_pos, new_pos, true)
		return

	board_node.refresh()
	refresh_vision_after_move()


# ======================= FLAG MODE =======================

func _cycle_flag_mode() -> void:
	if GameManager.has_flag_mode_keychain():
		GameManager.cycle_flag_mode()
		AudioManager.play_rescue_sfx()


# ======================= REVERSION =======================

func _reversion() -> void:
	if GameManager.activate_reversion():
		board_node.refresh()
		_place_character()


func _on_reversion_activated() -> void:
	board_node.set_board(GameManager.board)
	board_node.refresh()
	_place_character()


func _on_board_changed() -> void:
	board_node.set_board(GameManager.board)
	board_node.refresh()
	_place_character()


# ======================= DAMAGE FLASH =======================

func play_damage_flash() -> void:
	if board_node == null or board_node.tile_layer == null:
		return

	var tile_layer = board_node.tile_layer

	var original_modulate: Color = tile_layer.modulate
	tile_layer.modulate = Color(2.0, 2.0, 2.0, 1.0)
	tile_layer.queue_redraw()

	var tween := create_tween()
	tween.tween_interval(DAMAGE_FLASH_DURATION)
	tween.tween_callback(func():
		if tile_layer != null:
			tile_layer.modulate = original_modulate
			tile_layer.queue_redraw()
	)


# ======================= PAUSE =======================
# (Pause, transitions, scoreboard and level start live in
# GameFlow.gd now. Game only keeps the two actions the InputManager
# calls, as thin delegators.)

# Called by the InputManager when the player pauses. Only runs when
# input is allowed (the InputManager already checked the lock and
# the dialog bubble).
func _pause() -> void:
	if flow != null:
		flow.pause()


# ======================= BACK =======================
# (Scoreboard and level start live in GameFlow.gd now.)

# Called by the InputManager when the player presses back. Only runs
# when input is allowed (the InputManager already checked the dialog
# bubble).
func _on_back_pressed() -> void:
	if flow != null:
		flow.go_back_to_menu()


# ======================= DELIRIUM =======================

func _setup_delirium_filter() -> void:
	if delirium_mat == null:
		push_warning("[Delirium] ShaderMaterial missing on DeliriumRect")
		return
	delirium_mat.set_shader_parameter("grayscale", 0.0)
	delirium_mat.set_shader_parameter("brightness", 1.0)


func _update_delirium_filter() -> void:
	if delirium_mat == null or GameManager.player == null:
		return

	var has_delirium: bool = GameManager.player.has_keychain("delirium")
	if has_delirium == _delirium_active:
		return
	_delirium_active = has_delirium

	if _delirium_tween != null and _delirium_tween.is_valid():
		_delirium_tween.kill()

	_delirium_tween = create_tween()
	_delirium_tween.set_parallel(true)
	_delirium_tween.tween_method(
		func(v: float): delirium_mat.set_shader_parameter("grayscale", v),
		delirium_mat.get_shader_parameter("grayscale") as float,
		1.0 if has_delirium else 0.0,
		0.5
	)
	_delirium_tween.tween_method(
		func(v: float): delirium_mat.set_shader_parameter("brightness", v),
		delirium_mat.get_shader_parameter("brightness") as float,
		0.95 if has_delirium else 1.0,
		0.5
	)
