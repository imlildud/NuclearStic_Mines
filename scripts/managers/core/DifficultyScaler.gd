# ==============================================================
# ===================== DIFFICULTY SCALER ======================
# ==============================================================
# Pure calculation functions for difficulty scaling.
# No UI, no generation logic, no side effects.
#
# All methods are static: call them as `DifficultyScaler.get_board_size(level)`.

class_name DifficultyScaler
extends RefCounted

# ======================= CIRCUITS / DISPLAY =======================

# Pacifist is the only Legacy difficulty with a hard stop. Classic and
# Hardcore keep going into the endless levels after level 120.
const MAX_PACIFIST_LEVEL: int = 100
const FIRST_ENDLESS_LEVEL: int = 120

# Every zone runs the same day cycle: the first 4 levels are day, the
# next 2 are afternoon and the last 4 are night. The Desert 1-9 block
# only has 9 levels, so it ends with 3 night levels (4/2/3).
const DAY_LEVELS: int = 4
const AFTERNOON_LEVELS: int = 2
const ZONE_LENGTH: int = 10

const PHASE_DAY: int = 0
const PHASE_AFTERNOON: int = 1
const PHASE_NIGHT: int = 2

const FILTER_NONE: int = 0
const FILTER_SUNSET: int = 1
const FILTER_NIGHT: int = 2

# The six real biomes, in the order the circuits use them.
const BASE_ZONES: Array = ["desert", "snow", "scrapland", "roots", "glowyland", "ash"]


# Legacy shows a display level (always increasing) while the board is
# built from a smaller logical level. This keeps the UI rewarding and
# the board from growing forever. Daily/Custom never use this.
static func get_logical_level(display_level: int) -> int:
	var d: int = maxi(display_level, 1)
	if d <= 9:
		return d
	if d <= 19:
		return d - 5
	if d <= 29:
		return d - 10
	if d <= 39:
		return d - 15
	if d <= 49:
		return d - 20
	if d <= 59:
		return d - 25
	return maxi(d - 30, 1)


# Circuit 1 is the first six zones (1-59). Circuit 2 starts at 60 and
# also owns the endless levels (120+).
static func get_circuit(display_level: int) -> int:
	return 1 if display_level < 60 else 2


# 0-based position of a display level inside its zone. Zones 10+ are 10
# levels wide and start on a multiple of 10; the first Desert zone is
# 1-9. Endless levels use the position inside their 10-level block, even
# though the biome itself changes every level.
static func get_zone_offset(display_level: int) -> int:
	var d: int = maxi(display_level, 1)
	if d <= 9:
		return d - 1
	if d < FIRST_ENDLESS_LEVEL:
		return d % ZONE_LENGTH
	return (d - FIRST_ENDLESS_LEVEL) % ZONE_LENGTH


# Day phase for a display level: day, afternoon or night.
static func get_day_phase(display_level: int) -> int:
	var offset: int = get_zone_offset(display_level)
	if offset < DAY_LEVELS:
		return PHASE_DAY
	if offset < DAY_LEVELS + AFTERNOON_LEVELS:
		return PHASE_AFTERNOON
	return PHASE_NIGHT


# Fullscreen color filter for the current display level, driven by the
# zone day cycle: day has no filter, afternoon uses the sunset filter and
# night uses the dark-blue one. Daily/Custom ignore this.
static func get_screen_filter(display_level: int) -> int:
	match get_day_phase(display_level):
		PHASE_AFTERNOON:
			return FILTER_SUNSET
		PHASE_NIGHT:
			return FILTER_NIGHT
		_:
			return FILTER_NONE


# ======================= BOARD SIZE =======================

# Returns the board size for a given level.
# Formula: 8 + floor(4 * (level / 5))
static func get_board_size(level: int) -> int:
	var start_size: int = 8
	var step: int = 4
	return start_size + floori(float(step) * (float(level) / 5.0))


# ======================= HAZARD AMOUNT =======================

# Returns the hazard count for a given level.
# Formula: 7 + floor(7 * (level / 5))
static func get_hazard_count(level: int) -> int:
	var start_hazards: int = 7
	var step: int = 7
	return start_hazards + floori(float(step) * (float(level) / 5.0))


