# ==============================================================
# ===================== TILE RENDERER ==========================
# ==============================================================
# Owns the board data/sprite cache and builds 8x8 TileSector child
# nodes that actually draw the grid (ported from Renderer.js). Each
# sector clips to the board bounds and draws only its own tiles, so a
# visual change can dirty just the sector(s) it touches.
#
# The player is drawn INSIDE each sector's tile loop, and sectors are
# ordered top-to-bottom / left-to-right, so taller tiles (mountains)
# with a greater `y` correctly overlap the player.
#
# ANIMATION HANDLING:
#   While the player is moving, Game.gd uses a temporary Sprite2D
#   with a high z_index (rendered on top of everything). The
#   TileRenderer HIDES the static player during that time by
#   checking `hide_static_player`. When the animation finishes,
#   Game.gd sets `hide_static_player = false` and the owning sector is
#   dirtied so the player is drawn again inside its tile loop
#   (respecting tile order).
#
# HEIGHT SCALING:
#   The character scale and offset depend on the current tile's
#   height (from Renderer.js heightOffsetCache).

extends Node2D

const TILE_SIZE: int = 90
const SECTOR_SIZE: int = 8
const BIOME_PATH := "res://assets/sprites/tiles/%s/"
const GLOBAL_PATH := "res://assets/sprites/tiles/"
const CHARACTER_PATH := "res://assets/sprites/characters/"

# --- Character visual tuning (from Renderer.js) ---
const HEIGHT_MULT: float = 1.25
const WIDTH_MULT: float = 1.15
const Y_LIFT: float = 5.0

# Chimneys are drawn twice as tall as wide, unlike other square
# obstacles, and anchored to the bottom of their tile.
const CHIMNEY_HEIGHT_MULT: float = 2.0

# --- Height scale map (from Renderer.js heightOffsetCache) ---
const HEIGHT_SCALE_MAP: Dictionary = {1: 1.05, 2: 1.08, 3: 1.10, 4: 1.12}

# Viewport culling (see BoardViewport.gd). Preload instead of class_name
# so the file works the moment it is copied into the project.
const BOARD_VIEWPORT_SCRIPT := preload("res://scripts/views/BoardViewport.gd")
const TILE_SECTOR_SCRIPT := preload("res://scripts/views/TileSector.gd")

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
# Cached visible tile range: update_sector_visibility() only toggles
# sector visibility when the camera/margin changes this range.
var _last_visible_range: Rect2i = Rect2i(-1, -1, -1, -1)

# Sector children (8x8 tile blocks) and lookup grid by sector coord.
var sectors: Array = []
var _sector_grid: Dictionary = {}

# Registry of cells that currently need per-frame animation. Only these
# cells are visited by _process(); the board is never scanned there.
# Value: Dictionary of animation flags, e.g. {"geyser_fade": true}.
# Future animated hazards register here through register_active_cell().
var active_cells: Dictionary = {}

# Visual fade state for geyser smoke overlays, keyed by Vector2i tile.
# Each entry holds the current sprite + alpha and an optional outgoing
# sprite + alpha so off->boiling fades in, boiling->on crossfades and
# on->off fades out naturally.
var _geyser_smoke_fades: Dictionary = {}
const GEYSER_SMOKE_FADE_TIME: float = 0.5
const GEYSER_SMOKE_SPRITES: Array[String] = ["geyser_smoke", "geyser_hotsmoke"]
const GEYSER_FADE_ANIM_ID := "geyser_fade"

# Lit-oil fire shader drawn by TileSector at the oil/obstacle layer
# (below flags, characters, smoke and the HUD). There is no global
# fire layer above the board.
const FIRE_SHADER_PATH := "res://shaders/fueledfire_effect.gdshader"
var _fire_mesh: QuadMesh = null
var _fire_material: ShaderMaterial = null
var _burning_cells: Dictionary = {}


