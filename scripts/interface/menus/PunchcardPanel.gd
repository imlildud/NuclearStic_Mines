# ==============================================================
# ===================== PUNCHCARD PANEL ========================
# ==============================================================
# Handles punchcard display, mode selection (Legacy/Daily/Custom),
# configuration generation, texture mapping, seed system, and badges.
#
# Attached to the PunchcardPanel.tscn scene.
# Opens as an overlay on top of MainMenu.

extends Control

# ======================= SIGNALS =======================

signal start_requested(config: Dictionary)
signal closed

# ======================= STATE =======================

var punchcard_mode: String = ""
var daily_config: Dictionary = {}
var current_config: Dictionary = {}
# Extra data from the Passport when opening a Legacy run:
# { "difficulty": "pacifist"|"classic"|"hardcore", "level": int, "character": String }
var _pending_legacy: Dictionary = {}
# Character ids currently shown in the Legacy select, in item order.
var _legacy_char_ids: Array = []
var locale_manager = null
var custom_keychains: Array = []
var _last_locale: String = ""
var _backyard_unlocked: bool = false

# Menu transition fades (phase 1 of effects): opacity tweens, not shaders.
const FADE_IN_TIME: float = 0.2
const FADE_OUT_TIME: float = 0.15

var _fade_tween: Tween = null
var _fade_id: int = 0

# ======================= LIFECYCLE =======================

func _ready() -> void:
	visible = false
	$ModalDialog.visible = false
	_populate_selects()

	# Asegura los pivotes en el centro de los botones antes de conectarlos
	for button in _get_all_buttons():
		if button is Control:
			button.pivot_offset = button.size / 2.0

	_wire_buttons()


func _populate_selects() -> void:
	# Character
	# The id goes in the item metadata: the visible label is translated.
	# Legacy's list is rebuilt per run by _populate_legacy_characters()
	# because Classic hides the dead and Hardcore locks the chosen one.
	var char_ids = ["chef", "mosquito", "mommy", "scout"]
	var custom_chars: OptionButton = $Punchcard/CharSection/CustomCharSelect
	custom_chars.clear()
	for i in range(char_ids.size()):
		custom_chars.add_item(_tr("menu.punchcard." + char_ids[i], char_ids[i].capitalize()))
		custom_chars.set_item_metadata(i, char_ids[i])

	# Size
	var sizes: OptionButton = $Punchcard/SizeSection/CustomSizeSelect
	sizes.clear()
	var size_keys = ["small", "medium", "large", "xtraLarge", "ultraLarge"]
	var size_values = [8, 12, 16, 20, 24]
	var size_fallbacks = ["Small", "Medium", "Large", "Xtra-Large", "Ultra-Large"]
	for i in range(size_keys.size()):
		sizes.add_item(_tr("menu.punchcard." + size_keys[i], size_fallbacks[i]))
		sizes.set_item_metadata(i, size_values[i])

	# Hazards
	var hazards: OptionButton = $Punchcard/HazardsSection/CustomHazardsSelect
	hazards.clear()
	var hazard_values = [1, 5, 10, 15, 20, 30]
	var hazard_keys = ["low", "medium", "high", "xtraHigh", "ultraHigh", "nsanelyHigh"]
	var hazard_fallbacks = ["Low", "Medium", "High", "Xtra-High", "Ultra-High", "Nsanely-High"]
	for i in range(hazard_values.size()):
		hazards.add_item(_tr("menu.punchcard." + hazard_keys[i], hazard_fallbacks[i]))
		hazards.set_item_metadata(i, hazard_values[i])

	# Obstacles
	var obstacles: OptionButton = $Punchcard/ObstaclesSection/CustomObstaclesSelect
	obstacles.clear()
	var obstacle_values = [1, 3, 5, 10, 15, 20]
	for i in range(obstacle_values.size()):
		obstacles.add_item(_tr("menu.punchcard." + hazard_keys[i], hazard_fallbacks[i]))
		obstacles.set_item_metadata(i, obstacle_values[i])

	# Pals
	var pals: OptionButton = $Punchcard/PalsSection/CustomPalsSelect
	pals.clear()
	for i in range(1, 6):
		pals.add_item(str(i))

	# Zone — note: scrapland / roots / glowyland have no key in any
	# locale file yet, so they keep their English name until you add
	# menu.punchcard.scrapland / .roots / .glowyland to en/es/mx.json.
	var zone: OptionButton = $Punchcard/ZoneSection/CustomZoneSelect
	zone.clear()
	var zones = ["Desert", "Snow", "Scrapland", "Roots", "Glowyland", "Ash"]
	var zone_ids = ["desert", "snow", "scrapland", "roots", "glowyland", "ash"]
	if SaveManager.is_secret_code_activated("back2school"):
		zones.push_front("Backyard")
		zone_ids.push_front("backyard")
	for i in range(zones.size()):
		zone.add_item(_tr("menu.punchcard." + zone_ids[i], zones[i]))
		zone.set_item_metadata(i, zone_ids[i])


