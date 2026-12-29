# ==============================================================
# ====================== CONFIGURATION =========================
# ==============================================================

extends Control

signal closed

const GAME_SCENE := "res://scenes/game/Game.tscn"
const SCENE_TRANSITION_SCRIPT := "res://scripts/interface/transitions/SceneTransition.gd"
const FADE_IN_TIME := 0.2
const FADE_OUT_TIME := 0.15
const MANUAL_URL := "https://github.com/imlildud/NuclearStic_Mines/wiki"
const SAVE_PATH := "user://save_data.cfg"

const TOGGLE_OFF_BG := Color("#090400")
const TOGGLE_ON_BG := Color("#b56b39")
const KNOB_OFF_BG := Color("#e8d0b5")
const KNOB_ON_BG := Color("#fffdfa")

# ======================= NODES =======================

@onready var title_rect: TextureRect = $ScrollContainer/Card/Title
@onready var close_button: TextureButton = $ScrollContainer/Card/CloseButton
@onready var volume_title: Label = $ScrollContainer/Card/VolumeSection/VolumeTitle
@onready var music_label: Label = $ScrollContainer/Card/VolumeSection/MusicLabel
@onready var music_slider: HSlider = $ScrollContainer/Card/VolumeSection/MusicSlider
@onready var music_percent: Label = $ScrollContainer/Card/VolumeSection/MusicPercent
@onready var sfx_label: Label = $ScrollContainer/Card/VolumeSection/SfxLabel
@onready var sfx_slider: HSlider = $ScrollContainer/Card/VolumeSection/SfxSlider
@onready var sfx_percent: Label = $ScrollContainer/Card/VolumeSection/SfxPercent

@onready var language_title: Label = $ScrollContainer/Card/LanguageSection/LanguageTitle
@onready var lang_en_button: Button = $ScrollContainer/Card/LanguageSection/LangEnButton
@onready var lang_es_button: Button = $ScrollContainer/Card/LanguageSection/LangEsButton
@onready var lang_pr_button: Button = $ScrollContainer/Card/LanguageSection/LangPrButton

@onready var gameplay_title: Label = $ScrollContainer/Card/GameplaySection/GameplayTitle
@onready var touch_label: Label = $ScrollContainer/Card/GameplaySection/TouchLabel
@onready var touch_toggle: Panel = $ScrollContainer/Card/GameplaySection/TouchToggle
@onready var fall_label: Label = $ScrollContainer/Card/GameplaySection/FallLabel
@onready var fall_toggle: Panel = $ScrollContainer/Card/GameplaySection/FallToggle
@onready var floating_label: Label = $ScrollContainer/Card/GameplaySection/FloatingLabel
@onready var floating_toggle: Panel = $ScrollContainer/Card/GameplaySection/FloatingToggle

@onready var other_title: Label = $ScrollContainer/Card/OtherSection/OtherTitle
@onready var replay_button: Button = $ScrollContainer/Card/OtherSection/ReplayButton
@onready var manual_button: Button = $ScrollContainer/Card/OtherSection/ManualButton

@onready var online_title: Label = $ScrollContainer/Card/GameplaySection/OnlineTitle
@onready var online_label: Label = $ScrollContainer/Card/GameplaySection/OnlineLabel

@onready var export_button: TextureButton = $ScrollContainer/Card/ExportButton
@onready var save_button: TextureButton = $ScrollContainer/Card/SaveButton
@onready var save_label: Label = $ScrollContainer/Card/SaveButton/SaveLabel
@onready var import_button: TextureButton = $ScrollContainer/Card/ImportButton

@onready var modal_dialog = $ModalDialog
@onready var secret_modal: Control = $SecretModal
@onready var secret_input: LineEdit = $SecretModal/Center/Card/Content/SecretInput
@onready var secret_message: Label = $SecretModal/Center/Card/Content/SecretMessage
@onready var secret_submit: Button = $SecretModal/Center/Card/Content/SecretButtons/SecretSubmit
@onready var secret_cancel: Button = $SecretModal/Center/Card/Content/SecretButtons/SecretCancel
@onready var file_dialog: FileDialog = $FileDialog

# ======================= STATE =======================

var _touch_enabled: bool = true
var _fall_damage_enabled: bool = false
var _floating_icons_enabled: bool = true

var _file_dialog_mode: String = ""  # "export" | "import"

