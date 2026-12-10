# ==============================================================
# ==================== GRAPHICS SETTINGS =======================
# ==============================================================
# Single owner of the graphics options (quality preset + the
# individual values behind it). Every other script reads the
# values from here instead of poking SaveManager directly, so the
# preset logic and the runtime application live in one place.
#
# What is applied where:
#   - max FPS: applied immediately, globally. VSync stays at the
#     project default (see apply_runtime).
#   - resolution scale: applied to the Game scene's board viewport
#     (see apply_board_view). The HUD and menus stay at native
#     resolution, so text never becomes blurry.
#   - texture quality: caps the huge wallpaper texture when it is
#     loaded (load_wallpaper). Tiles/characters are imported art and
#     still need the Phase 4 import pass; not a fake switch.
#   - effects quality: read by the effect owners (DamageEffects).
#   - render distance: the existing TileRenderer setting.
#
# SaveManager owns persistence; this class only decides defaults,
# presets, clamps and how to apply the saved values.
#
# AUTOLOAD: none. `GraphicsSettings` is a static helper.

class_name GraphicsSettings
extends RefCounted

# ======================= CONSTANTS =======================

const PRESET_LOW := "low"
const PRESET_MEDIUM := "medium"
const PRESET_HIGH := "high"
const PRESET_CUSTOM := "custom"

# FPS options shown by the Configuration slider. 0 = unlimited.
const FPS_VALUES := [30, 60, 90, 120, 0]

const QUALITY_VALUES := ["low", "medium", "high"]

# Preset table. Keep this in sync with docs/GOAL-1.md §3.3.
const PRESETS: Dictionary = {
	PRESET_LOW: {
		"maxFps": 30,
		"resolutionScale": 50,
		"textureQuality": "low",
		"effectsQuality": "low",
		"renderDistance": 1,
	},
	PRESET_MEDIUM: {
		"maxFps": 60,
		"resolutionScale": 85,
		"textureQuality": "medium",
		"effectsQuality": "medium",
		"renderDistance": 2,
	},
	PRESET_HIGH: {
		"maxFps": 60,
		"resolutionScale": 100,
		"textureQuality": "high",
		"effectsQuality": "high",
		"renderDistance": 2,
	},
}

# Max longest side for the wallpaper texture, per texture quality.
# 0 = keep the imported size.
const WALLPAPER_MAX_SIDE := {
	"low": 1280,
	"medium": 1920,
	"high": 0,
}

# Runtime cache for downscaled wallpapers (zone + quality -> texture).
static var _texture_cache: Dictionary = {}


# ======================= PLATFORM DEFAULTS =======================

# True on Android/iOS (native or a web export running on a mobile
# browser). Same rule as SaveManager.get_touch_enabled().
static func is_mobile_platform() -> bool:
	return OS.has_feature("mobile") or OS.has_feature("web_android") or OS.has_feature("web_ios")


# ======================= READ =======================

# The preset is derived from the current values instead of trusting a
# stored name, so the UI can never claim "High" while one option was
# changed by an older build. Unknown combinations are "custom".
static func get_preset() -> String:
	for preset_id in PRESETS:
		if _matches_preset(String(preset_id)):
			return String(preset_id)
	return PRESET_CUSTOM


static func _matches_preset(preset_id: String) -> bool:
	if not PRESETS.has(preset_id):
		return false
	var data: Dictionary = PRESETS[preset_id]
	return (get_max_fps() == int(data["maxFps"])
			and get_resolution_scale() == int(data["resolutionScale"])
			and get_texture_quality() == String(data["textureQuality"])
			and get_effects_quality() == String(data["effectsQuality"])
			and get_render_distance() == int(data["renderDistance"]))


static func get_max_fps() -> int:
	return SaveManager.get_max_fps()


static func get_resolution_scale() -> int:
	return SaveManager.get_resolution_scale()


static func get_texture_quality() -> String:
	return SaveManager.get_texture_quality()


