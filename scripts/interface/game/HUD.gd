# ==============================================================
# ======================= HUD MANAGER ==========================
# ==============================================================
# Manages all HUD updates (health, flags, coords, support, etc.).
#
# Attached to the HUD CanvasLayer. The HUD scene is a child of
# Game.tscn, so it is always visible during gameplay.
#
# The game is turn-based: Game.refresh_hud() calls update() after an
# action, plus a low-frequency fallback. Do not call it every frame.

extends CanvasLayer

# ======================= SIGNALS =======================

signal pause_requested
signal back_requested
signal move_requested(direction: String)
signal flag_requested(direction: String)
signal swamp_requested
signal restart_requested

# ======================= NODE REFERENCES =======================

@onready var char_group: Control = $Root/CharGroup
@onready var char_icon: TextureRect = $Root/CharGroup/CharIcon
@onready var geohaz_alert: TextureRect = $Root/CharGroup/GeohazAlert
@onready var geoobs_alert: TextureRect = $Root/CharGroup/GeoobsAlert
@onready var effects_row: HFlowContainer = $Root/EffectsRow
@onready var criticized_icon: TextureRect = $Root/CharGroup/CriticizedIcon
@onready var treasure_icon: TextureRect = $Root/CharGroup/TreasureIcon
@onready var pause_button: TextureButton = $Root/PauseButton

@onready var hearts_row: HBoxContainer = $Root/VitalsGroup/LifeStack/HeartsRow
@onready var sp_row: HBoxContainer = $Root/VitalsGroup/LifeStack/SPRow
@onready var ap_row: HBoxContainer = $Root/VitalsGroup/LifeStack/APRow
@onready var force_row: HBoxContainer = $Root/VitalsGroup/ForceRow
@onready var flags_icon: TextureRect = $Root/StatsRow/FlagsIcon
@onready var flags_text: Label = $Root/StatsRow/FlagsText
@onready var rescued_text: Label = $Root/StatsRow/RescuedText
@onready var vision_text: Label = $Root/StatsRow/VisionText

@onready var tile_icon: TextureRect = $Root/TopCenter/TileGroup/TileIcon

@onready var coords_panel: Panel = $Root/CoordsPanel
@onready var coords_text: Label = $Root/CoordsPanel/CoordsText
@onready var home_coords: HBoxContainer = $Root/CoordsPanel/HomeCoords
@onready var home_text: Label = $Root/CoordsPanel/HomeCoords/HomeText
@onready var destiny_coords: HBoxContainer = $Root/CoordsPanel/DestinyCoords
@onready var destiny_text: Label = $Root/CoordsPanel/DestinyCoords/DestinyText

@onready var keychain_slots: HBoxContainer = $Root/SupportContainer/KeychainSlots

@onready var touch_movement: Control = $Root/TouchMovement
@onready var touch_flags: Control = $Root/TouchFlags
@onready var swamp_button: TextureButton = $Root/TouchFlags/SwampButton
@onready var restart_button: TextureButton = $Root/TouchFlags/RestartButton

@onready var scoreboard = $Scoreboard
@onready var level_start_modal = $LevelStartModal
@onready var pause_modal = $PauseModal
@onready var modal_dialog = $ModalDialog

# ======================= STATE =======================

var game = null
var _last_keychain_ids: String = ""

# Status effects: one icon per active effect, rebuilt only when the
# set changes. `_effect_icons` maps effect id -> EffectIcon.
const EFFECT_ICON_SCRIPT := preload("res://scripts/interface/game/EffectIcon.gd")
const EFFECT_ICON_TEXTURE_PATH := "res://assets/hud/game/stats/effects/%s.png"
# The asset keeps its original (misspelled) file name.
const EFFECT_TEXTURE_ALIASES: Dictionary = {"drugged": "druged"}

var _effect_icons: Dictionary = {}
var _last_effect_ids: String = ""
var _floating_icons: bool = true
var _effect_icon_size: float = 34.0

# Stat icon textures, loaded once in _ready().
var _tex_health: Texture2D
var _tex_empty_health: Texture2D
var _tex_broken_health: Texture2D
var _tex_poison_health: Texture2D
var _tex_frozen_health: Texture2D
var _tex_force: Texture2D
var _tex_empty_force: Texture2D
var _tex_armor: Texture2D
var _tex_softpoints: Texture2D

# Cached action-button states (Swamp / Restart). The poll in
# _update_action_buttons() only touches a button when its state flips.
var _swamp_enabled: bool = true
var _restart_enabled: bool = true


