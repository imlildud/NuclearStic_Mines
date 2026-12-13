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
var current_circuit: int = 1
var current_filter: int = DifficultyScaler.FILTER_NONE
var _background: TextureRect = null
var _circuit_rect: ColorRect = null
var _night_rect: ColorRect = null


# ======================= SETUP =======================

func setup(background: TextureRect, circuit_rect: ColorRect = null, night_rect: ColorRect = null) -> void:
	_background = background
	_circuit_rect = circuit_rect
	_night_rect = night_rect
	if _circuit_rect != null:
		_circuit_rect.visible = false
	if _night_rect != null:
		_night_rect.visible = false


# ======================= APPLY =======================

# Applies the visuals for a zone: wallpaper + music + screen filter.
# Remembers the zone so the caller can compare against current_zone.
func apply(zone: String) -> void:
	_set_background(zone)
	AudioManager.play_music(zone, true)
	current_zone = zone
	_apply_screen_filter()


# Legacy gets a filter based on the display level: circuit 2 (60+)
# sunset, level 150+ night. Daily and Custom never use one, even if the
# saved Legacy level is high.
func _apply_screen_filter() -> void:
	current_circuit = 1
	current_filter = DifficultyScaler.FILTER_NONE
	if GameManager.config.get("mode") == "legacy":
		current_circuit = DifficultyScaler.get_circuit(GameManager.current_level)
		current_filter = DifficultyScaler.get_screen_filter(GameManager.current_level)
	if _circuit_rect != null:
		_circuit_rect.visible = current_filter == DifficultyScaler.FILTER_SUNSET
	if _night_rect != null:
		_night_rect.visible = current_filter == DifficultyScaler.FILTER_NIGHT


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