static func get_effects_quality() -> String:
	return SaveManager.get_effects_quality()


static func get_render_distance() -> int:
	return SaveManager.get_render_distance()


# ======================= WRITE =======================

# Applies a full preset (five values) and saves it.
static func set_preset(preset: String) -> void:
	if not PRESETS.has(preset):
		return
	var data: Dictionary = PRESETS[preset]
	SaveManager.set_graphics_preset(preset)
	SaveManager.set_max_fps(int(data["maxFps"]))
	SaveManager.set_resolution_scale(int(data["resolutionScale"]))
	SaveManager.set_texture_quality(String(data["textureQuality"]))
	SaveManager.set_effects_quality(String(data["effectsQuality"]))
	SaveManager.set_render_distance(int(data["renderDistance"]))
	apply_runtime()


static func set_max_fps(fps: int) -> void:
	SaveManager.set_max_fps(fps)
	_refresh_preset()
	apply_runtime()


static func set_resolution_scale(scale: int) -> void:
	SaveManager.set_resolution_scale(scale)
	_refresh_preset()
	apply_runtime()


static func set_texture_quality(quality: String) -> void:
	SaveManager.set_texture_quality(quality)
	_refresh_preset()
	apply_runtime()


static func set_effects_quality(quality: String) -> void:
	SaveManager.set_effects_quality(quality)
	_refresh_preset()
	apply_runtime()


static func set_render_distance(distance: int) -> void:
	SaveManager.set_render_distance(distance)
	_refresh_preset()
	apply_runtime()


# ======================= APPLY =======================

# Called from Main.gd at boot and from every setter.
static func apply_saved() -> void:
	apply_runtime()


static func apply_runtime() -> void:
	# Only the frame cap is applied globally right now. VSync is left
	# at the project default on purpose: the previous build never
	# touched it, and forcing it off to honour a cap causes tearing
	# on 60 Hz panels. The cap is enough for mobile thermals, and a
	# 60 cap with VSync on matches the current desktop behaviour.
	Engine.max_fps = get_max_fps()


# Applies the render scale to the Game scene's board viewport.
#
# The board (wallpaper stays native) is rendered into a SubViewport
# and upscaled by a SubViewportContainer. The viewport's 2D
# override keeps the 1280x720 logical layout, so cameras, culling
# and world coordinates do not change. Only the raster resolution
# changes.
#
# Base resolution:
#   - desktop: the real window size, so 100% is pixel-identical
#     to the old direct rendering (no regression at High).
#   - mobile/web-mobile: the 720p logical size, so 100% caps the
#     phone at ~720p instead of its native 1080p+/1440p panel.
static func apply_board_view(container: SubViewportContainer, viewport: SubViewport) -> void:
	if container == null or not is_instance_valid(container):
		return
	if viewport == null or not is_instance_valid(viewport):
		return
	var root_viewport := container.get_viewport()
	if root_viewport == null:
		return
	var window := container.get_window()
	if window == null:
		return

	var logical: Vector2 = root_viewport.get_visible_rect().size
	var window_size: Vector2 = Vector2(window.size)
	if logical.x < 8.0 or logical.y < 8.0 or window_size.x < 8.0 or window_size.y < 8.0:
		# Fail safe: never leave the board in a zero-sized viewport if
		# the window reports a bogus size (minimised, driver quirk).
		container.position = Vector2.ZERO
		container.size = Vector2(1280, 720)
		container.scale = Vector2.ONE
		viewport.size_2d_override = Vector2i(1280, 720)
		return

	var factor: float = clampf(float(get_resolution_scale()) / 100.0, 0.25, 1.0)
	var base: Vector2 = logical if is_mobile_platform() else window_size
	var target: Vector2 = (base * factor).round()
	target.x = maxf(target.x, 8.0)
	target.y = maxf(target.y, 8.0)

	# The container is sized in render pixels and scaled back down to
	# the logical screen, so the SubViewport renders at `target` px
	# while covering the whole screen. size_2d_override keeps the
	# camera/UI space at the 1280x720 logical size, so nothing in the
	# game changes coordinates.
	container.position = Vector2.ZERO
	container.size = target
	container.scale = Vector2(logical.x / target.x, logical.y / target.y)
	viewport.size_2d_override = Vector2i(int(round(logical.x)), int(round(logical.y)))


