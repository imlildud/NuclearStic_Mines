# ==============================================================
# ======================= FLAG ANIMATOR =========================
# ==============================================================
# Plays the flag placement / removal tween with a temporary Sprite2D
# that lives above the board (AnimationLayer, z_index 1000). While it
# runs, TileRenderer hides the static flag on that tile; when it ends,
# the temporary sprite disappears and the static board flag (or mark)
# takes over again.
#
# Same idea as CharacterAnimator: the sprite is above everything during
# the tween, then the flag becomes part of the board draw order.
#
# Owned by the Game scene: Game._ready() creates it, adds it as a child
# and calls setup(flag_anim_sprite, board_node).

extends Node
class_name FlagAnimator

# ======================= CONSTANTS =======================

const PLACE_DURATION: float = 0.22
const REMOVE_DURATION: float = 0.16
const PLACE_START_SCALE: float = 0.25
const PLACE_RISE: float = 12.0
const REMOVE_RISE: float = 10.0

# ======================= STATE =======================

var _sprite: Sprite2D = null
var _board_node = null          # Board (has .tile_layer)
var _tween: Tween = null

var is_animating: bool = false


# ======================= SETUP =======================

func setup(flag_sprite: Sprite2D, board_node) -> void:
	_sprite = flag_sprite
	_board_node = board_node
	_sprite.visible = false


# ======================= ANIMATION =======================

# Plays the tween for one flag action. `removing` fades/shrinks the
# flag that was just removed; otherwise the flag pops in from below.
# Interrupting a running tween finishes the previous one instantly.
func animate_flag(tile_pos: Vector2i, texture_name: String, removing: bool) -> void:
	cancel()

	var tile_layer = _tile_layer()
	if tile_layer == null:
		return

	var tex: Texture2D = tile_layer.get_texture(texture_name)
	if tex == null:
		return

	var transform: Dictionary = tile_layer.get_flag_visual_transform(tile_pos)
	var end_pos: Vector2 = transform["position"]
	var end_scale: float = float(transform["size"]) / maxf(tex.get_size().x, 1.0)
	var end_scale_vec := Vector2(end_scale, end_scale)

	_sprite.texture = tex
	_sprite.rotation = 0.0
	_sprite.modulate = Color(1, 1, 1, 1)
	_sprite.global_position = end_pos
	_sprite.scale = end_scale_vec
	_sprite.visible = true

	# Hide the static flag so it does not show behind the temp sprite.
	# Only the sector that owns the flag tile needs a redraw.
	tile_layer.hide_static_flag = tile_pos
	_mark_tile_dirty(tile_layer, tile_pos)

	is_animating = true
	_tween = create_tween()
	_tween.set_parallel(true)

	if removing:
		_tween.tween_property(_sprite, "scale", end_scale_vec * 0.25, REMOVE_DURATION) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
		_tween.tween_property(_sprite, "modulate:a", 0.0, REMOVE_DURATION)
		_tween.tween_property(_sprite, "global_position:y", end_pos.y - REMOVE_RISE, REMOVE_DURATION) \
			.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	else:
		_sprite.scale = end_scale_vec * PLACE_START_SCALE
		_sprite.modulate.a = 0.0
		_sprite.global_position = end_pos + Vector2(0, PLACE_RISE)
		_tween.tween_property(_sprite, "scale", end_scale_vec, PLACE_DURATION) \
			.set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
		_tween.tween_property(_sprite, "modulate:a", 1.0, PLACE_DURATION * 0.6)
		_tween.tween_property(_sprite, "global_position:y", end_pos.y, PLACE_DURATION) \
			.set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)

	_tween.finished.connect(_on_tween_finished)


# Stops a running animation and restores the static flag immediately.
func cancel() -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()
	_tween = null
	is_animating = false
	_hide_temp()


# ======================= HELPERS =======================

func _on_tween_finished() -> void:
	_tween = null
	is_animating = false
	_hide_temp()


func _hide_temp() -> void:
	if _sprite != null:
		_sprite.visible = false
		_sprite.modulate = Color(1, 1, 1, 1)

	var tile_layer = _tile_layer()
	if tile_layer != null:
		var hidden_cell: Vector2i = tile_layer.hide_static_flag
		tile_layer.hide_static_flag = Vector2i(-1, -1)
		_mark_tile_dirty(tile_layer, hidden_cell)


func _tile_layer():
	return _board_node.tile_layer if _board_node != null else null


# Dirties only the sector owning the flag tile. Falls back to a full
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
