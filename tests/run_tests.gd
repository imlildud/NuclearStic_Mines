extends Node

# ==============================================================
# ========================= TEST SUITE =========================
# ==============================================================
# Lightweight headless tests for the deterministic, side-effect-free
# logic. No UI and no game session are created.
#
# Run:
#     godot --headless --path . res://tests/RunTests.tscn
#
# Exit code is 0 when every check passes, 1 otherwise, so it can be
# used from a script or CI.
#
# Covered here:
#   - DifficultyScaler: board size, hazard/pal formulas, display→logical,
#     circuits, fixed zones and deterministic endless levels.
#   - SeededRandom: deterministic LCG, [0,1) range, shared helpers.
#   - ScoreboardManager: grade thresholds, difficulty multiplier,
#     Legacy mode multiplier (uses the played level, not the next).
#   - KeychainConfig: limited-use table and passive ids.
#   - RankManager: normal/hardcore rank thresholds.
#   - Character rules: movement / bounds / fall damage, hazards,
#     rescue / delivery and the win condition (fake managers, no
#     live session).
#
# Not covered: anything that needs a live board controller or
# SaveManager (score totals, bundles, save round-trip). Those still
# need an in-game pass.

const ScoreFake = preload("res://tests/ScoreFake.gd")

var _passed: int = 0
var _failed: int = 0


func _ready() -> void:
	_test_difficulty_scaler()
	_test_seeded_random()
	_test_scoreboard()
	_test_keychain_config()
	_test_rank_manager()
	await _test_character_rules()

	DebugLog.section("TEST", "summary")
	if _failed == 0:
		DebugLog.info("TEST", "%d checks passed" % _passed)
		get_tree().quit(0)
	else:
		DebugLog.error("TEST", "%d passed, %d FAILED" % [_passed, _failed])
		get_tree().quit(1)


# ======================= ASSERT HELPERS =======================

func _check(label: String, actual, expected) -> void:
	if typeof(actual) == TYPE_FLOAT or typeof(expected) == TYPE_FLOAT:
		if is_equal_approx(float(actual), float(expected)):
			_passed += 1
			return
	elif actual == expected:
		_passed += 1
		return
	_failed += 1
	DebugLog.error("TEST", "FAIL %s: got %s, expected %s" % [label, str(actual), str(expected)])


# ======================= DIFFICULTY SCALER =======================