# Rebuilds the Legacy character list for the run being configured:
#   - Pacifist: all four characters.
#   - Classic: only the characters still alive in the run (the punchcard
#     must not let the player mount a dead one).
#   - Hardcore: only the character locked to the run, once it has one.
func _populate_legacy_characters(difficulty: String) -> void:
	var select: OptionButton = $Punchcard/CharSection/LegacyCharSelect
	select.clear()
	_legacy_char_ids = []

	var run_id: String = str(_pending_legacy.get("run_id", ""))
	var pending_character: String = str(_pending_legacy.get("character", ""))
	var allowed: Array = ["chef", "mosquito", "mommy", "scout"]

	if run_id != "" and SaveManager.has_legacy_run(run_id):
		if difficulty == "classic":
			var alive: Array = SaveManager.get_legacy_alive_characters(run_id)
			if not alive.is_empty():
				allowed = alive
		elif difficulty == "hardcore" and pending_character != "":
			allowed = [pending_character]

	for character in allowed:
		var character_id: String = str(character)
		select.add_item(_tr("menu.punchcard." + character_id, character_id.capitalize()))
		select.set_item_metadata(select.item_count - 1, character_id)
		_legacy_char_ids.append(character_id)

	var index: int = _legacy_char_ids.find(pending_character)
	select.select(index if index >= 0 else 0)


# Translates a key, falling back to the given English text when the key
# is missing (get_translation returns the key itself in that case).
func _tr(key: String, fallback: String) -> String:
	var t: String = LocaleManager.get_translation(key)
	if t == "" or t == key:
		return fallback
	return t


# Rewrites the section titles from the current locale — the scene
# hardcodes them in English ("Character", "Size", ...).
func _apply_language() -> void:
	$Punchcard/CharSection/CharLabel.text = _tr("menu.punchcard.character", "Character")
	$Punchcard/SizeSection/SizeLabel.text = _tr("menu.punchcard.size", "Size")
	$Punchcard/HazardsSection/HazardsLabel.text = _tr("menu.punchcard.hazards", "Hazards")
	$Punchcard/ObstaclesSection/ObstaclesLabel.text = _tr("menu.punchcard.obstacles", "Obstacles")
	$Punchcard/PalsSection/PalsLabel.text = _tr("menu.punchcard.wanted", "Wanted:")
	$Punchcard/ZoneSection/ZoneLabel.text = _tr("menu.punchcard.zone", "Zone")


