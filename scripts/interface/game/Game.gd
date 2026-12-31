# ==============================================================
# ========================= GAME ===============================
# ==============================================================
# Game scene. Orchestrates the entire game session.
#
# CHARACTER RENDERING (hybrid system):
#   - Static state: the player is drawn inside the owning TileSector's
#     tile loop, so mountains with a greater `y` correctly overlap the
#     player.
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
const ZONE_BANNER_SCENE := "res://scenes/game/ZoneBanner.tscn"
const CHARACTER_EFFECTS_SCRIPT := preload("res://scripts/interface/game/CharacterEffects.gd")

# --- Damage flash ---
const DAMAGE_FLASH_DURATION: float = 0.15

@onready var game_view: SubViewportContainer = $GameView
@onready var game_viewport: SubViewport = $GameView/SubViewport
@onready var board_node: Node2D = $GameView/SubViewport/Board
@onready var camera: Camera2D = $GameView/SubViewport/Camera
@onready var hud = $HUD
@onready var background: TextureRect = $BackgroundLayer/Background
@onready var anim_sprite: Sprite2D = $GameView/SubViewport/AnimationLayer/AnimSprite
@onready var flag_anim_sprite: Sprite2D = $GameView/SubViewport/AnimationLayer/FlagAnimSprite
@onready var delirium_layer: CanvasLayer = $DeliriumLayer
@onready var delirium_rect: ColorRect = $DeliriumLayer/DeliriumRect
@onready var delirium_mat: ShaderMaterial = delirium_rect.material as ShaderMaterial
@onready var adrenaline_rect: ColorRect = $AdrenalineLayer/AdrenalineRect
@onready var adrenaline_mat: ShaderMaterial = adrenaline_rect.material as ShaderMaterial
@onready var heavy_smoke_rect: ColorRect = $HeavySmokeLayer/HeavySmokeRect
@onready var circuit_rect: ColorRect = $CircuitLayer/CircuitRect
@onready var night_rect: ColorRect = $CircuitLayer/NightRect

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
var flag_animator: FlagAnimator = null
# Game flow: pause, scoreboard, level-start modal, message modals and
# scene transitions. Game no longer shows or hides those modals
# directly.
var flow: GameFlow = null
# Zone visuals (background + music per biome) and the delirium
# filter (grayscale when the player has delirium). Each has its own
# clear file.
var zone_visuals: ZoneVisuals = null
var delirium_filter: DeliriumFilter = null
var adrenaline_filter: AdrenalineFilter = null
var character_effects = null

# Biomes whose welcome banner already played in this session. Keeps
# debug runs (which never mark zones as seen) from replaying the same
# banner on every level of a biome.
var _shown_zone_banners: Array = []

# The game is turn-based, so the HUD only needs a refresh after a
# state change. `refresh_hud()` is called from the action handlers;
# this low-frequency fallback catches state changed by async dialog
# or turn code that does not call it, without paying the full HUD
# update every frame.
const HUD_REFRESH_INTERVAL: float = 0.25
var _hud_refresh_accum: float = 0.0
# True while a puddle slide is animating and its final tile effects
# (hazard damage, vision reveal, victory/defeat checks) must wait for
# the character to reach the destination tile.
var _deferred_move_finish_pending: bool = false


# ======================= LIFECYCLE =======================