# Fade state (see open() / _fade_out_then_close()). _fade_id aborts a
# close that was superseded by a reopen, so it can never hide the
# panel or emit closed twice.
var _fade_tween: Tween = null
var _fade_id: int = 0

var _secret_click_count: int = 0
var _secret_click_deadline_msec: int = 0
# Guard against a fast double-click launching two transitions.
var _starting: bool = false

# Graphics section nodes (preset + individual options). Kept
# null-safe so the screen still opens if a node is missing.
var _graphics_title: Label = null
var _preset_buttons: Dictionary = {}
var _fps_label: Label = null
var _fps_slider: HSlider = null
var _fps_value: Label = null
var _scale_label: Label = null
var _scale_slider: HSlider = null
var _scale_value: Label = null
var _texture_label: Label = null
var _texture_slider: HSlider = null
var _texture_value: Label = null
var _effects_label: Label = null
var _effects_slider: HSlider = null
var _effects_value: Label = null
var _render_label: Label = null
var _render_slider: HSlider = null
var _render_value_label: Label = null


# ======================= LIFECYCLE =======================

func _ready() -> void:
	visible = false

	# Volume.
	music_slider.value_changed.connect(_on_music_volume_changed)
	sfx_slider.value_changed.connect(_on_sfx_volume_changed)

	# Language.
	lang_en_button.pressed.connect(func(): _set_language("en"))
	lang_es_button.pressed.connect(func(): _set_language("es"))
	lang_pr_button.pressed.connect(func(): _set_language("pr"))

	# Toggles (custom pill switches — see _setup_toggle).
	_setup_toggle(touch_toggle, "touch")
	_setup_toggle(fall_toggle, "falldamage")
	_setup_toggle(floating_toggle, "floating")

	# Graphics section (preset + FPS + render scale + textures +
	# effects + render distance).
	_setup_graphics_section()

	# Other.
	replay_button.pressed.connect(_on_replay_pressed)
	manual_button.pressed.connect(_on_manual_pressed)

	# Save row / close.
	export_button.pressed.connect(_on_export_pressed)
	import_button.pressed.connect(_on_import_pressed)
	save_button.pressed.connect(_on_save_pressed)
	close_button.pressed.connect(_on_close_pressed)

	# Title = secret codes (5 clicks within 3 seconds, like the web).
	title_rect.gui_input.connect(_on_title_gui_input)

	# Secret code modal.
	secret_submit.pressed.connect(_on_secret_submit)
	secret_cancel.pressed.connect(_on_secret_cancel)
	secret_input.text_submitted.connect(func(_text: String): _on_secret_submit())

	# Import/export file picker.
	file_dialog.file_selected.connect(_on_file_selected)
	ButtonFeedback.attach_all(self)


# Shows the screen (called by MainMenu) and refreshes every control
# from the saved settings. Fades in (0.2s), like the other menus.
func open() -> void:
	_fade_id += 1
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	visible = true
	modulate.a = 0.0
	_refresh_all()
	AudioManager.play_config_music(true)
	if DiscordPresence.has_method("update_presence"):
		DiscordPresence.update_presence(
			"⚙️ Adjusting settings",
			"Configuring game options",
			{"largeImageKey": "nuclearstic_logo"}
		)
	_fade_tween = create_tween()
	_fade_tween.tween_property(self, "modulate:a", 1.0, FADE_IN_TIME)


# ======================= REFRESH =======================

func _refresh_all() -> void:
	# Volume (0-100, default 50 — same as the web sliders).
	var music_vol: int = SaveManager.get_music_volume()
	var sfx_vol: int = SaveManager.get_sfx_volume()
	music_slider.set_value_no_signal(music_vol)
	sfx_slider.set_value_no_signal(sfx_vol)
	music_percent.text = "%d%%" % music_vol
	sfx_percent.text = "%d%%" % sfx_vol
	AudioManager.set_music_volume(music_vol / 100.0)
	AudioManager.set_sfx_volume(sfx_vol / 100.0)
	AudioManager.set_sfx_enabled(SaveManager.is_sfx_enabled())
	AudioManager.update_all_volumes()

	# Toggles.
	_touch_enabled = SaveManager.get_touch_enabled()
	_fall_damage_enabled = SaveManager.is_fall_damage_enabled()
	_floating_icons_enabled = SaveManager.get_floating_icons_enabled()
	_update_toggle_visual(touch_toggle, _touch_enabled, false)
	_update_toggle_visual(fall_toggle, _fall_damage_enabled, false)
	_update_toggle_visual(floating_toggle, _floating_icons_enabled, false)

	# Graphics (preset + individual values).
	_refresh_graphics_controls()

	_update_lang_buttons()
	apply_language()


