# ==============================================================
# ====================== DELIRIUM FILTER =======================
# ==============================================================
# Owns the delirium fullscreen filter: when the player has the
# delirium keychain the screen fades to grayscale (and slightly
# darker); when they don't, it fades back to normal. It watches
# the player's keychains every frame and tweens the shader
# parameters when the state changes.
#
# Owned by the Game scene: Game._ready() creates it, adds it as a
# child and calls setup(material). It runs its own _process, so
# Game does not need to call it every frame.

extends Node
class_name DeliriumFilter

# ======================= STATE =======================

var _mat: ShaderMaterial = null
var _delirium_active: bool = false
var _delirium_tween: Tween = null


# ======================= SETUP =======================

func setup(mat: ShaderMaterial) -> void:
	_mat = mat
	if _mat == null:
		push_warning("[DeliriumFilter] ShaderMaterial missing on DeliriumRect")
		return
	_mat.set_shader_parameter("grayscale", 0.0)
	_mat.set_shader_parameter("brightness", 1.0)


# ======================= UPDATE =======================

func _process(_delta: float) -> void:
	if _mat == null or GameManager.player == null:
		return

	var has_delirium: bool = GameManager.player.has_keychain("delirium")
	if has_delirium == _delirium_active:
		return
	_delirium_active = has_delirium

	if _delirium_tween != null and _delirium_tween.is_valid():
		_delirium_tween.kill()

	_delirium_tween = create_tween()
	_delirium_tween.set_parallel(true)
	_delirium_tween.tween_method(
		func(v: float): _mat.set_shader_parameter("grayscale", v),
		_mat.get_shader_parameter("grayscale") as float,
		1.0 if has_delirium else 0.0,
		0.5
	)
	_delirium_tween.tween_method(
		func(v: float): _mat.set_shader_parameter("brightness", v),
		_mat.get_shader_parameter("brightness") as float,
		0.95 if has_delirium else 1.0,
		0.5
	)