func _ready() -> void:
	var config: Dictionary = GameManager.config
	if config.is_empty():
		push_error("[Game] No config found. Returning to menu.")
		get_tree().change_scene_to_file(MAIN_MENU_SCENE)
		return

	# Board render scale (graphics settings). The board, camera and
	# animation sprite live inside this SubViewport; the HUD and the
	# menus stay at native resolution. Must run before the camera is
	# used so the visible rect is already the 1280x720 logical size.
	GraphicsSettings.apply_board_view(game_view, game_viewport)
	game_view.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	if not get_window().size_changed.is_connected(_on_window_size_changed):
		get_window().size_changed.connect(_on_window_size_changed)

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
	animator.step_finished.connect(_on_animation_step_finished)
	flag_animator = FlagAnimator.new()
	add_child(flag_animator)
	flag_animator.setup(flag_anim_sprite, board_node)
	# Zone visuals (background + music per biome).
	zone_visuals = ZoneVisuals.new()
	add_child(zone_visuals)
	zone_visuals.setup(background, circuit_rect, night_rect)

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
	# The zone banner waits for the level-start card to close so both
	# intros never overlap. GameFlow connects first (it unlocks input
	# and refreshes the HUD); this handler then runs after it.
	if hud.level_start_modal != null:
		hud.level_start_modal.dismissed.connect(_on_level_start_dismissed)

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
	if GameManager.has_signal("hud_refresh_requested"):
		GameManager.hud_refresh_requested.connect(refresh_hud)
	# Attach the fullscreen heavy smoke overlay to the oxygen controller.
	var smoke_controller = GameManager.get_heavy_smoke_controller()
	if smoke_controller != null and smoke_controller.has_method("set_overlay_rect"):
		smoke_controller.set_overlay_rect(heavy_smoke_rect)
	# A controller created after _ready (Continue in Legacy) must
	# re-connect pal_rescued or the full vision refresh is lost.
	GameManager.char_controller_changed.connect(_on_char_controller_changed)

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
	if camera_controller != null:
		camera_controller.set_renderer(tile_layer)
	_place_character()
	camera_controller.make_current()

	# Status effect shaders on the board character (burned / frozen).
	character_effects = CHARACTER_EFFECTS_SCRIPT.new()
	add_child(character_effects)
	character_effects.setup(tile_layer, anim_sprite)

	# Damage effects layer (fullscreen shader + sparks). The character
	# sprite tells it where the sparks burst from. Reset so a previous
	# game's death blackout never leaks into a new game.
	var fx = GameManager.get_damage_effects()
	if fx != null:
		fx.set_character_sprite(anim_sprite)
		fx.reset_effects()
		fx.set_vignette_enabled(true)
		fx.set_frozen_enabled(true)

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
	# Delirium filter (grayscale when the player has delirium). It is
	# event-driven: Game.refresh_hud() calls refresh(), which only
	# touches the shader when the state flips.
	delirium_filter = DeliriumFilter.new()
	add_child(delirium_filter)
	delirium_filter.setup(delirium_mat)
	# Adrenaline glow (Power keychain). Driven from _process() so the
	# buff's timer end also fades the filter out without an event.
	adrenaline_filter = AdrenalineFilter.new()
	add_child(adrenaline_filter)
	adrenaline_filter.setup(adrenaline_rect, adrenaline_mat)

	# Scoreboard / pause / level-start buttons are connected by the
	# flow (GameFlow.setup), not here.


	# Connect CharacterController signals (and re-connect whenever a
	# new controller replaces it, e.g. on Continue).
	_connect_char_controller(GameManager.char_ctrl)


	# Background + music per biome.
	var zone: String = config.get("zone", "backyard")
	if zone_visuals != null:
		zone_visuals.apply(zone)

	refresh_hud()
	DebugLog.info("UI", "Game ready: zone=%s level=%d" % [zone, GameManager.current_level])


# Keeps the board render target in sync when the window is resized or
# moved between monitors. The HUD is native and does not need this.
func _on_window_size_changed() -> void:
	GraphicsSettings.apply_board_view(game_view, game_viewport)


func _process(delta: float) -> void:
	# Power glow follows the buff timer (fades in/out on state flips).
	if adrenaline_filter != null:
		adrenaline_filter.refresh()

	# Frozen thaws 5% per second while standing on/next to a heat source.
	var frozen_player = GameManager.player
	if frozen_player != null and is_instance_valid(frozen_player) \
		and frozen_player.has_method("tick_frozen_heat"):
		var near_heat: bool = has_nearby_heat(GameManager.board, frozen_player)
		if frozen_player.tick_frozen_heat(delta, near_heat):
			refresh_hud()

	# HUD is event-driven (refresh_hud). This tick is only a safety
	# net for async state changes; it is not the main update path.
	_hud_refresh_accum += delta
	if _hud_refresh_accum >= HUD_REFRESH_INTERVAL:
		_hud_refresh_accum = 0.0
		refresh_hud()