# Rewrites every label from the current locale (config.* keys).
func apply_language() -> void:
	volume_title.text = LocaleManager.get_translation("config.volume")
	music_label.text = LocaleManager.get_translation("config.music")
	sfx_label.text = LocaleManager.get_translation("config.sfx")
	language_title.text = LocaleManager.get_translation("config.language")
	gameplay_title.text = LocaleManager.get_translation("config.gameplay")
	touch_label.text = LocaleManager.get_translation("config.showTouch")
	fall_label.text = LocaleManager.get_translation("config.fallDamage")
	floating_label.text = LocaleManager.get_translation("config.floatingIcons")
	if _graphics_title != null:
		_graphics_title.text = _tr("config.graphics", "Graphics")
	if _fps_label != null:
		_fps_label.text = _tr("config.fps", "FPS")
	if _scale_label != null:
		_scale_label.text = _tr("config.resolutionScale", "Resolution")
	if _texture_label != null:
		_texture_label.text = _tr("config.textureQuality", "Textures")
	if _effects_label != null:
		_effects_label.text = _tr("config.effectsQuality", "Effects")
	if _render_label != null:
		_render_label.text = _tr("config.distance", "Distance")
	for preset_id in _preset_buttons.keys():
		var preset_button := _preset_buttons[preset_id] as Button
		if preset_button != null:
			preset_button.text = _preset_text(preset_id)
	other_title.text = LocaleManager.get_translation("config.other")
	replay_button.text = LocaleManager.get_translation("config.replayTutorial")
	manual_button.text = LocaleManager.get_translation("config.manual")
	lang_en_button.text = LocaleManager.get_translation("config.langEn")
	lang_es_button.text = LocaleManager.get_translation("config.langEs")
	lang_pr_button.text = LocaleManager.get_translation("config.langPr")
	save_label.text = LocaleManager.get_translation("config.save")
	online_title.text = "Online Features"
	online_label.text = "Daily Leaderboard — 1.1.0"
	# Values and the selected preset are localized too.
	_update_graphics_labels()
	_update_preset_buttons()


# ======================= VOLUME =======================

func _on_music_volume_changed(value: float) -> void:
	var percent: int = int(value)
	music_percent.text = "%d%%" % percent
	AudioManager.set_music_volume(percent / 100.0)
	SaveManager.set_music_volume(percent)
	AudioManager.update_all_volumes()


func _on_sfx_volume_changed(value: float) -> void:
	var percent: int = int(value)
	sfx_percent.text = "%d%%" % percent
	AudioManager.set_sfx_volume(percent / 100.0)
	SaveManager.set_sfx_volume(percent)
	AudioManager.update_all_volumes()


# ======================= LANGUAGE =======================

func _set_language(lang: String) -> void:
	if LocaleManager.get_current_locale() == lang:
		return
	LocaleManager.set_locale(lang)  # also SaveManager.set_language(lang)
	_update_lang_buttons()
	apply_language()


func _update_lang_buttons() -> void:
	var current: String = LocaleManager.get_current_locale()
	_set_pill_active(lang_en_button, current == "en")
	_set_pill_active(lang_es_button, current == "es")
	_set_pill_active(lang_pr_button, current == "pr")


# Shared active state for the language and preset pill buttons:
# Web .active = gold glow + scale 1.04.
func _set_pill_active(button: Button, active: bool) -> void:
	# Web .active: gold glow + scale 1.04.
	button.modulate = Color(1.15, 1.05, 0.7, 1.0) if active else Color(1, 1, 1, 1)
	button.scale = Vector2(1.04, 1.04) if active else Vector2.ONE


# ======================= TOGGLES =======================

func _setup_toggle(toggle: Panel, kind: String) -> void:
	toggle.gui_input.connect(func(event: InputEvent) -> void:
		if event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
				_on_toggle_pressed(kind)
	)