# ======================= LIFECYCLE =======================

func _ready() -> void:
	_tex_health = _load_stat_texture("health.png")
	_tex_empty_health = _load_stat_texture("emptyhealth.png")
	_tex_broken_health = _load_stat_texture("brokenhealth.png")
	_tex_poison_health = _load_stat_texture("poisonhealth.png")
	_tex_frozen_health = _load_stat_texture("frozenhealth.png")
	_tex_force = _load_stat_texture("force.png")
	_tex_empty_force = _load_stat_texture("emptyforce.png")
	_tex_armor = _load_stat_texture("armorpoints.png")
	_tex_softpoints = _load_stat_texture("softpoints.png")

	# Wire touch controls.
	_connect_touch_button($Root/TouchMovement/W, "move", "Up")
	_connect_touch_button($Root/TouchMovement/A, "move", "Left")
	_connect_touch_button($Root/TouchMovement/S, "move", "Down")
	_connect_touch_button($Root/TouchMovement/D, "move", "Right")
	_connect_touch_button($Root/TouchFlags/Up, "flag", "Up")
	_connect_touch_button($Root/TouchFlags/Down, "flag", "Down")
	_connect_touch_button($Root/TouchFlags/Left, "flag", "Left")
	_connect_touch_button($Root/TouchFlags/Right, "flag", "Right")

	swamp_button.pressed.connect(func(): swamp_requested.emit())
	restart_button.pressed.connect(func(): restart_requested.emit())
	pause_button.pressed.connect(func(): pause_requested.emit())

	# Hide touch controls if the player disabled them.
	var touch_enabled: bool = SaveManager.get_touch_enabled()
	touch_movement.visible = touch_enabled
	touch_flags.visible = touch_enabled

	# Hide overlays initially.
	scoreboard.visible = false
	level_start_modal.visible = false
	pause_modal.visible = false
	modal_dialog.visible = false

	_floating_icons = SaveManager.get_floating_icons_enabled()
	_apply_effects_layout()
	effects_row.visible = false
	ButtonFeedback.attach_all(self)


# Effects own real timers, so their icons need a per-frame refresh
# even though the rest of the HUD is event-driven. This also advances
# the model's effect clocks (mine/Power recovery, future hazards).
func _process(delta: float) -> void:
	if game == null or GameManager.player == null:
		return
	var player = GameManager.player
	player.tick_effects(delta)
	_update_fatigue(player)
	_update_effects(player)


func _connect_touch_button(button: TextureButton, kind: String, direction: String) -> void:
	button.pressed.connect(func():
		if kind == "move":
			move_requested.emit(direction)
		else:
			flag_requested.emit(direction)
	)

# Reversion button tooltip (uses left). The enabled/disabled look
# is owned by the poll in _update_action_buttons(), not by this signal,
# so this handler only feeds the tooltip.
func _on_reversion_button_state_changed(state_class: String, tooltip: String) -> void:
	restart_button.tooltip_text = tooltip

# ======================= SETUP =======================

# Called from Game.gd after the game starts.
func set_game(game_ref) -> void:
	game = game_ref


# ======================= UPDATE =======================

# Called by Game.refresh_hud() after a state change (and by the
# low-frequency fallback). Reads from GameManager and updates nodes.
func update() -> void:
	if game == null or GameManager.player == null:
		return

	var player = GameManager.player
	var board: Array = GameManager.board

	_update_character_icon(player)
	_update_health(player)
	_update_force(player)
	_update_flags(player)
	_update_rescued(player)
	_update_vision(player)
	_update_criticized(player)
	_update_fatigue(player)
	_update_effects(player)
	_update_current_tile(board, player)
	_update_geological_alert(board, player)
	_update_coordinates(board, player)
	_update_support(player)
	_update_treasure_indicator(board, player)
	_update_action_buttons(player)


# ======================= CHARACTER ICON =======================

func _update_character_icon(player) -> void:
	var path: String = "res://assets/hud/game/charactericon/%s.png" % player.get_type()
	if ResourceLoader.exists(path):
		char_icon.texture = load(path)


# ======================= HEALTH =======================

