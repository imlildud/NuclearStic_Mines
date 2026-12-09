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
#   - DifficultyScaler: board size, hazard/pal formulas, 6 zones.
#   - SeededRandom: deterministic LCG, [0,1) range, shared helpers.
#   - ScoreboardManager: grade thresholds, difficulty multiplier,
#     Legacy mode multiplier (uses the played level, not the next).
#   - KeychainConfig: limited-use table and passive ids.
#   - RankManager: normal/hardcore rank thresholds.
#
# Not covered: anything that needs a live player, board or SaveManager
# (score totals, bundles, save round-trip). Those still need an
# in-game pass.

const ScoreFake = preload("res://tests/ScoreFake.gd")

var _passed: int = 0
var _failed: int = 0


func _ready() -> void:
	_test_difficulty_scaler()
	_test_seeded_random()
	_test_scoreboard()
	_test_keychain_config()
	_test_rank_manager()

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
	# Zone bands: 1-9, 10-19, 20-29, 30-39, 40-49, 50+.
	var zones: Dictionary = {
		0: "desert", 9: "desert",
		10: "snow", 19: "snow",
		20: "scrapland", 29: "scrapland",
		30: "roots", 39: "roots",
		40: "glowyland", 49: "glowyland",
		50: "ash", 999: "ash",
	}
	for level in zones.keys():
		_check("zone(%d)" % level, DifficultyScaler.get_zone_by_level(level), zones[level])

	# Board size: 8 + floor(4 * level / 5).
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
