# ==============================================================
# ======================== MAIN MENU ===========================
# ==============================================================
# Main menu scene. Handles navigation to game modes and menus.
#
# Mode buttons (Legacy / Daily / Custom) open the PunchcardPanel
# overlay in the corresponding mode. When the player presses Start
# in the punchcard, the game config is saved to GameManager and the
# scene changes to Game.tscn.
#
# The WelcomePanel is shown automatically on the first menu load of an
# app session (registration, or the profile ID Card). It is never shown
# again when returning from a game. The ID Card toggle button in the
# main menu can still open it manually in ID Card mode.
#
# The three mode cards (Legacy / Daily / Custom) hang from their top
# edge: on hover they sway like the keychain cards of the bundle
# support. The other buttons just scale/brighten.
#
# Options, Diary are placeholders for now.

extends Control

const PUNCHCARD_SCENE := "res://scenes/menu/PunchcardPanel.tscn"
const PASSPORT_SCENE := "res://scenes/menu/passport/Passport.tscn"
const WELCOME_SCENE := "res://scenes/menu/WelcomePanel.tscn"
const GAME_SCENE := "res://scenes/game/Game.tscn"
const CONFIG_SCENE := "res://scenes/config/Configuration.tscn"

# Hanging sway of the mode cards (Legacy / Daily / Custom).
const SWING_DEG: float = 6.0          # amplitude, around the top edge
const SWING_TIME: float = 0.5         # time from rest to one extreme
const SWING_SETTLE_TIME: float = 0.3 # time to return to rest on exit
const SWING_POLL_TIME: float = 0.1    # how often to re-check the pointer

var _punchcard: Control = null
var _passport: Control = null
var _welcome_panel: CanvasLayer = null
var _config: Control = null
var _starting: bool = false
# The welcome / ID Card is automatic only once per app run, on the first
# MainMenu load. Returning from a level reloads this scene; a static flag
# survives that reload so the ID Card does not cover the menu again.
static var _welcome_shown_this_session: bool = false
# New-level-1 run opened from the Passport but not started yet. If the
# punchcard is closed without pressing Start, the run is deleted so the
# hidden "not started" row cannot fill the 20-run limit.
var _pending_new_run_id: String = ""

# button -> looping Tween, button -> exit token, button -> settle Tween.
# The token lets an old pointer poll stop when a new exit starts.
var _swing_tweens: Dictionary = {}
var _swing_exits: Dictionary = {}
var _swing_settles: Dictionary = {}


# ======================= LIFECYCLE =======================

func _ready() -> void:
	# Play menu music when the menu loads.
	AudioManager.play_menu_music(true)

	# Instance the punchcard as a hidden child.
	_punchcard = load(PUNCHCARD_SCENE).instantiate()
	add_child(_punchcard)
	_punchcard.visible = false

	# Connect the punchcard signals.
	if _punchcard.has_signal("closed"):
		_punchcard.closed.connect(_on_punchcard_closed)
	if _punchcard.has_signal("start_requested"):
		_punchcard.start_requested.connect(_on_punchcard_start)

	# Instance the configuration screen as a hidden child.
	_config = load(CONFIG_SCENE).instantiate()
	add_child(_config)
	_config.visible = false
	if _config.has_signal("closed"):
		_config.closed.connect(_on_config_closed)

	# Instance the welcome panel as a hidden child.
	_welcome_panel = load(WELCOME_SCENE).instantiate()
	add_child(_welcome_panel)
	_welcome_panel.visible = false
	if _welcome_panel.has_signal("play_pressed"):
		_welcome_panel.play_pressed.connect(_on_welcome_play_pressed)

	# Wire every main-menu button. The mode cards also swing on hover.
	_connect_button($MenuButtons/LegacyButton, _on_legacy_pressed, true)
	_connect_button($MenuButtons/DailyButton, _on_daily_pressed, true)
	_connect_button($MenuButtons2/CustomButton, _on_custom_pressed, true)
	_connect_button($BottomRow/DiaryButton, _on_diary_pressed)
	_connect_button($BottomRow/OptionsButton, _on_options_pressed)
	_connect_button($IdCardButton, _on_id_card_pressed)

	# Translate the mode buttons (their Labels are hardcoded in the scene).
	_apply_language()

	# First menu load of the session only: never on the return from a level.
	_maybe_show_welcome_panel()

	# Classic death hands the run back here: open its punchcard directly
	# so the player can pick one of the living characters.
	var pending_run_id: String = SaveManager.consume_pending_legacy_run_launch()
	if pending_run_id != "":
		var pending_run: Dictionary = SaveManager.get_legacy_run(pending_run_id)
		if not pending_run.is_empty():
			_launch_legacy_run(pending_run)


