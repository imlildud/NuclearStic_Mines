# ==============================================================
# ======================== EFFECT ICON =========================
# ==============================================================
# One status-effect icon in the HUD row. Draws the effect texture
# and, for timed effects, a dark "pacman" wedge that covers the
# elapsed part of the circle (the remaining slice shrinks like a
# clock hand). Owned by HUD.gd.

extends Control
class_name EffectIcon

var effect_id: String = ""

var _texture: Texture2D = null
var _has_timer: bool = false
var _remaining: float = 1.0  # fraction, 1 = full circle left
var _outline: Color = Color(0, 0, 0, 0.85)
var _wedge_color: Color = Color(0, 0, 0, 0.62)


func setup(id: String, texture: Texture2D, has_timer: bool) -> void:
	effect_id = id
	_texture = texture
	_has_timer = has_timer
	queue_redraw()


# `time_left` / `duration` come straight from CharacterModel. A
# duration of 0 means the effect has no clock (no wedge).
func set_time(time_left: float, duration: float) -> void:
	if duration <= 0.0:
		if _has_timer:
			_has_timer = false
			queue_redraw()
		return
	set_progress(time_left / duration)


# Directly sets the uncovered fraction of the icon (1 = fully lit,
# 0 = complete dark cover). Timed effects pass time_left/duration;
# buildup effects like frozen pass their percent / 100 so the dark
# cover shrinks as they build up, ending fully lit at 100%.
func set_progress(fraction: float) -> void:
	var ratio: float = clampf(fraction, 0.0, 1.0)
	if not _has_timer or not is_equal_approx(ratio, _remaining):
		_has_timer = true
		_remaining = ratio
		queue_redraw()


func _draw() -> void:
	var rect := Rect2(Vector2.ZERO, size)
	if _texture != null:
		draw_texture_rect(_texture, rect, false)

	if not _has_timer:
		return

	var elapsed: float = 1.0 - _remaining
	if elapsed <= 0.001:
		return

	var center: Vector2 = size * 0.5
	var radius: float = minf(size.x, size.y) * 0.5
	var steps: int = maxi(6, int(40.0 * elapsed))
	var points := PackedVector2Array()
	points.append(center)
	for i in range(steps + 1):
		var angle: float = -PI * 0.5 + TAU * elapsed * (float(i) / float(steps))
		points.append(center + Vector2(cos(angle), sin(angle)) * radius)
	draw_colored_polygon(points, _wedge_color)
	draw_arc(center, radius - 1.0, 0.0, TAU, 32, _outline, 2.0, true)
