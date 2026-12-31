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
	_test_character_vitals_and_keychains()
	_test_flag_actions()
	_test_power_effect()
	_test_effects()
	_test_ru_patience()
	_test_ignorance()
	_test_favor()
	_test_skip()
	_test_pardon()
	_test_pact()
	_test_bundle_and_blessing()
	_test_bundle_ui_scenes()
	_test_damage_effects_cleanup()
	_test_vision_shape()
	_test_rank_manager()
	_test_biome_tables()
	_test_puddle_hazards()
	await _test_puddle_animation()
	await _test_desert_hazards()
	_test_poison_and_bleeding()
	await _test_frozen_and_stalagmite()
	_test_nitrogen_barrel()
	_test_snow_synergies()
	await _test_snow_obstacles()
	await _test_scrap_spikes()
	await _test_geyser()
	_test_burned()
	_test_hud_and_renderer()
	_test_character_effects()
	_test_sector_rendering()
	_test_zone_propagation()
	_test_reversion_snapshot()
	_test_blamer()
	_test_smoker()
	_test_heavy_pipe()
	_test_chimney()
	await _test_oil()
	_test_oil_barrel()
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


# Finds a seed whose first randf() lands on the requested side of the
# Safekeeping threshold, so the Pact/Safekeeping tests are deterministic.
func _safekeeping_seed(saved: bool, chance: float = 0.20) -> int:
	for s in range(1, 5000):
		seed(s)
		if (randf() <= chance) == saved:
			return s
	return 1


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

	# Day cycle per zone: 4 day, 2 afternoon, 4 night. The Desert 1-9
	# zone is 4/2/3; every later zone and every endless block is 4/2/4.
	var filter_cases: Array = [
		[1, DifficultyScaler.FILTER_NONE], [4, DifficultyScaler.FILTER_NONE],
		[5, DifficultyScaler.FILTER_SUNSET], [6, DifficultyScaler.FILTER_SUNSET],
		[7, DifficultyScaler.FILTER_NIGHT], [9, DifficultyScaler.FILTER_NIGHT],
		[10, DifficultyScaler.FILTER_NONE], [13, DifficultyScaler.FILTER_NONE],
		[14, DifficultyScaler.FILTER_SUNSET], [15, DifficultyScaler.FILTER_SUNSET],
		[16, DifficultyScaler.FILTER_NIGHT], [19, DifficultyScaler.FILTER_NIGHT],
		[60, DifficultyScaler.FILTER_NONE], [63, DifficultyScaler.FILTER_NONE],
		[64, DifficultyScaler.FILTER_SUNSET], [65, DifficultyScaler.FILTER_SUNSET],
		[66, DifficultyScaler.FILTER_NIGHT], [69, DifficultyScaler.FILTER_NIGHT],
		[120, DifficultyScaler.FILTER_NONE], [123, DifficultyScaler.FILTER_NONE],
		[124, DifficultyScaler.FILTER_SUNSET], [125, DifficultyScaler.FILTER_SUNSET],
		[126, DifficultyScaler.FILTER_NIGHT], [129, DifficultyScaler.FILTER_NIGHT],
		[130, DifficultyScaler.FILTER_NONE], [150, DifficultyScaler.FILTER_NONE],
		[154, DifficultyScaler.FILTER_SUNSET], [156, DifficultyScaler.FILTER_NIGHT],
	]
	for pair in filter_cases:
		_check("filter(%d)" % pair[0], DifficultyScaler.get_screen_filter(pair[0]), pair[1])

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

	# Hazards: 10% of the board area, rounded (size 8 -> 6, 11 -> 12,
	# 12 -> 14, 16 -> 26).
	for pair in [[0, 6], [1, 6], [4, 12], [5, 14], [10, 26]]:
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
	_check("softance max uses", KeychainConfig.get_max_uses("softance"), 1)
	_check("resistance max uses", KeychainConfig.get_max_uses("resistance"), 1)
	_check("revelation has uses", KeychainConfig.has_uses("revelation"), true)
	_check("softance has uses", KeychainConfig.has_uses("softance"), true)
	_check("resistance has uses", KeychainConfig.has_uses("resistance"), true)
	_check("resistance not passive", KeychainConfig.is_passive("resistance"), false)
	_check("softance not passive", KeychainConfig.is_passive("softance"), false)
	_check("home has no uses", KeychainConfig.has_uses("home"), false)
	_check("home passive", KeychainConfig.is_passive("home"), true)
	_check("delirium passive", KeychainConfig.is_passive("delirium"), true)
	_check("pardon passive", KeychainConfig.is_passive("pardon"), true)
	_check("trifecta passive", KeychainConfig.is_passive("trifecta"), true)
	_check("unknown max uses", KeychainConfig.get_max_uses("does_not_exist"), 0)


# ======================= VITALS / FLAG MODES =======================

func _test_character_vitals_and_keychains() -> void:
	# AP/SP caps clamp both writes and increments.
	var capped := CharacterModel.new()
	capped.set_limit_hp(5)
	capped.set_limit_ap(5)
	capped.set_limit_sp(5)
	capped.set_hp(8)
	capped.increment_hp(3)
	_check("hp cap", capped.get_hp(), 5)
	capped.set_ap(4)
	capped.increment_ap(5)
	_check("ap cap", capped.get_ap(), 5)
	capped.set_sp(4)
	capped.increment_sp(5)
	_check("sp cap", capped.get_sp(), 5)
	capped.set_limit_ap(2)
	_check("ap re-cap clamps", capped.get_ap(), 2)

	# Glassy is passive: +1 vision only while equipped.
	var glassy := CharacterModel.new()
	glassy.set_vision(2)
	_check("vision base", glassy.get_vision(), 2)
	glassy.inventory = ["glassy"]
	_check("vision glassy", glassy.get_vision(), 3)
	glassy.inventory = []
	_check("vision glassy removed", glassy.get_vision(), 2)

	# Trifecta is passive and computed live: +1 to every limit, force
	# and vision while equipped. Removing it clamps current HP back.
	var trifecta := CharacterModel.new()
	trifecta.set_limit_hp(5)
	trifecta.set_limit_ap(5)
	trifecta.set_limit_sp(5)
	trifecta.set_hp(5)
	trifecta.set_force(2)
	trifecta.set_vision(2)
	trifecta.inventory = ["trifecta"]
	_check("trifecta limit hp", trifecta.get_limit_hp(), 6)
	_check("trifecta limit ap", trifecta.get_limit_ap(), 6)
	_check("trifecta limit sp", trifecta.get_limit_sp(), 6)
	_check("trifecta force", trifecta.get_force(), 3)
	_check("trifecta base force", trifecta.get_base_force(), 2)
	_check("trifecta vision", trifecta.get_vision(), 3)
	_check("trifecta does not heal", trifecta.get_hp(), 5)
	trifecta.inventory.append("glassy")
	_check("trifecta and glassy vision", trifecta.get_vision(), 4)
	trifecta.set_hp(6)
	trifecta.inventory.erase("trifecta")
	trifecta.normalize_limits()
	_check("trifecta removed limit", trifecta.get_limit_hp(), 5)
	_check("trifecta removed clamps hp", trifecta.get_hp(), 5)
	_check("trifecta removed force", trifecta.get_force(), 2)
	_check("trifecta removed vision", trifecta.get_vision(), 3)
	trifecta.inventory = []
	_check("glassy removed after trifecta", trifecta.get_vision(), 2)

	# Mode table: availability and HUD info come from one place.
	var fake := FakeGameManager.new()
	var modes_player := _new_character()
	modes_player.inventory = ["memory", "revelation", "softance", "resistance"]
	KeychainConfig.init_keychain_uses_for_player(modes_player)
	fake.player = modes_player
	var mode_manager := FlagModeManager.new(fake)
	fake.flag_mode_manager = mode_manager

	var available: Array = mode_manager.get_available_modes()
	_check("mode normal available", available.has(FlagModeManager.MODE_NORMAL), true)
	_check("mode revelation available", available.has(FlagModeManager.MODE_REVELATION), true)
	_check("mode memory available", available.has(FlagModeManager.MODE_MEMORY), true)
	_check("mode softance available", available.has(FlagModeManager.MODE_SOFTANCE), true)
	_check("mode resistance available", available.has(FlagModeManager.MODE_RESISTANCE), true)
	_check("mode warmly absent", available.has(FlagModeManager.MODE_WARMLY), false)

	mode_manager.set_flag_mode(FlagModeManager.MODE_SOFTANCE)
	var info: Dictionary = mode_manager.get_mode_info()
	_check("softance icon", info["icon"], "remainingsoftance.png")
	_check("softance count", info["text"], "1")
	_check("softance active", info["is_active"], true)

	mode_manager.set_flag_mode(FlagModeManager.MODE_MEMORY)
	info = mode_manager.get_mode_info()
	_check("memory icon", info["icon"], "remainingmemories.png")
	_check("memory count", info["text"], "3")

	# Resistance / Softance: 1 use, removed on use, +1 stat, clamped.
	var use_fake := FakeGameManager.new()
	var use_manager := FlagModeManager.new(use_fake)
	use_fake.flag_mode_manager = use_manager
	var flag_manager := FlagManager.new(use_fake)

	var ap_player := _new_character()
	ap_player.set_limit_ap(5)
	ap_player.inventory = ["resistance"]
	KeychainConfig.init_keychain_uses_for_player(ap_player)
	ap_player.set_ap(4)
	var res_used: Dictionary = flag_manager.handle_resistance(ap_player)
	_check("resistance action", res_used.get("action", ""), "resistance")
	_check("resistance gives ap", ap_player.get_ap(), 5)
	_check("resistance consumed", ap_player.has_keychain("resistance"), false)

	ap_player.inventory.append("resistance")
	KeychainConfig.init_keychain_uses_for_player(ap_player)
	ap_player.set_ap(5)
	var res_cap: Dictionary = flag_manager.handle_resistance(ap_player)
	_check("resistance at cap silent", res_cap.get("action", ""), "")
	_check("resistance at cap keeps ap", ap_player.get_ap(), 5)
	_check("resistance at cap not consumed", ap_player.has_keychain("resistance"), true)

	var sp_player := _new_character()
	sp_player.set_limit_sp(5)
	sp_player.inventory = ["softance"]
	KeychainConfig.init_keychain_uses_for_player(sp_player)
	sp_player.set_sp(4)
	var sp_used: Dictionary = flag_manager.handle_softance(sp_player)
	_check("softance action", sp_used.get("action", ""), "softance")
	_check("softance gives sp", sp_player.get_sp(), 5)
	_check("softance consumed", sp_player.has_keychain("softance"), false)

	sp_player.inventory.append("softance")
	KeychainConfig.init_keychain_uses_for_player(sp_player)
	sp_player.set_sp(5)
	var sp_cap: Dictionary = flag_manager.handle_softance(sp_player)
	_check("softance at cap silent", sp_cap.get("action", ""), "")
	_check("softance at cap keeps sp", sp_player.get_sp(), 5)
	_check("softance at cap not consumed", sp_player.has_keychain("softance"), true)

	# Break the test-only reference cycles so headless exit stays clean.
	fake.player = null
	fake.flag_mode_manager = null
	use_fake.player = null
	use_fake.flag_mode_manager = null


# ======================= FLAG ACTIONS =======================

# The Game scene only plays the flag sound / tween when the manager
# reports what actually happened. These results are the contract.
func _test_flag_actions() -> void:
	var fake := FakeGameManager.new()
	var flag_manager := FlagManager.new(fake)
	var board := _new_board(5)
	var player := _new_character()
	player.set_pos_x(1)
	player.set_pos_y(1)
	player.set_flags(1)

	var placed: Dictionary = flag_manager.handle_normal_flag("Right", board, player, null)
	_check("flag placed action", placed.get("action", ""), "placed")
	_check("flag placed coords", Vector2i(int(placed.get("x", -1)), int(placed.get("y", -1))), Vector2i(2, 1))
	_check("flag placed texture", placed.get("texture", ""), "flagged")
	_check("flag placed state", board[2][1].is_flagged(), true)
	_check("flag placed consumes", player.get_flags(), 0)

	var removed: Dictionary = flag_manager.handle_normal_flag("Right", board, player, null)
	_check("flag removed action", removed.get("action", ""), "removed")
	_check("flag removed state", board[2][1].is_flagged(), false)
	_check("flag removed returns", player.get_flags(), 1)

	# No flags left: no action, so Game stays silent.
	player.set_flags(0)
	var empty: Dictionary = flag_manager.handle_normal_flag("Right", board, player, null)
	_check("flag without flags silent", empty.get("action", ""), "")
	_check("flag without flags state", board[2][1].is_flagged(), false)

	# Out of bounds is silent too.
	player.set_pos_x(0)
	player.set_pos_y(0)
	var outside: Dictionary = flag_manager.handle_normal_flag("Up", board, player, null)
	_check("flag out of bounds silent", outside.get("action", ""), "")

	# Criticized auto-mark still reports the placement for the tween.
	var marker := _new_character()
	marker.set_pos_x(1)
	marker.set_pos_y(1)
	marker.set_flags(1)
	marker.set_criticized(true)
	board[2][1].set_hazardtype("cactus")
	var marked: Dictionary = flag_manager.handle_normal_flag("Right", board, marker, null)
	_check("flag marked action", marked.get("action", ""), "marked")
	_check("flag marked state", board[2][1].is_marked(), true)
	_check("flag marked hides flag", board[2][1].is_flagged(), false)

	# Scout: jump flags report their own texture, and a jump is a
	# successful action (sound) without a flag tween.
	var scout_board := _new_board(5)
	var scout := _new_character()
	scout.set_ability_id(4)
	scout.set_pos_x(1)
	scout.set_pos_y(1)
	scout.set_flags(1)
	var jump_flag: Dictionary = flag_manager.handle_normal_flag("Right", scout_board, scout, null)
	_check("scout jumpflag action", jump_flag.get("action", ""), "placed")
	_check("scout jumpflag texture", jump_flag.get("texture", ""), "jumpflag")
	_check("scout jumpflag state", scout_board[2][1].is_jumpflagged(), true)
	var jumped: Dictionary = flag_manager.handle_normal_flag("Right", scout_board, scout, null)
	_check("scout jumped action", jumped.get("action", ""), "jumped")
	_check("scout jumped state", jumped.get("jumped", false), true)
	_check("scout jumped position", Vector2i(scout.get_pos_x(), scout.get_pos_y()), Vector2i(3, 1))

	# Warmly: heals 1 HP, consumes its single charge and reports an
	# action so Game can play soupdrinked.mp3. Full HP or no charge is
	# silent and keeps the charge.
	var soup_fake := FakeGameManager.new()
	var soup_modes := FlagModeManager.new(soup_fake)
	soup_fake.flag_mode_manager = soup_modes
	soup_modes.set_flag_mode(FlagModeManager.MODE_WARMLY)
	var soup_manager := FlagManager.new(soup_fake)
	var soup := _new_character(8)
	soup.inventory = ["warmly"]
	soup.init_keychain_uses("warmly", 1)
	soup_fake.player = soup

	var healed: Dictionary = soup_manager.handle_flag_direction("Up", _new_board(3), soup, null)
	_check("warmly action", healed.get("action", ""), "warmly")
	_check("warmly heals one", soup.get_hp(), 9)
	_check("warmly consumes charge", soup.get_keychain_uses("warmly"), 0)
	_check("warmly depletes to normal", soup_modes.get_flag_mode(), FlagModeManager.MODE_NORMAL)

	soup.set_hp(5)
	var no_soup: Dictionary = soup_manager.handle_warmly(soup)
	_check("warmly empty silent", no_soup.get("action", ""), "")
	_check("warmly empty no heal", soup.get_hp(), 5)

	soup.inventory.append("warmly")
	soup.init_keychain_uses("warmly", 1)
	soup.set_hp(soup.get_limit_hp())
	soup_modes.set_flag_mode(FlagModeManager.MODE_WARMLY)
	var full: Dictionary = soup_manager.handle_warmly(soup)
	_check("warmly full silent", full.get("action", ""), "")
	_check("warmly full keeps charge", soup.get_keychain_uses("warmly"), 1)
	_check("warmly full keeps hp", soup.get_hp(), soup.get_limit_hp())

	fake.player = null


# ======================= POWER =======================

# Power: 30/15/8s by use, temporary cap/force/vision, one-time SP and
# heal, spent charge, sped-up audio, lethal reuse and the rebound
# punishment + blackout at the end.
func _test_power_effect() -> void:
	var fake := FakeGameManager.new()
	var modes := FlagModeManager.new(fake)
	fake.flag_mode_manager = modes
	modes.set_flag_mode(FlagModeManager.MODE_POWER)
	var manager := FlagManager.new(fake)

	var player := _new_character(8)
	player.inventory = ["power"]
	player.init_keychain_uses("power", 3)
	player.set_force(3)
	player.set_vision(1)
	player.set_sp(0)
	player.set_ap(0)
	fake.player = player

	var effect := PowerEffect.new(fake)
	fake.power_effect = effect
	add_child(effect)

	var started: Dictionary = manager.handle_power(player)
	_check("power action", started.get("action", ""), "power")
	_check("power consumes charge", player.get_keychain_uses("power"), 2)
	_check("power heals", player.get_hp(), 10)
	_check("power raises cap", player.get_limit_hp(), 12)
	_check("power force", player.get_force(), 5)
	_check("power vision", player.get_vision(), 4)
	_check("power sp", player.get_sp(), 1)
	_check("power keeps ap", player.get_ap(), 0)
	_check("power duration first", effect.get_remaining_time(), 30.0)
	_check("power audio", AudioManager.is_adrenaline_active(), true)

	# Second use while active: lethal, silent, buffs and audio cleared.
	var ctrl := CharacterController.new(player, null, fake)
	add_child(ctrl)
	fake.char_ctrl = ctrl
	var overdose: Dictionary = manager.handle_power(player)
	_check("power overdose silent", overdose.get("action", ""), "")
	_check("power overdose kills", player.is_alive(), false)
	_check("power overdose game over", fake.game_over_calls, 1)
	_check("power overdose restores audio", AudioManager.is_adrenaline_active(), false)
	_check("power overdose cap", player.get_limit_hp(), 10)
	_check("power overdose force", player.get_force(), 3)
	_check("power overdose vision", player.get_vision(), 1)

	# Second syringe (15s) and the teardown when the timer expires.
	var fake2 := FakeGameManager.new()
	var modes2 := FlagModeManager.new(fake2)
	fake2.flag_mode_manager = modes2
	modes2.set_flag_mode(FlagModeManager.MODE_POWER)
	var manager2 := FlagManager.new(fake2)
	var player2 := _new_character(8)
	player2.inventory = ["power"]
	player2.init_keychain_uses("power", 2)
	player2.set_force(3)
	player2.set_vision(1)
	player2.set_sp(2)
	fake2.player = player2
	var fake_fx := FakeDamageEffects.new()
	fake2.damage_effects = fake_fx
	var ctrl2 := CharacterController.new(player2, null, fake2)
	add_child(ctrl2)
	fake2.char_ctrl = ctrl2
	var effect2 := PowerEffect.new(fake2)
	fake2.power_effect = effect2
	add_child(effect2)
	manager2.handle_power(player2)
	_check("power duration second", effect2.get_remaining_time(), 15.0)
	_check("power second sp", player2.get_sp(), 3)

	effect2.advance(15.0)
	_check("power ends", effect2.is_active(), false)
	_check("power recovery", effect2.is_recovering(), true)
	_check("power ends cap", player2.get_limit_hp(), 10)
	_check("power ends force", player2.get_force(), 3)
	_check("power ends vision", player2.get_vision(), 1)
	_check("power ends audio", AudioManager.is_adrenaline_active(), false)
	# Rebound: HP >2 loses 2 HP with the hurt feedback, the +1 SP granted
	# by the syringe is removed too, AP is untouched and the blackout
	# visual plays.
	_check("power crash visual", fake_fx.power_crashes, 1)
	_check("power crash no mine flash", fake_fx.mine_flashes, 0)
	_check("power crash hurt feedback", fake_fx.damage_plays, 1)
	_check("power crash damage taken", player2.get_damage_taken(), 2)
	_check("power crash keeps ap", player2.get_ap(), 0)
	_check("power crash removes granted sp", player2.get_sp(), 2)
	_check("power crash hp above 2", player2.get_hp(), 8)
	_check("power crash survives", player2.is_alive(), true)
	_check("power crash no game over", fake2.game_over_calls, 0)

	# Reuse during recovery is lethal too; once recovery ends the last
	# syringe can be used again (8s).
	manager2.handle_power(player2)
	_check("power recovery overdose", player2.is_alive(), false)

	var player3 := _new_character(8)
	player3.inventory = ["power"]
	player3.init_keychain_uses("power", 1)
	fake2.player = player3
	var effect3 := PowerEffect.new(fake2)
	fake2.power_effect = effect3
	add_child(effect3)
	effect3.advance(30.0)
	manager2.handle_power(player3)
	_check("power duration third", effect3.get_remaining_time(), 8.0)
	_check("power third consumes", player3.get_keychain_uses("power"), 0)
	_check("power third depletes", modes2.get_flag_mode(), FlagModeManager.MODE_NORMAL)

	# Rebound thresholds: exactly 2 HP loses 1 (to 1) and 1 SP; at 1 HP
	# nothing happens, not even the hurt feedback or the SP removal.
	var player4 := _new_character(2)
	player4.set_limit_hp(2)
	player4.set_sp(1)
	fake2.player = player4
	var hurts_before: int = fake_fx.damage_plays
	effect3._apply_punishment(player4)
	_check("punish 2 hp loses 1", player4.get_hp(), 1)
	_check("punish removes 1 sp", player4.get_sp(), 0)
	_check("punish 2 hp hurt feedback", fake_fx.damage_plays, hurts_before + 1)
	_check("punish 2 hp damage taken", player4.get_damage_taken(), 1)
	effect3._apply_punishment(player4)
	_check("punish 1 hp stays", player4.get_hp(), 1)
	_check("punish 1 hp no feedback", fake_fx.damage_plays, hurts_before + 1)

	effect3.cancel(true)
	effect.free()
	effect2.free()
	effect3.free()
	ctrl.free()
	ctrl2.free()


# ======================= STATUS EFFECTS =======================

# CharacterModel effect array: unique ids, refresh instead of stacking,
# untimed effects kept by ticks, timed ones removed when they expire.
# Also wires Power/Ignorance/recovery into the array.
func _test_effects() -> void:
	var p := CharacterModel.new()
	_check("effects empty", p.get_effects().size(), 0)
	_check("effect missing", p.has_effect("poisoned"), false)

	p.add_effect("poisoned", 5.0)
	_check("effect added", p.has_effect("poisoned"), true)
	_check("effect duration stored", p.get_effect_time("poisoned"), 5.0)
	_check("effect default amount", int(p.get_effect("poisoned").get("amount", -1)), 0)

	p.add_effect("poisoned", 8.0)
	_check("effect no duplicate", p.get_effects().size(), 1)
	_check("effect refresh timer", p.get_effect_time("poisoned"), 8.0)

	p.add_effect("frozen", 0.0, 25)
	_check("effect amount set", int(p.get_effect("frozen").get("amount", 0)), 25)
	p.add_effect("frozen", 0.0, 50)
	_check("effect amount refresh", int(p.get_effect("frozen").get("amount", 0)), 50)
	_check("untimed effect stays duration 0", float(p.get_effect("frozen").get("duration", -1.0)), 0.0)

	p.add_effect("tired")
	_check("untimed tired added", p.has_effect("tired"), true)
	p.set_effect_time("poisoned", 3.0)
	_check("effect timer setter", p.get_effect_time("poisoned"), 3.0)
	_check("effect tick partial", p.tick_effects(1.0), false)
	_check("effect tick decrements", p.get_effect_time("poisoned"), 2.0)
	_check("effect tick expires", p.tick_effects(5.0), true)
	_check("effect tick removes timed", p.has_effect("poisoned"), false)
	_check("effect tick keeps untimed", p.has_effect("tired"), true)
	_check("effect remove", p.remove_effect("frozen"), true)
	_check("effect remove missing", p.remove_effect("frozen"), false)

	var supplied: Array = [{"id": "burned", "duration": 3.0, "time_left": 3.0, "amount": 0}]
	p.set_effects(supplied)
	_check("effects setter", p.has_effect("burned"), true)
	_check("effects setter copies", p.get_effects() == supplied, true)
	p.clear_effects()
	_check("effects clear", p.get_effects().is_empty(), true)
	_check("effects setter original untouched", supplied.size(), 1)

	# EffectIcon draws a timed wedge without touching the model.
	var icon = load("res://scripts/interface/game/EffectIcon.gd").new()
	icon.setup("power", null, true)
	icon.set_time(15.0, 30.0)
	_check("effect icon id", icon.effect_id, "power")
	_check("effect icon half progress", icon._remaining, 0.5)
	icon.set_time(0.0, 0.0)
	_check("effect icon untimed disables timer", icon._has_timer, false)
	icon.free()

	# Burned is turn-based: real time never advances or expires it,
	# and frozen buildup >= 1% cancels it immediately.
	_check("burned apply default", p.apply_burned(), true)
	_check("burned starts with 3 turns", p.get_effect_time("burned"), 3.0)
	_check("burned starts with amount 3", int(p.get_effect("burned").get("amount", 0)), 3)
	_check("burned real-time tick keeps effect", p.tick_effects(10.0), false)
	_check("burned real-time tick keeps 3 turns", p.get_effect_time("burned"), 3.0)
	p.advance_turn_effects()
	_check("burned turn 1 leaves 2", p.get_effect_time("burned"), 2.0)
	_check("burned turn 1 amount 2", int(p.get_effect("burned").get("amount", 0)), 2)
	p.advance_turn_effects()
	_check("burned turn 2 leaves 1", p.get_effect_time("burned"), 1.0)
	_check("burned turn 2 amount 1", int(p.get_effect("burned").get("amount", 0)), 1)
	p.advance_turn_effects()
	_check("burned removed after 3 turns", p.has_effect("burned"), false)
	p.apply_burned()
	p.add_frozen(1)
	_check("burned canceled by frozen buildup", p.has_effect("burned"), false)
	_check("burned canceled keeps frozen 1", p.get_frozen_percent(), 1)
	p.set_frozen_percent(0)
	p.add_frozen(5)
	_check("burned refused while frozen", p.apply_burned(), false)
	p.set_frozen_percent(0)
	p.apply_burned()
	p.set_frozen_percent(1)
	_check("burned canceled by set frozen", p.has_effect("burned"), false)
	p.set_frozen_percent(0)
	_check("burned can reapply after thaw", p.apply_burned(), true)
	p.clear_effects()

	# Power: effect is added while buffed and replaced by recovery.
	var fake := FakeGameManager.new()
	var modes := FlagModeManager.new(fake)
	fake.flag_mode_manager = modes
	modes.set_flag_mode(FlagModeManager.MODE_POWER)
	var manager := FlagManager.new(fake)
	var player := _new_character(8)
	player.inventory = ["power"]
	player.init_keychain_uses("power", 3)
	player.set_force(3)
	player.set_vision(1)
	fake.player = player
	var ctrl := CharacterController.new(player, null, fake)
	add_child(ctrl)
	fake.char_ctrl = ctrl
	var effect := PowerEffect.new(fake)
	fake.power_effect = effect
	add_child(effect)

	manager.handle_power(player)
	_check("power adds effect", player.has_effect("power"), true)
	_check("power effect starts 30s", player.get_effect_time("power"), 30.0)
	effect.advance(10.0)
	_check("power effect timer syncs", player.get_effect_time("power"), 20.0)
	effect.advance(20.0)
	_check("power effect removed at end", player.has_effect("power"), false)
	_check("power end adds recovery", player.has_effect("recovery"), true)
	_check("power recovery effect 30s", player.get_effect_time("recovery"), 30.0)
	_check("power recovery blocks use", effect.can_use(player), false)
	effect.advance(5.0)
	_check("power recovery timer syncs", player.get_effect_time("recovery"), 25.0)
	effect.clear_recovery()
	_check("power clear recovery counter", effect.get_recovery_time(), 0.0)
	_check("power clear recovery effect", player.has_effect("recovery"), false)
	_check("power clear recovery allows use", effect.can_use(player), true)

	# Mine explosion with AP/SP starts the same recovery state; using
	# Power during it is a lethal overdose.
	var mined := _new_character(8)
	mined.inventory = ["power"]
	mined.init_keychain_uses("power", 3)
	mined.set_force(3)
	mined.set_vision(1)
	mined.set_ap(1)
	fake.player = mined
	var ctrl_mined := CharacterController.new(mined, null, fake)
	add_child(ctrl_mined)
	fake.char_ctrl = ctrl_mined
	ctrl_mined.trigger_mine_effect()
	_check("mine ap stripped", mined.get_ap(), 0)
	_check("mine ap adds recovery", mined.has_effect("recovery"), true)
	_check("mine ap recovery duration", mined.get_effect_time("recovery"), 30.0)
	var over: Dictionary = manager.handle_power(mined)
	_check("mine recovery power overdose silent", over.get("action", ""), "")
	_check("mine recovery power overdose kills", mined.is_alive(), false)
	_check("mine recovery power overdose game over", fake.game_over_calls, 1)
	_check("mine recovery overdose cancels effect", mined.has_effect("recovery"), false)

	# Ignorance clears the recovery state (Power counter + effect).
	var ign_player := _new_character(1)
	ign_player.set_limit_hp(10)
	ign_player.set_force(2)
	ign_player.inventory = ["ignorance"]
	ign_player.init_keychain_uses("ignorance", 1)
	ign_player.add_effect("recovery", 30.0)
	fake.player = ign_player
	effect._player = ign_player
	effect._recovery_left = 30.0
	var ignorance := IgnoranceEffect.new(fake)
	fake.ignorance_effect = ignorance
	add_child(ignorance)
	var ign_used: Dictionary = manager.handle_ignorance(ign_player)
	_check("ignorance clears recovery action", ign_used.get("action", ""), "ignorance")
	_check("ignorance clears recovery effect", ign_player.has_effect("recovery"), false)
	_check("ignorance clears power recovery timer", effect.get_recovery_time(), 0.0)
	_check("ignorance allows power after recovery", effect.can_use(ign_player), true)
	_check("ignorance adds sedated", ign_player.has_effect("sedated"), true)
	_check("ignorance sedated duration", ign_player.get_effect_time("sedated"), 40.0)
	ignorance.advance(40.0)
	_check("ignorance removes sedated", ign_player.has_effect("sedated"), false)

	# Recovery alone (no heal, no active blackout) is still enough for
	# Ignorance to be spent and clear it.
	var recovery_only := _new_character(6)
	recovery_only.set_limit_hp(10)
	recovery_only.set_force(2)
	recovery_only.inventory = ["ignorance"]
	recovery_only.init_keychain_uses("ignorance", 1)
	recovery_only.add_effect("recovery", 30.0)
	fake.player = recovery_only
	var cleared: Dictionary = manager.handle_ignorance(recovery_only)
	_check("ignorance recovery-only action", cleared.get("action", ""), "ignorance")
	_check("ignorance recovery-only clears", recovery_only.has_effect("recovery"), false)
	_check("ignorance recovery-only keeps hp", recovery_only.get_hp(), 6)
	_check("ignorance recovery-only consumes", recovery_only.get_keychain_uses("ignorance"), 0)

	# HUD scene: the status-effect row exists, and the old tired overlay
	# was replaced by the shared effects row.
	var hud_scene = load("res://scenes/game/HUD.tscn")
	_check("hud scene loads", hud_scene != null, true)
	if hud_scene != null:
		var hud = hud_scene.instantiate()
		add_child(hud)
		_check("hud has effects row", hud.has_node("Root/EffectsRow"), true)
		_check("hud tired row removed", hud.has_node("Root/CharGroup/TiredIcon"), false)
		hud.free()

	ignorance.cancel(false)
	ignorance.free()
	ctrl_mined.free()
	ctrl.free()
	effect.free()
	fake.player = null
	fake.char_ctrl = null
	fake.power_effect = null
	fake.ignorance_effect = null


# ======================= RU / PATIENCE =======================

# Ru applies `patience` when rescued: 5-10s when she is the only
# carried pal, 3-5s when the player already carries others. On expiry
# she drops from rescued (-1) and reappears alive on the player's
# current tile; delivering at start cancels the timer.
func _test_ru_patience() -> void:
	var fake := FakeGameManager.new()
	var board := _new_board(5)
	fake.board = board

	var player := _new_character(5)
	player.set_force(4)
	fake.player = player
	var ctrl := CharacterController.new(player, null, fake)
	add_child(ctrl)
	fake.char_ctrl = ctrl
	var patience := PatienceEffect.new(fake)
	fake.patience_effect = patience
	add_child(patience)

	board[2][2].set_pal_type("ru")
	board[2][2].set_pal_alive(true)
	player.set_pos_x(2)
	player.set_pos_y(2)
	ctrl.verify_tile(board)
	_check("ru rescued", player.get_rescued(), 1)
	_check("ru tile cleared", board[2][2].get_pal_type(), "none")
	_check("ru patience active", patience.is_active(), true)
	_check("ru patience effect added", player.has_effect("patience"), true)
	var solo_time: float = patience.get_remaining_time()
	_check("ru solo min 5s", solo_time >= 5.0, true)
	_check("ru solo max 10s", solo_time <= 10.0, true)
	_check("ru effect time matches", player.get_effect_time("patience"), solo_time)

	# Expire while standing on another tile: Ru returns there, rescued -1.
	player.set_pos_x(1)
	player.set_pos_y(3)
	patience.advance(solo_time * 0.5)
	_check("ru patience ticking", patience.get_remaining_time() < solo_time, true)
	patience.advance(solo_time)
	_check("ru patience expired inactive", patience.is_active(), false)
	_check("ru patience effect removed", player.has_effect("patience"), false)
	_check("ru rescued decremented", player.get_rescued(), 0)
	_check("ru returned on current tile", board[1][3].get_pal_type(), "ru")
	_check("ru returned alive", board[1][3].is_pal_alive(), true)
	_check("ru did not return to old tile", board[2][2].get_pal_type(), "none")

	# Carrying another pal shortens the timer to 3-5s; delivery cancels.
	var player2 := _new_character(5)
	player2.set_force(4)
	player2.set_rescued(2)
	board[3][3].set_pal_type("ru")
	board[3][3].set_pal_alive(true)
	player2.set_pos_x(3)
	player2.set_pos_y(3)
	fake.player = player2
	var ctrl2 := CharacterController.new(player2, null, fake)
	add_child(ctrl2)
	fake.char_ctrl = ctrl2
	ctrl2.verify_tile(board)
	_check("ru with others rescued", player2.get_rescued(), 3)
	var group_time: float = patience.get_remaining_time()
	_check("ru with others active", patience.is_active(), true)
	_check("ru with others min 3s", group_time >= 3.0, true)
	_check("ru with others max 5s", group_time <= 5.0, true)

	ctrl2.set_character_pals(5)
	board[0][0].set_start(true)
	player2.set_pos_x(0)
	player2.set_pos_y(0)
	ctrl2.verify_tile(board)
	_check("ru delivered rescued", player2.get_rescued(), 0)
	_check("ru delivered cancels timer", patience.is_active(), false)
	_check("ru delivered removes effect", player2.has_effect("patience"), false)
	_check("ru delivered not dropped on start", board[0][0].get_pal_type(), "none")

	patience.cancel(false)
	patience.free()
	ctrl.free()
	ctrl2.free()
	fake.player = null
	fake.char_ctrl = null
	fake.patience_effect = null


# ======================= IGNORANCE =======================

# Ignorance: heals up to floor(60% of limit_hp) in one use, never
# above; at/above the target it is silent and keeps the charge. The
# punishment is -1 force for 40s (only with force >= 1), restored on
# expiry without stacking.
func _test_ignorance() -> void:
	var fake := FakeGameManager.new()
	var modes := FlagModeManager.new(fake)
	fake.flag_mode_manager = modes
	modes.set_flag_mode(FlagModeManager.MODE_IGNORANCE)
	var manager := FlagManager.new(fake)

	var player := _new_character(2)
	player.set_limit_hp(10)
	player.set_force(2)
	player.inventory = ["ignorance"]
	player.init_keychain_uses("ignorance", 3)
	fake.player = player
	var effect := IgnoranceEffect.new(fake)
	fake.ignorance_effect = effect
	add_child(effect)

	var used: Dictionary = manager.handle_flag_direction("Up", _new_board(3), player, null)
	_check("ignorance action", used.get("action", ""), "ignorance")
	_check("ignorance heals to 60%", player.get_hp(), 6)
	_check("ignorance consumes charge", player.get_keychain_uses("ignorance"), 2)
	_check("ignorance force penalty", player.get_force(), 1)
	_check("ignorance penalty active", effect.is_active(), true)
	_check("ignorance duration", effect.get_remaining_time(), 40.0)

	# Already at 60%: silent, no charge spent, no extra penalty.
	var at_target: Dictionary = manager.handle_ignorance(player)
	_check("ignorance at 60% silent", at_target.get("action", ""), "")
	_check("ignorance at 60% keeps charge", player.get_keychain_uses("ignorance"), 2)
	_check("ignorance at 60% keeps force", player.get_force(), 1)

	# Damaged again while debuffed: heals and refreshes the timer
	# without stacking a second -1.
	player.set_hp(1)
	effect.advance(10.0)
	var reused: Dictionary = manager.handle_ignorance(player)
	_check("ignorance reuse action", reused.get("action", ""), "ignorance")
	_check("ignorance reuse heals", player.get_hp(), 6)
	_check("ignorance reuse consumes", player.get_keychain_uses("ignorance"), 1)
	_check("ignorance no stack", player.get_force(), 1)
	_check("ignorance timer refreshed", effect.get_remaining_time(), 40.0)

	effect.advance(39.5)
	_check("ignorance still debuffed", player.get_force(), 1)
	effect.advance(0.5)
	_check("ignorance penalty expires", effect.is_active(), false)
	_check("ignorance force restored", player.get_force(), 2)

	# Rounding: 60% floors (7 -> 4), never above the cap.
	var player2 := _new_character(1)
	player2.set_limit_hp(7)
	player2.set_force(1)
	player2.inventory = ["ignorance"]
	player2.init_keychain_uses("ignorance", 1)
	fake.player = player2
	var effect2 := IgnoranceEffect.new(fake)
	fake.ignorance_effect = effect2
	add_child(effect2)
	var used2: Dictionary = manager.handle_ignorance(player2)
	_check("ignorance floors 60%", player2.get_hp(), 4)
	_check("ignorance floors action", used2.get("action", ""), "ignorance")
	_check("ignorance force 1 to 0", player2.get_force(), 0)
	effect2.advance(40.0)
	_check("ignorance force restored to 1", player2.get_force(), 1)

	# At 0 force there is no penalty and nothing is restored later.
	var player3 := _new_character(1)
	player3.set_limit_hp(5)
	player3.set_force(0)
	player3.inventory = ["ignorance"]
	player3.init_keychain_uses("ignorance", 2)
	fake.player = player3
	var effect3 := IgnoranceEffect.new(fake)
	fake.ignorance_effect = effect3
	add_child(effect3)
	var used3: Dictionary = manager.handle_ignorance(player3)
	_check("ignorance 0 force action", used3.get("action", ""), "ignorance")
	_check("ignorance 0 force heals to 3", player3.get_hp(), 3)
	_check("ignorance 0 force stays 0", player3.get_force(), 0)
	_check("ignorance 0 force no debuff", effect3.is_active(), false)
	effect3.advance(50.0)
	_check("ignorance 0 force no later restore", player3.get_force(), 0)

	# reset_session (leaving to menu / new run) drops the timer
	# without touching the discarded character.
	var player4 := _new_character(1)
	player4.set_limit_hp(10)
	player4.set_force(2)
	player4.inventory = ["ignorance"]
	player4.init_keychain_uses("ignorance", 1)
	fake.player = player4
	var effect4 := IgnoranceEffect.new(fake)
	fake.ignorance_effect = effect4
	add_child(effect4)
	manager.handle_ignorance(player4)
	_check("ignorance debuff before reset", player4.get_force(), 1)
	effect4.reset_session()
	_check("ignorance reset clears active", effect4.is_active(), false)
	_check("ignorance reset keeps stats", player4.get_force(), 1)
	effect4.advance(50.0)
	_check("ignorance reset no restore", player4.get_force(), 1)

	# Blackout active at 60% HP: no heal needed, but the use is spent
	# to skip the mine/Power crash delay.
	var fx5 := FakeDamageEffects.new()
	fx5.blackout_active = true
	fake.damage_effects = fx5
	var player5 := _new_character(6)
	player5.set_limit_hp(10)
	player5.set_force(2)
	player5.inventory = ["ignorance"]
	player5.init_keychain_uses("ignorance", 1)
	fake.player = player5
	var effect5 := IgnoranceEffect.new(fake)
	fake.ignorance_effect = effect5
	add_child(effect5)
	var used5: Dictionary = manager.handle_ignorance(player5)
	_check("ignorance blackout action", used5.get("action", ""), "ignorance")
	_check("ignorance blackout keeps hp", player5.get_hp(), 6)
	_check("ignorance blackout consumes", player5.get_keychain_uses("ignorance"), 0)
	_check("ignorance blackout skipped", fx5.blackout_skips, 1)
	_check("ignorance blackout cleared", fx5.blackout_active, false)
	_check("ignorance blackout force penalty", player5.get_force(), 1)

	# Blackout + below 60%: heals and skips the blackout in one use.
	var fx6 := FakeDamageEffects.new()
	fx6.blackout_active = true
	fake.damage_effects = fx6
	var player6 := _new_character(1)
	player6.set_limit_hp(10)
	player6.set_force(0)
	player6.inventory = ["ignorance"]
	player6.init_keychain_uses("ignorance", 2)
	fake.player = player6
	var effect6 := IgnoranceEffect.new(fake)
	fake.ignorance_effect = effect6
	add_child(effect6)
	var used6: Dictionary = manager.handle_ignorance(player6)
	_check("ignorance heal blackout action", used6.get("action", ""), "ignorance")
	_check("ignorance heal blackout hp", player6.get_hp(), 6)
	_check("ignorance heal blackout consumes", player6.get_keychain_uses("ignorance"), 1)
	_check("ignorance heal blackout skipped", fx6.blackout_skips, 1)
	_check("ignorance heal blackout cleared", fx6.blackout_active, false)
	_check("ignorance heal blackout no force", player6.get_force(), 0)

	# Broken hearts: 60% still comes from the ORIGINAL max HP, but the
	# heal is capped by the effective limit (broken hearts cannot heal).
	# 5 HP with 2 broken (effective 3): 60% of 5 = 3, so 2 -> 3.
	var player7 := _new_character(2)
	player7.set_limit_hp(5)
	player7.set_broken_hp(2)
	player7.set_hp(2)
	player7.set_force(1)
	player7.inventory = ["ignorance"]
	player7.init_keychain_uses("ignorance", 1)
	fake.player = player7
	var effect7 := IgnoranceEffect.new(fake)
	fake.ignorance_effect = effect7
	add_child(effect7)
	var used7: Dictionary = manager.handle_ignorance(player7)
	_check("ignorance broken action", used7.get("action", ""), "ignorance")
	_check("ignorance broken heals to original 60%", player7.get_hp(), 3)
	_check("ignorance broken keeps limithp", player7.limithp, 5)
	_check("ignorance broken keeps broken hearts", player7.get_broken_hp(), 2)

	# 10 HP with 2 broken (effective 8): 60% of 10 = 6 (not 60% of 8=4).
	var player8 := _new_character(4)
	player8.set_limit_hp(10)
	player8.set_broken_hp(2)
	player8.set_hp(4)
	player8.set_force(1)
	player8.inventory = ["ignorance"]
	player8.init_keychain_uses("ignorance", 1)
	fake.player = player8
	var effect8 := IgnoranceEffect.new(fake)
	fake.ignorance_effect = effect8
	add_child(effect8)
	manager.handle_ignorance(player8)
	_check("ignorance broken target uses original max", player8.get_hp(), 6)
	_check("ignorance broken cannot exceed effective cap", player8.get_hp() <= player8.get_limit_hp(), true)
	_check("ignorance broken still has 2 broken", player8.get_broken_hp(), 2)

	# Healing capped when 60% of original is above the effective limit.
	var player9 := _new_character(1)
	player9.set_limit_hp(5)
	player9.set_broken_hp(3)
	player9.set_hp(1)
	player9.set_force(1)
	player9.inventory = ["ignorance"]
	player9.init_keychain_uses("ignorance", 1)
	fake.player = player9
	var effect9 := IgnoranceEffect.new(fake)
	fake.ignorance_effect = effect9
	add_child(effect9)
	manager.handle_ignorance(player9)
	_check("ignorance broken caps at effective limit", player9.get_hp(), 2)
	_check("ignorance broken cap keeps max original", player9.get_limit_hp(), 2)

	effect.cancel(false)
	effect.queue_free()
	effect2.queue_free()
	effect3.queue_free()
	effect4.queue_free()
	effect5.queue_free()
	effect6.queue_free()
	effect7.queue_free()
	effect8.queue_free()
	effect9.queue_free()
	fake.player = null
	fake.damage_effects = null


# ======================= FAVOR =======================

# Favor: instantly delivers the alive unrescued pal nearest to the
# shelter (Manhattan distance), skips hidden Joni and dead pals,
# counts the delivery like a normal one, reshuffles hazards and only
# consumes a charge when a target exists.
func _test_favor() -> void:
	var fake := FakeGameManager.new()
	var modes := FlagModeManager.new(fake)
	fake.flag_mode_manager = modes
	modes.set_flag_mode(FlagModeManager.MODE_FAVOR)
	var manager := FlagManager.new(fake)
	var hazard := FakeHazardManager.new()
	fake.hazard_manager = hazard

	var board := _new_board(5)
	board[0][0].set_start(true)
	var player := _new_character(5)
	player.set_pos_x(4)
	player.set_pos_y(4)
	player.set_force(1)
	player.inventory = ["favor"]
	player.init_keychain_uses("favor", 6)
	fake.player = player
	fake.board = board
	var ctrl := CharacterController.new(player, null, fake)
	add_child(ctrl)
	fake.char_ctrl = ctrl
	ctrl.set_character_pals(3)

	# Hidden Joni is immune and dead pals are not valid targets.
	board[0][1].set_pal_type("joni")
	board[0][1].set_pal_alive(true)
	board[1][0].set_pal_type("charlie")
	board[1][0].set_pal_alive(false)
	board[2][0].set_pal_type("ru")
	board[2][0].set_pal_alive(true)
	board[3][0].set_pal_type("charlie")
	board[3][0].set_pal_alive(true)

	var used: Dictionary = manager.handle_flag_direction("Up", board, player, null)
	_check("favor action", used.get("action", ""), "favor")
	_check("favor nearest to shelter", Vector2i(int(used.get("x", -1)), int(used.get("y", -1))), Vector2i(2, 0))
	_check("favor removes pal", board[2][0].get_pal_type(), "none")
	_check("favor pal no longer alive", board[2][0].is_pal_alive(), false)
	_check("favor spares joni", board[0][1].get_pal_type(), "joni")
	_check("favor joni still alive", board[0][1].is_pal_alive(), true)
	_check("favor skips dead pal", board[1][0].get_pal_type(), "charlie")
	_check("favor keeps farther pal", board[3][0].get_pal_type(), "charlie")
	_check("favor counts rescued", player.get_total_rescued(), 1)
	_check("favor decrements remaining", ctrl.get_remaining_pals(), 2)
	_check("favor keeps total", ctrl.get_total_pals(), 3)
	_check("favor consumes charge", player.get_keychain_uses("favor"), 5)
	_check("favor reshuffles hazards", hazard.regenerate_calls, 1)
	_check("favor resets destiny", fake.destiny_resets, 1)
	_check("favor not on start no victory", fake.victory_calls, 0)

	# Second use delivers the remaining normal pal.
	var used2: Dictionary = manager.handle_favor(player)
	_check("favor second action", used2.get("action", ""), "favor")
	_check("favor second target", Vector2i(int(used2.get("x", -1)), int(used2.get("y", -1))), Vector2i(3, 0))
	_check("favor second remaining", ctrl.get_remaining_pals(), 1)
	_check("favor second rescued", player.get_total_rescued(), 2)
	_check("favor second consumes", player.get_keychain_uses("favor"), 4)

	# Only hidden Joni left: silent and no charge spent, no reshuffle.
	var reshuffles_before: int = hazard.regenerate_calls
	var none: Dictionary = manager.handle_favor(player)
	_check("favor joni only silent", none.get("action", ""), "")
	_check("favor joni only keeps charge", player.get_keychain_uses("favor"), 4)
	_check("favor joni only no reshuffle", hazard.regenerate_calls, reshuffles_before)

	# Mommy's delivery reward + last pal delivered at the shelter wins;
	# spending the last charge depletes the mode back to normal.
	var mom := _new_character(5)
	mom.set_ability_id(3)
	mom.set_force(2)
	mom.set_pos_x(0)
	mom.set_pos_y(0)
	mom.inventory = ["favor"]
	mom.init_keychain_uses("favor", 1)
	var mom_board := _new_board(3)
	mom_board[0][0].set_start(true)
	mom_board[2][2].set_pal_type("charlie")
	mom_board[2][2].set_pal_alive(true)
	fake.player = mom
	fake.board = mom_board
	var ctrl2 := CharacterController.new(mom, null, fake)
	add_child(ctrl2)
	fake.char_ctrl = ctrl2
	ctrl2.set_character_pals(1)
	fake.victory_calls = 0
	var mom_hazards_before: int = hazard.regenerate_calls
	modes.set_flag_mode(FlagModeManager.MODE_FAVOR)
	var used3: Dictionary = manager.handle_favor(mom)
	_check("favor mommy action", used3.get("action", ""), "favor")
	_check("favor mommy heals", mom.get_hp(), 6)
	_check("favor mommy force", mom.get_force(), 3)
	_check("favor mommy rescued", mom.get_total_rescued(), 1)
	_check("favor mommy remaining", ctrl2.get_remaining_pals(), 0)
	_check("favor mommy reshuffle", hazard.regenerate_calls, mom_hazards_before + 1)
	_check("favor mommy victory", fake.victory_calls, 1)
	_check("favor depletes to normal", modes.get_flag_mode(), FlagModeManager.MODE_NORMAL)
	_check("favor depleted removes keychain", mom.has_keychain("favor"), false)

	# Missing/empty keychain is silent.
	var empty: Dictionary = manager.handle_favor(mom)
	_check("favor empty silent", empty.get("action", ""), "")

	fake.player = null
	fake.board = []
	fake.char_ctrl = null


# ======================= SKIP =======================

# Skip ends the level through the normal victory path without touching
# the mission counters: already-rescued pals and marked flags stay,
# while every pal still on the board is left behind. The only charge is
# spent before the victory so the Legacy save cannot restore it.
func _test_skip() -> void:
	var fake := FakeGameManager.new()
	var modes := FlagModeManager.new(fake)
	fake.flag_mode_manager = modes
	modes.set_flag_mode(FlagModeManager.MODE_SKIP)
	var manager := FlagManager.new(fake)

	var board := _new_board(5)
	board[0][0].set_start(true)
	board[2][2].set_pal_type("charlie")
	board[2][2].set_pal_alive(true)
	board[3][1].set_marked(true)
	var player := _new_character(4)
	player.set_pos_x(4)
	player.set_pos_y(4)
	player.inventory = ["skip"]
	player.init_keychain_uses("skip", 1)
	player.increment_total_rescued(2)
	player.set_flags(3)
	fake.player = player
	fake.board = board
	var ctrl := CharacterController.new(player, null, fake)
	add_child(ctrl)
	fake.char_ctrl = ctrl
	ctrl.set_character_pals(4)

	var ui_before: int = fake.flag_ui_updates
	var used: Dictionary = manager.handle_flag_direction("Up", board, player, null)
	_check("skip action", used.get("action", ""), "skip")
	_check("skip handles victory", fake.handle_victory_calls, 1)
	_check("skip bypasses win check", fake.victory_calls, 0)
	_check("skip consumes before victory", fake.skip_uses_at_victory, 0)
	_check("skip spends its only use", player.get_keychain_uses("skip"), 0)
	_check("skip removes depleted keychain", player.has_keychain("skip"), false)
	_check("skip returns to normal mode", modes.get_flag_mode(), FlagModeManager.MODE_NORMAL)
	_check("skip refreshes flag UI", fake.flag_ui_updates, ui_before + 1)
	_check("skip keeps rescued score", player.get_total_rescued(), 2)
	_check("skip keeps remaining pals", ctrl.get_remaining_pals(), 4)
	_check("skip keeps total pals", ctrl.get_total_pals(), 4)
	_check("skip leaves board pals", board[2][2].get_pal_type(), "charlie")
	_check("skip leaves board pals alive", board[2][2].is_pal_alive(), true)
	_check("skip keeps markers", board[3][1].is_marked(), true)
	_check("skip keeps flags", player.get_flags(), 3)

	# Missing keychain: silent, no victory, no UI change.
	var no_skip := _new_character(4)
	fake.player = no_skip
	var no_ui: int = fake.flag_ui_updates
	var none: Dictionary = manager.handle_skip(no_skip)
	_check("skip missing silent", none.get("action", ""), "")
	_check("skip missing no victory", fake.handle_victory_calls, 1)
	_check("skip missing no UI", fake.flag_ui_updates, no_ui)

	# Equipped but with zero charges: same silent failure.
	no_skip.inventory = ["skip"]
	var exhausted: Dictionary = manager.handle_skip(no_skip)
	_check("skip exhausted silent", exhausted.get("action", ""), "")
	_check("skip exhausted no victory", fake.handle_victory_calls, 1)
	_check("skip exhausted no UI", fake.flag_ui_updates, no_ui)

	fake.player = null
	fake.board = []
	fake.char_ctrl = null


# ======================= PARDON =======================

# Pardon: flags that fail the marked verification come back to the
# inventory, while the failed attempt still counts against the score
# (failed_flags grows like normal). Only real flags are refunded; jump
# flags keep their own counter.
func _test_pardon() -> void:
	var board := _new_board(5)
	# 3 correct marks: a hazard with a flag becomes marked.
	for i in range(3):
		board[i][0].set_hazardtype("mine")
		board[i][0].set_flagged(true)
	# 2 failed marks: safe tiles with a flag.
	board[3][0].set_hazardtype("none")
	board[3][0].set_flagged(true)
	board[4][0].set_hazardtype("none")
	board[4][0].set_flagged(true)

	var player := _new_character(10)
	player.set_flags(0)
	player.inventory = ["pardon"]
	var ctrl := BaseBoardController.new()
	ctrl.player = player

	ctrl.regenerate_hazards(board, 0, 1, 5)

	_check("pardon refunds failed flags", player.get_flags(), 2)
	_check("pardon keeps failed penalty", player.get_failed_flags(), 2)
	_check("pardon marks correct flags", board[0][0].is_marked(), true)
	_check("pardon marks third flag", board[2][0].is_marked(), true)
	_check("pardon clears failed flag tile", board[3][0].is_flagged(), false)

	# Without Pardon the failed flags are simply lost.
	var board2 := _new_board(5)
	board2[0][0].set_hazardtype("none")
	board2[0][0].set_flagged(true)
	var plain := _new_character(10)
	plain.set_flags(0)
	ctrl.player = plain
	ctrl.regenerate_hazards(board2, 0, 1, 5)
	_check("no pardon keeps zero flags", plain.get_flags(), 0)
	_check("no pardon still counts failure", plain.get_failed_flags(), 1)


# ======================= PACT =======================

# Pact (cursed, passive): limited keychains stay in the inventory at 0
# uses and can still be used by paying 1 HP per use. At 1 HP the
# payment is skipped (never kills), so Warmly at 1 HP heals to 2.
# Any real damage destroys every keychain sitting at 0 uses; the Pact
# payment itself does not, or the advantage would break instantly.
func _test_pact() -> void:
	_check("pact passive", KeychainConfig.is_passive("pact"), true)

	# Depletion: with Pact the keychain stays at 0; without it, it goes.
	var keep := CharacterModel.new()
	keep.inventory = ["pact", "purity"]
	keep.init_keychain_uses("purity", 1)
	_check("pact use consumes", keep.use_keychain("purity"), true)
	_check("pact keeps keychain", keep.has_keychain("purity"), true)
	_check("pact keeps zero uses", keep.get_keychain_uses("purity"), 0)
	_check("pact can use at zero", keep.can_use_keychain("purity"), true)
	_check("pact active at zero", keep.is_keychain_active("purity"), true)

	var drop := CharacterModel.new()
	drop.inventory = ["purity"]
	drop.init_keychain_uses("purity", 1)
	drop.use_keychain("purity")
	_check("no pact removes keychain", drop.has_keychain("purity"), false)
	_check("no pact erases uses", drop.keychain_uses.has("purity"), false)
	_check("no pact cannot use", drop.can_use_keychain("purity"), false)

	# A saved 0 is a real state with Pact, not "uninitialized".
	var saved := CharacterModel.new()
	saved.inventory = ["pact", "purity"]
	saved.keychain_uses = {"purity": 0}
	KeychainConfig.init_keychain_uses_for_player(saved)
	_check("pact init keeps zero", saved.get_keychain_uses("purity"), 0)

	var refill := CharacterModel.new()
	refill.inventory = ["purity"]
	refill.keychain_uses = {"purity": 0}
	KeychainConfig.init_keychain_uses_for_player(refill)
	_check("no pact init refills", refill.get_keychain_uses("purity"), 20)

	# Shared fake: mode manager + flag manager + controllers.
	var fake := FakeGameManager.new()
	var modes := FlagModeManager.new(fake)
	fake.flag_mode_manager = modes
	var manager := FlagManager.new(fake)

	# A 0-use keychain is still selectable and usable with Pact.
	var player := _new_character(5)
	player.set_limit_ap(10)
	player.set_ap(0)
	player.inventory = ["pact", "resistance"]
	player.init_keychain_uses("resistance", 0)
	fake.player = player
	var ctrl := CharacterController.new(player, null, fake)
	add_child(ctrl)
	fake.char_ctrl = ctrl

	modes.set_flag_mode(FlagModeManager.MODE_RESISTANCE)
	var used: Dictionary = manager.handle_resistance(player)
	_check("pact resistance action", used.get("action", ""), "resistance")
	_check("pact resistance pays hp", player.get_hp(), 4)
	_check("pact resistance gains ap", player.get_ap(), 1)
	_check("pact resistance stays at zero", player.get_keychain_uses("resistance"), 0)
	_check("pact resistance kept", player.has_keychain("resistance"), true)
	_check("pact mode stays selected", modes.get_flag_mode(), FlagModeManager.MODE_RESISTANCE)

	# The Pact payment is not "receiving damage": other 0-use keychains
	# stay intact after a paid use, even at low HP.
	var multi := _new_character(2)
	multi.inventory = ["pact", "purity", "resistance"]
	multi.init_keychain_uses("purity", 0)
	multi.init_keychain_uses("resistance", 0)
	fake.player = multi
	var ctrl2 := CharacterController.new(multi, null, fake)
	add_child(ctrl2)
	fake.char_ctrl = ctrl2
	_check("pact fuel pays survived", ctrl2.pay_pact_fuel(), true)
	_check("pact fuel pays hp", multi.get_hp(), 1)
	_check("pact fuel keeps purity", multi.has_keychain("purity"), true)
	_check("pact fuel keeps resistance", multi.has_keychain("resistance"), true)

	# Spending the last HP as fuel is lethal (Warmly is the only
	# exception). The action must not resolve after death.
	var lethal := _new_character(1)
	lethal.set_limit_ap(10)
	lethal.set_ap(0)
	lethal.inventory = ["pact", "resistance", "purity"]
	lethal.init_keychain_uses("resistance", 0)
	lethal.init_keychain_uses("purity", 0)
	fake.player = lethal
	var ctrl_lethal := CharacterController.new(lethal, null, fake)
	add_child(ctrl_lethal)
	fake.char_ctrl = ctrl_lethal
	modes.set_flag_mode(FlagModeManager.MODE_RESISTANCE)
	var lethal_action: Dictionary = manager.handle_resistance(lethal)
	_check("pact lethal fuel action", lethal_action.get("action", ""), "")
	_check("pact lethal fuel dies", lethal.is_alive(), false)
	_check("pact lethal fuel hp", lethal.get_hp(), 0)
	_check("pact lethal fuel no ap", lethal.get_ap(), 0)
	# The fuel is not external damage: the 0-use keychains do not break.
	_check("pact lethal fuel keeps purity", lethal.has_keychain("purity"), true)

	# Funny rule: Warmly at 1 HP must not die; it ends at 2 HP.
	var warm := _new_character(1)
	warm.set_limit_hp(10)
	warm.inventory = ["pact", "warmly"]
	warm.init_keychain_uses("warmly", 0)
	fake.player = warm
	var ctrl3 := CharacterController.new(warm, null, fake)
	add_child(ctrl3)
	fake.char_ctrl = ctrl3
	modes.set_flag_mode(FlagModeManager.MODE_WARMLY)
	var soup: Dictionary = manager.handle_warmly(warm)
	_check("pact warmly action", soup.get("action", ""), "warmly")
	_check("pact warmly survives", warm.is_alive(), true)
	_check("pact warmly heals to 2", warm.get_hp(), 2)
	_check("pact warmly kept", warm.has_keychain("warmly"), true)

	# At 2 HP the soup pays the 1 HP first and still ends at 2.
	var warm2 := _new_character(2)
	warm2.set_limit_hp(10)
	warm2.inventory = ["pact", "warmly"]
	warm2.init_keychain_uses("warmly", 0)
	fake.player = warm2
	var ctrl_warm2 := CharacterController.new(warm2, null, fake)
	add_child(ctrl_warm2)
	fake.char_ctrl = ctrl_warm2
	modes.set_flag_mode(FlagModeManager.MODE_WARMLY)
	var soup2: Dictionary = manager.handle_warmly(warm2)
	_check("pact warmly 2 hp action", soup2.get("action", ""), "warmly")
	_check("pact warmly 2 hp survives", warm2.is_alive(), true)
	_check("pact warmly 2 hp ends at 2", warm2.get_hp(), 2)

	# Ignorance also heals, so at 1 HP the payment must not kill first.
	var ign := _new_character(1)
	ign.set_limit_hp(10)
	ign.inventory = ["pact", "ignorance"]
	ign.init_keychain_uses("ignorance", 0)
	fake.player = ign
	var ctrl_ign := CharacterController.new(ign, null, fake)
	add_child(ctrl_ign)
	fake.char_ctrl = ctrl_ign
	modes.set_flag_mode(FlagModeManager.MODE_IGNORANCE)
	var heal: Dictionary = manager.handle_ignorance(ign)
	_check("pact ignorance action", heal.get("action", ""), "ignorance")
	_check("pact ignorance survives", ign.is_alive(), true)
	_check("pact ignorance heals", ign.get_hp(), 6)
	_check("pact ignorance kept", ign.has_keychain("ignorance"), true)

	# Above 1 HP it still pays the 1 HP before healing to 60%.
	var ign2 := _new_character(4)
	ign2.set_limit_hp(10)
	ign2.inventory = ["pact", "ignorance"]
	ign2.init_keychain_uses("ignorance", 0)
	fake.player = ign2
	var ctrl_ign2 := CharacterController.new(ign2, null, fake)
	add_child(ctrl_ign2)
	fake.char_ctrl = ctrl_ign2
	var heal2: Dictionary = manager.handle_ignorance(ign2)
	_check("pact ignorance pays action", heal2.get("action", ""), "ignorance")
	_check("pact ignorance pays then heals", ign2.get_hp(), 6)

	# Without Pact a 0-use keychain stays silent and costs nothing.
	var plain := _new_character(5)
	plain.inventory = ["resistance"]
	plain.init_keychain_uses("resistance", 0)
	fake.player = plain
	var ctrl4 := CharacterController.new(plain, null, fake)
	add_child(ctrl4)
	fake.char_ctrl = ctrl4
	modes.set_flag_mode(FlagModeManager.MODE_RESISTANCE)
	var none: Dictionary = manager.handle_resistance(plain)
	_check("no pact zero silent", none.get("action", ""), "")
	_check("no pact zero no hp cost", plain.get_hp(), 5)

	# Safekeeping can save the Pact HP cost: a saved use spends no HP.
	var bare_safe := CharacterModel.new()
	_check("safekeeping no chance", bare_safe.get_safekeeping_chance(), 0.0)
	var safe := CharacterModel.new()
	safe.inventory = ["safekeeping"]
	_check("safekeeping chance", safe.get_safekeeping_chance(), 0.20)
	safe.inventory.append("fortune")
	_check("fortune chance", safe.get_safekeeping_chance(), 0.40)

	# Charged uses still roll the same helper.
	var charged := CharacterModel.new()
	charged.inventory = ["safekeeping", "purity"]
	charged.init_keychain_uses("purity", 2)
	seed(_safekeeping_seed(true))
	_check("safekeeping charged use", charged.use_keychain("purity"), true)
	_check("safekeeping charged kept", charged.get_keychain_uses("purity"), 2)
	seed(_safekeeping_seed(false))
	charged.use_keychain("purity")
	_check("safekeeping charged consumed", charged.get_keychain_uses("purity"), 1)

	var lucky := _new_character(5)
	lucky.set_limit_ap(10)
	lucky.set_ap(0)
	lucky.inventory = ["pact", "resistance", "safekeeping"]
	lucky.init_keychain_uses("resistance", 0)
	fake.player = lucky
	var ctrl_lucky := CharacterController.new(lucky, null, fake)
	add_child(ctrl_lucky)
	fake.char_ctrl = ctrl_lucky
	modes.set_flag_mode(FlagModeManager.MODE_RESISTANCE)
	seed(_safekeeping_seed(true))
	var saved_use: Dictionary = manager.handle_resistance(lucky)
	_check("pact safekeeping action", saved_use.get("action", ""), "resistance")
	_check("pact safekeeping saves hp", lucky.get_hp(), 5)
	_check("pact safekeeping gains ap", lucky.get_ap(), 1)

	var unlucky := _new_character(5)
	unlucky.set_limit_ap(10)
	unlucky.set_ap(0)
	unlucky.inventory = ["pact", "resistance", "safekeeping"]
	unlucky.init_keychain_uses("resistance", 0)
	fake.player = unlucky
	var ctrl_unlucky := CharacterController.new(unlucky, null, fake)
	add_child(ctrl_unlucky)
	fake.char_ctrl = ctrl_unlucky
	seed(_safekeeping_seed(false))
	var spent_use: Dictionary = manager.handle_resistance(unlucky)
	_check("pact safekeeping miss action", spent_use.get("action", ""), "resistance")
	_check("pact safekeeping miss pays", unlucky.get_hp(), 4)
	_check("pact safekeeping miss gains ap", unlucky.get_ap(), 1)

	# Real damage destroys every 0-use keychain, charged ones remain.
	var curse := _new_character(5)
	curse.inventory = ["pact", "purity", "resistance", "revelation"]
	curse.init_keychain_uses("purity", 0)
	curse.init_keychain_uses("resistance", 0)
	curse.init_keychain_uses("revelation", 3)
	fake.player = curse
	var ctrl5 := CharacterController.new(curse, null, fake)
	add_child(ctrl5)
	fake.char_ctrl = ctrl5
	ctrl5.hurt_character(1, true)
	_check("pact damage costs hp", curse.get_hp(), 4)
	_check("pact breaks purity", curse.has_keychain("purity"), false)
	_check("pact breaks resistance", curse.has_keychain("resistance"), false)
	_check("pact break erases uses", curse.keychain_uses.has("purity"), false)
	_check("pact keeps charged keychain", curse.has_keychain("revelation"), true)
	_check("pact keeps itself", curse.has_keychain("pact"), true)

	# Damage fully absorbed by SP is not direct HP damage: no break.
	var shield := _new_character(5)
	shield.inventory = ["pact", "purity"]
	shield.init_keychain_uses("purity", 0)
	shield.set_sp(2)
	fake.player = shield
	var ctrl_shield := CharacterController.new(shield, null, fake)
	add_child(ctrl_shield)
	fake.char_ctrl = ctrl_shield
	ctrl_shield.hurt_character(1)
	_check("pact sp absorbs hp", shield.get_hp(), 5)
	_check("pact sp spends shield", shield.get_sp(), 1)
	_check("pact sp keeps purity", shield.has_keychain("purity"), true)

	# Once SP cannot cover the hit, the HP damage breaks them.
	ctrl_shield.hurt_character(2)
	_check("pact sp leftover hp", shield.get_hp(), 4)
	_check("pact sp leftover breaks purity", shield.has_keychain("purity"), false)

	# A mine absorbed by AP does not break the depleted keychains.
	var mine := _new_character(5)
	mine.inventory = ["pact", "purity"]
	mine.init_keychain_uses("purity", 0)
	mine.set_ap(1)
	fake.player = mine
	var ctrl6 := CharacterController.new(mine, null, fake)
	add_child(ctrl6)
	fake.char_ctrl = ctrl6
	ctrl6.trigger_mine_effect(false)
	_check("pact mine spends ap", mine.get_ap(), 0)
	_check("pact mine keeps hp", mine.get_hp(), 5)
	_check("pact mine ap keeps purity", mine.has_keychain("purity"), true)

	# Same for the SP shield: it strips SP and leaves 1 HP, no direct
	# HP damage, so the keychain survives.
	var mine_sp := _new_character(5)
	mine_sp.inventory = ["pact", "purity"]
	mine_sp.init_keychain_uses("purity", 0)
	mine_sp.set_sp(2)
	fake.player = mine_sp
	var ctrl_mine_sp := CharacterController.new(mine_sp, null, fake)
	add_child(ctrl_mine_sp)
	fake.char_ctrl = ctrl_mine_sp
	ctrl_mine_sp.trigger_mine_effect(false)
	_check("pact mine sp stripped", mine_sp.get_sp(), 0)
	_check("pact mine sp leaves 1 hp", mine_sp.get_hp(), 1)
	_check("pact mine sp keeps purity", mine_sp.has_keychain("purity"), true)

	# A mine with no armor is direct death: the keychains break.
	var mine_bare := _new_character(5)
	mine_bare.inventory = ["pact", "purity"]
	mine_bare.init_keychain_uses("purity", 0)
	fake.player = mine_bare
	var ctrl_mine_bare := CharacterController.new(mine_bare, null, fake)
	add_child(ctrl_mine_bare)
	fake.char_ctrl = ctrl_mine_bare
	ctrl_mine_bare.trigger_mine_effect(false)
	_check("pact bare mine dies", mine_bare.is_alive(), false)
	_check("pact bare mine breaks purity", mine_bare.has_keychain("purity"), false)

	# Mode table: 0 uses stays available with Pact; losing Pact resets.
	var mode_player := _new_character(5)
	mode_player.inventory = ["pact", "purity"]
	mode_player.init_keychain_uses("purity", 0)
	fake.player = mode_player
	var modes2 := FlagModeManager.new(fake)
	fake.flag_mode_manager = modes2
	_check("pact mode available",
		modes2.get_available_modes().has(FlagModeManager.MODE_PURITY), true)
	modes2.set_flag_mode(FlagModeManager.MODE_PURITY)
	modes2.check_depleted()
	_check("pact mode not depleted", modes2.get_flag_mode(), FlagModeManager.MODE_PURITY)
	mode_player.inventory.erase("pact")
	modes2.check_depleted()
	_check("no pact mode resets", modes2.get_flag_mode(), FlagModeManager.MODE_NORMAL)

	# Reversion: Pact pays the use, but never at 1 HP (no free rewinds
	# and no auto-activation on death).
	var rev_mgr := ReversionManager.new(fake)
	var rev := _new_character(5)
	rev.inventory = ["pact", "reversion"]
	rev.init_keychain_uses("reversion", 0)
	_check("pact reversion available", rev_mgr.has_uses(rev), true)
	rev.set_hp(1)
	_check("pact reversion blocked at 1 hp", rev_mgr.has_uses(rev), false)
	rev.set_hp(5)
	rev.inventory = ["reversion"]
	_check("no pact reversion zero", rev_mgr.has_uses(rev), false)

	fake.player = null
	fake.char_ctrl = null


# ======================= BUNDLES & BLESSING =======================

# Duplicate copies have independent charges, passive effects never
# stack, and the two-copy cap is enforced by the model and the bundle
# pool. Blessing breaks exactly one curse per charge.
func _test_bundle_and_blessing() -> void:
	# --- Duplicate copies: one charge each, depleted copy disappears ---
	var duo := CharacterModel.new()
	duo.inventory = ["warmly", "warmly"]
	duo.init_keychain_uses("warmly", 1)
	_check("duplicate copies tracked", str(duo.keychain_uses.get("warmly", [])), str([1, 1]))
	_check("duplicate copy count", duo.get_keychain_copy_count("warmly"), 2)
	_check("duplicate active uses", duo.get_keychain_uses("warmly"), 1)
	_check("duplicate first use", duo.use_keychain("warmly"), true)
	_check("duplicate keeps one copy", duo.get_keychain_copy_count("warmly"), 1)
	_check("duplicate next copy active", duo.get_keychain_uses("warmly"), 1)
	duo.use_keychain("warmly")
	_check("duplicate all copies spent", duo.has_keychain("warmly"), false)

	# --- Legacy int uses migrate to one entry per copy ---
	var legacy := CharacterModel.new()
	legacy.inventory = ["warmly", "warmly"]
	legacy.keychain_uses = {"warmly": 1}
	legacy.sync_keychain_uses()
	_check("legacy int migrates", str(legacy.keychain_uses.get("warmly", [])), str([1, 1]))

	# --- Two-copy cap and passive dedupe ---
	var capped := CharacterModel.new()
	_check("add first copy", capped.add_keychain("trifecta"), true)
	_check("add second copy", capped.add_keychain("trifecta"), true)
	_check("third copy refused", capped.add_keychain("trifecta"), false)
	_check("cap reached at two", capped.get_keychain_copy_count("trifecta"), 2)
	capped.set_force(0)
	capped.set_limit_hp(5)
	_check("passive force once", capped.get_force(), 1)
	_check("passive limit once", capped.get_limit_hp(), 6)

	# --- Swapping drops the most depleted copy ---
	var swap := CharacterModel.new()
	swap.inventory = ["warmly", "warmly"]
	swap.keychain_uses = {"warmly": [1, 0]}
	swap.remove_keychain_copy("warmly")
	_check("swap keeps charged copy", str(swap.keychain_uses.get("warmly", [])), str([1]))
	_check("swap keeps one equipped", swap.get_keychain_copy_count("warmly"), 1)

	# --- Bundle weights and empty rolls ---
	var bundle_manager := BundleManager.new(null, null)
	var tier_total: float = 0.0
	for tier_data in bundle_manager.bundle_tiers.values():
		tier_total += float(tier_data["probability"])
	_check("bundle tiers sum to 100%", tier_total, 1.0)
	_check("bundle keychain chance", bundle_manager.get_keychain_chance("bundle"), 0.60)
	_check("stocked keychain chance", bundle_manager.get_keychain_chance("stockedbundle"), 0.75)
	_check("saturated keychain chance", bundle_manager.get_keychain_chance("saturatedbundle"), 0.95)
	_check("cursed keychain chance", bundle_manager.get_keychain_chance("cursedbundle"), 0.98)
	_check("scrap tier empty", bundle_manager.get_bundle_keychains("scrapbundle").size(), 0)
	_check("curses are not swappable", bundle_manager.is_cursed("pact"), true)
	_check("blessing is swappable", bundle_manager.is_cursed("blessing"), false)

	# Owned keychains can drop once, but not at the copy cap.
	var fake_pool := FakeGameManager.new()
	var pool_player := CharacterModel.new()
	pool_player.inventory = ["blessing"]
	fake_pool.player = pool_player
	var pool_manager := BundleManager.new(fake_pool, null)
	_check("owned keychain can drop", pool_manager._is_available("blessing", {}, pool_player), true)
	pool_player.inventory = ["blessing", "blessing"]
	_check("capped keychain cannot drop", pool_manager._is_available("blessing", {}, pool_player), false)

	# --- Blessing: no curse keeps the charge ---
	var fake := FakeGameManager.new()
	var modes := FlagModeManager.new(fake)
	fake.flag_mode_manager = modes
	var manager := FlagManager.new(fake)

	var none := _new_character(5)
	none.inventory = ["blessing"]
	none.init_keychain_uses("blessing", 1)
	fake.player = none
	var no_curse: Dictionary = manager.handle_blessing(none)
	_check("blessing no curse silent", no_curse.get("action", ""), "")
	_check("blessing no curse keeps charge", none.get_keychain_uses("blessing"), 1)

	# --- Blessing: one curse breaks automatically and spends the charge ---
	none.inventory = ["blessing", "judgment"]
	var one: Dictionary = manager.handle_blessing(none)
	_check("blessing one curse action", one.get("action", ""), "blessing")
	_check("blessing breaks judgment", none.has_keychain("judgment"), false)
	_check("blessing spends its charge", none.has_keychain("blessing"), false)

	# --- Breaking Pact also breaks the 0-use copies it was keeping ---
	var pact_gone := _new_character(5)
	pact_gone.inventory = ["blessing", "pact", "purity", "resistance"]
	pact_gone.init_keychain_uses("blessing", 1)
	pact_gone.init_keychain_uses("purity", 0)
	pact_gone.init_keychain_uses("resistance", 1)
	fake.player = pact_gone
	var pact_action: Dictionary = manager.handle_blessing(pact_gone)
	_check("blessing breaks pact", pact_action.get("action", ""), "blessing")
	_check("blessing pact gone", pact_gone.has_keychain("pact"), false)
	_check("blessing dead copy gone", pact_gone.has_keychain("purity"), false)
	_check("blessing charged copy stays", pact_gone.get_keychain_uses("resistance"), 1)

	# --- Blessing: several curses pick the first in headless mode ---
	var multi := _new_character(5)
	multi.inventory = ["blessing", "judgment", "link"]
	multi.init_keychain_uses("blessing", 1)
	fake.player = multi
	var many: Dictionary = manager.handle_blessing(multi)
	_check("blessing several action", many.get("action", ""), "blessing")
	_check("blessing breaks one curse", multi.has_keychain("judgment"), false)
	_check("blessing keeps the other curse", multi.has_keychain("link"), true)
	_check("blessing lists curses", str(manager.get_equipped_curses(multi)), str(["link"]))

	# --- Blessing with two copies: only the spent copy is lost ---
	var duo_bless := _new_character(5)
	duo_bless.inventory = ["blessing", "blessing", "judgment"]
	duo_bless.init_keychain_uses("blessing", 1)
	fake.player = duo_bless
	var duo_action: Dictionary = manager.handle_blessing(duo_bless)
	_check("blessing duplicate action", duo_action.get("action", ""), "blessing")
	_check("blessing duplicate keeps a copy", duo_bless.get_keychain_copy_count("blessing"), 1)
	_check("blessing duplicate refreshes uses", duo_bless.get_keychain_uses("blessing"), 1)

	# --- Blessing at 0 uses: Pact pays 1 HP ---
	var pact_bless := _new_character(5)
	pact_bless.inventory = ["blessing", "judgment", "pact"]
	pact_bless.init_keychain_uses("blessing", 0)
	fake.player = pact_bless
	var ctrl := CharacterController.new(pact_bless, null, fake)
	add_child(ctrl)
	fake.char_ctrl = ctrl
	var paid: Dictionary = manager.handle_blessing(pact_bless)
	_check("blessing pact action", paid.get("action", ""), "blessing")
	_check("blessing pact pays hp", pact_bless.get_hp(), 4)
	_check("blessing pact breaks curse", pact_bless.has_keychain("judgment"), false)

	fake.player = null
	fake.char_ctrl = null


# ======================= BUNDLE UI SCENES =======================

# Smoke test: the popups must load and build their nodes. This catches
# broken scene paths or a renamed node before a playtest does.
func _test_bundle_ui_scenes() -> void:
	var bundle_scene = load("res://scenes/menu/bundle/BundlePopup.tscn")
	_check("bundle popup scene loads", bundle_scene != null, true)
	if bundle_scene != null:
		var popup = bundle_scene.instantiate()
		add_child(popup)
		popup.show_bundle("bundle", [], null, false, [])
		_check("bundle popup has cancel", popup.has_node("Center/VBox/CancelButton"), true)
		# Empty roll: the popup swaps the bundle art for keychain_none.
		popup._show_empty()
		var empty_icon: TextureRect = popup.get_node("Center/VBox/BundleImage")
		_check("empty bundle shows none icon", empty_icon.texture != null and empty_icon.texture.resource_path.ends_with("keychain_none.png"), true)
		popup.free()

	var card_scene = load("res://scenes/menu/bundle/KeychainCard.tscn")
	if card_scene != null:
		var card = card_scene.instantiate()
		add_child(card)
		card.setup({"id": "blessing", "rareza": "platinum"}, null, "compact")
		_check("compact card grew", card.custom_minimum_size, Vector2(220, 260))
		card.free()

	var blessing_scene = load("res://scenes/menu/bundle/BlessingSelectionPopup.tscn")
	_check("blessing popup scene loads", blessing_scene != null, true)
	if blessing_scene != null:
		var popup = blessing_scene.instantiate()
		add_child(popup)
		popup.show_popup(["judgment", "link"], null)
		_check("blessing popup has grid", popup.has_node("Center/VBox/Grid"), true)
		popup.free()


# ======================= DAMAGE EFFECTS CLEANUP =======================

# The blackout is visual-only for Power and reset_effects() must put the
# overlay back to a clean, hidden state (used when leaving to the menu
# so the dark screen cannot follow the player).
func _test_damage_effects_cleanup() -> void:
	var fx_script = load("res://scripts/interface/game/DamageEffects.gd")
	var fx = fx_script.new()
	add_child(fx)
	_check("effects initially hidden", fx._rect.visible, false)

	fx.play_power_crash()
	_check("power crash shows blackout", fx._rect.visible, true)
	_check("power crash marks active", fx._effect_active, true)

	fx.reset_effects()
	_check("reset hides blackout", fx._rect.visible, false)
	_check("reset clears dark", float(fx._mat.get_shader_parameter("dark_amount")), 0.0)
	_check("reset clears blur", float(fx._mat.get_shader_parameter("blur_amount")), 0.0)
	_check("reset restores brightness", float(fx._mat.get_shader_parameter("brightness")), 1.0)

	# Frozen border must stop following the player after leaving the game:
	# GameManager.player survives to the menu, so polling has to be disabled.
	var old_player = GameManager.player
	var frozen_char := CharacterModel.new()
	frozen_char.set_limit_hp(5)
	frozen_char.set_hp(5)
	frozen_char.add_frozen(100)
	GameManager.player = frozen_char
	fx.set_frozen_enabled(true)
	fx._process(0.016)
	_check("frozen shader shows while game active", float(fx._mat.get_shader_parameter("frozen_amount")), 1.0)
	_check("frozen overlay visible while game active", fx._rect.visible, true)
	fx.set_frozen_enabled(false)
	_check("frozen disable clears uniform", float(fx._mat.get_shader_parameter("frozen_amount")), 0.0)
	_check("frozen disable hides overlay", fx._rect.visible, false)
	fx._process(0.016)
	_check("frozen disable stays cleared next frame", float(fx._mat.get_shader_parameter("frozen_amount")), 0.0)
	_check("frozen overlay stays hidden next frame", fx._rect.visible, false)
	GameManager.player = old_player
	fx.free()


# ======================= VISION SHAPE =======================

# Vision is a filled disk: the old code only revealed one diagonal tile,
# so the range grew as a cross. r=3 must cover the shoulder tiles
# (dx=3, dy=1) and the (2,2) diagonal, but not the (3,2) or (3,3) corners.
func _test_vision_shape() -> void:
	var board_ctrl := BaseBoardController.new()
	var player := _new_character()
	player.set_pos_x(5)
	player.set_pos_y(5)
	player.set_vision(3)

	var board := _new_board(11)
	board_ctrl.update_vision(board, player)
	_check("vision disk cardinal", board[8][5].is_hide(), false)
	_check("vision disk shoulder", board[8][6].is_hide(), false)
	_check("vision disk diagonal 2", board[7][7].is_hide(), false)
	_check("vision disk corner 3x2", board[8][7].is_hide(), true)
	_check("vision disk corner 3x3", board[8][8].is_hide(), true)
	_check("vision disk count", _count_visible(board), 37)

	# The around-player version must produce the same disk.
	var around := _new_board(11)
	board_ctrl.update_vision_around_player(around, player)
	_check("around vision disk count", _count_visible(around), 37)
	_check("around vision disk shoulder", around[8][6].is_hide(), false)

	# A hazard blocks itself and its shadow, even on a filled disk.
	var blocked := _new_board(11)
	blocked[7][5].set_hazardtype("cactus")
	board_ctrl.update_vision(blocked, player)
	_check("vision hazard hidden", blocked[7][5].is_hide(), true)
	_check("vision hazard shadow", blocked[8][5].is_hide(), true)
	_check("vision hazard side clear", blocked[7][6].is_hide(), false)

	# Tiles above the height limit block in the around-player version.
	var high := _new_board(11)
	high[7][5].set_tileheight(2)
	board_ctrl.update_vision_around_player(high, player)
	_check("vision height blocks", high[7][5].is_hide(), true)
	_check("vision height shadow", high[8][5].is_hide(), true)
	_check("vision low tile", high[6][5].is_hide(), false)


func _count_visible(board: Array) -> int:
	var count: int = 0
	for column in board:
		for tile in column:
			if not tile.is_hide():
				count += 1
	return count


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


# ======================= BIOME HAZARD / OBSTACLE TABLES =======================

func _entry_types(entries: Array) -> Array:
	var types: Array = []
	for entry in entries:
		types.append(str(entry.get("type", "")))
	types.sort()
	return types


func _weights_sum(entries: Array) -> float:
	var total: float = 0.0
	for entry in entries:
		total += float(entry.get("weight", 0.0))
	return total


func _test_biome_tables() -> void:
	# Exact section 3 hazard dictionary (desert + snow data).
	var hazard_expected: Dictionary = {
		"mine": {"family": "mine", "zone": "all", "weight": 0.3, "min_level": 0},
		"cactus": {"family": "cactus", "zone": "desert", "weight": 0.3, "min_level": 0,
			"effect": "bleeding", "effect_chance": 0.15, "fortune_chance": 0.07},
		"pipe": {"family": "pipe", "zone": "desert", "weight": 0.15, "min_level": 5},
		"nest": {"family": "nest", "zone": "desert", "weight": 0.02, "min_level": 8},
		"barrel": {"family": "barrel", "zone": "desert", "weight": 0.1, "min_level": 10,
			"effect": "poisoned", "effect_chance": 0.30, "fortune_chance": 0.15},
		"stalagmite": {"family": "cactus", "zone": "snow", "weight": 0.3, "min_level": 0,
			"effect": "frozen", "effect_amount": 25},
		"geyser": {"family": "pipe", "zone": "snow", "weight": 0.15, "min_level": 5},
		"eggs": {"family": "nest", "zone": "snow", "weight": 0.02, "min_level": 8},
		"nitrogen_barrel": {"family": "barrel", "zone": "snow", "weight": 0.1, "min_level": 10,
			"effect": "frozen", "effect_amount": 100},
		"armoredtus": {"family": "cactus", "zone": "scrapland", "weight": 0.3, "min_level": 0,
			"penetration": "sp", "effect": "poisoned", "effect_chance": 0.50, "fortune_chance": 0.25},
	}
	_check("hazard table size", BoardController.HAZARD_TYPES.size(), 13)
	for type in hazard_expected.keys():
		var definition: Dictionary = BoardController.get_hazard_definition(type)
		var expected: Dictionary = hazard_expected[type]
		_check("hazard %s exists" % type, not definition.is_empty(), true)
		for key in expected.keys():
			_check("hazard %s %s" % [type, key], definition.get(key), expected[key])
	_check("old radioactive hazard removed", BoardController.get_hazard_definition("radioactive").is_empty(), true)
	_check("unknown hazard definition empty", BoardController.get_hazard_definition("nope").is_empty(), true)

	# Exact section 3 obstacle dictionary.
	var obstacle_expected: Dictionary = {
		"natural": {"family": "natural", "zone": "all", "weight": 0.45, "min_level": 3},
		"quicksand": {"family": "trap", "zone": "desert", "weight": 0.35, "min_level": 5,
			"effect": "stucked", "effect_turns": 1},
		"puddle": {"family": "puddle", "zone": "desert", "weight": 0.35, "min_level": 5},
		"spikes": {"family": "spikes", "zone": "desert", "weight": 0.25, "min_level": 10,
			"penetration": "none", "effect": "bleeding", "effect_chance": 0.40, "fortune_chance": 0.20},
		"pit": {"family": "pit", "zone": "all", "weight": 0.10, "min_level": 15},
		"ice_puddle": {"family": "puddle", "zone": "snow", "weight": 0.35, "min_level": 5},
		"fireplace": {"family": "fireplace", "zone": "snow", "weight": 0.35, "min_level": 5},
		"fragile_ice": {"family": "fragile_ice", "zone": "snow", "weight": 0.20, "min_level": 8},
		"ice_spikes": {"family": "spikes", "zone": "snow", "weight": 0.25, "min_level": 10,
			"penetration": "none", "effect": "frozen", "effect_amount": 50},
		"scrap_spikes": {"family": "spikes", "zone": "scrapland", "weight": 0.25, "min_level": 10,
			"penetration": "sp", "effect": "poisoned", "effect_chance": 1.0},
	}
	_check("obstacle table size", BoardController.OBSTACLE_TYPES.size(), 13)
	for type in obstacle_expected.keys():
		var definition: Dictionary = BoardController.get_obstacle_definition(type)
		var expected: Dictionary = obstacle_expected[type]
		_check("obstacle %s exists" % type, not definition.is_empty(), true)
		for key in expected.keys():
			_check("obstacle %s %s" % [type, key], definition.get(key), expected[key])
	_check("old river obstacle removed", BoardController.get_obstacle_definition("river").is_empty(), true)
	_check("unknown obstacle definition empty", BoardController.get_obstacle_definition("nope").is_empty(), true)

	# Instance copies must not mutate the class tables.
	var table_ctrl = BoardController.new(_new_character(10))
	_check("hazard instance copy size", table_ctrl.hazard_types.size(), 13)
	table_ctrl.hazard_types[0]["weight"] = 99.0
	_check("hazard class table isolated", BoardController.HAZARD_TYPES[0]["weight"], 0.3)
	table_ctrl.obstacle_types[0]["weight"] = 99.0
	_check("obstacle class table isolated", BoardController.OBSTACLE_TYPES[0]["weight"], 0.45)

	# Zone + min_level filtering and normalized weights.
	var filter_ctrl = BoardController.new(_new_character(10))
	filter_ctrl.zone = "desert"
	var d0: Array = filter_ctrl._valid_entries(filter_ctrl.hazard_types, 0)
	_check("desert hazard level 0 types", _entry_types(d0), ["cactus", "mine"])
	_check("desert hazard level 0 weights sum", _weights_sum(d0), 1.0)
	for entry in d0:
		if entry.get("type", "") == "mine":
			_check("desert hazard level 0 mine weight", float(entry.get("weight", 0.0)), 0.5)
		if entry.get("type", "") == "cactus":
			_check("desert hazard level 0 cactus weight", float(entry.get("weight", 0.0)), 0.5)
	_check("desert hazard level 5 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 5)), ["cactus", "mine", "pipe"])
	_check("desert hazard level 8 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 8)), ["cactus", "mine", "nest", "pipe"])
	_check("desert hazard level 10 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 10)), ["barrel", "cactus", "mine", "nest", "pipe"])
	_check("desert hazard level 5 normalized", _weights_sum(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 5)), 1.0)

	var do3: Array = filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 3)
	_check("desert obstacle level 3 types", _entry_types(do3), ["natural"])
	_check("desert obstacle level 0 empty", filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 0).is_empty(), true)
	_check("desert obstacle level 5 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 5)), ["natural", "puddle", "quicksand"])
	_check("desert obstacle level 10 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 10)), ["natural", "puddle", "quicksand", "spikes"])
	_check("desert obstacle level 15 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 15)), ["natural", "pit", "puddle", "quicksand", "spikes"])
	_check("desert obstacle level 10 normalized", _weights_sum(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 10)), 1.0)

	filter_ctrl.zone = "snow"
	_check("snow hazard level 0 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 0)), ["mine", "stalagmite"])
	_check("snow hazard level 5 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 5)), ["geyser", "mine", "stalagmite"])
	_check("snow hazard level 8 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 8)), ["eggs", "geyser", "mine", "stalagmite"])
	_check("snow hazard level 10 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 10)), ["eggs", "geyser", "mine", "nitrogen_barrel", "stalagmite"])
	_check("snow obstacle level 3 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 3)), ["natural"])
	_check("snow obstacle level 5 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 5)), ["fireplace", "ice_puddle", "natural"])
	_check("snow obstacle level 8 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 8)), ["fireplace", "fragile_ice", "ice_puddle", "natural"])
	_check("snow obstacle level 10 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 10)), ["fireplace", "fragile_ice", "ice_puddle", "ice_spikes", "natural"])

	filter_ctrl.zone = "scrapland"
	_check("scrapland hazard level 0 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 0)), ["armoredtus", "mine"])
	_check("scrapland hazard level 10 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 10)), ["armoredtus", "heavy_pipe", "mine", "oil_barrel", "scrapnest"])
	_check("scrapland hazard level 0 normalized", _weights_sum(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 0)), 1.0)
	_check("scrapland obstacle level 5 types", _entry_types(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 5)), ["chimney", "natural", "oil", "puddle"])
	_check("scrapland obstacle level 10 includes scrap spikes", _entry_types(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 10)), ["chimney", "natural", "oil", "puddle", "scrap_spikes"])

	filter_ctrl.zone = "all"
	_check("all zone hazards level 15", _entry_types(filter_ctrl._valid_entries(filter_ctrl.hazard_types, 15)), ["armoredtus", "barrel", "cactus", "eggs", "geyser", "heavy_pipe", "mine", "nest", "nitrogen_barrel", "oil_barrel", "pipe", "scrapnest", "stalagmite"])
	_check("all zone obstacles level 15", _entry_types(filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 15)), ["chimney", "fireplace", "fragile_ice", "ice_puddle", "ice_spikes", "natural", "oil", "pit", "puddle", "puddle", "quicksand", "scrap_spikes", "spikes"])

	filter_ctrl.zone = "backyard"
	var by_h: Array = filter_ctrl._valid_entries(filter_ctrl.hazard_types, 15)
	var by_o: Array = filter_ctrl._valid_entries(filter_ctrl.obstacle_types, 15)
	_check("backyard keeps global hazards", _entry_types(by_h), ["mine"])
	_check("backyard keeps global obstacles", _entry_types(by_o), ["natural", "pit"])
	_check("backyard global weights sum", _weights_sum(by_h) + _weights_sum(by_o), 2.0)
	_check("backyard natural normalized", float(by_o[0].get("weight", 0.0)) if by_o[0].get("type") == "natural" else -1.0, 0.45 / 0.55)

	# Generation honors zone and level gates.
	var gen_ctrl = BoardController.new(_new_character(10))
	gen_ctrl.set_zone("snow")
	gen_ctrl.set_seed(1234)
	var gen_board := _new_board(8)
	gen_ctrl.generate_hazards(gen_board, 6, 10, 8)
	var snow_hazards: Array = ["mine", "stalagmite", "geyser", "eggs", "nitrogen_barrel"]
	var snow_hazard_count: int = 0
	for i in range(gen_board.size()):
		for j in range(gen_board.size()):
			var h: String = gen_board[i][j].get_hazardtype()
			if h != "none":
				snow_hazard_count += 1
				_check("generated snow hazard allowed", snow_hazards.has(h), true)
	_check("generated snow hazard count", snow_hazard_count, 6)

	var gen_obs_board := _new_board(8)
	gen_ctrl.generate_obstacles(gen_obs_board, 10, 8)
	var snow_obstacles: Array = ["natural", "fireplace", "ice_puddle", "fragile_ice", "ice_spikes"]
	var snow_obstacle_count: int = 0
	for i in range(gen_obs_board.size()):
		for j in range(gen_obs_board.size()):
			var o: String = gen_obs_board[i][j].get_obstacletype()
			if o != "none":
				snow_obstacle_count += 1
				_check("generated snow obstacle allowed", snow_obstacles.has(o), true)
	_check("generated snow obstacles placed", snow_obstacle_count >= 5, true)

	var desert_gen = BoardController.new(_new_character(10))
	desert_gen.set_zone("desert")
	desert_gen.set_seed(4321)
	var desert_haz_board := _new_board(8)
	desert_gen.generate_hazards(desert_haz_board, 6, 5, 8)
	var desert_hazards: Array = ["mine", "cactus", "pipe"]
	var desert_hazard_count: int = 0
	for i in range(desert_haz_board.size()):
		for j in range(desert_haz_board.size()):
			var dh: String = desert_haz_board[i][j].get_hazardtype()
			if dh != "none":
				desert_hazard_count += 1
				_check("generated desert hazard allowed", desert_hazards.has(dh), true)
	_check("generated desert hazard count", desert_hazard_count, 6)
	var desert_obs_board := _new_board(8)
	desert_gen.generate_obstacles(desert_obs_board, 10, 8)
	var desert_obstacles: Array = ["natural", "quicksand", "puddle", "spikes"]
	var desert_obstacle_count: int = 0
	for i in range(desert_obs_board.size()):
		for j in range(desert_obs_board.size()):
			var dob: String = desert_obs_board[i][j].get_obstacletype()
			if dob != "none":
				desert_obstacle_count += 1
				_check("generated desert obstacle allowed", desert_obstacles.has(dob), true)
	_check("generated desert obstacles placed", desert_obstacle_count >= 5, true)

	# Ru requires level 10; she never appears at level 5.
	var saw_ru_5: bool = false
	var saw_ru_10: bool = false
	for s in range(1, 31):
		var pal_ctrl_5 = BoardController.new(_new_character(10))
		pal_ctrl_5.set_seed(s)
		var pal_board_5 := pal_ctrl_5.generate_board(6)
		pal_ctrl_5.generate_start_and_pal(pal_board_5, 3, 5)
		for i in range(6):
			for j in range(6):
				if pal_board_5[i][j].get_pal_type() == "ru":
					saw_ru_5 = true
		var pal_ctrl_10 = BoardController.new(_new_character(10))
		pal_ctrl_10.set_seed(s)
		var pal_board_10 := pal_ctrl_10.generate_board(6)
		pal_ctrl_10.generate_start_and_pal(pal_board_10, 3, 10)
		for i in range(6):
			for j in range(6):
				if pal_board_10[i][j].get_pal_type() == "ru":
					saw_ru_10 = true
	_check("ru not generated at level 5", saw_ru_5, false)
	_check("ru generated at level 10", saw_ru_10, true)


# ======================= PUDDLES / STUCKED TURN =======================

func _make_movement_scenario(size: int, spawned: Array, hp: int = 10) -> Array:
	var board := _new_board(size)
	var player := _new_character(hp)
	player.set_pos_x(0)
	player.set_pos_y(0)
	var fake := FakeGameManager.new()
	fake.player = player
	var ctrl := CharacterController.new(player, null, fake)
	add_child(ctrl)
	spawned.append(ctrl)
	return [board, player, ctrl, fake]


func _test_puddle_hazards() -> void:
	var spawned: Array = []

	# Five consecutive puddles with a safe exit survive, sliding to the
	# sixth tile with every intermediate tile recorded.
	var scenario: Array = _make_movement_scenario(9, spawned)
	var board: Array = scenario[0]
	var player: CharacterModel = scenario[1]
	var ctrl: CharacterController = scenario[2]
	for x in range(1, 6):
		board[x][0].set_obstacletype("puddle")
	ctrl.move_character("Right", board)
	_check("five puddles slide exit x", player.get_pos_x(), 6)
	_check("five puddles survive", player.is_alive(), true)
	var path: Array = ctrl.get_last_move_path()
	_check("puddle path records all steps", path.size(), 6)
	_check("puddle path first", path[0], Vector2i(1, 0))
	_check("puddle path last", path[path.size() - 1], Vector2i(6, 0))

	# Wait map marks every puddle step before its automatic next step.
	var game_script = load("res://scripts/interface/game/Game.gd")
	var wait_map: Dictionary = game_script.build_puddle_wait_map(path, board, player)
	_check("puddle wait map size", wait_map.size(), 5)
	for i in range(5):
		_check("puddle wait step %d" % i, wait_map.has(i), true)
	_check("puddle wait skips safe exit", wait_map.has(5), false)

	# A sixth consecutive puddle kills; the lethal puddle is not waited on.
	scenario = _make_movement_scenario(9, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	for x in range(1, 7):
		board[x][0].set_obstacletype("puddle")
	ctrl.move_character("Right", board)
	_check("six puddles kill alive", player.is_alive(), false)
	_check("six puddles kill hp", player.get_hp(), 0)
	var dead_path: Array = ctrl.get_last_move_path()
	_check("lethal puddle path recorded", dead_path.size(), 6)
	var dead_wait: Dictionary = game_script.build_puddle_wait_map(dead_path, board, player)
	_check("lethal puddle wait map size", dead_wait.size(), 5)
	_check("lethal puddle no final wait", dead_wait.has(5), false)

	# A final puddle whose automatic exit is blocked still waits visibly.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_pos_x(3)
	board[4][0].set_obstacletype("puddle")
	ctrl.move_character("Right", board)
	_check("blocked puddle slide stays", player.get_pos_x(), 4)
	_check("blocked puddle slide alive", player.is_alive(), true)
	var blocked_path: Array = ctrl.get_last_move_path()
	_check("blocked puddle path size", blocked_path.size(), 1)
	var blocked_wait: Dictionary = game_script.build_puddle_wait_map(blocked_path, board, player)
	_check("blocked final puddle waits", blocked_wait.has(0), true)

	# Scout ignores puddles (single step, no slide).
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_ability_id(4)
	board[1][0].set_obstacletype("puddle")
	board[2][0].set_obstacletype("puddle")
	ctrl.move_character("Right", board)
	_check("scout ignores puddle", player.get_pos_x(), 1)
	_check("scout puddle path single", ctrl.get_last_move_path().size(), 1)

	# Quicksand applies one stucked turn; the next input loses a turn.
	var rules_board := _new_board(5)
	var rules_player := _new_character(10)
	rules_player.set_pos_x(1)
	rules_player.set_pos_y(1)
	var rules_fake := FakeRulesManager.new()
	rules_fake.player = rules_player
	rules_fake.board = rules_board
	rules_fake.board_ctrl = StubVisionBoardCtrl.new()
	rules_fake.turn_manager = TurnManager.new()
	var rules_ctrl := CharacterController.new(rules_player, rules_fake.board_ctrl, rules_fake)
	add_child(rules_ctrl)
	spawned.append(rules_ctrl)
	rules_fake.char_ctrl = rules_ctrl
	var rules := GameRules.new(rules_fake)

	rules_board[2][1].set_obstacletype("quicksand")
	rules.handle_input("Right")
	_check("quicksand moves onto tile", rules_player.get_pos_x(), 2)
	_check("quicksand adds stucked", rules_player.has_effect("stucked"), true)
	_check("quicksand stucked turns", int(rules_player.get_effect("stucked").get("amount", 0)), 1)
	_check("quicksand applied after first turn", rules_fake.turn_manager.get_turn(), 1)
	rules.handle_input("Right")
	_check("stucked consumes turn without moving", rules_player.get_pos_x(), 2)
	_check("stucked turn increments counter", rules_fake.turn_manager.get_turn(), 2)
	_check("stucked removed after pending turn", rules_player.has_effect("stucked"), false)
	_check("stucked next input moves", false, false)
	rules.handle_input("Right")
	_check("move resumes after stucked", rules_player.get_pos_x(), 3)
	_check("move after stucked increments turn", rules_fake.turn_manager.get_turn(), 3)

	# Multi-turn stucked drains one pending turn per input.
	rules_player.add_effect("stucked", 0.0, 2)
	_check("stucked multi amount", int(rules_player.get_effect("stucked").get("amount", 0)), 2)
	rules.handle_input("Right")
	_check("stucked multi first drain no move", rules_player.get_pos_x(), 3)
	_check("stucked multi first amount", int(rules_player.get_effect("stucked").get("amount", 0)), 1)
	rules.handle_input("Left")
	_check("stucked multi second drain no move", rules_player.get_pos_x(), 3)
	_check("stucked multi removed", rules_player.has_effect("stucked"), false)
	rules.handle_input("Right")
	_check("stucked multi resumes", rules_player.get_pos_x(), 4)

	# ----- Puddle slide defers final-tile effects until animation ends -----
	# Normal movement keeps resolving its turn synchronously.
	var normal_board := _new_board(5)
	var normal_player := _new_character(10)
	normal_player.set_pos_x(0)
	normal_player.set_pos_y(0)
	var normal_vision := RecordingVisionBoardCtrl.new()
	var normal_fake := FakeRulesManager.new()
	normal_fake.player = normal_player
	normal_fake.board = normal_board
	normal_fake.board_ctrl = normal_vision
	normal_fake.turn_manager = TurnManager.new()
	var normal_ctrl := CharacterController.new(normal_player, normal_vision, normal_fake)
	add_child(normal_ctrl)
	spawned.append(normal_ctrl)
	normal_fake.char_ctrl = normal_ctrl
	normal_board[1][0].set_hazardtype("cactus")
	var normal_rules := GameRules.new(normal_fake)
	var normal_deferred: bool = normal_rules.handle_input("Right")
	_check("normal move not deferred", normal_deferred, false)
	_check("normal move resolves immediately", normal_player.get_hp(), 9)
	_check("normal move vision immediately", normal_vision.calls, 1)

	# Puddle -> cactus: damage and vision wait for the slide animation.
	var cactus_board := _new_board(5)
	var cactus_player := _new_character(10)
	cactus_player.set_pos_x(0)
	cactus_player.set_pos_y(0)
	var cactus_vision := RecordingVisionBoardCtrl.new()
	var cactus_fake := FakeRulesManager.new()
	cactus_fake.player = cactus_player
	cactus_fake.board = cactus_board
	cactus_fake.board_ctrl = cactus_vision
	cactus_fake.turn_manager = TurnManager.new()
	var cactus_ctrl := CharacterController.new(cactus_player, cactus_vision, cactus_fake)
	add_child(cactus_ctrl)
	spawned.append(cactus_ctrl)
	cactus_fake.char_ctrl = cactus_ctrl
	cactus_board[1][0].set_obstacletype("puddle")
	cactus_board[2][0].set_hazardtype("cactus")
	var cactus_rules := GameRules.new(cactus_fake)
	var cactus_deferred: bool = cactus_rules.handle_input("Right")
	_check("puddle slide deferred", cactus_deferred, true)
	_check("puddle deferred flag set", cactus_rules.has_deferred_tile_resolution(), true)
	_check("puddle slide lands logically", Vector2i(cactus_player.get_pos_x(), cactus_player.get_pos_y()), Vector2i(2, 0))
	_check("puddle slide no damage while animating", cactus_player.get_hp(), 10)
	_check("puddle slide no vision while animating", cactus_vision.calls, 0)
	cactus_rules.finish_deferred_tile_resolution()
	_check("puddle cactus damage on landing", cactus_player.get_hp(), 9)
	_check("puddle vision on landing", cactus_vision.calls, 1)
	_check("puddle vision at final tile", cactus_vision.positions[0], Vector2i(2, 0))
	_check("puddle deferred flag cleared", cactus_rules.has_deferred_tile_resolution(), false)
	cactus_rules.finish_deferred_tile_resolution()
	_check("puddle finish is idempotent", cactus_player.get_hp(), 9)
	_check("puddle finish vision once", cactus_vision.calls, 1)

	# Puddle -> mine: the mine stays intact and lethal damage waits too.
	var puddle_mine_board := _new_board(5)
	var puddle_mine_player := _new_character(10)
	puddle_mine_player.set_pos_x(0)
	puddle_mine_player.set_pos_y(0)
	var puddle_mine_vision := RecordingVisionBoardCtrl.new()
	var puddle_mine_fake := FakeRulesManager.new()
	puddle_mine_fake.player = puddle_mine_player
	puddle_mine_fake.board = puddle_mine_board
	puddle_mine_fake.board_ctrl = puddle_mine_vision
	puddle_mine_fake.turn_manager = TurnManager.new()
	var puddle_mine_ctrl := CharacterController.new(puddle_mine_player, puddle_mine_vision, puddle_mine_fake)
	add_child(puddle_mine_ctrl)
	spawned.append(puddle_mine_ctrl)
	puddle_mine_fake.char_ctrl = puddle_mine_ctrl
	puddle_mine_board[1][0].set_obstacletype("puddle")
	puddle_mine_board[2][0].set_hazardtype("mine")
	var puddle_mine_rules := GameRules.new(puddle_mine_fake)
	_check("puddle mine deferred", puddle_mine_rules.handle_input("Right"), true)
	_check("puddle mine alive while animating", puddle_mine_player.is_alive(), true)
	_check("puddle mine still intact while animating", puddle_mine_board[2][0].get_hazardtype(), "mine")
	_check("puddle mine no vision while animating", puddle_mine_vision.calls, 0)
	puddle_mine_rules.finish_deferred_tile_resolution()
	_check("puddle mine kills on landing", puddle_mine_player.is_alive(), false)
	_check("puddle mine destroyed on landing", puddle_mine_board[2][0].get_hazardtype(), "none")
	_check("puddle mine vision on landing", puddle_mine_vision.calls, 1)

	# Ice Puddle slides also defer their final-tile resolution.
	var ice_board := _new_board(5)
	var ice_player := _new_character(10)
	ice_player.set_pos_x(0)
	ice_player.set_pos_y(0)
	var ice_vision := RecordingVisionBoardCtrl.new()
	var ice_fake := FakeRulesManager.new()
	ice_fake.player = ice_player
	ice_fake.board = ice_board
	ice_fake.board_ctrl = ice_vision
	ice_fake.turn_manager = TurnManager.new()
	var ice_ctrl := CharacterController.new(ice_player, ice_vision, ice_fake)
	add_child(ice_ctrl)
	spawned.append(ice_ctrl)
	ice_fake.char_ctrl = ice_ctrl
	ice_board[1][0].set_obstacletype("ice_puddle")
	ice_board[3][0].set_hazardtype("cactus")
	var ice_rules := GameRules.new(ice_fake)
	_check("ice puddle slide deferred", ice_rules.handle_input("Right"), true)
	_check("ice puddle slide logical end", Vector2i(ice_player.get_pos_x(), ice_player.get_pos_y()), Vector2i(3, 0))
	_check("ice puddle no damage while animating", ice_player.get_hp(), 10)
	ice_rules.finish_deferred_tile_resolution()
	_check("ice puddle cactus damage on landing", ice_player.get_hp(), 9)
	_check("ice puddle vision on landing", ice_vision.calls, 1)

	for node in spawned:
		if is_instance_valid(node):
			node.free()


# ======================= PUDDLE ANIMATION WAIT =======================

func _test_puddle_animation() -> void:
	var layer := FakeAnimationTileLayer.new()
	add_child(layer)
	layer.texture = load("res://assets/hud/game/charactericon/chef.png")
	var board_node := FakeAnimationBoardNode.new()
	board_node.tile_layer = layer
	add_child(board_node)
	var sprite := Sprite2D.new()
	add_child(sprite)
	var animator := CharacterAnimator.new()
	add_child(animator)
	animator.setup(sprite, board_node)

	_check("puddle animator constant", CharacterAnimator.PUDDLE_WAIT, 0.20)
	var step_times: Array = []
	var step_positions: Array = []
	var finished: Array = [0]
	var start_ms: int = Time.get_ticks_msec()
	animator.step_finished.connect(func(world: Vector2) -> void:
		step_times.append(Time.get_ticks_msec() - start_ms)
		step_positions.append(world)
	)
	animator.animation_finished.connect(func(_world: Vector2) -> void:
		finished[0] += 1
	)

	animator.animate_path(Vector2i(0, 0), [Vector2i(1, 0), Vector2i(2, 0)], {0: true})
	_check("puddle animation starts", animator.is_animating, true)
	_check("puddle animation hides static", layer.hide_static_player, true)
	_check("puddle animation sprite visible", sprite.visible, true)

	await get_tree().create_timer(0.35).timeout
	_check("puddle first visible step emitted", step_times.size(), 1)
	_check("puddle still waiting after first step", animator.is_animating, true)
	_check("puddle sprite waits on puddle tile", sprite.global_position.is_equal_approx(layer.get_player_visual_transform(Vector2i(1, 0))["position"]), true)

	await get_tree().create_timer(0.50).timeout
	_check("puddle second visible step emitted", step_times.size(), 2)
	_check("puddle animation finished", animator.is_animating, false)
	_check("puddle animation emitted finished", finished[0], 1)
	_check("puddle static player restored", layer.hide_static_player, false)
	_check("puddle animation dirties start sector", layer.dirty_cells.has(Vector2i(0, 0)), true)
	_check("puddle animation dirties end sector", layer.dirty_cells.has(Vector2i(2, 0)), true)
	_check("puddle sprite hidden after finish", sprite.visible, false)
	if step_times.size() >= 2:
		_check("puddle waited about 0.20 seconds", step_times[1] - step_times[0] >= 300, true)
	if step_positions.size() >= 2:
		_check("puddle first step world", step_positions[0], layer.get_player_visual_transform(Vector2i(1, 0))["position"])
		_check("puddle second step world", step_positions[1], layer.get_player_visual_transform(Vector2i(2, 0))["position"])

	animator.free()
	sprite.free()
	board_node.free()
	layer.free()


# ======================= DESERT HAZARDS / SPIKES =======================

func _seed_with_rand_between(low: float, high: float) -> int:
	for s in range(1, 10000):
		seed(s)
		var r: float = randf()
		if r > low and r <= high:
			seed(s)
			return s
	seed(1)
	return 1


func _reset_test_actor(player: CharacterModel, hp: int = 10, at: Vector2i = Vector2i(1, 1)) -> void:
	player.clear_effects()
	player.inventory.clear()
	player.set_broken_hp(0)
	player.set_ap(0)
	player.set_sp(0)
	player.set_damage_taken(0)
	player.set_alive(true)
	player.set_hp(hp)
	player.set_pos_x(at.x)
	player.set_pos_y(at.y)
	player.set_damage_flash(false)
	player.set_criticized(false)


func _test_desert_hazards() -> void:
	var spawned: Array = []

	# ----- Marked hazards are unhideable and revealed by vision -----
	var mark_tile := TileModel.new()
	mark_tile.set_hide(true)
	mark_tile.set_marked(true)
	_check("marked tile unhideable", mark_tile.is_unhideable(), true)
	_check("marked tile visible", mark_tile.is_hide(), false)
	var vision_board := _new_board(5)
	var vision_player := _new_character(10)
	vision_player.set_vision(2)
	vision_player.set_pos_x(1)
	vision_player.set_pos_y(1)
	vision_board[2][1].set_hazardtype("mine")
	vision_board[2][1].set_marked(true)
	vision_board[2][1].set_hide(true)
	var vision_ctrl = BoardController.new(vision_player)
	vision_ctrl.update_vision_around_player(vision_board, vision_player)
	_check("marked hazard stays visible after vision", vision_board[2][1].is_hide(), false)

	var regen_player := _new_character(10)
	regen_player.set_flags(0)
	regen_player.inventory.clear()
	var regen_ctrl = BoardController.new(regen_player)
	regen_ctrl.set_zone("desert")
	var regen_board := _new_board(5)
	regen_board[0][0].set_hazardtype("mine")
	regen_board[0][0].set_flagged(true)
	regen_ctrl.regenerate_hazards(regen_board, 0, 1, 5)
	_check("regenerated marked hazard stays", regen_board[0][0].is_marked(), true)
	_check("regenerated marked hazard unhideable", regen_board[0][0].is_unhideable(), true)
	_check("regenerated marked flag consumed", regen_board[0][0].is_flagged(), false)

	# ----- Nest opens when stepped and marked nests use marked art -----
	var renderer = load("res://scripts/views/TileRenderer.gd").new()
	var nest_tile := TileModel.new()
	nest_tile.set_hazardtype("nest")
	_check("nest base sprite", renderer.get_hazard_sprite_name(nest_tile), "nest")
	nest_tile.set_marked(true)
	_check("marked nest sprite", renderer.get_hazard_sprite_name(nest_tile), "nest_marked")
	nest_tile.set_jumpflagged(true)
	_check("marked jump nest sprite", renderer.get_hazard_sprite_name(nest_tile), "nest_jumpmarked")
	nest_tile.set_jumpflagged(false)
	nest_tile.set_marked(false)
	nest_tile.set_unhideable(false)
	nest_tile.set_hazardtype("nest_open")
	_check("open nest sprite", renderer.get_hazard_sprite_name(nest_tile), "nest_open")
	renderer.free()

	var scenario: Array = _make_movement_scenario(5, spawned)
	var board: Array = scenario[0]
	var player: CharacterModel = scenario[1]
	var ctrl: CharacterController = scenario[2]
	var fake: FakeGameManager = scenario[3]
	player.set_pos_x(1)
	player.set_pos_y(1)
	var nest_step_tile: TileModel = board[1][1]
	nest_step_tile.set_hazardtype("nest")
	nest_step_tile.set_marked(true)
	nest_step_tile.set_jumpflagged(true)
	ctrl.verify_tile(board)
	_check("stepped marked nest opens", nest_step_tile.get_hazardtype(), "nest_open")
	_check("opened nest clears marked", nest_step_tile.is_marked(), false)
	_check("opened nest clears jumpflag", nest_step_tile.is_jumpflagged(), false)
	_check("opened nest clears unhideable", nest_step_tile.is_unhideable(), false)
	_check("fresh nest criticizes", player.is_criticized(), true)

	# ----- Quicksand adds stucked when stepping onto it -----
	player = _new_character(10)
	player.set_pos_x(1)
	player.set_pos_y(1)
	board = _new_board(5)
	board[2][1].set_obstacletype("quicksand")
	ctrl = CharacterController.new(player, null, FakeGameManager.new())
	add_child(ctrl)
	spawned.append(ctrl)
	ctrl.move_character("Right", board)
	_check("quicksand step lands", player.get_pos_x(), 2)
	_check("quicksand step applies stucked", player.has_effect("stucked"), true)
	_check("quicksand step amount", int(player.get_effect("stucked").get("amount", 0)), 1)

	# ----- Cactus: 15% bleeding, 7% Fortune, 0% Protection -----
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_pos_x(1)
	player.set_pos_y(1)
	board[1][1].set_hazardtype("cactus")
	var mid_cactus_seed: int = _seed_with_rand_between(0.08, 0.15)
	var low_cactus_seed: int = _seed_with_rand_between(0.01, 0.07)

	_reset_test_actor(player)
	seed(mid_cactus_seed)
	ctrl.verify_tile(board)
	_check("cactus direct hp damage", player.get_hp(), 9)
	_check("cactus base bleeding", player.has_effect("bleeding"), true)
	_check("cactus bleeding broken heart", player.get_broken_hp(), 1)
	_check("cactus bleeding keeps limithp", player.limithp, 10)

	_reset_test_actor(player)
	player.inventory.append("fortune")
	seed(mid_cactus_seed)
	ctrl.verify_tile(board)
	_check("cactus fortune lowers chance", player.get_hp(), 9)
	_check("cactus fortune miss no bleeding", player.has_effect("bleeding"), false)
	_check("cactus fortune miss no broken heart", player.get_broken_hp(), 0)

	_reset_test_actor(player)
	player.inventory.append("fortune")
	seed(low_cactus_seed)
	ctrl.verify_tile(board)
	_check("cactus fortune hit bleeding", player.has_effect("bleeding"), true)
	_check("cactus fortune hit broken heart", player.get_broken_hp(), 1)

	_reset_test_actor(player)
	player.inventory.append("protection")
	seed(low_cactus_seed)
	ctrl.verify_tile(board)
	_check("cactus protection still damages", player.get_hp(), 9)
	_check("cactus protection prevents bleeding", player.has_effect("bleeding"), false)

	_reset_test_actor(player)
	player.set_sp(1)
	seed(low_cactus_seed)
	ctrl.verify_tile(board)
	_check("cactus sp absorbs damage", player.get_hp(), 10)
	_check("cactus sp spent", player.get_sp(), 0)
	_check("cactus sp absorb no bleeding", player.has_effect("bleeding"), false)

	_reset_test_actor(player)
	player.set_ap(1)
	seed(low_cactus_seed)
	ctrl.verify_tile(board)
	_check("cactus ap absorbs damage", player.get_hp(), 10)
	_check("cactus ap spent", player.get_ap(), 0)
	_check("cactus ap absorb no bleeding", player.has_effect("bleeding"), false)

	# ----- Armoredtus: SP bypass, AP blocks, 50% poison (25% Fortune) -----
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_pos_x(1)
	player.set_pos_y(1)
	var armored_tile: TileModel = board[1][1]
	armored_tile.set_hazardtype("armoredtus")
	var mid_armored_seed: int = _seed_with_rand_between(0.26, 0.50)
	var low_armored_seed: int = _seed_with_rand_between(0.01, 0.25)
	var high_armored_seed: int = _seed_with_rand_between(0.51, 0.99)

	_reset_test_actor(player)
	seed(mid_armored_seed)
	ctrl.verify_tile(board)
	_check("armoredtus direct hp damage", player.get_hp(), 9)
	_check("armoredtus base poison", player.has_effect("poisoned"), true)
	_check("armoredtus keeps hazard", armored_tile.get_hazardtype(), "armoredtus")

	_reset_test_actor(player)
	seed(high_armored_seed)
	ctrl.verify_tile(board)
	_check("armoredtus miss still damages", player.get_hp(), 9)
	_check("armoredtus miss no poison", player.has_effect("poisoned"), false)

	_reset_test_actor(player)
	player.set_ap(1)
	seed(low_armored_seed)
	ctrl.verify_tile(board)
	_check("armoredtus ap absorbs", player.get_hp(), 10)
	_check("armoredtus ap spent", player.get_ap(), 0)
	_check("armoredtus ap no poison", player.has_effect("poisoned"), false)

	_reset_test_actor(player)
	player.set_sp(1)
	seed(low_armored_seed)
	ctrl.verify_tile(board)
	_check("armoredtus bypasses sp hp", player.get_hp(), 9)
	_check("armoredtus bypasses sp keeps sp", player.get_sp(), 1)
	_check("armoredtus bypasses sp poisons", player.has_effect("poisoned"), true)

	_reset_test_actor(player)
	player.inventory.append("fortune")
	seed(mid_armored_seed)
	ctrl.verify_tile(board)
	_check("armoredtus fortune lowers chance", player.get_hp(), 9)
	_check("armoredtus fortune miss no poison", player.has_effect("poisoned"), false)

	_reset_test_actor(player)
	player.inventory.append("fortune")
	seed(low_armored_seed)
	ctrl.verify_tile(board)
	_check("armoredtus fortune hit poison", player.has_effect("poisoned"), true)

	_reset_test_actor(player)
	player.inventory.append("protection")
	seed(low_armored_seed)
	ctrl.verify_tile(board)
	_check("armoredtus protection still damages", player.get_hp(), 9)
	_check("armoredtus protection no poison", player.has_effect("poisoned"), false)

	# ----- Barrel (was radioactive): toxic radius + 30% poison -----
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_pos_x(1)
	player.set_pos_y(1)
	board[1][1].set_hazardtype("barrel")
	var mid_barrel_seed: int = _seed_with_rand_between(0.16, 0.30)
	var low_barrel_seed: int = _seed_with_rand_between(0.01, 0.15)

	_reset_test_actor(player)
	seed(mid_barrel_seed)
	ctrl.verify_tile(board)
	_check("barrel direct hp damage", player.get_hp(), 9)
	_check("barrel base poison", player.has_effect("poisoned"), true)
	_check("barrel poison duration", player.get_effect_time("poisoned"), 20.0)

	_reset_test_actor(player)
	player.inventory.append("fortune")
	seed(mid_barrel_seed)
	ctrl.verify_tile(board)
	_check("barrel fortune lowers chance", player.get_hp(), 9)
	_check("barrel fortune miss no poison", player.has_effect("poisoned"), false)

	_reset_test_actor(player)
	player.inventory.append("fortune")
	seed(low_barrel_seed)
	ctrl.verify_tile(board)
	_check("barrel fortune hit poison", player.has_effect("poisoned"), true)

	_reset_test_actor(player)
	player.inventory.append("protection")
	seed(low_barrel_seed)
	ctrl.verify_tile(board)
	_check("barrel protection still damages", player.get_hp(), 9)
	_check("barrel protection prevents poison", player.has_effect("poisoned"), false)

	_reset_test_actor(player)
	player.set_ap(1)
	seed(low_barrel_seed)
	ctrl.verify_tile(board)
	_check("barrel ap absorbs", player.get_hp(), 10)
	_check("barrel ap no poison", player.has_effect("poisoned"), false)
	_check("barrel ap spent", player.get_ap(), 0)

	_reset_test_actor(player)
	player.set_sp(1)
	seed(low_barrel_seed)
	ctrl.verify_tile(board)
	_check("barrel sp absorbs", player.get_hp(), 10)
	_check("barrel sp no poison", player.has_effect("poisoned"), false)
	_check("barrel sp spent", player.get_sp(), 0)

	# Toxic radius tile (damageratio) poisons on direct HP damage.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_pos_x(1)
	player.set_pos_y(1)
	board[1][1].set_damageratio(true)
	_reset_test_actor(player)
	seed(mid_barrel_seed)
	ctrl.verify_tile(board)
	_check("toxic radius direct hp damage", player.get_hp(), 9)
	_check("toxic radius poison", player.has_effect("poisoned"), true)
	_reset_test_actor(player)
	player.set_sp(1)
	seed(low_barrel_seed)
	ctrl.verify_tile(board)
	_check("toxic radius sp absorb hp", player.get_hp(), 10)
	_check("toxic radius sp absorb no poison", player.has_effect("poisoned"), false)

	# Barrel hazard track radius includes itself and respects height.
	var radius_board := _new_board(5)
	radius_board[2][2].set_hazardtype("barrel")
	radius_board[2][2].set_tileheight(1)
	radius_board[3][2].set_tileheight(2)
	var radius_ctrl = BoardController.new(_new_character(10))
	radius_ctrl.track_hazard_count(radius_board, 5)
	_check("barrel radius includes self", radius_board[2][2].get_damageratio(), true)
	_check("barrel radius lower neighbor", radius_board[2][3].get_damageratio(), true)
	_check("barrel radius high neighbor blocked", radius_board[3][2].get_damageratio(), false)

	# ----- Spikes ON: penetration none, bleeding 40%/20%/0% -----
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	fake = scenario[3]
	var spike_state := FakeSpikeStateController.new()
	fake.spike_controller = spike_state
	board[2][1].set_obstacletype("spikes")
	var mid_spike_seed: int = _seed_with_rand_between(0.21, 0.40)
	var low_spike_seed: int = _seed_with_rand_between(0.01, 0.20)

	_reset_test_actor(player)
	player.set_ap(1)
	seed(mid_spike_seed)
	ctrl.move_character("Right", board)
	_check("spikes ap absorb lands", player.get_pos_x(), 2)
	_check("spikes ap absorb hp", player.get_hp(), 10)
	_check("spikes ap spent", player.get_ap(), 0)
	_check("spikes ap no bleeding", player.has_effect("bleeding"), false)

	_reset_test_actor(player)
	player.set_sp(1)
	seed(mid_spike_seed)
	ctrl.move_character("Right", board)
	_check("spikes sp absorb lands", player.get_pos_x(), 2)
	_check("spikes sp absorb hp", player.get_hp(), 10)
	_check("spikes sp spent", player.get_sp(), 0)
	_check("spikes sp no bleeding", player.has_effect("bleeding"), false)

	_reset_test_actor(player)
	seed(mid_spike_seed)
	ctrl.move_character("Right", board)
	_check("spikes base direct hp", player.get_hp(), 9)
	_check("spikes base bleeding", player.has_effect("bleeding"), true)
	_check("spikes base broken", player.get_broken_hp(), 1)
	_check("spikes obstacle remains", board[2][1].get_obstacletype(), "spikes")

	_reset_test_actor(player)
	player.inventory.append("fortune")
	seed(mid_spike_seed)
	ctrl.move_character("Right", board)
	_check("spikes fortune miss hp", player.get_hp(), 9)
	_check("spikes fortune miss no bleeding", player.has_effect("bleeding"), false)

	_reset_test_actor(player)
	player.inventory.append("fortune")
	seed(low_spike_seed)
	ctrl.move_character("Right", board)
	_check("spikes fortune hit bleeding", player.has_effect("bleeding"), true)
	_check("spikes fortune hit hp", player.get_hp(), 9)

	_reset_test_actor(player)
	player.inventory.append("protection")
	seed(low_spike_seed)
	ctrl.move_character("Right", board)
	_check("spikes protection still damages", player.get_hp(), 9)
	_check("spikes protection no bleeding", player.has_effect("bleeding"), false)

	# OFF/PREPARED do nothing; stealth passes armed spikes unharmed.
	spike_state.state = "off"
	_reset_test_actor(player)
	seed(mid_spike_seed)
	ctrl.move_character("Right", board)
	_check("spikes off lands", player.get_pos_x(), 2)
	_check("spikes off no damage", player.get_hp(), 10)
	_check("spikes off no bleeding", player.has_effect("bleeding"), false)

	spike_state.state = "prepared"
	_reset_test_actor(player)
	seed(mid_spike_seed)
	ctrl.move_character("Right", board)
	_check("spikes prepared no damage", player.get_hp(), 10)
	_check("spikes prepared no bleeding", player.has_effect("bleeding"), false)

	spike_state.state = "on"
	_reset_test_actor(player)
	player.inventory.append("stealth")
	seed(mid_spike_seed)
	ctrl.move_character("Right", board)
	_check("spikes stealth lands", player.get_pos_x(), 2)
	_check("spikes stealth no damage", player.get_hp(), 10)
	_check("spikes stealth no bleeding", player.has_effect("bleeding"), false)

	# Damage flash timers from the direct hits fire before cleanup.
	await get_tree().create_timer(0.25).timeout
	for node in spawned:
		if is_instance_valid(node):
			node.free()


# ======================= BLEEDING / POISON MODEL =======================

func _test_poison_and_bleeding() -> void:
	# Bleeding breaks hearts without touching the original limit.
	var p := CharacterModel.new()
	p.set_limit_hp(10)
	p.set_hp(10)
	_check("bleeding applies", p.apply_bleeding(), true)
	_check("bleeding keeps limithp", p.limithp, 10)
	_check("bleeding increments broken", p.get_broken_hp(), 1)
	_check("bleeding effective limit", p.get_limit_hp(), 9)
	_check("bleeding clamps hp", p.get_hp(), 9)
	_check("bleeding effect present", p.has_effect("bleeding"), true)
	_check("bleeding effect amount", int(p.get_effect("bleeding").get("amount", 0)), 1)

	for i in range(8):
		p.apply_bleeding()
	_check("bleeding leaves last heart", p.get_broken_hp(), 9)
	_check("bleeding effective limit one", p.get_limit_hp(), 1)
	_check("bleeding cannot break last heart", p.apply_bleeding(), false)
	_check("last heart limithp intact", p.limithp, 10)
	_check("broken hearts alias getter", p.get_broken_hearts(), 9)
	p.set_broken_hearts(2)
	_check("broken hearts alias setter", p.get_broken_hp(), 2)
	_check("hearts effective limit after heal later", p.get_limit_hp(), 8)
	p.set_hp(5)
	p.increment_hp(10)
	_check("broken hearts cap increment heal", p.get_hp(), 8)
	p.set_hp(99)
	_check("broken hearts cap set heal", p.get_hp(), 8)
	p.inventory = ["trifecta"]
	_check("trifecta adds to broken limit", p.get_limit_hp(), 9)
	p.increment_hp(10)
	_check("trifecta heal cap", p.get_hp(), 9)
	p.inventory = []
	p.set_broken_hp(4)
	p.set_limit_hp(3)
	_check("limit shrink clamps broken", p.get_broken_hp(), 3)
	_check("limit shrink keeps limithp", p.limithp, 3)

	# Poison: 20s, 1 HP every 5s, never below 1, blocks heals.
	var q := CharacterModel.new()
	q.set_limit_hp(10)
	q.set_hp(3)
	q.apply_poisoned()
	_check("poisoned applied", q.has_effect("poisoned"), true)
	_check("poisoned default duration", q.get_effect_time("poisoned"), 20.0)
	_check("poisoned partial tick no damage", q.tick_effects(4.9), false)
	_check("poisoned hp before tick", q.get_hp(), 3)
	_check("poisoned first tick hp", q.tick_effects(0.1), false)
	_check("poisoned first tick reaches 2", q.get_hp(), 2)
	q.set_hp(9)
	_check("poisoned blocks set heal", q.get_hp(), 2)
	q.increment_hp(1)
	_check("poisoned blocks increment heal", q.get_hp(), 2)
	q.set_hp(1)
	_check("poisoned allows hp loss", q.get_hp(), 1)
	q.increment_hp(1)
	_check("poisoned blocks heal at one", q.get_hp(), 1)
	q.tick_effects(5.0)
	_check("poisoned never drops below one", q.get_hp(), 1)
	q.tick_effects(10.0)
	_check("poisoned expires after 20s", q.has_effect("poisoned"), false)
	_check("poison expiry returns changed", q.tick_effects(0.0), false)
	q.set_hp(5)
	_check("heal works after poison ends", q.get_hp(), 5)
	q.increment_hp(2)
	_check("increment works after poison ends", q.get_hp(), 7)

	# Reapplying poison refreshes its timer and tick accumulator.
	var r := CharacterModel.new()
	r.set_limit_hp(10)
	r.set_hp(10)
	r.apply_poisoned()
	r.tick_effects(4.0)
	_check("poison accum no damage yet", r.get_hp(), 10)
	r.apply_poisoned()
	_check("poison refresh duration", r.get_effect_time("poisoned"), 20.0)
	r.tick_effects(1.0)
	_check("poison refresh resets tick", r.get_hp(), 10)
	r.tick_effects(4.0)
	_check("poison ticks after refreshed five", r.get_hp(), 9)


# ======================= FROZEN / STALAGMITE =======================

func _test_frozen_and_stalagmite() -> void:
	var spawned: Array = []

	# ----- Frozen accumulation model -----
	var m := CharacterModel.new()
	m.set_limit_hp(10)
	m.set_hp(10)
	_check("frozen starts at 0", m.get_frozen_percent(), 0)
	_check("frozen not active at 0", m.is_frozen(), false)
	_check("frozen 25 not full", m.add_frozen(25), false)
	_check("frozen percent 25", m.get_frozen_percent(), 25)
	_check("frozen 50 not full", m.add_frozen(25), false)
	_check("frozen 75 not full", m.add_frozen(25), false)
	_check("frozen percent 75", m.get_frozen_percent(), 75)
	_check("frozen reaches 100", m.add_frozen(25), true)
	_check("frozen percent 100", m.get_frozen_percent(), 100)
	_check("frozen active at 100", m.is_frozen(), true)
	_check("frozen stays clamped 100", m.add_frozen(25), false)
	_check("frozen percent still 100", m.get_frozen_percent(), 100)
	_check("frozen lasts without heat", m.tick_frozen_heat(10.0, false), false)
	_check("frozen percent unchanged without heat", m.get_frozen_percent(), 100)
	_check("frozen thaws 5% per second near heat", m.tick_frozen_heat(1.0, true), true)
	_check("frozen percent 95 after 1s heat", m.get_frozen_percent(), 95)
	m.tick_frozen_heat(25.0, true)
	_check("frozen thaws completely", m.has_effect("frozen"), false)
	_check("frozen percent 0 after thaw", m.get_frozen_percent(), 0)

	# ----- Stalagmite: cactus-like damage + frozen buildup -----
	var scenario: Array = _make_movement_scenario(5, spawned)
	var board: Array = scenario[0]
	var player: CharacterModel = scenario[1]
	var ctrl: CharacterController = scenario[2]
	player.set_pos_x(1)
	player.set_pos_y(1)
	board[1][1].set_hazardtype("stalagmite")
	_check("stalagmite definition amount", int(BoardController.get_hazard_definition("stalagmite").get("effect_amount", 0)), 25)

	_reset_test_actor(player)
	ctrl.verify_tile(board)
	_check("stalagmite direct hp -1", player.get_hp(), 9)
	_check("stalagmite gives 25 frozen", player.get_frozen_percent(), 25)
	_check("stalagmite does not bleed", player.has_effect("bleeding"), false)

	_reset_test_actor(player)
	player.set_ap(1)
	ctrl.verify_tile(board)
	_check("stalagmite ap absorbs hp", player.get_hp(), 10)
	_check("stalagmite ap spent", player.get_ap(), 0)
	_check("stalagmite ap still freezes", player.get_frozen_percent(), 25)

	_reset_test_actor(player)
	player.set_sp(1)
	ctrl.verify_tile(board)
	_check("stalagmite sp absorbs hp", player.get_hp(), 10)
	_check("stalagmite sp spent", player.get_sp(), 0)
	_check("stalagmite sp still freezes", player.get_frozen_percent(), 25)

	# Four hits reach 100% and apply one stucked turn only then.
	_reset_test_actor(player)
	ctrl.verify_tile(board)
	_check("stalagmite hit 1 frozen 25", player.get_frozen_percent(), 25)
	_check("stalagmite hit 1 no stucked", player.has_effect("stucked"), false)
	ctrl.verify_tile(board)
	_check("stalagmite hit 2 frozen 50", player.get_frozen_percent(), 50)
	_check("stalagmite hit 2 no stucked", player.has_effect("stucked"), false)
	ctrl.verify_tile(board)
	_check("stalagmite hit 3 frozen 75", player.get_frozen_percent(), 75)
	_check("stalagmite hit 3 no stucked", player.has_effect("stucked"), false)
	ctrl.verify_tile(board)
	_check("stalagmite hit 4 frozen 100", player.get_frozen_percent(), 100)
	_check("stalagmite 100 applies stucked", player.has_effect("stucked"), true)
	_check("stalagmite 100 stucked one turn", int(player.get_effect("stucked").get("amount", 0)), 1)
	player.remove_effect("stucked")
	ctrl.verify_tile(board)
	_check("stalagmite already 100 keeps frozen", player.get_frozen_percent(), 100)
	_check("stalagmite already 100 no new stucked", player.has_effect("stucked"), false)

	# Marked Chef / marked Protection ignore the stalagmite entirely.
	_reset_test_actor(player)
	player.set_ability_id(1)
	board[1][1].set_marked(true)
	ctrl.verify_tile(board)
	_check("stalagmite marked chef no damage", player.get_hp(), 10)
	_check("stalagmite marked chef no frozen", player.get_frozen_percent(), 0)
	board[1][1].set_marked(false)
	player.set_ability_id(0)

	# ----- Frozen 100% slides one extra step per move (puddle effect) -----
	scenario = _make_movement_scenario(7, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.add_frozen(100)
	ctrl.move_character("Right", board)
	_check("frozen 100 slides two tiles", player.get_pos_x(), 2)
	_check("frozen 100 slide y unchanged", player.get_pos_y(), 0)
	var slide_path: Array = ctrl.get_last_move_path()
	_check("frozen 100 slide path size", slide_path.size(), 2)
	_check("frozen 100 slide path first", slide_path[0], Vector2i(1, 0))
	_check("frozen 100 slide path second", slide_path[1], Vector2i(2, 0))
	_check("frozen 100 slide applies stucked", player.has_effect("stucked"), true)
	_check("frozen 100 slide stucked one turn", int(player.get_effect("stucked").get("amount", 0)), 1)

	# Every frozen puddle-like step applies stucked again.
	player.remove_effect("stucked")
	ctrl.move_character("Right", board)
	_check("frozen 100 second slide lands", player.get_pos_x(), 4)
	_check("frozen 100 second slide stucked", player.has_effect("stucked"), true)
	_check("frozen 100 second slide stucked one turn", int(player.get_effect("stucked").get("amount", 0)), 1)

	scenario = _make_movement_scenario(7, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.add_frozen(75)
	ctrl.move_character("Right", board)
	_check("frozen 75 does not slide", player.get_pos_x(), 1)
	_check("frozen 75 does not apply stucked", player.has_effect("stucked"), false)

	# ----- Heat sources and heat detection -----
	var game_script = load("res://scripts/interface/game/Game.gd")
	var heat_board := _new_board(5)
	var heat_player := _new_character(10)
	heat_player.set_pos_x(2)
	heat_player.set_pos_y(2)
	_check("no nearby heat initially", game_script.has_nearby_heat(heat_board, heat_player), false)
	heat_board[2][3].set_heat(true)
	_check("cardinal heat tile detected", game_script.has_nearby_heat(heat_board, heat_player), true)
	heat_board[2][3].set_heat(false)
	heat_board[3][3].set_heat(true)
	_check("diagonal heat tile ignored", game_script.has_nearby_heat(heat_board, heat_player), false)
	heat_board[3][3].set_heat(false)
	heat_board[2][2].set_obstacletype("fireplace")
	_check("fireplace tile detected as heat", game_script.has_nearby_heat(heat_board, heat_player), true)

	# ----- HUD frozen hearts, shader uniform -----
	var hud_scene = load("res://scenes/game/HUD.tscn")
	var hud = hud_scene.instantiate()
	add_child(hud)
	_check("hud frozen heart texture", hud._tex_frozen_health != null, true)
	var frozen_player := CharacterModel.new()
	frozen_player.set_limit_hp(5)
	frozen_player.set_limit_ap(5)
	frozen_player.set_limit_sp(5)
	frozen_player.set_hp(3)
	frozen_player.apply_bleeding()
	frozen_player.add_frozen(75)
	hud._update_health(frozen_player)
	_check("hud frozen 75 keeps normal hearts", _row_icon_path(hud.hearts_row, 0).ends_with("/health.png"), true)
	frozen_player.add_frozen(25)
	hud._update_health(frozen_player)
	_check("hud frozen 100 heart count", hud.hearts_row.get_child_count(), 5)
	for i in range(3):
		_check("hud frozen 100 filled slot %d" % i, _row_icon_path(hud.hearts_row, i).ends_with("/frozenhealth.png"), true)
	_check("hud frozen 100 empty slot stays empty", _row_icon_path(hud.hearts_row, 3).ends_with("/emptyhealth.png"), true)
	_check("hud frozen 100 broken slot stays broken", _row_icon_path(hud.hearts_row, 4).ends_with("/brokenhealth.png"), true)

	# Frozen effect icon shows the circular timer wedge with the
	# remaining percentage until 100%.
	var ring_player := CharacterModel.new()
	ring_player.set_limit_hp(5)
	ring_player.set_hp(5)
	ring_player.add_frozen(25)
	hud._update_effects(ring_player)
	var frozen_icon = hud._effect_icons.get("frozen")
	_check("frozen icon exists", frozen_icon != null, true)
	if frozen_icon != null:
		_check("frozen icon has timer ring", frozen_icon._has_timer, true)
		# Reversed ring: the dark cover shrinks as frozen rises, so the
		# uncovered fraction equals the frozen percentage.
		_check("frozen icon ring uncovered 25", frozen_icon._remaining, 0.25)
	ring_player.add_frozen(25)
	hud._update_effects(ring_player)
	if frozen_icon != null:
		_check("frozen icon ring uncovered 50", frozen_icon._remaining, 0.5)
	ring_player.add_frozen(50)
	hud._update_effects(ring_player)
	if frozen_icon != null:
		_check("frozen icon ring fully lit at 100", frozen_icon._remaining, 1.0)
	var dark_icon = load("res://scripts/interface/game/EffectIcon.gd").new()
	dark_icon.setup("frozen", null, true)
	dark_icon.set_progress(0.0)
	_check("frozen icon ring fully dark at 0", dark_icon._remaining, 0.0)
	_check("frozen icon ring timer enabled at 0", dark_icon._has_timer, true)
	dark_icon.free()
	hud.free()

	var fx_script = load("res://scripts/interface/game/DamageEffects.gd")
	var fx = fx_script.new()
	add_child(fx)
	fx.set_frozen_amount(0.5)
	_check("frozen shader uniform set", float(fx._mat.get_shader_parameter("frozen_amount")), 0.5)
	_check("frozen shader overlay visible", fx._rect.visible, true)
	fx.set_frozen_amount(0.0)
	_check("frozen shader uniform cleared", float(fx._mat.get_shader_parameter("frozen_amount")), 0.0)
	_check("frozen shader overlay hidden at 0", fx._rect.visible, false)
	fx.free()
	var shader_text: String = FileAccess.get_file_as_string("res://shaders/damage_effects.gdshader")
	_check("frozen shader caps closure at 40%", shader_text.contains("frozen_amount * 0.4"), true)
	_check("frozen shader uses rounded radial margin", shader_text.contains("length(fq)"), true)

	# Damage flash timers fire before cleanup.
	await get_tree().create_timer(0.25).timeout
	for node in spawned:
		if is_instance_valid(node):
			node.free()


# ======================= NITROGEN BARREL =======================

func _test_nitrogen_barrel() -> void:
	var spawned: Array = []
	var scenario: Array = _make_movement_scenario(5, spawned)
	var board: Array = scenario[0]
	var player: CharacterModel = scenario[1]
	var ctrl: CharacterController = scenario[2]
	player.set_pos_x(1)
	player.set_pos_y(1)
	board[1][1].set_hazardtype("nitrogen_barrel")

	var definition: Dictionary = BoardController.get_hazard_definition("nitrogen_barrel")
	_check("nitrogen barrel definition effect", definition.get("effect", ""), "frozen")
	_check("nitrogen barrel definition amount", int(definition.get("effect_amount", 0)), 100)

	# Direct barrel: -1 HP (AP/SP absorb it) and 100% frozen.
	_reset_test_actor(player)
	ctrl.verify_tile(board)
	_check("nitrogen barrel direct hp -1", player.get_hp(), 9)
	_check("nitrogen barrel frozen 100", player.get_frozen_percent(), 100)
	_check("nitrogen barrel stucked", player.has_effect("stucked"), true)
	_check("nitrogen barrel stucked one turn", int(player.get_effect("stucked").get("amount", 0)), 1)
	_check("nitrogen barrel no poison", player.has_effect("poisoned"), false)

	_reset_test_actor(player)
	player.set_ap(1)
	ctrl.verify_tile(board)
	_check("nitrogen barrel ap absorbs hp", player.get_hp(), 10)
	_check("nitrogen barrel ap spent", player.get_ap(), 0)
	_check("nitrogen barrel ap still freezes", player.get_frozen_percent(), 100)

	_reset_test_actor(player)
	player.set_sp(1)
	ctrl.verify_tile(board)
	_check("nitrogen barrel sp absorbs hp", player.get_hp(), 10)
	_check("nitrogen barrel sp spent", player.get_sp(), 0)
	_check("nitrogen barrel sp still freezes", player.get_frozen_percent(), 100)

	# Nitrogen radius tile damages and freezes like the barrel itself.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_pos_x(1)
	player.set_pos_y(1)
	board[1][1].set_damageratio(true)
	board[1][1].set_damageratio_kind("nitrogen")
	_reset_test_actor(player)
	ctrl.verify_tile(board)
	_check("nitrogen radius direct hp damage", player.get_hp(), 9)
	_check("nitrogen radius frozen 100", player.get_frozen_percent(), 100)
	_check("nitrogen radius stucked", player.has_effect("stucked"), true)
	_reset_test_actor(player)
	player.set_sp(1)
	ctrl.verify_tile(board)
	_check("nitrogen radius sp absorbs hp", player.get_hp(), 10)
	_check("nitrogen radius sp spent", player.get_sp(), 0)
	_check("nitrogen radius sp still freezes", player.get_frozen_percent(), 100)

	# Radius tracking includes the barrel tile and respects height.
	var radius_board := _new_board(5)
	radius_board[2][2].set_hazardtype("nitrogen_barrel")
	radius_board[2][2].set_tileheight(1)
	radius_board[3][2].set_tileheight(2)
	var radius_ctrl = BoardController.new(_new_character(10))
	radius_ctrl.track_hazard_count(radius_board, 5)
	_check("nitrogen barrel radius includes self", radius_board[2][2].get_damageratio(), true)
	_check("nitrogen barrel radius self kind", radius_board[2][2].get_damageratio_kind(), "nitrogen")
	_check("nitrogen barrel radius lower neighbor", radius_board[2][3].get_damageratio(), true)
	_check("nitrogen barrel radius neighbor kind", radius_board[2][3].get_damageratio_kind(), "nitrogen")
	_check("nitrogen barrel radius high neighbor blocked", radius_board[3][2].get_damageratio(), false)
	radius_ctrl.reset_hazard_count(radius_board)
	_check("nitrogen barrel reset clears radius", radius_board[2][2].get_damageratio(), false)
	_check("nitrogen barrel reset kind toxic", radius_board[2][2].get_damageratio_kind(), "toxic")

	# Generation applies the nitrogen radius around the placed barrel.
	var gen_ctrl = BoardController.new(_new_character(10))
	gen_ctrl.set_zone("snow")
	gen_ctrl.hazard_types = [
		{"type": "nitrogen_barrel", "family": "barrel", "zone": "snow", "weight": 1.0,
			"min_level": 10, "effect": "frozen", "effect_amount": 100}
	]
	gen_ctrl.set_seed(99)
	var gen_board := _new_board(8)
	gen_ctrl.generate_hazards(gen_board, 1, 10, 8)
	var found_nitrogen: bool = false
	var nitrogen_radius_ok: bool = false
	for i in range(8):
		for j in range(8):
			if gen_board[i][j].get_hazardtype() == "nitrogen_barrel":
				found_nitrogen = true
				nitrogen_radius_ok = gen_board[i][j].get_damageratio() \
					and gen_board[i][j].get_damageratio_kind() == "nitrogen"
	_check("generated nitrogen barrel placed", found_nitrogen, true)
	_check("generated nitrogen barrel radius", nitrogen_radius_ok, true)

	# Tile state setter: disabling the radius clears its kind.
	var tile := TileModel.new()
	tile.set_damageratio_kind("nitrogen")
	tile.set_damageratio(true)
	_check("damageratio keeps kind on enable", tile.get_damageratio_kind(), "nitrogen")
	tile.set_damageratio(false)
	_check("damageratio disable resets kind", tile.get_damageratio_kind(), "toxic")

	for node in spawned:
		if is_instance_valid(node):
			node.free()


# ======================= SNOW SYNERGIES =======================

func _test_snow_synergies() -> void:
	var spawned: Array = []

	# ----- Nitrogen extinguishes a lit fireplace and clears its cross -----
	var board := _new_board(5)
	board[2][2].set_hazardtype("nitrogen_barrel")
	board[2][3].set_obstacletype("fireplace")
	BoardController.apply_fireplace_heat(board, 2, 3)
	_check("synergy fireplace starts lit", board[2][3].get_obstacletype(), "fireplace")
	_check("synergy fireplace starts heated", board[2][3].is_heat(), true)
	var board_ctrl := BoardController.new(_new_character(10))
	board_ctrl.track_hazard_count(board, 5)
	_check("synergy nitrogen turns fireplace off", board[2][3].get_obstacletype(), "fireplace_off")
	for off in BoardController.FIREPLACE_HEAT_OFFSETS:
		var hx: int = 2 + off.x
		var hy: int = 3 + off.y
		if hx >= 0 and hx < 5 and hy >= 0 and hy < 5:
			_check("synergy nitrogen clears cross heat %s" % str(off), board[hx][hy].is_heat(), false)

	# Overlapping lit fireplace keeps the shared tile heated.
	var overlap_board := _new_board(5)
	overlap_board[2][2].set_hazardtype("nitrogen_barrel")
	overlap_board[2][3].set_obstacletype("fireplace")
	overlap_board[2][4].set_obstacletype("fireplace")
	BoardController.apply_fireplace_heat(overlap_board, 2, 3)
	BoardController.apply_fireplace_heat(overlap_board, 2, 4)
	board_ctrl.track_hazard_count(overlap_board, 5)
	_check("synergy overlap fireplace off", overlap_board[2][3].get_obstacletype(), "fireplace_off")
	_check("synergy overlap other fireplace stays lit", overlap_board[2][4].get_obstacletype(), "fireplace")
	_check("synergy overlap shared tile stays heated", overlap_board[2][3].is_heat(), true)
	_check("synergy overlap far tile loses heat", overlap_board[2][2].is_heat(), false)

	# ----- Geyser hotsmoke evaporates puddles and fragile ice -----
	var hot_board := _new_board(5)
	hot_board[2][2].set_hazardtype("geyser")
	hot_board[2][2].set_geyser_state("on")
	hot_board[3][2].set_obstacletype("ice_puddle")
	hot_board[2][3].set_obstacletype("puddle")
	hot_board[1][2].set_obstacletype("fragile_ice")
	hot_board[1][2].set_fragile_ice_strength(2)
	hot_board[3][3].set_obstacletype("ice_spikes")
	var changed: Array = BaseBoardController.apply_geyser_radius(hot_board)
	_check("synergy hotsmoke evaporates ice puddle", hot_board[3][2].get_obstacletype(), "none")
	_check("synergy hotsmoke evaporates puddle", hot_board[2][3].get_obstacletype(), "none")
	_check("synergy hotsmoke fragile ice becomes pit", hot_board[1][2].get_obstacletype(), "pit")
	_check("synergy hotsmoke fragile ice resets strength", hot_board[1][2].get_fragile_ice_strength(), 1)
	_check("synergy hotsmoke keeps ice spikes", hot_board[3][3].get_obstacletype(), "ice_spikes")
	_check("synergy hotsmoke reports evaporated cell", changed.has(Vector2i(3, 2)), true)
	_check("synergy hotsmoke reports pit cell", changed.has(Vector2i(1, 2)), true)
	_check("synergy hotsmoke reports unique cells", changed.size(), 9)

	# ----- Geyser smoke turns ice_puddle into puddle -----
	var boil_board := _new_board(5)
	boil_board[2][2].set_hazardtype("geyser")
	boil_board[2][2].set_geyser_state("boiling")
	boil_board[3][2].set_obstacletype("ice_puddle")
	boil_board[2][3].set_obstacletype("puddle")
	boil_board[1][2].set_obstacletype("fragile_ice")
	BaseBoardController.apply_geyser_radius(boil_board)
	_check("synergy boiling turns ice puddle into puddle", boil_board[3][2].get_obstacletype(), "puddle")
	_check("synergy boiling keeps puddle", boil_board[2][3].get_obstacletype(), "puddle")
	_check("synergy boiling keeps fragile ice", boil_board[1][2].get_obstacletype(), "fragile_ice")

	# GeyserController transitions apply the same synergies live.
	var flow_board := _new_board(5)
	flow_board[2][2].set_hazardtype("geyser")
	flow_board[3][2].set_obstacletype("ice_puddle")
	flow_board[1][2].set_obstacletype("fragile_ice")
	var flow_player := _new_character(10)
	flow_player.set_pos_x(4)
	flow_player.set_pos_y(4)
	var flow_fake := FakeGameManager.new()
	flow_fake.board = flow_board
	flow_fake.player = flow_player
	var flow_ctrl := GeyserController.new(flow_fake)
	flow_ctrl.setup_board(flow_board)
	flow_ctrl.advance(5.0)
	_check("synergy flow boiling turns ice puddle into puddle", flow_board[3][2].get_obstacletype(), "puddle")
	_check("synergy flow boiling keeps fragile ice", flow_board[1][2].get_obstacletype(), "fragile_ice")
	flow_ctrl.advance(10.0)
	_check("synergy flow hotsmoke evaporates puddle", flow_board[3][2].get_obstacletype(), "none")
	_check("synergy flow hotsmoke opens pit", flow_board[1][2].get_obstacletype(), "pit")
	flow_ctrl.shutdown()
	flow_ctrl.free()

	# ----- Nitrogen reinforces fragile ice to 2 steps before breaking -----
	var scenario: Array = _make_movement_scenario(6, spawned)
	var move_board: Array = scenario[0]
	var move_player: CharacterModel = scenario[1]
	var move_ctrl: CharacterController = scenario[2]
	move_board[1][0].set_obstacletype("fragile_ice")
	move_board[2][0].set_hazardtype("nitrogen_barrel")
	var reinforce_ctrl := BoardController.new(move_player)
	reinforce_ctrl.track_hazard_count(move_board, 6)
	_check("synergy nitrogen reinforces fragile ice", move_board[1][0].get_obstacletype(), "fragile_ice")
	_check("synergy nitrogen fragile ice strength 2", move_board[1][0].get_fragile_ice_strength(), 2)
	move_ctrl.move_character("Right", move_board)
	_check("synergy reinforced ice step1 stays", move_board[1][0].get_obstacletype(), "fragile_ice")
	_check("synergy reinforced ice step1 strength 1", move_board[1][0].get_fragile_ice_strength(), 1)
	_check("synergy reinforced ice step1 lands", move_player.get_pos_x(), 1)
	_check("synergy reinforced ice step1 alive", move_player.is_alive(), true)
	move_ctrl.move_character("Left", move_board)
	move_ctrl.move_character("Right", move_board)
	_check("synergy reinforced ice step2 breaks", move_board[1][0].get_obstacletype(), "fragile_ice_broken")
	_check("synergy reinforced ice step2 alive", move_player.is_alive(), true)
	move_ctrl.move_character("Left", move_board)
	move_ctrl.move_character("Right", move_board)
	_check("synergy reinforced ice broken becomes pit", move_board[1][0].get_obstacletype(), "pit")
	_check("synergy reinforced ice pit kills", move_player.is_alive(), false)

	# ----- Heat weakens fragile ice into fragile_ice_broken -----
	var heat_board := _new_board(5)
	heat_board[2][2].set_obstacletype("fireplace")
	heat_board[2][3].set_obstacletype("fragile_ice")
	BoardController.apply_fireplace_heat(heat_board, 2, 2)
	_check("synergy heat breaks fragile ice", heat_board[2][3].get_obstacletype(), "fragile_ice_broken")

	# Fragile ice placed after heat is also weakened by the board pass.
	var late_board := _new_board(5)
	late_board[2][2].set_obstacletype("fireplace")
	BoardController.apply_fireplace_heat(late_board, 2, 2)
	late_board[2][3].set_obstacletype("fragile_ice")
	late_board[2][3].set_fragile_ice_strength(2)
	BaseBoardController.apply_board_synergies(late_board)
	_check("synergy board pass heat breaks fragile ice", late_board[2][3].get_obstacletype(), "fragile_ice_broken")
	_check("synergy board pass broken resets strength", late_board[2][3].get_fragile_ice_strength(), 1)

	# Heat wins over nitrogen reinforcement on the same fragile ice tile.
	var conflict := _new_board(5)
	conflict[2][2].set_obstacletype("fragile_ice")
	conflict[2][2].set_heat(true)
	conflict[2][2].set_damageratio(true)
	conflict[2][2].set_damageratio_kind("nitrogen")
	BaseBoardController.apply_tile_synergies(conflict, 2, 2)
	_check("synergy heat beats nitrogen on fragile ice", conflict[2][2].get_obstacletype(), "fragile_ice_broken")

	# Heat melts stalagmite into a normal puddle and clears hazardcounts -----
	var heat_stal_board := _new_board(5)
	heat_stal_board[2][2].set_hazardtype("stalagmite")
	heat_stal_board[2][2].set_heat(true)
	heat_stal_board[3][2].set_hazardcount(1)
	var heat_stal_changed: Array = BaseBoardController.apply_tile_synergies(heat_stal_board, 2, 2)
	_check("synergy heat melts stalagmite hazard", heat_stal_board[2][2].get_hazardtype(), "none")
	_check("synergy heat melts stalagmite into puddle", heat_stal_board[2][2].get_obstacletype(), "puddle")
	_check("synergy heat stalagmite clears neighbor hazardcount", heat_stal_board[3][2].get_hazardcount(), 0)
	_check("synergy heat stalagmite reports cell", heat_stal_changed.has(Vector2i(2, 2)), true)
	_check("synergy heat stalagmite reports count neighbor", heat_stal_changed.has(Vector2i(3, 2)), true)

	# Fireplace cross melts same-height stalagmite, not one on another height.
	var fire_stal_board := _new_board(5)
	fire_stal_board[2][2].set_obstacletype("fireplace")
	fire_stal_board[2][2].set_tileheight(2)
	fire_stal_board[2][3].set_hazardtype("stalagmite")
	fire_stal_board[2][3].set_tileheight(2)
	fire_stal_board[1][2].set_hazardtype("stalagmite")
	fire_stal_board[1][2].set_tileheight(1)
	BoardController.apply_fireplace_heat(fire_stal_board, 2, 2)
	_check("fireplace heat melts same-height stalagmite", fire_stal_board[2][3].get_hazardtype(), "none")
	_check("fireplace heat stalagmite becomes puddle", fire_stal_board[2][3].get_obstacletype(), "puddle")
	_check("fireplace heat skips different-height stalagmite", fire_stal_board[1][2].get_hazardtype(), "stalagmite")
	_check("fireplace heat different-height stalagmite no puddle", fire_stal_board[1][2].get_obstacletype(), "none")

	# ----- Geyser hotsmoke removes stalagmite without leaving a puddle -----
	var hot_stal_board := _new_board(5)
	hot_stal_board[2][2].set_hazardtype("geyser")
	hot_stal_board[2][2].set_geyser_state("on")
	hot_stal_board[3][2].set_hazardtype("stalagmite")
	hot_stal_board[2][2].set_hazardcount(1)
	hot_stal_board[4][2].set_hazardcount(1)
	var hot_stal_changed: Array = BaseBoardController.apply_geyser_radius(hot_stal_board)
	_check("synergy hotsmoke melts stalagmite hazard", hot_stal_board[3][2].get_hazardtype(), "none")
	_check("synergy hotsmoke stalagmite leaves no puddle", hot_stal_board[3][2].get_obstacletype(), "none")
	_check("synergy hotsmoke stalagmite clears geyser hazardcount", hot_stal_board[2][2].get_hazardcount(), 0)
	_check("synergy hotsmoke stalagmite clears outside hazardcount", hot_stal_board[4][2].get_hazardcount(), 0)
	_check("synergy hotsmoke stalagmite reports outside neighbor", hot_stal_changed.has(Vector2i(4, 2)), true)

	# Hot smoke wins over heat when both cover the same stalagmite.
	var both_board := _new_board(5)
	both_board[2][2].set_hazardtype("stalagmite")
	both_board[2][2].set_heat(true)
	both_board[2][2].set_geyser_smoke_state("on")
	BaseBoardController.apply_tile_synergies(both_board, 2, 2)
	_check("synergy hotsmoke beats heat on stalagmite hazard", both_board[2][2].get_hazardtype(), "none")
	_check("synergy hotsmoke beats heat on stalagmite puddle", both_board[2][2].get_obstacletype(), "none")

	# Live geyser transition dirties the neighbor whose hazardcount dropped.
	var stal_flow_board := _new_board(5)
	stal_flow_board[2][2].set_hazardtype("geyser")
	stal_flow_board[3][2].set_hazardtype("stalagmite")
	stal_flow_board[4][2].set_hazardcount(1)
	var stal_flow_player := _new_character(10)
	stal_flow_player.set_pos_x(4)
	stal_flow_player.set_pos_y(4)
	var stal_flow_fake := FakeDirtyGameManager.new()
	stal_flow_fake.board = stal_flow_board
	stal_flow_fake.player = stal_flow_player
	var stal_flow_ctrl := GeyserController.new(stal_flow_fake)
	stal_flow_ctrl.setup_board(stal_flow_board)
	stal_flow_ctrl.advance(5.0)
	_check("synergy flow boiling keeps stalagmite", stal_flow_board[3][2].get_hazardtype(), "stalagmite")
	stal_flow_ctrl.advance(10.0)
	_check("synergy flow hotsmoke melts stalagmite", stal_flow_board[3][2].get_hazardtype(), "none")
	_check("synergy flow hotsmoke stalagmite no puddle", stal_flow_board[3][2].get_obstacletype(), "none")
	_check("synergy flow hotsmoke reports hazardcount neighbor", stal_flow_fake.dirty_batches.size() > 0 and stal_flow_fake.dirty_batches[stal_flow_fake.dirty_batches.size() - 1].has(Vector2i(4, 2)), true)
	stal_flow_ctrl.shutdown()
	stal_flow_ctrl.free()

	# Hazard tracking recomputes from scratch instead of accumulating ghosts.
	var idem_board := _new_board(5)
	idem_board[2][2].set_hazardtype("mine")
	var idem_ctrl := BoardController.new(_new_character(10))
	idem_ctrl.track_hazard_count(idem_board, 5)
	idem_ctrl.track_hazard_count(idem_board, 5)
	_check("hazard count tracking is idempotent", idem_board[1][2].get_hazardcount(), 1)

	# Tile setter resets the reinforcement when the obstacle changes.
	var ice_tile := TileModel.new()
	ice_tile.set_obstacletype("fragile_ice")
	ice_tile.set_fragile_ice_strength(2)
	ice_tile.set_fragile_ice_stealth_bonus(true)
	_check("synergy fragile ice strength stores", ice_tile.get_fragile_ice_strength(), 2)
	_check("synergy fragile ice stealth bonus stores", ice_tile.has_fragile_ice_stealth_bonus(), true)
	ice_tile.set_obstacletype("fragile_ice_broken")
	_check("synergy fragile ice strength resets", ice_tile.get_fragile_ice_strength(), 1)
	_check("synergy fragile ice stealth bonus resets", ice_tile.has_fragile_ice_stealth_bonus(), false)

	for node in spawned:
		if is_instance_valid(node):
			node.free()


# ======================= SNOW OBSTACLES =======================

func _test_snow_obstacles() -> void:
	var spawned: Array = []
	var game_script = load("res://scripts/interface/game/Game.gd")

	# ----- Ice Puddle: two slide effects + chain + wait map -----
	var scenario: Array = _make_movement_scenario(7, spawned)
	var board: Array = scenario[0]
	var player: CharacterModel = scenario[1]
	var ctrl: CharacterController = scenario[2]
	board[1][0].set_obstacletype("ice_puddle")
	ctrl.move_character("Right", board)
	_check("ice puddle slides two extra tiles", player.get_pos_x(), 3)
	_check("ice puddle slide path size", ctrl.get_last_move_path().size(), 3)
	_check("ice puddle slide path first", ctrl.get_last_move_path()[0], Vector2i(1, 0))
	_check("ice puddle slide path second", ctrl.get_last_move_path()[1], Vector2i(2, 0))
	_check("ice puddle slide path third", ctrl.get_last_move_path()[2], Vector2i(3, 0))
	var ice_wait: Dictionary = game_script.build_puddle_wait_map(ctrl.get_last_move_path(), board, player)
	_check("ice puddle wait on puddle step", ice_wait.has(0), true)
	_check("ice puddle wait skips exit one", ice_wait.has(1), false)
	_check("ice puddle wait skips exit two", ice_wait.has(2), false)

	# Consecutive ice puddles each add their two slide effects.
	scenario = _make_movement_scenario(8, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	board[1][0].set_obstacletype("ice_puddle")
	board[2][0].set_obstacletype("ice_puddle")
	ctrl.move_character("Right", board)
	_check("ice puddle chain lands", player.get_pos_x(), 5)
	_check("ice puddle chain path size", ctrl.get_last_move_path().size(), 5)

	# Blocked exit stays alive on the final ice puddle.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_pos_x(3)
	board[4][0].set_obstacletype("ice_puddle")
	ctrl.move_character("Right", board)
	_check("blocked ice puddle slide stays", player.get_pos_x(), 4)
	_check("blocked ice puddle slide alive", player.is_alive(), true)
	_check("blocked ice puddle path size", ctrl.get_last_move_path().size(), 1)

	# Scout ignores ice puddles like regular puddles.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_ability_id(4)
	board[1][0].set_obstacletype("ice_puddle")
	ctrl.move_character("Right", board)
	_check("scout ignores ice puddle", player.get_pos_x(), 1)
	_check("scout ice puddle path single", ctrl.get_last_move_path().size(), 1)

	# ----- Ice Spikes: same turn cycle as spikes, +50% frozen instead of bleeding -----
	var cycle_board := _new_board(5)
	cycle_board[1][1].set_obstacletype("spikes")
	cycle_board[2][2].set_obstacletype("ice_spikes")
	cycle_board[3][3].set_obstacletype("scrap_spikes")
	var spike_ctrl := SpikeController.new()
	_check("spike controller registers spikes ice spikes and scrap spikes", spike_ctrl.register_spikes(cycle_board), 3)
	_check("spikes start off", cycle_board[1][1].get_spike_state(), "off")
	_check("ice spikes start off", cycle_board[2][2].get_spike_state(), "off")
	_check("scrap spikes start off", cycle_board[3][3].get_spike_state(), "off")
	spike_ctrl.update_spikes(1)
	_check("spikes prepared turn 1", cycle_board[1][1].get_spike_state(), "prepared")
	_check("ice spikes prepared turn 1", cycle_board[2][2].get_spike_state(), "prepared")
	_check("scrap spikes prepared turn 1", cycle_board[3][3].get_spike_state(), "prepared")
	_check("ice spikes inactive turn 1", spike_ctrl.is_active_at(2, 2), false)
	_check("scrap spikes inactive turn 1", spike_ctrl.is_active_at(3, 3), false)
	spike_ctrl.update_spikes(3)
	_check("spikes on turn 3", cycle_board[1][1].get_spike_state(), "on")
	_check("ice spikes on turn 3", cycle_board[2][2].get_spike_state(), "on")
	_check("scrap spikes on turn 3", cycle_board[3][3].get_spike_state(), "on")
	_check("ice spikes active turn 3", spike_ctrl.is_active_at(2, 2), true)
	_check("scrap spikes active turn 3", spike_ctrl.is_active_at(3, 3), true)
	_check("ice spikes registered at position", spike_ctrl.has_spike_at(2, 2), true)
	_check("scrap spikes registered at position", spike_ctrl.has_spike_at(3, 3), true)
	spike_ctrl.update_spikes(4)
	_check("ice spikes on turn 4", cycle_board[2][2].get_spike_state(), "on")
	_check("scrap spikes on turn 4", cycle_board[3][3].get_spike_state(), "on")
	spike_ctrl.update_spikes(5)
	_check("ice spikes off turn 5", cycle_board[2][2].get_spike_state(), "off")
	_check("scrap spikes off turn 5", cycle_board[3][3].get_spike_state(), "off")

	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	var snow_spike_fake: FakeGameManager = scenario[3]
	var ice_spike_state := FakeSpikeStateController.new()
	snow_spike_fake.spike_controller = ice_spike_state
	board[1][0].set_obstacletype("ice_spikes")
	ice_spike_state.state = "off"
	ctrl.move_character("Right", board)
	_check("ice spikes off lands", player.get_pos_x(), 1)
	_check("ice spikes off no damage", player.get_hp(), 10)
	_check("ice spikes off no frozen", player.get_frozen_percent(), 0)
	ctrl.move_character("Left", board)
	ice_spike_state.state = "prepared"
	ctrl.move_character("Right", board)
	_check("ice spikes prepared lands", player.get_pos_x(), 1)
	_check("ice spikes prepared no damage", player.get_hp(), 10)
	_check("ice spikes prepared no frozen", player.get_frozen_percent(), 0)
	ice_spike_state.state = "on"
	_reset_test_actor(player, 10, Vector2i(0, 0))
	player.set_ap(1)
	ctrl.move_character("Right", board)
	_check("ice spikes ap absorb lands", player.get_pos_x(), 1)
	_check("ice spikes ap absorb hp", player.get_hp(), 10)
	_check("ice spikes ap spent", player.get_ap(), 0)
	_check("ice spikes ap still freezes 50", player.get_frozen_percent(), 50)
	_check("ice spikes ap no bleeding", player.has_effect("bleeding"), false)
	_reset_test_actor(player, 10, Vector2i(0, 0))
	player.set_sp(1)
	ctrl.move_character("Right", board)
	_check("ice spikes sp absorb lands", player.get_pos_x(), 1)
	_check("ice spikes sp absorb hp", player.get_hp(), 10)
	_check("ice spikes sp spent", player.get_sp(), 0)
	_check("ice spikes sp still freezes 50", player.get_frozen_percent(), 50)
	_check("ice spikes sp no bleeding", player.has_effect("bleeding"), false)
	_reset_test_actor(player, 10, Vector2i(0, 0))
	ctrl.move_character("Right", board)
	_check("ice spikes direct hp -1", player.get_hp(), 9)
	_check("ice spikes direct frozen 50", player.get_frozen_percent(), 50)
	_check("ice spikes direct no bleeding", player.has_effect("bleeding"), false)
	_check("ice spikes obstacle remains", board[1][0].get_obstacletype(), "ice_spikes")
	ctrl.move_character("Left", board)
	ctrl.move_character("Right", board)
	_check("ice spikes second hit frozen 100", player.get_frozen_percent(), 100)
	_check("ice spikes frozen 100 stucked", player.has_effect("stucked"), true)
	_check("ice spikes frozen 100 stucked one turn", int(player.get_effect("stucked").get("amount", 0)), 1)
	_reset_test_actor(player, 10, Vector2i(0, 0))
	player.inventory.append("stealth")
	ctrl.move_character("Right", board)
	_check("ice spikes stealth lands", player.get_pos_x(), 1)
	_check("ice spikes stealth no damage", player.get_hp(), 10)
	_check("ice spikes stealth no frozen", player.get_frozen_percent(), 0)

	# ----- Fragile Ice: first step cracks, second step becomes a pit -----
	var old_sfx_enabled: bool = AudioManager.sfx_enabled
	var old_sfx_volume: float = AudioManager.sfx_volume
	AudioManager.sfx_enabled = true
	AudioManager.sfx_volume = 0.3
	scenario = _make_movement_scenario(6, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	board[1][0].set_obstacletype("fragile_ice")
	ctrl.move_character("Right", board)
	_check("fragile ice first step lands", player.get_pos_x(), 1)
	_check("fragile ice first step breaks", board[1][0].get_obstacletype(), "fragile_ice_broken")
	_check("fragile ice first step alive", player.is_alive(), true)
	_check("fragile ice first step hp", player.get_hp(), 10)
	var break_sound: bool = false
	for p in AudioManager._sfx_pool:
		if p.playing and p.stream != null and p.stream.resource_path.ends_with("/breakingice.mp3"):
			break_sound = true
	_check("fragile ice first step sound", break_sound, true)
	ctrl.move_character("Right", board)
	_check("fragile ice leave lands", player.get_pos_x(), 2)
	_check("fragile ice stays broken", board[1][0].get_obstacletype(), "fragile_ice_broken")
	ctrl.move_character("Left", board)
	_check("fragile ice second step lands", player.get_pos_x(), 1)
	_check("fragile ice second step becomes pit", board[1][0].get_obstacletype(), "pit")
	_check("fragile ice second step kills", player.is_alive(), false)
	_check("fragile ice second step hp", player.get_hp(), 0)

	# Stealth makes fragile ice break in 3 steps instead of 1.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.inventory.append("stealth")
	board[1][0].set_obstacletype("fragile_ice")
	ctrl.move_character("Right", board)
	_check("fragile ice stealth step1 lands", player.get_pos_x(), 1)
	_check("fragile ice stealth step1 stays", board[1][0].get_obstacletype(), "fragile_ice")
	_check("fragile ice stealth step1 strength 2", board[1][0].get_fragile_ice_strength(), 2)
	_check("fragile ice stealth bonus recorded", board[1][0].has_fragile_ice_stealth_bonus(), true)
	ctrl.move_character("Left", board)
	ctrl.move_character("Right", board)
	_check("fragile ice stealth step2 stays", board[1][0].get_obstacletype(), "fragile_ice")
	_check("fragile ice stealth step2 strength 1", board[1][0].get_fragile_ice_strength(), 1)
	ctrl.move_character("Left", board)
	ctrl.move_character("Right", board)
	_check("fragile ice stealth step3 breaks", board[1][0].get_obstacletype(), "fragile_ice_broken")
	_check("fragile ice stealth step3 strength resets", board[1][0].get_fragile_ice_strength(), 1)
	_check("fragile ice stealth step3 bonus resets", board[1][0].has_fragile_ice_stealth_bonus(), false)

	# Nitrogen-reinforced fragile ice with stealth breaks in 4 steps.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.inventory.append("stealth")
	board[1][0].set_obstacletype("fragile_ice")
	board[2][0].set_hazardtype("nitrogen_barrel")
	var stealth_nitrogen_ctrl := BoardController.new(player)
	stealth_nitrogen_ctrl.track_hazard_count(board, 5)
	_check("fragile ice stealth nitrogen reinforced", board[1][0].get_fragile_ice_strength(), 2)
	ctrl.move_character("Right", board)
	_check("fragile ice stealth nitrogen step1 stays", board[1][0].get_obstacletype(), "fragile_ice")
	_check("fragile ice stealth nitrogen step1 strength 3", board[1][0].get_fragile_ice_strength(), 3)
	ctrl.move_character("Left", board)
	ctrl.move_character("Right", board)
	_check("fragile ice stealth nitrogen step2 stays", board[1][0].get_obstacletype(), "fragile_ice")
	_check("fragile ice stealth nitrogen step2 strength 2", board[1][0].get_fragile_ice_strength(), 2)
	ctrl.move_character("Left", board)
	ctrl.move_character("Right", board)
	_check("fragile ice stealth nitrogen step3 stays", board[1][0].get_obstacletype(), "fragile_ice")
	_check("fragile ice stealth nitrogen step3 strength 1", board[1][0].get_fragile_ice_strength(), 1)
	ctrl.move_character("Left", board)
	ctrl.move_character("Right", board)
	_check("fragile ice stealth nitrogen step4 breaks", board[1][0].get_obstacletype(), "fragile_ice_broken")

	# A pit from broken ice ignores armor/soft points like a real pit.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_ap(2)
	player.set_sp(2)
	board[1][0].set_obstacletype("fragile_ice_broken")
	ctrl.move_character("Right", board)
	_check("fragile ice pit ignores ap/sp", player.is_alive(), false)
	_check("fragile ice pit keeps ap", player.get_ap(), 2)
	_check("fragile ice pit keeps sp", player.get_sp(), 2)

	# Scout breaks the ice and survives the pit it opens.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_ability_id(4)
	board[1][0].set_obstacletype("fragile_ice")
	ctrl.move_character("Right", board)
	_check("scout breaks fragile ice", board[1][0].get_obstacletype(), "fragile_ice_broken")
	_check("scout survives fragile ice first step", player.is_alive(), true)
	ctrl.move_character("Right", board)
	ctrl.move_character("Left", board)
	_check("scout opens fragile ice pit", board[1][0].get_obstacletype(), "pit")
	_check("scout survives fragile ice pit", player.is_alive(), true)

	# Salvation rescues the fall from a pit opened by broken ice.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.add_keychain("salvation")
	board[1][0].set_obstacletype("fragile_ice_broken")
	ctrl.move_character("Right", board)
	_check("salvation saves fragile ice pit", player.is_alive(), true)
	_check("salvation fragile ice becomes pit", board[1][0].get_obstacletype(), "pit")
	AudioManager.sfx_enabled = old_sfx_enabled
	AudioManager.sfx_volume = old_sfx_volume
	AudioManager.stop_all_sfx()

	# ----- Fireplace: heat cross generation -----
	var cross_board := _new_board(5)
	BoardController.apply_fireplace_heat(cross_board, 2, 2)
	_check("heat cross center lit", cross_board[2][2].is_heat(), true)
	_check("heat cross up lit", cross_board[2][1].is_heat(), true)
	_check("heat cross down lit", cross_board[2][3].is_heat(), true)
	_check("heat cross left lit", cross_board[1][2].is_heat(), true)
	_check("heat cross right lit", cross_board[3][2].is_heat(), true)
	_check("heat cross diagonal unlit", cross_board[1][1].is_heat(), false)
	_check("heat cross far unlit", cross_board[4][2].is_heat(), false)
	# Lit heat uses unhideable so the overlay stays visible through fog.
	for off in BoardController.FIREPLACE_HEAT_OFFSETS:
		var cx: int = 2 + off.x
		var cy: int = 2 + off.y
		_check("heat cross unhideable %s" % str(off), cross_board[cx][cy].is_unhideable(), true)
		_check("heat cross revealed %s" % str(off), cross_board[cx][cy].is_hide(), false)
	_check("heat cross diagonal stays hidden", cross_board[1][1].is_hide(), true)

	# Vision must keep lit heat tiles revealed even outside the sight disk,
	# then allow them to hide again once the fireplace is out.
	var vision_board := _new_board(7)
	var vision_ctrl := BaseBoardController.new()
	var far_player := _new_character(10)
	far_player.set_vision(1)
	far_player.set_pos_x(0)
	far_player.set_pos_y(0)
	BoardController.apply_fireplace_heat(vision_board, 4, 4)
	vision_ctrl.update_vision(vision_board, far_player)
	_check("heat tile visible through fog", vision_board[4][4].is_hide(), false)
	_check("heat neighbor visible through fog", vision_board[5][4].is_hide(), false)
	for off in BoardController.FIREPLACE_HEAT_OFFSETS:
		vision_board[4 + off.x][4 + off.y].set_heat(false)
	vision_ctrl.update_vision(vision_board, far_player)
	_check("extinguished heat hides again", vision_board[4][4].is_hide(), true)
	_check("extinguished heat neighbor hides again", vision_board[5][4].is_hide(), true)

	# Clearing/removing a hazard on a heat tile must not strip its visibility.
	var heat_mark_board := _new_board(5)
	BoardController.apply_fireplace_heat(heat_mark_board, 2, 2)
	heat_mark_board[2][3].set_hazardtype("cactus")
	heat_mark_board[2][3].set_marked(true)
	var flag_mgr := FlagManager.new()
	flag_mgr.remove_marked_hazard(heat_mark_board)
	_check("unmarked heat hazard stays unhideable", heat_mark_board[2][3].is_unhideable(), true)

	var corner_board := _new_board(5)
	BoardController.apply_fireplace_heat(corner_board, 0, 0)
	_check("heat cross corner center", corner_board[0][0].is_heat(), true)
	_check("heat cross corner right", corner_board[1][0].is_heat(), true)
	_check("heat cross corner down", corner_board[0][1].is_heat(), true)
	_check("heat cross corner diagonal unlit", corner_board[1][1].is_heat(), false)

	# Fireplace heat only reaches cardinal neighbors at the same height.
	var height_board := _new_board(5)
	height_board[2][2].set_obstacletype("fireplace")
	height_board[2][2].set_tileheight(2)
	height_board[2][1].set_tileheight(2)
	height_board[3][2].set_tileheight(2)
	height_board[2][3].set_tileheight(1)
	height_board[1][2].set_tileheight(3)
	BoardController.apply_fireplace_heat(height_board, 2, 2)
	_check("heat height center lit", height_board[2][2].is_heat(), true)
	_check("heat height same up lit", height_board[2][1].is_heat(), true)
	_check("heat height same right lit", height_board[3][2].is_heat(), true)
	_check("heat height lower down unlit", height_board[2][3].is_heat(), false)
	_check("heat height higher left unlit", height_board[1][2].is_heat(), false)
	var height_probe := _new_character(10)
	height_probe.set_pos_x(2)
	height_probe.set_pos_y(1)
	_check("nearby heat same height detected", game_script.has_nearby_heat(height_board, height_probe), true)
	height_probe.set_pos_x(2)
	height_probe.set_pos_y(3)
	_check("nearby heat different height ignored", game_script.has_nearby_heat(height_board, height_probe), false)

	# Extinguishing clears only the heat this fireplace actually provided.
	height_board[2][3].set_heat(true)
	BaseBoardController.extinguish_fireplace(height_board, 2, 2)
	_check("heat height extinguish center off", height_board[2][2].is_heat(), false)
	_check("heat height extinguish same up off", height_board[2][1].is_heat(), false)
	_check("heat height extinguish same right off", height_board[3][2].is_heat(), false)
	_check("heat height extinguish keeps other height heat", height_board[2][3].is_heat(), true)

	# Generation applies the cross around every placed fireplace.
	var fire_ctrl = BoardController.new(_new_character(10))
	fire_ctrl.set_zone("snow")
	fire_ctrl.obstacle_types = [
		{"type": "fireplace", "family": "fireplace", "zone": "snow", "weight": 1.0, "min_level": 5}
	]
	fire_ctrl.set_seed(77)
	var fire_board := _new_board(8)
	fire_ctrl.generate_obstacles(fire_board, 10, 8)
	var fire_count: int = 0
	var fire_cross_ok: bool = true
	var offsets: Array = BoardController.FIREPLACE_HEAT_OFFSETS
	for i in range(8):
		for j in range(8):
			if fire_board[i][j].get_obstacletype() != "fireplace":
				continue
			fire_count += 1
			for off in offsets:
				var nx: int = i + off.x
				var ny: int = j + off.y
				if nx < 0 or nx >= 8 or ny < 0 or ny >= 8:
					continue
				if not fire_board[nx][ny].is_heat() \
					or not fire_board[nx][ny].is_unhideable() \
					or fire_board[nx][ny].is_hide():
					fire_cross_ok = false
	_check("generated fireplaces placed", fire_count >= 5, true)
	_check("generated fireplace heat cross", fire_cross_ok, true)

	# Heat cross drives thaw detection (player on lit heat tile).
	var heat_probe := _new_character(10)
	heat_probe.set_pos_x(1)
	heat_probe.set_pos_y(2)
	_check("heat cross tile detects heat", game_script.has_nearby_heat(cross_board, heat_probe), true)

	# ----- Fireplace: stepping extinguishes, clears cross, -1 HP -----
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_pos_x(1)
	player.set_pos_y(1)
	board[2][1].set_obstacletype("fireplace")
	BoardController.apply_fireplace_heat(board, 2, 1)
	ctrl.move_character("Right", board)
	_check("fireplace step lands", player.get_pos_x(), 2)
	_check("fireplace step y", player.get_pos_y(), 1)
	_check("fireplace step turns off", board[2][1].get_obstacletype(), "fireplace_off")
	_check("fireplace step center heat off", board[2][1].is_heat(), false)
	_check("fireplace step up heat off", board[2][0].is_heat(), false)
	_check("fireplace step down heat off", board[2][2].is_heat(), false)
	_check("fireplace step left heat off", board[1][1].is_heat(), false)
	_check("fireplace step right heat off", board[3][1].is_heat(), false)
	# Heat tiles stop being unhideable and return to hidden when put out.
	for off in BoardController.FIREPLACE_HEAT_OFFSETS:
		var hx: int = 2 + off.x
		var hy: int = 1 + off.y
		_check("fireplace off cross hideable %s" % str(off), board[hx][hy].is_unhideable(), false)
		_check("fireplace off cross hidden %s" % str(off), board[hx][hy].is_hide(), true)
	_check("fireplace step damages hp", player.get_hp(), 9)
	_check("fireplace step alive", player.is_alive(), true)
	_check("fireplace off no longer detects heat", game_script.has_nearby_heat(board, player), false)

	# Stepping again on the off fireplace does no damage.
	player.set_pos_x(1)
	player.set_pos_y(1)
	ctrl.move_character("Right", board)
	_check("fireplace off lands", player.get_pos_x(), 2)
	_check("fireplace off no damage", player.get_hp(), 9)
	_check("fireplace off stays off", board[2][1].get_obstacletype(), "fireplace_off")

	# AP absorbs the fireplace hit through the standard damage path.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_pos_x(1)
	player.set_pos_y(1)
	player.set_ap(1)
	board[2][1].set_obstacletype("fireplace")
	BoardController.apply_fireplace_heat(board, 2, 1)
	ctrl.move_character("Right", board)
	_check("fireplace ap absorbs hp", player.get_hp(), 10)
	_check("fireplace ap spent", player.get_ap(), 0)
	_check("fireplace ap still extinguishes", board[2][1].get_obstacletype(), "fireplace_off")

	# Overlapping fireplaces: extinguishing one keeps heat from the other.
	scenario = _make_movement_scenario(5, spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	player.set_pos_x(2)
	player.set_pos_y(1)
	board[2][2].set_obstacletype("fireplace")
	board[3][2].set_obstacletype("fireplace")
	BoardController.apply_fireplace_heat(board, 2, 2)
	BoardController.apply_fireplace_heat(board, 3, 2)
	ctrl.move_character("Down", board)
	_check("overlap fireplace stepped off", board[2][2].get_obstacletype(), "fireplace_off")
	_check("overlap neighbor fireplace stays lit", board[3][2].get_obstacletype(), "fireplace")
	_check("overlap shared tile stays heated", board[2][2].is_heat(), true)
	_check("overlap shared tile stays unhideable", board[2][2].is_unhideable(), true)
	_check("overlap far tile loses heat", board[1][2].is_heat(), false)
	_check("overlap far tile hides again", board[1][2].is_hide(), true)

	# ----- HUD current-tile art + geological alert -----
	var hud_scene = load("res://scenes/game/HUD.tscn")
	var hud = hud_scene.instantiate()
	add_child(hud)
	var old_config: Dictionary = GameManager.config.duplicate(true)
	GameManager.config = {"zone": "snow"}
	var tile_board := _new_board(5)
	var tile_player := _new_character(10)
	tile_player.set_pos_x(1)
	tile_player.set_pos_y(1)
	var center_tile: TileModel = tile_board[1][1]
	center_tile.set_obstacletype("ice_puddle")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current ice puddle", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/snow/ice_puddle.png"), true)
	center_tile.set_obstacletype("fireplace")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current fireplace", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/snow/fireplace.png"), true)
	center_tile.set_obstacletype("fireplace_off")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current fireplace off", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/snow/fireplace_off.png"), true)
	center_tile.set_obstacletype("fragile_ice")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current fragile ice", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/snow/fragileice.png"), true)
	center_tile.set_obstacletype("fragile_ice_broken")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current fragile ice broken", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/snow/fragileice_broken.png"), true)
	center_tile.set_obstacletype("none")
	center_tile.set_hazardtype("nitrogen_barrel")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current nitrogen barrel", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/snow/nitrogen_barrel.png"), true)
	center_tile.set_hazardtype("none")
	center_tile.set_hazardtype("geyser")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current geyser", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/snow/geyser.png"), true)
	center_tile.set_geyser_smoke_state("boiling")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current geyser smoke hides icon", hud.tile_icon.visible, false)
	center_tile.set_geyser_smoke_state("")
	center_tile.set_hazardtype("none")

	var alert_player := _new_character(10)
	alert_player.set_ability_id(2)
	alert_player.set_pos_x(1)
	alert_player.set_pos_y(1)
	var alert_board := _new_board(5)
	alert_board[2][1].set_obstacletype("ice_puddle")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert ice puddle visible", hud.geoobs_alert.visible, true)
	_check("alert ice puddle uses puddle art", hud.geoobs_alert.texture != null and hud.geoobs_alert.texture.resource_path.ends_with("/obsriver.png"), true)
	alert_board = _new_board(5)
	alert_board[2][1].set_hazardtype("stalagmite")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert stalagmite damage visible", hud.geohaz_alert.visible, true)
	_check("alert stalagmite damage art", hud.geohaz_alert.texture != null and hud.geohaz_alert.texture.resource_path.ends_with("/damage.png"), true)
	alert_board = _new_board(5)
	alert_board[2][1].set_hazardtype("nitrogen_barrel")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert nitrogen barrel damage visible", hud.geohaz_alert.visible, true)
	_check("alert nitrogen barrel damage art", hud.geohaz_alert.texture != null and hud.geohaz_alert.texture.resource_path.ends_with("/damage.png"), true)
	GameManager.config = old_config
	hud.free()

	# ----- Renderer snow obstacle textures -----
	var renderer = load("res://scripts/views/TileRenderer.gd").new()
	renderer.init_renderer("snow")
	for tex_name in ["fireplace", "fireplace_off", "heat", "puddle", "ice_puddle", "ice_puddle_hide", "geyser", "geyser_smoke", "geyser_hotsmoke", "fragileice", "fragileice_broken", "fragileice_hide", "nitrogen_barrel", "nitrogen"]:
		var tex = renderer.get_texture(tex_name)
		_check("renderer snow %s loaded" % tex_name, tex != null and tex.resource_path.ends_with("/tiles/snow/%s.png" % tex_name), true)
	var state_tile := TileModel.new()
	state_tile.set_hazardtype("geyser")
	_check("renderer geyser hazard name", renderer.get_hazard_sprite_name(state_tile), "geyser")
	state_tile.set_hazardtype("nitrogen_barrel")
	_check("renderer nitrogen barrel hazard name", renderer.get_hazard_sprite_name(state_tile), "nitrogen_barrel")
	state_tile.set_hazardtype("none")
	state_tile.set_damageratio(true)
	_check("renderer toxic radius name", renderer.get_damageratio_sprite_name(state_tile), "toxic")
	state_tile.set_damageratio_kind("nitrogen")
	_check("renderer nitrogen radius name", renderer.get_damageratio_sprite_name(state_tile), "nitrogen")
	state_tile.set_damageratio(false)
	state_tile.set_obstacletype("fireplace")
	_check("renderer fireplace name", renderer.get_obstacle_sprite_name(state_tile), "fireplace")
	state_tile.set_obstacletype("fireplace_off")
	_check("renderer fireplace off name", renderer.get_obstacle_sprite_name(state_tile), "fireplace_off")
	state_tile.set_obstacletype("ice_puddle")
	_check("renderer ice puddle name", renderer.get_obstacle_sprite_name(state_tile), "ice_puddle")
	state_tile.set_obstacletype("fragile_ice")
	_check("renderer fragile ice name", renderer.get_obstacle_sprite_name(state_tile), "fragileice")
	state_tile.set_obstacletype("fragile_ice_broken")
	_check("renderer fragile ice broken name", renderer.get_obstacle_sprite_name(state_tile), "fragileice_broken")
	renderer.free()
	_check("breaking ice sound asset exists", ResourceLoader.exists("res://assets/audio/sfx/breakingice.mp3"), true)

	# ----- Geyser smoke visual fades (only geyser_smoke / geyser_hotsmoke) -----
	var fade_board := _new_board(5)
	var fade_renderer = load("res://scripts/views/TileRenderer.gd").new()
	fade_renderer.init_renderer("snow")
	fade_renderer.set_board(fade_board)
	var fade_tile: TileModel = fade_board[1][1]
	fade_tile.set_hazardtype("geyser")
	fade_tile.set_geyser_state("boiling")
	fade_tile.set_geyser_smoke_state("boiling")
	fade_renderer.mark_sector_dirty(Vector2i(1, 1))
	var fade_visual: Dictionary = fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1))
	_check("geyser smoke fade in starts as geyser_smoke", fade_visual.get("sprite", ""), "geyser_smoke")
	_check("geyser smoke fade in starts at alpha 0", float(fade_visual.get("alpha", -1.0)), 0.0)
	fade_renderer.update_geyser_smoke_fades(0.25)
	_check("geyser smoke fade in halfway", float(fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1)).get("alpha", 0.0)), 0.5)
	fade_renderer.update_geyser_smoke_fades(0.25)
	_check("geyser smoke fade in completes", float(fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1)).get("alpha", 0.0)), 1.0)

	# boiling -> on crossfades old smoke out and hot smoke in.
	fade_tile.set_geyser_smoke_state("on")
	fade_renderer.mark_sector_dirty(Vector2i(1, 1))
	fade_visual = fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1))
	_check("geyser hot fade starts as hotsmoke", fade_visual.get("sprite", ""), "geyser_hotsmoke")
	_check("geyser hot fade starts at alpha 0", float(fade_visual.get("alpha", -1.0)), 0.0)
	_check("geyser hot crossfade keeps old smoke", fade_visual.get("leaving_sprite", ""), "geyser_smoke")
	_check("geyser hot crossfade old alpha 1", float(fade_visual.get("leaving_alpha", -1.0)), 1.0)
	fade_renderer.update_geyser_smoke_fades(0.25)
	fade_visual = fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1))
	_check("geyser crossfade new alpha halfway", float(fade_visual.get("alpha", 0.0)), 0.5)
	_check("geyser crossfade old alpha halfway", float(fade_visual.get("leaving_alpha", 0.0)), 0.5)
	fade_renderer.update_geyser_smoke_fades(0.25)
	fade_visual = fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1))
	_check("geyser crossfade completes new alpha 1", float(fade_visual.get("alpha", 0.0)), 1.0)
	_check("geyser crossfade clears old smoke", fade_visual.get("leaving_sprite", ""), "")

	# on -> off fades the hot smoke out, then drops the state.
	fade_tile.set_geyser_smoke_state("")
	fade_renderer.mark_sector_dirty(Vector2i(1, 1))
	fade_visual = fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1))
	_check("geyser smoke fade out has no current sprite", fade_visual.get("sprite", ""), "")
	_check("geyser smoke fade out leaves hotsmoke", fade_visual.get("leaving_sprite", ""), "geyser_hotsmoke")
	_check("geyser smoke fade out starts at alpha 1", float(fade_visual.get("leaving_alpha", -1.0)), 1.0)
	fade_renderer.update_geyser_smoke_fades(0.25)
	_check("geyser smoke fade out halfway", float(fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1)).get("leaving_alpha", 0.0)), 0.5)
	fade_renderer.update_geyser_smoke_fades(0.25)
	fade_visual = fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1))
	_check("geyser smoke fade out removed sprite", fade_visual.get("leaving_sprite", ""), "")
	_check("geyser smoke fade out removed alpha", float(fade_visual.get("leaving_alpha", -1.0)), 0.0)

	# Normal pipe smoke is not part of the geyser fade system.
	fade_tile.set_geyser_smoke_state("")
	fade_tile.set_smoke(true)
	fade_renderer.mark_sector_dirty(Vector2i(1, 1))
	fade_renderer.update_geyser_smoke_fades(0.25)
	_check("pipe smoke has no geyser fade", fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1)).get("sprite", ""), "")

	# Replacing the board clears pending fade state.
	fade_tile.set_geyser_smoke_state("boiling")
	fade_renderer.mark_sector_dirty(Vector2i(1, 1))
	fade_renderer.set_board(_new_board(5))
	_check("geyser smoke fades cleared on new board", fade_renderer.get_geyser_smoke_visual(Vector2i(1, 1)).get("sprite", ""), "")
	fade_renderer.free()

	await get_tree().create_timer(0.05).timeout
	for node in spawned:
		if is_instance_valid(node):
			node.free()


# ======================= SCRAP SPIKES =======================

func _test_scrap_spikes() -> void:
	var spawned: Array = []

	# ----- Definition: spikes family, SP penetration, always poison -----
	var definition: Dictionary = BoardController.get_obstacle_definition("scrap_spikes")
	_check("scrap spikes definition type", str(definition.get("type", "")), "scrap_spikes")
	_check("scrap spikes definition family", str(definition.get("family", "")), "spikes")
	_check("scrap spikes definition zone", str(definition.get("zone", "")), "scrapland")
	_check("scrap spikes definition weight", float(definition.get("weight", 0.0)), 0.25)
	_check("scrap spikes definition min level", int(definition.get("min_level", 0)), 10)
	_check("scrap spikes definition penetration", str(definition.get("penetration", "")), "sp")
	_check("scrap spikes definition effect", str(definition.get("effect", "")), "poisoned")
	_check("scrap spikes definition effect chance", float(definition.get("effect_chance", 0.0)), 1.0)

	# ----- Testboard registers scrap spikes in the shared turn cycle -----
	var test_board: Array = ScraplandTestController.new(_new_character(10)).generate_board(24)
	var test_spike_ctrl := SpikeController.new()
	var test_spike_count: int = test_spike_ctrl.register_spikes(test_board)
	_check("scrapland testboard registers scrap spikes", test_spike_count > 0, true)
	_check("scrapland testboard scrap spikes arena", test_spike_ctrl.has_spike_at(18, 3), true)
	_check("scrapland testboard scrap spikes synergy", test_spike_ctrl.has_spike_at(20, 19), true)
	_check("scrapland testboard scrap spikes start off", test_board[18][3].get_spike_state(), "off")

	# ----- Movement: OFF/PREPARED are safe; ON damages, bypasses SP, poisons -----
	var scenario: Array = _make_movement_scenario(5, spawned)
	var board: Array = scenario[0]
	var player: CharacterModel = scenario[1]
	var ctrl: CharacterController = scenario[2]
	var fake: FakeGameManager = scenario[3]
	var spike_state := FakeSpikeStateController.new()
	fake.spike_controller = spike_state
	board[2][1].set_obstacletype("scrap_spikes")

	spike_state.state = "off"
	_reset_test_actor(player)
	ctrl.move_character("Right", board)
	_check("scrap spikes off lands", player.get_pos_x(), 2)
	_check("scrap spikes off no damage", player.get_hp(), 10)
	_check("scrap spikes off no poison", player.has_effect("poisoned"), false)

	spike_state.state = "prepared"
	_reset_test_actor(player)
	ctrl.move_character("Right", board)
	_check("scrap spikes prepared lands", player.get_pos_x(), 2)
	_check("scrap spikes prepared no damage", player.get_hp(), 10)
	_check("scrap spikes prepared no poison", player.has_effect("poisoned"), false)

	spike_state.state = "on"
	_reset_test_actor(player)
	ctrl.move_character("Right", board)
	_check("scrap spikes on lands", player.get_pos_x(), 2)
	_check("scrap spikes base direct hp", player.get_hp(), 9)
	_check("scrap spikes base poisons", player.has_effect("poisoned"), true)
	_check("scrap spikes base poison duration", player.get_effect_time("poisoned"), 20.0)
	_check("scrap spikes obstacle remains", board[2][1].get_obstacletype(), "scrap_spikes")

	_reset_test_actor(player)
	player.set_ap(1)
	ctrl.move_character("Right", board)
	_check("scrap spikes ap stops lands", player.get_pos_x(), 2)
	_check("scrap spikes ap stops hp", player.get_hp(), 10)
	_check("scrap spikes ap spent", player.get_ap(), 0)
	_check("scrap spikes ap no poison", player.has_effect("poisoned"), false)

	_reset_test_actor(player)
	player.set_sp(1)
	ctrl.move_character("Right", board)
	_check("scrap spikes bypass sp lands", player.get_pos_x(), 2)
	_check("scrap spikes bypass sp hp", player.get_hp(), 9)
	_check("scrap spikes bypass sp keeps sp", player.get_sp(), 1)
	_check("scrap spikes bypass sp poisons", player.has_effect("poisoned"), true)

	_reset_test_actor(player)
	player.inventory.append("protection")
	ctrl.move_character("Right", board)
	_check("scrap spikes protection still damages", player.get_hp(), 9)
	_check("scrap spikes protection no poison", player.has_effect("poisoned"), false)

	_reset_test_actor(player)
	player.inventory.append("stealth")
	ctrl.move_character("Right", board)
	_check("scrap spikes stealth lands", player.get_pos_x(), 2)
	_check("scrap spikes stealth no damage", player.get_hp(), 10)
	_check("scrap spikes stealth no poison", player.has_effect("poisoned"), false)

	# Poison granted by the spikes expires normally.
	spike_state.state = "on"
	_reset_test_actor(player)
	ctrl.move_character("Right", board)
	player.tick_effects(19.9)
	_check("scrap spikes poison still active", player.has_effect("poisoned"), true)
	player.tick_effects(0.2)
	_check("scrap spikes poison expires", player.has_effect("poisoned"), false)

	AudioManager.stop_all_sfx()
	await get_tree().create_timer(0.25).timeout
	for node in spawned:
		if is_instance_valid(node):
			node.free()


# ======================= GEYSER =======================

func _test_geyser() -> void:
	var spawned: Array = []

	# ----- Definition -----
	var definition: Dictionary = BoardController.get_hazard_definition("geyser")
	_check("geyser definition family", definition.get("family", ""), "pipe")
	_check("geyser definition zone", definition.get("zone", ""), "snow")
	_check("geyser definition weight", float(definition.get("weight", 0.0)), 0.15)
	_check("geyser definition min level", int(definition.get("min_level", 0)), 5)
	_check("old heiser definition gone", BoardController.get_hazard_definition("heiser"), {})

	# ----- Off state, hazard count around it and hidden tile -----
	var board := _new_board(5)
	var player := _new_character(10)
	player.set_pos_x(4)
	player.set_pos_y(4)
	var board_ctrl := BoardController.new(player)
	board[2][2].set_hazardtype("geyser")
	board[2][2].set_hide(true)
	board = board_ctrl.track_hazard_count(board)
	_check("geyser starts off", board[2][2].get_geyser_state(), "off")
	_check("geyser off hidden", board[2][2].is_hide(), true)
	_check("geyser off no smoke", board[2][2].is_smoke(), false)
	for dx in [-1, 0, 1]:
		for dy in [-1, 0, 1]:
			if dx == 0 and dy == 0:
				continue
			_check(
				"geyser hazardcount neighbor %d,%d" % [dx, dy],
				board[2 + dx][2 + dy].get_hazardcount(),
				1
			)

	# ----- Cycle: off 5s -> boiling 10s -> on 5s -> off -----
	board[2][2].set_tileheight(1)
	board[1][2].set_tileheight(2)
	var fake := FakeGameManager.new()
	fake.board = board
	fake.player = player
	var controller = GeyserController.new(fake)
	_check("geyser setup count", controller.setup_board(board), 1)
	_check("geyser setup state off", controller.get_state_at(2, 2), "off")
	_check("geyser setup duration off", controller.get_phase_time_left_at(2, 2), 5.0)
	_check("geyser setup audio inactive", AudioManager.is_geyser_loop_active(), false)

	controller.advance(4.9)
	_check("geyser stays off before 5s", controller.get_state_at(2, 2), "off")
	controller.advance(0.1)
	_check("geyser enters boiling at 5s", controller.get_state_at(2, 2), "boiling")
	_check("geyser boiling duration", controller.get_phase_time_left_at(2, 2), 10.0)
	_check("geyser boiling tile state", board[2][2].get_geyser_state(), "boiling")
	_check("geyser boiling center smoke", board[2][2].get_geyser_smoke_state(), "boiling")
	_check("geyser boiling center sprite", board[2][2].get_smoke_sprite_name(), "geyser_smoke")
	_check("geyser boiling edge smoke", board[3][2].get_geyser_smoke_state(), "boiling")
	_check("geyser boiling diagonal smoke", board[1][1].get_geyser_smoke_state(), "boiling")
	_check("geyser boiling respects height", board[1][2].is_smoke(), false)
	_check("geyser boiling outside radius", board[0][2].is_smoke(), false)
	_check("geyser boiling audio active", AudioManager.is_geyser_loop_active(), true)
	_check("geyser boiling audio playing", AudioManager.is_geyser_loop_playing(), true)
	var geyser_stream = AudioManager.geyser_audio.stream
	_check("geyser audio stream loaded", geyser_stream != null, true)
	if geyser_stream != null:
		_check("geyser audio stream loops", bool(geyser_stream.get("loop")), true)

	controller.advance(10.0)
	_check("geyser enters on after boiling", controller.get_state_at(2, 2), "on")
	_check("geyser on duration", controller.get_phase_time_left_at(2, 2), 5.0)
	_check("geyser on center smoke", board[2][2].get_geyser_smoke_state(), "on")
	_check("geyser on center sprite", board[2][2].get_smoke_sprite_name(), "geyser_hotsmoke")
	_check("geyser on edge smoke", board[3][2].get_geyser_smoke_state(), "on")
	_check("geyser on respects height", board[1][2].is_smoke(), false)
	_check("geyser on audio active", AudioManager.is_geyser_loop_active(), true)

	controller.advance(5.0)
	_check("geyser cycles back off", controller.get_state_at(2, 2), "off")
	_check("geyser off duration after cycle", controller.get_phase_time_left_at(2, 2), 5.0)
	_check("geyser off clears center smoke", board[2][2].get_geyser_smoke_state(), "")
	_check("geyser off clears edge smoke", board[3][2].get_geyser_smoke_state(), "")
	_check("geyser off audio inactive", AudioManager.is_geyser_loop_active(), false)
	AudioManager.stop_geyser_loop()

	controller.advance(5.0)
	_check("geyser second cycle boiling", controller.get_state_at(2, 2), "boiling")
	var frozen_time: float = controller.get_phase_time_left_at(2, 2)
	controller.suspend()
	_check("geyser suspend inactive", controller.is_active(), false)
	_check("geyser suspend stops audio", AudioManager.is_geyser_loop_active(), false)
	controller.advance(20.0)
	_check("geyser suspend freezes phase", controller.get_state_at(2, 2), "boiling")
	_check("geyser suspend freezes timer", controller.get_phase_time_left_at(2, 2), frozen_time)
	controller.shutdown()
	_check("geyser shutdown inactive", controller.is_active(), false)
	_check("geyser shutdown clears registry", controller.get_geyser_count(), 0)
	_check("geyser shutdown stops loop", AudioManager.is_geyser_loop_playing(), false)
	controller.free()

	# Input lock / dialogs pause the real process tick.
	var paused_controller = GeyserController.new(fake)
	paused_controller.setup_board(board)
	fake.game_input_locked = true
	paused_controller._process(6.0)
	_check("geyser paused while input locked", paused_controller.get_state_at(2, 2), "off")
	fake.game_input_locked = false
	paused_controller._process(5.0)
	_check("geyser ticks once unlocked", paused_controller.get_state_at(2, 2), "boiling")
	paused_controller.shutdown()
	paused_controller.free()

	# ----- Hot smoke wins over boiling smoke on overlap -----
	var overlap := _new_board(5)
	overlap[1][2].set_hazardtype("geyser")
	overlap[1][2].set_geyser_state("boiling")
	overlap[2][2].set_hazardtype("geyser")
	overlap[2][2].set_geyser_state("on")
	BaseBoardController.apply_geyser_radius(overlap)
	_check("geyser overlap on wins", overlap[2][1].get_geyser_smoke_state(), "on")
	_check("geyser overlap hot sprite", overlap[2][1].get_smoke_sprite_name(), "geyser_hotsmoke")
	_check("geyser boiling-only tile stays boiling", overlap[0][2].get_geyser_smoke_state(), "boiling")
	_check("geyser boiling-only sprite", overlap[0][2].get_smoke_sprite_name(), "geyser_smoke")

	# Mommy clears geyser smoke and gets the updated phase on restore.
	overlap[0][2].clear_smoke_for_mommy()
	_check("mommy clears geyser smoke", overlap[0][2].get_geyser_smoke_state(), "")
	_check("mommy clear keeps normal smoke flag", overlap[0][2].smoke_cleared, true)
	overlap[1][2].set_geyser_state("on")
	BaseBoardController.apply_geyser_radius(overlap)
	_check("mommy cleared geyser stays clear", overlap[0][2].get_geyser_smoke_state(), "")
	_check("mommy cleared saves updated kind", overlap[0][2].cleared_geyser_smoke, "on")
	overlap[0][2].restore_cleared_smoke()
	_check("mommy restores updated geyser kind", overlap[0][2].get_geyser_smoke_state(), "on")
	_check("mommy restore clears smoke_cleared", overlap[0][2].was_smoke_cleared(), false)

	var mixed_tile := TileModel.new()
	mixed_tile.set_smoke(true)
	mixed_tile.set_geyser_smoke_state("boiling")
	mixed_tile.clear_smoke_for_mommy()
	_check("mommy clears both smoke kinds", mixed_tile.is_smoke(), false)
	_check("mommy clear saves normal smoke", mixed_tile.cleared_smoke, true)
	mixed_tile.restore_cleared_smoke()
	_check("mommy restores normal smoke", mixed_tile.smoke, true)
	_check("mommy restores geyser smoke kind", mixed_tile.get_geyser_smoke_state(), "boiling")

	# ----- Boiling: -20 frozen percentage points each second inside -----
	var boil_board := _new_board(5)
	boil_board[2][2].set_hazardtype("geyser")
	boil_board[2][2].set_geyser_state("boiling")
	var boil_player := _new_character(10)
	boil_player.set_pos_x(2)
	boil_player.set_pos_y(2)
	boil_player.add_frozen(50)
	var boil_fake := FakeGameManager.new()
	boil_fake.board = boil_board
	boil_fake.player = boil_player
	var boil_ctrl := GeyserController.new(boil_fake)
	boil_ctrl.restore_board(boil_board)
	boil_ctrl.advance(0.5)
	_check("geyser boiling half second no thaw", boil_player.get_frozen_percent(), 50)
	boil_ctrl.advance(0.5)
	_check("geyser boiling reduces frozen 20", boil_player.get_frozen_percent(), 30)
	boil_ctrl.advance(1.0)
	_check("geyser boiling reduces frozen second tick", boil_player.get_frozen_percent(), 10)
	boil_ctrl.advance(1.0)
	_check("geyser boiling clears frozen", boil_player.get_frozen_percent(), 0)
	_check("geyser boiling removes frozen effect", boil_player.has_effect("frozen"), false)

	boil_player.set_frozen_percent(75)
	boil_player.set_pos_x(0)
	boil_player.set_pos_y(0)
	boil_ctrl.restore_board(boil_board)
	boil_ctrl.advance(1.5)
	_check("geyser boiling outside no thaw", boil_player.get_frozen_percent(), 75)
	boil_player.set_pos_x(2)
	boil_player.set_pos_y(2)
	boil_ctrl.advance(0.5)
	boil_player.set_pos_x(0)
	boil_player.set_pos_y(0)
	boil_ctrl.advance(0.5)
	boil_player.set_pos_x(2)
	boil_player.set_pos_y(2)
	boil_ctrl.advance(0.5)
	_check("geyser boiling accumulator resets outside", boil_player.get_frozen_percent(), 75)
	boil_ctrl.advance(0.5)
	_check("geyser boiling resumes thaw after re-enter", boil_player.get_frozen_percent(), 55)
	boil_ctrl.shutdown()
	boil_ctrl.free()

	# ----- On: -1 HP each second inside, ignoring AP/SP -----
	var hot_board := _new_board(5)
	hot_board[2][2].set_hazardtype("geyser")
	hot_board[2][2].set_geyser_state("on")
	var hot_player := _new_character(5)
	hot_player.set_limit_hp(5)
	hot_player.set_hp(5)
	hot_player.set_limit_ap(5)
	hot_player.set_ap(5)
	hot_player.set_limit_sp(5)
	hot_player.set_sp(5)
	hot_player.set_pos_x(2)
	hot_player.set_pos_y(2)
	hot_player.add_frozen(50)
	var hot_fake := FakeGameManager.new()
	hot_fake.board = hot_board
	hot_fake.player = hot_player
	var hot_ctrl_node := CharacterController.new(hot_player, null, hot_fake)
	add_child(hot_ctrl_node)
	spawned.append(hot_ctrl_node)
	hot_fake.char_ctrl = hot_ctrl_node
	var hot_ctrl := GeyserController.new(hot_fake)
	hot_ctrl.restore_board(hot_board)
	hot_ctrl.advance(0.5)
	_check("geyser hot half second no damage", hot_player.get_hp(), 5)
	hot_ctrl.advance(0.5)
	_check("geyser hot deals 1 hp", hot_player.get_hp(), 4)
	_check("geyser hot ignores ap", hot_player.get_ap(), 5)
	_check("geyser hot ignores sp", hot_player.get_sp(), 5)
	_check("geyser hot records damage taken", hot_player.get_damage_taken(), 1)
	_check("geyser hot reduces frozen 40", hot_player.get_frozen_percent(), 10)
	_check("geyser hot first tick no burned", hot_player.has_effect("burned"), false)
	hot_ctrl.advance(0.5)
	_check("geyser hot half second no extra damage", hot_player.get_hp(), 4)
	hot_ctrl.advance(0.5)
	_check("geyser hot second tick damage", hot_player.get_hp(), 3)
	_check("geyser hot second tick clears frozen", hot_player.get_frozen_percent(), 0)
	_check("geyser hot second tick applies burned", hot_player.has_effect("burned"), true)
	_check("geyser hot burned starts 3 turns", hot_player.get_effect_time("burned"), 3.0)

	hot_player.set_pos_x(4)
	hot_player.set_pos_y(4)
	hot_ctrl.advance(1.5)
	_check("geyser hot outside no damage", hot_player.get_hp(), 3)
	hot_player.set_pos_x(2)
	hot_player.set_pos_y(2)
	hot_ctrl.restore_board(hot_board)
	hot_player.set_hp(1)
	hot_ctrl.advance(1.0)
	_check("geyser hot kills at last hp", hot_player.get_hp(), 0)
	_check("geyser hot marks dead", hot_player.is_alive(), false)
	_check("geyser hot triggers game over", hot_fake.game_over_calls, 1)
	hot_ctrl.shutdown()
	hot_ctrl.free()
	hot_fake.char_ctrl = null

	# ----- On: frozen >= 1% prevents burned on the 2nd tick -----
	var hot_frozen_board := _new_board(5)
	hot_frozen_board[2][2].set_hazardtype("geyser")
	hot_frozen_board[2][2].set_geyser_state("on")
	var hot_frozen_player := _new_character(5)
	hot_frozen_player.set_limit_hp(5)
	hot_frozen_player.set_hp(5)
	hot_frozen_player.set_pos_x(2)
	hot_frozen_player.set_pos_y(2)
	hot_frozen_player.add_frozen(100)
	var hot_frozen_fake := FakeGameManager.new()
	hot_frozen_fake.board = hot_frozen_board
	hot_frozen_fake.player = hot_frozen_player
	var hot_frozen_ctrl := GeyserController.new(hot_frozen_fake)
	hot_frozen_ctrl.restore_board(hot_frozen_board)
	hot_frozen_ctrl.advance(1.0)
	_check("geyser hot frozen 100 tick1 thaws 40", hot_frozen_player.get_frozen_percent(), 60)
	_check("geyser hot frozen 100 tick1 no burned", hot_frozen_player.has_effect("burned"), false)
	hot_frozen_ctrl.advance(1.0)
	_check("geyser hot frozen 100 tick2 thaws 40", hot_frozen_player.get_frozen_percent(), 20)
	_check("geyser hot frozen 100 tick2 no burned", hot_frozen_player.has_effect("burned"), false)
	hot_frozen_ctrl.shutdown()
	hot_frozen_ctrl.free()

	# ----- On: puddle-family tile prevents burned on the 2nd tick -----
	var hot_puddle_board := _new_board(5)
	hot_puddle_board[2][2].set_hazardtype("geyser")
	hot_puddle_board[2][2].set_geyser_state("on")
	hot_puddle_board[2][2].set_obstacletype("puddle")
	var hot_puddle_player := _new_character(5)
	hot_puddle_player.set_limit_hp(5)
	hot_puddle_player.set_hp(5)
	hot_puddle_player.set_pos_x(2)
	hot_puddle_player.set_pos_y(2)
	var hot_puddle_fake := FakeGameManager.new()
	hot_puddle_fake.board = hot_puddle_board
	hot_puddle_fake.player = hot_puddle_player
	var hot_puddle_ctrl := GeyserController.new(hot_puddle_fake)
	hot_puddle_ctrl.restore_board(hot_puddle_board)
	_check("geyser hot evaporates puddle", hot_puddle_board[2][2].get_obstacletype(), "none")
	# Recreate the puddle after the radius pass to keep covering the
	# defensive puddle-family guard on burned.
	hot_puddle_board[2][2].set_obstacletype("puddle")
	hot_puddle_ctrl.advance(2.0)
	_check("geyser hot puddle still damages", hot_puddle_player.get_hp(), 3)
	_check("geyser hot puddle prevents burned", hot_puddle_player.has_effect("burned"), false)
	hot_puddle_ctrl.shutdown()
	hot_puddle_ctrl.free()

	# ----- Single shared loop with 100 geysers -----
	var old_sfx_enabled: bool = AudioManager.sfx_enabled
	var old_sfx_volume: float = AudioManager.sfx_volume
	AudioManager.sfx_enabled = true
	AudioManager.sfx_volume = 0.3
	var audio_board := _new_board(12)
	var placed: int = 0
	for x in range(12):
		for y in range(12):
			if placed < 100:
				audio_board[x][y].set_hazardtype("geyser")
				placed += 1
	var audio_player := _new_character(10)
	audio_player.set_pos_x(11)
	audio_player.set_pos_y(11)
	var audio_fake := FakeGameManager.new()
	audio_fake.board = audio_board
	audio_fake.player = audio_player
	var audio_ctrl := GeyserController.new(audio_fake)
	_check("geyser audio 100 registered", audio_ctrl.setup_board(audio_board), 100)
	_check("geyser audio starts stopped", AudioManager.is_geyser_loop_playing(), false)
	audio_ctrl.advance(5.0)
	_check("geyser audio active when boiling", AudioManager.is_geyser_loop_active(), true)
	_check("geyser audio playing when boiling", AudioManager.is_geyser_loop_playing(), true)
	var same_stream_players: int = 0
	for child in AudioManager.get_children():
		if child is AudioStreamPlayer and child.playing and child.stream == AudioManager.geyser_audio.stream:
			same_stream_players += 1
	_check("geyser audio single player for 100 geysers", same_stream_players, 1)
	var pooled_geyser: int = 0
	for pooled in AudioManager._sfx_pool:
		if pooled.playing and pooled.stream == AudioManager.geyser_audio.stream:
			pooled_geyser += 1
	_check("geyser audio is not pooled", pooled_geyser, 0)
	audio_ctrl.advance(10.0)
	_check("geyser audio remains active on", AudioManager.is_geyser_loop_active(), true)
	audio_ctrl.advance(5.0)
	_check("geyser audio stops when all off", AudioManager.is_geyser_loop_active(), false)
	audio_ctrl.shutdown()
	_check("geyser audio shutdown stops player", AudioManager.is_geyser_loop_playing(), false)
	audio_ctrl.free()
	AudioManager.sfx_enabled = old_sfx_enabled
	AudioManager.sfx_volume = old_sfx_volume

	# ----- Movement: geyser blocks like a pipe, Scout crosses -----
	var scenario: Array = _make_movement_scenario(5, spawned)
	var move_board: Array = scenario[0]
	var move_player: CharacterModel = scenario[1]
	var move_ctrl: CharacterController = scenario[2]
	move_board[1][0].set_hazardtype("geyser")
	move_ctrl.move_character("Right", move_board)
	_check("geyser blocks movement like pipe", move_player.get_pos_x(), 0)
	move_player.set_ability_id(4)
	move_ctrl.move_character("Right", move_board)
	_check("scout crosses geyser", move_player.get_pos_x(), 1)

	await get_tree().create_timer(0.2).timeout
	for node in spawned:
		if is_instance_valid(node):
			node.free()


# ======================= BURNED TURNS =======================

func _test_burned() -> void:
	var spawned: Array = []

	# Burned deals -1 HP per player turn ignoring AP/SP and expires
	# after 3 turns.
	var board := _new_board(5)
	var player := _new_character(10)
	player.set_pos_x(1)
	player.set_pos_y(1)
	player.set_ap(5)
	player.set_sp(5)
	var fake := FakeRulesManager.new()
	fake.player = player
	fake.board = board
	fake.board_ctrl = StubVisionBoardCtrl.new()
	fake.turn_manager = TurnManager.new()
	var ctrl := CharacterController.new(player, fake.board_ctrl, fake)
	add_child(ctrl)
	spawned.append(ctrl)
	fake.char_ctrl = ctrl
	var rules := GameRules.new(fake)

	player.apply_burned()
	_check("burned rules starts 3 turns", player.get_effect_time("burned"), 3.0)
	rules.handle_input("Right")
	_check("burned turn1 hp", player.get_hp(), 9)
	_check("burned turn1 ignores ap", player.get_ap(), 5)
	_check("burned turn1 ignores sp", player.get_sp(), 5)
	_check("burned turn1 damage taken", player.get_damage_taken(), 1)
	_check("burned turn1 leaves 2", player.get_effect_time("burned"), 2.0)
	_check("burned turn1 amount 2", int(player.get_effect("burned").get("amount", 0)), 2)
	rules.handle_input("Right")
	_check("burned turn2 hp", player.get_hp(), 8)
	_check("burned turn2 leaves 1", player.get_effect_time("burned"), 1.0)
	rules.handle_input("Left")
	_check("burned turn3 hp", player.get_hp(), 7)
	_check("burned removed after turn3", player.has_effect("burned"), false)
	rules.handle_input("Left")
	_check("burned no damage after expiry", player.get_hp(), 7)

	# Stucked turns still tick burned.
	player.apply_burned()
	player.add_effect("stucked", 0.0, 1)
	rules.handle_input("Right")
	_check("burned stucked no move", player.get_pos_x(), 1)
	_check("burned stucked hp", player.get_hp(), 6)
	_check("burned stucked leaves 2", player.get_effect_time("burned"), 2.0)
	_check("burned stucked consumed", player.has_effect("stucked"), false)

	# Frozen >= 1% cancels burned before it can deal turn damage.
	player.set_frozen_percent(0)
	player.add_frozen(5)
	player.add_effect("burned", 3.0, 3)
	var hp_before: int = player.get_hp()
	rules.handle_input("Left")
	_check("burned frozen cancels on turn", player.has_effect("burned"), false)
	_check("burned frozen no turn damage", player.get_hp(), hp_before)

	# Standing on a puddle-family tile at turn start cancels burned.
	var puddle_start_board := _new_board(5)
	puddle_start_board[1][1].set_obstacletype("puddle")
	var puddle_start_player := _new_character(10)
	puddle_start_player.set_pos_x(1)
	puddle_start_player.set_pos_y(1)
	var puddle_start_fake := FakeRulesManager.new()
	puddle_start_fake.player = puddle_start_player
	puddle_start_fake.board = puddle_start_board
	puddle_start_fake.board_ctrl = StubVisionBoardCtrl.new()
	puddle_start_fake.turn_manager = TurnManager.new()
	var puddle_start_ctrl := CharacterController.new(puddle_start_player, puddle_start_fake.board_ctrl, puddle_start_fake)
	add_child(puddle_start_ctrl)
	spawned.append(puddle_start_ctrl)
	puddle_start_fake.char_ctrl = puddle_start_ctrl
	var puddle_start_rules := GameRules.new(puddle_start_fake)
	puddle_start_player.apply_burned()
	puddle_start_rules.handle_input("Right")
	_check("burned start puddle cancels", puddle_start_player.has_effect("burned"), false)
	_check("burned start puddle no damage", puddle_start_player.get_hp(), 10)

	# Touching a puddle during the move cancels burned immediately,
	# before the final-tile resolution and without turn damage.
	var puddle_board := _new_board(5)
	puddle_board[2][1].set_obstacletype("puddle")
	var puddle_player := _new_character(10)
	puddle_player.set_pos_x(1)
	puddle_player.set_pos_y(1)
	var puddle_fake := FakeRulesManager.new()
	puddle_fake.player = puddle_player
	puddle_fake.board = puddle_board
	puddle_fake.board_ctrl = StubVisionBoardCtrl.new()
	puddle_fake.turn_manager = TurnManager.new()
	var puddle_ctrl := CharacterController.new(puddle_player, puddle_fake.board_ctrl, puddle_fake)
	add_child(puddle_ctrl)
	spawned.append(puddle_ctrl)
	puddle_fake.char_ctrl = puddle_ctrl
	var puddle_rules := GameRules.new(puddle_fake)
	puddle_player.apply_burned()
	var puddle_deferred: bool = puddle_rules.handle_input("Right")
	_check("burned puddle slide deferred", puddle_deferred, true)
	_check("burned puddle slide end", puddle_player.get_pos_x(), 3)
	_check("burned puddle cancels on touch", puddle_player.has_effect("burned"), false)
	_check("burned puddle no turn damage", puddle_player.get_hp(), 10)
	puddle_rules.finish_deferred_tile_resolution()
	_check("burned puddle landing no damage", puddle_player.get_hp(), 10)

	# Ice puddle is also in the puddle family.
	var ice_board := _new_board(5)
	ice_board[2][1].set_obstacletype("ice_puddle")
	var ice_player := _new_character(10)
	ice_player.set_pos_x(1)
	ice_player.set_pos_y(1)
	var ice_fake := FakeRulesManager.new()
	ice_fake.player = ice_player
	ice_fake.board = ice_board
	ice_fake.board_ctrl = StubVisionBoardCtrl.new()
	ice_fake.turn_manager = TurnManager.new()
	var ice_ctrl := CharacterController.new(ice_player, ice_fake.board_ctrl, ice_fake)
	add_child(ice_ctrl)
	spawned.append(ice_ctrl)
	ice_fake.char_ctrl = ice_ctrl
	var ice_rules := GameRules.new(ice_fake)
	ice_player.apply_burned()
	_check("burned ice puddle slide deferred", ice_rules.handle_input("Right"), true)
	_check("burned ice puddle slide end", ice_player.get_pos_x(), 4)
	_check("burned ice puddle cancels on touch", ice_player.has_effect("burned"), false)
	_check("burned ice puddle no turn damage", ice_player.get_hp(), 10)
	ice_rules.finish_deferred_tile_resolution()

	# Lethal burned damage kills the player despite AP/SP.
	var lethal_board := _new_board(5)
	var lethal_player := _new_character(1)
	lethal_player.set_limit_hp(5)
	lethal_player.set_hp(1)
	lethal_player.set_pos_x(1)
	lethal_player.set_pos_y(1)
	lethal_player.set_ap(5)
	lethal_player.set_sp(5)
	var lethal_fake := FakeRulesManager.new()
	lethal_fake.player = lethal_player
	lethal_fake.board = lethal_board
	lethal_fake.board_ctrl = StubVisionBoardCtrl.new()
	lethal_fake.turn_manager = TurnManager.new()
	var lethal_ctrl := CharacterController.new(lethal_player, lethal_fake.board_ctrl, lethal_fake)
	add_child(lethal_ctrl)
	spawned.append(lethal_ctrl)
	lethal_fake.char_ctrl = lethal_ctrl
	var lethal_rules := GameRules.new(lethal_fake)
	lethal_player.apply_burned()
	lethal_rules.handle_input("Right")
	_check("burned lethal hp", lethal_player.get_hp(), 0)
	_check("burned lethal alive", lethal_player.is_alive(), false)
	_check("burned lethal game over", lethal_fake.game_over_calls > 0, true)

	for node in spawned:
		if is_instance_valid(node):
			node.free()


# ======================= HUD / RENDERER =======================

func _row_icon_path(row: Node, index: int) -> String:
	if index < 0 or index >= row.get_child_count():
		return ""
	var holder: Node = row.get_child(index)
	for child in holder.get_children():
		if child is TextureRect and child.texture != null:
			return child.texture.resource_path
	return ""


func _test_hud_and_renderer() -> void:
	var hud_scene = load("res://scenes/game/HUD.tscn")
	_check("hud floating scene loads", hud_scene != null, true)
	var hud = hud_scene.instantiate()
	add_child(hud)
	_check("hud broken heart texture", hud._tex_broken_health != null, true)
	_check("hud poison heart texture", hud._tex_poison_health != null, true)

	# Broken hearts render at the deepest slots; poisoned hearts differ.
	var heart_player := CharacterModel.new()
	heart_player.set_limit_hp(5)
	heart_player.set_limit_ap(5)
	heart_player.set_limit_sp(5)
	heart_player.set_hp(5)
	heart_player.apply_bleeding()
	_check("heart player slotted hp", heart_player.get_hp(), 4)
	hud._update_health(heart_player)
	_check("hud broken heart slot count", hud.hearts_row.get_child_count(), 5)
	_check("hud normal heart texture", _row_icon_path(hud.hearts_row, 0).ends_with("/health.png"), true)
	_check("hud broken heart texture slot", _row_icon_path(hud.hearts_row, 4).ends_with("/brokenhealth.png"), true)
	heart_player.add_effect("poisoned", 20.0)
	hud._update_health(heart_player)
	_check("hud poison heart texture slot", _row_icon_path(hud.hearts_row, 0).ends_with("/poisonhealth.png"), true)
	_check("hud poisoned broken slot stays broken", _row_icon_path(hud.hearts_row, 4).ends_with("/brokenhealth.png"), true)
	heart_player.decrement_hp(1)
	hud._update_health(heart_player)
	_check("hud empty heart texture", _row_icon_path(hud.hearts_row, 3).ends_with("/emptyhealth.png"), true)

	# Effect row floating ON: centered at the player's feet, criticized
	# joins the row and the portrait icon hides.
	var fx_player := CharacterModel.new()
	fx_player.set_limit_hp(5)
	fx_player.set_hp(5)
	fx_player.add_effect("poisoned", 20.0)
	fx_player.set_effect_time("poisoned", 15.0)
	fx_player.add_effect("tired")
	fx_player.set_criticized(true)
	var old_player = GameManager.player
	var old_config: Dictionary = GameManager.config.duplicate(true)
	GameManager.player = fx_player

	hud._floating_icons = false
	hud.set_floating_icons(true)
	hud._update_criticized(fx_player)
	hud._update_effects(fx_player)
	var row_children: Array = hud.effects_row.get_children()
	_check("floating effects count includes criticized", row_children.size(), 3)
	var effect_ids: Array = []
	for icon in row_children:
		effect_ids.append(str(icon.effect_id))
		if icon.effect_id == "poisoned":
			_check("poisoned effect texture", icon._texture != null and icon._texture.resource_path.ends_with("/poisoned.png"), true)
		elif icon.effect_id == "tired":
			_check("tired effect texture", icon._texture != null and icon._texture.resource_path.ends_with("/tired.png"), true)
		elif icon.effect_id == "criticized":
			_check("criticized effect texture", icon._texture != null and icon._texture.resource_path.ends_with("/criticized.png"), true)
	_check("floating row poisoned", effect_ids.has("poisoned"), true)
	_check("floating row tired", effect_ids.has("tired"), true)
	_check("floating row criticized", effect_ids.has("criticized"), true)
	_check("floating hides portrait criticized", hud.criticized_icon.visible, false)
	_check("floating row centered alignment", hud.effects_row.alignment, FlowContainer.ALIGNMENT_CENTER)
	var viewport_size: Vector2 = hud.get_viewport().get_visible_rect().size
	var expected_width: float = minf(500.0, maxf(viewport_size.x - 40.0, 100.0))
	_check("floating row centered x", hud.effects_row.position.x, viewport_size.x * 0.5 - expected_width * 0.5)
	_check("floating row below player", hud.effects_row.position.y, viewport_size.y * 0.55)
	_check("floating row does not cover portrait", Rect2(hud.effects_row.position, hud.effects_row.size).intersects(Rect2(hud.char_group.position, hud.char_group.size)), false)
	_check("floating icon size", hud.effects_row.get_child(0).custom_minimum_size.x, 34.0)

	# Effect row floating OFF: compact row by the portrait, dedicated
	# criticized icon visible, criticized not duplicated in the row.
	hud._floating_icons = true
	hud.set_floating_icons(false)
	hud._update_criticized(fx_player)
	hud._update_effects(fx_player)
	_check("portrait row alignment", hud.effects_row.alignment, FlowContainer.ALIGNMENT_BEGIN)
	_check("portrait row position", hud.effects_row.position, hud.char_group.position + Vector2(36, 94))
	_check("portrait row size", hud.effects_row.size, Vector2(112, 80))
	_check("portrait criticized visible", hud.criticized_icon.visible, true)
	_check("portrait row excludes criticized count", hud.effects_row.get_child_count(), 2)
	var off_ids: Array = []
	for icon in hud.effects_row.get_children():
		off_ids.append(str(icon.effect_id))
	_check("portrait row has poisoned", off_ids.has("poisoned"), true)
	_check("portrait row has tired", off_ids.has("tired"), true)
	_check("portrait row no criticized", off_ids.has("criticized"), false)
	_check("portrait icon size", hud.effects_row.get_child(0).custom_minimum_size.x, 28.0)

	fx_player.clear_effects()
	hud._update_effects(fx_player)
	_check("portrait row hidden with only criticized", hud.effects_row.visible, false)
	_check("portrait row cleared with only criticized", hud.effects_row.get_child_count(), 0)
	fx_player.set_criticized(false)
	hud._update_criticized(fx_player)
	_check("criticized clears when unflagged", hud.criticized_icon.visible, false)

	# Burned HUD indicator shrinks by turns, not by real time.
	var burned_player := CharacterModel.new()
	burned_player.set_limit_hp(5)
	burned_player.set_limit_ap(5)
	burned_player.set_limit_sp(5)
	burned_player.set_hp(5)
	burned_player.apply_burned()
	burned_player.tick_effects(5.0)
	hud._update_effects(burned_player)
	var burned_icon = hud._effect_icons.get("burned")
	_check("burned hud icon exists", burned_icon != null, true)
	if burned_icon != null:
		_check("burned hud icon texture", burned_icon._texture != null and burned_icon._texture.resource_path.ends_with("/burned.png"), true)
		_check("burned hud icon has timer", burned_icon._has_timer, true)
		_check("burned hud icon full after real time", burned_icon._remaining, 1.0)
	burned_player.advance_turn_effects()
	hud._update_effects(burned_player)
	if burned_icon != null:
		_check("burned hud icon two thirds after turn 1", burned_icon._remaining, 2.0 / 3.0)
	burned_player.advance_turn_effects()
	hud._update_effects(burned_player)
	if burned_icon != null:
		_check("burned hud icon one third after turn 2", burned_icon._remaining, 1.0 / 3.0)
	burned_player.advance_turn_effects()
	hud._update_effects(burned_player)
	_check("burned hud icon gone after 3 turns", hud._effect_icons.has("burned"), false)

	# Criticized alone with floating ON still shows as a row effect.
	fx_player.set_criticized(true)
	hud._floating_icons = false
	hud.set_floating_icons(true)
	hud._update_criticized(fx_player)
	hud._update_effects(fx_player)
	_check("floating criticized alone visible row", hud.effects_row.visible, true)
	_check("floating criticized alone count", hud.effects_row.get_child_count(), 1)

	# Current tile uses biome-first textures and marked/spike states.
	GameManager.config = {"zone": "desert"}
	var tile_board := _new_board(5)
	var tile_player := _new_character(10)
	tile_player.set_pos_x(1)
	tile_player.set_pos_y(1)
	var center_tile: TileModel = tile_board[1][1]
	center_tile.set_hazardtype("cactus")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current desert cactus", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/desert/cactus.png"), true)

	center_tile.set_hazardtype("nest")
	center_tile.set_marked(true)
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current marked nest", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/desert/nest_marked.png"), true)
	center_tile.set_jumpflagged(true)
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current marked jump nest", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/desert/nest_jumpmarked.png"), true)
	center_tile.set_jumpflagged(false)
	center_tile.set_marked(false)
	center_tile.set_unhideable(false)
	center_tile.set_hazardtype("nest_open")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current open nest", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/desert/nest_open.png"), true)

	center_tile.set_hazardtype("none")
	center_tile.set_obstacletype("spikes")
	center_tile.set_spike_state("on")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current spikes on", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/desert/spikes_on.png"), true)
	center_tile.set_spike_state("prepared")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current spikes prepared", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/desert/spikes_prepared.png"), true)
	center_tile.set_spike_state("off")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current spikes off", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/desert/spikes_off.png"), true)

	center_tile.set_obstacletype("puddle")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current puddle", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/desert/puddle.png"), true)

	GameManager.config = {"zone": "snow"}
	center_tile.set_obstacletype("ice_spikes")
	center_tile.set_spike_state("on")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current snow ice spikes", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/snow/ice_spikes_on.png"), true)

	center_tile.set_obstacletype("none")
	center_tile.set_hazardtype("mine")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current mine global fallback", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/mine.png"), true)

	GameManager.config = {"zone": "scrapland"}
	center_tile.set_hazardtype("armoredtus")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current scrapland armoredtus", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/scrapland/armoredtus.png"), true)

	center_tile.set_hazardtype("none")
	center_tile.set_obstacletype("scrap_spikes")
	center_tile.set_spike_state("on")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current scrapland scrap spikes on", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/scrapland/scrap_spikes_on.png"), true)
	center_tile.set_spike_state("prepared")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current scrapland scrap spikes prepared", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/scrapland/scrap_spikes_prepared.png"), true)
	center_tile.set_spike_state("off")
	hud._update_current_tile(tile_board, tile_player)
	_check("hud current scrapland scrap spikes off", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/scrapland/scrap_spikes_off.png"), true)
	GameManager.config = old_config

	# Mosquito geological alerts use puddle and barrel ids.
	var alert_player := _new_character(10)
	alert_player.set_ability_id(2)
	alert_player.set_pos_x(1)
	alert_player.set_pos_y(1)
	var alert_board := _new_board(5)
	alert_board[2][1].set_obstacletype("puddle")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert puddle visible", hud.geoobs_alert.visible, true)
	_check("alert puddle art", hud.geoobs_alert.texture != null and hud.geoobs_alert.texture.resource_path.ends_with("/obsriver.png"), true)
	alert_board[1][2].set_obstacletype("spikes")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert puddle spikes mixed", hud.geoobs_alert.texture != null and hud.geoobs_alert.texture.resource_path.ends_with("/obsmixed.png"), true)
	alert_board[2][1].set_obstacletype("none")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert spikes pit art", hud.geoobs_alert.texture != null and hud.geoobs_alert.texture.resource_path.ends_with("/obspit.png"), true)
	alert_board[1][2].set_obstacletype("scrap_spikes")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert scrap spikes pit art", hud.geoobs_alert.texture != null and hud.geoobs_alert.texture.resource_path.ends_with("/obspit.png"), true)
	alert_board[2][1].set_obstacletype("puddle")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert puddle scrap spikes mixed", hud.geoobs_alert.texture != null and hud.geoobs_alert.texture.resource_path.ends_with("/obsmixed.png"), true)

	alert_board = _new_board(5)
	alert_board[2][1].set_obstacletype("pit")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert pit art", hud.geoobs_alert.texture != null and hud.geoobs_alert.texture.resource_path.ends_with("/obspit.png"), true)

	alert_board = _new_board(5)
	alert_board[2][1].set_hazardtype("barrel")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert barrel hazard visible", hud.geohaz_alert.visible, true)
	_check("alert barrel damage art", hud.geohaz_alert.texture != null and hud.geohaz_alert.texture.resource_path.ends_with("/damage.png"), true)
	_check("alert barrel no obstacle alert", hud.geoobs_alert.visible, false)
	alert_board[1][2].set_hazardtype("mine")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert mixed hazard art", hud.geohaz_alert.texture != null and hud.geohaz_alert.texture.resource_path.ends_with("/mixed.png"), true)
	alert_board = _new_board(5)
	alert_board[2][1].set_hazardtype("armoredtus")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert armoredtus hazard visible", hud.geohaz_alert.visible, true)
	_check("alert armoredtus damage art", hud.geohaz_alert.texture != null and hud.geohaz_alert.texture.resource_path.ends_with("/damage.png"), true)
	_check("alert armoredtus no obstacle alert", hud.geoobs_alert.visible, false)
	alert_board = _new_board(5)
	alert_board[2][1].set_hazardtype("mine")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert kill hazard art", hud.geohaz_alert.texture != null and hud.geohaz_alert.texture.resource_path.ends_with("/kill.png"), true)
	alert_board[2][1].set_hazardtype("bandit")
	alert_board[2][1].set_hazardlive(true)
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert live hazard art", hud.geohaz_alert.texture != null and hud.geohaz_alert.texture.resource_path.ends_with("/live.png"), true)
	alert_board = _new_board(5)
	alert_board[2][1].set_damageratio(true)
	hud._update_geological_alert(alert_board, alert_player)
	_check("alert toxic radius damage art", hud.geohaz_alert.texture != null and hud.geohaz_alert.texture.resource_path.ends_with("/damage.png"), true)
	alert_player.set_ability_id(0)
	alert_board = _new_board(5)
	alert_board[2][1].set_hazardtype("mine")
	alert_board[1][2].set_obstacletype("puddle")
	hud._update_geological_alert(alert_board, alert_player)
	_check("alerts hidden for non mosquito hazard", hud.geohaz_alert.visible, false)
	_check("alerts hidden for non mosquito obstacle", hud.geoobs_alert.visible, false)

	GameManager.player = old_player
	hud.free()

	# TileRenderer loads biome textures first and global fallbacks, and
	# resolves marked nest / spike states.
	var tile_renderer = load("res://scripts/views/TileRenderer.gd").new()
	var render_board := _new_board(3)
	tile_renderer.set_board(render_board)
	tile_renderer.set_player(_new_character(10))
	tile_renderer.init_renderer("desert")
	var desert_cactus = tile_renderer.get_texture("cactus")
	var desert_puddle = tile_renderer.get_texture("puddle")
	var desert_spikes_on = tile_renderer.get_texture("spikes_on")
	var global_mine = tile_renderer.get_texture("mine")
	_check("renderer desert cactus loaded", desert_cactus != null and desert_cactus.resource_path.ends_with("/tiles/desert/cactus.png"), true)
	_check("renderer desert puddle loaded", desert_puddle != null and desert_puddle.resource_path.ends_with("/tiles/desert/puddle.png"), true)
	_check("renderer desert spikes loaded", desert_spikes_on != null and desert_spikes_on.resource_path.ends_with("/tiles/desert/spikes_on.png"), true)
	_check("renderer global mine fallback", global_mine != null and global_mine.resource_path.ends_with("/tiles/mine.png"), true)
	_check("renderer old river texture gone", tile_renderer.get_texture("river"), null)

	var state_tile := TileModel.new()
	state_tile.set_obstacletype("spikes")
	state_tile.set_spike_state("off")
	_check("renderer spikes off name", tile_renderer.get_obstacle_sprite_name(state_tile), "spikes_off")
	state_tile.set_spike_state("prepared")
	_check("renderer spikes prepared name", tile_renderer.get_obstacle_sprite_name(state_tile), "spikes_prepared")
	state_tile.set_spike_state("on")
	_check("renderer spikes on name", tile_renderer.get_obstacle_sprite_name(state_tile), "spikes_on")
	state_tile.set_obstacletype("puddle")
	_check("renderer puddle obstacle name", tile_renderer.get_obstacle_sprite_name(state_tile), "puddle")
	state_tile.set_obstacletype("quicksand")
	_check("renderer quicksand obstacle name", tile_renderer.get_obstacle_sprite_name(state_tile), "quicksand")

	state_tile.set_obstacletype("none")
	state_tile.set_hazardtype("nest")
	_check("renderer nest base name", tile_renderer.get_hazard_sprite_name(state_tile), "nest")
	state_tile.set_marked(true)
	_check("renderer marked nest name", tile_renderer.get_hazard_sprite_name(state_tile), "nest_marked")
	state_tile.set_jumpflagged(true)
	_check("renderer marked jump nest name", tile_renderer.get_hazard_sprite_name(state_tile), "nest_jumpmarked")
	state_tile.set_jumpflagged(false)
	state_tile.set_marked(false)
	state_tile.set_hazardtype("nest_open")
	_check("renderer open nest name", tile_renderer.get_hazard_sprite_name(state_tile), "nest_open")

	tile_renderer.init_renderer("snow")
	var stalagmite_tex = tile_renderer.get_texture("stalagmite")
	var ice_spikes_on = tile_renderer.get_texture("ice_spikes_on")
	var ice_spikes_hide = tile_renderer.get_texture("ice_spikes_hide")
	_check("renderer snow stalagmite loaded", stalagmite_tex != null and stalagmite_tex.resource_path.ends_with("/tiles/snow/stalagmite.png"), true)
	_check("renderer snow ice spikes loaded", ice_spikes_on != null and ice_spikes_on.resource_path.ends_with("/tiles/snow/ice_spikes_on.png"), true)
	_check("renderer snow ice spikes hide loaded", ice_spikes_hide != null and ice_spikes_hide.resource_path.ends_with("/tiles/snow/ice_spikes_hide.png"), true)
	state_tile.set_hazardtype("none")
	state_tile.set_obstacletype("ice_spikes")
	state_tile.set_spike_state("on")
	_check("renderer ice spikes on name", tile_renderer.get_obstacle_sprite_name(state_tile), "ice_spikes_on")
	tile_renderer.init_renderer("scrapland")
	var armoredtus_tex = tile_renderer.get_texture("armoredtus")
	_check("renderer scrapland armoredtus loaded", armoredtus_tex != null and armoredtus_tex.resource_path.ends_with("/tiles/scrapland/armoredtus.png"), true)
	state_tile.set_hazardtype("armoredtus")
	state_tile.set_obstacletype("none")
	_check("renderer armoredtus name", tile_renderer.get_hazard_sprite_name(state_tile), "armoredtus")
	var scrap_spikes_off = tile_renderer.get_texture("scrap_spikes_off")
	var scrap_spikes_prepared = tile_renderer.get_texture("scrap_spikes_prepared")
	var scrap_spikes_on = tile_renderer.get_texture("scrap_spikes_on")
	var scrap_spikes_hide = tile_renderer.get_texture("scrap_spikes_hide")
	_check("renderer scrapland scrap spikes off loaded", scrap_spikes_off != null and scrap_spikes_off.resource_path.ends_with("/tiles/scrapland/scrap_spikes_off.png"), true)
	_check("renderer scrapland scrap spikes prepared loaded", scrap_spikes_prepared != null and scrap_spikes_prepared.resource_path.ends_with("/tiles/scrapland/scrap_spikes_prepared.png"), true)
	_check("renderer scrapland scrap spikes on loaded", scrap_spikes_on != null and scrap_spikes_on.resource_path.ends_with("/tiles/scrapland/scrap_spikes_on.png"), true)
	_check("renderer scrapland scrap spikes hide loaded", scrap_spikes_hide != null and scrap_spikes_hide.resource_path.ends_with("/tiles/scrapland/scrap_spikes_hide.png"), true)
	state_tile.set_hazardtype("none")
	state_tile.set_obstacletype("scrap_spikes")
	state_tile.set_spike_state("off")
	_check("renderer scrap spikes off name", tile_renderer.get_obstacle_sprite_name(state_tile), "scrap_spikes_off")
	state_tile.set_spike_state("prepared")
	_check("renderer scrap spikes prepared name", tile_renderer.get_obstacle_sprite_name(state_tile), "scrap_spikes_prepared")
	state_tile.set_spike_state("on")
	_check("renderer scrap spikes on name", tile_renderer.get_obstacle_sprite_name(state_tile), "scrap_spikes_on")
	tile_renderer.free()


# ======================= CHARACTER EFFECTS =======================

func _test_character_effects() -> void:
	var old_player = GameManager.player
	var renderer = load("res://scripts/views/TileRenderer.gd").new()
	add_child(renderer)
	var board := _new_board(5)
	var player := _new_character(10)
	player.set_type("chef")
	player.set_pos_x(1)
	player.set_pos_y(1)
	renderer.init_renderer("snow")
	renderer.set_board(board)
	renderer.set_player(player)
	GameManager.player = player

	var anim_sprite := Sprite2D.new()
	add_child(anim_sprite)
	var effects = load("res://scripts/interface/game/CharacterEffects.gd").new()
	add_child(effects)
	effects.setup(renderer, anim_sprite)

	_check("character effects burned shader exists", ResourceLoader.exists("res://shaders/burned_effect.gdshader"), true)
	_check("character effects frozen shader exists", ResourceLoader.exists("res://shaders/frozen_effect.gdshader"), true)
	_check("character effects no material initially", anim_sprite.material, null)
	_check("character effects no overlay initially", effects._overlay == null or not effects._overlay.visible, true)

	# Burned is a unique on/off overlay on both the moving sprite and
	# the static player overlay.
	player.apply_burned()
	effects.refresh()
	var burned_mat = effects._burned_mat
	_check("burned shader loaded", burned_mat != null and burned_mat.shader != null and burned_mat.shader.resource_path.ends_with("/burned_effect.gdshader"), true)
	_check("burned shader amount on", float(burned_mat.get_shader_parameter("burned_amount")), 1.0)
	_check("burned material on anim sprite", anim_sprite.material, burned_mat)
	_check("burned static overlay exists", effects._overlay != null, true)
	_check("burned static overlay visible", effects._overlay.visible, true)
	_check("burned static overlay material", effects._overlay.material, burned_mat)
	_check("burned static overlay texture", effects._overlay.texture, renderer.get_player_texture())
	_check("burned static overlay sector", effects._overlay.get_parent(), renderer.get_sector_for_cell(Vector2i(1, 1)))
	var expected: Dictionary = renderer.get_player_static_transform(Vector2i(1, 1))
	_check("burned static overlay position", effects._overlay.position, expected["position"])
	_check("burned static overlay scale", effects._overlay.scale, expected["scale"])

	# Reapplying burned never stacks a second overlay or changes its state.
	player.apply_burned()
	effects.refresh()
	_check("burned unique amount", float(burned_mat.get_shader_parameter("burned_amount")), 1.0)
	_check("burned unique material", anim_sprite.material, burned_mat)

	# Refreshing overlay state never dirties board sectors.
	for sector in renderer.sectors:
		sector.dirty_marks = 0
	effects.refresh()
	var any_dirty: bool = false
	for sector in renderer.sectors:
		if sector.dirty_marks != 0:
			any_dirty = true
	_check("character effects keep sectors clean", any_dirty, false)

	# During movement the static player is hidden and AnimSprite carries
	# the effect; the static overlay comes back when the animation ends.
	renderer.hide_static_player = true
	effects.refresh()
	_check("burned overlay hidden while animating", effects._overlay.visible, false)
	_check("burned anim sprite keeps material while animating", anim_sprite.material, burned_mat)
	renderer.hide_static_player = false
	effects.refresh()
	_check("burned overlay restored after animation", effects._overlay.visible, true)

	# Overlay follows the player cell.
	player.set_pos_x(2)
	player.set_pos_y(2)
	effects.refresh()
	var moved: Dictionary = renderer.get_player_static_transform(Vector2i(2, 2))
	_check("burned overlay follows player", effects._overlay.position, moved["position"])

	# Static player is not drawn on smoke tiles, so the overlay hides too.
	board[2][2].set_smoke(true)
	effects.refresh()
	_check("burned overlay hidden on smoke", effects._overlay.visible, false)
	board[2][2].set_smoke(false)
	effects.refresh()

	# Removing burned clears both materials and resets the shader param.
	player.remove_effect("burned")
	effects.refresh()
	_check("burned material removed from anim sprite", anim_sprite.material, null)
	_check("burned shader amount off", float(burned_mat.get_shader_parameter("burned_amount")), 0.0)
	_check("burned overlay hidden after removal", effects._overlay.visible, false)
	_check("burned overlay material cleared", effects._overlay.material, null)

	# Frozen overlay strength follows the frozen percentage.
	player.set_pos_x(1)
	player.set_pos_y(1)
	player.set_frozen_percent(25)
	effects.refresh()
	var frozen_mat = effects._frozen_mat
	_check("frozen shader loaded", frozen_mat != null and frozen_mat.shader != null and frozen_mat.shader.resource_path.ends_with("/frozen_effect.gdshader"), true)
	_check("frozen material on anim sprite", anim_sprite.material, frozen_mat)
	_check("frozen shader amount 25%", float(frozen_mat.get_shader_parameter("frozen_amount")), 0.25)
	_check("frozen overlay visible", effects._overlay.visible, true)
	_check("frozen overlay material", effects._overlay.material, frozen_mat)
	player.set_frozen_percent(60)
	effects.refresh()
	_check("frozen shader amount 60%", float(frozen_mat.get_shader_parameter("frozen_amount")), 0.6)
	_check("burned rejected while frozen", player.apply_burned(), false)
	player.set_frozen_percent(0)
	effects.refresh()
	_check("frozen material removed", anim_sprite.material, null)
	_check("frozen shader amount off", float(frozen_mat.get_shader_parameter("frozen_amount")), 0.0)
	_check("frozen overlay hidden", effects._overlay.visible, false)

	# reset() leaves the sprites clean (leaving the Game scene).
	player.apply_burned()
	effects.refresh()
	effects.reset()
	_check("character effects reset clears anim material", anim_sprite.material, null)
	_check("character effects reset hides overlay", effects._overlay.visible, false)
	_check("character effects reset clears overlay material", effects._overlay.material, null)

	effects.free()
	anim_sprite.free()
	renderer.free()
	GameManager.player = old_player


# ======================= SECTOR RENDERING =======================

func _test_sector_rendering() -> void:
	# ----- 8x8 sector layout with clipped border sectors -----
	var small_renderer = load("res://scripts/views/TileRenderer.gd").new()
	small_renderer.init_renderer("snow")
	small_renderer.set_board(_new_board(5))
	_check("sector layout 5x5 count", small_renderer.get_sector_count(), 1)
	_check("sector layout 5x5 child count", small_renderer.get_child_count(), 1)
	_check("sector layout 5x5 clipped rect", small_renderer.sectors[0].tile_rect, Rect2i(0, 0, 5, 5))
	_check("sector layout 5x5 lookup", small_renderer.get_sector_rect(Vector2i(4, 4)), Rect2i(0, 0, 5, 5))
	_check("sector layout out of bounds lookup", small_renderer.get_sector_rect(Vector2i(5, 0)), Rect2i())
	small_renderer.free()

	var border_renderer = load("res://scripts/views/TileRenderer.gd").new()
	border_renderer.init_renderer("snow")
	var border_board := _new_board(10)
	border_renderer.set_board(border_board)
	_check("sector layout 10x10 count", border_renderer.get_sector_count(), 4)
	_check("sector layout 10x10 child count", border_renderer.get_child_count(), 4)
	var expected_rects: Array = [
		Rect2i(0, 0, 8, 8),
		Rect2i(8, 0, 2, 8),
		Rect2i(0, 8, 8, 2),
		Rect2i(8, 8, 2, 2),
	]
	var rects_ok: bool = true
	var coverage_ok: bool = true
	var coverage_counts: Dictionary = {}
	for i in range(border_renderer.sectors.size()):
		var sector = border_renderer.sectors[i]
		if sector.tile_rect != expected_rects[i]:
			rects_ok = false
		for x in range(sector.tile_rect.position.x, sector.tile_rect.end.x):
			for y in range(sector.tile_rect.position.y, sector.tile_rect.end.y):
				var key := Vector2i(x, y)
				coverage_counts[key] = int(coverage_counts.get(key, 0)) + 1
	_check("sector layout 10x10 clipped rects", rects_ok, true)
	for x in range(10):
		for y in range(10):
			if int(coverage_counts.get(Vector2i(x, y), 0)) != 1:
				coverage_ok = false
	_check("sector layout 10x10 covers every tile once", coverage_ok, true)
	_check("sector lookup top-left", border_renderer.get_sector_rect(Vector2i(0, 0)), Rect2i(0, 0, 8, 8))
	_check("sector lookup border x", border_renderer.get_sector_rect(Vector2i(9, 0)), Rect2i(8, 0, 2, 8))
	_check("sector lookup border y", border_renderer.get_sector_rect(Vector2i(0, 9)), Rect2i(0, 8, 8, 2))
	_check("sector lookup corner", border_renderer.get_sector_rect(Vector2i(9, 9)), Rect2i(8, 8, 2, 2))

	# ----- Dirty APIs only mark the sectors they touch -----
	for sector in border_renderer.sectors:
		sector.dirty_marks = 0
	border_renderer.mark_sector_dirty(Vector2i(1, 1))
	_check("mark_sector_dirty own sector", border_renderer.sectors[0].dirty_marks, 1)
	_check("mark_sector_dirty other x sector clean", border_renderer.sectors[1].dirty_marks, 0)
	_check("mark_sector_dirty other y sector clean", border_renderer.sectors[2].dirty_marks, 0)
	_check("mark_sector_dirty corner sector clean", border_renderer.sectors[3].dirty_marks, 0)

	for sector in border_renderer.sectors:
		sector.dirty_marks = 0
	border_renderer.mark_rect_dirty(Rect2i(8, 0, 1, 8))
	_check("mark_rect_dirty right sector", border_renderer.sectors[1].dirty_marks, 1)
	_check("mark_rect_dirty left sector clean", border_renderer.sectors[0].dirty_marks, 0)
	_check("mark_rect_dirty bottom sector clean", border_renderer.sectors[2].dirty_marks, 0)
	_check("mark_rect_dirty corner sector clean", border_renderer.sectors[3].dirty_marks, 0)

	for sector in border_renderer.sectors:
		sector.dirty_marks = 0
	border_renderer.refresh_all()
	var all_dirty: bool = true
	for sector in border_renderer.sectors:
		if sector.dirty_marks != 1:
			all_dirty = false
	_check("refresh_all marks every sector", all_dirty, true)

	# ----- Active-cell registry: no board scan, process only while fades live -----
	var active_renderer = load("res://scripts/views/TileRenderer.gd").new()
	active_renderer.init_renderer("snow")
	var active_board := _new_board(10)
	active_renderer.set_board(active_board)
	_check("active registry starts empty", active_renderer.active_cells.size(), 0)
	_check("active registry process off initially", active_renderer.is_processing(), false)

	active_board[1][1].set_hazardtype("geyser")
	active_board[1][1].set_geyser_smoke_state("boiling")
	for sector in active_renderer.sectors:
		sector.dirty_marks = 0
	active_renderer.mark_sector_dirty(Vector2i(1, 1))
	_check("active registry registers smoke cell", active_renderer.is_cell_active(Vector2i(1, 1)), true)
	_check("active registry process on for fade", active_renderer.is_processing(), true)
	_check("active registry only own sector dirty", active_renderer.sectors[0].dirty_marks, 1)
	_check("active registry other sectors clean", active_renderer.sectors[1].dirty_marks, 0)
	_check("active registry starts alpha 0", float(active_renderer.get_geyser_smoke_visual(Vector2i(1, 1)).get("alpha", -1.0)), 0.0)
	active_renderer.update_geyser_smoke_fades(0.25)
	_check("active registry fade advances", float(active_renderer.get_geyser_smoke_visual(Vector2i(1, 1)).get("alpha", 0.0)), 0.5)
	_check("active registry fade dirties own sector", active_renderer.sectors[0].dirty_marks, 2)
	_check("active registry fade leaves others clean", active_renderer.sectors[1].dirty_marks, 0)
	active_renderer.update_geyser_smoke_fades(0.25)
	_check("active registry unregisters finished fade", active_renderer.active_cells.size(), 0)
	_check("active registry process off after fade", active_renderer.is_processing(), false)

	# Fade in a different sector only dirties that sector.
	active_board[8][1].set_hazardtype("geyser")
	active_board[8][1].set_geyser_smoke_state("boiling")
	for sector in active_renderer.sectors:
		sector.dirty_marks = 0
	active_renderer.mark_sector_dirty(Vector2i(8, 1))
	_check("active registry border cell registers", active_renderer.is_cell_active(Vector2i(8, 1)), true)
	_check("active registry border cell sector dirty", active_renderer.sectors[1].dirty_marks, 1)
	_check("active registry border cell left clean", active_renderer.sectors[0].dirty_marks, 0)
	active_renderer.update_geyser_smoke_fades(0.25)
	_check("active registry border fade dirties right sector", active_renderer.sectors[1].dirty_marks, 2)
	_check("active registry border fade leaves left clean", active_renderer.sectors[0].dirty_marks, 0)
	active_renderer.update_geyser_smoke_fades(0.25)

	# Two fresh smoke cells in different sectors: only those two sectors dirty.
	active_board[0][0].set_hazardtype("geyser")
	active_board[0][0].set_geyser_smoke_state("boiling")
	active_board[8][0].set_hazardtype("geyser")
	active_board[8][0].set_geyser_smoke_state("boiling")
	active_renderer.mark_sector_dirty(Vector2i(0, 0))
	active_renderer.mark_sector_dirty(Vector2i(8, 0))
	for sector in active_renderer.sectors:
		sector.dirty_marks = 0
	active_renderer.update_geyser_smoke_fades(0.25)
	_check("two fades dirty first sector", active_renderer.sectors[0].dirty_marks, 1)
	_check("two fades dirty second sector", active_renderer.sectors[1].dirty_marks, 1)
	_check("two fades leave third sector clean", active_renderer.sectors[2].dirty_marks, 0)
	_check("two fades leave fourth sector clean", active_renderer.sectors[3].dirty_marks, 0)
	active_renderer.update_geyser_smoke_fades(0.25)

	# Normal pipe smoke never registers in the geyser fade registry.
	active_board[2][2].set_smoke(true)
	active_renderer.mark_sector_dirty(Vector2i(2, 2))
	_check("pipe smoke not active", active_renderer.is_cell_active(Vector2i(2, 2)), false)
	_check("pipe smoke process stays off", active_renderer.is_processing(), false)
	_check("pipe smoke has no geyser fade", active_renderer.get_geyser_smoke_visual(Vector2i(2, 2)).get("sprite", ""), "")

	# ----- Camera movement / Render Distance only toggle sector visibility -----
	var viewport := SubViewport.new()
	viewport.size = Vector2i(640, 360)
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)
	var cam_renderer = load("res://scripts/views/TileRenderer.gd").new()
	viewport.add_child(cam_renderer)
	cam_renderer.init_renderer("snow")
	cam_renderer.set_board(_new_board(24))
	var camera := Camera2D.new()
	viewport.add_child(camera)
	camera.position = Vector2.ZERO
	camera.make_current()
	cam_renderer.set_render_margin(0)
	for sector in cam_renderer.sectors:
		sector.dirty_marks = 0
	cam_renderer.update_sector_visibility()
	var visible_before: int = 0
	for sector in cam_renderer.sectors:
		if sector.visible:
			visible_before += 1
	_check("camera center shows one sector at margin 0", visible_before, 1)
	_check("camera center visible sector is middle", cam_renderer.get_sector_for_cell(Vector2i(11, 11)).visible, true)
	_check("camera center hides corner sector", cam_renderer.get_sector_for_cell(Vector2i(0, 0)).visible, false)
	var camera_move_redraws: bool = false
	for sector in cam_renderer.sectors:
		if sector.dirty_marks != 0:
			camera_move_redraws = true
	_check("camera visibility update does not redraw", camera_move_redraws, false)

	# Moving the camera to the top-left of the board toggles visibility
	# without dirtying any sector.
	camera.position = Vector2(-900.0, -900.0)
	cam_renderer.update_sector_visibility()
	_check("camera move shows top-left sector", cam_renderer.get_sector_for_cell(Vector2i(0, 0)).visible, true)
	_check("camera move hides old center sector", cam_renderer.get_sector_for_cell(Vector2i(11, 11)).visible, false)
	var move_dirty: bool = false
	for sector in cam_renderer.sectors:
		if sector.dirty_marks != 0:
			move_dirty = true
	_check("camera move keeps sectors clean", move_dirty, false)

	# Increasing Render Distance reveals more sectors but never redraws.
	cam_renderer.set_render_margin(4)
	var visible_after_margin: int = 0
	for sector in cam_renderer.sectors:
		if sector.visible:
			visible_after_margin += 1
	_check("render distance reveals more sectors", visible_after_margin > visible_before, true)
	var margin_dirty: bool = false
	for sector in cam_renderer.sectors:
		if sector.dirty_marks != 0:
			margin_dirty = true
	_check("render distance keeps sectors clean", margin_dirty, false)

	# CameraController follow_to refreshes visibility without redraw.
	var cam_ctrl := CameraController.new()
	add_child(cam_ctrl)
	cam_ctrl.setup(camera, cam_renderer)
	camera.position = Vector2.ZERO
	cam_ctrl.follow_to(Vector2.ZERO)
	_check("camera controller updates visibility on follow", cam_renderer.get_sector_for_cell(Vector2i(11, 11)).visible, true)
	var ctrl_dirty: bool = false
	for sector in cam_renderer.sectors:
		if sector.dirty_marks != 0:
			ctrl_dirty = true
	_check("camera controller follow does not redraw", ctrl_dirty, false)
	cam_ctrl.free()
	viewport.free()

	# ----- apply_geyser_radius returns only changed cells -----
	var radius_board := _new_board(5)
	radius_board[2][2].set_hazardtype("geyser")
	radius_board[2][2].set_geyser_state("off")
	var changed: Array = BaseBoardController.apply_geyser_radius(radius_board)
	_check("apply geyser radius off no changes", changed.size(), 0)
	radius_board[2][2].set_geyser_state("boiling")
	changed = BaseBoardController.apply_geyser_radius(radius_board)
	_check("apply geyser radius boiling changes 9", changed.size(), 9)
	_check("apply geyser radius includes center", changed.has(Vector2i(2, 2)), true)
	_check("apply geyser radius includes diagonal", changed.has(Vector2i(1, 1)), true)
	_check("apply geyser radius excludes far tile", changed.has(Vector2i(0, 2)), false)
	changed = BaseBoardController.apply_geyser_radius(radius_board)
	_check("apply geyser radius unchanged is empty", changed.size(), 0)
	radius_board[2][2].set_geyser_state("on")
	changed = BaseBoardController.apply_geyser_radius(radius_board)
	_check("apply geyser radius boiling->on changes 9", changed.size(), 9)
	_check("apply geyser radius on includes center", changed.has(Vector2i(2, 2)), true)
	radius_board[2][2].set_geyser_state("off")
	changed = BaseBoardController.apply_geyser_radius(radius_board)
	_check("apply geyser radius on->off changes 9", changed.size(), 9)
	_check("apply geyser radius off includes center", changed.has(Vector2i(2, 2)), true)

	# Height-blocked tiles are not changed.
	var height_board := _new_board(5)
	height_board[2][2].set_hazardtype("geyser")
	height_board[1][2].set_tileheight(2)
	height_board[2][2].set_geyser_state("boiling")
	changed = BaseBoardController.apply_geyser_radius(height_board)
	_check("apply geyser radius height blocked count", changed.size(), 8)
	_check("apply geyser radius excludes tall tile", changed.has(Vector2i(1, 2)), false)
	_check("apply geyser radius tall tile clear", height_board[1][2].is_smoke(), false)

	# Mommy-cleared tiles stay visually clear and are not reported.
	var mommy_board := _new_board(5)
	mommy_board[2][2].set_hazardtype("geyser")
	mommy_board[2][2].set_geyser_state("boiling")
	mommy_board[3][2].clear_smoke_for_mommy()
	changed = BaseBoardController.apply_geyser_radius(mommy_board)
	_check("apply geyser radius skips mommy cleared", changed.has(Vector2i(3, 2)), false)
	_check("apply geyser radius mommy count", changed.size(), 8)
	_check("apply geyser radius mommy saves kind", mommy_board[3][2].cleared_geyser_smoke, "boiling")
	mommy_board[2][2].set_geyser_state("on")
	changed = BaseBoardController.apply_geyser_radius(mommy_board)
	_check("apply geyser radius skips mommy cleared hot", changed.has(Vector2i(3, 2)), false)
	_check("apply geyser radius mommy updates kind", mommy_board[3][2].cleared_geyser_smoke, "on")

	# ----- GeyserController notifies only changed cells, never full refresh -----
	var dirty_fake := FakeDirtyGameManager.new()
	var dirty_board := _new_board(5)
	dirty_board[2][2].set_hazardtype("geyser")
	var dirty_player := _new_character(10)
	dirty_player.set_pos_x(4)
	dirty_player.set_pos_y(4)
	dirty_fake.board = dirty_board
	dirty_fake.player = dirty_player
	var dirty_ctrl := GeyserController.new(dirty_fake)
	dirty_ctrl.setup_board(dirty_board)
	_check("geyser dirty setup no full refresh", dirty_fake.refresh_calls, 0)
	_check("geyser dirty setup hud refresh", dirty_fake.hud_refreshes > 0, true)
	dirty_ctrl.advance(5.0)
	_check("geyser dirty transition sends batch", dirty_fake.dirty_batches.size(), 1)
	if dirty_fake.dirty_batches.size() > 0:
		_check("geyser dirty transition batch size", dirty_fake.dirty_batches[0].size(), 9)
	_check("geyser dirty transition no full refresh", dirty_fake.refresh_calls, 0)
	dirty_ctrl.advance(10.0)
	_check("geyser dirty hot sends batch", dirty_fake.dirty_batches.size(), 2)
	if dirty_fake.dirty_batches.size() > 1:
		_check("geyser dirty hot batch size", dirty_fake.dirty_batches[1].size(), 9)
	dirty_ctrl.advance(5.0)
	_check("geyser dirty off sends batch", dirty_fake.dirty_batches.size(), 3)
	if dirty_fake.dirty_batches.size() > 2:
		_check("geyser dirty off batch size", dirty_fake.dirty_batches[2].size(), 9)
	_check("geyser dirty cycle no full refresh", dirty_fake.refresh_calls, 0)
	dirty_ctrl.shutdown()
	dirty_ctrl.free()

	# GameManager resolves Board.tile_layer and marks only changed sectors.
	var manager_renderer = load("res://scripts/views/TileRenderer.gd").new()
	manager_renderer.init_renderer("snow")
	manager_renderer.set_board(_new_board(10))
	for sector in manager_renderer.sectors:
		sector.dirty_marks = 0
	var holder := FakeRendererHolder.new()
	holder.tile_layer = manager_renderer
	var old_renderer = GameManager.renderer
	GameManager.renderer = holder
	GameManager.mark_board_cells_dirty([Vector2i(8, 1)])
	_check("game manager dirty resolves board tile layer", manager_renderer.sectors[1].dirty_marks, 1)
	_check("game manager dirty leaves left sector clean", manager_renderer.sectors[0].dirty_marks, 0)
	GameManager.renderer = old_renderer
	holder.free()
	manager_renderer.free()

	border_renderer.free()
	active_renderer.free()


# ======================= ZONE PROPAGATION =======================

func _test_zone_propagation() -> void:
	# Custom mode: LevelConfigurator writes zone to config and board_ctrl.
	var fake := FakeLevelManager.new()
	var player := _new_character(10)
	fake.player = player
	fake.config = {"mode": "custom", "character": "chef", "size": 8, "pals": 1,
		"hazards": 4, "obstacles": 10, "zone": "desert", "seed": 1234}
	var board_ctrl := BoardController.new(player)
	var char_ctrl := CharacterController.new(player, board_ctrl, fake)
	fake.board_ctrl = board_ctrl
	fake.char_ctrl = char_ctrl
	LevelConfigurator.new(fake).configure(fake)
	_check("custom zone written to config", fake.config.get("zone", ""), "desert")
	_check("custom zone set on board controller", board_ctrl.zone, "desert")
	_check("custom board generated size", fake.board.size(), 8)
	var allowed_desert_hazards: Array = ["none", "mine", "cactus", "pipe", "nest", "barrel"]
	var allowed_desert_obstacles: Array = ["none", "natural", "quicksand", "puddle", "spikes"]
	var generated_hazards: int = 0
	var generated_obstacles: int = 0
	var zone_valid: bool = true
	for i in range(fake.board.size()):
		for j in range(fake.board.size()):
			var h: String = fake.board[i][j].get_hazardtype()
			var o: String = fake.board[i][j].get_obstacletype()
			if not allowed_desert_hazards.has(h):
				zone_valid = false
			if not allowed_desert_obstacles.has(o):
				zone_valid = false
			if h != "none":
				generated_hazards += 1
			if o != "none":
				generated_obstacles += 1
	_check("custom board only desert hazards", zone_valid, true)
	_check("custom board placed hazards", generated_hazards > 0, true)
	_check("custom board placed obstacles", generated_obstacles > 0, true)
	char_ctrl.free()

	# Legacy mode derives the biome from the level and propagates it too.
	var legacy_fake := FakeLevelManager.new()
	var legacy_player := _new_character(10)
	legacy_fake.player = legacy_player
	legacy_fake.current_level = 1
	legacy_fake.hardcore = false
	legacy_fake.config = {"mode": "legacy", "character": "chef", "run_id": "", "seed": 4321}
	var legacy_board_ctrl := BoardController.new(legacy_player)
	var legacy_char_ctrl := CharacterController.new(legacy_player, legacy_board_ctrl, legacy_fake)
	legacy_fake.board_ctrl = legacy_board_ctrl
	legacy_fake.char_ctrl = legacy_char_ctrl
	LevelConfigurator.new(legacy_fake).configure(legacy_fake)
	_check("legacy zone written to config", legacy_fake.config.get("zone", ""), "desert")
	_check("legacy zone set on board controller", legacy_board_ctrl.zone, "desert")
	legacy_char_ctrl.free()

	# Test-mode secret codes route to their biome test controllers.
	var test_routes: Array = [
		["desert", "DesertTestController"],
		["snow", "SnowTestController"],
		["backyard", "TestController"],
	]
	for route in test_routes:
		var route_fake := FakeLevelManager.new()
		route_fake.player = _new_character(10)
		route_fake.config = {"mode": "test", "zone": route[0]}
		GameSetup.new(route_fake)._setup_board_controller()
		_check("test mode %s board controller" % route[0], route_fake.board_ctrl != null and route_fake.board_ctrl.get_script().resource_path.ends_with("/%s.gd" % route[1]), true)

	# Desert test board exposes the desert hazards/obstacles and start.
	var desert_test := DesertTestController.new(_new_character(10))
	var desert_test_board: Array = desert_test.generate_board(24)
	_check("desert test board size", desert_test_board.size(), 24)
	_check("desert test start tile", desert_test_board[12][0].is_start(), true)
	var desert_has_barrel: bool = false
	var desert_has_quicksand: bool = false
	for i in range(24):
		for j in range(24):
			if desert_test_board[i][j].get_hazardtype() == "barrel":
				desert_has_barrel = true
			if desert_test_board[i][j].get_obstacletype() == "quicksand":
				desert_has_quicksand = true
	_check("desert test board has barrel", desert_has_barrel, true)
	_check("desert test board has quicksand", desert_has_quicksand, true)

	# Snow test board exposes the snow hazards/obstacles and start.
	var snow_test := SnowTestController.new(_new_character(10))
	var snow_test_board: Array = snow_test.generate_board(24)
	_check("snow test board size", snow_test_board.size(), 24)
	_check("snow test start tile", snow_test_board[12][0].is_start(), true)
	var snow_has_nitrogen: bool = false
	var snow_has_fragile_ice: bool = false
	for i in range(24):
		for j in range(24):
			if snow_test_board[i][j].get_hazardtype() == "nitrogen_barrel":
				snow_has_nitrogen = true
			if snow_test_board[i][j].get_obstacletype() == "fragile_ice":
				snow_has_fragile_ice = true
	_check("snow test board has nitrogen barrel", snow_has_nitrogen, true)
	_check("snow test board has fragile ice", snow_has_fragile_ice, true)

	# LevelConfigurator test path uses the chosen controller and zone.
	var snow_fake := FakeLevelManager.new()
	var snow_player := _new_character(10)
	snow_fake.player = snow_player
	snow_fake.config = {"mode": "test", "zone": "snow"}
	var snow_board_ctrl := SnowTestController.new(snow_player)
	var snow_char_ctrl := CharacterController.new(snow_player, snow_board_ctrl, snow_fake)
	snow_fake.board_ctrl = snow_board_ctrl
	snow_fake.char_ctrl = snow_char_ctrl
	LevelConfigurator.new(snow_fake).configure(snow_fake)
	_check("test mode zone set on board controller", snow_board_ctrl.zone, "snow")
	_check("test mode board configured size", snow_fake.board.size(), 24)
	_check("test mode player on start", Vector2i(snow_player.get_pos_x(), snow_player.get_pos_y()), Vector2i(12, 0))
	snow_char_ctrl.free()

	# HazardManager regeneration propagates config zone (with get_zone
	# fallback) and clears the regen flag.
	var hazard_fake := FakeLevelManager.new()
	var hazard_player := _new_character(10)
	hazard_player.set_regen(true)
	hazard_fake.player = hazard_player
	hazard_fake.board = _new_board(8)
	hazard_fake.config = {"mode": "custom", "size": 8, "hazards": 3, "zone": "snow"}
	var recording := RecordingBoardCtrl.new()
	hazard_fake.board_ctrl = recording
	HazardManager.new(hazard_fake).regenerate(hazard_fake)
	_check("regen zone from config", recording.zone, "snow")
	_check("regen hazard call", recording.regen_calls, 1)
	_check("regen intensity passed", recording.last_level, 3)
	_check("regen track call", recording.track_calls, 1)
	_check("regen vision call", recording.vision_calls, 1)
	_check("regen clears flag", hazard_player.is_regen(), false)

	var fallback_fake := FakeLevelManager.new()
	var fallback_player := _new_character(10)
	fallback_player.set_regen(true)
	fallback_fake.player = fallback_player
	fallback_fake.board = _new_board(8)
	fallback_fake.config = {"mode": "custom", "size": 8, "hazards": 2, "zone": ""}
	fallback_fake.zone_override = "desert"
	var fallback_recording := RecordingBoardCtrl.new()
	fallback_fake.board_ctrl = fallback_recording
	HazardManager.new(fallback_fake).regenerate(fallback_fake)
	_check("regen zone fallback get_zone", fallback_recording.zone, "desert")
	_check("regen fallback clears flag", fallback_player.is_regen(), false)


# ======================= REVERSION SNAPSHOT =======================

func _test_reversion_snapshot() -> void:
	var spawned: Array = []
	var scenario: Array = _make_scenario(spawned, 10)
	var board: Array = scenario[0]
	var player: CharacterModel = scenario[1]
	var ctrl: CharacterController = scenario[2]
	var fake: FakeGameManager = scenario[3]
	fake.board = board
	fake.player = player
	fake.char_ctrl = ctrl
	var reversion = ReversionManager.new(fake)

	_reset_test_actor(player, 10)
	player.apply_bleeding()
	player.set_hp(7)
	player.set_ap(2)
	player.set_sp(3)
	player.add_effect("poisoned", 20.0)
	player.set_effect_time("poisoned", 12.0)
	player.add_effect("tired")
	board[2][2].set_geyser_state("boiling")
	board[2][2].set_geyser_smoke_state("boiling")
	board[2][2].set_smoke_cleared(true)
	board[2][2].cleared_smoke = true
	board[2][2].cleared_geyser_smoke = "boiling"
	board[2][3].set_damageratio(true)
	board[2][3].set_damageratio_kind("nitrogen")
	board[2][4].set_obstacletype("fragile_ice")
	board[2][4].set_fragile_ice_strength(2)
	board[2][4].set_fragile_ice_stealth_bonus(true)
	reversion.save_state()
	_check("snapshot limit stored", reversion.saved_state.get("player_limit_hp"), 10)
	_check("snapshot broken stored", reversion.saved_state.get("player_broken_hp"), 1)
	_check("snapshot effects stored", reversion.saved_state.get("player_effects", []).size(), 3)

	# Mutate player and board after the snapshot.
	board[0][0].set_hazardtype("cactus")
	player.clear_effects()
	player.set_broken_hp(0)
	player.set_limit_hp(8)
	player.set_hp(2)
	player.apply_bleeding()
	player.add_effect("poisoned", 20.0)
	player.set_criticized(true)
	player.set_ap(0)
	player.set_sp(0)
	board[2][2].set_geyser_state("off")
	board[2][2].set_geyser_smoke_state("")
	board[2][2].set_smoke_cleared(false)
	board[2][2].cleared_smoke = false
	board[2][2].cleared_geyser_smoke = ""
	board[2][3].set_damageratio(false)
	board[2][4].set_obstacletype("fragile_ice_broken")

	_check("reversion restore succeeds", reversion.restore_state(), true)
	_check("reversion restores limithp", player.limithp, 10)
	_check("reversion restores broken hearts", player.get_broken_hp(), 1)
	_check("reversion restores effective limit", player.get_limit_hp(), 9)
	_check("reversion restores hp through poison", player.get_hp(), 7)
	_check("reversion restores ap", player.get_ap(), 2)
	_check("reversion restores sp", player.get_sp(), 3)
	_check("reversion restores poisoned", player.has_effect("poisoned"), true)
	_check("reversion restores poison timer", player.get_effect_time("poisoned"), 12.0)
	_check("reversion restores tired", player.has_effect("tired"), true)
	_check("reversion restores bleeding amount", int(player.get_effect("bleeding").get("amount", 0)), 1)
	_check("reversion restores criticized false", player.is_criticized(), false)
	_check("reversion restores board in place", board[0][0].get_hazardtype(), "none")
	_check("reversion restores geyser state", board[2][2].get_geyser_state(), "boiling")
	_check("reversion restores geyser smoke", board[2][2].get_geyser_smoke_state(), "boiling")
	_check("reversion restores smoke cleared", board[2][2].was_smoke_cleared(), true)
	_check("reversion restores cleared smoke", board[2][2].cleared_smoke, true)
	_check("reversion restores cleared geyser smoke", board[2][2].cleared_geyser_smoke, "boiling")
	_check("reversion restores damage ratio", board[2][3].get_damageratio(), true)
	_check("reversion restores damage ratio kind", board[2][3].get_damageratio_kind(), "nitrogen")
	_check("reversion restores fragile ice", board[2][4].get_obstacletype(), "fragile_ice")
	_check("reversion restores fragile ice strength", board[2][4].get_fragile_ice_strength(), 2)
	_check("reversion restores fragile ice stealth bonus", board[2][4].has_fragile_ice_stealth_bonus(), true)

	for node in spawned:
		if is_instance_valid(node):
			node.free()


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
	var flag_ui_updates: int = 0
	var player = null
	var flag_mode_manager = null
	var power_effect = null
	var ignorance_effect = null
	var patience_effect = null
	var char_ctrl = null
	var damage_effects = null
	var board: Array = []
	var hazard_manager = null
	var geyser_controller = null
	var chimney_controller = null
	var blamer = null
	var smoker = null
	var heavy_smoke = null
	var oil = null
	var bubble_text = null
	var dirty_batches: Array = []
	var tile_renderer = null
	var hud_refreshes: int = 0
	var game_input_locked: bool = false
	var refresh_calls: int = 0
	var destiny_resets: int = 0
	var victory_calls: int = 0
	var handle_victory_calls: int = 0
	var skip_uses_at_victory: int = -1

	func get_damage_effects(): return damage_effects
	func get_geyser_controller(): return geyser_controller
	func get_chimney_controller(): return chimney_controller
	func get_blamer_controller(): return blamer
	func get_smoker_controller(): return smoker
	func get_heavy_smoke_controller(): return heavy_smoke
	func get_oil_controller(): return oil
	func get_locale_manager(): return null
	func request_refresh() -> void: refresh_calls += 1
	func request_hud_refresh() -> void: hud_refreshes += 1
	func mark_board_cells_dirty(cells: Array) -> void:
		dirty_batches.append(cells.duplicate())
		if tile_renderer != null:
			for cell in cells:
				tile_renderer.mark_sector_dirty(cell)
	func set_game_input_locked(locked: bool) -> void: game_input_locked = locked
	func is_fall_damage_enabled() -> bool: return true
	func reset_destiny_target() -> void: destiny_resets += 1
	func get_flag_manager(): return null
	func get_board() -> Array: return board
	func get_player(): return player
	func get_flag_mode_manager(): return flag_mode_manager
	func get_power_effect(): return power_effect
	func get_ignorance_effect(): return ignorance_effect
	func get_patience_effect(): return patience_effect
	func get_hazard_manager(): return hazard_manager
	func update_flag_ui() -> void: flag_ui_updates += 1
	func on_player_damage() -> void:
		if blamer != null and blamer.has_method("on_player_damage"):
			blamer.on_player_damage()
		if smoker != null and smoker.has_method("on_player_damage"):
			smoker.on_player_damage()
	func on_player_poisoned() -> void:
		if blamer != null and blamer.has_method("on_player_poisoned"):
			blamer.on_player_poisoned()
	func get_reversion_manager(): return null
	func on_tutorial_pit_fall() -> void: tutorial_pit_falls += 1
	func handle_game_over() -> void: game_over_calls += 1
	func check_victory() -> void: victory_calls += 1
	func handle_victory() -> void:
		handle_victory_calls += 1
		if player != null:
			skip_uses_at_victory = player.get_keychain_uses("skip")


# Records the hazard reshuffle Favor requests.
class FakeHazardManager:
	extends RefCounted

	var regenerate_calls: int = 0

	func regenerate(_game) -> void:
		regenerate_calls += 1


# Minimal spike controller: every tile is an armed spike.
class FakeSpikeController:
	extends RefCounted

	func get_state_at(_x: int, _y: int) -> String:
		return "on"


# Records the visual crash calls made by PowerEffect.
class FakeDamageEffects:
	extends RefCounted

	var power_crashes: int = 0
	var mine_flashes: int = 0
	var damage_plays: int = 0
	var death_plays: int = 0
	var blackout_active: bool = false
	var blackout_skips: int = 0

	func play_power_crash() -> void:
		power_crashes += 1
		blackout_active = true

	func play_mine_ap() -> void:
		mine_flashes += 1
		blackout_active = true

	func is_blackout_active() -> bool:
		return blackout_active

	func skip_blackout() -> void:
		if blackout_active:
			blackout_active = false
			blackout_skips += 1

	func play_damage() -> void:
		damage_plays += 1

	func play_death() -> void:
		death_plays += 1


# Minimal GameManager surface used by GameRules.handle_input.
class FakeRulesManager:
	extends RefCounted

	var config: Dictionary = {"mode": "custom"}
	var board: Array = []
	var board_ctrl = null
	var char_ctrl = null
	var player = null
	var turn_manager = null
	var game_input_locked: bool = false
	var last_move_time: int = 0
	var MOVE_DELAY: int = 0
	var bundle_ui_manager = null
	var tutorial_manager = null
	var hazard_manager = null
	var game_over_calls: int = 0
	var victory_calls: int = 0

	func get_board() -> Array: return board
	func get_player(): return player
	func get_hazard_manager(): return hazard_manager
	func get_damage_effects(): return null
	func get_flag_manager(): return null
	func get_reversion_manager(): return null
	func is_fall_damage_enabled() -> bool: return true
	func handle_game_over() -> void: game_over_calls += 1
	func handle_victory() -> void: victory_calls += 1
	func reset_destiny_target() -> void: pass
	func on_player_damage() -> void: pass


# Accepts vision refreshes triggered by GameRules.
class StubVisionBoardCtrl:
	extends RefCounted

	func update_vision_around_player(_board: Array, _character) -> void:
		pass


# Records vision refreshes to verify deferred landing order.
class RecordingVisionBoardCtrl:
	extends RefCounted

	var calls: int = 0
	var positions: Array = []

	func update_vision_around_player(_board: Array, character) -> void:
		calls += 1
		positions.append(Vector2i(character.get_pos_x(), character.get_pos_y()))


# Fake tile layer for CharacterAnimator tests without real assets.
class FakeAnimationTileLayer:
	extends Node2D

	var hide_static_player: bool = false
	var texture: Texture2D = null
	var dirty_cells: Array = []

	func mark_sector_dirty(cell: Vector2i) -> void:
		dirty_cells.append(cell)

	func get_player_texture() -> Texture2D:
		return texture

	func get_player_visual_transform(tile_pos: Vector2i) -> Dictionary:
		return {
			"position": Vector2(float(tile_pos.x) * 90.0, float(tile_pos.y) * 90.0),
			"scale": Vector2.ONE,
		}


# Board node stub exposing the tile_layer expected by CharacterAnimator.
class FakeAnimationBoardNode:
	extends Node

	var tile_layer = null


# Configurable spike state source for movement tests.
class FakeSpikeStateController:
	extends RefCounted

	var state: String = "on"

	func get_state_at(_x: int, _y: int) -> String:
		return state


# GameManager stub that records sector-dirty batches from GeyserController.
class FakeDirtyGameManager:
	extends RefCounted

	var board: Array = []
	var player = null
	var dirty_batches: Array = []
	var hud_refreshes: int = 0
	var refresh_calls: int = 0

	func get_board() -> Array:
		return board

	func get_player():
		return player

	func mark_board_cells_dirty(cells: Array) -> void:
		dirty_batches.append(cells.duplicate())

	func request_hud_refresh() -> void:
		hud_refreshes += 1

	func request_refresh() -> void:
		refresh_calls += 1


# Board scene stub exposing the tile_layer property GameManager resolves.
class FakeRendererHolder:
	extends Node

	var tile_layer = null


# GameManager stub for LevelConfigurator/HazardManager tests.
class FakeLevelManager:
	extends RefCounted

	var player = null
	var config: Dictionary = {}
	var board: Array = []
	var board_ctrl = null
	var char_ctrl = null
	var current_level: int = 1
	var hardcore: bool = false
	var zone_override: String = ""
	var blamer = null
	var heavy_smoke = null
	var chimney = null
	var oil = null

	func get_chimney_controller():
		return chimney

	func get_blamer_controller():
		return blamer

	func get_heavy_smoke_controller():
		return heavy_smoke

	func get_oil_controller():
		return oil

	func is_hardcore_enabled() -> bool:
		return hardcore

	func get_zone() -> String:
		return zone_override

	func get_board() -> Array:
		return board

	func get_player():
		return player

	func get_patience_effect():
		return null


# Records zone propagation and regeneration calls from HazardManager.
class RecordingBoardCtrl:
	extends RefCounted

	var zone: String = ""
	var regen_calls: int = 0
	var last_level: int = 0
	var track_calls: int = 0
	var vision_calls: int = 0

	func set_zone(v: String) -> void:
		zone = v

	func regenerate_hazards(board: Array, _total: int, level: int, _size: int) -> Array:
		regen_calls += 1
		last_level = level
		return board

	func track_hazard_count(board: Array, _size: int = 0) -> Array:
		track_calls += 1
		return board

	func update_vision(board: Array, _character) -> Array:
		vision_calls += 1
		return board


func _nested_key_exists(root: Dictionary, dotted: String) -> bool:
	var value = root
	for part in dotted.split("."):
		if not (value is Dictionary) or not value.has(part):
			return false
		value = value[part]
	return true


func _test_blamer() -> void:
	var spawned: Array = []
	# ----- Assets and locales -----
	for path in [
		"res://assets/hud/game/stats/blame.png",
		"res://assets/sprites/tiles/clot.png",
		"res://assets/sprites/tiles/snow/eggs_marked.png",
		"res://assets/sprites/tiles/snow/eggs_jumpmarked.png",
	]:
		_check("blamer asset exists %s" % path, ResourceLoader.exists(path), true)

	var required_mosquito_keys: Array = [
		"infection.step1", "infection.step2", "infection.step3",
		"progress.clot_found", "progress.last_clot", "progress.patience_low",
		"success.main", "success.farewell",
		"failure.main", "failure.damage",
		"damage.main", "damage.farewell",
		"reactions.geyser_hotsmoke", "reactions.player_hurt", "reactions.player_poisoned",
	]
	for code in ["en", "es", "mx", "pr"]:
		var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://assets/locales/%s.json" % code))
		_check("blamer locale %s parses" % code, parsed is Dictionary, true)
		if parsed is Dictionary:
			_check("blamer locale %s top-level mosquito" % code, parsed.has("mosquito"), true)
			_check("blamer locale %s no top-level blamer" % code, parsed.has("blamer"), false)
			var block: Dictionary = parsed.get("mosquito", {})
			for key in required_mosquito_keys:
				_check("blamer locale %s key %s" % [code, key], _nested_key_exists(block, key), true)

	var en_block: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/locales/en.json")).get("mosquito", {})
	_check("blamer en exact opening", str(en_block.get("infection", {}).get("step1", "")).begins_with("YOU. You absolute bastard."), true)
	_check("blamer en goal placeholder", str(en_block.get("infection", {}).get("step3", "")).find("{goal}") >= 0, true)
	_check("blamer en remaining placeholder", str(en_block.get("progress", {}).get("clot_found", "")).find("{remaining}") >= 0, true)

	# ----- Dialog manager headless behavior -----
	var dm := BlamerDialogManager.new(null, {})
	_check("blamer dialog default speaker icon", dm.speaker_icon, "blame")
	var shown_icons: Array = []
	var shown_lines: Array = []
	var typed_done: Array = [false]
	dm.show_bubble.connect(func(icon): shown_icons.append(icon))
	dm.display_text.connect(func(text, _cb): shown_lines.append(text))
	dm.type_writer("hola", func(): typed_done[0] = true)
	_check("blamer dialog type_writer completes headless", typed_done[0], true)
	_check("blamer dialog show bubble icon", shown_icons.has("blame"), true)
	_check("blamer dialog emitted line", shown_lines, ["hola"])
	var immediate_input: Array = [false]
	dm.wait_for_any_input(func(): immediate_input[0] = true)
	_check("blamer dialog input fires headless", immediate_input[0], true)
	var seq_done: Array = [false]
	dm.sequence([{"text": "a"}, {"text": "b"}], func(): seq_done[0] = true)
	_check("blamer dialog sequence completes headless", seq_done[0], true)
	dm.destroy()

	# ----- Dialog texts and failure penalty with real locale -----
	var prev_locale: String = LocaleManager.get_current_locale()
	LocaleManager.load_locale("en")
	var bd := BlamerDialogs.new(LocaleManager, null)
	bd.init()
	_check("blamer dialogs manager icon", bd.dialog_manager.speaker_icon, "blame")
	var bd_texts: Array = []
	bd.dialog_manager.display_text.connect(func(text, _cb): bd_texts.append(text))
	var intro_done: Array = [false]
	bd.show_infection(4, func(): intro_done[0] = true)
	_check("blamer infection sequence complete", intro_done[0], true)
	_check("blamer infection three lines", bd_texts.size(), 3)
	_check("blamer infection renders goal", bd_texts.size() >= 3 and str(bd_texts[2]).contains("4"), true)
	bd_texts.clear()
	bd.show_progress(2)
	_check("blamer progress remaining", bd_texts.size() == 1 and str(bd_texts[0]).contains("2"), true)
	bd_texts.clear()
	bd.show_progress(0)
	_check("blamer progress last clot", bd_texts.size() == 1 and str(bd_texts[0]) == str(bd.get_text("mosquito.progress.last_clot")), true)
	bd_texts.clear()
	var success_done: Array = [false]
	bd.show_success(func(): success_done[0] = true, "mosquito.progress.last_clot")
	_check("blamer success sequence complete", success_done[0], true)
	_check("blamer success with prefix three lines", bd_texts.size(), 3)
	bd_texts.clear()
	var fail_player := _new_character(10)
	var fail_fake := FakeGameManager.new()
	fail_fake.player = fail_player
	bd.show_failure(fail_fake)
	_check("blamer failure two lines", bd_texts.size(), 2)
	_check("blamer failure applies bleeding once", fail_player.get_broken_hp(), 1)
	var no_pen_player := _new_character(10)
	var no_pen_fake := FakeGameManager.new()
	no_pen_fake.player = no_pen_player
	bd.show_failure(no_pen_fake, Callable(), false)
	_check("blamer failure penalty optional", no_pen_player.get_broken_hp(), 0)
	bd.destroy()
	LocaleManager.load_locale(prev_locale)

	# ----- TileModel clot flag and reversion copy -----
	var clot_tile := TileModel.new()
	_check("clot flag default false", clot_tile.has_clot(), false)
	clot_tile.set_hazardtype("eggs")
	clot_tile.set_clot(true)
	_check("clot flag set", clot_tile.has_clot(), true)
	_check("clot flag keeps hazardtype", clot_tile.get_hazardtype(), "eggs")
	var copied_tile = ReversionManager.new(null)._copy_tile(clot_tile)
	_check("clot flag copied by reversion", copied_tile.has_clot(), true)
	_check("clot copy keeps hazardtype", copied_tile.get_hazardtype(), "eggs")
	copied_tile.set_clot(false)
	_check("clot copy independent", clot_tile.has_clot(), true)

	# ----- CharacterModel controller-owned blame timer -----
	var blame_player := _new_character(10)
	blame_player.apply_blame()
	_check("blame effect applied", blame_player.has_effect("blame"), true)
	_check("blame is_blamed alias", blame_player.is_blamed(), true)
	_check("blame duration 30", float(blame_player.get_effect("blame").get("duration", 0.0)), 30.0)
	_check("blame time starts 30", blame_player.get_effect_time("blame"), 30.0)
	blame_player.tick_effects(5.0)
	_check("blame tick_effects does not advance", blame_player.get_effect_time("blame"), 30.0)
	blame_player.set_effect_time("blame", 12.0)
	blame_player.tick_effects(1.0)
	_check("blame keeps controller synced time", blame_player.get_effect_time("blame"), 12.0)

	# ----- Activation: 3-5 clots on valid tiles, dirty only clots -----
	var board := _new_board(5)
	board[0][0].set_start(true)
	board[0][1].set_hazardtype("mine")
	board[0][2].set_obstacletype("natural")
	board[0][3].set_pal_type("joni")
	board[0][4].set_heat(true)
	board[1][0].set_smoke(true)
	board[1][1].set_damageratio(true)
	board[1][2].set_detectionratio(true)
	board[1][3].set_treasure(true)
	var player := _new_character(10)
	player.set_pos_x(2)
	player.set_pos_y(2)
	var fake := FakeGameManager.new()
	fake.board = board
	fake.player = player
	var controller := BlamerController.new(fake)
	fake.blamer = controller
	controller.init()
	_check("blamer setup starts empty", controller.setup_board(board), 0)
	_check("blamer activate returns true", controller.activate(), true)
	_check("blamer active after activate", controller.is_active(), true)
	var goal: int = controller.get_goal()
	_check("blamer goal range min", goal >= 3, true)
	_check("blamer goal range max", goal <= 5, true)
	var spawned_cells: Array = controller.get_clot_cells()
	_check("blamer spawned count matches goal", spawned_cells.size(), goal)
	var board_clot_count: int = 0
	for x in range(board.size()):
		for y in range(board[x].size()):
			if board[x][y].has_clot():
				board_clot_count += 1
	_check("blamer board clots match goal", board_clot_count, goal)
	var valid_spawn_ok: bool = true
	for cell in spawned_cells:
		if not (cell is Vector2i):
			valid_spawn_ok = false
			continue
		var tile = board[cell.x][cell.y]
		if cell == Vector2i(2, 2):
			valid_spawn_ok = false
		if tile.is_start() or tile.get_hazardtype() != "none":
			valid_spawn_ok = false
		if str(tile.get_obstacletype()) != "none" or tile.get_pal_type() != "none":
			valid_spawn_ok = false
		if tile.is_heat() or tile.is_smoke() or tile.get_damageratio() or tile.get_detectionratio():
			valid_spawn_ok = false
	_check("blamer clots only on valid tiles", valid_spawn_ok, true)
	_check("blamer activation dirties one batch", fake.dirty_batches.size(), 1)
	if fake.dirty_batches.size() == 1:
		var activation_batch: Array = fake.dirty_batches[0]
		var batch_ok: bool = activation_batch.size() == spawned_cells.size()
		for cell in spawned_cells:
			if not activation_batch.has(cell):
				batch_ok = false
		_check("blamer activation dirty batch is only clots", batch_ok, true)
	_check("blamer activation applies blame", player.has_effect("blame"), true)
	_check("blamer activation blame time", player.get_effect_time("blame"), 30.0)
	_check("blamer activation unlocks input", fake.game_input_locked, false)

	# Collecting one clot clears only that tile, plays crunch and dirties only that cell.
	var first_clot: Vector2i = controller.get_clot_cells()[0]
	var hud_before: int = fake.hud_refreshes
	var dirty_before: int = fake.dirty_batches.size()
	var old_clot_sfx_enabled: bool = AudioManager.sfx_enabled
	var old_clot_sfx_volume: float = AudioManager.sfx_volume
	AudioManager.sfx_enabled = true
	AudioManager.sfx_volume = 0.3
	AudioManager.stop_all_sfx()
	_check("blamer collect clot returns true", controller.collect_clot_at(first_clot.x, first_clot.y), true)
	var clot_crunch_playing: int = 0
	for pooled in AudioManager._sfx_pool:
		if pooled.playing and pooled.stream != null and pooled.stream.resource_path.ends_with("crunch.mp3"):
			clot_crunch_playing += 1
	_check("blamer collect clot plays crunch sound", clot_crunch_playing, 1)
	AudioManager.stop_all_sfx()
	AudioManager.sfx_enabled = old_clot_sfx_enabled
	AudioManager.sfx_volume = old_clot_sfx_volume
	_check("blamer collect clears tile clot", board[first_clot.x][first_clot.y].has_clot(), false)
	_check("blamer collect increments progress", controller.get_collected(), 1)
	_check("blamer collect keeps active", controller.is_active(), true)
	_check("blamer collect requests hud", fake.hud_refreshes > hud_before, true)
	_check("blamer collect dirties one batch", fake.dirty_batches.size(), dirty_before + 1)
	if fake.dirty_batches.size() == dirty_before + 1:
		var collect_batch: Array = fake.dirty_batches.back()
		_check("blamer collect dirties only cell", collect_batch.size() == 1 and collect_batch[0] == first_clot, true)
	_check("blamer collect same tile again false", controller.collect_clot_at(first_clot.x, first_clot.y), false)
	_check("blamer collect hp unchanged", player.get_hp(), 10)
	# Collect the rest; final clot completes the accusation.
	while controller.is_active():
		var remaining: Array = controller.get_clot_cells()
		if remaining.is_empty():
			break
		var cell: Vector2i = remaining[0]
		controller.collect_clot_at(cell.x, cell.y)
	_check("blamer all clots completes", controller.is_active(), false)
	_check("blamer success removes effect", player.has_effect("blame"), false)
	_check("blamer success no bleeding", player.get_broken_hp(), 0)
	var leftover_clots: int = 0
	for x in range(board.size()):
		for y in range(board[x].size()):
			if board[x][y].has_clot():
				leftover_clots += 1
	_check("blamer success clears clots", leftover_clots, 0)
	_check("blamer success unlocks input", fake.game_input_locked, false)
	controller.free()

	# ----- Timer: input pause, heat/boiling pause, low warning, failure -----
	board = _new_board(5)
	player = _new_character(10)
	player.set_pos_x(2)
	player.set_pos_y(2)
	fake = FakeGameManager.new()
	fake.board = board
	fake.player = player
	controller = BlamerController.new(fake)
	fake.blamer = controller
	controller.init()
	controller.setup_board(board)
	controller.activate()
	fake.game_input_locked = true
	controller._process(5.0)
	_check("blamer process pauses while input locked", controller.get_remaining_time(), 30.0)
	fake.game_input_locked = false
	controller._process(2.0)
	_check("blamer process ticks once unlocked", controller.get_remaining_time(), 28.0)
	_check("blamer timer syncs model effect", player.get_effect_time("blame"), 28.0)
	board[3][3].set_heat(true)
	player.set_pos_x(3)
	player.set_pos_y(3)
	controller.advance(5.0)
	_check("blamer heat tile pauses clock", controller.get_remaining_time(), 28.0)
	board[3][3].set_heat(false)
	board[3][3].set_geyser_smoke_state("boiling")
	controller.advance(4.0)
	_check("blamer boiling geyser smoke pauses clock", controller.get_remaining_time(), 28.0)
	board[3][3].set_geyser_smoke_state("")
	player.set_pos_x(2)
	player.set_pos_y(2)
	controller.advance(18.0)
	_check("blamer low patience warning threshold", controller.get_remaining_time(), 10.0)
	_check("blamer low patience warned", controller.is_low_patience_warned(), true)
	_check("blamer still active near timeout", controller.is_active(), true)
	controller.advance(5.0)
	_check("blamer timer reaches 5", controller.get_remaining_time(), 5.0)
	_check("blamer still active at 5", controller.is_active(), true)
	controller.advance(5.0)
	_check("blamer timeout fails accusation", controller.is_active(), false)
	_check("blamer timeout removes effect", player.has_effect("blame"), false)
	_check("blamer timeout hurt_character hit", player.get_damage_taken(), 1)
	_check("blamer timeout bleeding once", player.get_broken_hp(), 1)
	_check("blamer timeout hp after hurt then bleeding", player.get_hp(), 9)
	_check("blamer timeout clears clots", controller.get_clot_count(), 0)
	_check("blamer timeout unlock input", fake.game_input_locked, false)
	controller.free()

	# ----- Hot smoke enrage: reaction + 1 bleeding, no extra damage -----
	board = _new_board(5)
	player = _new_character(10)
	board[3][3].set_geyser_smoke_state("on")
	player.set_pos_x(3)
	player.set_pos_y(3)
	fake = FakeGameManager.new()
	fake.board = board
	fake.player = player
	controller = BlamerController.new(fake)
	fake.blamer = controller
	controller.init()
	controller.setup_board(board)
	controller.activate()
	controller.advance(1.0)
	_check("blamer hotsmoke enrages", controller.is_active(), false)
	_check("blamer hotsmoke bleeding once", player.get_broken_hp(), 1)
	_check("blamer hotsmoke hurt_character hit before bleeding", player.get_hp(), 9)
	_check("blamer hotsmoke damage taken", player.get_damage_taken(), 1)
	_check("blamer hotsmoke removes blame", player.has_effect("blame"), false)
	_check("blamer hotsmoke clears clots", controller.get_clot_count(), 0)
	# Entry hook also enrages before damage.
	controller.setup_board(board)
	controller.activate()
	controller.on_player_tile_entered(3, 3)
	_check("blamer hotsmoke entry enrages", controller.is_active(), false)
	_check("blamer hotsmoke entry bleeding once", player.get_broken_hp(), 2)
	_check("blamer hotsmoke entry hurt_character hit", player.get_hp(), 8)
	# Damage hook on hotsmoke enrages without damage blood.
	controller.setup_board(board)
	controller.activate()
	var hp_before_hot_damage: int = player.get_hp()
	var broken_before_hot_damage: int = player.get_broken_hp()
	var blood_before_hot_damage: int = controller.get_collected()
	controller.on_player_damage()
	_check("blamer hotsmoke damage enrages", controller.is_active(), false)
	_check("blamer hotsmoke damage applies one bleeding", player.get_broken_hp(), broken_before_hot_damage + 1)
	_check("blamer hotsmoke damage hurt_character hit", player.get_hp(), hp_before_hot_damage - 1)
	_check("blamer hotsmoke damage no blood count", controller.get_collected(), blood_before_hot_damage)
	controller.free()

	# Enrage goes through CharacterController.hurt_character bypassing SP/AP.
	var enrage_board := _new_board(5)
	enrage_board[3][3].set_geyser_smoke_state("on")
	var enrage_player := _new_character(10)
	enrage_player.set_pos_x(3)
	enrage_player.set_pos_y(3)
	enrage_player.set_ap(2)
	enrage_player.set_sp(2)
	var enrage_fake := FakeGameManager.new()
	enrage_fake.board = enrage_board
	enrage_fake.player = enrage_player
	var enrage_ctrl := CharacterController.new(enrage_player, null, enrage_fake)
	add_child(enrage_ctrl)
	enrage_fake.char_ctrl = enrage_ctrl
	var enrage_blamer := BlamerController.new(enrage_fake)
	enrage_fake.blamer = enrage_blamer
	enrage_blamer.init()
	enrage_blamer.setup_board(enrage_board)
	enrage_blamer.activate()
	enrage_blamer.on_player_tile_entered(3, 3)
	_check("blamer enrage controller bleeding", enrage_player.get_broken_hp(), 1)
	_check("blamer enrage controller hurt_character hp", enrage_player.get_hp(), 9)
	_check("blamer enrage controller damage_taken", enrage_player.get_damage_taken(), 1)
	_check("blamer enrage controller leaves ap", enrage_player.get_ap(), 2)
	_check("blamer enrage controller leaves sp", enrage_player.get_sp(), 2)
	_check("blamer enrage controller removes blame", enrage_player.has_effect("blame"), false)
	enrage_ctrl.free()
	enrage_blamer.free()

	# ----- Damage counts as one blood clot without extra HP loss -----
	board = _new_board(5)
	player = _new_character(10)
	player.set_pos_x(2)
	player.set_pos_y(2)
	fake = FakeGameManager.new()
	fake.board = board
	fake.player = player
	controller = BlamerController.new(fake)
	fake.blamer = controller
	controller.init()
	controller.setup_board(board)
	controller.activate()
	var damage_goal_before: int = controller.get_goal()
	controller.on_player_damage()
	_check("blamer damage reduces goal by one", controller.get_goal(), damage_goal_before - 1)
	_check("blamer damage does not increment collected", controller.get_collected(), 0)
	_check("blamer damage keeps effect active", controller.is_active(), true)
	_check("blamer damage no extra hp loss", player.get_hp(), 10)
	_check("blamer damage no bleeding", player.get_broken_hp(), 0)
	# Collecting to goal-1 then taking damage completes the debt.
	controller.setup_board(board)
	controller.activate()
	var damage_goal: int = controller.get_goal()
	for i in range(damage_goal - 1):
		var c: Vector2i = controller.get_clot_cells()[0]
		controller.collect_clot_at(c.x, c.y)
	_check("blamer damage setup progress", controller.get_collected(), damage_goal - 1)
	controller.on_player_damage()
	_check("blamer damage can complete", controller.is_active(), false)
	_check("blamer damage completion removes effect", player.has_effect("blame"), false)
	_check("blamer damage completion no bleeding", player.get_broken_hp(), 0)
	_check("blamer damage completion hp", player.get_hp(), 10)
	# Poisoned blood kills the mosquito without success or bleeding.
	controller.setup_board(board)
	controller.activate()
	player.apply_poisoned(20.0)
	controller.on_player_damage()
	_check("blamer poisoned damage ends accusation", controller.is_active(), false)
	_check("blamer poisoned damage no bleeding", player.get_broken_hp(), 0)
	_check("blamer poisoned damage removes blame", player.has_effect("blame"), false)
	player.remove_effect("poisoned")
	# Poisoned player stepping on a clot dies without collecting it.
	controller.setup_board(board)
	controller.activate()
	player.apply_poisoned(20.0)
	var poisoned_clot: Vector2i = controller.get_clot_cells()[0]
	controller.on_player_tile_entered(poisoned_clot.x, poisoned_clot.y)
	_check("blamer poisoned step ends accusation", controller.is_active(), false)
	_check("blamer poisoned step clears clots", controller.get_clot_count(), 0)
	_check("blamer poisoned step no blood", controller.get_collected(), 0)
	_check("blamer poisoned step no bleeding", player.get_broken_hp(), 0)
	player.remove_effect("poisoned")
	# Deferred damage: resolved only when the contact roll did not poison.
	controller.setup_board(board)
	controller.activate()
	var deferred_goal: int = controller.get_goal()
	controller.begin_contact_effect()
	controller.on_player_damage()
	_check("blamer deferred damage not applied yet", controller.get_goal(), deferred_goal)
	controller.end_contact_effect()
	_check("blamer deferred damage applied after roll", controller.get_goal(), deferred_goal - 1)
	_check("blamer deferred damage keeps hp", player.get_hp(), 10)
	controller.setup_board(board)
	controller.activate()
	controller.begin_contact_effect()
	controller.on_player_damage()
	player.apply_poisoned(20.0)
	controller.on_player_poisoned()
	controller.end_contact_effect()
	_check("blamer deferred poison cancels blood", controller.is_active(), false)
	_check("blamer deferred poison no bleeding", player.get_broken_hp(), 0)
	_check("blamer deferred poison removes blame", player.has_effect("blame"), false)
	player.remove_effect("poisoned")
	# Same-hit contact poison through CharacterController ends without blood.
	var contact_board := _new_board(5)
	var contact_player := _new_character(10)
	var contact_fake := FakeGameManager.new()
	contact_fake.board = contact_board
	contact_fake.player = contact_player
	var contact_blamer := BlamerController.new(contact_fake)
	contact_fake.blamer = contact_blamer
	contact_blamer.init()
	contact_blamer.setup_board(contact_board)
	contact_blamer.activate()
	var contact_ctrl := CharacterController.new(contact_player, null, contact_fake)
	add_child(contact_ctrl)
	contact_fake.char_ctrl = contact_ctrl
	contact_blamer.begin_contact_effect()
	contact_fake.on_player_damage()
	contact_ctrl.apply_contact_effect({"effect": "poisoned", "effect_chance": 1.0, "effect_duration": 20.0}, 1)
	contact_blamer.end_contact_effect()
	_check("blamer contact poison applied", contact_player.has_effect("poisoned"), true)
	_check("blamer contact poison ends accusation", contact_blamer.is_active(), false)
	_check("blamer contact poison no bleeding", contact_player.get_broken_hp(), 0)
	_check("blamer contact poison keeps hp", contact_player.get_hp(), 10)
	contact_ctrl.free()
	contact_blamer.free()
	# A non-poison frozen contact still counts damage blood after deferral.
	var stal_board := _new_board(5)
	var stal_player := _new_character(10)
	stal_player.set_pos_x(2)
	stal_player.set_pos_y(1)
	var stal_fake := FakeGameManager.new()
	stal_fake.board = stal_board
	stal_fake.player = stal_player
	var stal_blamer := BlamerController.new(stal_fake)
	stal_fake.blamer = stal_blamer
	stal_blamer.init()
	stal_blamer.setup_board(board)
	stal_blamer.setup_board(stal_board)
	stal_blamer.activate()
	stal_board[2][1].set_hazardtype("stalagmite")
	var stal_ctrl := CharacterController.new(stal_player, null, stal_fake)
	add_child(stal_ctrl)
	stal_fake.char_ctrl = stal_ctrl
	var stal_goal: int = stal_blamer.get_goal()
	stal_ctrl.verify_tile(stal_board)
	_check("blamer stalagmite blood after deferral", stal_blamer.get_goal(), stal_goal - 1)
	_check("blamer stalagmite collected unchanged", stal_blamer.get_collected(), 0)
	_check("blamer stalagmite keeps active", stal_blamer.is_active(), true)
	_check("blamer stalagmite hp damaged by hazard", stal_player.get_hp(), 9)
	_check("blamer stalagmite frozen applied", stal_player.get_frozen_percent(), 25)
	_check("blamer stalagmite no extra hp blood loss", stal_player.get_broken_hp(), 0)
	stal_ctrl.free()
	stal_blamer.free()
	controller.free()

	# ----- Eggs behavior in CharacterTileEffects -----
	var eggs_board := _new_board(5)
	eggs_board[2][1].set_hazardtype("eggs")
	eggs_board[2][1].set_marked(true)
	eggs_board[2][1].set_flagged(true)
	eggs_board[2][1].set_jumpflagged(true)
	var eggs_player := _new_character(10)
	eggs_player.set_pos_x(2)
	eggs_player.set_pos_y(1)
	var eggs_fake := FakeGameManager.new()
	eggs_fake.board = eggs_board
	eggs_fake.player = eggs_player
	var eggs_blamer := BlamerController.new(eggs_fake)
	eggs_fake.blamer = eggs_blamer
	eggs_blamer.init()
	eggs_blamer.setup_board(eggs_board)
	var eggs_ctrl := CharacterController.new(eggs_player, null, eggs_fake)
	add_child(eggs_ctrl)
	eggs_fake.char_ctrl = eggs_ctrl
	eggs_ctrl.verify_tile(eggs_board)
	var opened_tile = eggs_board[2][1]
	_check("blamer eggs open hazard type", opened_tile.get_hazardtype(), "eggs_open")
	_check("blamer eggs open clears marked", opened_tile.is_marked(), false)
	_check("blamer eggs open clears flagged", opened_tile.is_flagged(), false)
	_check("blamer eggs open clears jumpflag", opened_tile.is_jumpflagged(), false)
	_check("blamer eggs open clears unhideable", opened_tile.is_unhideable(), false)
	_check("blamer eggs triggers accusation", eggs_blamer.is_active(), true)
	_check("blamer eggs applies blame effect", eggs_player.has_effect("blame"), true)
	_check("blamer eggs unlocks input", eggs_fake.game_input_locked, false)
	# Stepping on a second eggs nest while accused hurts once and counts blood.
	eggs_board[2][2].set_clot(false)
	eggs_blamer.restore_board(eggs_board)
	eggs_board[2][2].set_hazardtype("eggs")
	eggs_board[2][2].set_marked(true)
	eggs_player.set_limit_ap(5)
	eggs_player.set_ap(2)
	eggs_player.set_limit_sp(5)
	eggs_player.set_sp(3)
	eggs_player.set_pos_x(2)
	eggs_player.set_pos_y(2)
	var eggs_goal: int = eggs_blamer.get_goal()
	var eggs_collected_before: int = eggs_blamer.get_collected()
	eggs_ctrl.verify_tile(eggs_board)
	_check("blamer repeat eggs opens", eggs_board[2][2].get_hazardtype(), "eggs_open")
	_check("blamer repeat eggs hurts hp ignoring ap", eggs_player.get_hp(), 9)
	_check("blamer repeat eggs keeps ap", eggs_player.get_ap(), 2)
	_check("blamer repeat eggs keeps sp", eggs_player.get_sp(), 3)
	_check("blamer repeat eggs reduces goal by one", eggs_blamer.get_goal(), eggs_goal - 1)
	_check("blamer repeat eggs collected unchanged", eggs_blamer.get_collected(), eggs_collected_before)
	_check("blamer repeat eggs keeps active", eggs_blamer.is_active(), true)
	eggs_ctrl.free()
	eggs_blamer.free()

	# Stepping on eggs plays the crunch sound.
	var old_sfx_enabled: bool = AudioManager.sfx_enabled
	var old_sfx_volume: float = AudioManager.sfx_volume
	AudioManager.sfx_enabled = true
	AudioManager.sfx_volume = 0.3
	AudioManager.stop_all_sfx()
	var crunch_board := _new_board(5)
	crunch_board[2][1].set_hazardtype("eggs")
	var crunch_player := _new_character(10)
	crunch_player.set_pos_x(2)
	crunch_player.set_pos_y(1)
	var crunch_fake := FakeGameManager.new()
	crunch_fake.board = crunch_board
	crunch_fake.player = crunch_player
	var crunch_blamer := BlamerController.new(crunch_fake)
	crunch_fake.blamer = crunch_blamer
	crunch_blamer.init()
	crunch_blamer.setup_board(crunch_board)
	var crunch_ctrl := CharacterController.new(crunch_player, null, crunch_fake)
	add_child(crunch_ctrl)
	crunch_fake.char_ctrl = crunch_ctrl
	crunch_ctrl.verify_tile(crunch_board)
	var crunch_playing: int = 0
	for pooled in AudioManager._sfx_pool:
		if pooled.playing and pooled.stream != null and pooled.stream.resource_path.ends_with("crunch.mp3"):
			crunch_playing += 1
	_check("blamer eggs plays crunch sound", crunch_playing, 1)
	_check("blamer eggs with sound still opens", crunch_board[2][1].get_hazardtype(), "eggs_open")
	crunch_ctrl.free()
	crunch_blamer.free()
	AudioManager.stop_all_sfx()
	AudioManager.sfx_enabled = old_sfx_enabled
	AudioManager.sfx_volume = old_sfx_volume

	# Stealth leaves eggs intact (no open, no blame, no damage, no sound).
	var stealth_board := _new_board(5)
	stealth_board[2][1].set_hazardtype("eggs")
	stealth_board[2][1].set_marked(true)
	var stealth_player := _new_character(10)
	stealth_player.set_pos_x(2)
	stealth_player.set_pos_y(1)
	stealth_player.inventory.append("stealth")
	var stealth_fake := FakeGameManager.new()
	stealth_fake.board = stealth_board
	stealth_fake.player = stealth_player
	var stealth_blamer := BlamerController.new(stealth_fake)
	stealth_fake.blamer = stealth_blamer
	stealth_blamer.init()
	stealth_blamer.setup_board(stealth_board)
	var stealth_ctrl := CharacterController.new(stealth_player, null, stealth_fake)
	add_child(stealth_ctrl)
	stealth_fake.char_ctrl = stealth_ctrl
	AudioManager.stop_all_sfx()
	stealth_ctrl.verify_tile(stealth_board)
	_check("blamer stealth leaves eggs closed", stealth_board[2][1].get_hazardtype(), "eggs")
	_check("blamer stealth keeps eggs marked", stealth_board[2][1].is_marked(), true)
	_check("blamer stealth no accusation", stealth_blamer.is_active(), false)
	_check("blamer stealth no blame effect", stealth_player.has_effect("blame"), false)
	_check("blamer stealth no damage", stealth_player.get_hp(), 10)
	var stealth_crunch_playing: int = 0
	for pooled in AudioManager._sfx_pool:
		if pooled.playing and pooled.stream != null and pooled.stream.resource_path.ends_with("crunch.mp3"):
			stealth_crunch_playing += 1
	_check("blamer stealth no crunch sound", stealth_crunch_playing, 0)
	stealth_ctrl.free()
	stealth_blamer.free()

	# Stealth also leaves nests closed and untriggered.
	var stealth_nest_board := _new_board(5)
	stealth_nest_board[2][1].set_hazardtype("nest")
	stealth_nest_board[2][1].set_marked(true)
	var stealth_nest_player := _new_character(10)
	stealth_nest_player.set_pos_x(2)
	stealth_nest_player.set_pos_y(1)
	stealth_nest_player.inventory.append("stealth")
	var stealth_nest_fake := FakeGameManager.new()
	stealth_nest_fake.board = stealth_nest_board
	stealth_nest_fake.player = stealth_nest_player
	var stealth_nest_ctrl := CharacterController.new(stealth_nest_player, null, stealth_nest_fake)
	add_child(stealth_nest_ctrl)
	stealth_nest_fake.char_ctrl = stealth_nest_ctrl
	stealth_nest_ctrl.verify_tile(stealth_nest_board)
	_check("blamer stealth leaves nest closed", stealth_nest_board[2][1].get_hazardtype(), "nest")
	_check("blamer stealth keeps nest marked", stealth_nest_board[2][1].is_marked(), true)
	_check("blamer stealth no criticize", stealth_nest_player.is_criticized(), false)
	_check("blamer stealth nest no damage", stealth_nest_player.get_hp(), 10)
	stealth_nest_ctrl.free()

	# Suspension freezes collection, timer and process; shutdown cleans up.
	var s_board := _new_board(5)
	var s_player := _new_character(10)
	s_player.set_pos_x(2)
	s_player.set_pos_y(2)
	var s_fake := FakeGameManager.new()
	s_fake.board = s_board
	s_fake.player = s_player
	var s_ctrl := BlamerController.new(s_fake)
	s_fake.blamer = s_ctrl
	s_ctrl.init()
	s_ctrl.setup_board(s_board)
	s_ctrl.activate()
	var s_cell: Vector2i = s_ctrl.get_clot_cells()[0]
	s_ctrl.suspend()
	_check("blamer suspended", s_ctrl.is_suspended(), true)
	_check("blamer suspended not active", s_ctrl.is_active(), false)
	_check("blamer suspended collect rejected", s_ctrl.collect_clot_at(s_cell.x, s_cell.y), false)
	var suspended_time: float = s_ctrl.get_remaining_time()
	s_ctrl.advance(5.0)
	_check("blamer suspended timer frozen", s_ctrl.get_remaining_time(), suspended_time)
	s_ctrl.shutdown()
	_check("blamer shutdown clears accusation", s_ctrl.is_active(), false)
	_check("blamer shutdown clears effect", s_player.has_effect("blame"), false)
	s_ctrl.free()

	# ----- Reversion restores active accusation, timer and clots -----
	var rev_scenario: Array = _make_scenario(spawned, 10)
	var rev_board: Array = rev_scenario[0]
	var rev_player: CharacterModel = rev_scenario[1]
	var rev_char: CharacterController = rev_scenario[2]
	var rev_fake: FakeGameManager = rev_scenario[3]
	rev_fake.board = rev_board
	rev_fake.player = rev_player
	rev_fake.char_ctrl = rev_char
	var rev_blamer := BlamerController.new(rev_fake)
	rev_fake.blamer = rev_blamer
	rev_blamer.init()
	rev_blamer.setup_board(rev_board)
	rev_blamer.activate()
	var rev_goal: int = rev_blamer.get_goal()
	var rev_first: Vector2i = rev_blamer.get_clot_cells()[0]
	rev_blamer.collect_clot_at(rev_first.x, rev_first.y)
	var rev_collected: int = rev_blamer.get_collected()
	rev_blamer.advance(3.0)
	var rev_time: float = rev_blamer.get_remaining_time()
	var rev_cells: Array = rev_blamer.get_clot_cells()
	var reversion := ReversionManager.new(rev_fake)
	reversion.save_state()
	_check("blamer reversion saves snapshot", reversion.saved_state.has("blamer"), true)
	_check("blamer reversion snapshot goal", int(reversion.saved_state.get("blamer", {}).get("goal", 0)), rev_goal)
	_check("blamer reversion snapshot collected", int(reversion.saved_state.get("blamer", {}).get("collected", 0)), rev_collected)
	rev_blamer.cancel()
	_check("blamer reversion cancelled state", rev_blamer.is_active(), false)
	_check("blamer reversion restores", reversion.restore_state(), true)
	_check("blamer reversion active after restore", rev_blamer.is_active(), true)
	_check("blamer reversion goal restored", rev_blamer.get_goal(), rev_goal)
	_check("blamer reversion collected restored", rev_blamer.get_collected(), rev_collected)
	_check("blamer reversion time restored", rev_blamer.get_remaining_time(), rev_time)
	_check("blamer reversion effect restored", rev_player.has_effect("blame"), true)
	_check("blamer reversion effect time restored", rev_player.get_effect_time("blame"), rev_time)
	_check("blamer reversion clot count restored", rev_blamer.get_clot_cells().size(), rev_cells.size())
	var rev_cells_ok: bool = true
	for cell in rev_cells:
		if not rev_blamer.has_clot_at(cell.x, cell.y) or not rev_board[cell.x][cell.y].has_clot():
			rev_cells_ok = false
	_check("blamer reversion clot cells restored", rev_cells_ok, true)
	rev_blamer.free()
	rev_char.free()

	# Reverting to a snapshot without an accusation clears blame and clots.
	var clean_scenario: Array = _make_scenario(spawned, 10)
	var clean_board: Array = clean_scenario[0]
	var clean_player: CharacterModel = clean_scenario[1]
	var clean_char: CharacterController = clean_scenario[2]
	var clean_fake: FakeGameManager = clean_scenario[3]
	clean_fake.board = clean_board
	clean_fake.player = clean_player
	clean_fake.char_ctrl = clean_char
	var clean_blamer := BlamerController.new(clean_fake)
	clean_fake.blamer = clean_blamer
	clean_blamer.init()
	clean_blamer.setup_board(clean_board)
	var clean_reversion := ReversionManager.new(clean_fake)
	clean_reversion.save_state()
	clean_blamer.activate()
	_check("blamer clean snapshot activates", clean_blamer.is_active(), true)
	_check("blamer clean snapshot reverts", clean_reversion.restore_state(), true)
	_check("blamer clean snapshot leaves inactive", clean_blamer.is_active(), false)
	_check("blamer clean snapshot removes blame", clean_player.has_effect("blame"), false)
	_check("blamer clean snapshot no clots", clean_blamer.get_clot_count(), 0)
	clean_blamer.free()
	clean_char.free()

	# ----- Renderer and HUD integration -----
	var renderer = load("res://scripts/views/TileRenderer.gd").new()
	renderer.init_renderer("snow")
	var renderer_board := _new_board(5)
	renderer.set_board(renderer_board)
	_check("blamer renderer clot texture loaded", renderer.get_texture("clot") != null, true)
	_check("blamer clot draws half size", TileSector.CLOT_SIZE_SCALE, 0.5)
	_check("blamer renderer marked eggs texture loaded", renderer.get_texture("eggs_marked") != null, true)
	_check("blamer renderer marked jump eggs texture loaded", renderer.get_texture("eggs_jumpmarked") != null, true)
	var marked_egg := TileModel.new()
	marked_egg.set_hazardtype("eggs")
	marked_egg.set_marked(true)
	_check("blamer renderer marked eggs sprite", renderer.get_hazard_sprite_name(marked_egg), "eggs_marked")
	marked_egg.set_jumpflagged(true)
	_check("blamer renderer marked jump eggs sprite", renderer.get_hazard_sprite_name(marked_egg), "eggs_jumpmarked")
	renderer.free()

	var hud = load("res://scenes/game/HUD.tscn").instantiate()
	add_child(hud)
	var hud_player := _new_character(10)
	hud_player.apply_blame(30.0)
	hud_player.set_effect_time("blame", 15.0)
	hud._update_effects(hud_player)
	var blame_icon = hud._effect_icons.get("blame")
	_check("blamer hud icon exists", blame_icon != null, true)
	if blame_icon != null:
		_check("blamer hud icon texture", blame_icon._texture != null and blame_icon._texture.resource_path.ends_with("/blame.png"), true)
		_check("blamer hud icon has timer", blame_icon._has_timer, true)
		_check("blamer hud icon wedge half", blame_icon._remaining, 0.5)
	var old_hud_config: Dictionary = GameManager.config.duplicate(true)
	GameManager.config = {"zone": "snow"}
	var hud_board := _new_board(5)
	var hud_player2 := _new_character(10)
	hud_player2.set_pos_x(1)
	hud_player2.set_pos_y(1)
	var hud_tile: TileModel = hud_board[1][1]
	hud_tile.set_hazardtype("eggs")
	hud_tile.set_marked(true)
	hud._update_current_tile(hud_board, hud_player2)
	_check("blamer hud current marked eggs", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/snow/eggs_marked.png"), true)
	hud_tile.set_jumpflagged(true)
	hud._update_current_tile(hud_board, hud_player2)
	_check("blamer hud current marked jump eggs", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/snow/eggs_jumpmarked.png"), true)
	GameManager.config = old_hud_config
	hud.free()

	# ----- Writing.mp3 loop tied to BubbleText typing animation -----
	var old_w_enabled: bool = AudioManager.sfx_enabled
	var old_w_volume: float = AudioManager.sfx_volume
	AudioManager.sfx_enabled = true
	AudioManager.sfx_volume = 0.3
	AudioManager.stop_all_sfx()
	AudioManager.start_write_animation_sfx()
	_check("writing sfx active", AudioManager.is_write_animating, true)
	_check("writing sfx player exists", AudioManager.text_audio != null, true)
	if AudioManager.text_audio != null:
		_check("writing sfx stream loops", AudioManager.text_audio.stream is AudioStreamMP3 and (AudioManager.text_audio.stream as AudioStreamMP3).loop, true)
		_check("writing sfx is playing", AudioManager.text_audio.playing, true)
	AudioManager.stop_write_animation_sfx()
	_check("writing sfx stop clears flag", AudioManager.is_write_animating, false)
	_check("writing sfx stop clears player", AudioManager.text_audio == null, true)
	AudioManager.stop_all_sfx()
	_check("writing sfx stop_all resets flag", AudioManager.is_write_animating, false)

	var bubble = load("res://scenes/game/BubbleText.tscn").instantiate()
	add_child(bubble)
	AudioManager.stop_all_sfx()
	bubble._on_display_text("ab", Callable())
	_check("bubble typing starts writing sfx", AudioManager.is_write_animating, true)
	bubble._on_type_tick()
	_check("bubble typing keeps writing sfx", AudioManager.is_write_animating, true)
	bubble._on_type_tick()
	_check("bubble typing finish stops writing sfx", AudioManager.is_write_animating, false)
	AudioManager.stop_all_sfx()
	bubble._on_display_text("abcd", Callable())
	_check("bubble typing restart starts writing sfx", AudioManager.is_write_animating, true)
	bubble._on_stop_typing()
	_check("bubble stop typing stops writing sfx", AudioManager.is_write_animating, false)
	bubble.free()
	AudioManager.stop_all_sfx()
	AudioManager.sfx_enabled = old_w_enabled
	AudioManager.sfx_volume = old_w_volume

	# ----- Lifecycle wiring helpers -----
	var session_board := _new_board(5)
	var session_player := _new_character(10)
	var session_fake := FakeGameManager.new()
	session_fake.board = session_board
	session_fake.player = session_player
	var session_blamer := BlamerController.new(session_fake)
	session_fake.blamer = session_blamer
	GameSetup.new(session_fake)._setup_blamer()
	_check("blamer setup initializes dialogs", session_blamer.dialogs != null and session_blamer.dialogs.dialog_manager != null, true)
	_check("blamer setup registers board", session_blamer.is_active(), false)
	session_blamer.free()

	var level_fake := FakeLevelManager.new()
	level_fake.board = _new_board(5)
	level_fake.player = _new_character(10)
	var level_blamer := BlamerController.new(level_fake)
	level_fake.blamer = level_blamer
	level_blamer.init()
	level_blamer.setup_board(level_fake.board)
	level_blamer.suspend()
	var level_mgr := LevelManager.new(level_fake)
	level_mgr._sync_blamer()
	_check("blamer level sync resets suspension", level_blamer.is_suspended(), false)
	level_mgr._suspend_blamer()
	_check("blamer level suspend freezes", level_blamer.is_suspended(), true)
	level_blamer.free()

	var hazard_fake := FakeLevelManager.new()
	hazard_fake.board = _new_board(5)
	hazard_fake.board[2][2].set_clot(true)
	hazard_fake.player = _new_character(10)
	hazard_fake.board_ctrl = RecordingBoardCtrl.new()
	hazard_fake.config = {"mode": "custom", "size": 5, "hazards": 2, "zone": "snow"}
	var hazard_blamer := BlamerController.new(hazard_fake)
	hazard_blamer.init()
	hazard_blamer.restore_board(hazard_fake.board)
	hazard_fake.blamer = hazard_blamer
	HazardManager.new(hazard_fake).regenerate(hazard_fake)
	_check("blamer hazard regen re-adopts clots", hazard_blamer.has_clot_at(2, 2), true)
	_check("blamer hazard regen keeps board clot", hazard_fake.board[2][2].has_clot(), true)
	hazard_blamer.free()

	# Live autoload exposes the controller as a Node child.
	_check("blamer autoload controller exists", GameManager.get_blamer_controller() != null, true)
	_check("blamer autoload alias matches", GameManager.blamer == GameManager.get_blamer_controller(), true)


func _test_smoker() -> void:
	var spawned: Array = []
	# ----- Assets, definition and exact locales -----
	for path in [
		"res://assets/hud/game/stats/smoker.png",
		"res://assets/sprites/tiles/scrapland/scrapnest.png",
		"res://assets/sprites/tiles/scrapland/scrapnest_marked.png",
		"res://assets/sprites/tiles/scrapland/scrapnest_jumpmarked.png",
		"res://assets/sprites/tiles/scrapland/scrapnest_open.png",
	]:
		_check("smoker asset exists %s" % path, ResourceLoader.exists(path), true)

	var def: Dictionary = BoardController.get_hazard_definition("scrapnest")
	_check("scrapnest family", str(def.get("family", "")), "nest")
	_check("scrapnest zone", str(def.get("zone", "")), "scrapland")
	_check("scrapnest weight", float(def.get("weight", 0.0)), 0.02)
	_check("scrapnest min level", int(def.get("min_level", 0)), 8)

	var expected_by_code: Dictionary = {
		"en": {
			"infection": "Ey mon... yuh smell like de heavy smoke. Mi can smell it pon yuh skin, bredda.",
			"request": "Carry mi to de thick smoke, mon. Six second. Dat's all mi need. Six likkle second an' we good.",
			"progress": "Yeeeah mon... dat's de good stuff... nuh move, bredda, nuh move...",
			"patience_low": "Come on mon, come on! Mi shakin' here. Find mi de smoke or mi bite yuh, seen?",
			"success": "Ohhh Jah... dat hit sweet, mon. Yuh alright, smoke-man. Yuh alright.",
			"farewell": "Mi ago lay down inna de dark now. Yuh find more smoke... yuh know where mi deh.",
			"failure": "NUTTIN. Yuh give mi NUTTIN, mon. Fine den. Mi tek a bite outta yuh instead.",
			"heavy_hotsmoke": "TOO HOT MON dat nuh smoke dat FIRE get mi outta here\u2014",
			"player_hurt": "Ey mon! Yuh tryin' to shake mi off?! Mi bite yuh fi dat!",
			"fueled": "Wha' dis?! Yuh smell like oil now, mon. Mi nuh like dat smell. Wash it off!",
			"burned": "FIRE?! Yuh a walkin' torch, mon! Mi outta here before mi cook!",
		},
		"es": {
			"infection": "Eh, amigo... hueles a humo pesado. Lo huelo en tu piel, hermano.",
			"request": "Llévame al humo espeso, amigo. Seis segundos. Es todo lo que necesito. Seis segunditos y estamos a mano.",
			"progress": "Sííí, amigo... eso es lo bueno... no te muevas, hermano, no te muevas...",
			"patience_low": "¡Vamos, amigo, vamos! Estoy temblando. Encuéntrame humo o te muerdo, ¿viste?",
			"success": "Ohhh... eso pegó dulce, amigo. Estás bien, hombre de humo. Estás bien.",
			"farewell": "Me voy a acostar en lo oscuro. Si encuentras más humo... ya sabes dónde estoy.",
			"failure": "NADA. No me diste NADA, amigo. Bien. Entonces te muerdo a ti.",
			"heavy_hotsmoke": "¡MUY CALIENTE, AMIGO, eso no es humo, es FUEGO, sácame de aquí—",
			"player_hurt": "¡Eh, amigo! ¿Tratando de quitártela de encima?! ¡Te muerdo por eso!",
			"fueled": "¿¡Qué es esto?! Ahora hueles a petróleo, amigo. No me gusta ese olor. ¡Lávate!",
			"burned": "¿¡FUEGO?! ¡Eres una antorcha caminante, amigo! ¡Me voy antes de cocinarme!",
		},
		"mx": {
			"infection": "Eh, carnal... hueles a humo pesado. Te lo huelo en la piel, bro.",
			"request": "Llévame al humo espeso, carnal. Seis segundos. Es todo lo que ocupo. Seis segunditos y quedamos a mano.",
			"progress": "Sííí, carnal... eso es lo bueno... no te muevas, bro, no te muevas...",
			"patience_low": "¡Ándale, carnal, ándale! Estoy temblando. Encuéntrame humo o te muerdo, ¿va?",
			"success": "Ohhh... eso pegó chido, carnal. Estás bien, hombre de humo. Estás bien.",
			"farewell": "Me voy a acostar en lo oscuro. Si encuentras más humo... ya sabes dónde ando.",
			"failure": "NADA. No me diste NADA, carnal. Sale. Entonces te muerdo a ti.",
			"heavy_hotsmoke": "¡MUY CALIENTE, CARNAL, eso no es humo, es FUEGO, sácame de aquí—",
			"player_hurt": "¡Eh, carnal! ¿Tratando de quitármela de encima?! ¡Te muerdo por eso!",
			"fueled": "¿¡Qué es esto?! Ahora hueles a petróleo, carnal. No me gusta ese olor. ¡Lávate!",
			"burned": "¿¡FUEGO?! ¡Eres una antorcha caminante, carnal! ¡Me voy antes de cocinarme!",
		},
		"pr": {
			"infection": "Ei, cara... você cheira a fumaça pesada. Sinto o cheiro na sua pele, irmão.",
			"request": "Me leva pra fumaça espessa, cara. Seis segundos. É tudo que eu preciso. Seis segundinhos e estamos quites.",
			"progress": "Siiim, cara... isso é o bom... não se mexe, irmão, não se mexe...",
			"patience_low": "Vai, cara, vai! Tô tremendo aqui. Acha fumaça pra mim ou eu te mordo, viu?",
			"success": "Ohhh... isso bateu doce, cara. Você tá bem, homem da fumaça. Tá bem.",
			"farewell": "Vou deitar no escuro agora. Se achar mais fumaça... você sabe onde eu tô.",
			"failure": "NADA. Você não me deu NADA, cara. Beleza. Então eu te mordo.",
			"heavy_hotsmoke": "MUITO QUENTE, CARA, isso não é fumaça, é FOGO, me tira daqui—",
			"player_hurt": "Ei, cara! Tentando me tirar de cima?! Te mordo por isso!",
			"fueled": "Que isso?! Agora você cheira a petróleo, cara. Não gosto desse cheiro. Vai se lavar!",
			"burned": "FOGO?! Você é uma tocha ambulante, cara! Tô fora antes de cozinhar!",
		},
	}
	var expected_texts: Dictionary = expected_by_code["en"]
	for code in ["en", "es", "mx", "pr"]:
		var parsed = JSON.parse_string(FileAccess.get_file_as_string("res://assets/locales/%s.json" % code))
		_check("smoker locale %s parses" % code, parsed is Dictionary, true)
		if parsed is Dictionary:
			var block: Dictionary = parsed.get("smoker", {})
			var expected: Dictionary = expected_by_code[code]
			for key in ["infection", "request", "progress", "patience_low", "success", "farewell", "failure"]:
				_check("smoker locale %s %s" % [code, key], str(block.get(key, "")), expected[key])
			var reactions: Dictionary = block.get("reactions", {})
			for key in ["heavy_hotsmoke", "player_hurt", "fueled", "burned"]:
				_check("smoker locale %s %s" % [code, key], str(reactions.get(key, "")), expected[key])

	# ----- Dialog manager / dialogs headless -----
	var dm := SmokerDialogManager.new(null, {})
	_check("smoker dialog default speaker icon", dm.speaker_icon, "smoker")
	var shown_icons: Array = []
	var shown_lines: Array = []
	var typed_done: Array = [false]
	dm.show_bubble.connect(func(icon): shown_icons.append(icon))
	dm.display_text.connect(func(text, _cb): shown_lines.append(text))
	dm.type_writer("hola", func(): typed_done[0] = true)
	_check("smoker dialog type_writer completes headless", typed_done[0], true)
	_check("smoker dialog show bubble icon", shown_icons.has("smoker"), true)
	_check("smoker dialog emitted line", shown_lines, ["hola"])
	var seq_done: Array = [false]
	dm.sequence([{"text": "a"}, {"text": "b"}], func(): seq_done[0] = true)
	_check("smoker dialog sequence completes headless", seq_done[0], true)
	dm.destroy()

	var prev_locale: String = LocaleManager.get_current_locale()
	LocaleManager.load_locale("en")
	var sd := SmokerDialogs.new(LocaleManager, null)
	sd.init()
	_check("smoker dialogs manager icon", sd.dialog_manager.speaker_icon, "smoker")
	var sd_texts: Array = []
	sd.dialog_manager.display_text.connect(func(text, _cb): sd_texts.append(text))
	var intro_done: Array = [false]
	sd.show_infection(func(): intro_done[0] = true)
	_check("smoker infection complete", intro_done[0], true)
	_check("smoker infection two lines", sd_texts, [expected_texts["infection"], expected_texts["request"]])
	sd_texts.clear()
	sd.show_progress()
	_check("smoker progress text", sd_texts, [expected_texts["progress"]])
	sd_texts.clear()
	sd.show_low_patience()
	_check("smoker low patience text", sd_texts, [expected_texts["patience_low"]])
	sd_texts.clear()
	sd.show_success()
	_check("smoker success lines", sd_texts, [expected_texts["success"], expected_texts["farewell"]])
	sd_texts.clear()
	sd.show_hotsmoke_reaction()
	_check("smoker hotsmoke reaction text", sd_texts, ["TOO HOT MON dat nuh smoke dat FIRE get mi outta here\u2014"])
	sd_texts.clear()
	sd.show_player_hurt_reaction()
	_check("smoker hurt reaction text", sd_texts, ["Ey mon! Yuh tryin' to shake mi off?! Mi bite yuh fi dat!"])
	sd_texts.clear()
	sd.show_fueled_reaction()
	_check("smoker fueled reaction text", sd_texts, ["Wha' dis?! Yuh smell like oil now, mon. Mi nuh like dat smell. Wash it off!"])
	sd_texts.clear()
	sd.show_burned_reaction()
	_check("smoker burned reaction text", sd_texts, ["FIRE?! Yuh a walkin' torch, mon! Mi outta here before mi cook!"])
	sd_texts.clear()
	var fail_player := _new_character(10)
	var fail_fake := FakeGameManager.new()
	fail_fake.player = fail_player
	sd.show_failure(fail_fake)
	_check("smoker failure line", sd_texts, [expected_texts["failure"]])
	_check("smoker failure applies hurt", fail_player.get_hp(), 9)
	_check("smoker failure applies poison once", fail_player.has_effect("poisoned"), true)
	var no_pen_player := _new_character(10)
	var no_pen_fake := FakeGameManager.new()
	no_pen_fake.player = no_pen_player
	sd.show_failure(no_pen_fake, Callable(), false)
	_check("smoker failure penalty optional", no_pen_player.has_effect("poisoned"), false)
	sd.destroy()
	LocaleManager.load_locale(prev_locale)

	# ----- CharacterModel controller-owned smoker timer -----
	var timer_player := _new_character(10)
	timer_player.apply_smoker()
	_check("smoker effect applied", timer_player.has_effect("smoker"), true)
	_check("smoker is_smoker alias", timer_player.is_smoker(), true)
	_check("smoker duration 20", float(timer_player.get_effect("smoker").get("duration", 0.0)), 20.0)
	timer_player.tick_effects(5.0)
	_check("smoker tick_effects does not advance", timer_player.get_effect_time("smoker"), 20.0)
	timer_player.set_effect_time("smoker", 12.0)
	timer_player.tick_effects(1.0)
	_check("smoker keeps controller synced time", timer_player.get_effect_time("smoker"), 12.0)

	# ----- Scrapland test board places the scrap nest -----
	var test_board: Array = ScraplandTestController.new(_new_character(10)).get_test_board()
	_check("scrapland testboard scrapnest", test_board[12][3].get_hazardtype(), "scrapnest")

	# ----- Stepping on nest attaches smoker (20s timer, smoke 0) -----
	var scenario: Array = _make_movement_scenario(5, spawned)
	var board: Array = scenario[0]
	var player: CharacterModel = scenario[1]
	var ctrl: CharacterController = scenario[2]
	var fake: FakeGameManager = scenario[3]
	var controller := SmokerController.new(fake)
	fake.smoker = controller
	controller.init()
	controller.setup_board(board)
	spawned.append(controller)
	board[1][0].set_hazardtype("scrapnest")
	board[1][0].set_marked(true)
	board[1][0].set_flagged(true)
	board[1][0].set_jumpflagged(true)
	board[1][0].set_unhideable(true)
	var old_scrap_sfx_enabled: bool = AudioManager.sfx_enabled
	var old_scrap_sfx_volume: float = AudioManager.sfx_volume
	AudioManager.sfx_enabled = true
	AudioManager.sfx_volume = 0.3
	AudioManager.stop_all_sfx()
	ctrl.move_character("Right", board)
	ctrl.verify_tile(board)
	var scrap_crunch_playing: int = 0
	for pooled in AudioManager._sfx_pool:
		if pooled.playing and pooled.stream != null and pooled.stream.resource_path.ends_with("crunch.mp3"):
			scrap_crunch_playing += 1
	_check("smoker step plays crunch sound", scrap_crunch_playing, 1)
	AudioManager.stop_all_sfx()
	AudioManager.sfx_enabled = old_scrap_sfx_enabled
	AudioManager.sfx_volume = old_scrap_sfx_volume
	_check("smoker step lands", player.get_pos_x(), 1)
	_check("smoker step opens scrapnest", board[1][0].get_hazardtype(), "scrapnest_open")
	_check("smoker step clears marked", board[1][0].is_marked(), false)
	_check("smoker step clears flagged", board[1][0].is_flagged(), false)
	_check("smoker step clears jumpflag", board[1][0].is_jumpflagged(), false)
	_check("smoker step clears unhideable", board[1][0].is_unhideable(), false)
	_check("smoker step active", controller.is_active(), true)
	_check("smoker step applies effect", player.has_effect("smoker"), true)
	_check("smoker step patience 20", controller.get_remaining_time(), 20.0)
	_check("smoker step effect time 20", player.get_effect_time("smoker"), 20.0)
	_check("smoker step smoke counter 0", controller.get_smoke_time(), 0.0)
	_check("smoker step no damage", player.get_hp(), 10)
	_check("smoker step no poison", player.has_effect("poisoned"), false)
	_check("smoker step unlocks input", fake.game_input_locked, false)

	# Progress text appears once when accumulating heavy smoke.
	board[1][0].set_heavy_smoke(true)
	controller.advance(1.0)
	_check("smoker progress counts heavy smoke", controller.get_smoke_time(), 1.0)
	_check("smoker progress shown flag", controller.is_progress_shown(), true)
	_check("smoker progress patience full", controller.get_remaining_time(), 20.0)
	_check("smoker progress effect synced", player.get_effect_time("smoker"), 20.0)
	# Leaving heavy smoke keeps accumulated time but stops counting.
	board[1][0].set_heavy_smoke(false)
	controller.advance(2.0)
	_check("smoker smoke paused outside", controller.get_smoke_time(), 1.0)
	_check("smoker patience ticks outside", controller.get_remaining_time(), 18.0)
	# Re-entering heavy smoke restores patience because the request is being fulfilled.
	board[1][0].set_heavy_smoke(true)
	controller.advance(2.0)
	_check("smoker smoke resumes", controller.get_smoke_time(), 3.0)
	_check("smoker patience recovers inside smoke", controller.get_remaining_time(), 20.0)
	_check("smoker recovered effect synced", player.get_effect_time("smoker"), 20.0)
	board[1][0].set_heavy_smoke(false)

	# Low patience warning once.
	controller.advance(15.0)
	_check("smoker low patience threshold", controller.get_remaining_time(), 5.0)
	_check("smoker low patience warned", controller.is_low_patience_warned(), true)
	_check("smoker still active near timeout", controller.is_active(), true)

	# 20s without fulfilling bites: Poisoned and leaves.
	controller.advance(5.0)
	_check("smoker timeout leaves", controller.is_active(), false)
	_check("smoker timeout removes effect", player.has_effect("smoker"), false)
	_check("smoker timeout poisons", player.has_effect("poisoned"), true)
	_check("smoker timeout poison duration", player.get_effect_time("poisoned"), 20.0)
	_check("smoker timeout bite hp loss", player.get_hp(), 9)
	_check("smoker timeout unlocks input", fake.game_input_locked, false)
	controller.free()

	# ----- 6s inside heavy_smoke succeeds without poison -----
	var ok_scenario: Array = _make_movement_scenario(5, spawned)
	var ok_board: Array = ok_scenario[0]
	var ok_player: CharacterModel = ok_scenario[1]
	var ok_ctrl: CharacterController = ok_scenario[2]
	var ok_fake: FakeGameManager = ok_scenario[3]
	var ok_smoker := SmokerController.new(ok_fake)
	ok_fake.smoker = ok_smoker
	ok_smoker.init()
	ok_smoker.setup_board(ok_board)
	spawned.append(ok_smoker)
	ok_board[1][0].set_hazardtype("scrapnest")
	ok_ctrl.move_character("Right", ok_board)
	ok_ctrl.verify_tile(ok_board)
	_check("smoker success setup active", ok_smoker.is_active(), true)
	ok_board[1][0].set_heavy_smoke(true)
	ok_smoker.advance(5.9)
	_check("smoker success not yet at 5.9", ok_smoker.is_active(), true)
	_check("smoker success smoke 5.9", ok_smoker.get_smoke_time(), 5.9)
	ok_smoker.advance(0.1)
	_check("smoker success at 6s", ok_smoker.is_active(), false)
	_check("smoker success removes effect", ok_player.has_effect("smoker"), false)
	_check("smoker success no poison", ok_player.has_effect("poisoned"), false)
	_check("smoker success no damage", ok_player.get_hp(), 10)
	_check("smoker success unlocks input", ok_fake.game_input_locked, false)

	# ----- heavy_hotsmoke scares him away without biting -----
	var hot_scenario: Array = _make_movement_scenario(5, spawned)
	var hot_board: Array = hot_scenario[0]
	var hot_player: CharacterModel = hot_scenario[1]
	var hot_ctrl: CharacterController = hot_scenario[2]
	var hot_fake: FakeGameManager = hot_scenario[3]
	var hot_smoker := SmokerController.new(hot_fake)
	hot_fake.smoker = hot_smoker
	hot_smoker.init()
	hot_smoker.setup_board(hot_board)
	spawned.append(hot_smoker)
	hot_board[1][0].set_hazardtype("scrapnest")
	hot_ctrl.move_character("Right", hot_board)
	hot_ctrl.verify_tile(hot_board)
	hot_board[1][0].set_heavy_hotsmoke(true)
	hot_smoker.advance(1.0)
	_check("smoker hotsmoke flees", hot_smoker.is_active(), false)
	_check("smoker hotsmoke removes effect", hot_player.has_effect("smoker"), false)
	_check("smoker hotsmoke no poison", hot_player.has_effect("poisoned"), false)
	_check("smoker hotsmoke no hp loss", hot_player.get_hp(), 10)
	_check("smoker hotsmoke no smoke progress", hot_smoker.get_smoke_time(), 0.0)
	_check("smoker hotsmoke unlocks input", hot_fake.game_input_locked, false)
	# Entry hook also flees when stepping into hot smoke while attached.
	hot_board[1][0].set_heavy_smoke(false)
	hot_board[1][0].set_heavy_hotsmoke(false)
	hot_smoker.setup_board(hot_board)
	hot_smoker.activate()
	hot_board[1][0].set_heavy_hotsmoke(true)
	hot_smoker.on_player_tile_entered(1, 0)
	_check("smoker hotsmoke entry flees", hot_smoker.is_active(), false)
	_check("smoker hotsmoke entry no poison", hot_player.has_effect("poisoned"), false)

	# ----- Taking damage while attached angers smoker: hurt + Poisoned -----
	var hurt_scenario: Array = _make_movement_scenario(5, spawned)
	var hurt_board: Array = hurt_scenario[0]
	var hurt_player: CharacterModel = hurt_scenario[1]
	var hurt_ctrl: CharacterController = hurt_scenario[2]
	var hurt_fake: FakeGameManager = hurt_scenario[3]
	var hurt_smoker := SmokerController.new(hurt_fake)
	hurt_fake.smoker = hurt_smoker
	hurt_fake.char_ctrl = hurt_ctrl
	hurt_smoker.init()
	hurt_smoker.setup_board(hurt_board)
	spawned.append(hurt_smoker)
	hurt_board[1][0].set_hazardtype("scrapnest")
	hurt_ctrl.move_character("Right", hurt_board)
	hurt_ctrl.verify_tile(hurt_board)
	_check("smoker damage setup active", hurt_smoker.is_active(), true)
	hurt_ctrl.hurt_character(1, false, "none")
	_check("smoker damage leaves", hurt_smoker.is_active(), false)
	_check("smoker damage removes effect", hurt_player.has_effect("smoker"), false)
	_check("smoker damage bite hurts", hurt_player.get_hp(), 8)
	_check("smoker damage bite poisons", hurt_player.has_effect("poisoned"), true)
	_check("smoker damage unlocks input", hurt_fake.game_input_locked, false)

	# ----- Fueled makes smoker complain but stay attached, task continues -----
	var oil_scenario: Array = _make_movement_scenario(5, spawned)
	var oil_board: Array = oil_scenario[0]
	var oil_player: CharacterModel = oil_scenario[1]
	var oil_ctrl: CharacterController = oil_scenario[2]
	var oil_fake: FakeGameManager = oil_scenario[3]
	var oil_smoker := SmokerController.new(oil_fake)
	oil_fake.smoker = oil_smoker
	oil_fake.char_ctrl = oil_ctrl
	oil_smoker.init()
	oil_smoker.setup_board(oil_board)
	spawned.append(oil_smoker)
	oil_board[1][0].set_hazardtype("scrapnest")
	oil_ctrl.move_character("Right", oil_board)
	oil_ctrl.verify_tile(oil_board)
	_check("smoker oil setup active", oil_smoker.is_active(), true)
	oil_player.apply_fueled()
	oil_board[1][0].set_heavy_smoke(true)
	oil_smoker.advance(1.0)
	_check("smoker fueled stays attached", oil_smoker.is_active(), true)
	_check("smoker fueled keeps effect", oil_player.has_effect("smoker"), true)
	_check("smoker fueled no poison", oil_player.has_effect("poisoned"), false)
	_check("smoker fueled no damage", oil_player.get_hp(), 10)
	_check("smoker fueled task continues", oil_smoker.get_smoke_time(), 1.0)
	_check("smoker fueled patience recovers", oil_smoker.get_remaining_time(), 20.0)
	oil_smoker.advance(5.0)
	_check("smoker fueled can still succeed", oil_smoker.is_active(), false)
	_check("smoker fueled success no poison", oil_player.has_effect("poisoned"), false)
	_check("smoker fueled success no damage", oil_player.get_hp(), 10)

	# ----- Burned makes smoker flee without biting -----
	var burn_scenario: Array = _make_movement_scenario(5, spawned)
	var burn_board: Array = burn_scenario[0]
	var burn_player: CharacterModel = burn_scenario[1]
	var burn_ctrl: CharacterController = burn_scenario[2]
	var burn_fake: FakeGameManager = burn_scenario[3]
	var burn_smoker := SmokerController.new(burn_fake)
	burn_fake.smoker = burn_smoker
	burn_fake.char_ctrl = burn_ctrl
	burn_smoker.init()
	burn_smoker.setup_board(burn_board)
	spawned.append(burn_smoker)
	burn_board[1][0].set_hazardtype("scrapnest")
	burn_ctrl.move_character("Right", burn_board)
	burn_ctrl.verify_tile(burn_board)
	_check("smoker burn setup active", burn_smoker.is_active(), true)
	burn_player.apply_burned()
	burn_smoker.advance(1.0)
	_check("smoker burned flees", burn_smoker.is_active(), false)
	_check("smoker burned removes effect", burn_player.has_effect("smoker"), false)
	_check("smoker burned no poison", burn_player.has_effect("poisoned"), false)
	_check("smoker burned no damage", burn_player.get_hp(), 10)
	_check("smoker burned unlocks input", burn_fake.game_input_locked, false)

	# ----- Stealth leaves scrap nest closed -----
	var stealth_scenario: Array = _make_movement_scenario(5, spawned)
	var stealth_board: Array = stealth_scenario[0]
	var stealth_player: CharacterModel = stealth_scenario[1]
	var stealth_ctrl: CharacterController = stealth_scenario[2]
	var stealth_fake: FakeGameManager = stealth_scenario[3]
	var stealth_smoker := SmokerController.new(stealth_fake)
	stealth_fake.smoker = stealth_smoker
	stealth_smoker.init()
	stealth_smoker.setup_board(stealth_board)
	spawned.append(stealth_smoker)
	stealth_player.inventory.append("stealth")
	stealth_board[1][0].set_hazardtype("scrapnest")
	stealth_board[1][0].set_marked(true)
	stealth_ctrl.move_character("Right", stealth_board)
	stealth_ctrl.verify_tile(stealth_board)
	_check("smoker stealth leaves nest closed", stealth_board[1][0].get_hazardtype(), "scrapnest")
	_check("smoker stealth keeps marked", stealth_board[1][0].is_marked(), true)
	_check("smoker stealth no attachment", stealth_smoker.is_active(), false)
	_check("smoker stealth no effect", stealth_player.has_effect("smoker"), false)
	_check("smoker stealth no damage", stealth_player.get_hp(), 10)
	_check("smoker stealth no poison", stealth_player.has_effect("poisoned"), false)

	# ----- Suspend freezes clocks; shutdown clears effect -----
	var s_scenario: Array = _make_movement_scenario(5, spawned)
	var s_board: Array = s_scenario[0]
	var s_player: CharacterModel = s_scenario[1]
	var s_ctrl: CharacterController = s_scenario[2]
	var s_fake: FakeGameManager = s_scenario[3]
	var s_smoker := SmokerController.new(s_fake)
	s_fake.smoker = s_smoker
	s_smoker.init()
	s_smoker.setup_board(s_board)
	spawned.append(s_smoker)
	s_board[1][0].set_hazardtype("scrapnest")
	s_ctrl.move_character("Right", s_board)
	s_ctrl.verify_tile(s_board)
	s_board[1][0].set_heavy_smoke(false)
	s_smoker.advance(2.0)
	s_smoker.suspend()
	_check("smoker suspended", s_smoker.is_suspended(), true)
	_check("smoker suspended not active", s_smoker.is_active(), false)
	s_smoker.advance(10.0)
	_check("smoker suspended timer frozen", s_smoker.get_remaining_time(), 18.0)
	s_smoker.shutdown()
	_check("smoker shutdown clears active", s_smoker.is_active(), false)
	_check("smoker shutdown clears effect", s_player.has_effect("smoker"), false)

	# ----- Snapshot / reversion restores attachment, timer and progress -----
	var rev_scenario: Array = _make_scenario(spawned, 10)
	var rev_board: Array = rev_scenario[0]
	var rev_player: CharacterModel = rev_scenario[1]
	var rev_char: CharacterController = rev_scenario[2]
	var rev_fake: FakeGameManager = rev_scenario[3]
	rev_fake.board = rev_board
	rev_fake.player = rev_player
	rev_fake.char_ctrl = rev_char
	var rev_smoker := SmokerController.new(rev_fake)
	rev_fake.smoker = rev_smoker
	rev_smoker.init()
	rev_smoker.setup_board(rev_board)
	rev_board[2][1].set_hazardtype("scrapnest")
	rev_player.set_pos_x(2)
	rev_player.set_pos_y(1)
	rev_smoker.activate()
	rev_board[2][1].set_heavy_smoke(true)
	rev_smoker.advance(3.0)
	var rev_time: float = rev_smoker.get_remaining_time()
	var rev_smoke: float = rev_smoker.get_smoke_time()
	var reversion := ReversionManager.new(rev_fake)
	reversion.save_state()
	_check("smoker reversion saves snapshot", reversion.saved_state.has("smoker"), true)
	_check("smoker reversion time snapshot", float(reversion.saved_state.get("smoker", {}).get("time_left", 0.0)), rev_time)
	rev_smoker.cancel()
	_check("smoker reversion cancelled", rev_smoker.is_active(), false)
	_check("smoker reversion restores", reversion.restore_state(), true)
	_check("smoker reversion active restored", rev_smoker.is_active(), true)
	_check("smoker reversion time restored", rev_smoker.get_remaining_time(), rev_time)
	_check("smoker reversion smoke restored", rev_smoker.get_smoke_time(), rev_smoke)
	_check("smoker reversion effect restored", rev_player.has_effect("smoker"), true)
	_check("smoker reversion effect time restored", rev_player.get_effect_time("smoker"), rev_time)
	rev_smoker.free()
	rev_char.free()

	# Reverting to a snapshot without attachment clears smoker effect.
	var clean_scenario: Array = _make_scenario(spawned, 10)
	var clean_board: Array = clean_scenario[0]
	var clean_player: CharacterModel = clean_scenario[1]
	var clean_char: CharacterController = clean_scenario[2]
	var clean_fake: FakeGameManager = clean_scenario[3]
	clean_fake.board = clean_board
	clean_fake.player = clean_player
	clean_fake.char_ctrl = clean_char
	var clean_smoker := SmokerController.new(clean_fake)
	clean_fake.smoker = clean_smoker
	clean_smoker.init()
	clean_smoker.setup_board(clean_board)
	var clean_reversion := ReversionManager.new(clean_fake)
	clean_reversion.save_state()
	clean_smoker.activate()
	_check("smoker clean snapshot activates", clean_smoker.is_active(), true)
	_check("smoker clean snapshot reverts", clean_reversion.restore_state(), true)
	_check("smoker clean snapshot leaves inactive", clean_smoker.is_active(), false)
	_check("smoker clean snapshot removes effect", clean_player.has_effect("smoker"), false)
	clean_smoker.free()
	clean_char.free()

	# ----- Renderer and HUD integration -----
	var renderer = load("res://scripts/views/TileRenderer.gd").new()
	renderer.init_renderer("scrapland")
	var renderer_board := _new_board(5)
	renderer.set_board(renderer_board)
	for tex_name in ["scrapnest", "scrapnest_marked", "scrapnest_jumpmarked", "scrapnest_open"]:
		var tex = renderer.get_texture(tex_name)
		_check("smoker renderer texture %s" % tex_name, tex != null and tex.resource_path.ends_with("/tiles/scrapland/%s.png" % tex_name), true)
	var marked_scrap := TileModel.new()
	marked_scrap.set_hazardtype("scrapnest")
	marked_scrap.set_marked(true)
	_check("smoker renderer marked scrapnest sprite", renderer.get_hazard_sprite_name(marked_scrap), "scrapnest_marked")
	marked_scrap.set_jumpflagged(true)
	_check("smoker renderer marked jump scrapnest sprite", renderer.get_hazard_sprite_name(marked_scrap), "scrapnest_jumpmarked")
	renderer.free()

	var hud = load("res://scenes/game/HUD.tscn").instantiate()
	add_child(hud)
	var hud_player := _new_character(10)
	hud_player.apply_smoker(20.0)
	hud_player.set_effect_time("smoker", 10.0)
	hud._update_effects(hud_player)
	var smoker_icon = hud._effect_icons.get("smoker")
	_check("smoker hud icon exists", smoker_icon != null, true)
	if smoker_icon != null:
		_check("smoker hud icon texture", smoker_icon._texture != null and smoker_icon._texture.resource_path.ends_with("/smoker.png"), true)
		_check("smoker hud icon has timer", smoker_icon._has_timer, true)
		_check("smoker hud icon wedge half", smoker_icon._remaining, 0.5)
	var old_hud_config: Dictionary = GameManager.config.duplicate(true)
	GameManager.config = {"zone": "scrapland"}
	var hud_board := _new_board(5)
	var hud_player2 := _new_character(10)
	hud_player2.set_pos_x(1)
	hud_player2.set_pos_y(1)
	var hud_tile: TileModel = hud_board[1][1]
	hud_tile.set_hazardtype("scrapnest")
	hud_tile.set_marked(true)
	hud._update_current_tile(hud_board, hud_player2)
	_check("smoker hud current marked scrapnest", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/scrapland/scrapnest_marked.png"), true)
	hud_tile.set_jumpflagged(true)
	hud._update_current_tile(hud_board, hud_player2)
	_check("smoker hud current marked jump scrapnest", hud.tile_icon.texture != null and hud.tile_icon.texture.resource_path.ends_with("/tiles/scrapland/scrapnest_jumpmarked.png"), true)
	GameManager.config = old_hud_config
	hud.free()

	AudioManager.stop_all_sfx()
	await get_tree().create_timer(0.25).timeout
	for node in spawned:
		if is_instance_valid(node):
			node.free()


func _test_heavy_pipe() -> void:
	var spawned: Array = []
	# ----- Assets and definition -----
	for path in [
		"res://assets/sprites/tiles/scrapland/heavy_pipe.png",
		"res://assets/sprites/tiles/scrapland/heavy_smoke.png",
		"res://assets/hud/game/stats/effects/oxygen.png",
		"res://assets/hud/game/stats/effects/blinded.png",
		"res://assets/audio/sfx/oxygen.mp3",
		"res://shaders/heavy_smoke_effect.gdshader",
	]:
		_check("heavy pipe asset exists %s" % path, ResourceLoader.exists(path), true)

	var def: Dictionary = BoardController.get_hazard_definition("heavy_pipe")
	_check("heavy pipe family", str(def.get("family", "")), "pipe")
	_check("heavy pipe zone", str(def.get("zone", "")), "scrapland")
	_check("heavy pipe weight", float(def.get("weight", 0.0)), 0.15)
	_check("heavy pipe min level", int(def.get("min_level", 0)), 5)

	# ----- TileModel heavy smoke + flammable property -----
	var t := TileModel.new()
	t.set_heavy_smoke(true)
	_check("heavy smoke is smoke", t.is_smoke(), true)
	_check("heavy smoke sprite", t.get_smoke_sprite_name(), "heavy_smoke")
	_check("heavy smoke non-flammable", t.is_flammable(), false)
	_check("heavy smoke stores flammable off", t.flammable, false)
	t.set_heavy_smoke(false)
	_check("heavy smoke off restores flammable", t.is_flammable(), true)
	_check("heavy smoke off no smoke", t.is_smoke(), false)

	var mixed := TileModel.new()
	mixed.set_smoke(true)
	mixed.set_heavy_smoke(true)
	mixed.set_geyser_smoke_state("boiling")
	_check("mixed sprite geyser precedence", mixed.get_smoke_sprite_name(), "geyser_smoke")
	mixed.set_geyser_smoke_state("")
	_check("mixed sprite heavy precedence", mixed.get_smoke_sprite_name(), "heavy_smoke")
	mixed.clear_smoke_for_mommy()
	_check("mommy clears heavy smoke", mixed.is_smoke(), false)
	_check("mommy clear restores flammable", mixed.is_flammable(), true)
	mixed.restore_cleared_smoke()
	_check("mommy restores heavy smoke", mixed.is_heavy_smoke(), true)
	_check("mommy restores normal smoke", mixed.smoke, true)
	_check("mommy restores non-flammable", mixed.is_flammable(), false)

	# ----- 3x3 radius, height check, marked normal smoke -----
	var pb := _new_board(7)
	pb[2][2].set_hazardtype("heavy_pipe")
	pb[2][1].set_tileheight(1)
	BaseBoardController.apply_pipe_radius(pb)
	_check("heavy pipe own tile heavy smoke", pb[2][2].is_heavy_smoke(), true)
	_check("heavy pipe radius 3x3", pb[1][2].is_heavy_smoke(), true)
	_check("heavy pipe radius diagonal", pb[1][1].is_heavy_smoke(), true)
	_check("heavy pipe radius outside empty", pb[4][2].is_smoke(), false)
	_check("heavy pipe radius respects height", pb[2][1].is_heavy_smoke(), false)
	_check("heavy pipe radius non-flammable", pb[1][2].is_flammable(), false)

	pb[2][2].set_marked(true)
	BaseBoardController.apply_pipe_radius(pb)
	_check("marked heavy pipe drops heavy smoke", pb[2][2].is_heavy_smoke(), false)
	_check("marked heavy pipe emits normal smoke", pb[2][2].smoke, true)
	_check("marked heavy pipe sprite normal", pb[2][2].get_smoke_sprite_name(), "smoke")
	_check("marked heavy pipe tile flammable", pb[2][2].is_flammable(), true)
	_check("marked heavy pipe radius normal", pb[1][2].smoke, true)
	_check("marked heavy pipe radius no heavy", pb[1][2].is_heavy_smoke(), false)
	_check("marked heavy pipe radius respects height", pb[2][1].is_smoke(), false)

	var pipe_board := _new_board(5)
	pipe_board[2][2].set_hazardtype("pipe")
	BaseBoardController.apply_pipe_radius(pipe_board)
	_check("normal pipe still smoke", pipe_board[2][2].smoke, true)
	_check("normal pipe no heavy smoke", pipe_board[2][2].is_heavy_smoke(), false)

	# Mommy-cleared cell remembers the new kind without showing it.
	var clear_board := _new_board(5)
	clear_board[2][2].set_hazardtype("heavy_pipe")
	BaseBoardController.apply_pipe_radius(clear_board)
	clear_board[3][2].clear_smoke_for_mommy()
	BaseBoardController.apply_pipe_radius(clear_board)
	_check("cleared heavy smoke stays hidden", clear_board[3][2].is_heavy_smoke(), false)
	_check("cleared cell remembers heavy kind", clear_board[3][2].cleared_heavy_smoke, true)
	clear_board[3][2].restore_cleared_smoke()
	_check("cleared cell restores remembered heavy kind", clear_board[3][2].is_heavy_smoke(), true)

	# Generated unmarked heavy pipes emit heavy_smoke.
	var gen_player := _new_character(10)
	var gen_ctrl := BoardController.new(gen_player)
	gen_ctrl.set_zone("scrapland")
	gen_ctrl.set_seed(4242)
	gen_ctrl.hazard_types = [BoardController.get_hazard_definition("heavy_pipe")]
	var gen_board := _new_board(8)
	gen_ctrl.generate_hazards(gen_board, 1, 5, 8)
	var found_heavy_pipe := false
	for gx in range(8):
		for gy in range(8):
			if gen_board[gx][gy].get_hazardtype() == "heavy_pipe":
				found_heavy_pipe = true
				_check("generated heavy pipe unmarked", gen_board[gx][gy].is_marked(), false)
				_check("generated heavy pipe emits heavy smoke", gen_board[gx][gy].is_heavy_smoke(), true)
	_check("heavy pipe generated in scrapland", found_heavy_pipe, true)

	# Flaging a heavy pipe keeps it marked and turns its radius to smoke.
	var regen_board := _new_board(8)
	regen_board[4][4].set_hazardtype("heavy_pipe")
	regen_board[4][4].set_flagged(true)
	var regen_ctrl := BoardController.new(gen_player)
	regen_ctrl.set_zone("scrapland")
	regen_ctrl.regenerate_hazards(regen_board, 0, 5, 8)
	_check("marked heavy pipe survives regen", regen_board[4][4].get_hazardtype(), "heavy_pipe")
	_check("regenerated marked heavy pipe", regen_board[4][4].is_marked(), true)
	_check("regenerated marked heavy pipe normal smoke", regen_board[4][4].get_smoke_sprite_name(), "smoke")
	_check("regenerated marked radius normal", regen_board[3][4].smoke, true)
	_check("regenerated marked radius no heavy", regen_board[3][4].is_heavy_smoke(), false)

	# ----- Movement blocking -----
	var move_scenario: Array = _make_movement_scenario(5, spawned)
	var mb: Array = move_scenario[0]
	var mplayer: CharacterModel = move_scenario[1]
	var mctrl: CharacterController = move_scenario[2]
	mb[1][0].set_hazardtype("heavy_pipe")
	mctrl.move_character("Right", mb)
	_check("heavy pipe blocks movement", mplayer.get_pos_x(), 0)
	mplayer.set_ability_id(4)
	mctrl.move_character("Right", mb)
	_check("heavy pipe allows scout", mplayer.get_pos_x(), 1)

	# ----- HeavySmokeController: drain, blinded, overlay, audio, death -----
	var old_sfx_enabled: bool = AudioManager.sfx_enabled
	var old_sfx_volume: float = AudioManager.sfx_volume
	AudioManager.sfx_enabled = true
	AudioManager.sfx_volume = 1.0

	var board := _new_board(6)
	board[2][2].set_hazardtype("heavy_pipe")
	BaseBoardController.apply_pipe_radius(board)
	var player := _new_character(10)
	player.set_pos_x(2)
	player.set_pos_y(2)
	var fake := FakeGameManager.new()
	fake.board = board
	fake.player = player
	var char_ctrl := CharacterController.new(player, null, fake)
	add_child(char_ctrl)
	spawned.append(char_ctrl)
	fake.char_ctrl = char_ctrl
	var controller := HeavySmokeController.new(fake)
	add_child(controller)
	spawned.append(controller)
	fake.heavy_smoke = controller
	var rect := ColorRect.new()
	controller.set_overlay_rect(rect)
	controller.setup_board(board)
	_check("heavy smoke setup full oxygen", controller.get_oxygen(), 10.0)
	_check("heavy smoke setup not inside", controller.is_inside_smoke(), false)
	_check("heavy smoke setup overlay hidden", rect.visible, false)

	controller.advance(1.0)
	_check("heavy smoke drains oxygen", controller.get_oxygen(), 9.0)
	_check("heavy smoke inside flag", controller.is_inside_smoke(), true)
	_check("heavy smoke applies blinded", player.has_effect("blinded"), true)
	_check("heavy smoke oxygen effect", player.has_effect("oxygen"), true)
	_check("heavy smoke oxygen clock", player.get_effect_time("oxygen"), 9.0)
	_check("heavy smoke oxygen duration", float(player.get_effect("oxygen").get("duration", 0.0)), 10.0)
	_check("heavy smoke overlay amount", controller.get_smoke_amount(), 1.0)
	_check("heavy smoke overlay visible", rect.visible, true)
	var mat := controller.get_overlay_material()
	_check("heavy smoke overlay shader", mat != null and mat.shader != null, true)
	_check("heavy smoke shader amount", float(mat.get_shader_parameter("smoke_amount")), 1.0)
	_check("heavy smoke oxygen loop active", AudioManager.is_oxygen_loop_active(), true)

	# Controller-driven oxygen clock is not expired by tick_effects.
	player.tick_effects(30.0)
	_check("oxygen effect survives tick_effects", player.has_effect("oxygen"), true)
	_check("blinded survives tick_effects", player.has_effect("blinded"), true)

	# Leaving the smoke stops the sound, removes blinded and refills at half rate.
	player.set_pos_x(0)
	player.set_pos_y(0)
	controller.advance(1.0)
	_check("heavy smoke refill 1s", controller.get_oxygen(), 9.5)
	_check("heavy smoke leave clears blinded", player.has_effect("blinded"), false)
	_check("heavy smoke leave keeps oxygen clock", player.has_effect("oxygen"), true)
	_check("heavy smoke leave stops loop", AudioManager.is_oxygen_loop_active(), false)
	_check("heavy smoke leave inside false", controller.is_inside_smoke(), false)
	_check("heavy smoke dissolve overlay", controller.get_smoke_amount(), 0.0)
	_check("heavy smoke dissolve hides overlay", rect.visible, false)
	controller.advance(1.0)
	_check("heavy smoke refill to full", controller.get_oxygen(), 10.0)
	_check("heavy smoke oxygen clock removed at full", player.has_effect("oxygen"), false)

	# Re-entering drains from current oxygen and kills at 0.
	player.set_pos_x(2)
	player.set_pos_y(2)
	controller.advance(4.0)
	_check("heavy smoke second drain", controller.get_oxygen(), 6.0)
	controller.advance(5.9)
	_check("heavy smoke nearly empty alive", player.is_alive(), true)
	_check("heavy smoke almost zero oxygen", absf(controller.get_oxygen()) < 0.2, true)
	controller.advance(0.2)
	_check("heavy smoke oxygen death", player.is_alive(), false)
	_check("heavy smoke death game over", fake.game_over_calls, 1)
	_check("heavy smoke death stops loop", AudioManager.is_oxygen_loop_active(), false)

	# Snapshot / restore keeps drain progress and overlay.
	var snap_board := _new_board(6)
	snap_board[2][2].set_hazardtype("heavy_pipe")
	BaseBoardController.apply_pipe_radius(snap_board)
	var snap_player := _new_character(10)
	snap_player.set_pos_x(2)
	snap_player.set_pos_y(2)
	var snap_fake := FakeGameManager.new()
	snap_fake.board = snap_board
	snap_fake.player = snap_player
	var snap_ctrl := CharacterController.new(snap_player, null, snap_fake)
	add_child(snap_ctrl)
	spawned.append(snap_ctrl)
	snap_fake.char_ctrl = snap_ctrl
	var snap_controller := HeavySmokeController.new(snap_fake)
	add_child(snap_controller)
	spawned.append(snap_controller)
	snap_fake.heavy_smoke = snap_controller
	snap_controller.setup_board(snap_board)
	snap_controller.advance(5.5)
	var snap: Dictionary = snap_controller.get_snapshot()
	_check("heavy smoke snapshot oxygen", float(snap.get("oxygen", 0.0)), 4.5)
	snap_controller.shutdown()
	_check("heavy smoke shutdown clears effects", snap_player.has_effect("oxygen"), false)
	_check("heavy smoke shutdown clears blinded", snap_player.has_effect("blinded"), false)
	snap_controller.restore_snapshot(snap, snap_board)
	_check("heavy smoke restore oxygen", snap_controller.get_oxygen(), 4.5)
	_check("heavy smoke restore blinded", snap_player.has_effect("blinded"), true)
	_check("heavy smoke restore clock", snap_player.get_effect_time("oxygen"), 4.5)
	# A lethal 0s snapshot (Reversion auto-activation) gives a full breath.
	var lethal_snap: Dictionary = snap.duplicate()
	lethal_snap["oxygen"] = 0.0
	snap_controller.restore_snapshot(lethal_snap, snap_board)
	_check("heavy smoke restore lethal snapshot full breath", snap_controller.get_oxygen(), 10.0)
	snap_controller.shutdown()

	# Autoload exposes the controller as a Node child.
	_check("heavy smoke autoload controller exists", GameManager.get_heavy_smoke_controller() != null, true)

	AudioManager.stop_all_sfx()
	AudioManager.sfx_enabled = old_sfx_enabled
	AudioManager.sfx_volume = old_sfx_volume
	rect.free()

	for node in spawned:
		if is_instance_valid(node):
			node.free()


func _test_chimney() -> void:
	var spawned: Array = []
	# ----- Assets and definition -----
	for path in [
		"res://assets/sprites/tiles/scrapland/chimney.png",
		"res://assets/sprites/tiles/scrapland/heat.png",
		"res://assets/audio/sfx/chimney.mp3",
	]:
		_check("chimney asset exists %s" % path, ResourceLoader.exists(path), true)

	var def: Dictionary = BoardController.get_obstacle_definition("chimney")
	_check("chimney family", str(def.get("family", "")), "fireplace")
	_check("chimney zone", str(def.get("zone", "")), "scrapland")
	_check("chimney weight", float(def.get("weight", 0.0)), 0.35)
	_check("chimney min level", int(def.get("min_level", 0)), 5)

	# ----- TileModel chimney phase -----
	var state_tile := TileModel.new()
	_check("chimney default off", state_tile.get_chimney_state(), "off")
	_check("chimney default not on", state_tile.is_chimney_on(), false)
	state_tile.set_chimney_state("on")
	_check("chimney state on", state_tile.get_chimney_state(), "on")
	_check("chimney state on helper", state_tile.is_chimney_on(), true)
	state_tile.set_chimney_state("bogus")
	_check("chimney invalid state falls back off", state_tile.get_chimney_state(), "off")

	# ----- Chimney always visible (unhideable) even when off -----
	var vis_tile := TileModel.new()
	_check("chimney default obstacle not chimney", vis_tile.is_chimney(), false)
	vis_tile.set_obstacletype("chimney")
	_check("chimney tile is chimney", vis_tile.is_chimney(), true)
	_check("chimney off is unhideable", vis_tile.is_unhideable(), true)
	_check("chimney off starts visible", vis_tile.is_hide(), false)
	vis_tile.set_unhideable(false)
	_check("chimney refuses unhideable clear", vis_tile.is_unhideable(), true)
	vis_tile.set_heat(true)
	vis_tile.set_heat(false)
	_check("chimney stays unhideable after heat cools", vis_tile.is_unhideable(), true)
	_check("chimney stays visible after heat cools", vis_tile.is_hide(), false)
	vis_tile.set_hide(true)
	var vis_board := _new_board(7)
	vis_board[6][6].set_obstacletype("chimney")
	var vis_player := _new_character(10)
	vis_player.set_pos_x(0)
	vis_player.set_pos_y(0)
	var vis_ctrl := BoardController.new(null)
	vis_ctrl.update_vision(vis_board, vis_player)
	_check("chimney visible outside vision", vis_board[6][6].is_hide(), false)
	_check("normal tile hidden outside vision", vis_board[5][5].is_hide(), true)
	vis_tile.set_obstacletype("none")
	_check("removed chimney clears unhideable", vis_tile.is_unhideable(), false)

	# ----- 3x3 heat radius ignores heights, visibility -----
	var heat_board := _new_board(7)
	heat_board[3][3].set_obstacletype("chimney")
	heat_board[3][3].set_chimney_state("on")
	heat_board[3][3].set_tileheight(2)
	heat_board[3][2].set_tileheight(3)
	heat_board[2][3].set_tileheight(1)
	var changed: Array = BaseBoardController.apply_chimney_heat(heat_board)
	_check("chimney on heats all 9 cells ignoring height", changed.size(), 9)
	_check("chimney center heat on", heat_board[3][3].is_heat(), true)
	_check("chimney cardinal heat on", heat_board[4][3].is_heat(), true)
	_check("chimney diagonal heat on", heat_board[2][2].is_heat(), true)
	_check("chimney lower tile heat on", heat_board[2][3].is_heat(), true)
	_check("chimney higher tile heat on", heat_board[3][2].is_heat(), true)
	_check("chimney outside radius off", heat_board[5][5].is_heat(), false)
	_check("chimney heat unhideable", heat_board[4][4].is_unhideable(), true)
	_check("chimney heat visible", heat_board[4][4].is_hide(), false)
	_check("chimney high tile heat visible", heat_board[3][2].is_hide(), false)
	_check("chimney high tile heat unhideable", heat_board[3][2].is_unhideable(), true)
	heat_board[3][3].set_chimney_state("off")
	changed = BaseBoardController.apply_chimney_heat(heat_board)
	_check("chimney off cools all 9 cells", changed.size(), 9)
	_check("chimney off center cool", heat_board[3][3].is_heat(), false)
	_check("chimney off diagonal cool", heat_board[2][2].is_heat(), false)
	_check("chimney off high tile cools", heat_board[3][2].is_heat(), false)
	_check("chimney off hides again", heat_board[4][4].is_hide(), true)
	_check("chimney off unhideable cleared", heat_board[4][4].is_unhideable(), false)
	_check("chimney off high tile hides again", heat_board[3][2].is_hide(), true)
	_check("chimney off center stays unhideable", heat_board[3][3].is_unhideable(), true)
	_check("chimney off center stays visible", heat_board[3][3].is_hide(), false)
	# Setup alias mirrors radius naming.
	heat_board[3][3].set_chimney_state("on")
	BaseBoardController.apply_chimney_radius(heat_board)
	_check("chimney radius alias heats", heat_board[3][3].is_heat(), true)
	heat_board[3][3].set_chimney_state("off")
	BaseBoardController.apply_chimney_radius(heat_board)

	# Heavy hotsmoke created by chimney heat returns to heavy_smoke when
	# the chimney turns off (the hot state is not permanent).
	var cool_smoke_board := _new_board(7)
	cool_smoke_board[3][3].set_obstacletype("chimney")
	cool_smoke_board[3][3].set_chimney_state("on")
	cool_smoke_board[3][4].set_heavy_smoke(true)
	BaseBoardController.apply_chimney_heat(cool_smoke_board)
	_check("chimney heat converts heavy smoke", cool_smoke_board[3][4].is_heavy_hotsmoke(), true)
	cool_smoke_board[3][3].set_chimney_state("off")
	var cool_smoke_changed: Array = BaseBoardController.apply_chimney_heat(cool_smoke_board)
	_check("chimney off cools hotsmoke", cool_smoke_board[3][4].is_heavy_hotsmoke(), false)
	_check("chimney off keeps heavy smoke", cool_smoke_board[3][4].is_heavy_smoke(), true)
	_check("chimney off hotsmoke sprite", cool_smoke_board[3][4].get_smoke_sprite_name(), "heavy_smoke")
	_check("chimney off reports cooled hotsmoke cell", cool_smoke_changed.has(Vector2i(3, 4)), true)

	# ----- Heat synergies (fragile ice and stalagmite) -----
	var syn_board := _new_board(7)
	syn_board[3][3].set_obstacletype("chimney")
	syn_board[3][3].set_chimney_state("on")
	syn_board[3][4].set_obstacletype("fragile_ice")
	syn_board[2][4].set_obstacletype("fragile_ice")
	syn_board[2][4].set_tileheight(4)
	syn_board[4][3].set_hazardtype("stalagmite")
	BaseBoardController.apply_chimney_heat(syn_board)
	_check("chimney heat weakens fragile ice", syn_board[3][4].get_obstacletype(), "fragile_ice_broken")
	_check("chimney heat ignores height for fragile ice", syn_board[2][4].get_obstacletype(), "fragile_ice_broken")
	_check("chimney heat melts stalagmite", syn_board[4][3].get_hazardtype(), "none")
	_check("chimney heat stalagmite becomes puddle", syn_board[4][3].get_obstacletype(), "puddle")

	# ----- Overlap with lit fireplaces and off chimney -----
	var overlap_board := _new_board(7)
	overlap_board[3][3].set_obstacletype("chimney")
	overlap_board[3][3].set_chimney_state("on")
	overlap_board[2][3].set_obstacletype("fireplace")
	BoardController.apply_fireplace_heat(overlap_board, 2, 3)
	BaseBoardController.apply_chimney_heat(overlap_board)
	_check("chimney heats own radius", overlap_board[4][4].is_heat(), true)
	overlap_board[3][3].set_chimney_state("off")
	BaseBoardController.apply_chimney_heat(overlap_board)
	_check("chimney off clears own-only heat", overlap_board[4][4].is_heat(), false)
	_check("chimney off keeps fireplace shared heat", overlap_board[3][3].is_heat(), true)
	_check("chimney off keeps fireplace cross heat", overlap_board[2][4].is_heat(), true)

	var ext_board := _new_board(7)
	ext_board[3][3].set_obstacletype("chimney")
	ext_board[3][3].set_chimney_state("on")
	ext_board[2][3].set_obstacletype("fireplace")
	BoardController.apply_fireplace_heat(ext_board, 2, 3)
	BaseBoardController.apply_chimney_heat(ext_board)
	BaseBoardController.extinguish_fireplace(ext_board, 2, 3)
	_check("extinguished fireplace shared tile stays heated by chimney", ext_board[2][3].is_heat(), true)
	_check("extinguished fireplace chimney-only tile stays heated", ext_board[4][4].is_heat(), true)
	_check("extinguished fireplace far cross tile cools", ext_board[1][3].is_heat(), false)
	_check("extinguished fireplace obstacle off", ext_board[2][3].get_obstacletype(), "fireplace_off")

	var fire_smoke_board := _new_board(7)
	fire_smoke_board[2][3].set_obstacletype("fireplace")
	fire_smoke_board[2][4].set_heavy_smoke(true)
	BoardController.apply_fireplace_heat(fire_smoke_board, 2, 3)
	_check("fireplace heat converts heavy smoke", fire_smoke_board[2][4].is_heavy_hotsmoke(), true)
	var fire_smoke_changed: Array = BaseBoardController.extinguish_fireplace(fire_smoke_board, 2, 3)
	_check("fireplace off cools hotsmoke", fire_smoke_board[2][4].is_heavy_hotsmoke(), false)
	_check("fireplace off keeps heavy smoke", fire_smoke_board[2][4].is_heavy_smoke(), true)
	_check("fireplace off sprites heavy smoke", fire_smoke_board[2][4].get_smoke_sprite_name(), "heavy_smoke")
	_check("fireplace off reports cooled hotsmoke", fire_smoke_changed.has(Vector2i(2, 4)), true)

	# ----- Hazard reset clears active chimneys and stale heat -----
	var regen_board := _new_board(7)
	regen_board[3][3].set_obstacletype("chimney")
	regen_board[3][3].set_chimney_state("on")
	BaseBoardController.apply_chimney_heat(regen_board)
	regen_board[3][4].set_obstacletype("fragile_ice")
	var regen_ctrl = BoardController.new(null)
	regen_ctrl.reset_hazard_count(regen_board)
	_check("chimney hazard reset state off", regen_board[3][3].get_chimney_state(), "off")
	_check("chimney hazard reset clears center heat", regen_board[3][3].is_heat(), false)
	_check("chimney hazard reset clears diagonal heat", regen_board[2][2].is_heat(), false)
	_check("chimney hazard reset leaves fragile ice intact", regen_board[3][4].get_obstacletype(), "fragile_ice")

	# ----- Movement blocked for everyone, including Scout -----
	var move_scenario: Array = _make_movement_scenario(5, spawned)
	var mb: Array = move_scenario[0]
	var mplayer: CharacterModel = move_scenario[1]
	var mctrl: CharacterController = move_scenario[2]
	mb[1][0].set_obstacletype("chimney")
	mb[1][0].set_chimney_state("on")
	mctrl.move_character("Right", mb)
	_check("chimney blocks normal movement", mplayer.get_pos_x(), 0)
	_check("chimney block keeps hp", mplayer.get_hp(), 10)
	mplayer.set_ability_id(4)
	mctrl.move_character("Right", mb)
	_check("chimney blocks scout", mplayer.get_pos_x(), 0)
	mb[1][0].set_chimney_state("off")
	mctrl.move_character("Right", mb)
	_check("chimney off still blocks scout", mplayer.get_pos_x(), 0)

	# ----- Cycle: off 5s -> on 5s -> off, heat, synergy, audio -----
	var old_sfx_enabled: bool = AudioManager.sfx_enabled
	var old_sfx_volume: float = AudioManager.sfx_volume
	AudioManager.sfx_enabled = true
	AudioManager.sfx_volume = 0.5
	var game_script = load("res://scripts/interface/game/Game.gd")

	var cycle_board := _new_board(7)
	cycle_board[3][3].set_obstacletype("chimney")
	cycle_board[3][4].set_obstacletype("fragile_ice")
	var cycle_player := _new_character(10)
	cycle_player.set_pos_x(2)
	cycle_player.set_pos_y(3)
	var fake := FakeGameManager.new()
	fake.board = cycle_board
	fake.player = cycle_player
	var controller := ChimneyController.new(fake)
	add_child(controller)
	spawned.append(controller)
	fake.chimney_controller = controller
	_check("chimney setup count", controller.setup_board(cycle_board), 1)
	_check("chimney setup state off", controller.get_state_at(3, 3), "off")
	_check("chimney setup duration off", controller.get_phase_time_left_at(3, 3), 15.0)
	_check("chimney setup tile off", cycle_board[3][3].get_chimney_state(), "off")
	_check("chimney setup no heat", cycle_board[3][3].is_heat(), false)
	_check("chimney setup fragile ice intact", cycle_board[3][4].get_obstacletype(), "fragile_ice")
	_check("chimney setup audio inactive", AudioManager.is_chimney_loop_active(), false)
	_check("chimney setup no nearby heat", game_script.has_nearby_heat(cycle_board, cycle_player), false)

	controller.advance(14.9)
	_check("chimney stays off before 15s", controller.get_state_at(3, 3), "off")
	_check("chimney off no heat before 15s", cycle_board[3][3].is_heat(), false)
	controller.advance(0.1)
	_check("chimney enters on at 15s", controller.get_state_at(3, 3), "on")
	_check("chimney on duration", controller.get_phase_time_left_at(3, 3), 5.0)
	_check("chimney on tile state", cycle_board[3][3].get_chimney_state(), "on")
	_check("chimney on center heat", cycle_board[3][3].is_heat(), true)
	_check("chimney on diagonal heat", cycle_board[2][2].is_heat(), true)
	_check("chimney on outside radius off", cycle_board[5][5].is_heat(), false)
	_check("chimney on weakens fragile ice", cycle_board[3][4].get_obstacletype(), "fragile_ice_broken")
	_check("chimney on detects nearby heat", game_script.has_nearby_heat(cycle_board, cycle_player), true)
	_check("chimney on audio active", AudioManager.is_chimney_loop_active(), true)
	_check("chimney on audio playing", AudioManager.is_chimney_loop_playing(), true)
	if AudioManager.chimney_audio != null:
		var chimney_stream = AudioManager.chimney_audio.stream
		_check("chimney audio stream loaded", chimney_stream != null, true)
		if chimney_stream != null:
			_check("chimney audio stream loops", bool(chimney_stream.get("loop")), true)
	_check("chimney dirty batch excludes whole board", fake.dirty_batches.size() > 0 and fake.dirty_batches[fake.dirty_batches.size() - 1].size() < 49, true)

	controller.advance(5.0)
	_check("chimney cycles back off", controller.get_state_at(3, 3), "off")
	_check("chimney off duration after cycle", controller.get_phase_time_left_at(3, 3), 15.0)
	_check("chimney off tile state", cycle_board[3][3].get_chimney_state(), "off")
	_check("chimney off clears center heat", cycle_board[3][3].is_heat(), false)
	_check("chimney off clears diagonal heat", cycle_board[2][2].is_heat(), false)
	_check("chimney off clears nearby heat", game_script.has_nearby_heat(cycle_board, cycle_player), false)
	_check("chimney off audio inactive", AudioManager.is_chimney_loop_active(), false)
	_check("chimney off audio not playing", AudioManager.is_chimney_loop_playing(), false)

	controller.advance(15.0)
	_check("chimney big delta ends on", controller.get_state_at(3, 3), "on")
	var frozen_time: float = controller.get_phase_time_left_at(3, 3)
	controller.suspend()
	_check("chimney suspend inactive", controller.is_active(), false)
	_check("chimney suspend stops audio", AudioManager.is_chimney_loop_active(), false)
	controller.advance(20.0)
	_check("chimney suspend freezes phase", controller.get_state_at(3, 3), "on")
	_check("chimney suspend freezes timer", controller.get_phase_time_left_at(3, 3), frozen_time)
	controller.shutdown()
	_check("chimney shutdown inactive", controller.is_active(), false)
	_check("chimney shutdown clears registry", controller.get_chimney_count(), 0)
	_check("chimney shutdown stops loop", AudioManager.is_chimney_loop_playing(), false)
	controller.free()
	spawned.erase(controller)

	# Input lock pauses the real process tick.
	var paused_controller = ChimneyController.new(fake)
	paused_controller.setup_board(cycle_board)
	fake.game_input_locked = true
	paused_controller._process(6.0)
	_check("chimney paused while input locked", paused_controller.get_state_at(3, 3), "off")
	fake.game_input_locked = false
	paused_controller._process(15.0)
	_check("chimney ticks once unlocked", paused_controller.get_state_at(3, 3), "on")
	paused_controller.shutdown()
	paused_controller.free()

	# ----- Snapshot tile copy preserves chimney state -----
	var rest_board := _new_board(6)
	rest_board[2][2].set_obstacletype("chimney")
	rest_board[2][2].set_chimney_state("on")
	var rest_fake := FakeGameManager.new()
	rest_fake.board = rest_board
	rest_fake.player = _new_character(10)
	var rest_ctrl := ChimneyController.new(rest_fake)
	add_child(rest_ctrl)
	spawned.append(rest_ctrl)
	rest_fake.chimney_controller = rest_ctrl
	_check("chimney restore count", rest_ctrl.restore_board(rest_board), 1)
	_check("chimney restore state on", rest_ctrl.get_state_at(2, 2), "on")
	_check("chimney restore duration on", rest_ctrl.get_phase_time_left_at(2, 2), 5.0)
	_check("chimney restore center heat", rest_board[2][2].is_heat(), true)
	_check("chimney restore audio active", AudioManager.is_chimney_loop_active(), true)
	var rest_mgr := ReversionManager.new(rest_fake)
	var copied_tile: TileModel = rest_mgr._copy_tile(rest_board[2][2])
	_check("chimney reversion copy state", copied_tile.get_chimney_state(), "on")
	_check("chimney reversion copy heat", copied_tile.is_heat(), true)
	rest_ctrl.shutdown()

	# ----- Single shared audio loop with 100 chimneys -----
	var audio_board := _new_board(12)
	var placed: int = 0
	for x in range(12):
		for y in range(12):
			if placed < 100:
				audio_board[x][y].set_obstacletype("chimney")
				placed += 1
	var audio_player := _new_character(10)
	var audio_fake := FakeGameManager.new()
	audio_fake.board = audio_board
	audio_fake.player = audio_player
	var audio_ctrl := ChimneyController.new(audio_fake)
	add_child(audio_ctrl)
	spawned.append(audio_ctrl)
	audio_fake.chimney_controller = audio_ctrl
	_check("chimney audio 100 registered", audio_ctrl.setup_board(audio_board), 100)
	_check("chimney audio starts stopped", AudioManager.is_chimney_loop_playing(), false)
	audio_ctrl.advance(15.0)
	_check("chimney audio active when on", AudioManager.is_chimney_loop_active(), true)
	_check("chimney audio playing when on", AudioManager.is_chimney_loop_playing(), true)
	var same_stream_players: int = 0
	for child in AudioManager.get_children():
		if child is AudioStreamPlayer and child.playing and child.stream == AudioManager.chimney_audio.stream:
			same_stream_players += 1
	_check("chimney audio single player for 100 chimneys", same_stream_players, 1)
	var pooled_chimney: int = 0
	for pooled in AudioManager._sfx_pool:
		if pooled.playing and pooled.stream == AudioManager.chimney_audio.stream:
			pooled_chimney += 1
	_check("chimney audio is not pooled", pooled_chimney, 0)
	audio_ctrl.advance(5.0)
	_check("chimney audio stops when all off", AudioManager.is_chimney_loop_active(), false)
	audio_ctrl.advance(15.0)
	AudioManager.stop_all_sfx()
	_check("chimney audio stop_all stops loop", AudioManager.is_chimney_loop_active(), false)
	audio_ctrl.shutdown()
	_check("chimney audio shutdown stops player", AudioManager.is_chimney_loop_playing(), false)
	audio_ctrl.free()
	spawned.erase(audio_ctrl)
	AudioManager.sfx_enabled = old_sfx_enabled
	AudioManager.sfx_volume = old_sfx_volume

	# ----- Renderer loads scrapland chimney + heat textures -----
	var renderer = load("res://scripts/views/TileRenderer.gd").new()
	renderer.init_renderer("scrapland")
	var chimney_tex = renderer.get_texture("chimney")
	_check("renderer scrapland chimney loaded", chimney_tex != null and chimney_tex.resource_path.ends_with("/tiles/scrapland/chimney.png"), true)
	var heat_tex = renderer.get_texture("heat")
	_check("renderer scrapland heat loaded", heat_tex != null and heat_tex.resource_path.ends_with("/tiles/scrapland/heat.png"), true)
	if chimney_tex != null:
		_check("renderer chimney texture is 2x tall", chimney_tex.get_size().y, chimney_tex.get_size().x * 2.0)
	var render_tile := TileModel.new()
	render_tile.set_obstacletype("chimney")
	_check("renderer chimney sprite name", renderer.get_obstacle_sprite_name(render_tile), "chimney")
	var normal_rect: Rect2 = renderer.get_obstacle_visual_rect("natural", 10.0, 20.0, 90.0)
	_check("renderer normal obstacle rect", normal_rect, Rect2(10.0, 20.0, 90.0, 90.0))
	var chimney_rect: Rect2 = renderer.get_obstacle_visual_rect("chimney", 10.0, 20.0, 90.0)
	_check("renderer chimney rect is double height", chimney_rect.size, Vector2(90.0, 180.0))
	_check("renderer chimney rect bottom anchored", chimney_rect.position, Vector2(10.0, -70.0))
	renderer.free()

	# ----- Lifecycle wiring -----
	var level_fake := FakeLevelManager.new()
	level_fake.board = _new_board(5)
	level_fake.board[2][2].set_obstacletype("chimney")
	level_fake.player = _new_character(10)
	var level_chimney := ChimneyController.new(level_fake)
	add_child(level_chimney)
	spawned.append(level_chimney)
	level_fake.chimney = level_chimney
	var level_mgr := LevelManager.new(level_fake)
	level_mgr._sync_chimneys()
	_check("chimney level sync registers board", level_chimney.get_chimney_count(), 1)
	level_mgr._suspend_chimneys()
	_check("chimney level suspend freezes", level_chimney.is_active(), false)

	var setup_fake := FakeGameManager.new()
	setup_fake.board = _new_board(5)
	setup_fake.board[1][1].set_obstacletype("chimney")
	setup_fake.player = _new_character(10)
	var setup_chimney := ChimneyController.new(setup_fake)
	add_child(setup_chimney)
	spawned.append(setup_chimney)
	setup_fake.chimney_controller = setup_chimney
	GameSetup.new(setup_fake)._setup_chimneys()
	_check("chimney setup hook registers board", setup_chimney.get_chimney_count(), 1)

	var hazard_fake := FakeLevelManager.new()
	hazard_fake.board = _new_board(5)
	hazard_fake.board[2][2].set_obstacletype("chimney")
	hazard_fake.player = _new_character(10)
	hazard_fake.board_ctrl = RecordingBoardCtrl.new()
	hazard_fake.config = {"mode": "custom", "size": 5, "hazards": 2, "zone": "scrapland"}
	var hazard_chimney := ChimneyController.new(hazard_fake)
	add_child(hazard_chimney)
	spawned.append(hazard_chimney)
	hazard_fake.chimney = hazard_chimney
	HazardManager.new(hazard_fake).regenerate(hazard_fake)
	_check("chimney hazard regen re-registers board", hazard_chimney.get_chimney_count(), 1)

	# Live autoload exposes the controller as a Node child.
	_check("chimney autoload controller exists", GameManager.get_chimney_controller() != null, true)
	if GameManager.get_chimney_controller() != null:
		_check("chimney autoload controller child", GameManager.get_chimney_controller().get_parent() == GameManager, true)

	for node in spawned:
		if is_instance_valid(node):
			node.free()


func _test_oil() -> void:
	var spawned: Array = []
	# ----- Assets and definition -----
	for path in [
		"res://assets/sprites/tiles/scrapland/oil.png",
		"res://assets/sprites/tiles/scrapland/heavy_hotsmoke.png",
		"res://assets/sprites/tiles/scrapland/puddle.png",
		"res://assets/hud/game/stats/effects/fueled.png",
		"res://assets/audio/sfx/oilyfire.mp3",
		"res://shaders/fueled_effect.gdshader",
		"res://shaders/fueledfire_effect.gdshader",
	]:
		_check("oil asset exists %s" % path, ResourceLoader.exists(path), true)

	var def: Dictionary = BoardController.get_obstacle_definition("oil")
	_check("oil family", str(def.get("family", "")), "puddle")
	_check("oil zone", str(def.get("zone", "")), "scrapland")
	_check("oil weight", float(def.get("weight", 0.0)), 0.35)
	_check("oil min level", int(def.get("min_level", 0)), 5)

	# ----- TileModel fuel + heavy hotsmoke -----
	var tile := TileModel.new()
	_check("oil default not oil", tile.is_oil(), false)
	_check("oil default fuel zero", tile.get_fuel(), 0.0)
	tile.set_obstacletype("oil")
	_check("oil tile is oil", tile.is_oil(), true)
	tile.set_oil_fuel(42.5)
	_check("oil fuel set", tile.get_fuel(), 42.5)
	_check("oil fuel alias", tile.get_oil_fuel(), 42.5)
	_check("oil lit helper", tile.is_oil_lit(), true)
	tile.set_fuel(250.0)
	_check("oil fuel clamps high", tile.get_fuel(), 100.0)
	tile.set_fuel(-10.0)
	_check("oil fuel clamps low", tile.get_fuel(), 0.0)
	tile.set_fuel(50.0)
	_check("oil >0 unhideable", tile.is_unhideable(), true)
	_check("oil >0 visible", tile.is_hide(), false)
	_check("oil lit is heat", tile.is_heat(), true)
	tile.set_unhideable(false)
	_check("oil >0 refuses unhideable clear", tile.is_unhideable(), true)
	tile.set_heat(true)
	tile.set_heat(false)
	_check("oil >0 stays unhideable after heat cools", tile.is_unhideable(), true)
	_check("oil still heat after overlay off", tile.is_heat(), true)
	tile.set_fuel(0.0)
	_check("oil zero clears unhideable", tile.is_unhideable(), false)
	_check("oil zero hides", tile.is_hide(), true)
	_check("oil zero is not heat", tile.is_heat(), false)
	tile.set_fuel(0.1)
	_check("oil tiny fuel unhideable", tile.is_unhideable(), true)
	tile.set_fuel(80.0)
	tile.set_fuel(1.0)
	_check("oil falling stays unhideable", tile.is_unhideable(), true)
	tile.set_fuel(0.0)
	_check("oil falling to zero clears unhideable", tile.is_unhideable(), false)
	tile.set_fuel(80.0)
	tile.set_obstacletype("puddle")
	_check("oil fuel clears on other obstacle", tile.get_fuel(), 0.0)
	_check("removed lit oil clears unhideable", tile.is_unhideable(), false)

	var oil_vis_board := _new_board(7)
	oil_vis_board[6][6].set_obstacletype("oil")
	oil_vis_board[6][6].set_oil_fuel(1.0)
	oil_vis_board[5][5].set_obstacletype("oil")
	oil_vis_board[5][5].set_oil_fuel(0.0)
	var oil_vis_player := _new_character(10)
	oil_vis_player.set_pos_x(0)
	oil_vis_player.set_pos_y(0)
	var oil_vis_ctrl := BoardController.new(null)
	oil_vis_ctrl.update_vision(oil_vis_board, oil_vis_player)
	_check("oil >0 visible outside vision", oil_vis_board[6][6].is_hide(), false)
	_check("oil zero hidden outside vision", oil_vis_board[5][5].is_hide(), true)

	var hot := TileModel.new()
	hot.set_heavy_smoke(true)
	_check("heavy smoke base not hot", hot.is_heavy_hotsmoke(), false)
	_check("heavy smoke base sprite", hot.get_smoke_sprite_name(), "heavy_smoke")
	hot.set_heat(true)
	hot.set_heavy_hotsmoke(true)
	_check("hotsmoke is heavy smoke", hot.is_heavy_smoke(), true)
	_check("hotsmoke flag", hot.is_heavy_hotsmoke(), true)
	_check("hotsmoke sprite", hot.get_smoke_sprite_name(), "heavy_hotsmoke")
	_check("hotsmoke non-flammable", hot.is_flammable(), false)
	hot.clear_smoke_for_mommy()
	_check("mommy clears hotsmoke", hot.is_smoke(), false)
	_check("mommy keeps cleared hotsmoke memory", hot.cleared_heavy_hotsmoke, true)
	hot.restore_cleared_smoke()
	_check("mommy restores hotsmoke", hot.is_heavy_hotsmoke(), true)
	_check("mommy restores hotsmoke sprite", hot.get_smoke_sprite_name(), "heavy_hotsmoke")
	hot.set_heat(false)
	_check("hotsmoke cools when heat is gone", hot.is_heavy_hotsmoke(), false)
	_check("cooled hotsmoke stays heavy smoke", hot.is_heavy_smoke(), true)
	_check("cooled hotsmoke sprite", hot.get_smoke_sprite_name(), "heavy_smoke")
	_check("cooled hotsmoke stays non-flammable", hot.is_flammable(), false)
	hot.set_heavy_smoke(false)
	_check("heavy smoke off clears hotsmoke", hot.is_heavy_hotsmoke(), false)
	_check("heavy smoke off restores flammable", hot.is_flammable(), true)

	# Heat touching heavy smoke converts it; pipes born in heat also do.
	var syn_board := _new_board(5)
	syn_board[2][2].set_heavy_smoke(true)
	syn_board[2][2].set_heat(true)
	var syn_changes: Array = BaseBoardController.apply_tile_synergies(syn_board, 2, 2)
	_check("heat converts heavy smoke", syn_board[2][2].is_heavy_hotsmoke(), true)
	_check("heat conversion reports changed cell", syn_changes.has(Vector2i(2, 2)), true)
	syn_board[2][2].set_heat(false)
	_check("heat loss cools hotsmoke in place", syn_board[2][2].is_heavy_hotsmoke(), false)
	_check("heat loss keeps heavy smoke", syn_board[2][2].is_heavy_smoke(), true)

	var syn_direct_board := _new_board(5)
	syn_direct_board[2][2].set_heavy_smoke(true)
	syn_direct_board[2][2].set_heavy_hotsmoke(true)
	var syn_direct_cool: Array = BaseBoardController.apply_tile_synergies(syn_direct_board, 2, 2)
	_check("synergy cools hotsmoke without heat", syn_direct_board[2][2].is_heavy_hotsmoke(), false)
	_check("synergy cooling keeps heavy smoke", syn_direct_board[2][2].is_heavy_smoke(), true)
	_check("synergy cooling reports changed cell", syn_direct_cool.has(Vector2i(2, 2)), true)

	# Lit oil is heat: it keeps hotsmoke hot while burning and lets it
	# cool back to heavy_smoke when its fuel reaches 0.
	var oil_cool_board := _new_board(5)
	oil_cool_board[2][2].set_obstacletype("oil")
	oil_cool_board[2][2].set_heavy_smoke(true)
	oil_cool_board[2][2].set_oil_fuel(40.0)
	BaseBoardController.apply_tile_synergies(oil_cool_board, 2, 2)
	_check("lit oil heat converts heavy smoke", oil_cool_board[2][2].is_heavy_hotsmoke(), true)
	oil_cool_board[2][2].set_oil_fuel(0.0)
	_check("oil burn out cools hotsmoke", oil_cool_board[2][2].is_heavy_hotsmoke(), false)
	_check("oil burn out keeps heavy smoke", oil_cool_board[2][2].is_heavy_smoke(), true)
	_check("oil burn out hotsmoke sprite", oil_cool_board[2][2].get_smoke_sprite_name(), "heavy_smoke")

	var pipe_hot_board := _new_board(5)
	pipe_hot_board[2][2].set_hazardtype("heavy_pipe")
	pipe_hot_board[2][1].set_heat(true)
	BaseBoardController.apply_pipe_radius(pipe_hot_board)
	_check("pipe heavy smoke on heat becomes hotsmoke", pipe_hot_board[2][1].is_heavy_hotsmoke(), true)
	_check("pipe heavy smoke on cold stays heavy", pipe_hot_board[3][2].is_heavy_smoke() and not pipe_hot_board[3][2].is_heavy_hotsmoke(), true)

	# ----- Combustion cycle: exponential rise, 3s hold, fall, oil stays -----
	var old_sfx_enabled: bool = AudioManager.sfx_enabled
	var old_sfx_volume: float = AudioManager.sfx_volume
	AudioManager.sfx_enabled = true
	AudioManager.sfx_volume = 0.5
	AudioManager.stop_all_sfx()

	var board := _new_board(7)
	board[2][2].set_obstacletype("oil")
	board[2][2].set_heat(true)
	var player := _new_character(10)
	player.set_pos_x(0)
	player.set_pos_y(0)
	var fake := FakeGameManager.new()
	fake.board = board
	fake.player = player
	var controller := OilController.new(fake)
	add_child(controller)
	spawned.append(controller)
	fake.oil = controller
	_check("oil setup count", controller.setup_board(board), 1)
	_check("oil setup heat starts rising", controller.get_phase_at(2, 2), "rising")
	_check("oil setup fuel zero", controller.get_fuel_at(2, 2), 0.0)
	_check("oil setup audio active", AudioManager.is_oil_fire_loop_active(), true)
	_check("oil setup audio playing", AudioManager.is_oil_fire_loop_playing(), true)
	if AudioManager.oil_fire_audio != null:
		var oil_stream = AudioManager.oil_fire_audio.stream
		_check("oil audio stream loaded", oil_stream != null, true)
		if oil_stream != null:
			_check("oil audio stream loops", bool(oil_stream.get("loop")), true)
		_check("oil audio volume scaled down", AudioManager.oil_fire_audio.volume_db, AudioManager._oil_fire_volume_db(0.5))
		_check("oil audio quieter than normal sfx", AudioManager.oil_fire_audio.volume_db < linear_to_db(0.5) - 5.0, true)

	controller.advance(1.0)
	var denom: float = exp(4.0) - 1.0
	var expected_half: float = 100.0 * (exp(4.0 * 0.5) - 1.0) / denom
	_check("oil rise half exponential", controller.get_fuel_at(2, 2), expected_half)
	_check("oil rise still rising", controller.get_phase_at(2, 2), "rising")
	_check("oil rise not linear", absf(controller.get_fuel_at(2, 2) - 50.0) > 1.0, true)
	board[2][2].set_heat(false)
	_check("oil cooling stays unhideable while fuel >0", board[2][2].is_unhideable(), true)
	_check("oil burning is heat", board[2][2].is_heat(), true)
	controller.advance(0.99)
	_check("oil rise nears full", controller.get_phase_at(2, 2), "rising")
	_check("oil rise above 60 stays unhideable", board[2][2].is_unhideable(), true)
	controller.advance(0.01)
	_check("oil holds at 3s start", controller.get_phase_at(2, 2), "holding")
	_check("oil hold full", controller.get_fuel_at(2, 2), 100.0)
	controller.advance(2.9)
	_check("oil still holding before 3s", controller.get_phase_at(2, 2), "holding")
	_check("oil hold keeps full", controller.get_fuel_at(2, 2), 100.0)
	controller.advance(0.1)
	_check("oil falls after hold", controller.get_phase_at(2, 2), "falling")
	_check("oil fall starts full", controller.get_fuel_at(2, 2), 100.0)
	controller.advance(1.0)
	_check("oil fall halfway", controller.get_fuel_at(2, 2), 50.0)
	_check("oil still falling", controller.get_phase_at(2, 2), "falling")
	controller.advance(1.0)
	_check("oil returns idle", controller.get_phase_at(2, 2), "idle")
	_check("oil returns fuel zero", controller.get_fuel_at(2, 2), 0.0)
	_check("oil idle clears unhideable", board[2][2].is_unhideable(), false)
	_check("oil idle no longer heat", board[2][2].is_heat(), false)
	_check("oil not consumed", board[2][2].get_obstacletype(), "oil")
	_check("oil still registered", controller.get_oil_count(), 1)
	_check("oil audio stops idle", AudioManager.is_oil_fire_loop_active(), false)
	_check("oil audio stopped playing", AudioManager.is_oil_fire_loop_playing(), false)
	_check("oil tick requests hud refresh", fake.hud_refreshes > 0, true)
	_check("oil dirty batches scoped", fake.dirty_batches.size() > 0 and fake.dirty_batches[fake.dirty_batches.size() - 1].size() < 49, true)
	controller.shutdown()
	_check("oil shutdown clears registry", controller.get_oil_count(), 0)

	# Many burning oils still share exactly one audio loop/player.
	var many_board := _new_board(11)
	for mx in range(1, 10, 2):
		for my in range(1, 10, 2):
			many_board[mx][my].set_obstacletype("oil")
			many_board[mx][my].set_heat(true)
	var many_player := _new_character(10)
	many_player.set_pos_x(0)
	many_player.set_pos_y(0)
	var many_fake := FakeGameManager.new()
	many_fake.board = many_board
	many_fake.player = many_player
	var many_ctrl := OilController.new(many_fake)
	add_child(many_ctrl)
	spawned.append(many_ctrl)
	many_fake.oil = many_ctrl
	var audio_children_before: int = AudioManager.get_child_count()
	_check("many oil setup count", many_ctrl.setup_board(many_board), 25)
	_check("many oil audio active", AudioManager.is_oil_fire_loop_active(), true)
	_check("many oil audio single player exists", AudioManager.oil_fire_audio != null, true)
	many_ctrl.advance(1.0)
	for _tick in range(10):
		many_ctrl.advance(0.05)
	_check("many oil all still burning", many_ctrl.get_phase_at(1, 1), "rising")
	_check("many oil single audio playing", AudioManager.is_oil_fire_loop_playing(), true)
	_check("many oil no extra audio players", AudioManager.get_child_count(), audio_children_before)
	many_ctrl.shutdown()
	_check("many oil shutdown stops shared loop", AudioManager.is_oil_fire_loop_active(), false)

	# ----- Propagation: 60% one-way chain through 3x3 neighbors -----
	var chain_board := _new_board(9)
	for x in range(1, 5):
		chain_board[x][2].set_obstacletype("oil")
	chain_board[1][2].set_heat(true)
	var chain_player := _new_character(10)
	chain_player.set_pos_x(0)
	chain_player.set_pos_y(0)
	var chain_fake := FakeGameManager.new()
	chain_fake.board = chain_board
	chain_fake.player = chain_player
	var chain_ctrl := OilController.new(chain_fake)
	add_child(chain_ctrl)
	spawned.append(chain_ctrl)
	chain_fake.oil = chain_ctrl
	chain_ctrl.setup_board(chain_board)
	var t60: float = 2.0 * log(1.0 + 0.6 * (exp(4.0) - 1.0)) / 4.0
	chain_ctrl.advance(t60 + 0.02)
	_check("oil source crosses 60", chain_ctrl.get_fuel_at(1, 2) >= 60.0, true)
	_check("oil neighbor starts at 60", chain_ctrl.get_phase_at(2, 2), "rising")
	_check("oil third waits", chain_ctrl.get_phase_at(3, 2), "idle")
	_check("oil fourth waits", chain_ctrl.get_phase_at(4, 2), "idle")
	chain_ctrl.advance(t60 + 0.02)
	_check("oil third starts from neighbor", chain_ctrl.get_phase_at(3, 2), "rising")
	_check("oil fourth still waits", chain_ctrl.get_phase_at(4, 2), "idle")
	chain_ctrl.advance(t60 + 0.02)
	_check("oil fourth starts", chain_ctrl.get_phase_at(4, 2), "rising")
	_check("oil source already falling", chain_ctrl.get_phase_at(1, 2), "falling")
	_check("oil source still has fuel", chain_ctrl.get_fuel_at(1, 2) > 0.0, true)
	# A burning neighbor (fuel > 0) is never re-ignited/reset by a wave.
	var skip_board := _new_board(6)
	skip_board[2][2].set_obstacletype("oil")
	skip_board[2][2].set_heat(true)
	skip_board[3][2].set_obstacletype("oil")
	var skip_player := _new_character(10)
	skip_player.set_pos_x(0)
	skip_player.set_pos_y(0)
	var skip_fake := FakeGameManager.new()
	skip_fake.board = skip_board
	skip_fake.player = skip_player
	var skip_ctrl := OilController.new(skip_fake)
	add_child(skip_ctrl)
	spawned.append(skip_ctrl)
	skip_fake.oil = skip_ctrl
	skip_ctrl.setup_board(skip_board)
	skip_ctrl.advance(1.0)
	skip_board[2][2].set_heat(false)
	skip_board[3][2].set_heat(true)
	skip_ctrl.advance(0.3)
	skip_board[3][2].set_heat(false)
	var neighbor_fuel_before: float = skip_ctrl.get_fuel_at(3, 2)
	var neighbor_phase_before: String = skip_ctrl.get_phase_at(3, 2)
	skip_ctrl.advance(0.6)
	_check("oil burning neighbor not restarted by wave", skip_ctrl.get_phase_at(3, 2), neighbor_phase_before)
	_check("oil burning neighbor keeps its fuel curve", skip_ctrl.get_fuel_at(3, 2) > neighbor_fuel_before, true)

	# ----- Heavy smoke blocks propagation; hotsmoke/heat ignites -----
	var block_board := _new_board(7)
	block_board[2][2].set_obstacletype("oil")
	block_board[2][2].set_heat(true)
	block_board[3][2].set_obstacletype("oil")
	block_board[3][2].set_heavy_smoke(true)
	var block_player := _new_character(10)
	block_player.set_pos_x(0)
	block_player.set_pos_y(0)
	var block_fake := FakeGameManager.new()
	block_fake.board = block_board
	block_fake.player = block_player
	var block_ctrl := OilController.new(block_fake)
	add_child(block_ctrl)
	spawned.append(block_ctrl)
	block_fake.oil = block_ctrl
	block_ctrl.setup_board(block_board)
	block_ctrl.advance(t60 + 0.05)
	_check("heavy smoke blocks propagation", block_ctrl.get_phase_at(3, 2), "idle")
	_check("blocked oil fuel zero", block_ctrl.get_fuel_at(3, 2), 0.0)
	_check("blocked smoke still heavy", block_board[3][2].is_heavy_smoke() and not block_board[3][2].is_heavy_hotsmoke(), true)
	block_board[3][2].set_heat(true)
	block_ctrl.advance(0.05)
	_check("heat converts blocking smoke", block_board[3][2].is_heavy_hotsmoke(), true)
	_check("converted smoke sprite", block_board[3][2].get_smoke_sprite_name(), "heavy_hotsmoke")
	_check("hotsmoke oil ignites", block_ctrl.get_phase_at(3, 2), "rising")
	_check("hotsmoke oil has rising fuel", block_ctrl.get_fuel_at(3, 2) > 0.0, true)
	# The burning oil itself counts as heat, so removing the external
	# heat keeps hotsmoke until the oil burns out; then it cools back.
	block_board[3][2].set_heat(false)
	block_ctrl.advance(0.05)
	_check("lit oil heat keeps hotsmoke", block_board[3][2].is_heavy_hotsmoke(), true)
	block_ctrl.advance(8.0)
	_check("oil burn out returns hotsmoke to heavy smoke", block_board[3][2].is_heavy_hotsmoke(), false)
	_check("oil burn out keeps heavy smoke", block_board[3][2].is_heavy_smoke(), true)
	_check("oil burn out smoke sprite", block_board[3][2].get_smoke_sprite_name(), "heavy_smoke")
	_check("oil burn out phase idle", block_ctrl.get_phase_at(3, 2), "idle")

	var hotsmoke_board := _new_board(5)
	hotsmoke_board[2][2].set_obstacletype("oil")
	hotsmoke_board[2][2].set_heat(true)
	hotsmoke_board[2][2].set_heavy_hotsmoke(true)
	var hotsmoke_player := _new_character(10)
	hotsmoke_player.set_pos_x(0)
	hotsmoke_player.set_pos_y(0)
	var hotsmoke_fake := FakeGameManager.new()
	hotsmoke_fake.board = hotsmoke_board
	hotsmoke_fake.player = hotsmoke_player
	var hotsmoke_ctrl := OilController.new(hotsmoke_fake)
	add_child(hotsmoke_ctrl)
	spawned.append(hotsmoke_ctrl)
	hotsmoke_fake.oil = hotsmoke_ctrl
	hotsmoke_ctrl.setup_board(hotsmoke_board)
	_check("hotsmoke ignites oil on setup", hotsmoke_ctrl.get_phase_at(2, 2), "rising")

	var burned_board := _new_board(5)
	burned_board[2][2].set_obstacletype("oil")
	var burned_player := _new_character(10)
	burned_player.set_pos_x(2)
	burned_player.set_pos_y(2)
	burned_player.apply_burned()
	var burned_fake := FakeGameManager.new()
	burned_fake.board = burned_board
	burned_fake.player = burned_player
	var burned_ctrl := OilController.new(burned_fake)
	add_child(burned_ctrl)
	spawned.append(burned_ctrl)
	burned_fake.oil = burned_ctrl
	burned_ctrl.setup_board(burned_board)
	_check("burned player on oil ignites it", burned_ctrl.get_phase_at(2, 2), "rising")
	burned_ctrl.shutdown()

	# ----- Player fueled: heavy smoke drain, hotsmoke, adjacent oil, puddle -----
	var fuel_board := _new_board(5)
	fuel_board[2][2].set_heavy_smoke(true)
	var fuel_player := _new_character(10)
	fuel_player.set_pos_x(2)
	fuel_player.set_pos_y(2)
	var fuel_fake := FakeGameManager.new()
	fuel_fake.board = fuel_board
	fuel_fake.player = fuel_player
	var fuel_ctrl := OilController.new(fuel_fake)
	add_child(fuel_ctrl)
	spawned.append(fuel_ctrl)
	fuel_fake.oil = fuel_ctrl
	fuel_ctrl.setup_board(fuel_board)
	fuel_player.apply_fueled(60.0)
	_check("fueled default 60s", fuel_player.get_effect_time("fueled"), 60.0)
	_check("fueled duration stored", float(fuel_player.get_effect("fueled").get("duration", 0.0)), 60.0)
	_check("fueled survives tick_effects", fuel_player.tick_effects(30.0), false)
	_check("fueled time survives tick_effects", fuel_player.get_effect_time("fueled"), 60.0)
	fuel_ctrl.advance(10.0)
	_check("heavy smoke drains fueled 1.5x", fuel_player.get_effect_time("fueled"), 45.0)
	var refreshes_before: int = fuel_fake.hud_refreshes
	fuel_ctrl.advance(1.0)
	_check("fueled tick refreshes hud", fuel_fake.hud_refreshes > refreshes_before, true)
	_check("fueled drain second", fuel_player.get_effect_time("fueled"), 43.5)
	fuel_ctrl.advance(29.0)
	_check("fueled expires harmlessly", fuel_player.has_effect("fueled"), false)
	_check("fueled expiry no damage", fuel_player.get_hp(), 10)
	_check("fueled expiry no burned", fuel_player.has_effect("burned"), false)

	fuel_board[2][2].set_heavy_smoke(false)
	fuel_player.apply_fueled(60.0)
	fuel_ctrl.advance(10.0)
	_check("normal tile drains fueled 1x", fuel_player.get_effect_time("fueled"), 50.0)
	fuel_player.remove_effect("fueled")

	fuel_board[2][2].set_heavy_hotsmoke(true)
	fuel_player.set_hp(10)
	fuel_player.set_damage_taken(0)
	fuel_player.apply_fueled(60.0)
	fuel_ctrl.advance(0.1)
	_check("hotsmoke consumes fueled", fuel_player.has_effect("fueled"), false)
	_check("hotsmoke damages fueled player", fuel_player.get_hp(), 9)
	_check("hotsmoke burns fueled player", fuel_player.has_effect("burned"), true)
	fuel_board[2][2].set_heavy_smoke(false)
	fuel_player.remove_effect("burned")

	# Stepping/standing on heat with Fueled applies Burned and consumes it.
	var heat_board := _new_board(5)
	heat_board[2][2].set_heat(true)
	var heat_player := _new_character(10)
	heat_player.set_pos_x(2)
	heat_player.set_pos_y(2)
	var heat_fake := FakeGameManager.new()
	heat_fake.board = heat_board
	heat_fake.player = heat_player
	var heat_ctrl := OilController.new(heat_fake)
	add_child(heat_ctrl)
	spawned.append(heat_ctrl)
	heat_fake.oil = heat_ctrl
	heat_ctrl.setup_board(heat_board)
	heat_player.apply_fueled(60.0)
	heat_ctrl.advance(0.1)
	_check("heat consumes fueled", heat_player.has_effect("fueled"), false)
	_check("heat burns fueled player", heat_player.has_effect("burned"), true)
	_check("heat burn no damage", heat_player.get_hp(), 10)

	# Adjacent oil >= 60% burns a fueled player without damage.
	var adj_board := _new_board(7)
	adj_board[2][2].set_obstacletype("oil")
	adj_board[2][2].set_heat(true)
	var adj_player := _new_character(10)
	adj_player.set_pos_x(1)
	adj_player.set_pos_y(2)
	var adj_fake := FakeGameManager.new()
	adj_fake.board = adj_board
	adj_fake.player = adj_player
	var adj_ctrl := OilController.new(adj_fake)
	add_child(adj_ctrl)
	spawned.append(adj_ctrl)
	adj_fake.oil = adj_ctrl
	adj_ctrl.setup_board(adj_board)
	adj_ctrl.advance(t60 + 0.05)
	_check("adjacent oil reached 60", adj_ctrl.get_fuel_at(2, 2) >= 60.0, true)
	adj_player.apply_fueled(60.0)
	var adj_hud_before: int = adj_fake.hud_refreshes
	adj_ctrl.advance(0.01)
	_check("adjacent oil burns fueled player", adj_player.has_effect("burned"), true)
	_check("adjacent oil consumes fueled", adj_player.has_effect("fueled"), false)
	_check("adjacent oil burn no damage", adj_player.get_hp(), 10)
	_check("fueled hud refresh on adjacent burn", adj_fake.hud_refreshes > adj_hud_before, true)

	# Adjacent oil below 60% leaves fueled alone.
	var cold_board := _new_board(7)
	cold_board[2][2].set_obstacletype("oil")
	cold_board[2][2].set_heat(true)
	var cold_player := _new_character(10)
	cold_player.set_pos_x(1)
	cold_player.set_pos_y(2)
	var cold_fake := FakeGameManager.new()
	cold_fake.board = cold_board
	cold_fake.player = cold_player
	var cold_ctrl := OilController.new(cold_fake)
	add_child(cold_ctrl)
	spawned.append(cold_ctrl)
	cold_fake.oil = cold_ctrl
	cold_ctrl.setup_board(cold_board)
	cold_ctrl.advance(0.5)
	_check("adjacent oil below 60", cold_ctrl.get_fuel_at(2, 2) < 60.0, true)
	cold_player.apply_fueled(60.0)
	cold_ctrl.advance(0.1)
	_check("adjacent cold oil keeps fueled", cold_player.has_effect("fueled"), true)
	_check("adjacent cold oil no burned", cold_player.has_effect("burned"), false)

	# ----- Movement: oil slide, fueled, lit damage, ignition, puddle cleanse -----
	var scenario: Array = _make_movement_scenario(7, spawned)
	var mboard: Array = scenario[0]
	var mplayer: CharacterModel = scenario[1]
	var mctrl: CharacterController = scenario[2]
	mplayer.set_pos_x(1)
	mplayer.set_pos_y(1)
	mboard[2][1].set_obstacletype("oil")
	mctrl.move_character("Right", mboard)
	_check("oil slides to safe exit", mplayer.get_pos_x(), 3)
	_check("oil applies fueled", mplayer.has_effect("fueled"), true)
	_check("oil fueled timer full", mplayer.get_effect_time("fueled"), 60.0)
	_check("oil unlit no damage", mplayer.get_hp(), 10)
	_check("oil unlit no burned", mplayer.has_effect("burned"), false)
	var oil_path: Array = mctrl.get_last_move_path()
	_check("oil path records oil and exit", oil_path, [Vector2i(2, 1), Vector2i(3, 1)])
	var game_script = load("res://scripts/interface/game/Game.gd")
	var oil_wait: Dictionary = game_script.build_puddle_wait_map(oil_path, mboard, mplayer)
	_check("oil slide waits on oil step", oil_wait.has(0), true)
	_check("oil slide does not wait on exit", oil_wait.has(1), false)
	mplayer.set_effect_time("fueled", 10.0)
	mctrl.move_character("Left", mboard)
	_check("oil refreshes fueled timer", mplayer.get_effect_time("fueled"), 60.0)
	_check("oil left slide exit", mplayer.get_pos_x(), 1)

	# Lit oil damages HP and applies Burned; AP absorption prevents Burned.
	scenario = _make_movement_scenario(7, spawned)
	mboard = scenario[0]
	mplayer = scenario[1]
	mctrl = scenario[2]
	mplayer.set_pos_x(1)
	mplayer.set_pos_y(1)
	mboard[2][1].set_obstacletype("oil")
	mboard[2][1].set_oil_fuel(50.0)
	mctrl.move_character("Right", mboard)
	_check("lit oil damages hp", mplayer.get_hp(), 9)
	_check("lit oil applies burned", mplayer.has_effect("burned"), true)
	_check("lit oil applies fueled", mplayer.has_effect("fueled"), true)
	_check("lit oil slide exit", mplayer.get_pos_x(), 3)

	scenario = _make_movement_scenario(7, spawned)
	mboard = scenario[0]
	mplayer = scenario[1]
	mctrl = scenario[2]
	mplayer.set_pos_x(1)
	mplayer.set_pos_y(1)
	mplayer.set_ap(1)
	mboard[2][1].set_obstacletype("oil")
	mboard[2][1].set_oil_fuel(50.0)
	mctrl.move_character("Right", mboard)
	_check("lit oil ap absorbs hp", mplayer.get_hp(), 10)
	_check("lit oil ap spent", mplayer.get_ap(), 0)
	_check("lit oil ap no burned", mplayer.has_effect("burned"), false)
	_check("lit oil ap still fueled", mplayer.has_effect("fueled"), true)

	# Burned player stepping on oil ignites it.
	scenario = _make_movement_scenario(7, spawned)
	mboard = scenario[0]
	mplayer = scenario[1]
	mctrl = scenario[2]
	var mfake: FakeGameManager = scenario[3]
	mplayer.set_pos_x(1)
	mplayer.set_pos_y(1)
	mboard[2][1].set_obstacletype("oil")
	var step_oil := OilController.new(mfake)
	add_child(step_oil)
	spawned.append(step_oil)
	mfake.oil = step_oil
	step_oil.setup_board(mboard)
	mplayer.apply_burned()
	mctrl.move_character("Right", mboard)
	_check("burned step ignites oil", step_oil.get_phase_at(2, 1), "rising")
	_check("burned step oil burning", step_oil.is_burning_at(2, 1), true)
	_check("burned step starts fire audio", AudioManager.is_oil_fire_loop_active(), true)
	_check("burned step keeps burned", mplayer.has_effect("burned"), true)

	# Stepping on a heat tile with Fueled burns and consumes it.
	scenario = _make_movement_scenario(5, spawned)
	mboard = scenario[0]
	mplayer = scenario[1]
	mctrl = scenario[2]
	mplayer.set_pos_x(1)
	mplayer.set_pos_y(1)
	mboard[2][1].set_heat(true)
	mplayer.apply_fueled(60.0)
	mctrl.move_character("Right", mboard)
	_check("heat step reaches heat tile", mplayer.get_pos_x(), 2)
	mctrl.verify_tile(mboard)
	_check("heat step consumes fueled", mplayer.has_effect("fueled"), false)
	_check("heat step applies burned", mplayer.has_effect("burned"), true)

	# Lit oil is heat too: fueled player stepping on it burns and consumes.
	scenario = _make_movement_scenario(7, spawned)
	mboard = scenario[0]
	mplayer = scenario[1]
	mctrl = scenario[2]
	mplayer.set_pos_x(1)
	mplayer.set_pos_y(1)
	mboard[2][1].set_obstacletype("oil")
	mboard[2][1].set_oil_fuel(50.0)
	mplayer.apply_fueled(60.0)
	mctrl.move_character("Right", mboard)
	_check("lit oil heat step consumes fueled", mplayer.has_effect("fueled"), false)
	_check("lit oil heat step applies burned", mplayer.has_effect("burned"), true)

	# Normal puddle clears fueled (movement + tile effect hook).
	scenario = _make_movement_scenario(7, spawned)
	mboard = scenario[0]
	mplayer = scenario[1]
	mctrl = scenario[2]
	mplayer.set_pos_x(1)
	mplayer.set_pos_y(1)
	mboard[2][1].set_obstacletype("puddle")
	mplayer.apply_fueled(60.0)
	mplayer.apply_burned()
	mctrl.move_character("Right", mboard)
	_check("puddle slide clears fueled", mplayer.has_effect("fueled"), false)
	_check("puddle slide clears burned", mplayer.has_effect("burned"), false)

	scenario = _make_movement_scenario(5, spawned)
	mboard = scenario[0]
	mplayer = scenario[1]
	mctrl = scenario[2]
	mplayer.set_pos_x(1)
	mplayer.set_pos_y(1)
	mboard[1][1].set_obstacletype("puddle")
	mplayer.apply_fueled(60.0)
	mctrl.verify_tile(mboard)
	_check("puddle tile effect clears fueled", mplayer.has_effect("fueled"), false)

	# ----- HeavySmokeController: hotsmoke drains 2x and applies Burned -----
	var hs_board := _new_board(5)
	hs_board[2][2].set_heat(true)
	hs_board[2][2].set_heavy_hotsmoke(true)
	var hs_player := _new_character(10)
	hs_player.set_pos_x(2)
	hs_player.set_pos_y(2)
	var hs_fake := FakeGameManager.new()
	hs_fake.board = hs_board
	hs_fake.player = hs_player
	var hs_char := CharacterController.new(hs_player, null, hs_fake)
	add_child(hs_char)
	spawned.append(hs_char)
	hs_fake.char_ctrl = hs_char
	var hs_ctrl := HeavySmokeController.new(hs_fake)
	add_child(hs_ctrl)
	spawned.append(hs_ctrl)
	hs_fake.heavy_smoke = hs_ctrl
	hs_ctrl.setup_board(hs_board)
	hs_ctrl.advance(1.0)
	_check("hotsmoke oxygen drains 2x", hs_ctrl.get_oxygen(), 8.0)
	_check("hotsmoke inside smoke", hs_ctrl.is_inside_smoke(), true)
	_check("hotsmoke inside hotsmoke", hs_ctrl.is_inside_hotsmoke(), true)
	_check("hotsmoke blinds player", hs_player.has_effect("blinded"), true)
	_check("hotsmoke oxygen effect", hs_player.has_effect("oxygen"), true)
	_check("hotsmoke applies burned", hs_player.has_effect("burned"), true)
	var hs_snap: Dictionary = hs_ctrl.get_snapshot()
	_check("hotsmoke snapshot flag", bool(hs_snap.get("inside_hotsmoke", false)), true)
	hs_ctrl.shutdown()
	_check("hotsmoke shutdown clears blinded", hs_player.has_effect("blinded"), false)
	hs_ctrl.restore_snapshot(hs_snap, hs_board)
	_check("hotsmoke restore oxygen", hs_ctrl.get_oxygen(), 8.0)
	_check("hotsmoke restore inside hotsmoke", hs_ctrl.is_inside_hotsmoke(), true)
	_check("hotsmoke restore blinded", hs_player.has_effect("blinded"), true)
	hs_board[2][2].set_heat(false)
	_check("hotsmoke cooled tile is heavy smoke", hs_board[2][2].is_heavy_smoke() and not hs_board[2][2].is_heavy_hotsmoke(), true)
	hs_ctrl.advance(1.0)
	_check("cooled smoke still blinds", hs_ctrl.is_inside_smoke(), true)
	_check("cooled smoke stops hotsmoke flag", hs_ctrl.is_inside_hotsmoke(), false)
	_check("cooled smoke drains oxygen 1x", hs_ctrl.get_oxygen(), 7.0)
	hs_ctrl.shutdown()

	# ----- Renderer fire layer + textures -----
	var renderer = load("res://scripts/views/TileRenderer.gd").new()
	renderer.init_renderer("scrapland")
	var oil_tex = renderer.get_texture("oil")
	_check("renderer scrapland oil loaded", oil_tex != null and oil_tex.resource_path.ends_with("/tiles/scrapland/oil.png"), true)
	var hotsmoke_tex = renderer.get_texture("heavy_hotsmoke")
	_check("renderer scrapland hotsmoke loaded", hotsmoke_tex != null and hotsmoke_tex.resource_path.ends_with("/tiles/scrapland/heavy_hotsmoke.png"), true)
	var render_board := _new_board(10)
	render_board[1][1].set_obstacletype("oil")
	render_board[2][2].set_obstacletype("oil")
	renderer.set_board(render_board)
	_check("oil renderer no global fire layer", renderer.get_fire_layer() == null, true)
	_check("oil renderer sectors intact", renderer.get_child_count(), 4)
	render_board[1][1].set_oil_fuel(50.0)
	renderer.mark_sector_dirty(Vector2i(1, 1))
	_check("oil fire stays inside sectors", renderer.get_child_count(), 4)
	_check("oil fire no separate layer node", renderer.get_fire_layer() == null, true)
	_check("oil fire one burning cell", renderer.get_fire_visible_count(), 1)
	_check("oil fire burning count", renderer.get_fire_instance_count(), 1)
	var fire_material: ShaderMaterial = renderer.get_fire_material()
	_check("oil fire shader", fire_material != null and fire_material.shader != null and fire_material.shader.resource_path.ends_with("/fueledfire_effect.gdshader"), true)
	_check("oil fire procedural shader", fire_material != null and fire_material.get_shader_parameter("fire_texture") == null, true)
	_check("oil fire shader reads modulate color", fire_material != null and fire_material.shader.code.contains("COLOR.r"), true)
	_check("oil fire shader branches normal draws", fire_material != null and fire_material.shader.code.contains("v_is_fire") and fire_material.shader.code.contains("COLOR.rgb * COLOR.a"), true)
	_check("oil fire mesh carries shader material", renderer._fire_mesh != null and renderer._fire_mesh.material == fire_material, true)
	for sector_index in range(renderer.get_sector_count()):
		var render_sector = renderer.sectors[sector_index]
		_check("oil fire material applied to sector %d" % sector_index, render_sector.material == fire_material, true)
	var fire_payload: Dictionary = renderer._build_fire_instance(Vector2i(1, 1))
	_check("oil fire payload has transform", fire_payload.has("transform"), true)
	_check("oil fire payload has custom", fire_payload.has("custom"), true)
	if fire_payload.has("custom"):
		var fire_color: Color = fire_payload["custom"]
		_check("oil fire custom fuel", fire_color.r, 0.5)
		var expected_seed: float = fposmod(1 * 0.137 + 1 * 0.291, 1.0)
		_check("oil fire custom seed", fire_color.g, expected_seed)

	# Fire draws inside the tile's oil layer, before its flag and the
	# character standing on it (and the HUD lives on its own CanvasLayer).
	var fire_player := _new_character(10)
	fire_player.set_type("chef")
	fire_player.set_pos_x(1)
	fire_player.set_pos_y(1)
	render_board[1][1].set_flagged(true)
	renderer.set_player(fire_player)
	add_child(renderer)
	var oil_sector = renderer.get_sector_for_cell(Vector2i(1, 1))
	oil_sector.record_draw_order = true
	renderer.mark_sector_dirty(Vector2i(1, 1))
	await get_tree().process_frame
	await get_tree().process_frame
	var fire_index: int = oil_sector.draw_trace.find("fire")
	var flag_index: int = oil_sector.draw_trace.find("flag")
	var player_index: int = oil_sector.draw_trace.find("player")
	_check("oil fire drawn inside sector", fire_index >= 0, true)
	_check("oil fire drawn below flag", fire_index >= 0 and flag_index > fire_index, true)
	_check("oil fire drawn below character", flag_index >= 0 and player_index > flag_index, true)

	render_board[2][2].set_oil_fuel(80.0)
	renderer.mark_sector_dirty(Vector2i(2, 2))
	_check("oil fire two burning cells", renderer.get_fire_visible_count(), 2)
	render_board[1][1].set_oil_fuel(0.0)
	renderer.mark_sector_dirty(Vector2i(1, 1))
	_check("oil fire removes extinguished", renderer.get_fire_visible_count(), 1)
	render_board[2][2].set_oil_fuel(0.0)
	renderer.refresh_all()
	_check("oil fire empty when extinguished", renderer.get_fire_visible_count(), 0)
	render_board[2][2].set_oil_fuel(40.0)
	renderer.refresh_all()
	_check("oil fire refresh_all updates registry", renderer.get_fire_visible_count(), 1)
	renderer.set_board(render_board)
	_check("oil fire set_board updates registry", renderer.get_fire_visible_count(), 1)
	renderer.free()

	# ----- Off-screen burning oil keeps simulating; sector catches up -----
	var cam_viewport := SubViewport.new()
	cam_viewport.size = Vector2i(640, 360)
	cam_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(cam_viewport)
	var cam_renderer = load("res://scripts/views/TileRenderer.gd").new()
	cam_viewport.add_child(cam_renderer)
	cam_renderer.init_renderer("scrapland")
	var cam_board := _new_board(24)
	cam_board[16][16].set_obstacletype("oil")
	cam_board[16][16].set_heat(true)
	cam_renderer.set_board(cam_board)
	var cam_oil_player := _new_character(10)
	cam_oil_player.set_type("chef")
	cam_oil_player.set_pos_x(0)
	cam_oil_player.set_pos_y(0)
	cam_renderer.set_player(cam_oil_player)
	var cam_camera := Camera2D.new()
	cam_viewport.add_child(cam_camera)
	cam_camera.position = Vector2(-900.0, -900.0)
	cam_camera.make_current()
	cam_renderer.set_render_margin(0)
	cam_renderer.update_sector_visibility()
	var offscreen_sector = cam_renderer.get_sector_for_cell(Vector2i(16, 16))
	_check("offscreen oil sector hidden by camera", offscreen_sector.visible, false)
	var cam_fake := FakeGameManager.new()
	cam_fake.board = cam_board
	cam_fake.player = cam_oil_player
	cam_fake.tile_renderer = cam_renderer
	var cam_oil := OilController.new(cam_fake)
	add_child(cam_oil)
	spawned.append(cam_oil)
	cam_fake.oil = cam_oil
	cam_oil.setup_board(cam_board)
	cam_oil.advance(1.0)
	_check("offscreen oil keeps burning", cam_oil.get_phase_at(16, 16), "rising")
	_check("offscreen oil fuel advances", cam_oil.get_fuel_at(16, 16) > 0.0, true)
	_check("offscreen oil tracked as burning", cam_renderer.get_fire_instance_count(), 1)
	_check("offscreen oil not visible fire count", cam_renderer.get_fire_visible_count(), 0)
	_check("offscreen oil sector pending redraw", offscreen_sector.has_pending_redraw(), true)
	offscreen_sector.record_draw_order = true
	cam_camera.position = cam_renderer.tile_to_world(Vector2i(16, 16))
	cam_renderer.update_sector_visibility()
	_check("returning oil sector becomes visible", offscreen_sector.visible, true)
	await get_tree().process_frame
	await get_tree().process_frame
	_check("returning oil sector draws current fire", offscreen_sector.draw_trace.has("fire"), true)
	_check("returning oil sector visible fire count", cam_renderer.get_fire_visible_count(), 1)
	var fuel_before_advance: float = cam_oil.get_fuel_at(16, 16)
	cam_oil.advance(1.0)
	_check("returned oil continues burning", cam_oil.get_fuel_at(16, 16) > fuel_before_advance, true)
	cam_oil.shutdown()
	cam_viewport.free()

	# ----- CharacterEffects fueled shader + precedence -----
	var old_player = GameManager.player
	var fx_renderer = load("res://scripts/views/TileRenderer.gd").new()
	add_child(fx_renderer)
	var fx_board := _new_board(5)
	var fx_player := _new_character(10)
	fx_player.set_type("chef")
	fx_player.set_pos_x(1)
	fx_player.set_pos_y(1)
	fx_renderer.init_renderer("snow")
	fx_renderer.set_board(fx_board)
	fx_renderer.set_player(fx_player)
	GameManager.player = fx_player
	var fx_anim := Sprite2D.new()
	add_child(fx_anim)
	var fx = load("res://scripts/interface/game/CharacterEffects.gd").new()
	add_child(fx)
	fx.setup(fx_renderer, fx_anim)
	fx_player.apply_fueled(60.0)
	fx_player.set_effect_time("fueled", 30.0)
	fx.refresh()
	var fueled_mat = fx._fueled_mat
	_check("fueled shader loaded", fueled_mat != null and fueled_mat.shader != null and fueled_mat.shader.resource_path.ends_with("/fueled_effect.gdshader"), true)
	_check("fueled shader amount half", float(fueled_mat.get_shader_parameter("fueled_amount")), 0.5)
	_check("fueled material on anim sprite", fx_anim.material, fueled_mat)
	_check("fueled overlay visible", fx._overlay != null and fx._overlay.visible, true)
	_check("fueled overlay material", fx._overlay.material, fueled_mat)
	for sector in fx_renderer.sectors:
		sector.dirty_marks = 0
	fx.refresh()
	var fx_dirty: bool = false
	for sector in fx_renderer.sectors:
		if sector.dirty_marks != 0:
			fx_dirty = true
	_check("fueled effects keep sectors clean", fx_dirty, false)
	fx_player.apply_burned()
	fx.refresh()
	_check("burned overrides fueled", fx_anim.material, fx._burned_mat)
	fx_player.remove_effect("burned")
	fx.refresh()
	_check("fueled returns after burned", fx_anim.material, fueled_mat)
	fx_player.set_frozen_percent(50)
	fx.refresh()
	_check("fueled overrides frozen", fx_anim.material, fueled_mat)
	fx_player.remove_effect("fueled")
	fx.refresh()
	_check("frozen returns after fueled", fx_anim.material, fx._frozen_mat)
	fx_player.set_frozen_percent(0)
	fx.refresh()
	_check("fueled effects cleared", fx_anim.material, null)
	fx.reset()
	_check("fueled reset clears material", fx_anim.material, null)
	fx.free()
	fx_anim.free()
	fx_renderer.free()
	GameManager.player = old_player

	# ----- HUD fueled icon and timer -----
	var hud_scene = load("res://scenes/game/HUD.tscn")
	var hud = hud_scene.instantiate()
	add_child(hud)
	var hud_player := _new_character(10)
	hud_player.apply_fueled(60.0)
	hud_player.set_effect_time("fueled", 30.0)
	hud._update_effects(hud_player)
	var fueled_icon = hud._effect_icons.get("fueled")
	_check("fueled hud icon exists", fueled_icon != null, true)
	if fueled_icon != null:
		_check("fueled hud icon texture", fueled_icon._texture != null and fueled_icon._texture.resource_path.ends_with("/fueled.png"), true)
		_check("fueled hud icon timer", fueled_icon._has_timer, true)
		_check("fueled hud icon progress", fueled_icon._remaining, 0.5)
	remove_child(hud)
	hud.free()

	# ----- Oil line generation -----
	var gen_ctrl := BoardController.new(null)
	gen_ctrl.set_zone("scrapland")
	gen_ctrl.set_seed(12345)
	gen_ctrl.obstacle_types = [BoardController.get_obstacle_definition("oil")]
	var probe := BoardController.new(null)
	probe.set_zone("scrapland")
	probe.set_seed(12345)
	var total_budget: int = probe.rand_int(5, floori(float(24 - 1) / 2.0) + 10)
	var gen_board := _new_board(24)
	gen_ctrl.generate_obstacles(gen_board, 10, 24)
	var first_oil_cells: Array = []
	for gx in range(24):
		for gy in range(24):
			if gen_board[gx][gy].is_oil():
				first_oil_cells.append(Vector2i(gx, gy))
	_check("oil line generation placed oil", first_oil_cells.size() > 0, true)
	_check("oil line budget not exceeded", first_oil_cells.size() <= total_budget, true)
	# Same seed reproduces the same oil layout.
	var gen_ctrl2 := BoardController.new(null)
	gen_ctrl2.set_zone("scrapland")
	gen_ctrl2.set_seed(12345)
	gen_ctrl2.obstacle_types = [BoardController.get_obstacle_definition("oil")]
	var gen_board2 := _new_board(24)
	gen_ctrl2.generate_obstacles(gen_board2, 10, 24)
	var second_oil_cells: Array = []
	for gx in range(24):
		for gy in range(24):
			if gen_board2[gx][gy].is_oil():
				second_oil_cells.append(Vector2i(gx, gy))
	_check("oil line generation deterministic", second_oil_cells, first_oil_cells)

	# Connected components = lines; check size, spacing and path rules.
	var remaining_cells: Dictionary = {}
	for cell in first_oil_cells:
		remaining_cells[cell] = true
	var components: Array = []
	var max_component_size: int = 0
	var min_component_size: int = 99
	while not remaining_cells.is_empty():
		var start_cell: Vector2i = remaining_cells.keys()[0]
		remaining_cells.erase(start_cell)
		var queue: Array = [start_cell]
		var comp: Array = [start_cell]
		while not queue.is_empty():
			var cur: Vector2i = queue.pop_front()
			for dx in range(-1, 2):
				for dy in range(-1, 2):
					if dx == 0 and dy == 0:
						continue
					var nxt := Vector2i(cur.x + dx, cur.y + dy)
					if remaining_cells.has(nxt):
						remaining_cells.erase(nxt)
						queue.append(nxt)
						comp.append(nxt)
		components.append(comp)
		max_component_size = maxi(max_component_size, comp.size())
		min_component_size = mini(min_component_size, comp.size())
	_check("oil lines components non-empty", components.size() > 0, true)
	_check("oil line max cells", max_component_size <= BoardController.OIL_LINE_MAX_LENGTH * BoardController.OIL_LINE_WIDTH, true)
	_check("oil line min cells", min_component_size >= 1, true)

	var spacing_ok: bool = true
	for i in range(components.size()):
		var comp: Array = components[i]
		for j in range(i + 1, components.size()):
			for a in comp:
				for b in components[j]:
					if maxi(absi(a.x - b.x), absi(a.y - b.y)) < 4:
						spacing_ok = false
	_check("oil lines separated by Chebyshev >=4", spacing_ok, true)

	# Direct line helper: planned length, full 2-wide interior, blocked
	# neighbor, spacing and the single 45-degree turn rule.
	var helper_ctrl := BoardController.new(null)
	helper_ctrl.set_seed(99)
	var open_board := _new_board(17)
	var open_line: Dictionary = helper_ctrl._generate_oil_line(open_board, 8, 8, 17)
	var open_length: int = int(open_line.get("length", 0))
	var open_cells: Array = open_line.get("cells", [])
	var open_centers: Array = open_line.get("centerline", [])
	_check("oil line planned length 4-7", open_length >= 4 and open_length <= 7, true)
	_check("oil line width is 2", int(open_line.get("width", 0)), 2)
	_check("oil line interior full length", open_cells.size(), open_length * 2)
	_check("oil line centerline full length", open_centers.size(), open_length)
	_check("oil line cost includes width", int(open_line.get("cost", 0)), open_length * 2)
	var helper_turns: int = 0
	var helper_prev_dir := Vector2i.ZERO
	var helper_steps_valid: bool = true
	for k in range(1, open_centers.size()):
		var step_dir: Vector2i = open_centers[k] - open_centers[k - 1]
		if maxi(absi(step_dir.x), absi(step_dir.y)) != 1:
			helper_steps_valid = false
		if helper_prev_dir != Vector2i.ZERO and step_dir != helper_prev_dir:
			helper_turns += 1
		helper_prev_dir = step_dir
	_check("oil line steps are one cell", helper_steps_valid, true)
	_check("oil line uses at most one turn", helper_turns <= 1, true)

	var closed_board := _new_board(7)
	for dx in range(-1, 2):
		for dy in range(-1, 2):
			if dx != 0 or dy != 0:
				closed_board[4 + dx][4 + dy].set_obstacletype("natural")
	helper_ctrl.set_seed(7)
	var closed_line: Dictionary = helper_ctrl._generate_oil_line(closed_board, 4, 4, 7)
	_check("oil line stops at occupied neighbor", closed_line.get("cells", []).size(), 1)
	_check("oil line keeps planned length when cut", int(closed_line.get("length", 0)) >= 4, true)

	# Line starts are biased near existing chimneys and chimneys near oil.
	var bias_board := _new_board(13)
	bias_board[6][6].set_obstacletype("chimney")
	helper_ctrl.set_seed(4242)
	var near_pick: Vector2i = helper_ctrl._pick_free_cell_near(
		bias_board, 13, [Vector2i(6, 6)], true, BoardController.OIL_LINE_NEAR_CHIMNEY_RADIUS
	)
	_check("oil line near chimney candidate found", near_pick.x >= 0, true)
	if near_pick.x >= 0:
		var near_dist: int = maxi(absi(near_pick.x - 6), absi(near_pick.y - 6))
		_check("oil line near chimney within radius", near_dist >= 1 and near_dist <= BoardController.OIL_LINE_NEAR_CHIMNEY_RADIUS, true)

	var integ_bias_ctrl := BoardController.new(null)
	integ_bias_ctrl.set_zone("scrapland")
	integ_bias_ctrl.obstacle_types = [BoardController.get_obstacle_definition("oil")]
	var bias_found: bool = false
	for bias_seed in range(1, 25):
		integ_bias_ctrl.set_seed(bias_seed)
		var bias_gen_board := _new_board(20)
		bias_gen_board[5][5].set_obstacletype("chimney")
		integ_bias_ctrl.generate_obstacles(bias_gen_board, 12, 20)
		var min_chimney_dist: int = 999
		var bias_any: bool = false
		for bx in range(20):
			for by in range(20):
				if bias_gen_board[bx][by].is_oil():
					bias_any = true
					min_chimney_dist = mini(min_chimney_dist, maxi(absi(bx - 5), absi(by - 5)))
		if bias_any and min_chimney_dist <= BoardController.OIL_LINE_NEAR_CHIMNEY_RADIUS:
			bias_found = true
			break
	_check("oil generation biases lines near chimneys", bias_found, true)

	var spacing_board := _new_board(9)
	spacing_board[7][4].set_obstacletype("oil")
	helper_ctrl.set_seed(11)
	var too_close: Dictionary = helper_ctrl._generate_oil_line(spacing_board, 4, 4, 9)
	_check("oil line rejects Chebyshev 3 spacing", too_close.get("cells", []).is_empty(), true)
	var spacing_board2 := _new_board(10)
	spacing_board2[8][4].set_obstacletype("oil")
	helper_ctrl.set_seed(11)
	var far_enough: Dictionary = helper_ctrl._generate_oil_line(spacing_board2, 4, 4, 10)
	_check("oil line allows Chebyshev 4 spacing", far_enough.get("cells", []).size() > 0, true)

	# ----- Reversion snapshot -----
	var rev_scenario: Array = _make_scenario(spawned, 10)
	var rev_board: Array = rev_scenario[0]
	var rev_player: CharacterModel = rev_scenario[1]
	var rev_char: CharacterController = rev_scenario[2]
	var rev_fake: FakeGameManager = rev_scenario[3]
	rev_fake.board = rev_board
	rev_fake.player = rev_player
	rev_fake.char_ctrl = rev_char
	var rev_oil := OilController.new(rev_fake)
	add_child(rev_oil)
	spawned.append(rev_oil)
	rev_fake.oil = rev_oil
	rev_board[2][2].set_obstacletype("oil")
	rev_board[2][2].set_oil_barrel_owner(Vector2i(4, 4))
	rev_board[2][2].set_heat(true)
	rev_board[3][3].set_heavy_hotsmoke(true)
	rev_oil.setup_board(rev_board)
	rev_oil.advance(1.8)
	var saved_phase: String = rev_oil.get_phase_at(2, 2)
	var saved_fuel: float = rev_oil.get_fuel_at(2, 2)
	_check("oil reversion snapshot phase rising", saved_phase, "rising")
	_check("oil reversion snapshot fuel >60", saved_fuel >= 60.0, true)
	var rev_mgr := ReversionManager.new(rev_fake)
	rev_mgr.save_state()
	_check("oil reversion snapshot stored", rev_mgr.saved_state.has("oil"), true)
	var copied_oil: TileModel = rev_mgr._copy_tile(rev_board[2][2])
	_check("oil reversion copy fuel", copied_oil.get_fuel(), saved_fuel)
	_check("oil reversion copy barrel owner", copied_oil.get_oil_barrel_owner(), Vector2i(4, 4))
	var copied_hot: TileModel = rev_mgr._copy_tile(rev_board[3][3])
	_check("oil reversion copy hotsmoke", copied_hot.is_heavy_hotsmoke(), true)
	rev_board[2][2].set_heat(false)
	rev_oil.advance(0.2)
	rev_board[3][3].clear_smoke_for_mommy()
	rev_oil.shutdown()
	_check("oil reversion restore succeeds", rev_mgr.restore_state(), true)
	_check("oil reversion restores phase", rev_oil.get_phase_at(2, 2), saved_phase)
	_check("oil reversion restores fuel", rev_oil.get_fuel_at(2, 2), saved_fuel)
	_check("oil reversion restores barrel owner", rev_board[2][2].get_oil_barrel_owner(), Vector2i(4, 4))
	_check("oil reversion restores hotsmoke", rev_board[3][3].is_heavy_hotsmoke(), true)

	# ----- Lifecycle wiring -----
	var level_fake := FakeLevelManager.new()
	level_fake.board = _new_board(5)
	level_fake.board[2][2].set_obstacletype("oil")
	level_fake.player = _new_character(10)
	var level_oil := OilController.new(level_fake)
	add_child(level_oil)
	spawned.append(level_oil)
	level_fake.oil = level_oil
	var level_mgr := LevelManager.new(level_fake)
	level_mgr._sync_oil()
	_check("oil level sync registers board", level_oil.get_oil_count(), 1)
	level_mgr._suspend_oil()
	_check("oil level suspend freezes", level_oil.is_active(), false)

	var setup_fake := FakeGameManager.new()
	setup_fake.board = _new_board(5)
	setup_fake.board[1][1].set_obstacletype("oil")
	setup_fake.player = _new_character(10)
	var setup_oil := OilController.new(setup_fake)
	add_child(setup_oil)
	spawned.append(setup_oil)
	setup_fake.oil = setup_oil
	GameSetup.new(setup_fake)._setup_oil()
	_check("oil setup hook registers board", setup_oil.get_oil_count(), 1)

	var hazard_fake := FakeLevelManager.new()
	hazard_fake.board = _new_board(5)
	hazard_fake.board[2][2].set_obstacletype("oil")
	hazard_fake.player = _new_character(10)
	hazard_fake.board_ctrl = RecordingBoardCtrl.new()
	hazard_fake.config = {"mode": "custom", "size": 5, "hazards": 2, "zone": "scrapland"}
	var hazard_oil := OilController.new(hazard_fake)
	add_child(hazard_oil)
	spawned.append(hazard_oil)
	hazard_fake.oil = hazard_oil
	HazardManager.new(hazard_fake).regenerate(hazard_fake)
	_check("oil hazard regen re-registers board", hazard_oil.get_oil_count(), 1)

	_check("oil autoload controller exists", GameManager.get_oil_controller() != null, true)
	if GameManager.get_oil_controller() != null:
		_check("oil autoload controller child", GameManager.get_oil_controller().get_parent() == GameManager, true)
	AudioManager.stop_all_sfx()
	_check("oil stop_all_sfx stops loop", AudioManager.is_oil_fire_loop_active(), false)
	AudioManager.sfx_enabled = old_sfx_enabled
	AudioManager.sfx_volume = old_sfx_volume

	# Let pending damage-flash timers finish before freeing nodes.
	await get_tree().create_timer(0.25).timeout
	for node in spawned:
		if is_instance_valid(node):
			node.free()


func _test_oil_barrel() -> void:
	var def: Dictionary = BoardController.get_hazard_definition("oil_barrel")
	_check("oil barrel definition exists", not def.is_empty(), true)
	_check("oil barrel family", str(def.get("family", "")), "barrel")
	_check("oil barrel zone", str(def.get("zone", "")), "scrapland")
	_check("oil barrel weight", float(def.get("weight", 0.0)), 0.1)
	_check("oil barrel min level", int(def.get("min_level", 0)), 10)
	_check("oil barrel has no extra effect", def.has("effect"), false)

	var ctrl := BoardController.new(null)
	# Clean 3x3 footprint: 8 oil tiles around the barrel, center kept.
	var ring_board := _new_board(5)
	ring_board[2][2].set_hazardtype("oil_barrel")
	ctrl.track_hazard_count(ring_board, 5)
	var ring_oil_count: int = 0
	for x in range(1, 4):
		for y in range(1, 4):
			if x == 2 and y == 2:
				continue
			if ring_board[x][y].is_oil():
				ring_oil_count += 1
	_check("oil barrel center stays barrel", ring_board[2][2].get_hazardtype(), "oil_barrel")
	_check("oil barrel center not oil", ring_board[2][2].is_oil(), false)
	_check("oil barrel radius paints 8 oil cells", ring_oil_count, 8)
	_check("oil barrel generated oil fuel zero", ring_board[1][1].get_fuel(), 0.0)
	_check("oil barrel generated oil tagged", ring_board[1][1].get_oil_barrel_owner(), Vector2i(2, 2))
	var owner_tile := TileModel.new()
	owner_tile.set_obstacletype("oil")
	owner_tile.set_oil_barrel_owner(Vector2i(2, 2))
	_check("oil barrel owner readable", owner_tile.is_oil_barrel_generated(), true)
	owner_tile.set_obstacletype("none")
	_check("oil barrel owner clears with oil", owner_tile.is_oil_barrel_generated(), false)

	# Moving/removing a barrel cleans only its own generated oil;
	# oil lines and other barrels' oil are preserved.
	var cleanup_board := _new_board(9)
	cleanup_board[1][1].set_hazardtype("oil_barrel")
	cleanup_board[5][5].set_hazardtype("oil_barrel")
	cleanup_board[3][3].set_obstacletype("oil")
	cleanup_board[3][3].set_oil_fuel(25.0)
	ctrl.track_hazard_count(cleanup_board, 9)
	_check("barrel tag owner A", cleanup_board[0][0].get_oil_barrel_owner(), Vector2i(1, 1))
	_check("barrel tag owner B", cleanup_board[4][4].get_oil_barrel_owner(), Vector2i(5, 5))
	_check("line oil stays untagged", cleanup_board[3][3].is_oil_barrel_generated(), false)
	cleanup_board[1][1].set_hazardtype("none")
	ctrl.track_hazard_count(cleanup_board, 9)
	_check("removed barrel clears its oil", cleanup_board[0][0].is_oil(), false)
	_check("removed barrel clears full ring", cleanup_board[2][2].is_oil(), false)
	_check("removed barrel keeps other barrel oil", cleanup_board[4][4].is_oil(), true)
	_check("removed barrel keeps other barrel tag", cleanup_board[4][4].get_oil_barrel_owner(), Vector2i(5, 5))
	_check("removed barrel keeps line oil", cleanup_board[3][3].is_oil(), true)
	_check("removed barrel keeps line fuel", cleanup_board[3][3].get_oil_fuel(), 25.0)
	cleanup_board[1][7].set_hazardtype("oil_barrel")
	ctrl.track_hazard_count(cleanup_board, 9)
	_check("moved barrel paints new ring", cleanup_board[0][6].is_oil() and cleanup_board[2][8].is_oil(), true)
	_check("moved barrel claims new ring", cleanup_board[0][6].get_oil_barrel_owner(), Vector2i(1, 7))
	_check("moved barrel old ring stays clear", cleanup_board[0][0].is_oil(), false)
	cleanup_board[5][5].set_hazardtype("none")
	ctrl.generate_hazards(cleanup_board, 0, 10, 9)
	_check("generate_hazards clears removed barrel oil", cleanup_board[4][4].is_oil(), false)
	_check("generate_hazards keeps existing barrel oil", cleanup_board[0][6].is_oil(), true)
	_check("generate_hazards keeps line oil", cleanup_board[3][3].is_oil(), true)

	# Radius respects height and never overwrites existing content/fuel.
	var blocked_board := _new_board(5)
	blocked_board[2][2].set_hazardtype("oil_barrel")
	blocked_board[2][2].set_tileheight(1)
	blocked_board[3][2].set_tileheight(2)
	blocked_board[1][1].set_obstacletype("natural")
	blocked_board[2][1].set_start(true)
	blocked_board[1][2].set_hazardtype("mine")
	blocked_board[3][3].set_obstacletype("oil")
	blocked_board[3][3].set_oil_fuel(50.0)
	ctrl.track_hazard_count(blocked_board, 5)
	_check("oil barrel skips higher tile", blocked_board[3][2].is_oil(), false)
	_check("oil barrel preserves obstacle", blocked_board[1][1].get_obstacletype(), "natural")
	_check("oil barrel preserves start", blocked_board[2][1].is_start() and not blocked_board[2][1].is_oil(), true)
	_check("oil barrel preserves hazard", blocked_board[1][2].get_hazardtype() == "mine" and not blocked_board[1][2].is_oil(), true)
	_check("oil barrel keeps existing oil fuel", blocked_board[3][3].get_fuel(), 50.0)
	_check("oil barrel spreads to free lower tile", blocked_board[2][3].is_oil(), true)

	# Generating the hazard applies the 3x3 oil radius around its tile.
	var gen_ctrl := BoardController.new(null)
	gen_ctrl.set_zone("scrapland")
	gen_ctrl.hazard_types = [BoardController.get_hazard_definition("oil_barrel")]
	var generated_ok: bool = false
	for gen_seed in range(1, 100):
		gen_ctrl.set_seed(gen_seed)
		var gen_board := _new_board(9)
		gen_ctrl.generate_hazards(gen_board, 1, 10, 9)
		for gx in range(1, 8):
			for gy in range(1, 8):
				if gen_board[gx][gy].get_hazardtype() != "oil_barrel":
					continue
				var ring_ok: bool = true
				for dx in range(-1, 2):
					for dy in range(-1, 2):
						if dx == 0 and dy == 0:
							continue
						if not gen_board[gx + dx][gy + dy].is_oil():
							ring_ok = false
				if ring_ok:
					generated_ok = true
		if generated_ok:
			break
	_check("generated oil barrel paints 3x3 oil", generated_ok, true)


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
	character.set_limit_hp(10)
	character.set_limit_ap(10)
	character.set_limit_sp(10)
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
	_check("mine ap destroyed", tile.get_hazardtype(), "none")

	tile.set_hazardtype("mine")
	player.set_ap(0)
	ctrl.verify_tile(board)
	_check("mine kills hp", player.get_hp(), 0)
	_check("mine kills alive", player.is_alive(), false)
	_check("mine triggers game over", fake.game_over_calls, 1)
	_check("mine death destroyed", tile.get_hazardtype(), "none")

	# Mine destruction recalculates hazard counts (no ghost numbers).
	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	board[1][1].set_hazardtype("mine")
	board[3][1].set_hazardtype("cactus")
	board[2][1].set_hazardcount(2)
	player.set_ap(1)
	ctrl.verify_tile(board)
	_check("mine ap destroys with hazardcount recalc", board[1][1].get_hazardtype(), "none")
	_check("mine ap hazardcount keeps remaining cactus", board[2][1].get_hazardcount(), 1)

	# Mine with SP: strips all SP and leaves 1 HP (survives).
	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	fake = scenario[3]
	board[1][1].set_hazardtype("mine")
	board[2][1].set_hazardcount(1)
	player.set_sp(3)
	ctrl.verify_tile(board)
	_check("mine sp survives", player.is_alive(), true)
	_check("mine sp drained", player.get_sp(), 0)
	_check("mine sp leaves 1 hp", player.get_hp(), 1)
	_check("mine sp no game over", fake.game_over_calls, 0)
	_check("mine sp destroyed", board[1][1].get_hazardtype(), "none")
	_check("mine sp recalculates neighbor hazardcount", board[2][1].get_hazardcount(), 0)

	# Mine at 1 HP: SP does not save the character.
	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	fake = scenario[3]
	board[1][1].set_hazardtype("mine")
	player.set_hp(1)
	player.set_sp(3)
	ctrl.verify_tile(board)
	_check("mine at 1 hp dies", player.is_alive(), false)
	_check("mine at 1 hp game over", fake.game_over_calls, 1)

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
	_check("chef marked mine remains", tile.get_hazardtype(), "mine")
	_check("chef marked mine stays marked", tile.is_marked(), true)
	_check("chef marked mine stays unhideable", tile.is_unhideable(), true)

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

	# SP absorbs normal damage before HP.
	player.set_hp(10)
	player.set_sp(2)
	ctrl.verify_tile(board)
	_check("cactus sp absorbs", player.get_hp(), 10)
	_check("cactus sp spent", player.get_sp(), 1)
	_check("cactus sp no damage_taken", player.get_damage_taken(), 1)

	player.inventory.append("protection")
	tile.set_marked(true)
	ctrl.verify_tile(board)
	_check("protection ignores marked cactus", player.get_hp(), 10)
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
	player.set_sp(0)
	player.set_force(0)
	ctrl.set_character_pals(3)
	ctrl.deliver_pal(board)
	# Two pals at full HP: each heal becomes +1 SP instead.
	_check("mommy delivery ap", player.get_ap(), 0)
	_check("mommy delivery hp", player.get_hp(), 10)
	_check("mommy delivery sp", player.get_sp(), 2)
	_check("mommy delivery force", player.get_force(), 2)
	_check("mommy delivery remaining", ctrl.get_remaining_pals(), 1)

	# Below max HP: each pal heals +1 HP instead of SP.
	scenario = _make_scenario(spawned)
	board = scenario[0]
	player = scenario[1]
	ctrl = scenario[2]
	board[1][1].set_start(true)
	player.set_ability_id(3)
	player.set_hp(5)
	player.set_sp(0)
	player.set_rescued(1)
	player.set_force(0)
	ctrl.set_character_pals(2)
	ctrl.deliver_pal(board)
	_check("mommy heal hp", player.get_hp(), 6)
	_check("mommy heal no sp", player.get_sp(), 0)
	_check("mommy heal force", player.get_force(), 1)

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
