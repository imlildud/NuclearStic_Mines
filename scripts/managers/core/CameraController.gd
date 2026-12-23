# ==============================================================
# ====================== CAMERA CONTROLLER =======================
# ==============================================================
# Owns the Game scene's Camera2D.
# Owned by the Game scene: Game._ready() creates it, adds it as a
# child and calls setup(camera).

extends Node
class_name CameraController

# ======================= STATE =======================

var _camera: Camera2D = null
var _renderer = null


# ======================= SETUP =======================

func setup(camera: Camera2D, renderer = null) -> void:
	_camera = camera
	_renderer = renderer


# Binds the TileRenderer whose sectors should follow the camera's
# visible range (Render Distance culling). Moving the camera only
# toggles sector visibility; it never dirties/redraws a sector.
func set_renderer(renderer) -> void:
	_renderer = renderer
	_refresh_sector_visibility()


func _process(_delta: float) -> void:
	# Cheap when the visible tile range has not changed: the renderer
	# caches the last range and only toggles `visible` on sectors.
	_refresh_sector_visibility()


func _refresh_sector_visibility() -> void:
	if _renderer != null and _renderer.has_method("update_sector_visibility"):
		_renderer.update_sector_visibility()


# Makes this camera the current one.
func make_current() -> void:
	if _camera != null:
		_camera.make_current()


# Glides the camera to a world position (the camera's own position
# smoothing does the glide). Used after a movement animation ends.
func follow_to(world_pos: Vector2) -> void:
	if _camera != null:
		_camera.position = world_pos
		_refresh_sector_visibility()


# Jumps the camera to a world position instantly (no smoothing).
# Used when placing the character without animation (level start,
# reversion, board regen).
func snap_to(world_pos: Vector2) -> void:
	if _camera != null:
		_camera.position = world_pos
		_camera.reset_smoothing()
		_refresh_sector_visibility()