func _on_toggle_pressed(kind: String) -> void:
	match kind:
		"touch":
			_touch_enabled = not _touch_enabled
			SaveManager.set_touch_enabled(_touch_enabled)
			_update_toggle_visual(touch_toggle, _touch_enabled, true)
		"falldamage":
			_fall_damage_enabled = not _fall_damage_enabled
			SaveManager.set_fall_damage_enabled(_fall_damage_enabled)
			_update_toggle_visual(fall_toggle, _fall_damage_enabled, true)
		"floating":
			_floating_icons_enabled = not _floating_icons_enabled
			SaveManager.set_floating_icons_enabled(_floating_icons_enabled)
			_update_toggle_visual(floating_toggle, _floating_icons_enabled, true)


func _update_toggle_visual(toggle: Panel, active: bool, animate: bool) -> void:
	var style := toggle.get_theme_stylebox("panel") as StyleBoxFlat
	if style != null:
		style.bg_color = TOGGLE_ON_BG if active else TOGGLE_OFF_BG
	var knob := toggle.get_node_or_null("Knob") as Panel
	if knob == null:
		return
	var knob_style := knob.get_theme_stylebox("panel") as StyleBoxFlat
	if knob_style != null:
		knob_style.bg_color = KNOB_ON_BG if active else KNOB_OFF_BG
	# Off x=6, on x=61 (105 wide - 38 knob - 6 margin), like the web's
	# translateX(7.2cqi).
	var target_x: float = 61.0 if active else 6.0
	if animate:
		var tween := create_tween()
		tween.tween_property(knob, "position:x", target_x, 0.2)
	else:
		knob.position.x = target_x


# ======================= GRAPHICS =======================

# Finds the Graphics section nodes once. Missing nodes leave the
# screen usable (the rest of the options keep working).
func _setup_graphics_section() -> void:
	var base := "ScrollContainer/Card/GraphicsSection"
	_graphics_title = get_node_or_null(base + "/GraphicsTitle") as Label
	_preset_buttons = {
		GraphicsSettings.PRESET_LOW: get_node_or_null(base + "/PresetLowButton") as Button,
		GraphicsSettings.PRESET_MEDIUM: get_node_or_null(base + "/PresetMediumButton") as Button,
		GraphicsSettings.PRESET_HIGH: get_node_or_null(base + "/PresetHighButton") as Button,
		GraphicsSettings.PRESET_CUSTOM: get_node_or_null(base + "/PresetCustomButton") as Button,
	}
	for preset_id in _preset_buttons.keys():
		var preset_button := _preset_buttons[preset_id] as Button
		if preset_button != null:
			preset_button.pressed.connect(_on_preset_pressed.bind(preset_id))

	_fps_label = get_node_or_null(base + "/FpsLabel") as Label
	_fps_slider = get_node_or_null(base + "/FpsSlider") as HSlider
	_fps_value = get_node_or_null(base + "/FpsValue") as Label
	_scale_label = get_node_or_null(base + "/ScaleLabel") as Label
	_scale_slider = get_node_or_null(base + "/ScaleSlider") as HSlider
	_scale_value = get_node_or_null(base + "/ScaleValue") as Label
	_texture_label = get_node_or_null(base + "/TextureLabel") as Label
	_texture_slider = get_node_or_null(base + "/TextureSlider") as HSlider
	_texture_value = get_node_or_null(base + "/TextureValue") as Label
	_effects_label = get_node_or_null(base + "/EffectsLabel") as Label
	_effects_slider = get_node_or_null(base + "/EffectsSlider") as HSlider
	_effects_value = get_node_or_null(base + "/EffectsValue") as Label
	_render_label = get_node_or_null(base + "/RenderLabel") as Label
	_render_slider = get_node_or_null(base + "/RenderSlider") as HSlider
	_render_value_label = get_node_or_null(base + "/RenderValue") as Label

	if _fps_slider != null:
		_fps_slider.max_value = float(GraphicsSettings.FPS_VALUES.size() - 1)
		_fps_slider.step = 1.0
		_fps_slider.value_changed.connect(_on_fps_changed)
	if _scale_slider != null:
		_scale_slider.value_changed.connect(_on_scale_changed)
	if _texture_slider != null:
		_texture_slider.value_changed.connect(_on_texture_changed)
	if _effects_slider != null:
		_effects_slider.value_changed.connect(_on_effects_changed)
	if _render_slider != null:
		_render_slider.value_changed.connect(_on_render_distance_changed)


