# ==============================================================
# ======================== TILE SECTOR =========================
# ==============================================================
# One 8x8 tile block of the board. Owns its own CanvasItem _draw()
# and draws only the tiles inside its clipped `tile_rect`, using the
# same layer order as the old monolithic TileRenderer._draw().
#
# Sectors are children of TileRenderer. They are drawn in creation
# order (top-to-bottom rows, left-to-right within a row), so lower
# sectors overlap upper ones and the mountain/player overlap stays
# intact. Dirtying one cell only calls queue_redraw() on its sector.

extends Node2D
class_name TileSector

const TILE_SIZE: int = 90
const CLOT_SIZE_SCALE: float = 0.5

var renderer = null
var origin: Vector2i = Vector2i.ZERO
var sector_size: Vector2i = Vector2i.ZERO
var tile_rect: Rect2i = Rect2i()
var dirty_marks: int = 0
var draw_count: int = 0
var _pending_redraw: bool = false

# Test hook: when true, _draw records the order of key layers drawn.
var record_draw_order: bool = false
var draw_trace: Array = []


func setup(r, rect: Rect2i) -> void:
	renderer = r
	tile_rect = rect
	origin = rect.position
	sector_size = rect.size
	name = "Sector_%d_%d" % [
		int(rect.position.x / 8),
		int(rect.position.y / 8)
	]


func mark_dirty() -> void:
	dirty_marks += 1
	_pending_redraw = true
	queue_redraw()


func has_pending_redraw() -> bool:
	return _pending_redraw


