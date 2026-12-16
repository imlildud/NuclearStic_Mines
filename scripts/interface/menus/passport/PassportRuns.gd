# ==============================================================
# ===================== PASSPORT RUN ROW =======================
# ==============================================================
# One entry of the Passport's Continue list. Shows the difficulty
# banner, the run level, its punchcard icons, and the character(s):
#
#   - Pacifist / Hardcore: the character the run is currently on.
#   - Classic: every mounted (alive) character of the run.
#
# Clicking the row emits `run_selected(run)`; MainMenu then opens the
# Punchcard with that run's level and difficulty.

extends Control

signal run_selected(run: Dictionary)
# The row's red X: the Passport asks for confirmation and deletes.
signal delete_requested(run: Dictionary)

@onready var hitbox: TextureButton = $Hitbox
@onready var delete_button: Button = $DeleteButton
@onready var banner: TextureRect = $Banner
@onready var level_label: Label = $LevelLabel
@onready var difficulty_label: Label = $DifficultyLabel
@onready var icons: HBoxContainer = $PunchcardIcons
@onready var alive_chars: HBoxContainer = $PunchcardIcons/AliveChars
@onready var char_icon: TextureRect = $PunchcardIcons/CharIcon
@onready var size_icon: TextureRect = $PunchcardIcons/SizeIcon
@onready var hazard_icon: TextureRect = $PunchcardIcons/HazardIcon
@onready var obstacle_icon: TextureRect = $PunchcardIcons/ObstacleIcon
@onready var pals_icon: TextureRect = $PunchcardIcons/PalsIcon
@onready var zone_icon: TextureRect = $PunchcardIcons/ZoneIcon

const ALIVE_ICON_SIZE := Vector2(26, 26)

var _run: Dictionary = {}


func _ready() -> void:
	hitbox.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	hitbox.pressed.connect(_on_pressed)
	hitbox.mouse_entered.connect(_on_hover.bind(true))
	hitbox.mouse_exited.connect(_on_hover.bind(false))
	delete_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	delete_button.pressed.connect(_on_delete_pressed)
	delete_button.mouse_entered.connect(func(): AudioManager.play_hover_sfx())
	pivot_offset = size * 0.5
	resized.connect(func(): pivot_offset = size * 0.5)


# Called by Passport right after instancing the row.
func setup(run: Dictionary) -> void:
	_run = run
	if delete_button != null:
		delete_button.tooltip_text = _tr("menu.passport.deleteRun", "Delete Run")
	var difficulty: String = str(run.get("difficulty", "classic"))
	var level: int = maxi(int(run.get("level", 1)), 1)

	banner.texture = load(_banner_texture(difficulty))
	level_label.text = _tr("menu.passport.level", "Lvl: %d").replace("%d", str(level))
	difficulty_label.text = _difficulty_name(difficulty)

	# The Hardcore banner is dark maroon, so only its difficulty name goes
	# white. The level label sits on the page, so it stays dark ink.
	level_label.add_theme_color_override("font_color", Color(0, 0, 0, 1))
	var difficulty_color := Color(1, 1, 1, 1) if difficulty == "hardcore" else Color(0, 0, 0, 1)
	difficulty_label.add_theme_color_override("font_color", difficulty_color)

	var values := _punchcard_values(difficulty, level, str(run.get("id", "")))
	size_icon.texture = load(PunchcardTextures.get_legacy_size_texture(values["size_level"]))
	hazard_icon.texture = load(PunchcardTextures.get_hazard_texture(values["hazards"]))
	obstacle_icon.texture = load(PunchcardTextures.get_obstacle_texture(values["obstacles"]))
	pals_icon.texture = load(PunchcardTextures.get_pals_texture(values["pals"]))
	zone_icon.texture = load(PunchcardTextures.get_zone_texture(values["zone"]))

	_bind_characters(difficulty, run)


func _bind_characters(difficulty: String, run: Dictionary) -> void:
	var classic: bool = difficulty == "classic"
	char_icon.visible = not classic
	alive_chars.visible = classic

	if not classic:
		var character: String = str(run.get("character", ""))
		if character == "":
			character = "chef"
		char_icon.texture = load(PunchcardTextures.get_char_texture(character))
		return

	for child in alive_chars.get_children():
		child.queue_free()

	var alive: Array = run.get("alive_characters", [])
	if alive.is_empty():
		alive = [str(run.get("character", "chef"))]

	for character in alive:
		var icon := TextureRect.new()
		icon.custom_minimum_size = ALIVE_ICON_SIZE
		icon.texture = load(PunchcardTextures.get_char_texture(str(character)))
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
		alive_chars.add_child(icon)


# Mirrors the Punchcard formulas so the row previews what will be
# played. The Punchcard remains the owner of the real config. Icons use
# the logical level; the level label and the zone use the display level.
func _punchcard_values(difficulty: String, level: int, run_id: String = "") -> Dictionary:
	var logical: int = DifficultyScaler.get_logical_level(level)
	var zone: String = DifficultyScaler.get_zone_by_level(level, run_id)

	if difficulty == "hardcore":
		return {
			"size_level": 12 + logical,
			"hazards": 5 + logical,
			"obstacles": 10 + logical,
			"pals": 5,
			"zone": zone,
		}

	return {
		"size_level": logical,
		"hazards": logical,
		"obstacles": logical,
		"pals": DifficultyScaler.get_pal_count(logical),
		"zone": zone,
	}


func _banner_texture(difficulty: String) -> String:
	match difficulty:
		"pacifist": return "res://assets/hud/menu/passport/pacifistbanner.png"
		"hardcore": return "res://assets/hud/menu/passport/hardcorebanner.png"
		_:          return "res://assets/hud/menu/passport/classicbanner.png"


func _difficulty_name(difficulty: String) -> String:
	match difficulty:
		"pacifist": return _tr("menu.passport.pacifist", "Pacifist")
		"classic":  return _tr("menu.passport.classic", "Classic")
		"hardcore": return _tr("menu.passport.hardcore", "Hardcore")
		_:          return difficulty.capitalize()


func _tr(key: String, fallback: String) -> String:
	var text: String = LocaleManager.get_translation(key)
	if text == "" or text == key:
		return fallback
	return text


func _on_pressed() -> void:
	AudioManager.play_click_sfx()
	run_selected.emit(_run)


func _on_delete_pressed() -> void:
	AudioManager.play_click_sfx()
	delete_requested.emit(_run)


func _on_hover(entered: bool) -> void:
	if entered:
		AudioManager.play_hover_sfx()
	var target_modulate := Color(1.1, 1.1, 1.1, 1.0) if entered else Color(1, 1, 1, 1)
	var target_scale := Vector2(1.02, 1.02) if entered else Vector2.ONE
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(self, "modulate", target_modulate, 0.1)
	tween.tween_property(self, "scale", target_scale, 0.1)