# Refreshes every control from the saved values (opening the screen
# or picking a preset).
func _refresh_graphics_controls() -> void:
	if _fps_slider != null:
		_fps_slider.set_value_no_signal(GraphicsSettings.fps_index(SaveManager.get_max_fps()))
	if _scale_slider != null:
		_scale_slider.set_value_no_signal(SaveManager.get_resolution_scale())
	if _texture_slider != null:
		_texture_slider.set_value_no_signal(GraphicsSettings.quality_index(SaveManager.get_texture_quality()))
	if _effects_slider != null:
		_effects_slider.set_value_no_signal(GraphicsSettings.quality_index(SaveManager.get_effects_quality()))
	if _render_slider != null:
		_render_slider.set_value_no_signal(SaveManager.get_render_distance())
	_update_graphics_labels()
	_update_preset_buttons()


func _update_graphics_labels() -> void:
	if _fps_value != null:
		var fps: int = SaveManager.get_max_fps()
		_fps_value.text = _tr("config.fpsUnlimited", "MAX") if fps <= 0 else str(fps)
	if _scale_value != null:
		_scale_value.text = "%d%%" % SaveManager.get_resolution_scale()
	if _texture_value != null:
		_texture_value.text = _quality_text(SaveManager.get_texture_quality())
	if _effects_value != null:
		_effects_value.text = _quality_text(SaveManager.get_effects_quality())
	_update_render_value_label()


func _update_preset_buttons() -> void:
	var current: String = GraphicsSettings.get_preset()
	for preset_id in _preset_buttons.keys():
		var preset_button := _preset_buttons[preset_id] as Button
		if preset_button != null:
			_set_pill_active(preset_button, preset_id == current)


func _on_preset_pressed(preset: String) -> void:
	AudioManager.play_click_sfx()
	GraphicsSettings.set_preset(preset)
	_refresh_graphics_controls()


func _on_fps_changed(value: float) -> void:
	var index: int = clampi(int(round(value)), 0, GraphicsSettings.FPS_VALUES.size() - 1)
	GraphicsSettings.set_max_fps(int(GraphicsSettings.FPS_VALUES[index]))
	_update_graphics_labels()
	_update_preset_buttons()


func _on_scale_changed(value: float) -> void:
	GraphicsSettings.set_resolution_scale(int(round(value)))
	_update_graphics_labels()
	_update_preset_buttons()


func _on_texture_changed(value: float) -> void:
	GraphicsSettings.set_texture_quality(GraphicsSettings.quality_name(int(round(value))))
	_update_graphics_labels()
	_update_preset_buttons()


func _on_effects_changed(value: float) -> void:
	GraphicsSettings.set_effects_quality(GraphicsSettings.quality_name(int(round(value))))
	_update_graphics_labels()
	_update_preset_buttons()


func _on_render_distance_changed(value: float) -> void:
	GraphicsSettings.set_render_distance(int(round(value)))
	_update_render_value_label()
	_update_preset_buttons()


func _preset_text(preset: String) -> String:
	if preset == GraphicsSettings.PRESET_LOW:
		return _tr("config.qualityLow", "Low")
	if preset == GraphicsSettings.PRESET_MEDIUM:
		return _tr("config.qualityMedium", "Medium")
	if preset == GraphicsSettings.PRESET_HIGH:
		return _tr("config.qualityHigh", "High")
	return _tr("config.qualityCustom", "Custom")


func _quality_text(quality: String) -> String:
	if quality == "low":
		return _tr("config.qualityLow", "Low")
	if quality == "medium":
		return _tr("config.qualityMedium", "Medium")
	return _tr("config.qualityHigh", "High")


# Render Distance display names from the locales (logic stays 0-4,
# only the label shows names). 4 has no own name yet, so it clamps to
# XtraLong like before. get_translation returns the key itself when
# the key is missing, so the fallback only fires when we check for it.
func _render_distance_names() -> Array[String]:
	return [
		_tr("config.renderLow", "Low"),
		_tr("config.renderMedium", "Medium"),
		_tr("config.renderLong", "Long"),
		_tr("config.renderXtraLong", "XtraLong"),
		_tr("config.renderUltraLong", "UltraLong"),
	]


func _tr(key: String, fallback: String) -> String:
	var text = LocaleManager.get_translation(key)
	if text is String and text != "" and text != key:
		return text
	return fallback


func _update_render_value_label() -> void:
	if _render_value_label != null:
		var names: Array[String] = _render_distance_names()
		var index: int = clampi(SaveManager.get_render_distance(), 0, names.size() - 1)
		_render_value_label.text = names[index]