func _wire_buttons() -> void:
	$Punchcard/CloseButton.pressed.connect(_on_close_pressed)
	$Punchcard/StartButton.pressed.connect(_on_start_pressed)
	$Punchcard/SeedButton.pressed.connect(_on_seed_pressed)
	$Punchcard/KeychainButton.pressed.connect(_on_keychain_pressed)
	$Punchcard/DiceButton.pressed.connect(_on_dice_pressed)
	$ModalDialog/ModalCard/ModalOkButton.pressed.connect(_on_modal_ok)

	# Mode-specific option buttons
	$Punchcard/CharSection/LegacyCharSelect.item_selected.connect(_on_legacy_char_changed)
	$Punchcard/CharSection/CustomCharSelect.item_selected.connect(_on_custom_option_changed)
	$Punchcard/SizeSection/CustomSizeSelect.item_selected.connect(_on_custom_option_changed)
	$Punchcard/HazardsSection/CustomHazardsSelect.item_selected.connect(_on_custom_option_changed)
	$Punchcard/ObstaclesSection/CustomObstaclesSelect.item_selected.connect(_on_custom_option_changed)
	$Punchcard/PalsSection/CustomPalsSelect.item_selected.connect(_on_custom_option_changed)
	$Punchcard/ZoneSection/CustomZoneSelect.item_selected.connect(_on_custom_option_changed)

	# Hover/click effects imitando CSS (Scale & Brightness/Modulate)
	for button in _get_all_buttons():
		button.mouse_entered.connect(func():
			if AudioManager.has_method("play_hover_sfx"):
				AudioManager.play_hover_sfx()
			var tween = create_tween().set_parallel(true)
			tween.tween_property(button, "modulate", Color(1.25, 1.25, 1.25), 0.1)
			tween.tween_property(button, "scale", Vector2(1.05, 1.05), 0.1)
		)
		button.mouse_exited.connect(func():
			var tween = create_tween().set_parallel(true)
			tween.tween_property(button, "modulate", Color(1.0, 1.0, 1.0), 0.1)
			tween.tween_property(button, "scale", Vector2(1.0, 1.0), 0.1)
		)
		button.button_down.connect(func():
			var tween = create_tween().set_parallel(true)
			tween.tween_property(button, "modulate", Color(0.75, 0.75, 0.75), 0.1)
			tween.tween_property(button, "scale", Vector2(0.95, 0.95), 0.1)
		)
		button.button_up.connect(func():
			var tween = create_tween().set_parallel(true)
			tween.tween_property(button, "modulate", Color(1.25, 1.25, 1.25), 0.1)
			tween.tween_property(button, "scale", Vector2(1.05, 1.05), 0.1)
		)


func _get_all_buttons() -> Array:
	return [
		$Punchcard/CloseButton,
		$Punchcard/StartButton,
		$Punchcard/SeedButton,
		$Punchcard/KeychainButton,
		$Punchcard/DiceButton,
		$ModalDialog/ModalCard/ModalOkButton,
	]

# ======================= PUBLIC API =======================

func open(mode: String, overrides: Dictionary = {}) -> void:
	# The Passport hands Legacy the chosen difficulty/run (level and
	# character). Other modes open with an empty dictionary.
	_pending_legacy = overrides.duplicate(true)
	# Hardcore is a Legacy run type now. Daily/Custom are always normal,
	# so a previous hardcore run must not leak its character stats there.
	if mode != "legacy":
		SaveManager.set_hardcore_enabled(false)
	# The selects are populated once in _ready() with hardcoded English.
	# Re-populate them when the language changed since the last open, so
	# option names follow the current locale. Selections are kept when
	# the locale didn't change. (Uses the LocaleManager autoload: nobody
	# ever calls set_locale_manager() on this panel, so the
	# locale_manager var is always null.)
	var backyard_now: bool = SaveManager.is_secret_code_activated("back2school")
	if LocaleManager.get_current_locale() != _last_locale or backyard_now != _backyard_unlocked:
		_populate_selects()
		_last_locale = LocaleManager.get_current_locale()
		_backyard_unlocked = backyard_now
	_apply_language()
	_fade_id += 1
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	visible = true
	modulate.a = 0.0
	_fade_tween = create_tween()
	_fade_tween.tween_property(self, "modulate:a", 1.0, FADE_IN_TIME)
	match mode:
		"legacy": generate_legacy_config()
		"daily":  generate_daily_config()
		"custom": generate_custom_config()
		_:        push_error("Unknown punchcard mode: " + mode)


func get_current_config() -> Dictionary:
	return current_config


func get_punchcard_mode() -> String:
	return punchcard_mode


func set_locale_manager(lm) -> void:
	locale_manager = lm

# ======================= MODE GENERATORS =======================