func _update_health(player) -> void:
	var hp: int = player.get_hp()
	# Effective limit HP excludes broken hearts. The row still shows
	# the original amount: broken hearts are drawn after the usable
	# ones with brokenhealth.png so the player can see what bleeding
	# took away (a future cure can restore them).
	var max_hp: int = 0
	if player.has_method("get_limit_hp"):
		max_hp = player.get_limit_hp()
	if max_hp <= 0:
		max_hp = _get_max_hp_by_character(player.get_type())
	var broken_hp: int = 0
	if player.has_method("get_broken_hp"):
		broken_hp = player.get_broken_hp()
	elif player.has_method("get_broken_hearts"):
		broken_hp = player.get_broken_hearts()

	var poisoned: bool = player.has_method("has_effect") and player.has_effect("poisoned")
	var health_tex: Texture2D = _tex_health
	if poisoned and _tex_poison_health != null:
		health_tex = _tex_poison_health
	var broken_tex: Texture2D = _tex_broken_health
	if broken_tex == null:
		broken_tex = _tex_empty_health
	# Frozen at 100%: only filled normal heart slots use
	# frozenhealth.png. Empty slots and broken hearts stay untouched.
	var frozen_full: bool = false
	if player.has_method("is_frozen"):
		frozen_full = player.is_frozen()
	elif player.has_method("get_frozen_percent"):
		frozen_full = player.get_frozen_percent() >= 100
	var frozen_tex: Texture2D = _tex_frozen_health

	var total_slots: int = max_hp + broken_hp
	_sync_icon_row(hearts_row, total_slots, Vector2(38, 38), true)
	for i in range(total_slots):
		var texture: Texture2D
		if i >= max_hp:
			texture = broken_tex
		elif i < hp:
			if frozen_full and frozen_tex != null:
				texture = frozen_tex
			else:
				texture = health_tex
		else:
			texture = _tex_empty_health
		_set_icon_texture(hearts_row, i, texture)

	# Life is one row with three z-layers: HP at the bottom, SP over it
	# and AP on top. Partial counts reveal the inner layer, so losing
	# armor shows soft points and losing those shows the hearts.
	# A lost point simply removes its icon (no empty version).
	var ap: int = player.get_ap() if player.has_method("get_ap") else 0
	var sp: int = player.get_sp() if player.has_method("get_sp") else 0
	ap = maxi(ap, 0)
	sp = maxi(sp, 0)
	_sync_icon_row(sp_row, sp, Vector2(38, 38), true)
	for i in range(sp):
		_set_icon_texture(sp_row, i, _tex_softpoints)
	_sync_icon_row(ap_row, ap, Vector2(38, 38), true)
	for i in range(ap):
		_set_icon_texture(ap_row, i, _tex_armor)


func _get_max_hp_by_character(type: String) -> int:
	match type:
		"chef":     return 5
		"mosquito": return 3
		"mommy":    return 10
		"scout":    return 1
		"student":  return 2
		_:          return 5


# ======================= FORCE =======================

func _update_force(player) -> void:
	var total: int = maxi(player.get_force(), 0)
	# Same carried-pals count the fatigue icon uses: each carried pal
	# spends one force point, shown as an empty dumbbell.
	var used: int = clampi(player.get_rescued(), 0, total)

	_sync_icon_row(force_row, total, Vector2(46, 34), true)
	for i in range(total):
		_set_icon_texture(force_row, i, _tex_force if i < total - used else _tex_empty_force)


# ======================= ICON ROWS =======================

# Grows/shrinks a row of icons to exactly count. Outlined icons get a
# black silhouette copy behind them, slightly larger, as a margin.
func _sync_icon_row(row: HBoxContainer, count: int, icon_size: Vector2, outlined: bool = false) -> void:
	while row.get_child_count() < count:
		if outlined:
			var holder := Control.new()
			holder.custom_minimum_size = icon_size
			holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var margin := TextureRect.new()
			margin.position = Vector2(-3, -3)
			margin.size = icon_size + Vector2(6, 6)
			margin.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			margin.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			margin.modulate = Color(0, 0, 0, 0.9)
			margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
			holder.add_child(margin)
			var icon := TextureRect.new()
			icon.size = icon_size
			icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
			holder.add_child(icon)
			row.add_child(holder)
		else:
			var icon := TextureRect.new()
			icon.custom_minimum_size = icon_size
			icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
			row.add_child(icon)
	while row.get_child_count() > count:
		var extra: Node = row.get_child(row.get_child_count() - 1)
		row.remove_child(extra)
		extra.queue_free()


# Sets the texture on an outlined icon and its black margin copy.
func _set_icon_texture(row: HBoxContainer, index: int, texture: Texture2D) -> void:
	var holder: Node = row.get_child(index)
	for child in holder.get_children():
		(child as TextureRect).texture = texture