# Shows the automatic welcome / ID Card panel. It is not a "returning from
# a game" screen: returning to the menu reloads this scene and the static
# flag keeps it from covering the menu again.
func _maybe_show_welcome_panel() -> void:
	var username: String = SaveManager.get_username()

	# No profile yet: onboarding must always be reachable. This also covers
	# deleting the profile, which reloads the scene without clearing the
	# static flag.
	if username == "":
		_welcome_panel.set_locale_manager(LocaleManager)
		_welcome_panel.init_welcome_screen()
		_welcome_panel.visible = true
		return

	# With a profile, show the ID Card at most once per app session, on
	# the first menu load only.
	if _welcome_shown_this_session:
		return
	_welcome_shown_this_session = true

	if not SaveManager.is_tutorial_completed():
		_welcome_panel.set_locale_manager(LocaleManager)
		_welcome_panel.init_welcome_screen()
		_welcome_panel.visible = true

	# The ID Card toggle button in the menu stays available at all times,
	# so the player can reopen this screen manually.


# ======================= BUTTON FEEDBACK =======================

# Connects a button to its handler and adds hover/click feedback.
# `swings` makes the button sway on hover (mode cards only).
func _connect_button(button: TextureButton, handler: Callable, swings: bool = false) -> void:
	button.pressed.connect(handler)
	button.mouse_entered.connect(func():
		AudioManager.play_hover_sfx()
		_tween_button(button, 1.05, 1.15)
		if swings:
			_start_swing(button)
	)
	button.mouse_exited.connect(func():
		_tween_button(button, 1.0, 1.0)
		if swings:
			_stop_swing(button)
	)
	button.button_down.connect(func():
		_tween_button(button, 0.95, 0.85)
	)
	button.button_up.connect(func():
		_tween_button(button, 1.05, 1.15)
	)


# Animates a button's scale and brightness.
func _tween_button(button: TextureButton, scale_value: float, brightness: float) -> void:
	var tween := create_tween()
	tween.set_parallel(true)
	tween.tween_property(button, "scale", Vector2(scale_value, scale_value), 0.12)
	button.modulate = Color(brightness, brightness, brightness, 1.0)


# ======================= HANGING MODE CARDS =======================

# Starts the hanging sway. The card rotates around its top-center
# (as if hanging from a nail); rotation does not touch the container
# layout, unlike moving position.
func _start_swing(button: TextureButton) -> void:
	var running: Tween = _swing_tweens.get(button)
	if running != null and running.is_valid():
		return

	# Re-entering while the settle animation is still returning to rest:
	# kill it so the loop and the settle do not fight over `rotation`.
	var settle: Tween = _swing_settles.get(button)
	if settle != null and settle.is_valid():
		settle.kill()
	_swing_settles.erase(button)

	button.pivot_offset = Vector2(button.size.x * 0.5, 0.0)
	var amplitude: float = deg_to_rad(SWING_DEG)

	# One loop: rest -> right -> left -> rest. Sine easing gives the
	# pendulum feel (slow at the extremes, fast in the middle).
	var tween := button.create_tween().set_loops()
	tween.tween_property(button, "rotation", amplitude, SWING_TIME)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_property(button, "rotation", -amplitude, SWING_TIME * 2.0)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	tween.tween_property(button, "rotation", 0.0, SWING_TIME)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)
	_swing_tweens[button] = tween


