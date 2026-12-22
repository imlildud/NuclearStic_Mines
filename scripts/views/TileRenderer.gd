# ==============================================================
# ===================== TILE RENDERER ==========================
# ==============================================================
# Draws the board grid using `_draw()`. Ported from Renderer.js.
#
# The player is drawn INSIDE the _draw() loop, so taller tiles
# (mountains) with a greater `y` correctly overlap the player.
#
# ANIMATION HANDLING:
#   While the player is moving, Game.gd uses a temporary Sprite2D
#   with a high z_index (rendered on top of everything). The
#   TileRenderer HIDES the static player during that time by
#   checking `hide_static_player`. When the animation finishes,
#   Game.gd sets `hide_static_player = false` and the player is
#   drawn again in the _draw() loop (respecting tile order).
#
# HEIGHT SCALING:
#   The character scale and offset depend on the current tile's
#   height (from Renderer.js heightOffsetCache).

extends Node2D

const TILE_SIZE: int = 90
const BIOME_PATH := "res://assets/sprites/tiles/%s/"
const GLOBAL_PATH := "res://assets/sprites/tiles/"
const CHARACTER_PATH := "res://assets/sprites/characters/"

# --- Character visual tuning (from Renderer.js) ---
const HEIGHT_MULT: float = 1.25
const WIDTH_MULT: float = 1.15
const Y_LIFT: float = 5.0

# --- Height scale map (from Renderer.js heightOffsetCache) ---
const HEIGHT_SCALE_MAP: Dictionary = {1: 1.05, 2: 1.08, 3: 1.10, 4: 1.12}

# Viewport culling (see BoardViewport.gd). Preload instead of class_name
# so the file works the moment it is copied into the project.
const BOARD_VIEWPORT_SCRIPT := preload("res://scripts/views/BoardViewport.gd")

# ======================= STATE =======================

var board: Array = []
var player = null
var zone: String = "backyard"

# Sprite cache: name -> Texture2D
var _images: Dictionary = {}

# When true, the static player is NOT drawn (a temporary Sprite2D
# is being used by Game.gd for the movement animation).
var hide_static_player: bool = false

# Tile whose flag layer is hidden while FlagAnimator plays its temporary
# sprite above everything. (-1, -1) hides nothing.
var hide_static_flag: Vector2i = Vector2i(-1, -1)

# Extra tiles drawn beyond the visible rect (Render Distance setting,
# 0-4). Set by Game.gd from the save; default 2.
var _render_margin: int = 2


func set_render_margin(margin: int) -> void:
	_render_margin = clampi(margin, 0, 4)


# ======================= INIT =======================

func init_renderer(current_zone: String) -> void:
	zone = current_zone
	_load_images()


func set_board(new_board: Array) -> void:
	board = new_board
	hide_static_flag = Vector2i(-1, -1)
	queue_redraw()


func set_player(p) -> void:
	player = p


# Visible tile range from the camera (+ Render Distance margin).
# BoardViewport.visible_range() is static: it reads the camera and
# the viewport from this renderer itself, and falls back to the
# whole board when there is no camera yet.
func _get_visible_range(board_size: int) -> Rect2i:
	return BOARD_VIEWPORT_SCRIPT.visible_range(self, board_size, TILE_SIZE, _render_margin)


# ======================= SPRITE LOADING =======================