func generate_legacy_config() -> void:
	punchcard_mode = "legacy"
	_hide_all_selects()
	$Punchcard/TitleCustom.visible = false
	$Punchcard/TitleDaily.visible = true

	var config: Dictionary = _create_base_config()
	config["mode"] = "legacy"
	config["seed"] = generate_random_seed()
	_update_seed_display(config["seed"])

	# Difficulty comes from the Passport. Fall back to the old save flag
	# for any Legacy path that still opens the punchcard directly.
	var difficulty: String = str(_pending_legacy.get("difficulty", ""))
	if not (difficulty in ["pacifist", "classic", "hardcore"]):
		difficulty = "hardcore" if SaveManager.is_hardcore_enabled() else "classic"
	var is_hardcore: bool = difficulty == "hardcore"

	# Build the select for this run before reading its selection.
	_populate_legacy_characters(difficulty)

	var legacy_select: OptionButton = $Punchcard/CharSection/LegacyCharSelect
	var pending_level: int = int(_pending_legacy.get("level", -1))
	var saved_level: int = SaveManager.get_hardcore_level() if is_hardcore else SaveManager.get_legacy_level()
	var level: int = maxi(pending_level if pending_level >= 1 else saved_level, 1)
	var run_id: String = str(_pending_legacy.get("run_id", SaveManager.get_active_legacy_run_id()))
	# Display level drives the UI, the save and the circuits. The board
	# (and therefore the punchcard icons) uses the logical level.
	var logical_level: int = DifficultyScaler.get_logical_level(level)
	config["level"] = level
	config["difficult"] = difficulty
	config["run_id"] = run_id

	# The Passport may hand over the character of a continued run.
	var run_character: String = str(_pending_legacy.get("character", ""))
	if run_character != "":
		legacy_select.select(_index_for_char(run_character))

	if is_hardcore:
		# The Hardcore character is locked for the whole run: once the
		# run has one, the select only shows it and cannot change it.
		legacy_select.disabled = run_character != ""

		config["pals"] = 5
		config["size"] = 12 + logical_level
		config["hazards"] = 5 + logical_level
		config["obstacles"] = 10 + logical_level
		config["zone"] = DifficultyScaler.get_zone_by_level(level, run_id)
	else:
		legacy_select.disabled = false
		config["pals"] = DifficultyScaler.get_pal_count(logical_level)
		config["size"] = logical_level
		config["hazards"] = logical_level
		config["obstacles"] = logical_level
		config["zone"] = DifficultyScaler.get_zone_by_level(level, run_id)

	config["character"] = _selected_char_id(legacy_select)

	daily_config = config
	current_config = config

	_update_punchcard_textures(config)
	_update_punchcard_background()
	_update_custom_elements_visibility(false)
	_update_start_button_visibility()
	_update_badges()


func generate_daily_config() -> void:
	punchcard_mode = "daily"
	_hide_all_selects()
	$Punchcard/TitleCustom.visible = false
	$Punchcard/TitleDaily.visible = true

	var seed_value: int = _generate_daily_seed()
	var random: Callable = _create_seeded_random(seed_value)

	var valid_sizes: Array = [12, 16, 20, 24, 28, 32, 36, 40]
	var size: int = valid_sizes[_get_random_in_range(random, 0, valid_sizes.size() - 1)]

	var config: Dictionary = _create_base_config()
	config["mode"] = "daily"
	config["seed"] = seed_value
	config["size"] = size

	var chars: Array = ["chef", "mosquito", "mommy", "scout"]
	config["character"] = chars[_get_random_in_range(random, 0, chars.size() - 1)]
	config["pals"] = _get_random_in_range(random, 1, 5)

	var zone_list: Array = ["desert", "snow", "scrapland", "roots", "glowyland", "ash"]
	config["zone"] = zone_list[_get_random_in_range(random, 0, zone_list.size() - 1)]

	var intensity_max: int = maxi(1, floori(size / 4.0))
	config["hazards"] = _get_random_in_range(random, 1, intensity_max)
	config["obstacles"] = _get_random_in_range(random, 1, intensity_max)

	daily_config = config
	current_config = config
	_update_punchcard_textures(config)
	_update_seed_display(seed_value)

	_update_start_button_visibility()
	_update_custom_elements_visibility(false)
	_update_badges()