# Single entry point for HUD + effect refreshes. Call it after any
# action that can change player state (move, flag, damage, rescue,
# inventory, level change); never from every frame.
func refresh_hud() -> void:
	if hud != null:
		hud.update()
	if delirium_filter != null:
		delirium_filter.refresh()
	if character_effects != null:
		character_effects.refresh()
	# Keep the fullscreen heavy smoke overlay synced with the controller
	# even when the Game scene is reloaded on an existing match.
	var smoke_controller = GameManager.get_heavy_smoke_controller()
	if smoke_controller != null and smoke_controller.get_overlay_material() == null \
		and smoke_controller.has_method("set_overlay_rect"):
		smoke_controller.set_overlay_rect(heavy_smoke_rect)


# Connects pal_rescued on a controller. Guarded because the same
# controller can be passed more than once.
func _connect_char_controller(controller) -> void:
	if controller == null:
		return
	if not controller.pal_rescued.is_connected(refresh_vision_after_rescue):
		controller.pal_rescued.connect(refresh_vision_after_rescue)


func _on_char_controller_changed(controller) -> void:
	_connect_char_controller(controller)


# ======================= ZONE BANNERS =======================

# Shows the biome welcome splash the first time the player reaches a
# zone in the current Legacy run. The seen set lives inside the run, so
# a new run replays every intro while Continue/Next/Retry keep it. It is
# called whenever the level-start card closes, so Next, Retry and
# Random all get their intro. Debug level codes (lvl10..lvl50) preview
# the first-circuit zones but never touch a real run.
func maybe_show_zone_banner(zone: String) -> void:
	if zone == "" or GameManager.config.get("mode", "") != "legacy":
		return
	if _shown_zone_banners.has(zone):
		return

	var is_debug: bool = GameManager.is_debug_level_run()
	if is_debug:
		# Only the first-circuit zone starts: 10, 20, 30, 40 and 50.
		if GameManager.current_level > 50:
			return
	else:
		var run_id: String = str(GameManager.config.get("run_id", ""))
		if run_id != "" and SaveManager.has_legacy_run_seen_zone(run_id, zone):
			return

	_shown_zone_banners.append(zone)
	_show_zone_banner(zone)


func _on_level_start_dismissed() -> void:
	maybe_show_zone_banner(GameManager.get_zone())


func _show_zone_banner(zone: String) -> void:
	if not GameManager.is_debug_level_run():
		var run_id: String = str(GameManager.config.get("run_id", ""))
		if run_id != "":
			SaveManager.mark_legacy_run_zone_seen(run_id, zone)

	if not ResourceLoader.exists(ZONE_BANNER_SCENE):
		push_warning("[Game] ZoneBanner scene not found: " + ZONE_BANNER_SCENE)
		return
	var scene: PackedScene = load(ZONE_BANNER_SCENE)
	if scene == null:
		return
	var banner = scene.instantiate()
	add_child(banner)
	if banner.has_method("show_banner"):
		banner.show_banner(zone)


# (Zone visuals live in ZoneVisuals.gd now; the delirium filter
# lives in DeliriumFilter.gd.)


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
	refresh_hud()


# ======================= MOVEMENT =======================
# (Input lives in InputManager.gd now — piece #2 of the refactor.
# This file only performs the actions it is asked for.)