# ======================= OTHER BUTTONS =======================

func _on_replay_pressed() -> void:
	if _starting:
		return
	_starting = true
	AudioManager.play_click_sfx()
	SaveManager.set_tutorial_completed(false)
	var tutorial_config: Dictionary = {
		"mode": "tutorial",
		"seed": null,
		"level": 1,
		"character": "student",
		"size": 5,
		"hazards": 1,
		"obstacles": 1,
		"goals": 1,
		"zone": "backyard",
	}
	SaveManager.save_config(tutorial_config)
	GameManager.config = tutorial_config
	GameManager.set_locale_manager(LocaleManager)
	var transition = load(SCENE_TRANSITION_SCRIPT).new()
	get_tree().root.add_child(transition)
	transition.transition_to(GAME_SCENE)


func _on_manual_pressed() -> void:
	OS.shell_open(MANUAL_URL)


# ======================= CLOSE / SAVE =======================

func _on_close_pressed() -> void:
	AudioManager.play_click_sfx()
	_fade_out_then_close()


func _on_save_pressed() -> void:
	# Everything already saved live on change; SAVE is confirm +
	# grade sound, then fade out and close (like the web's 200ms).
	AudioManager.play_sfx("grade.mp3", false, 0.5)
	_fade_out_then_close()


# Fades the panel out (0.15s), hides it and emits closed. A reopen
# during the fade aborts the hide/emit (see _fade_id).
func _fade_out_then_close() -> void:
	_fade_id += 1
	var my_id: int = _fade_id
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween()
	_fade_tween.tween_property(self, "modulate:a", 0.0, FADE_OUT_TIME)
	await get_tree().create_timer(FADE_OUT_TIME).timeout
	if my_id != _fade_id:
		return
	visible = false
	modulate.a = 1.0
	closed.emit()


# ======================= SECRET CODES =======================

func _on_title_gui_input(event: InputEvent) -> void:
	if not (event is InputEventMouseButton):
		return
	var mb := event as InputEventMouseButton
	if not mb.pressed or mb.button_index != MOUSE_BUTTON_LEFT:
		return
	var now_msec: int = Time.get_ticks_msec()
	if now_msec > _secret_click_deadline_msec:
		_secret_click_count = 0
	_secret_click_count += 1
	_secret_click_deadline_msec = now_msec + 3000
	if _secret_click_count >= 5:
		_secret_click_count = 0
		_show_secret_modal()


func _show_secret_modal() -> void:
	secret_input.text = ""
	secret_message.text = ""
	secret_modal.visible = true
	secret_input.grab_focus()


func _on_secret_cancel() -> void:
	secret_modal.visible = false


func _on_secret_submit() -> void:
	var code: String = secret_input.text.strip_edges().to_lower()
	secret_modal.visible = false
	_process_secret_code(code)


func _process_secret_code(code: String) -> void:
	if code == "":
		return

	# Debug level codes: lvl10, lvl20, ..., lvl150. They start a
	# throwaway Pacifist session at that display level and never save
	# a run, a record or points.
	var debug_level: int = _parse_debug_level_code(code)
	if debug_level > 0:
		_start_debug_level(debug_level)
		return

	match code:
		"back2school":
			if not SaveManager.is_secret_code_activated("back2school"):
				SaveManager.activate_secret_code("back2school")
				modal_dialog.show_message(
					LocaleManager.get_translation("config.secretBack2school")
				)
			else:
				modal_dialog.show_message(
					LocaleManager.get_translation("config.secretAlready")
				)
		"masiosare":
			LocaleManager.set_locale("mx")
			_update_lang_buttons()
			apply_language()
			modal_dialog.show_message(
				LocaleManager.get_translation("config.secretMasiosare")
			)
		"debugthisdesert":
			if _starting:
				return
			_starting = true
			var test_config: Dictionary = {
				"mode": "test",
				"seed": null,
				"level": 1,
				"character": "chef",
				"size": 24,
				"hazards": 1,
				"obstacles": 1,
				"goals": null,
				"zone": "desert",
			}
			SaveManager.save_config(test_config)
			GameManager.config = test_config
			GameManager.set_locale_manager(LocaleManager)
			var transition = load(SCENE_TRANSITION_SCRIPT).new()
			get_tree().root.add_child(transition)
			transition.transition_to(GAME_SCENE)
		"debugthissnow":
			if _starting:
				return
			_starting = true
			var test_config: Dictionary = {
				"mode": "test",
				"seed": null,
				"level": 1,
				"character": "chef",
				"size": 24,
				"hazards": 1,
				"obstacles": 1,
				"goals": null,
				"zone": "snow",
			}
			SaveManager.save_config(test_config)
			GameManager.config = test_config
			GameManager.set_locale_manager(LocaleManager)
			var transition = load(SCENE_TRANSITION_SCRIPT).new()
			get_tree().root.add_child(transition)
			transition.transition_to(GAME_SCENE)
		"debugthisscrap":
			if _starting:
				return
			_starting = true
			var test_config: Dictionary = {
				"mode": "test",
				"seed": null,
				"level": 1,
				"character": "chef",
				"size": 24,
				"hazards": 1,
				"obstacles": 1,
				"goals": null,
				"zone": "scrapland",
			}
			SaveManager.save_config(test_config)
			GameManager.config = test_config
			GameManager.set_locale_manager(LocaleManager)
			var transition = load(SCENE_TRANSITION_SCRIPT).new()
			get_tree().root.add_child(transition)
			transition.transition_to(GAME_SCENE)
		_:
			modal_dialog.show_message(
				LocaleManager.get_translation("config.secretInvalid")
			)


