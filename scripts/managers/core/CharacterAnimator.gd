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

# Emitted after every individual step of a multi-step path animation
# (puddle slides) so the camera can follow each visible step.
signal step_finished(end_world: Vector2)

# ======================= CONSTANTS =======================

const MOVE_DURATION: float = 0.2
const NORMAL_ARC_HEIGHT: float = 40.0
const NORMAL_TILT: float = 0.3
const SCOUT_ARC_HEIGHT: float = 25.0
const SCOUT_TILT: float = -PI / 2.0
# Wait on a puddle before the automatic next step becomes visible.
# Kept short so desert puddle slides feel responsive rather than slow.
const PUDDLE_WAIT: float = 0.20

# ======================= STATE =======================

var _anim_sprite: Sprite2D = null
var _board_node = null          # Board (has .tile_layer)
# Last tile where the static player was placed/drawn. Used to dirty the
# old sector as well as the new one when the player teleports (reversion,
# level regen) without an animation.
var _static_player_cell: Vector2i = Vector2i(-1, -1)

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

	# 1. Hide the static player (drawn by TileRenderer). Only the
	#    sector that still has the old static player needs a redraw.
	tile_layer.hide_static_player = true
	_static_player_cell = from_pos
	_mark_tile_dirty(tile_layer, from_pos)

	# 2. Prepare the animation sprite.
	var tex: Texture2D = tile_layer.get_player_texture()
	if tex == null:
		tile_layer.hide_static_player = false
		_mark_tiles_dirty(tile_layer, [from_pos, to_pos])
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
	_static_player_cell = to_pos
	_mark_tile_dirty(tile_layer, to_pos)

	is_animating = false
	animation_finished.emit(end_world)


# Animates a whole path step by step. Used for puddle slides: the
# first step is visible, then `wait_after[i]` pauses for PUDDLE_WAIT
# seconds (at the puddle tile), and the automatic next step becomes
# visible. The temporary sprite stays visible during the waits and
# the static player is restored only after the final step.
func animate_path(from_pos: Vector2i, path: Array, wait_after: Dictionary = {}) -> void:
	if is_animating or path.is_empty():
		return
	is_animating = true

	var tile_layer = _board_node.tile_layer if _board_node != null else null
	if tile_layer == null:
		is_animating = false
		return

	tile_layer.hide_static_player = true
	_static_player_cell = from_pos
	_mark_tile_dirty(tile_layer, from_pos)

	var tex: Texture2D = tile_layer.get_player_texture()
	if tex == null:
		tile_layer.hide_static_player = false
		var last_raw = path[path.size() - 1]
		var last_cell := Vector2i(int(last_raw.x), int(last_raw.y))
		_static_player_cell = last_cell
		_mark_tiles_dirty(tile_layer, [from_pos, last_cell])
		is_animating = false
		return

	_anim_sprite.texture = tex
	_anim_sprite.visible = true
	_anim_sprite.rotation = 0.0

	var current_pos: Vector2i = from_pos
	var end_world: Vector2 = tile_layer.get_player_visual_transform(current_pos)["position"]

	for i in range(path.size()):
		var raw_step = path[i]
		var target := Vector2i(int(raw_step.x), int(raw_step.y))
		await _animate_segment(current_pos, target, false)
		current_pos = target
		end_world = tile_layer.get_player_visual_transform(current_pos)["position"]
		step_finished.emit(end_world)

		if wait_after.has(i):
			await get_tree().create_timer(PUDDLE_WAIT).timeout

	# Final frame: hide the temp sprite and restore the static player.
	_anim_sprite.visible = false
	tile_layer.hide_static_player = false
	_static_player_cell = current_pos
	_mark_tile_dirty(tile_layer, current_pos)

	is_animating = false
	animation_finished.emit(end_world)


# Animates one arc segment with the shared temp sprite already set up.
func _animate_segment(from_pos: Vector2i, to_pos: Vector2i, scout_jump: bool) -> void:
	var tile_layer = _board_node.tile_layer if _board_node != null else null
	if tile_layer == null:
		return

	var start_transform: Dictionary = tile_layer.get_player_visual_transform(from_pos)
	var end_transform: Dictionary = tile_layer.get_player_visual_transform(to_pos)
	var start_world: Vector2 = start_transform["position"]
	var end_world: Vector2 = end_transform["position"]
	var start_scale: Vector2 = start_transform["scale"]
	var end_scale: Vector2 = end_transform["scale"]

	_anim_sprite.global_position = start_world
	_anim_sprite.scale = start_scale
	_anim_sprite.rotation = 0.0

	var arc_height: float = SCOUT_ARC_HEIGHT if scout_jump else NORMAL_ARC_HEIGHT
	var tilt_amount: float = SCOUT_TILT if scout_jump else NORMAL_TILT
	var mid_world: Vector2 = (start_world + end_world) / 2.0
	mid_world.y -= arc_height

	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(_anim_sprite, "global_position", mid_world, MOVE_DURATION / 2.0)
	tween.tween_property(_anim_sprite, "global_position", end_world, MOVE_DURATION / 2.0).set_delay(MOVE_DURATION / 2.0)
	tween.tween_property(_anim_sprite, "rotation", tilt_amount, MOVE_DURATION / 2.0)
	tween.tween_property(_anim_sprite, "rotation", 0.0, MOVE_DURATION / 2.0).set_delay(MOVE_DURATION / 2.0)
	tween.tween_property(_anim_sprite, "scale", end_scale, MOVE_DURATION)
	await tween.finished


# ======================= PLACEMENT =======================

# Places the character at the current position (no animation): hides
# the temp sprite and makes the static player visible again.
func place_character() -> void:
	if _anim_sprite != null:
		_anim_sprite.visible = false
	var tile_layer = _board_node.tile_layer if _board_node != null else null
	if tile_layer != null:
		tile_layer.hide_static_player = false
		var old_cell: Vector2i = _static_player_cell
		tile_layer.set_player(GameManager.player)
		var player = GameManager.player
		if player != null:
			var new_cell := Vector2i(player.get_pos_x(), player.get_pos_y())
			_mark_tile_dirty(tile_layer, old_cell)
			_mark_tile_dirty(tile_layer, new_cell)
			_static_player_cell = new_cell
		else:
			_static_player_cell = Vector2i(-1, -1)
			_mark_all_dirty(tile_layer)


# ======================= RENDER DIRTY HELPERS =======================

# Dirties only the sector that owns `cell`. Falls back to a full
# queue_redraw() for lightweight test doubles without the sector API.
func _mark_tile_dirty(tile_layer, cell: Vector2i) -> void:
	if tile_layer == null:
		return
	if cell.x < 0 or cell.y < 0:
		return
	if tile_layer.has_method("mark_sector_dirty"):
		tile_layer.mark_sector_dirty(cell)
	elif tile_layer.has_method("queue_redraw"):
		tile_layer.queue_redraw()


func _mark_tiles_dirty(tile_layer, cells: Array) -> void:
	for cell in cells:
		_mark_tile_dirty(tile_layer, cell)


func _mark_all_dirty(tile_layer) -> void:
	if tile_layer == null:
		return
	if tile_layer.has_method("refresh_all"):
		tile_layer.refresh_all()
	elif tile_layer.has_method("queue_redraw"):
		tile_layer.queue_redraw()