func _test_difficulty_scaler() -> void:
	# Display level → zone. Circuit 1: 1-59. Circuit 2: 60-119.
	var zones: Dictionary = {
		0: "desert", 9: "desert",
		10: "snow", 19: "snow",
		20: "scrapland", 29: "scrapland",
		30: "roots", 39: "roots",
		40: "glowyland", 49: "glowyland",
		50: "ash", 59: "ash",
		60: "desert", 69: "desert",
		70: "snow", 79: "snow",
		80: "scrapland", 89: "scrapland",
		90: "roots", 99: "roots",
		100: "glowyland", 109: "glowyland",
		110: "ash", 119: "ash",
	}
	for level in zones.keys():
		_check("zone(%d)" % level, DifficultyScaler.get_zone_by_level(level), zones[level])

	# Display → logical level at every circuit boundary.
	for pair in [
		[1, 1], [9, 9],
		[10, 5], [19, 14],
		[20, 10], [29, 19],
		[30, 15], [39, 24],
		[40, 20], [49, 29],
		[50, 25], [59, 34],
		[60, 30], [119, 89],
		[120, 90], [130, 100],
	]:
		_check("logical(%d)" % pair[0], DifficultyScaler.get_logical_level(pair[0]), pair[1])

	# Circuit 2 starts at 60; endless stays on the circuit-2 filter.
	_check("circuit(59)", DifficultyScaler.get_circuit(59), 1)
	_check("circuit(60)", DifficultyScaler.get_circuit(60), 2)
	_check("circuit(119)", DifficultyScaler.get_circuit(119), 2)
	_check("circuit(120)", DifficultyScaler.get_circuit(120), 2)

	# Screen filter: none before 60, sunset 60-149, night from 150.
	_check("filter(59)", DifficultyScaler.get_screen_filter(59), DifficultyScaler.FILTER_NONE)
	_check("filter(60)", DifficultyScaler.get_screen_filter(60), DifficultyScaler.FILTER_SUNSET)
	_check("filter(119)", DifficultyScaler.get_screen_filter(119), DifficultyScaler.FILTER_SUNSET)
	_check("filter(149)", DifficultyScaler.get_screen_filter(149), DifficultyScaler.FILTER_SUNSET)
	_check("filter(150)", DifficultyScaler.get_screen_filter(150), DifficultyScaler.FILTER_NIGHT)
	_check("filter(200)", DifficultyScaler.get_screen_filter(200), DifficultyScaler.FILTER_NIGHT)

	# Endless: one biome per level from 120, deterministic per run and
	# never repeating the previous level's biome.
	var previous_zone: String = "ash"
	for level in range(DifficultyScaler.FIRST_ENDLESS_LEVEL, DifficultyScaler.FIRST_ENDLESS_LEVEL + 40):
		var zone: String = DifficultyScaler.get_zone_by_level(level, "run_endless_test")
		_check("endless level %d is base" % level, DifficultyScaler.BASE_ZONES.has(zone), true)
		_check("endless level %d retry stable" % level,
			DifficultyScaler.get_zone_by_level(level, "run_endless_test"), zone)
		_check("endless level %d no repeat" % level, zone != previous_zone, true)
		previous_zone = zone

	# Same level is identical for the same run, and the sequence differs
	# between runs somewhere in the first stretch.
	var run_a: Array = []
	var run_b: Array = []
	for level in range(120, 140):
		run_a.append(DifficultyScaler.get_zone_by_level(level, "run_a"))
		run_b.append(DifficultyScaler.get_zone_by_level(level, "run_b"))
		_check("run_a level %d stable" % level,
			DifficultyScaler.get_zone_by_level(level, "run_a"), run_a[-1])
	_check("different runs diverge", run_a != run_b, true)

	# Board size: 8 + floor(4 * logical / 5).
	for pair in [[0, 8], [1, 8], [4, 11], [5, 12], [9, 15], [10, 16], [19, 23], [20, 24]]:
		_check("size(%d)" % pair[0], DifficultyScaler.get_board_size(pair[0]), pair[1])

	# Hazards: 7 + floor(7 * level / 5).
	for pair in [[0, 7], [1, 8], [4, 12], [5, 14], [10, 21]]:
		_check("hazards(%d)" % pair[0], DifficultyScaler.get_hazard_count(pair[0]), pair[1])

	# Pals: 1 + floor(level / 5).
	for pair in [[0, 1], [1, 1], [4, 1], [5, 2], [9, 2], [10, 3]]:
		_check("pals(%d)" % pair[0], DifficultyScaler.get_pal_count(pair[0]), pair[1])

	# Size-derived hazard count must stay monotonic.
	var last: int = -1
	for size in [8, 12, 16, 20, 24]:
		var value: int = DifficultyScaler.get_hazard_count_by_size(size)
		if value <= last:
			_failed += 1
			DebugLog.error("TEST", "FAIL hazard_by_size(%d) not monotonic: %d after %d" % [size, value, last])
		last = value


# ======================= SEEDED RANDOM =======================

func _test_seeded_random() -> void:
	var first: Callable = SeededRandom.create(12345)
	var second: Callable = SeededRandom.create(12345)
	var first_values: Array = []
	for i in range(12):
		var a: float = first.call()
		var b: float = second.call()
		first_values.append(a)
		_check("rng[%d] in range" % i, a >= 0.0 and a < 1.0, true)
		_check("rng[%d] deterministic" % i, a, b)

	# Same seed must reproduce the same sequence after a reset.
	var replay: Callable = SeededRandom.create(12345)
	for i in range(12):
		_check("rng[%d] replay" % i, replay.call(), first_values[i])

	# The raw LCG must match the web constants.
	_check("rng step", SeededRandom.step(12345), (12345 * 9301 + 49297) % 233280)
	_check("rng to_float", SeededRandom.to_float(233280), 1.0)

	# A shared Dictionary state advances in place (Daily bundles rely on it).
	var state: Dictionary = {"seed": 777}
	var third: Callable = func() -> float: return SeededRandom.next(state)
	var x: float = third.call()
	var y: float = third.call()
	_check("rng shared state changes", x != y, true)