func _load_images() -> void:
	_images.clear()

	var biome_textures: Array = [
		"tile", "mountain1", "mountain2", "mountain3", "mountain4",
		"hide", "natural", "pit", "pit_hide", "safepit",
		"puddle", "puddle_hide", "quicksand",
		"cactus", "pipe", "smoke", "nest", "nest_marked", "nest_jumpmarked", "nest_open",
		"barrel", "toxic",
		"spikes_off", "spikes_prepared", "spikes_on", "spikes_hide",
		"stalagmite", "geyser", "geyser_smoke", "geyser_hotsmoke",
		"eggs", "eggs_marked", "eggs_jumpmarked", "eggs_open",
		"nitrogen_barrel", "nitrogen",
		"fireplace", "fireplace_off", "heat", "ice_puddle", "ice_puddle_hide",
		"ice_spikes_off", "ice_spikes_prepared", "ice_spikes_on", "ice_spikes_hide",
		"fragileice", "fragileice_broken", "fragileice_hide"
	]

	var global_textures: Array = [
		"start", "mine",
		"flagged", "flaggoal", "jumpflag", "markedjumpflag",
		"marked", "memory_a", "memory_b", "memory_c", "treasure",
		"1", "2", "3", "4", "5", "6", "7", "8", "9", "question"
	]

	var character_textures: Array = [
		"chef", "mosquito", "mommy", "scout", "student",
		"dummie", "charlie", "joni", "ru", "deathpal"
	]

	# Biome folder first: hazards/obstacles moved there by biome. Fall
	# back to the global tile folder for shared assets like mines.
	for name in biome_textures:
		var biome_path: String = BIOME_PATH % zone + name + ".png"
		var global_path: String = GLOBAL_PATH + name + ".png"
		if ResourceLoader.exists(biome_path):
			_images[name] = load(biome_path)
		elif ResourceLoader.exists(global_path):
			_images[name] = load(global_path)

	for name in global_textures:
		if _images.has(name):
			continue
		var path: String = GLOBAL_PATH + name + ".png"
		if ResourceLoader.exists(path):
			_images[name] = load(path)

	for name in character_textures:
		var path: String = CHARACTER_PATH + name + ".png"
		if ResourceLoader.exists(path):
			_images[name] = load(path)


# ======================= PUBLIC HELPERS =======================

# Returns the world position of the given tile (top-left of the tile).
func tile_to_world(tile_pos: Vector2i) -> Vector2:
	var board_size: int = board.size()
	var half: float = (board_size * TILE_SIZE) / 2.0
	return Vector2(
		tile_pos.x * TILE_SIZE - half + TILE_SIZE / 2.0,
		tile_pos.y * TILE_SIZE - half + TILE_SIZE / 2.0
	)


# Returns the visual transform the player would have at the given tile:
#   - position: world position of the character sprite center
#   - scale: Vector2 scale for the sprite
# Used by Game.gd to place the temporary Sprite2D during the animation.
func get_player_visual_transform(tile_pos: Vector2i) -> Dictionary:
	var tile_world_pos: Vector2 = tile_to_world(tile_pos)

	if player == null:
		return {"position": tile_world_pos, "scale": Vector2.ONE}

	var player_type: String = player.get_type()
	var tex: Texture2D = _images.get(player_type, null)
	if tex == null:
		return {"position": tile_world_pos, "scale": Vector2.ONE}

	var tex_size: Vector2 = tex.get_size()
	var tile_size: float = float(TILE_SIZE)

	var height: int = _get_tile_height_at(tile_pos)
	var height_scale: float = HEIGHT_SCALE_MAP.get(height, 1.0)

	var target_height: float = tile_size * HEIGHT_MULT * height_scale
	var scale_y: float = target_height / tex_size.y
	var scale_x: float = scale_y * WIDTH_MULT

	var effective_tile_size: float = tile_size * height_scale
	var y_offset: float = (target_height - effective_tile_size) * 1.5 + Y_LIFT

	var position: Vector2 = tile_world_pos + Vector2(0, -y_offset)

	return {
		"position": position,
		"scale": Vector2(scale_x, scale_y)
	}


# Returns the current texture for the player (from the cache).
func get_player_texture() -> Texture2D:
	if player == null:
		return null
	return _images.get(player.get_type(), null)


# Returns a cached tile texture by sprite name (e.g. "flagged").
func get_texture(name: String) -> Texture2D:
	return _images.get(name, null)


# Hazard sprite name for a tile: marked nests show their marked art
# until stepped (stepping changes hazardtype to nest_open).
func get_hazard_sprite_name(tile) -> String:
	var hazard: String = tile.get_hazardtype()
	if hazard == "nest" and tile.is_marked():
		return "nest_jumpmarked" if tile.is_jumpflagged() else "nest_marked"
	return hazard


