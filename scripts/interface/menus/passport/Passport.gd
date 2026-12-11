# ==============================================================
# ======================== PASSPORT ============================
# ==============================================================
# Legacy entry screen. The player picks a difficulty (Pacifist /
# Classic / Hardcore), sees the keychain slots for it, and either
# starts a new run or continues one of the live runs listed on the
# right page.
#
# This scene only creates the run and emits it. MainMenu mirrors the
# run into the old save keys and opens the Punchcard, which keeps
# handling the actual game start.
#
# One live run per difficulty (max 3). Starting a new run of a
# difficulty replaces the existing one.

extends Control

# New run for a difficulty (already stored in SaveManager).
signal start_requested(run: Dictionary)
# Existing run clicked in the Continue list.
signal run_selected(run: Dictionary)
signal closed

const RUN_ROW_SCENE := "res://scenes/menu/passport/PassportRuns.tscn"

# Menu transition fades, matching the Punchcard/Configuration overlays.
const FADE_IN_TIME: float = 0.2
const FADE_OUT_TIME: float = 0.15

const DIFFICULTIES: Array = ["pacifist", "classic", "hardcore"]
# Slots hidden per difficulty. Every slot in the scene is visible by
# default, so adding/moving SlotN nodes in the editor just works.
# Hardcore keeps 3 of the 5 (1, 3 and 5).
const HIDDEN_SLOTS := {
	"pacifist": [],
	"classic": [],
	"hardcore": ["Slot2", "Slot4"],
}

# Card feedback: unselected cards are dimmed; the selected one is
# bright and slightly bigger; hovering brightens it too.
const CARD_DIM := Color(0.72, 0.72, 0.72, 1.0)
const CARD_HOVER := Color(0.92, 0.92, 0.92, 1.0)
const CARD_ACTIVE := Color(1.0, 1.0, 1.0, 1.0)
const CARD_ACTIVE_SCALE := 1.06
const CARD_HOVER_SCALE := 1.03

@onready var close_button: TextureButton = $Book/CloseButton
@onready var difficulty_label: Label = $Book/DifficultyLabel
@onready var keychains_label: Label = $Book/KeychainsLabel
@onready var equipment: TextureRect = $Book/KeychainEquipment
@onready var start_button: Button = $Book/StartButton
@onready var runs_list: VBoxContainer = $Book/RunsList
@onready var no_runs_label: Label = $Book/NoRunsLabel

var _cards: Dictionary = {}
var _card_names: Dictionary = {}
var _slots: Dictionary = {}
var _selected: String = ""
var _hovered: String = ""
var _card_tweens: Dictionary = {}
var _fade_tween: Tween = null
var _fade_id: int = 0
var _closing: bool = false


# ======================= LIFECYCLE =======================

func _ready() -> void:
	_cards = {
		"pacifist": $Book/DifficultyGrid/PacifistCard,
		"classic": $Book/DifficultyGrid/ClassicCard,
		"hardcore": $Book/DifficultyGrid/HardcoreCard,
	}
	_card_names = {
		"pacifist": $Book/DifficultyGrid/PacifistCard/NameLabel,
		"classic": $Book/DifficultyGrid/ClassicCard/NameLabel,
		"hardcore": $Book/DifficultyGrid/HardcoreCard/NameLabel,
	}

	for difficulty in DIFFICULTIES:
		var card: TextureButton = _cards[difficulty]
		card.pivot_offset = card.size * 0.5
		card.resized.connect(func(): card.pivot_offset = card.size * 0.5)
		card.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
		card.pressed.connect(_select_difficulty.bind(difficulty))
		card.mouse_entered.connect(_on_card_hover.bind(difficulty, true))
		card.mouse_exited.connect(_on_card_hover.bind(difficulty, false))

	close_button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	close_button.pressed.connect(_on_close_pressed)
	ButtonFeedback.attach(close_button)
	start_button.pressed.connect(_on_start_pressed)

	# Slots live in the scene so they can be dragged/arranged in the
	# editor. The script only shows/hides them per difficulty.
	for child in equipment.get_children():
		if child is not TextureButton:
			continue
		var slot_name := String(child.name)
		if not slot_name.begins_with("Slot"):
			continue
		var slot: TextureButton = child
		_slots[slot_name] = slot
		slot.tooltip_text = _tr("menu.passport.storageSoon", "Keychain storage (coming next)")
		slot.pressed.connect(_on_slot_pressed.bind(slot_name))

	_apply_language()
	# Continue list starts empty; only created runs appear here.
	_rebuild_runs()

	# Preselect a difficulty without a live run, so Start is always
	# usable. If all three exist, Pacifist is selected.
	_selected = _first_free_difficulty()
	_refresh_cards()
	_update_slots()
	_update_start_state()

	# Fade in like the punchcard/configuration overlays.
	modulate.a = 0.0
	_fade_tween = create_tween()
	_fade_tween.tween_property(self, "modulate:a", 1.0, FADE_IN_TIME)


# ======================= LOCALIZATION =======================

func _tr(key: String, fallback: String) -> String:
	var text: String = LocaleManager.get_translation(key)
	if text == "" or text == key:
		return fallback
	return text


func _apply_language() -> void:
	difficulty_label.text = _tr("menu.passport.chooseDifficulty", "Choose Difficulty")
	keychains_label.text = _tr("menu.passport.chooseKeychains", "Choose Keychains")
	start_button.text = _tr("menu.passport.start", "Start")
	no_runs_label.text = _tr("menu.passport.noRuns", "No active runs")
	for difficulty in DIFFICULTIES:
		var name_label: Label = _card_names[difficulty]
		name_label.text = _difficulty_name(difficulty)