func _init() -> void:
	set_process(false)


func set_render_margin(margin: int) -> void:
	_render_margin = clampi(margin, 0, 4)
	# Render Distance only toggles sector visibility; no redraw needed.
	update_sector_visibility()


func get_render_margin() -> int:
	return _render_margin


# ======================= INIT =======================

func init_renderer(current_zone: String) -> void:
	zone = current_zone
	_load_images()


func set_board(new_board: Array) -> void:
	board = new_board
	hide_static_flag = Vector2i(-1, -1)
	_geyser_smoke_fades.clear()
	active_cells.clear()
	_burning_cells.clear()
	set_process(false)
	_clear_sectors()
	_build_sectors()
	_refresh_all_smoke_cells()
	_refresh_all_fire_cells()
	_mark_all_sectors_dirty()
	update_sector_visibility()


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
		"armoredtus", "cactus", "pipe", "smoke", "heavy_pipe", "heavy_smoke",
		"heavy_hotsmoke", "oil", "oil_barrel",
		"nest", "nest_marked", "nest_jumpmarked", "nest_open",
		"barrel", "toxic",
		"spikes_off", "spikes_prepared", "spikes_on", "spikes_hide",
		"stalagmite", "geyser", "geyser_smoke", "geyser_hotsmoke",
		"eggs", "eggs_marked", "eggs_jumpmarked", "eggs_open",
		"scrapnest", "scrapnest_marked", "scrapnest_jumpmarked", "scrapnest_open",
		"nitrogen_barrel", "nitrogen",
		"fireplace", "fireplace_off", "chimney", "heat", "ice_puddle", "ice_puddle_hide",
		"ice_spikes_off", "ice_spikes_prepared", "ice_spikes_on", "ice_spikes_hide",
		"scrap_spikes_off", "scrap_spikes_prepared", "scrap_spikes_on", "scrap_spikes_hide",
		"fragileice", "fragileice_broken", "fragileice_hide"
	]

	var global_textures: Array = [
		"start", "mine", "clot",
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


# Returns the transform of the static player as drawn inside
# TileSector._draw_player(): center position and scale. The overlay
# shader sprite uses this so it lines up with the static player.
func get_player_static_transform(tile_pos: Vector2i) -> Dictionary:
	if board.is_empty():
		return {"position": Vector2.ZERO, "scale": Vector2.ONE}
	if player == null:
		return {"position": Vector2.ZERO, "scale": Vector2.ONE}
	var tex: Texture2D = _images.get(player.get_type(), null)
	if tex == null:
		return {"position": Vector2.ZERO, "scale": Vector2.ONE}
	var tex_size: Vector2 = tex.get_size()
	if tex_size == Vector2.ZERO:
		return {"position": Vector2.ZERO, "scale": Vector2.ONE}

	var board_size: int = board.size()
	var half: float = (board_size * TILE_SIZE) / 2.0
	var draw_x: float = tile_pos.x * TILE_SIZE - half
	var draw_y: float = tile_pos.y * TILE_SIZE - half
	var height: int = _get_tile_height_at(tile_pos)
	var obj_offset: Vector2 = _get_object_offset(height)
	var obj_size: float = _get_object_size(height)

	var player_height: float = obj_size * HEIGHT_MULT
	var scale_y: float = player_height / tex_size.y
	var scale_x: float = scale_y * WIDTH_MULT
	var y_offset: float = (player_height - obj_size) * 1.5 + Y_LIFT
	var draw_player_x: float = draw_x - obj_offset.x
	var draw_player_y: float = draw_y - obj_offset.y - y_offset
	var center := Vector2(
		draw_player_x + obj_size / 2.0,
		draw_player_y + player_height / 2.0
	)
	return {
		"position": center,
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


# Hazard sprite name for a tile: marked nests/eggs show their marked
# art until stepped (stepping changes hazardtype to nest_open/eggs_open).
func get_hazard_sprite_name(tile) -> String:
	var hazard: String = tile.get_hazardtype()
	if hazard == "nest" and tile.is_marked():
		return "nest_jumpmarked" if tile.is_jumpflagged() else "nest_marked"
	if hazard == "eggs" and tile.is_marked():
		return "eggs_jumpmarked" if tile.is_jumpflagged() else "eggs_marked"
	if hazard == "scrapnest" and tile.is_marked():
		return "scrapnest_jumpmarked" if tile.is_jumpflagged() else "scrapnest_marked"
	return hazard


# Damage-radius overlay sprite: nitrogen barrels use nitrogen.png,
# regular barrels keep toxic.png.
func get_damageratio_sprite_name(tile) -> String:
	if tile.get_damageratio_kind() == "nitrogen":
		return "nitrogen"
	return "toxic"


# On-board visual rect for an obstacle. Normal obstacles occupy a
# square; the chimney uses a texture twice as tall as wide, anchored
# to the bottom of its tile so it rises upward.
func get_obstacle_visual_rect(obstacle_type: String, x: float, y: float, obj_size: float) -> Rect2:
	var height: float = obj_size
	if obstacle_type == "chimney":
		height = obj_size * CHIMNEY_HEIGHT_MULT
	return Rect2(x, y + obj_size - height, obj_size, height)


# Obstacle sprite name for a tile, including spike and fragile ice states.
func get_obstacle_sprite_name(tile) -> String:
	var obstacle: String = tile.get_obstacletype()
	if obstacle == "spikes" or obstacle == "ice_spikes" or obstacle == "scrap_spikes":
		var spike_state: String = tile.get_spike_state()
		if spike_state == "prepared":
			return obstacle + "_prepared"
		if spike_state == "on":
			return obstacle + "_on"
		return obstacle + "_off"
	if obstacle == "fragile_ice":
		return "fragileice"
	if obstacle == "fragile_ice_broken":
		return "fragileice_broken"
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


# ======================= SECTORS =======================

func _clear_sectors() -> void:
	for sector in sectors:
		if is_instance_valid(sector):
			if sector.get_parent() == self:
				remove_child(sector)
			sector.free()
	sectors.clear()
	_sector_grid.clear()
	_fire_mesh = null
	_fire_material = null
	_last_visible_range = Rect2i(-1, -1, -1, -1)


func _build_sectors() -> void:
	if board.is_empty():
		return
	var board_size: int = board.size()
	if board_size <= 0:
		return
	var sector_cols: int = int(ceil(float(board_size) / float(SECTOR_SIZE)))
	var sector_rows: int = int(ceil(float(board_size) / float(SECTOR_SIZE)))
	_ensure_fire_resources()
	# Row-major (top-to-bottom, then left-to-right) child order so lower
	# sectors draw over upper ones and mountain/player overlap stays right.
	for sy in range(sector_rows):
		for sx in range(sector_cols):
			var rect := Rect2i(
				sx * SECTOR_SIZE,
				sy * SECTOR_SIZE,
				mini(SECTOR_SIZE, board_size - sx * SECTOR_SIZE),
				mini(SECTOR_SIZE, board_size - sy * SECTOR_SIZE)
			)
			var sector = TILE_SECTOR_SCRIPT.new()
			sector.setup(self, rect)
			# CanvasItem.draw_mesh() ignores the Mesh's material and uses
			# the CanvasItem material instead. The shader passes normal
			# sprites/player through and renders the fire branch for the
			# draw_mesh() calls (marked with blue = 0 in modulate COLOR).
			sector.material = _fire_material
			add_child(sector)
			sectors.append(sector)
			_sector_grid[Vector2i(sx, sy)] = sector


func get_sector_count() -> int:
	return sectors.size()


func get_sector_rect(cell: Vector2i) -> Rect2i:
	var sector = _sector_for_cell(cell)
	return sector.tile_rect if sector != null else Rect2i()


func get_sector_for_cell(cell: Vector2i):
	return _sector_for_cell(cell)


func _sector_for_cell(cell: Vector2i):
	if board.is_empty():
		return null
	if cell.x < 0 or cell.x >= board.size():
		return null
	if cell.y < 0 or cell.y >= board.size():
		return null
	var key := Vector2i(
		int(floor(float(cell.x) / float(SECTOR_SIZE))),
		int(floor(float(cell.y) / float(SECTOR_SIZE)))
	)
	var sector = _sector_grid.get(key, null)
	if sector != null and sector.tile_rect.has_point(cell):
		return sector
	return null


func _mark_sector_for_cell(cell: Vector2i) -> void:
	var sector = _sector_for_cell(cell)
	if sector != null:
		sector.mark_dirty()


func _mark_all_sectors_dirty() -> void:
	for sector in sectors:
		sector.mark_dirty()


# ======================= DIRTY API =======================

# Marks only the sector that owns `cell` dirty. Also refreshes that
# cell's smoke/fade target (single-cell read, no board scan).
func mark_sector_dirty(cell: Vector2i) -> void:
	if board.is_empty():
		return
	if cell.x < 0 or cell.x >= board.size():
		return
	if cell.y < 0 or cell.y >= board.size():
		return
	_refresh_smoke_cell(cell)
	_refresh_fire_cell_state(cell)
	_mark_sector_for_cell(cell)


# Marks every sector intersecting `rect` dirty and refreshes smoke
# targets for the cells inside it. Accepts Rect2i (or Rect2).
func mark_rect_dirty(rect) -> void:
	var r: Rect2i = _as_rect2i(rect)
	if r.size.x <= 0 or r.size.y <= 0 or board.is_empty():
		return
	var board_size: int = board.size()
	var min_x: int = maxi(0, r.position.x)
	var min_y: int = maxi(0, r.position.y)
	var max_x: int = mini(board_size, r.position.x + r.size.x)
	var max_y: int = mini(board_size, r.position.y + r.size.y)
	for x in range(min_x, max_x):
		for y in range(min_y, max_y):
			var cell := Vector2i(x, y)
			_refresh_smoke_cell(cell)
			_refresh_fire_cell_state(cell)
	for sector in sectors:
		if sector.tile_rect.intersects(r):
			sector.mark_dirty()


# Full explicit refresh: re-syncs smoke targets once and marks every
# sector dirty. Never called from _process() or _draw().
func refresh_all() -> void:
	if board.is_empty():
		return
	_refresh_all_smoke_cells()
	_refresh_all_fire_cells()
	_mark_all_sectors_dirty()


func _as_rect2i(rect) -> Rect2i:
	if rect is Rect2i:
		return rect
	if rect is Rect2:
		return Rect2i(
			int(floor(rect.position.x)), int(floor(rect.position.y)),
			int(ceil(rect.size.x)), int(ceil(rect.size.y))
		)
	return Rect2i()


# Toggles sector visibility for the current camera + Render Distance.
# No sector is redrawn when the camera moves.
func update_sector_visibility() -> void:
	if board.is_empty():
		_last_visible_range = Rect2i(-1, -1, -1, -1)
		for sector in sectors:
			sector.visible = false
		return
	var vis: Rect2i = _get_visible_range(board.size())
	if vis == _last_visible_range:
		return
	_last_visible_range = vis
	for sector in sectors:
		var was_visible: bool = sector.visible
		var will_visible: bool = sector.tile_rect.intersects(vis)
		sector.visible = will_visible
		# A sector hidden while its tiles changed has a pending redraw;
		# make sure it renders the current board state when it returns.
		if will_visible and not was_visible and sector.has_pending_redraw():
			sector.queue_redraw()


# ======================= ACTIVE CELL REGISTRY =======================

# Future animated hazards share this registry: register the cell when
# its animation starts, then handle its animation id in
# _advance_active_cells(). Without active cells _process() is off.
func register_active_cell(cell: Vector2i, animation_id: String = GEYSER_FADE_ANIM_ID) -> void:
	if cell.x < 0 or cell.y < 0:
		return
	var flags: Dictionary = active_cells.get(cell, {})
	flags[animation_id] = true
	active_cells[cell] = flags
	set_process(true)


func unregister_active_cell(cell: Vector2i, animation_id: String = "") -> void:
	if not active_cells.has(cell):
		return
	if animation_id == "":
		active_cells.erase(cell)
	else:
		var flags: Dictionary = active_cells[cell]
		flags.erase(animation_id)
		if flags.is_empty():
			active_cells.erase(cell)
		else:
			active_cells[cell] = flags
	if active_cells.is_empty():
		set_process(false)


func is_cell_active(cell: Vector2i) -> bool:
	return active_cells.has(cell)


# ======================= GEYSER SMOKE FADES =======================

# Advances only registered active cells. No board traversal here.
func _process(delta: float) -> void:
	if active_cells.is_empty():
		set_process(false)
		return
	var changed: Array = _advance_active_cells(delta)
	for cell in changed:
		_mark_sector_for_cell(cell)


# Public hook for tests: advances registered fade cells and dirties
# only their sectors. Returns true if any visual changed.
func update_geyser_smoke_fades(delta: float) -> bool:
	if active_cells.is_empty():
		return false
	var changed: Array = _advance_active_cells(delta)
	for cell in changed:
		_mark_sector_for_cell(cell)
	return not changed.is_empty()


# Current visual state for tests/debug: sprite/alpha + leaving_* pair.
func get_geyser_smoke_visual(cell: Vector2i) -> Dictionary:
	if not _geyser_smoke_fades.has(cell):
		return {
			"sprite": "", "alpha": 0.0,
			"leaving_sprite": "", "leaving_alpha": 0.0
		}
	return (_geyser_smoke_fades[cell] as Dictionary).duplicate()


func _refresh_all_smoke_cells() -> void:
	var seen: Dictionary = {}
	for x in range(board.size()):
		var column = board[x]
		if not (column is Array):
			continue
		for y in range(column.size()):
			if column[y] == null:
				continue
			var cell := Vector2i(x, y)
			seen[cell] = true
			_refresh_smoke_cell(cell)
	for key in _geyser_smoke_fades.keys():
		if not seen.has(key):
			_refresh_smoke_target(key, "")


func _refresh_smoke_cell(cell: Vector2i) -> void:
	if board.is_empty():
		return
	if cell.x < 0 or cell.x >= board.size():
		return
	var column = board[cell.x]
	if not (column is Array) or cell.y < 0 or cell.y >= column.size():
		return
	var tile = column[cell.y]
	if tile == null:
		return
	var target: String = ""
	if tile.has_method("get_smoke_sprite_name"):
		var resolved: String = str(tile.get_smoke_sprite_name())
		if resolved in GEYSER_SMOKE_SPRITES:
			target = resolved
	_refresh_smoke_target(cell, target)


func _refresh_smoke_target(cell: Vector2i, target: String) -> void:
	if _update_geyser_smoke_target(cell, target):
		_sync_cell_active_state(cell)


func _sync_cell_active_state(cell: Vector2i) -> void:
	if _geyser_smoke_fades.has(cell) \
		and _geyser_fade_needs_process(_geyser_smoke_fades[cell]):
		register_active_cell(cell, GEYSER_FADE_ANIM_ID)
	else:
		unregister_active_cell(cell, GEYSER_FADE_ANIM_ID)


func _geyser_fade_needs_process(state: Dictionary) -> bool:
	var sprite: String = str(state.get("sprite", ""))
	var alpha: float = float(state.get("alpha", 0.0))
	if sprite != "" and alpha < 1.0 - 0.00001:
		return true
	return str(state.get("leaving_sprite", "")) != ""


func _update_geyser_smoke_target(cell: Vector2i, target: String) -> bool:
	if not _geyser_smoke_fades.has(cell):
		if target == "":
			return false
		_geyser_smoke_fades[cell] = {
			"sprite": target, "alpha": 0.0,
			"leaving_sprite": "", "leaving_alpha": 0.0
		}
		return true

	var state: Dictionary = _geyser_smoke_fades[cell]
	var current: String = str(state.get("sprite", ""))
	if target == current:
		return false

	if target == "":
		if current == "":
			return false
		state["leaving_sprite"] = current
		state["leaving_alpha"] = float(state.get("alpha", 0.0))
		state["sprite"] = ""
		state["alpha"] = 0.0
		return true

	var leaving: String = str(state.get("leaving_sprite", ""))
	if current == "" and leaving == target:
		# Reappeared before its fade-out finished: resume from that alpha.
		state["sprite"] = target
		state["alpha"] = float(state.get("leaving_alpha", 0.0))
		state["leaving_sprite"] = ""
		state["leaving_alpha"] = 0.0
		return true

	if current != "":
		state["leaving_sprite"] = current
		state["leaving_alpha"] = float(state.get("alpha", 0.0))
	state["sprite"] = target
	state["alpha"] = 0.0
	return true


func _advance_active_cells(delta: float) -> Array:
	var changed_cells: Array = []
	if delta <= 0.0 or active_cells.is_empty():
		return changed_cells
	var step: float = delta / maxf(GEYSER_SMOKE_FADE_TIME, 0.001)
	for cell in active_cells.keys():
		if not active_cells.has(cell):
			continue
		var flags: Dictionary = active_cells[cell]
		var changed: bool = false

		if flags.has(GEYSER_FADE_ANIM_ID):
			if _advance_geyser_smoke_fade(cell, step):
				changed = true
			var still_active: bool = _geyser_smoke_fades.has(cell) \
				and _geyser_fade_needs_process(_geyser_smoke_fades[cell])
			if not still_active:
				flags.erase(GEYSER_FADE_ANIM_ID)

		# Future animated hazards: branch on their animation id here
		# using the same active_cells registry.

		if flags.is_empty():
			active_cells.erase(cell)
		if changed:
			changed_cells.append(cell)
	if active_cells.is_empty():
		set_process(false)
	return changed_cells


func _advance_geyser_smoke_fade(cell: Vector2i, step: float) -> bool:
	if not _geyser_smoke_fades.has(cell):
		return false
	var state: Dictionary = _geyser_smoke_fades[cell]
	var changed: bool = false

	var sprite: String = str(state.get("sprite", ""))
	var alpha: float = float(state.get("alpha", 0.0))
	if sprite != "" and alpha < 1.0:
		state["alpha"] = minf(1.0, alpha + step)
		changed = true

	var leaving: String = str(state.get("leaving_sprite", ""))
	if leaving != "":
		var leaving_alpha: float = maxf(
			0.0, float(state.get("leaving_alpha", 0.0)) - step
		)
		state["leaving_alpha"] = leaving_alpha
		changed = true
		if leaving_alpha <= 0.0:
			state["leaving_sprite"] = ""
			state["leaving_alpha"] = 0.0

	if str(state.get("sprite", "")) == "" \
		and str(state.get("leaving_sprite", "")) == "":
		_geyser_smoke_fades.erase(cell)
		changed = true
	return changed


# ======================= OIL FIRE DRAWING =======================

# Kept for callers that still query the old API. Fire is now drawn by
# each TileSector at the oil layer, so no separate layer node exists.
func get_fire_layer() -> MultiMeshInstance2D:
	return null


func get_fire_material() -> ShaderMaterial:
	_ensure_fire_resources()
	return _fire_material


func get_fire_visible_count() -> int:
	var count: int = 0
	for key in _burning_cells.keys():
		var cell: Vector2i = key
		var sector = _sector_for_cell(cell)
		if sector != null and not sector.visible:
			continue
		if not _build_fire_instance(cell).is_empty():
			count += 1
	return count


func get_fire_instance_count() -> int:
	return _burning_cells.size()


func _refresh_all_fire_cells() -> void:
	_burning_cells.clear()
	if not (board is Array):
		return
	for x in range(board.size()):
		var column = board[x]
		if not (column is Array):
			continue
		for y in range(column.size()):
			_refresh_fire_cell_state(Vector2i(x, y))


func _refresh_fire_cell_state(cell: Vector2i) -> void:
	var fuel: float = 0.0
	if not board.is_empty() and cell.x >= 0 and cell.x < board.size():
		var column = board[cell.x]
		if column is Array and cell.y >= 0 and cell.y < column.size():
			var tile = column[cell.y]
			if tile != null and tile.has_method("get_fuel"):
				fuel = float(tile.get_fuel())
	if fuel > 0.001:
		_burning_cells[cell] = fuel
	else:
		_burning_cells.erase(cell)


func _ensure_fire_resources() -> void:
	if _fire_material != null and _fire_mesh != null:
		return
	_fire_material = ShaderMaterial.new()
	var shader = load(FIRE_SHADER_PATH)
	if shader is Shader:
		_fire_material.shader = shader
	_fire_mesh = QuadMesh.new()
	_fire_mesh.size = Vector2(TILE_SIZE * 1.5, TILE_SIZE * 2.0)
	_fire_mesh.material = _fire_material


# Draws one burning oil tile through the shared shader mesh using
# the per-tile fuel/seed as the modulate color (COLOR.r/g in shader).
# Called from TileSector._draw() at the oil layer.
func draw_oil_fire(canvas_item, cell: Vector2i) -> bool:
	if canvas_item == null:
		return false
	var payload: Dictionary = _build_fire_instance(cell)
	if payload.is_empty():
		return false
	_ensure_fire_resources()
	if _fire_mesh == null:
		return false
	canvas_item.draw_mesh(_fire_mesh, null, payload["transform"], payload["custom"])
	return true


# Builds the transform and modulate color for one burning oil tile.
# Kept separate so tests can inspect the math on headless builds where
# the dummy rendering server does not retain mesh draw buffers.
func _build_fire_instance(cell: Vector2i) -> Dictionary:
	if board.is_empty() or cell.x < 0 or cell.x >= board.size():
		return {}
	var column = board[cell.x]
	if not (column is Array) or cell.y < 0 or cell.y >= column.size():
		return {}
	var tile = column[cell.y]
	if tile == null or not tile.has_method("get_fuel"):
		return {}
	var fuel: float = float(tile.get_fuel())
	if fuel <= 0.001:
		return {}
	var size: int = board.size()
	var half: float = (size * TILE_SIZE) / 2.0
	var height: int = tile.get_tileheight()
	var obj_offset: Vector2 = _get_object_offset(height)
	var obj_size: float = _get_object_size(height)
	var draw_x: float = cell.x * TILE_SIZE - half
	var draw_y: float = cell.y * TILE_SIZE - half
	var top_left := Vector2(draw_x - obj_offset.x, draw_y - obj_offset.y)
	var center: Vector2 = top_left + Vector2(obj_size, obj_size) * 0.5 \
		+ Vector2(0.0, -obj_size * 0.5)
	var scale_factor: float = obj_size / float(TILE_SIZE)
	var cell_seed: float = fposmod(cell.x * 0.137 + cell.y * 0.291, 1.0)
	return {
		"transform": Transform2D(0.0, Vector2(scale_factor, scale_factor), 0.0, center),
		"custom": Color(clampf(fuel / 100.0, 0.0, 1.0), cell_seed, 0.0, 1.0),
	}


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