# ======================= SCOREBOARD =======================

func _test_scoreboard() -> void:
	var fake: ScoreFake = ScoreFake.new()
	var scoreboard = ScoreboardManager.new(fake)

	# Grade thresholds. max_total <= 0 must not divide by zero.
	_check("grade 0/0", scoreboard.get_grade_file(0, 0), "f.png")
	_check("grade 49%", scoreboard.get_grade_file(49, 100), "f.png")
	_check("grade 50%", scoreboard.get_grade_file(50, 100), "e.png")
	_check("grade 60%", scoreboard.get_grade_file(60, 100), "d.png")
	_check("grade 70%", scoreboard.get_grade_file(70, 100), "c.png")
	_check("grade 80%", scoreboard.get_grade_file(80, 100), "b.png")
	_check("grade 90%", scoreboard.get_grade_file(90, 100), "a.png")
	_check("grade 100%", scoreboard.get_grade_file(100, 100), "s.png")

	# Legacy difficulty multiplier uses hazards/obstacles = played level.
	fake.hardcore = false
	fake.config = {"mode": "legacy"}
	for pair in [[1, 1.0], [5, 1.02], [10, 1.22], [12, 1.24], [20, 1.08], [30, 1.11]]:
		fake.played_level = pair[0]
		_check("legacy difficulty at %d" % pair[0],
			scoreboard.calculate_difficulty_multiplier(), pair[1])

	# The 10-obstacle tier is 0.2 in web v1.0.2 (confirmed against the
	# tag), even though 15 and 30 are lower. Kept for score parity.
	fake.config = {"mode": "custom", "hazards": 0, "obstacles": 10}
	_check("custom obstacles=10", scoreboard.calculate_difficulty_multiplier(), 1.2)
	fake.config = {"mode": "custom", "hazards": 0, "obstacles": 15}
	_check("custom obstacles=15", scoreboard.calculate_difficulty_multiplier(), 1.04)
	fake.config = {"mode": "custom", "hazards": 0, "obstacles": 30}
	_check("custom obstacles=30", scoreboard.calculate_difficulty_multiplier(), 1.06)

	# Legacy mode multiplier: 1 + level/100, capped at 2.0.
	fake.config = {"mode": "legacy"}
	for pair in [[1, 1.01], [50, 1.5], [100, 2.0], [150, 2.0]]:
		fake.played_level = pair[0]
		_check("legacy mode multiplier at %d" % pair[0],
			scoreboard.get_mode_multiplier(), pair[1])

	# Non-legacy modes have no level multiplier.
	fake.config = {"mode": "custom"}
	_check("custom mode multiplier", scoreboard.get_mode_multiplier(), 1.0)

	# Pacifist earns a quarter of the normal points.
	fake.config = {"mode": "legacy", "difficult": "pacifist"}
	_check("pacifist points scale", scoreboard.get_points_scale(), 0.25)
	fake.config = {"mode": "legacy", "difficult": "classic"}
	_check("classic points scale", scoreboard.get_points_scale(), 1.0)
	fake.config = {"mode": "legacy", "difficult": "hardcore"}
	_check("hardcore points scale", scoreboard.get_points_scale(), 1.0)

	# Continue is offered on every Legacy victory, including the zone
	# boundaries (9→10, 19→20, 59→60, 119→120). It is hidden only for
	# debug level runs and for a finished Pacifist run.
	fake.config = {"mode": "legacy", "difficult": "classic"}
	fake.debug_run = false
	fake.difficulty = "classic"
	for played in [9, 19, 59, 119]:
		fake.played_level = played
		_check("continue at boundary %d" % played,
			bool(scoreboard._build_button_config(true)["continue"]), true)
	fake.difficulty = "pacifist"
	fake.played_level = 99
	_check("continue before pacifist end",
		bool(scoreboard._build_button_config(true)["continue"]), true)
	fake.played_level = 100
	_check("no continue at pacifist end",
		bool(scoreboard._build_button_config(true)["continue"]), false)
	fake.debug_run = true
	fake.played_level = 10
	_check("no continue in debug",
		bool(scoreboard._build_button_config(true)["continue"]), false)

	# Free the temporary Node (no tree needed).
	scoreboard.free()