func _draw() -> void:
	_pending_redraw = false
	draw_count += 1
	if record_draw_order:
		draw_trace.clear()
	if renderer == null or renderer.board.is_empty() or renderer.player == null:
		return

	var r = renderer
	var board: Array = r.board
	var board_size: int = board.size()
	var half: float = (board_size * TILE_SIZE) / 2.0

	# Same per-tile loop order and layers as the original renderer,
	# restricted to this sector's clipped tile rectangle.
	for x in range(tile_rect.position.x, tile_rect.end.x):
		for y in range(tile_rect.position.y, tile_rect.end.y):
			var tile = board[x][y]
			var draw_x: float = x * TILE_SIZE - half
			var draw_y: float = y * TILE_SIZE - half
			var height: int = tile.get_tileheight()

			var mountain_offset: Vector2 = r._get_mountain_offset(height)
			var obj_offset: Vector2 = r._get_object_offset(height)
			var obj_size: float = r._get_object_size(height)

			# Layer 0: base / mountain
			if height == 0:
				_draw_sprite("tile", draw_x, draw_y, TILE_SIZE)
			else:
				_draw_sprite(
					"mountain" + str(height),
					draw_x - mountain_offset.x,
					draw_y - mountain_offset.y,
					TILE_SIZE + mountain_offset.x
				)

			# Layer 1: hazard
			var hazard: String = tile.get_hazardtype()
			if hazard != "none" and (not tile.is_hide() or tile.is_marked()):
				_draw_sprite(r.get_hazard_sprite_name(tile), draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 2: obstacle (chimney is drawn 2x tall, bottom-anchored)
			var obstacle: String = tile.get_obstacletype()
			if obstacle != "none" and not tile.is_hide():
				var obstacle_rect: Rect2 = r.get_obstacle_visual_rect(
					obstacle,
					draw_x - obj_offset.x,
					draw_y - obj_offset.y,
					obj_size
				)
				_draw_sprite_rect(r.get_obstacle_sprite_name(tile), obstacle_rect)

			# Layer 2.1: oil fire shader, in the oil/obstacle layer so
			# flags, character and HUD draw above the flames.
			if tile.is_oil() and tile.get_fuel() > 0.001 and not tile.is_hide():
				if r.draw_oil_fire(self, Vector2i(x, y)):
					if record_draw_order:
						draw_trace.append("fire")

			# Layer 3: hazard count
			var count: int = tile.get_hazardcount()
			if count > 0 and not tile.is_hide() and obstacle == "none" and hazard == "none":
				var has_delirium: bool = r.player.has_keychain("delirium")
				var texture_name: String = str(count)
				if has_delirium:
					texture_name = "question"
				_draw_sprite(texture_name, draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 4: cover
			if tile.is_hide():
				if height == 0:
					_draw_sprite("hide", draw_x, draw_y, TILE_SIZE)
				else:
					_draw_sprite("hide", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 4.2: blood clot (half-size, centered, drawn over fog / cover)
			if tile.has_clot():
				var clot_size: float = obj_size * CLOT_SIZE_SCALE
				var clot_inset: float = (obj_size - clot_size) * 0.5
				_draw_sprite(
					"clot",
					draw_x - obj_offset.x + clot_inset,
					draw_y - obj_offset.y + clot_inset,
					clot_size
				)

			# Layer 4.5: cover markers
			if tile.have_treasure():
				_draw_sprite("treasure", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			if tile.is_hide() and r.player.has_keychain("horizon"):
				if obstacle == "puddle":
					_draw_sprite("puddle_hide", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)
				if obstacle == "ice_puddle":
					_draw_sprite("ice_puddle_hide", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)
				if obstacle == "spikes" or obstacle == "ice_spikes" or obstacle == "scrap_spikes":
					_draw_sprite(obstacle + "_hide", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)
				if obstacle == "pit":
					_draw_sprite("pit_hide", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)
				if obstacle == "fragile_ice" or obstacle == "fragile_ice_broken":
					_draw_sprite("fragileice_hide", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 5: damage ratio (toxic / nitrogen)
			if tile.get_damageratio():
				_draw_sprite(r.get_damageratio_sprite_name(tile), draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 5.1: heat overlay (fireplace cross / chimney 3x3).
			# Lit oil counts as heat for gameplay but draws its own fire
			# shader layer, not the heat.png cross.
			if tile.has_heat_overlay():
				_draw_sprite("heat", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 6: flag / marked / jump flag
			if r.hide_static_flag != Vector2i(x, y):
				var shows_flag: bool = (tile.is_marked() or tile.is_flagged() \
					or tile.is_jumpflagged()) and not tile.is_smoke()
				_draw_flag_layer(tile, draw_x, draw_y, obj_offset, obj_size)
				if record_draw_order and shows_flag:
					draw_trace.append("flag")

			# Layer 6.5: memory markers
			if tile.has_memory_marker():
				var marker: String = tile.get_memory_marker()
				var marker_height: float = obj_size * 1.1
				_draw_sprite(
					"memory_" + marker,
					draw_x - obj_offset.x,
					draw_y - obj_offset.y - (marker_height - obj_size),
					obj_size
				)

			# Layer 7: start tile
			if tile.is_start():
				_draw_sprite("start", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 7.5: pals
			var pal_type: String = tile.get_pal_type()
			var pal_alive: bool = tile.is_pal_alive()
			if pal_type != "none" and not tile.is_smoke():
				var should_draw: bool = (pal_type != "joni") or (pal_type == "joni" and not tile.is_hide())
				if should_draw:
					var goal_height: float = obj_size * 1.3
					var sprite_name: String = pal_type
					if not pal_alive:
						sprite_name = "deathpal"
					_draw_sprite(
						sprite_name,
						draw_x - obj_offset.x,
						draw_y - obj_offset.y - (goal_height - obj_size),
						obj_size
					)

			# Layer 7.6: flag goal
			if tile.is_flaggoal():
				_draw_sprite("flaggoal", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 8: player character (static, hidden during animation)
			if not r.hide_static_player:
				if r.player.get_pos_x() == x and r.player.get_pos_y() == y and not tile.is_smoke():
					_draw_player(draw_x, draw_y, obj_offset, obj_size)
					if record_draw_order:
						draw_trace.append("player")

			# Layer 9: smoke (pipe smoke / geyser smoke / hot geyser smoke)
			_draw_smoke_layer(tile, Vector2i(x, y), draw_x, draw_y, obj_offset, obj_size)


# ======================= SMOKE LAYER =======================

func _draw_smoke_layer(
	tile, cell: Vector2i, draw_x: float, draw_y: float,
	obj_offset: Vector2, obj_size: float
) -> void:
	var sx: float = draw_x - obj_offset.x
	var sy: float = draw_y - obj_offset.y

	var fades: Dictionary = renderer._geyser_smoke_fades
	if fades.has(cell):
		var state: Dictionary = fades[cell]
		var leaving: String = str(state.get("leaving_sprite", ""))
		var leaving_alpha: float = float(state.get("leaving_alpha", 0.0))
		if leaving != "" and leaving_alpha > 0.0:
			_draw_sprite(leaving, sx, sy, obj_size, leaving_alpha)
		var sprite: String = str(state.get("sprite", ""))
		var alpha: float = float(state.get("alpha", 0.0))
		if sprite != "" and alpha > 0.0:
			_draw_sprite(sprite, sx, sy, obj_size, alpha)
		return

	if tile.is_smoke():
		var smoke_sprite: String = "smoke"
		if tile.has_method("get_smoke_sprite_name"):
			var resolved: String = tile.get_smoke_sprite_name()
			if resolved != "":
				smoke_sprite = resolved
		_draw_sprite(smoke_sprite, sx, sy, obj_size)


# ======================= PLAYER DRAW (STATIC) =======================

func _draw_player(draw_x: float, draw_y: float, obj_offset: Vector2, obj_size: float) -> void:
	var tex: Texture2D = renderer._images.get(renderer.player.get_type(), null)
	if tex == null:
		return

	var tex_size: Vector2 = tex.get_size()
	if tex_size == Vector2.ZERO:
		return

	var player_height: float = obj_size * renderer.HEIGHT_MULT
	var scale_y: float = player_height / tex_size.y
	var scale_x: float = scale_y * renderer.WIDTH_MULT

	var y_offset: float = (player_height - obj_size) * 1.5 + renderer.Y_LIFT

	var draw_player_x: float = draw_x - obj_offset.x
	var draw_player_y: float = draw_y - obj_offset.y - y_offset

	var center: Vector2 = Vector2(
		draw_player_x + obj_size / 2.0,
		draw_player_y + player_height / 2.0
	)

	draw_set_transform(center, 0.0, Vector2(scale_x, scale_y))
	draw_texture_rect(
		tex,
		Rect2(-tex_size.x / 2.0, -tex_size.y / 2.0, tex_size.x, tex_size.y),
		false
	)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)


# ======================= FLAG LAYER =======================

func _draw_flag_layer(tile, draw_x: float, draw_y: float, obj_offset: Vector2, obj_size: float) -> void:
	var has_delirium: bool = renderer.player.has_keychain("delirium")
	var is_marked: bool = tile.is_marked()
	var is_flagged: bool = tile.is_flagged()
	var is_jumpflagged: bool = tile.is_jumpflagged()
	var is_smoke: bool = tile.is_smoke()
	var is_marked_jump_flag: bool = is_jumpflagged and is_marked
	var hazard_type: String = tile.get_hazardtype()
	var should_show_as_flagged: bool = has_delirium and is_marked

	# Marked nests/eggs are drawn as their full replacement sprite in
	# the hazard layer; delirium still shows the generic flagged overlay.
	if is_marked and (hazard_type == "nest" or hazard_type == "eggs" or hazard_type == "scrapnest") and not is_smoke:
		if should_show_as_flagged:
			var nest_flag_height: float = obj_size * 1.3
			_draw_sprite("flagged", draw_x - obj_offset.x, draw_y - obj_offset.y - (nest_flag_height - obj_size), obj_size)
		return
	if is_marked_jump_flag and not is_smoke:
		var flag_height: float = obj_size * 1.3
		var tex: String = "flagged" if should_show_as_flagged else "markedjumpflag"
		_draw_sprite(tex, draw_x - obj_offset.x, draw_y - obj_offset.y - (flag_height - obj_size), obj_size)
	elif is_marked and not is_smoke:
		var flag_height: float = obj_size * 1.3
		var tex: String = "flagged" if should_show_as_flagged else "marked"
		_draw_sprite(tex, draw_x - obj_offset.x, draw_y - obj_offset.y - (flag_height - obj_size), obj_size)
	elif is_flagged and not is_smoke:
		var flag_height: float = obj_size * 1.3
		_draw_sprite("flagged", draw_x - obj_offset.x, draw_y - obj_offset.y - (flag_height - obj_size), obj_size)
	elif is_jumpflagged and not is_smoke:
		var flag_height: float = obj_size * 1.3
		_draw_sprite("jumpflag", draw_x - obj_offset.x, draw_y - obj_offset.y - (flag_height - obj_size), obj_size)


# ======================= DRAW HELPERS =======================

func _draw_sprite(name: String, x: float, y: float, size: float, alpha: float = 1.0) -> void:
	_draw_sprite_rect(name, Rect2(x, y, size, size), alpha)


func _draw_sprite_rect(name: String, rect: Rect2, alpha: float = 1.0) -> void:
	var tex: Texture2D = renderer._images.get(name, null)
	if tex == null:
		return
	draw_texture_rect(tex, rect, false, Color(1.0, 1.0, 1.0, alpha))