# Stops the sway once the pointer is really gone. Rotation can push
# the hovered edge out from under the cursor for a frame, so a plain
# mouse_exited is not enough: poll the pointer and only settle when
# it is outside both the rotated card and its rest rectangle.
func _stop_swing(button: TextureButton) -> void:
	var tween: Tween = _swing_tweens.get(button)
	if tween == null:
		return

	var token: int = int(_swing_exits.get(button, 0)) + 1
	_swing_exits[button] = token

	while true:
		await get_tree().create_timer(SWING_POLL_TIME).timeout
		if not is_instance_valid(button) or _swing_tweens.get(button) != tween:
			return
		if int(_swing_exits.get(button, 0)) != token:
			return
		if _pointer_over_card(button):
			continue
		break

	_swing_tweens.erase(button)
	if tween.is_valid():
		tween.kill()
	var settle := button.create_tween()
	settle.tween_property(button, "rotation", 0.0, SWING_SETTLE_TIME)\
		.set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_OUT)
	_swing_settles[button] = settle


# True when the cursor is over the card, counting both the rotated
# shape (strict) and its axis-aligned rest rect (forgiving). The
# second test keeps the sway alive when the rotation itself moved a
# corner out from under the pointer.
func _pointer_over_card(button: Control) -> bool:
	var mouse_pos: Vector2 = button.get_global_mouse_position()
	var local: Vector2 = button.get_global_transform().affine_inverse() * mouse_pos
	if Rect2(Vector2.ZERO, button.size).has_point(local):
		return true
	return button.get_global_rect().has_point(mouse_pos)


# ======================= PUNCHCARD =======================

# Opens the punchcard in the given mode.
# `overrides` carries the Passport difficulty/run into Legacy.
func _open_punchcard(mode: String, overrides: Dictionary = {}) -> void:
	if _punchcard == null:
		push_error("[MainMenu] Punchcard not instanced")
		return
	_punchcard.open(mode, overrides)


# Called when the punchcard emits its "closed" signal.
func _on_punchcard_closed() -> void:
	AudioManager.play_click_sfx()
	# A brand-new run that never made it into a game is discarded, so the
	# Passport does not keep invisible level-1 runs.
	if _pending_new_run_id != "":
		var run: Dictionary = SaveManager.get_legacy_run(_pending_new_run_id)
		if not run.is_empty() and not bool(run.get("started", false)):
			SaveManager.delete_legacy_run(_pending_new_run_id)
		_pending_new_run_id = ""


# Called when the punchcard emits "start_requested".
# Saves the config to GameManager and changes to Game.tscn.
func _on_punchcard_start(config: Dictionary) -> void:
	if _starting:
		return
	_starting = true

	# The run created/continued in the Passport is the source of truth.
	# Store what the punchcard is launching before the session starts.
	if config.get("mode") == "legacy":
		var run_id: String = str(config.get("run_id", SaveManager.get_active_legacy_run_id()))
		if run_id == "":
			# Fallback for a Legacy punchcard opened without the Passport.
			var difficulty: String = str(config.get("difficult", "classic"))
			var fallback_run: Dictionary = SaveManager.create_legacy_run(difficulty)
			if not fallback_run.is_empty():
				run_id = str(fallback_run.get("id", ""))
		if run_id != "":
			SaveManager.sync_legacy_run_from_config(run_id, config)
			# The session config keeps the run id so endless biomes stay
			# deterministic even on the fallback (no Passport) path.
			config["run_id"] = run_id

	# The run entered a game; closing the punchcard must not delete it.
	_pending_new_run_id = ""

	GameManager.config = config
	GameManager.set_locale_manager(LocaleManager)
	var transition = load("res://scripts/interface/transitions/SceneTransition.gd").new()
	get_tree().root.add_child(transition)
	transition.transition_to(GAME_SCENE)


