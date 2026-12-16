# ==============================================================
# ====================== ADRENALINE FILTER =====================
# ==============================================================
# Owns the Power keychain's fullscreen glow filter. While the
# adrenaline buff is active the gameplay view fades brighter with a
# soft bloom and a heartbeat pulse; when the buff ends (or a new
# level/run starts) it fades back to clean.
#
# Owned by the Game scene: Game._ready() creates it, adds it as a
# child and calls setup(rect, material). Like the delirium filter it
# only touches the shader when the state flips, checked from
# Game._process() so the timer ending also turns it off without an
# event from the autoload PowerEffect.

extends Node
class_name AdrenalineFilter

# ======================= STATE =======================

var _rect: ColorRect = null
var _mat: ShaderMaterial = null
var _active: bool = false
var _tween: Tween = null


# ======================= SETUP =======================

func setup(rect: ColorRect, mat: ShaderMaterial) -> void:
	_rect = rect
	_mat = mat
	if _mat == null:
		push_warning("[AdrenalineFilter] ShaderMaterial missing on AdrenalineRect")
		return
	_mat.set_shader_parameter("intensity", 0.0)
	if _rect != null:
		_rect.visible = false
	_active = false


# ======================= UPDATE =======================

# Called every frame by Game._process(). Cheap: it only starts a tween
# when the Power effect flips between active and inactive.
func refresh() -> void:
	if _mat == null:
		return
	var active: bool = false
	var power = GameManager.get_power_effect() if GameManager != null else null
	if power != null:
		active = power.is_active()
	if active == _active:
		return
	_active = active
	_animate_to(active)


func is_active() -> bool:
	return _active


func _animate_to(active: bool) -> void:
	if _tween != null and _tween.is_valid():
		_tween.kill()

	var current: float = float(_mat.get_shader_parameter("intensity"))
	if active:
		if _rect != null:
			_rect.visible = true
		_tween = create_tween()
		_tween.tween_method(_set_intensity, current, 1.0, 0.35)
	else:
		_tween = create_tween()
		_tween.tween_method(_set_intensity, current, 0.0, 0.3)
		_tween.tween_callback(_hide_rect)


func _set_intensity(v: float) -> void:
	if _mat != null:
		_mat.set_shader_parameter("intensity", v)


func _hide_rect() -> void:
	if _rect != null:
		_rect.visible = false
