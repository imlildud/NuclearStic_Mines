# ==============================================================
# ===================== CHARACTER ANIMATOR =======================
# ==============================================================
# Owns the character movement animation (the temporary Sprite2D that
# renders on top of everything while moving) and the "place without
# animation" state.
#
# It does NOT own the camera and does NOT refresh the vision: when
# the animation ends it emits animation_finished(end_world) and Game
# moves the camera and refreshes the vision. It does NOT know the
# game rules either (GameManager decides if the move happened).
#
# Owned by the Game scene: Game._ready() creates it, adds it as a
# child and calls setup(anim_sprite, board_node).

extends Node
class_name CharacterAnimator

# ======================= SIGNALS =======================

# Emitted when a movement animation finishes, with the destination
# world position (so Game can move the camera and refresh vision).
signal animation_finished(end_world: Vector2)

# ======================= CONSTANTS =======================

const MOVE_DURATION: float = 0.2
const NORMAL_ARC_HEIGHT: float = 40.0
const NORMAL_TILT: float = 0.3
const SCOUT_ARC_HEIGHT: float = 25.0
const SCOUT_TILT: float = -PI / 2.0

# ======================= STATE =======================

var _anim_sprite: Sprite2D = null
var _board_node = null          # Board (has .tile_layer)

var is_animating: bool = false


# ======================= SETUP =======================

func setup(anim_sprite: Sprite2D, board_node) -> void:
	_anim_sprite = anim_sprite
	_board_node = board_node
	_anim_sprite.visible = false


# ======================= ANIMATION =======================

# Animates the character from one tile to another (arc + tilt).
# Fire-and-forget: it awaits the tween internally and emits
# animation_finished when done. Returns immediately if an animation
# is already running or the tile layer is missing.
func animate_character(from_pos: Vector2i, to_pos: Vector2i, scout_jump: bool) -> void:
	if is_animating:
		return
	is_animating = true

	var tile_layer = _board_node.tile_layer if _board_node != null else null
	if tile_layer == null:
		is_animating = false
		return

	# 1. Hide the static player (drawn by TileRenderer).
	tile_layer.hide_static_player = true
	tile_layer.queue_redraw()

	# 2. Prepare the animation sprite.
	var tex: Texture2D = tile_layer.get_player_texture()
	if tex == null:
		tile_layer.hide_static_player = false
		is_animating = false
		return

	_anim_sprite.texture = tex
	_anim_sprite.visible = true
	_anim_sprite.rotation = 0.0

	# 3. Compute the start and end transforms (same as the static player).
	var start_transform: Dictionary = tile_layer.get_player_visual_transform(from_pos)
	var end_transform: Dictionary = tile_layer.get_player_visual_transform(to_pos)

	var start_world: Vector2 = start_transform["position"]
	var end_world: Vector2 = end_transform["position"]
	var start_scale: Vector2 = start_transform["scale"]
	var end_scale: Vector2 = end_transform["scale"]

	_anim_sprite.global_position = start_world
	_anim_sprite.scale = start_scale

	# 4. Build the arc + tilt parameters.
	var arc_height: float = SCOUT_ARC_HEIGHT if scout_jump else NORMAL_ARC_HEIGHT
	var tilt_amount: float = SCOUT_TILT if scout_jump else NORMAL_TILT

	# Midpoint of the arc (halfway between start and end, minus arc height).
	var mid_world: Vector2 = (start_world + end_world) / 2.0
	mid_world.y -= arc_height

	# 5. Animate with a Tween.
	var tween := create_tween()
	tween.set_parallel(true)

	# Position: start -> mid -> end (2 segments).
	tween.tween_property(_anim_sprite, "global_position", mid_world, MOVE_DURATION / 2.0)
	tween.tween_property(_anim_sprite, "global_position", end_world, MOVE_DURATION / 2.0).set_delay(MOVE_DURATION / 2.0)

	# Rotation: 0 -> tilt -> 0 (2 segments).
	tween.tween_property(_anim_sprite, "rotation", tilt_amount, MOVE_DURATION / 2.0)
	tween.tween_property(_anim_sprite, "rotation", 0.0, MOVE_DURATION / 2.0).set_delay(MOVE_DURATION / 2.0)

	# Scale: interpolate to the destination height scale.
	tween.tween_property(_anim_sprite, "scale", end_scale, MOVE_DURATION)

	# Await the animation to finish.
	await tween.finished

	# 6. Animation done: hide the temp sprite, restore static player.
	_anim_sprite.visible = false
	tile_layer.hide_static_player = false
	tile_layer.queue_redraw()

	is_animating = false
	animation_finished.emit(end_world)


# ======================= PLACEMENT =======================

# Places the character at the current position (no animation): hides
# the temp sprite and makes the static player visible again.
func place_character() -> void:
	if _anim_sprite != null:
		_anim_sprite.visible = false
	var tile_layer = _board_node.tile_layer if _board_node != null else null
	if tile_layer != null:
		tile_layer.hide_static_player = false
		tile_layer.set_player(GameManager.player)
		tile_layer.queue_redraw()