func generate_custom_config() -> void:
	punchcard_mode = "custom"
	_hide_all_selects()
	$Punchcard/DateNote.text = _tr("menu.punchcard.custom", "Custom")

	if current_config.is_empty() or not current_config.has("seed"):
		current_config = _create_base_config()
		current_config["seed"] = generate_random_seed()
	_update_seed_display(current_config["seed"])

	$Punchcard/TitleDaily.visible = false
	$Punchcard/TitleCustom.visible = true

	$Punchcard/CharSection/CustomCharSelect.visible = true
	$Punchcard/SizeSection/CustomSizeSelect.visible = true
	$Punchcard/HazardsSection/CustomHazardsSelect.visible = true
	$Punchcard/ObstaclesSection/CustomObstaclesSelect.visible = true
	$Punchcard/PalsSection/CustomPalsSelect.visible = true
	$Punchcard/ZoneSection/CustomZoneSelect.visible = true

	_update_custom_elements_visibility(true)
	_load_custom_keychains()
	_update_custom_textures()
	_update_start_button_visibility()
	_update_badges()

# ======================= TEXTURE UPDATES =======================

func _update_punchcard_textures(config: Dictionary) -> void:
	$Punchcard/SeedLabel.visible = true
	$Punchcard/CharSection/LegacyCharSelect.visible = false

	# locale_manager is never set on this panel (nobody calls
	# set_locale_manager), so use the LocaleManager autoload directly.
	var seed_prefix: String = _tr("menu.punchcard.seed", "Seed: ")

	if config.has("seed") and config["seed"] != null:
		$Punchcard/SeedLabel.text = "%s%s" % [seed_prefix, str(config["seed"])]
	else:
		$Punchcard/SeedLabel.text = "%s---" % seed_prefix

	if config.get("mode") == "daily":
		var today: Dictionary = Time.get_datetime_dict_from_system()
		$Punchcard/DateNote.text = "%d/%d/%d" % [today["day"], today["month"], today["year"]]
		$Punchcard/DateNote.visible = true

	if config.get("mode") == "legacy":
		$Punchcard/DateNote.text = "Lvl %d" % config.get("level", 1)
		$Punchcard/DateNote.visible = true
		$Punchcard/CharSection/LegacyCharSelect.visible = true

	$Punchcard/CharSection/CharImage.texture = load(PunchcardTextures.get_char_texture(config.get("character", "chef")))

	if config.get("mode") == "legacy":
		# Icons follow the logical board, not the display level. Hardcore
		# config already stores its larger (12 + logical) size.
		$Punchcard/SizeSection/SizeImage.texture = load(PunchcardTextures.get_legacy_size_texture(config.get("size", 1)))
	else:
		$Punchcard/SizeSection/SizeImage.texture = load(PunchcardTextures.get_size_texture(config.get("size", 8)))

	$Punchcard/HazardsSection/HazardsImage.texture = load(PunchcardTextures.get_hazard_texture(config.get("hazards", 1)))
	$Punchcard/ObstaclesSection/ObstaclesImage.texture = load(PunchcardTextures.get_obstacle_texture(config.get("obstacles", 1)))
	$Punchcard/PalsSection/PalsImage.texture = load(PunchcardTextures.get_pals_texture(config.get("pals", 1)))
	$Punchcard/ZoneSection/ZoneImage.texture = load(PunchcardTextures.get_zone_texture(config.get("zone", "desert")))

	_trigger_icon_fade($Punchcard/CharSection/CharImage)
	_trigger_icon_fade($Punchcard/SizeSection/SizeImage)
	_trigger_icon_fade($Punchcard/HazardsSection/HazardsImage)
	_trigger_icon_fade($Punchcard/ObstaclesSection/ObstaclesImage)
	_trigger_icon_fade($Punchcard/PalsSection/PalsImage)
	_trigger_icon_fade($Punchcard/ZoneSection/ZoneImage)