func _load_stat_texture(file_name: String) -> Texture2D:
	var path: String = "res://assets/hud/game/stats/" + file_name
	if ResourceLoader.exists(path):
		return load(path)
	return null


# ======================= FLAGS =======================

func _update_flags(player) -> void:
	# FlagModeManager owns the icon/count table. The HUD only paints it.
	var info: Dictionary = GameManager.get_flag_mode_manager().get_mode_info()
	flags_text.text = str(info.get("text", ""))
	var icon_path: String = "res://assets/hud/game/stats/" + str(info.get("icon", "remainingflags.png"))
	if ResourceLoader.exists(icon_path):
		flags_icon.texture = load(icon_path)


# ======================= RESCUED =======================

func _update_rescued(player) -> void:
	rescued_text.text = str(player.get_rescued())


# ======================= VISION =======================

func _update_vision(player) -> void:
	if player.has_method("get_vision"):
		vision_text.text = str(player.get_vision())
	else:
		vision_text.text = "0"


# ======================= CRITICIZED =======================

func _update_criticized(player) -> void:
	# Floating icons ON draws criticicker as an effect in the feet
	# row; OFF keeps the dedicated HUD icon next to the portrait.
	criticized_icon.visible = not _floating_icons and player.is_criticized()


# ======================= FATIGUE =======================

func _update_fatigue(player) -> void:
	var rescued: int = player.get_rescued()
	var force: int = player.get_force()
	if rescued >= force:
		player.add_effect("tired")
	else:
		player.remove_effect("tired")


# ======================= STATUS EFFECTS =======================

# Switch the HUD between floating and portrait effect layouts
# (called on startup and when toggling the setting live).
func set_floating_icons(enabled: bool) -> void:
	if _floating_icons == enabled:
		return
	_floating_icons = enabled
	_apply_effects_layout()
	_last_effect_ids = ""
	if GameManager.player != null:
		_update_criticized(GameManager.player)
		_update_effects(GameManager.player)


# Floating icons ON: centered at the player's feet (the camera keeps
# the player in the middle of the screen), so the row sits below the
# character instead of covering it. Criticized joins that row as an
# effect icon.
# OFF: the compact row sits at the bottom of the character portrait,
# next to the dedicated CriticizedIcon.
func _apply_effects_layout() -> void:
	if _floating_icons:
		var viewport_size: Vector2 = get_viewport().get_visible_rect().size
		if viewport_size.x <= 0.0 or viewport_size.y <= 0.0:
			viewport_size = Vector2(1280, 720)
		var row_width: float = minf(500.0, maxf(viewport_size.x - 40.0, 100.0))
		var row_height: float = 44.0
		effects_row.alignment = FlowContainer.ALIGNMENT_CENTER
		effects_row.position = Vector2(
			viewport_size.x * 0.5 - row_width * 0.5,
			viewport_size.y * 0.55
		)
		effects_row.size = Vector2(row_width, row_height)
		_effect_icon_size = 34.0
	else:
		effects_row.alignment = FlowContainer.ALIGNMENT_BEGIN
		effects_row.position = char_group.position + Vector2(36, 94)
		effects_row.size = Vector2(112, 80)
		_effect_icon_size = 28.0


func _load_effect_texture(effect_id: String) -> Texture2D:
	if effect_id == "criticized":
		var criticized_path: String = "res://assets/hud/game/stats/criticized.png"
		if ResourceLoader.exists(criticized_path):
			return load(criticized_path)
		return null
	if effect_id == "blame":
		var blame_path: String = "res://assets/hud/game/stats/blame.png"
		if ResourceLoader.exists(blame_path):
			return load(blame_path)
		return null
	if effect_id == "smoker":
		var smoker_path: String = "res://assets/hud/game/stats/smoker.png"
		if ResourceLoader.exists(smoker_path):
			return load(smoker_path)
		return null
	var file_name: String = str(EFFECT_TEXTURE_ALIASES.get(effect_id, effect_id))
	var path: String = EFFECT_ICON_TEXTURE_PATH % file_name
	if ResourceLoader.exists(path):
		return load(path)
	return null


