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


# ======================= SETUP =======================

func setup(camera: Camera2D) -> void:
	_camera = camera


# Makes this camera the current one.
func make_current() -> void:
	if _camera != null:
		_camera.make_current()


# Glides the camera to a world position (the camera's own position
# smoothing does the glide). Used after a movement animation ends.
func follow_to(world_pos: Vector2) -> void:
	if _camera != null:
		_camera.position = world_pos


# Jumps the camera to a world position instantly (no smoothing).
# Used when placing the character without animation (level start,
# reversion, board regen).
func snap_to(world_pos: Vector2) -> void:
	if _camera != null:
		_camera.position = world_pos
		_camera.reset_smoothing()
