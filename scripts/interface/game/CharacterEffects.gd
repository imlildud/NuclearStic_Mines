# CharacterEffects.gd — status effect shaders on the board character.
#
# The shaders in res://shaders/burned_effect.gdshader and
# frozen_effect.gdshader are meant for a Sprite2D showing the whole
# character texture. The game renders the character in two places:
#   - AnimSprite (temporary Sprite2D during movement animations)
#   - the static player drawn inside its TileSector's tile loop
#
# This node polls the player once per frame (and can be refreshed
# explicitly after a turn) and keeps both representations in sync:
#   - burned: unique on/off overlay (no stacking)
#   - frozen: overlay strength follows frozen percentage
#
# The static overlay is a Sprite2D child of the player's owning sector,
# so it follows the sector's visibility and draws in the same place as
# the static player. It never dirties a sector: the shader animates on
# the GPU with TIME.

extends Node

const BURNED_SHADER := "res://shaders/burned_effect.gdshader"
const FROZEN_SHADER := "res://shaders/frozen_effect.gdshader"
const FUELED_SHADER := "res://shaders/fueled_effect.gdshader"
const OVERLAY_NAME := "PlayerEffectOverlay"

var _tile_layer = null
var _anim_sprite: Sprite2D = null
var _overlay: Sprite2D = null
var _burned_mat: ShaderMaterial = null
var _frozen_mat: ShaderMaterial = null
var _fueled_mat: ShaderMaterial = null
var _last_burned: bool = false
var _last_frozen: float = -1.0
var _last_fueled: float = -1.0


# ======================= SETUP =======================

func setup(tile_layer, anim_sprite: Sprite2D) -> void:
	_tile_layer = tile_layer
	_anim_sprite = anim_sprite
	_ensure_materials()
	refresh()


func _ensure_materials() -> void:
	if _burned_mat == null:
		_burned_mat = ShaderMaterial.new()
		var burned_shader = load(BURNED_SHADER)
		if burned_shader == null:
			push_error("[CharacterEffects] Shader not found at " + BURNED_SHADER)
		_burned_mat.shader = burned_shader
		_burned_mat.set_shader_parameter("burned_amount", 0.0)
	if _frozen_mat == null:
		_frozen_mat = ShaderMaterial.new()
		var frozen_shader = load(FROZEN_SHADER)
		if frozen_shader == null:
			push_error("[CharacterEffects] Shader not found at " + FROZEN_SHADER)
		_frozen_mat.shader = frozen_shader
		_frozen_mat.set_shader_parameter("frozen_amount", 0.0)
	if _fueled_mat == null:
		_fueled_mat = ShaderMaterial.new()
		var fueled_shader = load(FUELED_SHADER)
		if fueled_shader == null:
			push_error("[CharacterEffects] Shader not found at " + FUELED_SHADER)
		_fueled_mat.shader = fueled_shader
		_fueled_mat.set_shader_parameter("fueled_amount", 0.0)


func _process(_delta: float) -> void:
	refresh()


# ======================= STATE =======================

# Reads the current player state and updates the shader material(s).
# Safe to call every frame; shader params only change when values flip.
func refresh() -> void:
	_ensure_materials()
	var player = GameManager.player
	if player == null or not is_instance_valid(player):
		_apply_state(false, 0.0, 0.0, null)
		return

	var burned: bool = player.has_method("has_effect") and player.has_effect("burned")
	var frozen_amount: float = 0.0
	if not burned and player.has_method("get_frozen_percent"):
		frozen_amount = clampf(float(player.get_frozen_percent()) / 100.0, 0.0, 1.0)
	var fueled_amount: float = 0.0
	if not burned and player.has_method("has_effect") and player.has_effect("fueled"):
		var effect: Dictionary = {}
		if player.has_method("get_effect"):
			effect = player.get_effect("fueled")
		var duration: float = float(effect.get("duration", CharacterModel.FUELED_DURATION))
		var left: float = float(effect.get("time_left", 0.0))
		if duration > 0.0:
			fueled_amount = clampf(left / duration, 0.0, 1.0)
		else:
			fueled_amount = 1.0

	_apply_state(burned, frozen_amount, fueled_amount, player)