func _update_effects(player) -> void:
	var entries: Array = []
	for effect in player.get_effects():
		entries.append(effect)
	# Criticized behaves like an effect; with floating icons ON it
	# lives in the row at the player's feet instead of the portrait.
	if _floating_icons and player.is_criticized():
		entries.append({
			"id": "criticized",
			"duration": 0.0,
			"time_left": 0.0,
			"amount": 0,
		})

	var ids: Array = []
	for effect in entries:
		ids.append(str(effect.get("id", "")))
	var key: String = ",".join(ids)

	if key != _last_effect_ids:
		_last_effect_ids = key
		for child in effects_row.get_children():
			effects_row.remove_child(child)
			child.queue_free()
		_effect_icons.clear()
		for effect in entries:
			var effect_id: String = str(effect.get("id", ""))
			var icon := EFFECT_ICON_SCRIPT.new() as EffectIcon
			icon.name = "Effect_" + effect_id
			icon.custom_minimum_size = Vector2(_effect_icon_size, _effect_icon_size)
			icon.size = Vector2(_effect_icon_size, _effect_icon_size)
			icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
			var has_timer: bool = float(effect.get("duration", 0.0)) > 0.0 \
				or effect_id == "frozen"
			icon.setup(
				effect_id,
				_load_effect_texture(effect_id),
				has_timer
			)
			effects_row.add_child(icon)
			_effect_icons[effect_id] = icon

	for effect in entries:
		var effect_id: String = str(effect.get("id", ""))
		var icon = _effect_icons.get(effect_id)
		if icon != null:
			if effect_id == "frozen":
				# Frozen builds up by %: the dark cover starts as a
				# full circle and shrinks as it freezes, ending fully
				# lit at 100%.
				var percent: int = int(effect.get("amount", 0))
				var frozen_ratio: float = float(CharacterModel.FROZEN_MAX)
				icon.set_progress(clampf(float(percent) / frozen_ratio, 0.0, 1.0))
			else:
				icon.set_time(
					float(effect.get("time_left", 0.0)),
					float(effect.get("duration", 0.0))
				)

	effects_row.visible = not entries.is_empty()


# ======================= CURRENT TILE =======================

func _update_current_tile(board: Array, player) -> void:
	var x: int = player.get_pos_x()
	var y: int = player.get_pos_y()
	if x < 0 or x >= board.size() or y < 0 or y >= board.size():
		tile_icon.visible = false
		return

	var tile = board[x][y]
	var zone: String = str(GameManager.config.get("zone", ""))
	if zone == "" and GameManager.has_method("get_zone"):
		zone = str(GameManager.get_zone())
	if zone == "":
		zone = "backyard"
	var has_delirium: bool = player.has_keychain("delirium")
	var texture_path: String = ""

	var hazard_type: String = tile.get_hazardtype()
	var obstacle_type: String = tile.get_obstacletype()
	var hazard_count: int = tile.get_hazardcount()
	var pipe: bool = tile.is_smoke()

	if not pipe:
		if hazard_type != "none":
			var hazard_sprite: String = hazard_type
			# Marked nests/eggs display their marked sprite until stepped
			# (stepping opens them to nest_open/eggs_open).
			if hazard_type == "nest" and tile.is_marked():
				hazard_sprite = "nest_jumpmarked" if tile.is_jumpflagged() else "nest_marked"
			elif hazard_type == "eggs" and tile.is_marked():
				hazard_sprite = "eggs_jumpmarked" if tile.is_jumpflagged() else "eggs_marked"
			elif hazard_type == "scrapnest" and tile.is_marked():
				hazard_sprite = "scrapnest_jumpmarked" if tile.is_jumpflagged() else "scrapnest_marked"
			texture_path = _resolve_tile_texture(zone, hazard_sprite)
		elif obstacle_type != "none":
			var obstacle_sprite: String = obstacle_type
			if obstacle_type == "spikes" or obstacle_type == "ice_spikes" or obstacle_type == "scrap_spikes":
				var spike_state: String = tile.get_spike_state()
				obstacle_sprite = obstacle_type + "_off"
				if spike_state == "prepared":
					obstacle_sprite = obstacle_type + "_prepared"
				elif spike_state == "on":
					obstacle_sprite = obstacle_type + "_on"
			elif obstacle_type == "fragile_ice":
				obstacle_sprite = "fragileice"
			elif obstacle_type == "fragile_ice_broken":
				obstacle_sprite = "fragileice_broken"
			texture_path = _resolve_tile_texture(zone, obstacle_sprite)
		elif hazard_count > 0:
			var count_name: String = "question" if has_delirium else str(hazard_count)
			texture_path = _resolve_tile_texture(zone, count_name)
		elif tile.is_start():
			texture_path = _resolve_tile_texture(zone, "start")

	if texture_path != "":
		tile_icon.texture = load(texture_path)
		tile_icon.visible = true
	else:
		tile_icon.visible = false