func _trigger_icon_fade(img: TextureRect) -> void:
	if img == null:
		return
	var tween := create_tween()
	img.modulate = Color(1, 1, 1, 0)
	tween.tween_property(img, "modulate", Color(1, 1, 1, 1), 0.3)


func _update_punchcard_background() -> void:
	$Punchcard.texture = load("res://assets/hud/punchcard/punchcard.png")


func _update_punchcard_labels_color() -> void:
	var labels: Array = [
		$Punchcard/CharSection/CharLabel,
		$Punchcard/SizeSection/SizeLabel,
		$Punchcard/HazardsSection/HazardsLabel,
		$Punchcard/ObstaclesSection/ObstaclesLabel,
		$Punchcard/PalsSection/PalsLabel,
		$Punchcard/ZoneSection/ZoneLabel,
	]

	for label in labels:
		label.add_theme_color_override("font_color", Color(0, 0, 0, 1))
		label.remove_theme_color_override("font_shadow_color")

# ======================= BADGES =======================

func _update_badges() -> void:
	if punchcard_mode == "legacy":
		$Punchcard/LegacyBadgeContainer.visible = true
		$Punchcard/DailyBadgeContainer.visible = false

		var difficulty: String = str(current_config.get("difficult", "classic"))
		var badge_image: TextureRect = $Punchcard/LegacyBadgeContainer/LegacyBadgeImage
		var badge_label: Label = $Punchcard/LegacyBadgeContainer/LegacyBadgeLabel
		if difficulty == "pacifist":
			# Pacifist has its own stamp and shows the run level. The
			# Legacy record badge belongs to Classic only.
			badge_image.texture = load("res://assets/hud/menu/passport/pacifistcard.png")
			badge_label.text = ""
		elif difficulty == "hardcore":
			badge_image.texture = load("res://assets/hud/menu/hardcore.png")
			badge_label.text = "Record: %d" % SaveManager.get_hardcore_high_score()
		else:
			var legacy_high: int = SaveManager.get_legacy_high_score()
			badge_image.texture = load(PunchcardTextures.get_legacy_badge(legacy_high))
			badge_label.text = "Record: %d" % legacy_high

	elif punchcard_mode == "daily":
		$Punchcard/LegacyBadgeContainer.visible = false
		$Punchcard/DailyBadgeContainer.visible = true
		_update_daily_badge()

	else:
		$Punchcard/LegacyBadgeContainer.visible = false
		$Punchcard/DailyBadgeContainer.visible = false

	_update_punchcard_labels_color()


func _update_daily_badge() -> void:
	var streak: int = SaveManager.get_daily_streak()
	var fire_file: String = PunchcardTextures.get_daily_fire_image(streak)
	$Punchcard/DailyBadgeContainer/DailyStreakNumber.text = str(streak)
	$Punchcard/DailyBadgeContainer/DailyFire.texture = load(fire_file)

# ======================= SEED SYSTEM =======================

func generate_random_seed() -> int:
	return randi_range(1, 999999999)


func _update_seed_display(seed_value: int) -> void:
	# locale_manager is never set on this panel (nobody calls
	# set_locale_manager), so use the LocaleManager autoload directly.
	var seed_prefix: String = _tr("menu.punchcard.seed", "Seed: ")
	$Punchcard/SeedLabel.text = "%s%d" % [seed_prefix, seed_value]


func _generate_daily_seed() -> int:
	var date: Dictionary = Time.get_date_dict_from_system()
	var date_string: String = "%d-%d-%d" % [date["year"], date["month"], date["day"]]
	var hash_value: int = 0
	for i in range(date_string.length()):
		var shifted: int = _to_int32(hash_value << 5)
		hash_value = _to_int32(date_string.unicode_at(i) + (shifted - hash_value))
	return absi(hash_value)


# Truncates an int64 to a signed 32-bit int (mirrors JS `<<` and `|` semantics).
func _to_int32(value: int) -> int:
	var v: int = value & 0xFFFFFFFF
	if v >= 0x80000000:
		v -= 0x100000000
	return v