# Returns the wait map used by animate_path for puddle slides: every
# puddle tile waits before the automatic next step, including a final
# puddle whose next step was blocked. The lethal 6th puddle does not
# wait on the death frame.
# Heat sources: the tile under the player or its 4 cardinal neighbors
# (fireplace's heat cross / an active chimney's 3x3 radius). A tile is
# hot when flagged `heat` or when it is a fireplace or an active
# chimney obstacle.
static func has_nearby_heat(board: Array, player) -> bool:
	if board.is_empty() or player == null:
		return false
	var px: int = player.get_pos_x()
	var py: int = player.get_pos_y()
	var player_height: int = 0
	if px >= 0 and px < board.size() and py >= 0 and py < board[px].size():
		player_height = board[px][py].get_tileheight()
	var offsets: Array = [
		Vector2i.ZERO, Vector2i(0, -1), Vector2i(0, 1),
		Vector2i(-1, 0), Vector2i(1, 0),
	]
	for off in offsets:
		var nx: int = px + off.x
		var ny: int = py + off.y
		if nx < 0 or nx >= board.size() or ny < 0 or ny >= board.size():
			continue
		var tile = board[nx][ny]
		if tile == null:
			continue
		if tile.has_method("is_heat") and tile.is_heat():
			if off == Vector2i.ZERO or tile.get_tileheight() == player_height:
				return true
		var obstacle: String = tile.get_obstacletype()
		if (obstacle == "fireplace" or obstacle == "heat" \
			or (obstacle == "chimney" and tile.has_method("is_chimney_on") and tile.is_chimney_on())) \
			and tile.get_tileheight() == player_height:
			return true
	return false


static func build_puddle_wait_map(path: Array, board: Array, player) -> Dictionary:
	var wait_after: Dictionary = {}
	for i in range(path.size()):
		var step_pos = path[i]
		var sx: int = int(step_pos.x)
		var sy: int = int(step_pos.y)
		if sx < 0 or sx >= board.size() or sy < 0 or sy >= board.size():
			continue
		var obst: String = board[sx][sy].get_obstacletype()
		if obst != "puddle" and obst != "ice_puddle" and obst != "oil":
			continue
		if i < path.size() - 1 or (player != null and player.is_alive()):
			wait_after[i] = true
	return wait_after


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

	_deferred_move_finish_pending = GameManager.handle_input(direction)

	var new_pos := Vector2i(
		GameManager.player.get_pos_x(),
		GameManager.player.get_pos_y()
	)

	if old_pos == new_pos:
		if _deferred_move_finish_pending:
			_deferred_move_finish_pending = false
			GameManager.finish_deferred_tile_resolution()
		board_node.refresh()
		refresh_hud()
		return

	var path: Array = []
	if GameManager.char_ctrl != null and GameManager.char_ctrl.has_method("get_last_move_path"):
		path = GameManager.char_ctrl.get_last_move_path()
	if path.is_empty():
		path = [new_pos]

	AudioManager.play_move_sfx()

	# A puddle slide visits several tiles. Animate each step visibly
	# and wait on every puddle before its automatic next step.
	var wait_after: Dictionary = build_puddle_wait_map(path, GameManager.board, GameManager.player)
	if path.size() > 1 or not wait_after.is_empty():
		if animator != null:
			animator.animate_path(old_pos, path, wait_after)
		elif _deferred_move_finish_pending:
			_deferred_move_finish_pending = false
			GameManager.finish_deferred_tile_resolution()
	else:
		if animator != null:
			animator.animate_character(old_pos, new_pos, false)
		elif _deferred_move_finish_pending:
			_deferred_move_finish_pending = false
			GameManager.finish_deferred_tile_resolution()


# The movement animation lives in CharacterAnimator.gd now (piece #3).
# When it finishes it emits animation_finished(end_world) and Game
# moves the camera there and refreshes the vision.
func _on_animation_finished(end_world: Vector2) -> void:
	if camera_controller != null:
		camera_controller.follow_to(end_world)
	if _deferred_move_finish_pending:
		_deferred_move_finish_pending = false
		GameManager.finish_deferred_tile_resolution()
	refresh_vision_after_move()
	refresh_hud()