func _apply_state(burned: bool, frozen_amount: float, fueled_amount: float = 0.0, player = null) -> void:
	if burned != _last_burned:
		_last_burned = burned
		_burned_mat.set_shader_parameter("burned_amount", 1.0 if burned else 0.0)
	if absf(frozen_amount - _last_frozen) > 0.001:
		_last_frozen = frozen_amount
		_frozen_mat.set_shader_parameter("frozen_amount", frozen_amount)
	if absf(fueled_amount - _last_fueled) > 0.001:
		_last_fueled = fueled_amount
		_fueled_mat.set_shader_parameter("fueled_amount", fueled_amount)

	# Precedence: Burned > Fueled > Frozen (a sprite has one material).
	var mat: Material = null
	if burned:
		mat = _burned_mat
	elif fueled_amount > 0.001:
		mat = _fueled_mat
	elif frozen_amount > 0.001:
		mat = _frozen_mat

	if _anim_sprite != null and is_instance_valid(_anim_sprite):
		if _anim_sprite.material != mat:
			_anim_sprite.material = mat

	if mat == null:
		_hide_overlay(true)
		return
	if player == null:
		_hide_overlay(true)
		return
	_sync_overlay(mat, player)


# Clears both sprites and the static overlay (used when leaving Game).
func reset() -> void:
	_last_burned = false
	_last_frozen = -1.0
	_last_fueled = -1.0
	if _burned_mat != null:
		_burned_mat.set_shader_parameter("burned_amount", 0.0)
	if _frozen_mat != null:
		_frozen_mat.set_shader_parameter("frozen_amount", 0.0)
	if _fueled_mat != null:
		_fueled_mat.set_shader_parameter("fueled_amount", 0.0)
	if _anim_sprite != null and is_instance_valid(_anim_sprite):
		_anim_sprite.material = null
	_hide_overlay(true)


# ======================= STATIC OVERLAY =======================

func _sync_overlay(mat: Material, player) -> void:
	if _tile_layer == null or not is_instance_valid(_tile_layer):
		_hide_overlay(true)
		return
	if _tile_layer.get("hide_static_player") == true:
		_hide_overlay(false)
		return
	var board = _tile_layer.get("board")
	if not (board is Array) or board.is_empty():
		_hide_overlay(false)
		return
	var cell := Vector2i(player.get_pos_x(), player.get_pos_y())
	if cell.x < 0 or cell.y < 0 or cell.x >= board.size():
		_hide_overlay(false)
		return
	var column = board[cell.x]
	if not (column is Array) or cell.y >= column.size():
		_hide_overlay(false)
		return
	var tile = column[cell.y]
	if tile != null and tile.has_method("is_smoke") and tile.is_smoke():
		_hide_overlay(false)
		return

	var sector = null
	if _tile_layer.has_method("get_sector_for_cell"):
		sector = _tile_layer.get_sector_for_cell(cell)
	if sector == null:
		_hide_overlay(false)
		return

	var tex: Texture2D = null
	if _tile_layer.has_method("get_player_texture"):
		tex = _tile_layer.get_player_texture()
	if tex == null:
		_hide_overlay(false)
		return

	var overlay: Sprite2D = _ensure_overlay(sector)
	if overlay == null:
		return
	if overlay.material != mat:
		overlay.material = mat
	overlay.texture = tex

	# Mirror TileSector._draw_player() exactly so the overlay sits on top
	# of the static player with no visual offset.
	var transform: Dictionary
	if _tile_layer.has_method("get_player_static_transform"):
		transform = _tile_layer.get_player_static_transform(cell)
	elif _tile_layer.has_method("get_player_visual_transform"):
		transform = _tile_layer.get_player_visual_transform(cell)
	else:
		_hide_overlay(false)
		return
	if transform.has("position"):
		overlay.position = transform["position"]
	if transform.has("scale"):
		overlay.scale = transform["scale"]
	overlay.rotation = 0.0
	overlay.visible = true


func _ensure_overlay(sector) -> Sprite2D:
	if _overlay != null and is_instance_valid(_overlay):
		if _overlay.get_parent() != sector:
			_overlay.reparent(sector)
		return _overlay
	_overlay = Sprite2D.new()
	_overlay.name = OVERLAY_NAME
	_overlay.centered = true
	_overlay.visible = false
	sector.add_child(_overlay)
	return _overlay


func _hide_overlay(clear_material: bool) -> void:
	if _overlay == null or not is_instance_valid(_overlay):
		return
	_overlay.visible = false
	if clear_material:
		_overlay.material = null
