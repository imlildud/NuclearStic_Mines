# ==============================================================
# ========================= BOARD ==============================
# ==============================================================
# Board container. Holds the TileLayer and exposes helpers to
# convert tile coordinates to world coordinates.
#
# TILE_SIZE matches the size that TileRenderer draws at.
#
# NOTE: The actual `_draw()` lives in the 8x8 TileSector children
# created by TileRenderer.gd (child of TileLayer). Use `refresh()`
# for an explicit full refresh or `refresh_cells()` to dirty only the
# sectors that own the changed cells. Never call `queue_redraw()` on
# Board or TileLayer: they have no _draw() implementation of their own.

extends Node2D

const TILE_SIZE: int = 90

@onready var tile_layer: Node2D = $TileLayer


# Sets the board data and initializes the renderer for the zone.
func set_board(board: Array) -> void:
	var zone: String = GameManager.config.get("zone", "backyard")
	tile_layer.init_renderer(zone)
	tile_layer.set_board(board)
	tile_layer.set_player(GameManager.player)


# Updates the player reference (call after the player moves).
func update_player() -> void:
	tile_layer.set_player(GameManager.player)


# Forces a full refresh of the tile layer (TileRenderer). Rebuilds
# fade targets and dirties every sector; use refresh_cells() when only
# a few tiles changed.
func refresh() -> void:
	if tile_layer.has_method("refresh_all"):
		tile_layer.refresh_all()
	else:
		tile_layer.queue_redraw()


# Marks only the sectors owning the given Vector2i cells dirty.
func refresh_cells(cells: Array) -> void:
	if not tile_layer.has_method("mark_sector_dirty"):
		refresh()
		return
	for cell in cells:
		tile_layer.mark_sector_dirty(cell)


# Marks every sector intersecting the tile rectangle dirty.
func refresh_rect(rect: Rect2i) -> void:
	if tile_layer.has_method("mark_rect_dirty"):
		tile_layer.mark_rect_dirty(rect)
	else:
		refresh()


# Converts a (x, y) tile coordinate to a world position (pixel).
# The board is centered at the origin of this node.
func tile_to_world(tile_pos: Vector2i) -> Vector2:
	var board_size: int = GameManager.board.size()
	var half: float = (board_size * TILE_SIZE) / 2.0
	return Vector2(
		tile_pos.x * TILE_SIZE - half + TILE_SIZE / 2.0,
		tile_pos.y * TILE_SIZE - half + TILE_SIZE / 2.0
	)


# Returns the tile size in pixels.
func get_tile_size() -> int:
	return TILE_SIZE