# Multi-step puddle slides: follow each visible intermediate step.
func _on_animation_step_finished(end_world: Vector2) -> void:
	if camera_controller != null:
		camera_controller.follow_to(end_world)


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

	var result = GameManager.handle_flag_direction(direction)
	if not (result is Dictionary):
		result = {}

	# Only a successful action makes a sound. Warmly drinks its own soup
	# sound; every other flag action keeps flag.mp3. A failed action
	# returns no `action`, so it stays silent and the temp flag never
	# appears.
	var action: String = str(result.get("action", ""))
	if action != "":
		if action == "warmly":
			AudioManager.play_soup_drink_sfx()
		elif action == "power":
			AudioManager.play_power_sfx()
		elif action == "ignorance":
			AudioManager.play_ignorance_sfx()
		elif action == "favor":
			AudioManager.play_favor_sfx()
		elif action == "skip":
			AudioManager.play_skip_sfx()
		elif action == "purity":
			AudioManager.play_purity_sfx()
		elif action == "blessing":
			AudioManager.play_blessing_sfx()
		elif action == "resistance" or action == "softance":
			AudioManager.play_resistance_equipped_sfx()
		else:
			AudioManager.play_flag_sfx()
		if action in ["placed", "marked", "removed"] and flag_animator != null:
			var tile_pos := Vector2i(int(result.get("x", 0)), int(result.get("y", 0)))
			var tex_name: String = str(result.get("texture", "flagged"))
			flag_animator.animate_flag(tile_pos, tex_name, action == "removed")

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
	refresh_hud()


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
		refresh_hud()


func _on_reversion_activated() -> void:
	if flag_animator != null:
		flag_animator.cancel()
	board_node.set_board(GameManager.board)
	board_node.refresh()
	_place_character()
	refresh_hud()


func _on_board_changed() -> void:
	if flag_animator != null:
		flag_animator.cancel()
	board_node.set_board(GameManager.board)
	board_node.refresh()
	_place_character()
	refresh_hud()


# ======================= DAMAGE FLASH =======================

func play_damage_flash() -> void:
	if board_node == null or board_node.tile_layer == null:
		return

	var tile_layer = board_node.tile_layer

	# Modulate propagates to every sector child, so no sector needs
	# to be redrawn for the flash.
	var original_modulate: Color = tile_layer.modulate
	tile_layer.modulate = Color(2.0, 2.0, 2.0, 1.0)

	var tween := create_tween()
	tween.tween_interval(DAMAGE_FLASH_DURATION)
	tween.tween_callback(func():
		if tile_layer != null:
			tile_layer.modulate = original_modulate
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


# ======================= CLEANUP =======================

# Leaving the Game scene (menu, tutorial end, direct scene change):
# fullscreen effects live in autoloads (DamageEffects, PowerEffect), so
# they must be reset here or a blackout/vignette/sped-up mix would
# follow the player into the menu.
func _exit_tree() -> void:
	if GameManager == null:
		return
	if character_effects != null and is_instance_valid(character_effects):
		character_effects.reset()
	var fx = GameManager.damage_effects
	if fx != null:
		fx.reset_effects()
		fx.set_vignette_enabled(false)
		fx.set_frozen_enabled(false)
		fx.set_character_sprite(null)
	var power = GameManager.get_power_effect()
	if power != null:
		power.reset_session()
	var ignorance = GameManager.get_ignorance_effect()
	if ignorance != null:
		ignorance.reset_session()
	var patience = GameManager.get_patience_effect()
	if patience != null:
		patience.reset_session()
	var geyser_controller = GameManager.get_geyser_controller()
	if geyser_controller != null:
		geyser_controller.shutdown()
	if GameManager.has_method("get_chimney_controller"):
		var chimney_controller = GameManager.get_chimney_controller()
		if chimney_controller != null:
			chimney_controller.shutdown()
	if GameManager.has_method("get_blamer_controller"):
		var blamer_controller = GameManager.get_blamer_controller()
		if blamer_controller != null:
			blamer_controller.shutdown()
	if GameManager.has_method("get_smoker_controller"):
		var smoker_controller = GameManager.get_smoker_controller()
		if smoker_controller != null:
			smoker_controller.shutdown()
	if GameManager.has_method("get_heavy_smoke_controller"):
		var smoke_controller = GameManager.get_heavy_smoke_controller()
		if smoke_controller != null:
			smoke_controller.shutdown()
	if GameManager.has_method("get_oil_controller"):
		var oil_controller = GameManager.get_oil_controller()
		if oil_controller != null:
			oil_controller.shutdown()


# (The delirium filter lives in DeliriumFilter.gd now.)