# Obstacle sprite name for a tile, including spike states.
func get_obstacle_sprite_name(tile) -> String:
	var obstacle: String = tile.get_obstacletype()
	if obstacle == "spikes" or obstacle == "ice_spikes":
		var spike_state: String = tile.get_spike_state()
		if spike_state == "prepared":
			return obstacle + "_prepared"
		if spike_state == "on":
			return obstacle + "_on"
		return obstacle + "_off"
	return obstacle


# Visual transform for a flag sitting on the given tile. The temporary
# sprite is centered, so this returns its center position plus the
# square size it is drawn at (the caller derives the sprite scale from
# the texture size). Mirrors TileRenderer._draw_flag_layer().
func get_flag_visual_transform(tile_pos: Vector2i) -> Dictionary:
	if board.is_empty():
		return {"position": Vector2.ZERO, "size": float(TILE_SIZE)}

	var board_size: int = board.size()
	var half: float = (board_size * TILE_SIZE) / 2.0
	var draw_x: float = tile_pos.x * TILE_SIZE - half
	var draw_y: float = tile_pos.y * TILE_SIZE - half

	var height: int = _get_tile_height_at(tile_pos)
	var obj_offset: Vector2 = _get_object_offset(height)
	var obj_size: float = _get_object_size(height)

	# Same top-left as _draw_flag_layer(): the flag is lifted 30%.
	var top_left := Vector2(
		draw_x - obj_offset.x,
		draw_y - obj_offset.y - obj_size * 0.3
	)
	return {
		"position": top_left + Vector2(obj_size, obj_size) * 0.5,
		"size": obj_size
	}


# ======================= MAIN DRAW =======================