# Returns the hazard count for a given board size.
# Formula: 7 + floor((size - 8) / 4) * 7
static func get_hazard_count_by_size(size: int) -> int:
	var base_size: int = 8
	var base_hazards: int = 7
	var step: int = 4
	var hazard_step: int = 7
	var increment: int = floori(float(size - base_size) / float(step)) * hazard_step
	return base_hazards + increment


# ======================= GOAL AMOUNT =======================

# Returns the number of pals to rescue for a given level.
# Formula: 1 + floor(1 * (level / 5))
static func get_pal_count(level: int) -> int:
	var start_pals: int = 1
	var step: int = 1
	return start_pals + floori(float(step) * (float(level) / 5.0))


# ======================= ZONE SELECTION =======================

# Returns the biome for a display level. This is the single source of
# truth for level → zone; PunchcardPanel, PassportRuns, LevelConfigurator
# and GameModeManager all use it.
#
# Circuit 1: 1-9 desert, 10-19 snow, 20-29 scrapland, 30-39 roots,
#            40-49 glowyland, 50-59 ash.
# Circuit 2: 60-69 desert, 70-79 snow, 80-89 scrapland, 90-99 roots,
#            100-109 glowyland, 110-119 ash.
# Endless:   120+ one deterministic random biome per level. `run_id`
#            makes the pick stable for that run: Retry and Continue
#            never change it, but every new level changes the biome.
static func get_zone_by_level(display_level: int, run_id: String = "") -> String:
	var d: int = maxi(display_level, 1)
	if d <= 59:
		if d <= 9:
			return "desert"
		if d <= 19:
			return "snow"
		if d <= 29:
			return "scrapland"
		if d <= 39:
			return "roots"
		if d <= 49:
			return "glowyland"
		return "ash"

	if d <= 119:
		if d <= 69:
			return "desert"
		if d <= 79:
			return "snow"
		if d <= 89:
			return "scrapland"
		if d <= 99:
			return "roots"
		if d <= 109:
			return "glowyland"
		return "ash"

	return _endless_zone(d, run_id)


# ======================= ENDLESS ZONES =======================

# Zone for an endless display level (120+). Each level has its own pick,
# so the biome changes on every Continue from 120 onward.
static func _endless_zone(display_level: int, run_id: String) -> String:
	var index: int = display_level - FIRST_ENDLESS_LEVEL
	return _endless_zone_for_index(index, run_id)


# Deterministic per run + level index. Walks the sequence from 120 so the
# previous level's biome can be excluded from the pool: no two consecutive
# levels ever share a biome, and the same level always picks the same one.
# Iterative (not recursive) so very high endless levels cannot overflow
# the stack.
static func _endless_zone_for_index(index: int, run_id: String) -> String:
	if index < 0:
		# The level before 120 is the fixed Ash block (110-119).
		return "ash"

	var previous: String = "ash"
	var run_key: String = run_id if run_id != "" else "debug"
	for i in range(index + 1):
		var key: String = run_key + ":endless:" + str(i)
		var pool: Array = BASE_ZONES.duplicate()
		pool.erase(previous)
		var pick: int = floori(_stable_random(key) * float(pool.size()))
		previous = str(pool[pick])
	return previous


# Stable float in [0, 1) from a string. Uses the same LCG as the rest of
# the game, so the biome table is reproducible across sessions.
static func _stable_random(text: String) -> float:
	var h: int = 2166136261
	for i in range(text.length()):
		h = (h ^ text.unicode_at(i)) * 16777619
		h = h & 0xFFFFFFFF
	var state: int = h % SeededRandom.MODULUS
	return SeededRandom.to_float(SeededRandom.step(state))


# ======================= SCORE BONUSES =======================

# Returns the score bonus for a given board size.
static func get_size_bonus(size: int) -> int:
	match size:
		8:  return 10
		12: return 30
		16: return 50
		20: return 80
		24: return 100
		_:  return 10


# Returns the score bonus for a given hazard count.
static func get_hazards_bonus(hazards: int) -> int:
	match hazards:
		1:  return 20
		5:  return 50
		8:  return 100
		12: return 150
		20: return 200
		30: return 300
		_:  return 20


# Returns the score bonus for a given obstacle count.
static func get_obstacles_bonus(obstacles: int) -> int:
	match obstacles:
		1:  return 0
		3:  return 20
		5:  return 40
		10: return 60
		15: return 80
		30: return 100
		_:  return 0