# ======================= PASSPORT (LEGACY) =======================

# Legacy opens the Passport first; the punchcard comes after the player
# picks a difficulty or a saved run.
func _open_passport() -> void:
	if _passport != null:
		return
	_passport = load(PASSPORT_SCENE).instantiate()
	add_child(_passport)
	if _passport.has_signal("closed"):
		_passport.closed.connect(_on_passport_closed)
	if _passport.has_signal("start_requested"):
		_passport.start_requested.connect(_on_passport_start)
	if _passport.has_signal("run_selected"):
		_passport.run_selected.connect(_on_passport_run_selected)


func _dismiss_passport() -> void:
	if _passport != null:
		_passport.queue_free()
		_passport = null


func _on_passport_closed() -> void:
	_dismiss_passport()


# New run: the Passport already replaced/created the run for that
# difficulty, so just mirror it and open the matching punchcard.
func _on_passport_start(run: Dictionary) -> void:
	_pending_new_run_id = str(run.get("id", ""))
	_launch_legacy_run(run)


# Continue: open the punchcard for this run's level and difficulty.
func _on_passport_run_selected(run: Dictionary) -> void:
	_pending_new_run_id = ""
	_launch_legacy_run(run)


func _launch_legacy_run(run: Dictionary) -> void:
	var difficulty: String = str(run.get("difficulty", "classic"))
	var run_id: String = str(run.get("id", ""))
	SaveManager.apply_legacy_run(run)
	# Starting/continuing counts as playing it: move it to the top of
	# the Passport list.
	if run_id != "":
		SaveManager.touch_legacy_run(run_id)
	_dismiss_passport()
	_open_punchcard("legacy", {
		"run_id": run_id,
		"difficulty": difficulty,
		"level": int(run.get("level", 1)),
		"character": str(run.get("character", "")),
	})


# ======================= WELCOME PANEL =======================

# Called when the welcome panel emits its "play_pressed" signal.
func _on_welcome_play_pressed() -> void:
	AudioManager.play_click_sfx()
	_welcome_panel.visible = false


# ======================= BUTTON HANDLERS =======================

func _on_legacy_pressed() -> void:
	AudioManager.play_click_sfx()
	_open_passport()


func _on_daily_pressed() -> void:
	AudioManager.play_click_sfx()
	_open_punchcard("daily")


func _on_custom_pressed() -> void:
	AudioManager.play_click_sfx()
	_open_punchcard("custom")


func _on_diary_pressed() -> void:
	AudioManager.play_click_sfx()
	push_warning("[MainMenu] Diary: not implemented yet (Phase 3.4)")


func _on_options_pressed() -> void:
	AudioManager.play_click_sfx()
	if _config == null:
		push_error("[MainMenu] Configuration not instanced")
		return
	_config.open()


# Called when the configuration screen emits "closed".
func _on_config_closed() -> void:
	AudioManager.play_click_sfx()
	if _config != null:
		_config.visible = false
	# The language may have changed inside Configuration — re-apply it
	# to the mode buttons (the scene itself never reloads here).
	_apply_language()
	AudioManager.play_menu_music(true)


# Rewrites the mode-button Labels from the current locale.
# The scene hardcodes "Legacy Mode" / "Daily Mission" / "Custom Mission".
func _apply_language() -> void:
	$MenuButtons/LegacyButton/Label.text = LocaleManager.get_translation("menu.legacy")
	$MenuButtons/DailyButton/Label.text = LocaleManager.get_translation("menu.daily")
	$MenuButtons2/CustomButton/Label.text = LocaleManager.get_translation("menu.custom")


func _on_id_card_pressed() -> void:
	AudioManager.play_click_sfx()
	# Open the welcome panel in ID Card mode.
	if _welcome_panel != null:
		_welcome_panel.set_locale_manager(LocaleManager)
		_welcome_panel.init_welcome_screen()
		_welcome_panel.visible = true