# Hazard and obstacle art moved to its biome folder. Look there first
# and fall back to the shared global tile folder (mine, counts, start).
func _resolve_tile_texture(zone: String, sprite_name: String) -> String:
	var biome_path: String = "res://assets/sprites/tiles/%s/%s.png" % [zone, sprite_name]
	if ResourceLoader.exists(biome_path):
		return biome_path
	var global_path: String = "res://assets/sprites/tiles/%s.png" % sprite_name
	if ResourceLoader.exists(global_path):
		return global_path
	return ""


# ======================= GEOLOGICAL ALERT =======================

func _update_geological_alert(board: Array, player) -> void:
	# Only Mosquito (ability 2) shows geological alerts.
	if player.get_ability_id() != 2:
		geohaz_alert.visible = false
		geoobs_alert.visible = false
		return

	var x: int = player.get_pos_x()
	var y: int = player.get_pos_y()
	var size: int = board.size()

	var has_damage: bool = false
	var has_kill: bool = false
	var has_live: bool = false
	var has_puddle: bool = false
	var has_spikes: bool = false
	var has_pit: bool = false

	var directions: Array = [
		[-1, 0], [1, 0], [0, -1], [0, 1],
		[-1, -1], [-1, 1], [1, -1], [1, 1]
	]

	for d in directions:
		var nx: int = x + d[0]
		var ny: int = y + d[1]
		if nx < 0 or nx >= size or ny < 0 or ny >= size:
			continue
		var tile = board[nx][ny]
		var hazard: String = tile.get_hazardtype()
		var obstacle: String = tile.get_obstacletype()

		if hazard == "mine" or hazard == "spiderMine":
			has_kill = true
		elif hazard == "armoredtus" or hazard == "cactus" or hazard == "deadbush" or hazard == "barrel" \
			or hazard == "nitrogen_barrel" or hazard == "stalagmite" or tile.get_damageratio():
			has_damage = true
		elif tile.is_hazardlive():
			has_live = true

		if obstacle == "puddle" or obstacle == "ice_puddle":
			has_puddle = true
		elif obstacle == "spikes" or obstacle == "ice_spikes" or obstacle == "scrap_spikes":
			has_spikes = true
		elif obstacle == "pit":
			has_pit = true

	# First alert (hazard).
	var alert_path: String = ""
	if has_live:
		alert_path = "res://assets/hud/game/stats/live.png"
	elif has_damage and has_kill:
		alert_path = "res://assets/hud/game/stats/mixed.png"
	elif has_kill:
		alert_path = "res://assets/hud/game/stats/kill.png"
	elif has_damage:
		alert_path = "res://assets/hud/game/stats/damage.png"

	if alert_path != "" and ResourceLoader.exists(alert_path):
		geohaz_alert.texture = load(alert_path)
		geohaz_alert.visible = true
	else:
		geohaz_alert.visible = false

	# Second alert (obstacle). The alert art is historical (obsriver.png)
	# while the obstacle itself is `puddle`.
	var alert2_path: String = ""
	if has_puddle and (has_pit or has_spikes):
		alert2_path = "res://assets/hud/game/stats/obsmixed.png"
	elif has_puddle:
		alert2_path = "res://assets/hud/game/stats/obsriver.png"
	elif has_pit or has_spikes:
		alert2_path = "res://assets/hud/game/stats/obspit.png"

	if alert2_path != "" and ResourceLoader.exists(alert2_path):
		geoobs_alert.texture = load(alert2_path)
		geoobs_alert.visible = true
	else:
		geoobs_alert.visible = false


# ======================= COORDINATES =======================

func _tile_height(board: Array, x: int, y: int) -> int:
	if x < 0 or x >= board.size() or y < 0 or y >= board.size():
		return 0
	return board[x][y].get_tileheight()


func _update_coordinates(board: Array, player) -> void:
	var x: int = player.get_pos_x()
	var y: int = player.get_pos_y()
	coords_text.text = "[%d, %d, %d]" % [x, y, _tile_height(board, x, y)]

	_update_home_coords(board, player)
	_update_destiny_coords(board, player)
	_fit_coords_panel()


func _update_home_coords(board: Array, player) -> void:
	if not player.has_keychain("home"):
		home_coords.visible = false
		return

	for i in range(board.size()):
		for j in range(board.size()):
			if board[i][j].is_start():
				home_text.text = "[%d, %d, %d]" % [i, j, _tile_height(board, i, j)]
				home_coords.visible = true
				return

	home_coords.visible = false


