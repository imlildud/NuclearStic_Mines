# ======================= HEAVY SMOKE CONTROLLER ======================
# ==============================================================
# Owns the Scrapland Heavy Pipe smoke hazard: real-time oxygen drain,
# blindness and the fullscreen heavy_smoke_effect overlay.
#
# RULES:
#   - Unmarked Heavy Pipes emit a 3x3 radius of `heavy_smoke` (height
#     checked, non-flammable). Marked Heavy Pipes emit normal `smoke`
#     and are harmless.
#   - Inside heavy_smoke the player is `blinded` (HUD icon + fullscreen
#     black smoke shader over the HUD) and oxygen drains over 10s;
#     at 0s the player dies through CharacterController.kill_character()
#     so Reversion auto-activation still works.
#   - Heat turns heavy_smoke into heavy_hotsmoke: it still blinds, drains
#     oxygen twice as fast (5s) and applies Burned while inside.
#   - Outside heavy_smoke oxygen refills at half the drain speed (20s
#     from 0 to full), the blinded effect clears and the overlay fades
#     back out.
#   - oxygen.mp3 loops only while oxygen is draining and stops on exit.
#
# Owned by GameManager (autoload) as a Node child so _process() ticks
# without a scene. Tests can instantiate it with a fake manager and
# call advance(delta) directly.

extends Node
class_name HeavySmokeController

# ======================= CONSTANTS =======================

const OXYGEN_DRAIN_DURATION: float = 10.0
const OXYGEN_REFILL_DURATION: float = 20.0
const DRAIN_RATE: float = 1.0
const REFILL_RATE: float = OXYGEN_DRAIN_DURATION / OXYGEN_REFILL_DURATION
const OVERLAY_FADE_DURATION: float = 0.5
const EPSILON: float = 0.0001
const OVERLAY_SHADER_PATH: String = "res://shaders/heavy_smoke_effect.gdshader"
const SMOKE_TEXTURE_PATH: String = "res://assets/sprites/tiles/scrapland/heavy_smoke.png"

# ======================= STATE =======================

var _game_manager = null
var _board: Array = []
var _active: bool = false
var _oxygen: float = OXYGEN_DRAIN_DURATION
var _inside_smoke: bool = false
var _inside_hotsmoke: bool = false
var _smoke_amount: float = 0.0
var _overlay_rect: ColorRect = null
var _overlay_material: ShaderMaterial = null
var _audio_active: bool = false


func _init(gm = null) -> void:
	_game_manager = gm


func _process(delta: float) -> void:
	if not _active:
		return
	if _is_gameplay_paused():
		return
	advance(delta)


# ======================= OVERLAY WIRING =======================

# Called by Game.gd to attach the fullscreen ColorRect living on the
# layer-20 CanvasLayer above the HUD. The shader/parameters stay owned
# by this controller so it can hide the rect at smoke_amount == 0.
func set_overlay_rect(rect: ColorRect) -> void:
	_overlay_rect = rect
	_overlay_material = null
	if rect == null:
		return
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat: Material = rect.material
	if mat == null or not (mat is ShaderMaterial):
		var shader = load(OVERLAY_SHADER_PATH)
		if shader is Shader:
			mat = ShaderMaterial.new()
			(mat as ShaderMaterial).shader = shader
			rect.material = mat
	if mat is ShaderMaterial:
		_overlay_material = mat as ShaderMaterial
		if _overlay_material.get_shader_parameter("smoke_texture") == null:
			var tex = load(SMOKE_TEXTURE_PATH)
			if tex != null:
				_overlay_material.set_shader_parameter("smoke_texture", tex)
	_apply_overlay()


func get_overlay_material() -> ShaderMaterial:
	return _overlay_material


# ======================= LIFECYCLE =======================

func setup_board(board: Array) -> void:
	_board = board
	_active = true
	_oxygen = OXYGEN_DRAIN_DURATION
	_inside_smoke = false
	_inside_hotsmoke = false
	_smoke_amount = 0.0
	_clear_effects(_current_player())
	AudioManager.stop_oxygen_loop()
	_audio_active = false
	_apply_overlay()
	_request_hud_refresh()


# Re-adopts the smoke state stored on an existing board (used after a
# Reversion snapshot is restored in place).
func restore_board(board: Array) -> void:
	_board = board
	_active = true
	var player = _current_player()
	_inside_smoke = player != null and _is_player_in_heavy_smoke(player)
	_inside_hotsmoke = player != null and _is_player_in_heavy_hotsmoke(player)
	_smoke_amount = 1.0 if _inside_smoke else 0.0
	if _inside_smoke:
		_oxygen = clampf(_oxygen, EPSILON, OXYGEN_DRAIN_DURATION)
	else:
		_oxygen = OXYGEN_DRAIN_DURATION
	_sync_effects(player)
	_sync_audio()
	_apply_overlay()
	_request_hud_refresh()