# ======================= TEXTURE HELPERS =======================

static func get_wallpaper_max_side() -> int:
	var quality: String = get_texture_quality()
	return int(WALLPAPER_MAX_SIDE.get(quality, 0))


# Loads a zone wallpaper, capped for the current texture quality.
#
# The wallpapers are 3840x2160 lossless (~33 MB in VRAM each), so on
# Low/Medium we load them outside the ResourceLoader cache and keep a
# downscaled ImageTexture instead: the 4K texture is freed right away
# and only the small one stays in memory. High returns the normal
# cached resource (no resize, no extra copy).
static func load_wallpaper(path: String) -> Texture2D:
	var max_side: int = get_wallpaper_max_side()
	if max_side <= 0:
		return load(path)

	var cache_key: String = "%s|%d" % [path, max_side]
	if _texture_cache.has(cache_key):
		return _texture_cache[cache_key] as Texture2D

	var texture: Texture2D = ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
	if texture == null:
		return null
	var scaled: Texture2D = fit_texture(texture, max_side)
	_texture_cache[cache_key] = scaled
	return scaled


# Returns a texture no larger than `max_side` on its longest side.
# Cached per source path + cap. Returns the original when the cap is
# 0, the texture is already small enough, or the image is unavailable
# (compressed GPU formats can refuse get_image()).
static func fit_texture(texture: Texture2D, max_side: int) -> Texture2D:
	if texture == null or max_side <= 0:
		return texture
	var width: int = texture.get_width()
	var height: int = texture.get_height()
	var longest: int = maxi(width, height)
	if longest <= max_side:
		return texture

	var cache_key: String = "%s|%d" % [texture.resource_path, max_side]
	if _texture_cache.has(cache_key):
		return _texture_cache[cache_key] as Texture2D

	var image: Image = texture.get_image()
	if image == null or image.is_empty():
		return texture

	# Compressed GPU formats cannot be resized in place; decompress the
	# readback (or convert) before scaling. If the driver refuses the
	# readback we simply keep the imported texture.
	if image.is_compressed():
		if image.decompress() != OK:
			return texture
	if image.get_format() != Image.FORMAT_RGBA8:
		image.convert(Image.FORMAT_RGBA8)

	var ratio: float = float(max_side) / float(longest)
	var new_w: int = maxi(1, int(round(width * ratio)))
	var new_h: int = maxi(1, int(round(height * ratio)))
	image.resize(new_w, new_h, Image.INTERPOLATE_BILINEAR)
	var resized := ImageTexture.create_from_image(image)
	_texture_cache[cache_key] = resized
	return resized


# ======================= UI HELPERS =======================

static func quality_index(quality: String) -> int:
	var index: int = QUALITY_VALUES.find(quality)
	return index if index >= 0 else QUALITY_VALUES.size() - 1


static func quality_name(index: int) -> String:
	return String(QUALITY_VALUES[clampi(index, 0, QUALITY_VALUES.size() - 1)])


static func fps_index(fps: int) -> int:
	if fps <= 0:
		return FPS_VALUES.size() - 1
	var best_index: int = 0
	var best_diff: int = 1_000_000
	for i in range(FPS_VALUES.size() - 1):
		var diff: int = absi(int(FPS_VALUES[i]) - fps)
		if diff < best_diff:
			best_diff = diff
			best_index = i
	return best_index


# ======================= INTERNAL =======================

# Keeps `graphicsPreset` honest: the stored name always mirrors the
# values. The UI does not depend on it (get_preset() derives), but it
# keeps exports/backups readable.
static func _refresh_preset() -> void:
	SaveManager.set_graphics_preset(get_preset())