func _update_destiny_coords(board: Array, player) -> void:
	if not player.has_keychain("destiny"):
		destiny_coords.visible = false
		return

	var target = GameManager.get_destiny_target(board)
	if target != null and target is Dictionary and target.has("x") and target.has("y"):
		var tx: int = int(target["x"])
		var ty: int = int(target["y"])
		destiny_text.text = "[%d, %d, %d]" % [tx, ty, _tile_height(board, tx, ty)]
		destiny_coords.visible = true
	else:
		destiny_coords.visible = false


# Sizes the coords background to the visible rows only: width from the
# widest row, height from how many rows show. The panel's right edge
# and top stay where the scene put them.
func _fit_coords_panel() -> void:
	var content_width: float = coords_text.get_combined_minimum_size().x
	var row_y: float = 42.0
	if home_coords.visible:
		content_width = maxf(content_width, home_coords.get_combined_minimum_size().x)
		home_coords.offset_top = row_y
		home_coords.offset_bottom = row_y + 38.0
		row_y += 38.0
	if destiny_coords.visible:
		content_width = maxf(content_width, destiny_coords.get_combined_minimum_size().x)
		destiny_coords.offset_top = row_y
		destiny_coords.offset_bottom = row_y + 38.0
		row_y += 38.0
	coords_panel.offset_left = coords_panel.offset_right - (content_width + 24.0)
	coords_panel.offset_bottom = coords_panel.offset_top + row_y + 4.0


# ======================= SUPPORT (keychains) =======================

func _update_support(player) -> void:
	var inventory: Array = player.inventory
	var filtered: Array = []
	for keychain_id in inventory:
		if player.is_keychain_active(keychain_id):
			filtered.append(keychain_id)

	var visible_ids: Array = filtered.slice(0, 5)
	var current_ids: String = ",".join(visible_ids)

	if current_ids == _last_keychain_ids:
		return
	_last_keychain_ids = current_ids

	# Clear existing slots.
	for child in keychain_slots.get_children():
		child.queue_free()

	# Add new slots.
	for keychain_id in visible_ids:
		var slot := _create_keychain_slot(keychain_id)
		keychain_slots.add_child(slot)


# Creates a clickable keychain slot with hover swing animation.
# Creates a clickable keychain slot with hover swing animation.
func _create_keychain_slot(keychain_id: String) -> Control:
	var slot := Control.new()
	# Reducimos de 80 a 55 para que quepan 5 en el HBoxContainer de 279px
	slot.custom_minimum_size = Vector2(55, 55)
	slot.mouse_filter = Control.MOUSE_FILTER_STOP

	var tex := TextureRect.new()
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tex.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var path: String = "res://assets/hud/game/keychains/keychain_%s.png" % keychain_id
	if ResourceLoader.exists(path):
		tex.texture = load(path)

	slot.add_child(tex)
	# The keychain art is portrait (aspect 0.47-1.07) and looked tiny
	# fitted into the 55x55 slot. Render it bigger: fit each texture
	# in a 70x110 box, centered on the slot and hanging below it like
	# a pendant. The slot itself stays 55 wide, so the 5 hooks keep
	# their spacing and the bar needs no changes.
	var disp := Vector2(55, 55)
	if tex.texture != null:
		var tex_size: Vector2 = tex.texture.get_size()
		var fit := Vector2(70, 110)
		var sc: float = minf(fit.x / tex_size.x, fit.y / tex_size.y)
		disp = tex_size * sc
	tex.anchor_left = 0.5
	tex.anchor_right = 0.5
	tex.anchor_top = 0.0
	tex.anchor_bottom = 0.0
	tex.offset_left = -disp.x / 2.0
	tex.offset_right = disp.x / 2.0
	tex.offset_top = 0.0
	tex.offset_bottom = disp.y

	# Pivot at the top so it swings like a pendant.
	tex.pivot_offset = Vector2(disp.x / 2.0, 0.0)

	var swing_tween: Tween = null

	slot.mouse_entered.connect(func():
		# Don't restart the swing while it's still playing: re-hovering
		# mid-swing does nothing until the tween finishes.
		if swing_tween != null and swing_tween.is_valid() and swing_tween.is_running():
			return
		AudioManager.play_hover_sfx()
		swing_tween = _build_swing_tween(tex)
	)
	slot.mouse_exited.connect(func():
		# Don't cut a running swing short: it already ends at 0 degrees,
		# so let it finish. Only ease back to 0 when no swing is playing.
		if swing_tween != null and swing_tween.is_valid() and swing_tween.is_running():
			return
		var t := create_tween()
		t.tween_property(tex, "rotation", 0.0, 0.2).set_trans(Tween.TRANS_SINE)
	)
	slot.gui_input.connect(func(event: InputEvent):
		if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			_on_keychain_slot_clicked(keychain_id)
	)

	return slot