# Freezes oxygen and the overlay without discarding the board reference
# (game over / victory under the scoreboard).
func suspend() -> void:
	_active = false
	_stop_audio()


# Full cleanup when leaving the Game scene or starting a new match.
func shutdown() -> void:
	_active = false
	_board = []
	_oxygen = OXYGEN_DRAIN_DURATION
	_inside_smoke = false
	_inside_hotsmoke = false
	_smoke_amount = 0.0
	_clear_effects(_current_player())
	_stop_audio()
	_apply_overlay()
	_request_hud_refresh()


# Compatibility alias used by sessions/tests that reset managers.
func reset_session() -> void:
	shutdown()


# ======================= QUERIES =======================

func is_active() -> bool:
	return _active


func is_inside_smoke() -> bool:
	return _inside_smoke

func is_inside_hotsmoke() -> bool:
	return _inside_hotsmoke


func get_oxygen() -> float:
	return _oxygen


func get_oxygen_time_left() -> float:
	return _oxygen


func get_smoke_amount() -> float:
	return _smoke_amount


func is_overlay_visible() -> bool:
	return _overlay_rect != null and _overlay_rect.visible


func is_oxygen_loop_active() -> bool:
	return _audio_active


# ======================= SNAPSHOT (REVERSION) =======================

func get_snapshot() -> Dictionary:
	return {
		"oxygen": _oxygen,
		"inside_smoke": _inside_smoke,
		"inside_hotsmoke": _inside_hotsmoke,
		"smoke_amount": _smoke_amount,
	}


func restore_snapshot(state: Dictionary, board: Array) -> void:
	_board = board
	_active = true
	if state is Dictionary and not state.is_empty():
		_oxygen = clampf(float(state.get("oxygen", OXYGEN_DRAIN_DURATION)), 0.0, OXYGEN_DRAIN_DURATION)
		# Reversion can snapshot the lethal 0s suffocation moment: give
		# the rewound player a full breath so they can escape.
		if _oxygen <= EPSILON:
			_oxygen = OXYGEN_DRAIN_DURATION
		_smoke_amount = clampf(float(state.get("smoke_amount", 0.0)), 0.0, 1.0)
		var player = _current_player()
		_inside_smoke = bool(state.get("inside_smoke", false)) \
			and player != null and _is_player_in_heavy_smoke(player)
		_inside_hotsmoke = bool(state.get("inside_hotsmoke", false)) \
			and player != null and _is_player_in_heavy_hotsmoke(player)
		if not _inside_smoke:
			_smoke_amount = 0.0
	else:
		_oxygen = OXYGEN_DRAIN_DURATION
		_inside_smoke = false
		_inside_hotsmoke = false
		_smoke_amount = 0.0
	var p = _current_player()
	_sync_effects(p)
	_sync_audio()
	_apply_overlay()
	_request_hud_refresh()


# ======================= ADVANCE =======================

# Public so tests (and the engine tick) can advance oxygen without
# waiting on real time. Handles arbitrarily large deltas including
# refill rate and death at 0s.
func advance(delta: float) -> void:
	if not _active or delta <= 0.0:
		return
	var player = _current_player()
	if player == null or (player.has_method("is_alive") and not player.is_alive()):
		_stop_audio()
		return

	var in_smoke: bool = _is_player_in_heavy_smoke(player)
	var in_hotsmoke: bool = _is_player_in_heavy_hotsmoke(player)
	if in_smoke:
		var rate: float = DRAIN_RATE * (2.0 if in_hotsmoke else 1.0)
		_oxygen = maxf(_oxygen - delta * rate, 0.0)
	else:
		_oxygen = minf(_oxygen + delta * REFILL_RATE, OXYGEN_DRAIN_DURATION)

	_inside_smoke = in_smoke
	_inside_hotsmoke = in_hotsmoke
	var target_smoke: float = 1.0 if in_smoke else 0.0
	_smoke_amount = move_toward(_smoke_amount, target_smoke, delta / OVERLAY_FADE_DURATION)
	_sync_effects(player)
	_sync_audio()
	_apply_overlay()
	_request_hud_refresh()

	if in_smoke and _oxygen <= EPSILON:
		_oxygen = 0.0
		_stop_audio()
		_kill_player(player)
		# Reversion auto-activation saves the player: clear the lethal
		# state so the restored snapshot can re-establish it cleanly.
		if player == null or not player.has_method("is_alive") or player.is_alive():
			_oxygen = OXYGEN_DRAIN_DURATION
			_inside_smoke = false
			_inside_hotsmoke = false
			_smoke_amount = 0.0
			_clear_effects(player)
			_apply_overlay()
			_request_hud_refresh()