# ======================= KEYCHAINS =======================

func _test_keychain_config() -> void:
	_check("revelation max uses", KeychainConfig.get_max_uses("revelation"), 10)
	_check("reversion max uses", KeychainConfig.get_max_uses("reversion"), 3)
	_check("revelation has uses", KeychainConfig.has_uses("revelation"), true)
	_check("home has no uses", KeychainConfig.has_uses("home"), false)
	_check("home passive", KeychainConfig.is_passive("home"), true)
	_check("delirium passive", KeychainConfig.is_passive("delirium"), true)
	_check("unknown max uses", KeychainConfig.get_max_uses("does_not_exist"), 0)


# ======================= RANKS =======================

func _test_rank_manager() -> void:
	_check("rank 0", RankManager.get_rank_data(0)["rank"], "F-")
	_check("rank 200000", RankManager.get_rank_data(200000)["rank"], "F-")
	_check("rank 200001", RankManager.get_rank_data(200001)["rank"], "F")
	_check("rank 500001", RankManager.get_rank_data(500001)["rank"], "F+")
	_check("rank S", RankManager.get_rank_data(36500001)["rank"], "S")
	_check("rank S+", RankManager.get_rank_data(50000001)["rank"], "S+")
	_check("hardcore rank 0", RankManager.get_rank_data(0, true)["rank"], "ζ")
	_check("hardcore rank 500001", RankManager.get_rank_data(500001, true)["rank"], "ε")
	_check("hardcore rank max", RankManager.get_rank_data(2147483647, true)["rank"], "Ω")


# ======================= CHARACTER RULES =======================

# Fake GameManager: only what CharacterController/Movement/TileEffects/
# PalMission touch. No save, no UI, no DamageEffects.
class FakeGameManager:
	extends RefCounted

	var config: Dictionary = {"mode": "legacy"}
	var spike_controller = null
	var criticker = null
	var game_over_calls: int = 0
	var tutorial_pit_falls: int = 0

	func get_damage_effects(): return null
	func is_fall_damage_enabled() -> bool: return true
	func reset_destiny_target() -> void: pass
	func get_flag_manager(): return null
	func get_board() -> Array: return []
	func on_player_damage() -> void: pass
	func get_reversion_manager(): return null
	func on_tutorial_pit_fall() -> void: tutorial_pit_falls += 1
	func handle_game_over() -> void: game_over_calls += 1


func _new_board(size: int) -> Array:
	var board: Array = []
	for i in range(size):
		var row: Array = []
		for j in range(size):
			row.append(TileModel.new())
		board.append(row)
	return board


func _new_character(hp: int = 10) -> CharacterModel:
	var character := CharacterModel.new()
	character.set_hp(hp)
	character.set_pos_x(1)
	character.set_pos_y(1)
	return character


# Board + player + controller + fake manager, registered for cleanup.
func _make_scenario(spawned: Array, hp: int = 10) -> Array:
	var board := _new_board(5)
	var player := _new_character(hp)
	var fake := FakeGameManager.new()
	var ctrl := CharacterController.new(player, null, fake)
	add_child(ctrl)
	spawned.append(ctrl)
	return [board, player, ctrl, fake]


