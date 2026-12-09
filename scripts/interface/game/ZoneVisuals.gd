# ==============================================================
# ======================== ZONE VISUALS ========================
# ==============================================================
# Owns the per-biome presentation: the background wallpaper and
# the music for the current zone. It remembers which zone is
# showing so callers can skip re-applying the same one.
#
# Owned by the Game scene: Game._ready() creates it, adds it as a
# child and calls setup(background).

extends Node
class_name ZoneVisuals

# ======================= CONSTANTS =======================

const WALLPAPER_PATH := "res://assets/hud/game/wallpaper/%s.png"

# ======================= STATE =======================

var current_zone: String = ""
var _background: TextureRect = null


# ======================= SETUP =======================

func setup(background: TextureRect) -> void:
	_background = background


# ======================= APPLY =======================

# Applies the visuals for a zone: wallpaper + music. Remembers the
# zone so the caller can compare against current_zone.
func apply(zone: String) -> void:
	_set_background(zone)
	AudioManager.play_music(zone, true)
	current_zone = zone


func _set_background(zone: String) -> void:
	var wallpaper_path: String = WALLPAPER_PATH % zone
	print("[ZoneVisuals] Setting background: ", wallpaper_path)

	if not ResourceLoader.exists(wallpaper_path):
		push_warning("[ZoneVisuals] Wallpaper not found: " + wallpaper_path)
		return

	_background.texture = load(wallpaper_path)
	print("[ZoneVisuals] Background texture set: ", _background.texture)