# Returns the display level for a valid lvlN code (10..120 step 10),
# or 0 when the code is not a level code.
func _parse_debug_level_code(code: String) -> int:
	if not code.begins_with("lvl"):
		return 0
	var number_text: String = code.substr(3)
	if not number_text.is_valid_int():
		return 0
	var level: int = number_text.to_int()
	if level < 10 or level > 150 or level % 10 != 0:
		return 0
	return level


func _start_debug_level(display_level: int) -> void:
	if _starting:
		return
	_starting = true

	var logical_level: int = DifficultyScaler.get_logical_level(display_level)
	var config: Dictionary = {
		"mode": "legacy",
		"debug": true,
		"level": display_level,
		"difficult": "pacifist",
		"seed": null,
		"character": "chef",
		"size": DifficultyScaler.get_board_size(logical_level),
		"hazards": logical_level,
		"obstacles": logical_level,
		"pals": DifficultyScaler.get_pal_count(logical_level),
		"goals": DifficultyScaler.get_pal_count(logical_level),
		"zone": DifficultyScaler.get_zone_by_level(display_level, "debug"),
		"run_id": "",
	}
	DebugLog.info("CONFIG", "debug level code: lvl%d (logical %d, zone %s)" % [
		display_level, logical_level, str(config["zone"])
	])

	# Deliberately NOT SaveManager.save_config(): this session is a
	# throwaway and must not overwrite the player's saved config.
	GameManager.config = config
	GameManager.set_locale_manager(LocaleManager)
	var transition = load(SCENE_TRANSITION_SCRIPT).new()
	get_tree().root.add_child(transition)
	transition.transition_to(GAME_SCENE)


# ======================= IMPORT / EXPORT =======================
# Native OS picker (DisplayServer.file_dialog_show): on Android it
# opens the system picker (SAF) and on PC the OS file explorer, so
# the .json in Downloads is reachable. The built-in FileDialog node
# is only a fallback when the platform has no native dialog — it is
# Godot's own window, not the OS explorer, and on Android it cannot
# leave the app's own folder (scoped storage), so the .json never
# shows up there.

func _on_export_pressed() -> void:
	_file_dialog_mode = "export"
	_show_native_file_dialog(
		"NuclearStic Mines",
		DisplayServer.FILE_DIALOG_MODE_SAVE_FILE,
		"nuclearstic_save_%d.json" % Time.get_unix_time_from_system()
	)


func _on_import_pressed() -> void:
	_file_dialog_mode = "import"
	_show_native_file_dialog(
		"NuclearStic Mines",
		DisplayServer.FILE_DIALOG_MODE_OPEN_FILE,
		""
	)