func _draw() -> void:
	if board.is_empty() or player == null:
		return

	var board_size: int = board.size()
	var half: float = (board_size * TILE_SIZE) / 2.0

	# Viewport culling: only the tiles around the camera are drawn.
	# The player tile is always inside (the camera follows the player).
	var vis: Rect2i = _get_visible_range(board_size)
	for x in range(vis.position.x, vis.end.x):
		for y in range(vis.position.y, vis.end.y):
			var tile = board[x][y]
			var draw_x: float = x * TILE_SIZE - half
			var draw_y: float = y * TILE_SIZE - half
			var height: int = tile.get_tileheight()

			var mountain_offset: Vector2 = _get_mountain_offset(height)
			var obj_offset: Vector2 = _get_object_offset(height)
			var obj_size: float = _get_object_size(height)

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
				_draw_sprite(get_hazard_sprite_name(tile), draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 2: obstacle
			var obstacle: String = tile.get_obstacletype()
			if obstacle != "none" and not tile.is_hide():
				_draw_sprite(get_obstacle_sprite_name(tile), draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 3: hazard count
			var count: int = tile.get_hazardcount()
			if count > 0 and not tile.is_hide() and obstacle == "none" and hazard == "none":
				var has_delirium: bool = player.has_keychain("delirium")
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

			# Layer 4.5: cover markers
			if tile.have_treasure():
				_draw_sprite("treasure", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			if tile.is_hide() and player.has_keychain("horizon"):
				if obstacle == "puddle":
					_draw_sprite("puddle_hide", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)
				if obstacle == "ice_puddle":
					_draw_sprite("ice_puddle_hide", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)
				if obstacle == "spikes" or obstacle == "ice_spikes":
					_draw_sprite(obstacle + "_hide", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)
				if obstacle == "pit":
					_draw_sprite("pit_hide", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 5: damage ratio (toxic)
			if tile.get_damageratio():
				_draw_sprite("toxic", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 5.1: fireplace heat overlay (center + cardinal cross).
			# Lit heat tiles are unhideable, so draw them even if vision
			# would otherwise cover the tile.
			if tile.is_heat():
				_draw_sprite("heat", draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

			# Layer 6: flag / marked / jump flag
			# Hidden while FlagAnimator shows the temporary sprite.
			if hide_static_flag != Vector2i(x, y):
				_draw_flag_layer(tile, draw_x, draw_y, obj_offset, obj_size)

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
			if not hide_static_player:
				if player.get_pos_x() == x and player.get_pos_y() == y and not tile.is_smoke():
					_draw_player(draw_x, draw_y, obj_offset, obj_size)

			# Layer 9: smoke (pipe smoke / geyser smoke / hot geyser smoke)
			if tile.is_smoke():
				var smoke_sprite: String = "smoke"
				if tile.has_method("get_smoke_sprite_name"):
					var resolved: String = tile.get_smoke_sprite_name()
					if resolved != "":
						smoke_sprite = resolved
				_draw_sprite(smoke_sprite, draw_x - obj_offset.x, draw_y - obj_offset.y, obj_size)

# ======================= PLAYER DRAW (STATIC) =======================

func _draw_player(draw_x: float, draw_y: float, obj_offset: Vector2, obj_size: float) -> void:
	var tex: Texture2D = _images.get(player.get_type(), null)
	if tex == null:
		return

	var tex_size: Vector2 = tex.get_size()
	if tex_size == Vector2.ZERO:
		return

	var player_height: float = obj_size * HEIGHT_MULT
	var scale_y: float = player_height / tex_size.y
	var scale_x: float = scale_y * WIDTH_MULT

	var y_offset: float = (player_height - obj_size) * 1.5 + Y_LIFT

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
	var has_delirium: bool = player.has_keychain("delirium")
	var is_marked: bool = tile.is_marked()
	var is_flagged: bool = tile.is_flagged()
	var is_jumpflagged: bool = tile.is_jumpflagged()
	var is_smoke: bool = tile.is_smoke()
	var is_marked_jump_flag: bool = is_jumpflagged and is_marked
	var hazard_type: String = tile.get_hazardtype()
	var should_show_as_flagged: bool = has_delirium and is_marked

	# Marked nests are drawn as their full replacement sprite in the
	# hazard layer; delirium still shows the generic flagged overlay.
	if is_marked and hazard_type == "nest" and not is_smoke:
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


# ======================= OFFSET HELPERS =======================

func _get_mountain_offset(height: int) -> Vector2:
	if height == 0:
		return Vector2.ZERO
	var scale_map: Dictionary = {1: 1.15, 2: 1.35, 3: 1.55, 4: 1.75}
	var scale: float = scale_map.get(height, 1.0)
	var size: float = TILE_SIZE * scale
	return Vector2(size - TILE_SIZE, size - TILE_SIZE)


func _get_object_size(height: int) -> float:
	if height == 0:
		return TILE_SIZE
	var scale_map: Dictionary = {1: 1.1, 2: 1.18, 3: 1.28, 4: 1.38}
	return TILE_SIZE * scale_map.get(height, 1.0)


func _get_object_offset(height: int) -> Vector2:
	if height == 0:
		return Vector2.ZERO
	var push_x: Dictionary = {1: 0.15, 2: 0.30, 3: 0.50, 4: 0.68}
	var push_y: Dictionary = {1: 0.13, 2: 0.31, 3: 0.51, 4: 0.70}
	return Vector2(
		TILE_SIZE * push_x.get(height, 0.0),
		TILE_SIZE * push_y.get(height, 0.0)
	)


func _get_tile_height_at(tile_pos: Vector2i) -> int:
	if board.is_empty():
		return 0
	if tile_pos.x < 0 or tile_pos.x >= board.size():
		return 0
	if tile_pos.y < 0 or tile_pos.y >= board.size():
		return 0
	return board[tile_pos.x][tile_pos.y].get_tileheight()


# ======================= DRAW HELPERS =======================

func _draw_sprite(name: String, x: float, y: float, size: float) -> void:
	var tex: Texture2D = _images.get(name, null)
	if tex == null:
		return
	draw_texture_rect(tex, Rect2(x, y, size, size), false)