# Builds the swing animation: 30° -> -30° -> 20° -> -20° -> 5° -> -5° -> 0°.
# Each swing is shorter than the last (damped pendulum feel).
func _build_swing_tween(tex: TextureRect) -> Tween:
	var t := create_tween()

	var swings: Array[Dictionary] = [
		{"angle":  30.0, "time": 0.28},
		{"angle": -25.0, "time": 0.26},
		{"angle":  19.0, "time": 0.24},
		{"angle": -13.0, "time": 0.22},
		{"angle":   8.0, "time": 0.18},
		{"angle":  -4.0, "time": 0.14},
		{"angle":   0.0, "time": 0.12},
	]

	for s in swings:
		t.tween_property(
			tex,
			"rotation",
			deg_to_rad(s["angle"]),
			s["time"]
		).set_trans(Tween.TRANS_SINE).set_ease(Tween.EASE_IN_OUT)

	return t


# Called when a keychain slot is clicked: opens the info popup.
func _on_keychain_slot_clicked(keychain_id: String) -> void:
	AudioManager.play_click_sfx()
	var ui = GameManager.keychain_ui_manager
	if ui != null:
		ui.show_keychain_info(keychain_id)


# ======================= ACTION BUTTONS (Swamp / Restart) =======================
# Touch buttons for keychain powers. On mobile there is no F/R key, so
# a button that does nothing must look dead: no function, no hover and
# darker. The state is polled every frame (cheap keychain checks), so
# it follows bundle pickups, uses running out and rewinds without
# needing a signal for every case.

func _update_action_buttons(player) -> void:
	_swamp_enabled = _apply_action_button(swamp_button, _has_usable_swamp_keychain(player), _swamp_enabled)
	_restart_enabled = _apply_action_button(restart_button, _has_usable_reversion(player), _restart_enabled)


# Applies the enabled/disabled look to an action button, only touching
# it when the state actually flips.
func _apply_action_button(button: TextureButton, enabled: bool, was_enabled: bool) -> bool:
	if enabled == was_enabled:
		return was_enabled
	button.disabled = not enabled
	# MOUSE_FILTER_IGNORE kills hover too (a disabled button alone can
	# still get mouse_entered and play the hover sound).
	button.mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE
	button.modulate = Color(1, 1, 1, 1) if enabled else Color(0.5, 0.5, 0.5, 1)
	return enabled


# Swamp button: on when the player has any flag mode to cycle to.
# The mode table (FlagModeManager) already decides which keychains
# grant a mode and which ones still have charges.
func _has_usable_swamp_keychain(player) -> bool:
	var flag_mode_manager = GameManager.get_flag_mode_manager()
	return flag_mode_manager != null and flag_mode_manager.has_any_mode()


func _has_usable_reversion(player) -> bool:
	var manager = GameManager.get_reversion_manager()
	if manager != null and manager.has_method("has_uses"):
		return manager.has_uses(player)
	return player.has_keychain("reversion") and player.get_keychain_uses("reversion") > 0


# ======================= TREASURE INDICATOR =======================

func _update_treasure_indicator(board: Array, player) -> void:
	if not player.has_keychain("greed"):
		treasure_icon.visible = false
		return

	var has_treasure: bool = false
	for i in range(board.size()):
		for j in range(board.size()):
			if board[i][j].have_treasure():
				has_treasure = true
				break
		if has_treasure:
			break

	treasure_icon.visible = has_treasure


# ======================= MODALS =======================

func hide_scoreboard() -> void:
	scoreboard.visible = false


func show_level_start(title: String, seed_text: String, info: String, child_types: Array) -> void:
	level_start_modal.visible = true
	if level_start_modal.has_method("show_modal"):
		level_start_modal.show_modal(title, seed_text, info, child_types)


func hide_level_start() -> void:
	level_start_modal.visible = false


func show_pause(char_ctrl, config: Dictionary, board: Array) -> void:
	pause_modal.visible = true
	if pause_modal.has_method("show_modal"):
		pause_modal.show_modal(char_ctrl, config, board)


func hide_pause() -> void:
	pause_modal.visible = false


func show_message_modal(message: String) -> void:
	modal_dialog.visible = true
	if modal_dialog.has_method("show_message"):
		modal_dialog.show_message(message)