func _create_seeded_random(seed_value: int) -> Callable:
	return SeededRandom.create(seed_value)


func _get_random_in_range(random: Callable, min_v: int, max_v: int) -> int:
	return floori(random.call() * float(max_v - min_v + 1)) + min_v

# ======================= CUSTOM MODE =======================

func _update_custom_textures() -> void:
	var config: Dictionary = _create_base_config()
	config["mode"] = "custom"

	if not current_config.is_empty() and current_config.has("seed"):
		config["seed"] = current_config["seed"]
	else:
		config["seed"] = generate_random_seed()

	config["character"] = _selected_char_id($Punchcard/CharSection/CustomCharSelect)
	config["size"] = $Punchcard/SizeSection/CustomSizeSelect.get_item_metadata($Punchcard/SizeSection/CustomSizeSelect.selected)
	config["hazards"] = $Punchcard/HazardsSection/CustomHazardsSelect.get_item_metadata($Punchcard/HazardsSection/CustomHazardsSelect.selected)
	config["obstacles"] = $Punchcard/ObstaclesSection/CustomObstaclesSelect.get_item_metadata($Punchcard/ObstaclesSection/CustomObstaclesSelect.selected)
	config["pals"] = $Punchcard/PalsSection/CustomPalsSelect.selected + 1
	config["zone"] = $Punchcard/ZoneSection/CustomZoneSelect.get_item_metadata($Punchcard/ZoneSection/CustomZoneSelect.selected)

	current_config = config
	_update_punchcard_textures(config)


func _randomize_custom_selectors() -> void:
	var random: Callable = _create_seeded_random(generate_random_seed())

	$Punchcard/CharSection/CustomCharSelect.select(_get_random_in_range(random, 0, 3))
	$Punchcard/SizeSection/CustomSizeSelect.select(_get_random_in_range(random, 0, 4))
	$Punchcard/HazardsSection/CustomHazardsSelect.select(_get_random_in_range(random, 0, 5))
	$Punchcard/ObstaclesSection/CustomObstaclesSelect.select(_get_random_in_range(random, 0, 5))
	$Punchcard/PalsSection/CustomPalsSelect.select(_get_random_in_range(random, 0, 4))
	var zone_count: int = $Punchcard/ZoneSection/CustomZoneSelect.item_count
	$Punchcard/ZoneSection/CustomZoneSelect.select(_get_random_in_range(random, 1, zone_count - 1))

	_update_custom_textures()


func _load_custom_keychains() -> void:
	if SaveManager.has_method("get_custom_keychains"):
		custom_keychains = SaveManager.get_custom_keychains()


func _update_custom_elements_visibility(is_custom: bool) -> void:
	$Punchcard/SeedButton.visible = is_custom
	$Punchcard/KeychainButton.visible = is_custom
	$Punchcard/DiceButton.visible = is_custom


func _hide_all_selects() -> void:
	$Punchcard/CharSection/LegacyCharSelect.visible = false
	$Punchcard/CharSection/CustomCharSelect.visible = false
	$Punchcard/SizeSection/CustomSizeSelect.visible = false
	$Punchcard/HazardsSection/CustomHazardsSelect.visible = false
	$Punchcard/ObstaclesSection/CustomObstaclesSelect.visible = false
	$Punchcard/PalsSection/CustomPalsSelect.visible = false
	$Punchcard/ZoneSection/CustomZoneSelect.visible = false

# ======================= HELPERS =======================

func _create_base_config() -> Dictionary:
	return {
		"mode": "",
		"seed": null,
		"level": 1,
		"character": "chef",
		"size": 8,
		"hazards": 1,
		"obstacles": 1,
		"pals": 1,
		"zone": "desert"
	}


# Returns the character id for an OptionButton's current selection.
func _selected_char_id(select: OptionButton) -> String:
	var id = select.get_item_metadata(select.selected)
	if id is String and id != "":
		return id
	return _char_id_from_label(select.get_item_text(select.selected))