# Opens the OS native file picker when the platform supports it
# (FEATURE_NATIVE_DIALOG_FILE: Linux, Windows, macOS, Android).
# Falls back to the embedded FileDialog node otherwise. The native
# picker is async: the result arrives in _on_native_file_selected.
func _show_native_file_dialog(title: String, mode: DisplayServer.FileDialogMode, filename: String) -> void:
	if DisplayServer.has_feature(DisplayServer.FEATURE_NATIVE_DIALOG_FILE):
		var downloads_dir: String = OS.get_system_dir(OS.SYSTEM_DIR_DOWNLOADS)
		var err: Error = DisplayServer.file_dialog_show(
			title,
			downloads_dir,
			filename,
			false,
			mode,
			PackedStringArray(["*.json;JSON backup;application/json"]),
			Callable(self, "_on_native_file_selected")
		)
		if err == OK:
			return
	# No native dialog (or it failed): embedded FileDialog fallback.
	if mode == DisplayServer.FILE_DIALOG_MODE_SAVE_FILE:
		file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
		file_dialog.current_file = filename
	else:
		file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
		file_dialog.filters = PackedStringArray(["*.json ; JSON backup"])
	file_dialog.popup_centered(Vector2i(700, 450))


# Callback from the native picker: status=false when the user
# cancels. On Android selected_paths holds a content:// URI, which
# FileAccess can read/write directly.
func _on_native_file_selected(status: bool, selected_paths: PackedStringArray, _selected_filter_index: int) -> void:
	if not status or selected_paths.is_empty():
		return
	_on_file_selected(selected_paths[0])



func _on_file_selected(path: String) -> void:
	if _file_dialog_mode == "export":
		if _copy_file(SAVE_PATH, path):
			modal_dialog.show_message(
				LocaleManager.get_translation("config.exportSuccess")
			)
		else:
			modal_dialog.show_message(
				LocaleManager.get_translation("config.exportManual")
			)
	elif _file_dialog_mode == "import":
		# 1) Godot backup: a ConfigFile with the save section.
		var probe := ConfigFile.new()
		if probe.load(path) == OK and probe.has_section("data"):
			if _copy_file(path, SAVE_PATH):
				# The save file changed outside SaveManager: drop its
				# in-memory copy before re-reading settings.
				SaveManager.invalidate_cache()
				modal_dialog.show_message(
					LocaleManager.get_translation("config.importSuccess")
				)
				# Re-apply the imported settings without a full restart.
				LocaleManager.load_locale(SaveManager.get_language())
				_refresh_all()
			else:
				modal_dialog.show_message(
					LocaleManager.get_translation("config.importError")
				)
			return
		# 2) Web backup: a flat JSON dump of localStorage (e.g.
		# lildud.json). Before this, it failed the ConfigFile probe
		# above and the import always errored — that's why old web
		# saves never loaded. See _import_web_json().
		if _import_web_json(path):
			modal_dialog.show_message(
				LocaleManager.get_translation("config.importSuccess")
			)
			LocaleManager.load_locale(SaveManager.get_language())
			_refresh_all()
		else:
			modal_dialog.show_message(
				LocaleManager.get_translation("config.importError")
			)


# Imports a web localStorage JSON dump into the Godot save file.
# Returns false when the file is not a valid web save.
func _import_web_json(path: String) -> bool:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return false
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	if not (parsed is Dictionary) or parsed.is_empty():
		return false
	# Sanity check: a real web save has encrypted entries, or at
	# least the plain settings keys. Anything else is not a save.
	var looks_like_save: bool = false
	for key in parsed.keys():
		if str(key).begins_with("NSK1:") or str(key) == "language" or str(key) == "username":
			looks_like_save = true
			break
	if not looks_like_save:
		return false

	# Encrypted entries go straight into the ConfigFile as-is.
	var config := ConfigFile.new()
	for key in parsed.keys():
		if str(key).begins_with("NSK1:"):
			config.set_value("data", str(key), str(parsed[key]))
	config.save(SAVE_PATH)

	# SaveManager cached the old file; invalidate it BEFORE the loop
	# below, or set_value would save the stale cache over the import.
	SaveManager.invalidate_cache()

	# Plaintext keys are re-saved encrypted, like a Godot save.
	for key in parsed.keys():
		if not str(key).begins_with("NSK1:"):
			SaveManager.set_value(str(key), str(parsed[key]))
	return true


func _copy_file(from_path: String, to_path: String) -> bool:
	var src := FileAccess.open(from_path, FileAccess.READ)
	if src == null:
		return false
	var bytes: PackedByteArray = src.get_buffer(src.get_length())
	src.close()
	var dst := FileAccess.open(to_path, FileAccess.WRITE)
	if dst == null:
		return false
	dst.store_buffer(bytes)
	dst.close()
	return true