func _kill_player(player) -> void:
	var char_ctrl = _current_char_ctrl()
	if char_ctrl != null and char_ctrl.has_method("kill_character") \
		and char_ctrl.get("character") == player:
		char_ctrl.kill_character()
		return
	if player != null and player.has_method("set_alive"):
		player.set_alive(false)
	if _game_manager != null and _game_manager.has_method("handle_game_over"):
		_game_manager.handle_game_over()


# ======================= EFFECTS / AUDIO / OVERLAY =======================

func _sync_effects(player) -> void:
	if player == null or not player.has_method("has_effect"):
		return
	if _inside_smoke:
		if not player.has_effect("blinded") and player.has_method("apply_blinded"):
			player.apply_blinded()
		if not player.has_effect("oxygen") and player.has_method("apply_oxygen"):
			player.apply_oxygen(OXYGEN_DRAIN_DURATION)
		if _inside_hotsmoke and not player.has_effect("burned") \
			and player.has_method("apply_burned") \
			and (not player.has_method("is_alive") or player.is_alive()):
			player.apply_burned()
		if player.has_method("set_effect_time"):
			player.set_effect_time("oxygen", _oxygen)
	else:
		if player.has_effect("blinded"):
			player.remove_effect("blinded")
		if _oxygen >= OXYGEN_DRAIN_DURATION - EPSILON:
			if player.has_effect("oxygen"):
				player.remove_effect("oxygen")
		else:
			if not player.has_effect("oxygen") and player.has_method("apply_oxygen"):
				player.apply_oxygen(OXYGEN_DRAIN_DURATION)
			if player.has_method("set_effect_time"):
				player.set_effect_time("oxygen", _oxygen)


func _clear_effects(player) -> void:
	if player == null or not player.has_method("has_effect"):
		return
	for id in ["blinded", "oxygen"]:
		if player.has_effect(id):
			player.remove_effect(id)


func _sync_audio() -> void:
	if _active and _inside_smoke and _oxygen > EPSILON:
		AudioManager.update_oxygen_loop(true)
		_audio_active = AudioManager.is_oxygen_loop_active()
	else:
		_stop_audio()


func _stop_audio() -> void:
	AudioManager.stop_oxygen_loop()
	_audio_active = false


func _apply_overlay() -> void:
	if _overlay_material != null:
		_overlay_material.set_shader_parameter("smoke_amount", _smoke_amount)
	if _overlay_rect != null:
		_overlay_rect.visible = _smoke_amount > 0.001


# ======================= HELPERS =======================

func _is_player_in_heavy_smoke(player) -> bool:
	var tile = _tile_at_player(player)
	if tile == null:
		return false
	if not tile.has_method("is_heavy_smoke"):
		return false
	return tile.is_heavy_smoke() and not tile.was_smoke_cleared()


func _is_player_in_heavy_hotsmoke(player) -> bool:
	var tile = _tile_at_player(player)
	if tile == null:
		return false
	if not tile.has_method("is_heavy_hotsmoke"):
		return false
	return tile.is_heavy_hotsmoke() and not tile.was_smoke_cleared()


func _tile_at_player(player):
	if player == null:
		return null
	return _get_tile(player.get_pos_x(), player.get_pos_y())


func _get_tile(x: int, y: int):
	var board: Array = _get_board()
	if board.is_empty() or x < 0 or x >= board.size():
		return null
	if not (board[x] is Array) or y < 0 or y >= board[x].size():
		return null
	return board[x][y]


func _get_board() -> Array:
	if _game_manager != null and _game_manager.has_method("get_board"):
		var b = _game_manager.get_board()
		if b is Array and not b.is_empty():
			return b
	return _board


func _current_player():
	if _game_manager == null or not _game_manager.has_method("get_player"):
		return null
	return _game_manager.get_player()


func _current_char_ctrl():
	if _game_manager == null:
		return null
	return _game_manager.get("char_ctrl")


func _is_gameplay_paused() -> bool:
	if _game_manager == null:
		return false
	var locked = _game_manager.get("game_input_locked")
	if typeof(locked) == TYPE_BOOL and locked:
		return true
	var player = _current_player()
	if player != null and player.has_method("is_alive") and not player.is_alive():
		return true
	return false


func _request_hud_refresh() -> void:
	if _game_manager == null:
		return
	if _game_manager.has_method("request_hud_refresh"):
		_game_manager.request_hud_refresh()
	elif _game_manager.has_method("request_refresh"):
		_game_manager.request_refresh()