func _char_id_from_label(label: String) -> String:
	match label.to_lower():
		"chef": return "chef"
		"mosquito": return "mosquito"
		"mommy": return "mommy"
		"scout": return "scout"
		_: return "chef"


func _index_for_char(char_id: String) -> int:
	var index: int = _legacy_char_ids.find(char_id)
	return index if index >= 0 else 0

func _update_start_button_visibility() -> void:
	var hide_for_daily: bool = (punchcard_mode == "daily") and SaveManager.is_daily_attempted_today()
	var hide_for_completed: bool = false
	if punchcard_mode == "legacy":
		var run_id: String = str(_pending_legacy.get("run_id", ""))
		if run_id != "":
			var run: Dictionary = SaveManager.get_legacy_run(run_id)
			hide_for_completed = bool(run.get("completed", false))
	$Punchcard/StartButton.visible = not hide_for_daily and not hide_for_completed

# ======================= BUTTON HANDLERS =======================

func _on_close_pressed() -> void:
	if AudioManager.has_method("play_click_sfx"):
		AudioManager.play_click_sfx()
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


func _on_start_pressed() -> void:
	if AudioManager.has_method("play_click_sfx"):
		AudioManager.play_click_sfx()
	start_requested.emit(current_config)


func _on_seed_pressed() -> void:
	if AudioManager.has_method("play_click_sfx"):
		AudioManager.play_click_sfx()

	var modal = load("res://scenes/menu/SeedInputModal.tscn").instantiate()
	add_child(modal)
	modal.seed_confirmed.connect(func(new_seed: int):
		current_config["seed"] = new_seed
		_update_seed_display(new_seed)
		modal.queue_free()
	)
	modal.cancelled.connect(func():
		modal.queue_free()
	)
	# locale_manager is never set on this panel, so pass the autoload —
	# passing null here is why the seed modal stayed in English.
	modal.show_modal(current_config.get("seed", generate_random_seed()), LocaleManager)


func _on_keychain_pressed() -> void:
	if AudioManager.has_method("play_click_sfx"):
		AudioManager.play_click_sfx()

	if punchcard_mode != "custom":
		return

	var selector = load("res://scenes/menu/KeychainSelector.tscn").instantiate()
	add_child(selector)
	selector.confirmed.connect(func(selected_ids: Array):
		set_custom_keychains(selected_ids)
		selector.queue_free()
	)
	selector.cancelled.connect(func():
		selector.queue_free()
	)

	# BundleManager provides the list of all keychains.
	var bundle_manager = BundleManager.new(null, null)
	# Same as the seed modal: the autoload, not the always-null var.
	# This also fixes the cards inside the selector (name + rarity),
	# which get the same manager passed through setup().
	selector.show_selector(custom_keychains, bundle_manager, LocaleManager)

func get_custom_keychains() -> Array:
	return custom_keychains


func set_custom_keychains(keychains: Array) -> void:
	custom_keychains = keychains
	SaveManager.set_custom_keychains(keychains)
	DebugLog.info("UI", "custom keychains set: %s" % str(keychains))


func load_custom_keychains() -> Array:
	if SaveManager.has_method("get_custom_keychains"):
		custom_keychains = SaveManager.get_custom_keychains()
	return custom_keychains


func _on_dice_pressed() -> void:
	if AudioManager.has_method("play_click_sfx"):
		AudioManager.play_click_sfx()
	_randomize_custom_selectors()


func _on_legacy_char_changed(_index: int) -> void:
	if punchcard_mode == "legacy":
		current_config["character"] = _selected_char_id($Punchcard/CharSection/LegacyCharSelect)
		_update_punchcard_textures(current_config)


func _on_custom_option_changed(_index: int) -> void:
	if punchcard_mode == "custom":
		_update_custom_textures()


func _on_modal_ok() -> void:
	if AudioManager.has_method("play_click_sfx"):
		AudioManager.play_click_sfx()
	$ModalDialog.visible = false


func show_modal(message: String) -> void:
	$ModalDialog/ModalCard/ModalText.text = message
	$ModalDialog.visible = true
