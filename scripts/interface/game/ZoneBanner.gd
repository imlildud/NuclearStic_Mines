# ==============================================================
# ======================== ZONE BANNER ==========================
# ==============================================================
# Full-screen welcome splash shown the first time the player reaches
# a Legacy biome. The image fades in slowly over a slightly blurred
# version of the game (a screen-texture shader), holds for a moment,
# then fades away and frees itself.
#
# Owned by Game: it instantiates this scene, calls show_banner(zone)
# and forgets about it; the scene cleans itself up when the tween ends.

extends CanvasLayer

# ======================= CONSTANTS =======================

const BANNER_PATH := "res://assets/hud/game/banners/welcome2%s.png"
const FADE_IN_TIME: float = 1.1
const HOLD_TIME: float = 2.2
const FADE_OUT_TIME: float = 0.8

# ======================= STATE =======================

@onready var banner: TextureRect = $Root/Banner
@onready var blur: ColorRect = $Root/Blur

var _tween: Tween = null


# ======================= SHOW =======================

# Loads the banner for `zone` and runs the intro. If the art is
# missing the scene frees itself without showing anything.
func show_banner(zone: String) -> void:
	var path: String = BANNER_PATH % zone
	if not ResourceLoader.exists(path):
		push_warning("[ZoneBanner] Banner not found: " + path)
		queue_free()
		return

	banner.texture = load(path)
	banner.modulate.a = 0.0
	_set_blur_fade(0.0)
	AudioManager.play_banner_sfx()

	_tween = create_tween()
	_tween.tween_property(banner, "modulate:a", 1.0, FADE_IN_TIME) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_tween.parallel().tween_method(_set_blur_fade, 0.0, 1.0, FADE_IN_TIME)
	_tween.tween_interval(HOLD_TIME)
	_tween.tween_property(banner, "modulate:a", 0.0, FADE_OUT_TIME) \
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN)
	_tween.parallel().tween_method(_set_blur_fade, 1.0, 0.0, FADE_OUT_TIME)
	_tween.finished.connect(queue_free)


# ======================= HELPERS =======================

func _set_blur_fade(value: float) -> void:
	var material := blur.material as ShaderMaterial
	if material != null:
		material.set_shader_parameter("fade", value)
