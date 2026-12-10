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
	DebugLog.info("UI", str("[ZoneVisuals] Setting background: ") + str(wallpaper_path))

	if not ResourceLoader.exists(wallpaper_path):
		push_warning("[ZoneVisuals] Wallpaper not found: " + wallpaper_path)
		return

	# Texture quality caps the huge wallpaper on load (1280/1920/full).
	# Tiles and characters are imported art; their resolution is an
	# import-time decision (docs/GOAL-1.md §6, Phase 4).
	var wallpaper: Texture2D = GraphicsSettings.load_wallpaper(wallpaper_path)
	if wallpaper == null:
		push_warning("[ZoneVisuals] Could not load wallpaper: " + wallpaper_path)
		return
	_background.texture = wallpaper
	DebugLog.info("UI", str("[ZoneVisuals] Background texture set: ") + str(_background.texture))