func _difficulty_name(difficulty: String) -> String:
	match difficulty:
		"pacifist": return _tr("menu.passport.pacifist", "Pacifist")
		"classic":  return _tr("menu.passport.classic", "Classic")
		"hardcore": return _tr("menu.passport.hardcore", "Hardcore")
		_:          return difficulty.capitalize()


# ======================= DIFFICULTY CARDS =======================

func _first_free_difficulty() -> String:
	for difficulty in DIFFICULTIES:
		if not _has_live_run(difficulty):
			return difficulty
	return DIFFICULTIES[0]


# Mirrors the Continue rule: a level-1 record is a dead run (it is hidden
# from the list), so that difficulty counts as free for the preselection.
func _has_live_run(difficulty: String) -> bool:
	var run: Dictionary = SaveManager.get_legacy_run(difficulty)
	return not run.is_empty() and int(run.get("level", 1)) >= 2


func _select_difficulty(difficulty: String) -> void:
	if _closing:
		return
	AudioManager.play_click_sfx()
	_selected = difficulty
	_refresh_cards()
	_update_slots()
	_update_start_state()


func _on_card_hover(difficulty: String, entered: bool) -> void:
	if _closing:
		return
	if entered:
		AudioManager.play_hover_sfx()
		_hovered = difficulty
	else:
		if _hovered == difficulty:
			_hovered = ""
	_refresh_cards()


func _refresh_cards() -> void:
	for difficulty in DIFFICULTIES:
		var card: TextureButton = _cards[difficulty]
		var target_color := CARD_DIM
		var target_scale := 1.0

		if difficulty == _selected:
			target_color = CARD_ACTIVE
			target_scale = CARD_ACTIVE_SCALE
		elif difficulty == _hovered:
			target_color = CARD_HOVER
			target_scale = CARD_HOVER_SCALE

		_tween_card(card, target_color, target_scale)


func _tween_card(card: Control, color: Color, scale_value: float) -> void:
	var previous: Tween = _card_tweens.get(card)
	if previous != null and previous.is_valid():
		previous.kill()
	var tween := card.create_tween()
	tween.set_parallel(true)
	tween.tween_property(card, "modulate", color, 0.12)
	tween.tween_property(card, "scale", Vector2(scale_value, scale_value), 0.12)
	_card_tweens[card] = tween


# ======================= KEYCHAIN SLOTS =======================

# 5 slots for Pacifist/Classic, 3 for Hardcore (1, 3, 5). Clicking one
# will open the keychain storage in the next pass; for now it is a
# placeholder. Visibility only: positions are authored in the scene.
func _update_slots() -> void:
	var hidden: Array = HIDDEN_SLOTS.get(_selected, [])
	for slot_name in _slots:
		_slots[slot_name].visible = not hidden.has(slot_name)


func _on_slot_pressed(slot_name: String) -> void:
	AudioManager.play_click_sfx()
	# NEXT: open the keychain storage for `_selected` and let the player
	# equip keychains into these slots. Intentionally left inert.
	DebugLog.info("UI", "Passport keychain slot %s pressed (storage pending)" % slot_name)


# ======================= CONTINUE LIST =======================

func _rebuild_runs() -> void:
	for child in runs_list.get_children():
		child.queue_free()

	var runs: Dictionary = SaveManager.get_legacy_runs()
	var any_run: bool = false

	for difficulty in DIFFICULTIES:
		var run = runs.get(difficulty, {})
		if not (run is Dictionary) or run.is_empty():
			continue
		# A run is only resumable from level 2 on. Losing a run drops it
		# back to level 1, so that record must not stay in Continue.
		if int(run.get("level", 1)) < 2:
			continue
		var row = load(RUN_ROW_SCENE).instantiate()
		runs_list.add_child(row)
		row.setup(run)
		row.run_selected.connect(_on_run_selected)
		any_run = true

	no_runs_label.visible = not any_run


func _on_run_selected(run: Dictionary) -> void:
	if _closing:
		return
	AudioManager.play_click_sfx()
	if not await _fade_out():
		return
	run_selected.emit(run)


# ======================= START / CLOSE =======================

func _update_start_state() -> void:
	start_button.disabled = _selected == ""


func _on_start_pressed() -> void:
	if _selected == "" or _closing:
		return
	AudioManager.play_click_sfx()
	# Starting a new run of an existing difficulty replaces it. The
	# character is still chosen in the Punchcard.
	var difficulty: String = _selected
	if not await _fade_out():
		return
	var run: Dictionary = SaveManager.create_legacy_run(difficulty, "")
	SaveManager.apply_legacy_run(run)
	start_requested.emit(run)


func _on_close_pressed() -> void:
	if _closing:
		return
	AudioManager.play_click_sfx()
	if not await _fade_out():
		return
	closed.emit()


# Opacity fade-out shared by Start / Continue / Close. Returns false when
# another action already started the fade, so signals never fire twice.
func _fade_out() -> bool:
	if _closing:
		return false
	_closing = true
	_fade_id += 1
	var my_id: int = _fade_id
	if _fade_tween != null and _fade_tween.is_valid():
		_fade_tween.kill()
	_fade_tween = create_tween()
	_fade_tween.tween_property(self, "modulate:a", 0.0, FADE_OUT_TIME)
	await get_tree().create_timer(FADE_OUT_TIME).timeout
	return my_id == _fade_id