func _test_character_rules() -> void:
	var spawned: Array = []

	# ----- Movement: normal step, bounds, continuity -----
	var scenario: Array = _make_scenario(spawned)
	var board: Array = scenario[0]
	var player: CharacterModel = scenario[1]
	var ctrl: CharacterController = scenario[2]

	ctrl.move_character("Right", board)
	_check("move right x", player.get_pos_x(), 2)
	_check("move right y", player.get_pos_y(), 1)

	player.set_pos_x(4)
	ctrl.move_character("Right", board)
	_check("bounds reject move", player.get_pos_x(), 4)

	player.inventory.append("continuity")
	ctrl.move_character("Right", board)
	_check("continuity wraps", player.get_pos_x(), 0)
	player.inventory.erase("continuity")

	# ----- Movement: obstacles and height -----
	board[2][1].set_obstacletype("natural")
	player.set_pos_x(1)
	ctrl.move_character("Right", board)
	_check("natural blocks walker", player.get_pos_x(), 1)
	player.set_ability_id(4)
	ctrl.move_character("Right", board)
	_check("scout enters natural", player.get_pos_x(), 2)
	player.set_ability_id(0)
	board[2][1].set_obstacletype("")

	# ----- Movement: fall damage (2 hp + 1 extra damage_taken, web parity) -----
	board[1][1].set_tileheight(3)
	board[2][1].set_tileheight(0)
	player.set_pos_x(1)
	player.set_hp(10)
	player.set_damage_taken(0)
	ctrl.move_character("Right", board)
	_check("fall lands", player.get_pos_x(), 2)
	_check("fall damage hp", player.get_hp(), 8)
	_check("fall damage_taken parity", player.get_damage_taken(), 3)

	player.inventory.append("stealth")
	player.set_pos_x(1)
	player.set_hp(10)
	player.set_damage_taken(0)
	ctrl.move_character("Right", board)
	_check("stealth reduces fall", player.get_hp(), 9)
	_check("stealth damage_taken parity", player.get_damage_taken(), 2)
	player.inventory.erase("stealth")

	player.inventory.append("descent")
	player.init_keychain_uses("descent", 1)
	player.set_pos_x(1)
	player.set_hp(10)
	player.set_damage_taken(0)
	ctrl.move_character("Right", board)
	_check("descent lands", player.get_pos_x(), 2)
	_check("descent no damage", player.get_hp(), 10)
	_check("descent consumed", player.has_keychain("descent"), false)

	board[1][1].set_tileheight(0)
	board[2][1].set_tileheight(2)
	player.set_pos_x(1)
	ctrl.move_character("Right", board)
	_check("climb 2 blocked", player.get_pos_x(), 1)
	player.inventory.append("ascent")
	ctrl.move_character("Right", board)
	_check("ascent climbs 2", player.get_pos_x(), 2)

	# ----- Tile effects: mine / cactus / nest -----
	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	var fake: FakeGameManager = scenario[3]
	var tile: TileModel = board[1][1]

	tile.set_hazardtype("mine")
	player.set_ap(1)
	ctrl.verify_tile(board)
	_check("mine ap absorbs", player.get_ap(), 0)
	_check("mine ap survives", player.get_hp(), 10)

	player.set_ap(0)
	ctrl.verify_tile(board)
	_check("mine kills hp", player.get_hp(), 0)
	_check("mine kills alive", player.is_alive(), false)
	_check("mine triggers game over", fake.game_over_calls, 1)

	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	tile = board[1][1]
	tile.set_hazardtype("mine")
	tile.set_marked(true)
	player.set_ability_id(1)
	ctrl.verify_tile(board)
	_check("chef marked mine survives", player.get_hp(), 10)
	_check("chef marked mine no ap use", player.get_ap(), 0)

	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	tile = board[1][1]
	tile.set_hazardtype("cactus")
	player.set_ap(1)
	ctrl.verify_tile(board)
	_check("cactus ap absorbs", player.get_ap(), 0)
	_check("cactus ap keeps hp", player.get_hp(), 10)

	player.set_ap(0)
	ctrl.verify_tile(board)
	_check("cactus hurts", player.get_hp(), 9)
	_check("cactus damage_taken", player.get_damage_taken(), 1)

	player.inventory.append("protection")
	tile.set_marked(true)
	ctrl.verify_tile(board)
	_check("protection ignores marked cactus", player.get_hp(), 9)
	player.inventory.erase("protection")

	# Fresh nest: criticizes and skips the rescue on that same step.
	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	tile = board[1][1]
	tile.set_hazardtype("nest")
	tile.set_pal_type("charlie")
	tile.set_pal_alive(true)
	player.set_force(5)
	var rescues: Array = [0]
	ctrl.pal_rescued.connect(func() -> void: rescues[0] += 1)
	ctrl.verify_tile(board)
	_check("nest criticizes", player.is_criticized(), true)
	_check("nest opens", tile.get_hazardtype(), "nest_open")
	_check("nest skips rescue", player.get_rescued(), 0)
	_check("nest keeps pal alive", tile.is_pal_alive(), true)
	_check("nest no signal", rescues[0], 0)

	# Already criticized nest: hurts once, then rescues the pal.
	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	tile = board[1][1]
	tile.set_hazardtype("nest")
	tile.set_pal_type("charlie")
	tile.set_pal_alive(true)
	player.set_criticized(true)
	player.set_force(5)
	rescues = [0]
	ctrl.pal_rescued.connect(func() -> void: rescues[0] += 1)
	ctrl.verify_tile(board)
	_check("nest again hurts", player.get_hp(), 9)
	_check("nest again rescues", player.get_rescued(), 1)
	_check("nest again signal", rescues[0], 1)
	_check("nest again pal gone", tile.get_pal_type(), "none")

	# ----- Pal rescue / delivery / win -----
	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	tile = board[1][1]
	tile.set_pal_type("joni")
	tile.set_pal_alive(true)
	player.set_force(1)
	player.set_rescued(1)
	ctrl.verify_tile(board)
	_check("rescue needs force > rescued", player.get_rescued(), 1)
	_check("rescue keeps pal", tile.is_pal_alive(), true)

	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	board[1][1].set_start(true)
	player.set_rescued(3)
	player.set_force(5)
	ctrl.set_character_pals(5)
	ctrl.verify_tile(board)
	_check("delivery remaining", ctrl.get_remaining_pals(), 2)
	_check("delivery clears carried", player.get_rescued(), 0)
	_check("delivery total_rescued", player.get_total_rescued(), 3)

	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	board[1][1].set_start(true)
	player.set_ability_id(3)
	player.set_rescued(2)
	player.set_ap(0)
	player.set_force(0)
	ctrl.set_character_pals(3)
	ctrl.deliver_pal(board)
	_check("mommy delivery ap", player.get_ap(), 2)
	_check("mommy delivery hp", player.get_hp(), 10)
	_check("mommy delivery force", player.get_force(), 2)
	_check("mommy delivery remaining", ctrl.get_remaining_pals(), 1)

	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	board[1][1].set_start(true)
	ctrl.set_character_pals(2)
	player.set_rescued(2)
	_check("win on start", ctrl.win_condition(board), true)
	player.inventory.append("judgment")
	_check("win judgment 0 flags", ctrl.win_condition(board), true)
	player.set_flags(1)
	_check("win judgment needs 0 flags", ctrl.win_condition(board), false)
	board[1][1].set_start(false)
	_check("win needs start tile", ctrl.win_condition(board), false)

	# ----- Mission counters go through the controller -----
	scenario = _make_scenario(spawned)
	ctrl = scenario[2]
	ctrl.set_character_pals(4)
	_check("mission set total", ctrl.get_total_pals(), 4)
	_check("mission set remaining", ctrl.get_remaining_pals(), 4)
	ctrl.set_remaining_pals(2)
	_check("mission remaining only", ctrl.get_total_pals(), 4)
	_check("mission remaining override", ctrl.get_remaining_pals(), 2)
	ctrl.consume_pal()
	_check("mission consume pal", ctrl.get_remaining_pals(), 1)
	ctrl.restore_pals(7, 9)
	_check("mission restore remaining", ctrl.get_remaining_pals(), 7)
	_check("mission restore total", ctrl.get_total_pals(), 9)

	# Let the 0.15 s damage-flash timers fire before freeing the nodes.
	await get_tree().create_timer(0.25).timeout
	for node in spawned:
		if is_instance_valid(node):
			node.free()
