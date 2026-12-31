# ==============================================================
# ===================== CHARACTER MODEL ========================
# ==============================================================
# Manages the state and properties of the player character.

class_name CharacterModel
extends RefCounted

# ========== INJECTED DEPENDENCIES ==========
var _game_manager = null       # GameManager
var _save_manager = null       # SaveManager

# ========== POSITION COORDINATES ==========
var pos_x: int = 0             # X coordinate on game grid
var pos_y: int = 0             # Y coordinate on game grid

# ========== BASE STATS ==========
var hp: int = 0                # Health points
var ap: int = 0                # Armor points
var sp: int = 0                # Soft points
var limithp: int = 0           # Maximun Health points
var limitap: int = 0           # Maximum Armor points
var limitsp: int = 0           # Maximum Soft points
var flags: int = 0             # Available flag count
var inventory: Array = []      # Array of inventory items (Keychain IDs)
var max_inventory_size: int = 5
var force: int = 0             # Force/power stat
var ability_id: int = 0        # Active ability identifier
var vision: int = 0            # Vision range (tiles visible)
var damage_flash: bool = false # Damage flash property

# ========== STATUS TRACKING ==========
var alive: bool = true         # Alive status flag
var criticized: bool = false   # Nest effect
var criticker_goal: int = 0
var criticker_progress: int = 0
var damage_taken: int = 0      # Damage tracker
var regen: bool = false        # Health regeneration flag
var rescued: int = 0           # Currently rescued count (current mission)
var total_rescued: int = 0     # Total rescued across all missions
var dead_pals: int = 0         # Dead pals across all missions
var failed_flags: int = 0      # Failed flag attempts
var failed_jump_flags: int = 0 # Failed jump flag attempts

# ========== CHARACTER IDENTITY ==========
var type: String = "none"      # Character type identifier

# ========== ACTIVE EFFECTS ==========
# One dictionary per active status effect, in display order:
#   {"id": String, "duration": float, "time_left": float, "amount": int}
# `duration` / `time_left` are 0 for effects without a timer (tired);
# `amount` carries the effect's own value when it has one (frozen %,
# stucked turns). A repeated add refreshes the timer instead of
# stacking a second copy. `burned` is turn-based: its `time_left` is
# decremented once per player turn, not by `tick_effects(delta)`.
var effects: Array = []

# Broken hearts from bleeding: each one removes 1 heart from the
# original limit HP for the level. `limithp` keeps the original value
# so a future cure can restore them; the effective limit is
# `limithp - broken_hp` (plus passives). Healing methods use that
# effective limit, so broken hearts cannot be healed by keychains or
# Mommy deliveries.
var broken_hp: int = 0

# Poison damage tick accumulator (seconds towards the next 5s tick).
var _poison_tick_accum: float = 0.0

# Frozen thaw accumulator (seconds of heat exposure towards -5%).
var _frozen_heat_accum: float = 0.0

const POISON_DURATION: float = 20.0
const POISON_TICK_INTERVAL: float = 5.0
const FROZEN_MAX: int = 100
const FROZEN_HEAT_DECAY_PER_SECOND: float = 5.0
const BURNED_TURNS: int = 3
const FUELED_DURATION: float = 60.0
# Timed effects whose `time_left` advances by turns, not real seconds.
const TURN_BASED_EFFECTS: Array[String] = ["burned"]
# Real-time effects whose clock is owned by a controller which syncs
# `time_left` every tick (so the HUD wedge stays authoritative and
# environment pauses freeze both model and controller timers).
const CONTROLLER_TIMED_EFFECTS: Array[String] = ["blame", "smoker", "oxygen", "blinded", "fueled"]

# ========== KEYCHAIN USAGE TRACKING ==========
# Dictionary<KeychainID: String, Array[int]] with one remaining-uses
# entry per equipped copy, in inventory order. Duplicate copies are
# independent: depleting one only removes that copy, and the next copy
# keeps its own charges. Old int values are migrated on load.
var keychain_uses: Dictionary = {}

# A keychain can be equipped at most twice. The second copy adds extra
# charges but never duplicates a passive effect (all passives are read
# with has_keychain(), which is a boolean).
const MAX_KEYCHAIN_COPIES: int = 2


# ======================= SETUP =======================
# Injects external managers so the model can save state without owning them.
func setup(game_manager = null, save_manager = null) -> void:
	_game_manager = game_manager
	_save_manager = save_manager


# ======================= POSITION =======================

func get_pos_x() -> int:
	return pos_x

func set_pos_x(v: int) -> void:
	pos_x = v

func get_pos_y() -> int:
	return pos_y

func set_pos_y(v: int) -> void:
	pos_y = v


# ======================= HEALTH POINTS (HP) =======================

func get_hp() -> int:
	return hp

func set_hp(v: int) -> void:
	# While poisoned, any healed HP is removed again: block increases.
	if has_effect("poisoned") and v > hp:
		return
	hp = v
	_clamp_hp()

func increment_hp(v: int) -> void:
	# While poisoned, any healed HP is removed again.
	if v > 0 and has_effect("poisoned"):
		return
	hp += v
	_clamp_hp()

func decrement_hp(v: int) -> void:
	hp -= v

# Caps only apply when one was designated (limit > 0). A bare model
# (tests, tooling) keeps the old uncapped behaviour. The effective cap
# includes passive keychains (Trifecta).
func _clamp_hp() -> void:
	if limithp <= 0:
		return
	var cap: int = get_limit_hp()
	if hp > cap:
		hp = cap


# ======================= ARMOR POINTS (AP) =======================

func get_ap() -> int:
	return ap

func set_ap(v: int) -> void:
	ap = v
	_clamp_ap()

func increment_ap(v: int) -> void:
	ap += v
	_clamp_ap()

func decrement_ap(v: int) -> void:
	ap -= v

func _clamp_ap() -> void:
	if limitap <= 0:
		return
	var cap: int = get_limit_ap()
	if ap > cap:
		ap = cap


# ======================= SOFT POINTS (SP) =======================

func get_sp() -> int:
	return sp

func set_sp(v: int) -> void:
	sp = v
	_clamp_sp()

func increment_sp(v: int) -> void:
	sp += v
	_clamp_sp()

func decrement_sp(v: int) -> void:
	sp -= v

func _clamp_sp() -> void:
	if limitsp <= 0:
		return
	var cap: int = get_limit_sp()
	if sp > cap:
		sp = cap

# ======================= LIMIT HEALTH POINTS (HP) =======================

# Trifecta is a passive +1 to every limit while equipped. It is
# computed on read (like Glassy's vision) instead of mutating the
# stored values, so equipping it mid-level is immediate and it can
# never be applied twice by a level rebuild.
func get_limit_hp() -> int:
	var base: int = maxi(limithp - broken_hp, 0)
	return base + (1 if has_keychain("trifecta") else 0)


# Original max HP for percentage calculations (e.g. Ignorance's 60%
# heal): includes passive bonuses but ignores broken hearts.
func get_original_limit_hp() -> int:
	return maxi(limithp, 0) + (1 if has_keychain("trifecta") else 0)

func set_limit_hp(v: int) -> void:
	limithp = maxi(v, 0)
	# A limit cannot be lowered below the hearts already broken.
	if broken_hp > limithp:
		broken_hp = limithp
	_clamp_hp()

func increment_limit_hp(v: int) -> void:
	set_limit_hp(limithp + v)

func decrement_limit_hp(v: int) -> void:
	set_limit_hp(limithp - v)


# ======================= BROKEN HEARTS / BLEEDING =======================

# Broken hearts are stored apart from `limithp`: the original limit
# stays intact so a later cure can restore them. The HUD shows
# `get_limit_hp() + get_broken_hp()` slots, with the deepest ones as
# broken hearts.
func get_broken_hp() -> int:
	return broken_hp

func set_broken_hp(v: int) -> void:
	broken_hp = clampi(v, 0, maxi(limithp, 0))
	_clamp_hp()

# Backwards-compatible aliases for callers that talk about hearts.
func get_broken_hearts() -> int:
	return get_broken_hp()

func set_broken_hearts(v: int) -> void:
	set_broken_hp(v)

# Bleeding breaks one heart: it lowers the effective limit HP for the
# level without touching the original limit. The `bleeding` effect
# keeps the total broken count as its amount.
# The last heart is never broken so the player always has 1 HP slot.
func apply_bleeding() -> bool:
	if limithp <= 0 or get_limit_hp() <= 1 or broken_hp >= limithp:
		return false
	broken_hp += 1
	_clamp_hp()
	add_effect("bleeding", 0.0, broken_hp)
	return true

# Applies poison for `duration` seconds (refreshes if already active).
func apply_poisoned(duration: float = POISON_DURATION) -> void:
	add_effect("poisoned", duration)

# Applies the mosquito Blamer's timed accusation. BlamerController owns
# the real-time clock and syncs `time_left` on every tick.
func apply_blame(duration: float = 30.0) -> void:
	add_effect("blame", duration)

func is_blamed() -> bool:
	return has_effect("blame")

# Applies the Scrap Nest smoker's timed attachment. SmokerController owns
# the real-time patience clock and syncs `time_left` on every tick.
func apply_smoker(duration: float = 20.0) -> void:
	add_effect("smoker", duration)

func is_smoker() -> bool:
	return has_effect("smoker")

# Applies the Heavy Pipe oxygen clock. HeavySmokeController owns the
# real-time drain/refill and syncs `time_left` on every tick.
func apply_oxygen(duration: float = 10.0) -> void:
	add_effect("oxygen", duration)

# Applies the Heavy Smoke blindness effect (untimed HUD icon; the
# fullscreen smoke shader is driven by HeavySmokeController).
func apply_blinded() -> void:
	add_effect("blinded", 0.0)

func is_blinded() -> bool:
	return has_effect("blinded")

# Oil soaked into the character: flammable for 60 seconds. OilController
# owns the real-time clock (with the Heavy Smoke 1.5x drain and the
# Heavy Hotsmoke/adjacent-oil consumption rules).
func apply_fueled(duration: float = FUELED_DURATION) -> void:
	add_effect("fueled", duration)

func is_fueled() -> bool:
	return has_effect("fueled")


# ======================= FROZEN =======================

# Frozen builds up by percentage in the `frozen` effect's `amount`
# (0-100). It never expires on its own; only heat removes it.
func get_frozen_percent() -> int:
	if not has_effect("frozen"):
		return 0
	return clampi(int(get_effect("frozen").get("amount", 0)), 0, FROZEN_MAX)


func is_frozen() -> bool:
	return get_frozen_percent() >= FROZEN_MAX


# Adds frozen buildup. Returns true when this hit newly reaches 100%.
func add_frozen(amount: int) -> bool:
	if amount <= 0:
		return false
	var was_frozen: bool = is_frozen()
	var value: int = clampi(get_frozen_percent() + amount, 0, FROZEN_MAX)
	add_effect("frozen", 0.0, value)
	_cancel_burned_if_frozen()
	return not was_frozen and value >= FROZEN_MAX


func set_frozen_percent(percent: int) -> void:
	var value: int = clampi(percent, 0, FROZEN_MAX)
	if value <= 0:
		if has_effect("frozen"):
			remove_effect("frozen")
		_frozen_heat_accum = 0.0
	else:
		add_effect("frozen", 0.0, value)
		_cancel_burned_if_frozen()


func reduce_frozen(amount: int) -> void:
	if amount <= 0:
		return
	set_frozen_percent(get_frozen_percent() - amount)


# Any frozen buildup (>= 1%) immediately ends burned.
func _cancel_burned_if_frozen() -> bool:
	if not has_effect("burned"):
		return false
	if get_frozen_percent() < 1:
		return false
	return remove_effect("burned")


# Applies/refreshes burned for `turns` player turns. Frozen >= 1% ends
# it immediately, so it is not applied while the meter is active.
func apply_burned(turns: int = BURNED_TURNS) -> bool:
	if turns <= 0:
		return false
	if get_frozen_percent() >= 1:
		remove_effect("burned")
		return false
	add_effect("burned", float(turns), turns)
	return true


# Advances turn-based effects by one player turn. Called by GameRules
# after the turn's movement/tile effects have resolved (and by the
# stucked turn path). Burned loses one of its 3 turns and is removed
# when its counter reaches zero.
func advance_turn_effects() -> void:
	if not has_effect("burned"):
		return
	if get_frozen_percent() >= 1:
		remove_effect("burned")
		return
	var effect: Dictionary = get_effect("burned")
	var left: float = float(effect.get("time_left", 0.0)) - 1.0
	if left <= 0.0:
		remove_effect("burned")
		return
	effect["time_left"] = left
	effect["amount"] = int(ceil(left))


# Thaws 5% per second while the player is near a heat source. Frozen
# stays indefinitely when there is no heat nearby.
func tick_frozen_heat(delta: float, near_heat: bool) -> bool:
	if not has_effect("frozen") or not near_heat or delta <= 0.0:
		_frozen_heat_accum = 0.0
		return false
	_frozen_heat_accum += delta
	var changed: bool = false
	while _frozen_heat_accum >= 1.0 and has_effect("frozen"):
		_frozen_heat_accum -= 1.0
		var before: int = get_frozen_percent()
		var after: int = maxi(before - int(FROZEN_HEAT_DECAY_PER_SECOND), 0)
		set_frozen_percent(after)
		if after != before:
			changed = true
	if not has_effect("frozen"):
		_frozen_heat_accum = 0.0
	return changed

# ======================= LIMIT ARMOR POINTS (AP) =======================

func get_limit_ap() -> int:
	return limitap + (1 if has_keychain("trifecta") else 0)

func set_limit_ap(v: int) -> void:
	limitap = maxi(v, 0)
	_clamp_ap()

func increment_limit_ap(v: int) -> void:
	set_limit_ap(limitap + v)

func decrement_limit_ap(v: int) -> void:
	set_limit_ap(limitap - v)

# ======================= LIMIT SOFT POINTS (SP) =======================

func get_limit_sp() -> int:
	return limitsp + (1 if has_keychain("trifecta") else 0)

func set_limit_sp(v: int) -> void:
	limitsp = maxi(v, 0)
	_clamp_sp()

func increment_limit_sp(v: int) -> void:
	set_limit_sp(limitsp + v)

func decrement_limit_sp(v: int) -> void:
	set_limit_sp(limitsp - v)


# ======================= FLAGS =======================

func get_flags() -> int:
	return flags

func set_flags(v: int) -> void:
	flags = v

func increment_flags(v: int = 1) -> void:
	flags += v

func decrement_flags() -> void:
	flags -= 1


# ======================= FAILED FLAGS =======================

func get_failed_flags() -> int:
	return failed_flags

func set_failed_flags(v: int) -> void:
	failed_flags = v

func increment_failed_flags(v: int) -> void:
	failed_flags += v

func reset_failed_flags() -> void:
	failed_flags = 0


# ======================= FAILED JUMP FLAGS =======================

func get_failed_jump_flags() -> int:
	return failed_jump_flags

func set_failed_jump_flags(v: int) -> void:
	failed_jump_flags = v

func increment_jump_failed_flags(v: int) -> void:
	failed_jump_flags += v

func reset_jump_failed_flags() -> void:
	failed_jump_flags = 0


# ======================= INVENTORY =======================

func set_inventory_size(size: int) -> void:
	max_inventory_size = size

func get_inventory_size() -> int:
	return inventory.size()

func get_max_inventory_size() -> int:
	return max_inventory_size if max_inventory_size > 0 else 5

func has_keychain(id: String) -> bool:
	return inventory.has(id)


# ======================= FORCE =======================

func get_force() -> int:
	return force + (1 if has_keychain("trifecta") else 0)


# Force without passive keychain bonuses, for snapshots (Reversion).
func get_base_force() -> int:
	return force

func set_force(v: int) -> void:
	force = v

func increment_force(v: int) -> void:
	force += v

func decrement_force(v: int) -> void:
	force -= v


# ======================= ABILITY =======================

func get_ability_id() -> int:
	return ability_id

func set_ability_id(v: int) -> void:
	ability_id = v


# ======================= VISION =======================

# Base range plus passive keychain bonuses. Glassy and Trifecta are
# always-on while equipped, so the bonuses live here instead of
# touching the stored value (increment/decrement) on equip/unequip.
func get_vision() -> int:
	var bonus: int = 0
	if has_keychain("glassy"):
		bonus += 1
	if has_keychain("trifecta"):
		bonus += 1
	return vision + bonus

func set_vision(v: int) -> void:
	vision = v

func increment_vision(v: int) -> void:
	vision += v

func decrement_vision(v: int) -> void:
	vision -= v


# Re-clamps current HP/AP/SP after the equipped keychains change (e.g.
# trashing Trifecta drops every cap by 1).
func normalize_limits() -> void:
	_clamp_hp()
	_clamp_ap()
	_clamp_sp()


# ======================= ALIVE STATUS =======================

func is_alive() -> bool:
	return alive

func set_alive(v: bool) -> void:
	alive = v


# ======================= DAMAGE FLASH =======================

func is_damage_flash() -> bool:
	return damage_flash

func set_damage_flash(v: bool) -> void:
	damage_flash = v


# ======================= ACTIVE EFFECTS =======================

func get_effects() -> Array:
	return effects


func set_effects(value: Array) -> void:
	effects = value.duplicate(true)
	_poison_tick_accum = 0.0
	_cancel_burned_if_frozen()


func has_effect(effect_id: String) -> bool:
	for effect in effects:
		if effect.get("id", "") == effect_id:
			return true
	return false


# Returns the effect entry or an empty dictionary.
func get_effect(effect_id: String) -> Dictionary:
	for effect in effects:
		if effect.get("id", "") == effect_id:
			return effect
	return {}


func get_effect_time(effect_id: String) -> float:
	return float(get_effect(effect_id).get("time_left", 0.0))


# Adds an effect, or refreshes its timer/value when it is already
# active (never stacks a second copy). A duration of 0 means the
# effect has no clock.
func add_effect(effect_id: String, duration: float = 0.0, amount: int = 0) -> void:
	if effect_id == "":
		return
	var safe_duration: float = maxf(duration, 0.0)
	if effect_id == "poisoned":
		_poison_tick_accum = 0.0
	for effect in effects:
		if effect.get("id", "") == effect_id:
			if safe_duration > 0.0:
				effect["duration"] = safe_duration
				effect["time_left"] = safe_duration
			if amount != 0:
				effect["amount"] = amount
			return
	effects.append({
		"id": effect_id,
		"duration": safe_duration,
		"time_left": safe_duration,
		"amount": amount,
	})


func set_effect_time(effect_id: String, time_left: float) -> void:
	var effect: Dictionary = get_effect(effect_id)
	if effect.is_empty():
		return
	effect["time_left"] = maxf(time_left, 0.0)


func remove_effect(effect_id: String) -> bool:
	for i in range(effects.size()):
		if effects[i].get("id", "") == effect_id:
			if effect_id == "poisoned":
				_poison_tick_accum = 0.0
			elif effect_id == "frozen":
				_frozen_heat_accum = 0.0
			effects.remove_at(i)
			return true
	return false


func clear_effects() -> void:
	effects.clear()
	_poison_tick_accum = 0.0
	_frozen_heat_accum = 0.0


# Advances every timed effect. Effects without a clock (tired) stay
# until their owner removes them. Poison also removes 1 HP every 5s
# while it lasts (never below 1 HP). Returns true when an effect expired.
func tick_effects(delta: float) -> bool:
	var changed: bool = false

	# Burned ends immediately if frozen buildup appears.
	if _cancel_burned_if_frozen():
		changed = true

	# Poison damage ticks (must run before expiry removes the effect).
	if delta > 0.0 and has_effect("poisoned"):
		var time_left_before: float = get_effect_time("poisoned")
		var active_delta: float = delta
		if float(get_effect("poisoned").get("duration", 0.0)) > 0.0:
			active_delta = minf(delta, maxf(time_left_before, 0.0))
		_poison_tick_accum += active_delta
		while _poison_tick_accum >= POISON_TICK_INTERVAL:
			_poison_tick_accum -= POISON_TICK_INTERVAL
			if hp > 1:
				hp -= 1

	for i in range(effects.size() - 1, -1, -1):
		var effect: Dictionary = effects[i]
		if float(effect.get("duration", 0.0)) <= 0.0:
			continue
		if str(effect.get("id", "")) in TURN_BASED_EFFECTS:
			continue
		if str(effect.get("id", "")) in CONTROLLER_TIMED_EFFECTS:
			continue
		var left: float = float(effect.get("time_left", 0.0)) - delta
		if left <= 0.0:
			if effect.get("id", "") == "poisoned":
				_poison_tick_accum = 0.0
			effects.remove_at(i)
			changed = true
		else:
			effect["time_left"] = left
	return changed


# ======================= CRITICIZED STATUS =======================

func is_criticized() -> bool:
	return criticized

func set_criticized(v: bool) -> void:
	criticized = v

func get_criticker_goal() -> int:
	return criticker_goal

func set_criticker_goal(v: int) -> void:
	criticker_goal = v

func get_criticker_progress() -> int:
	return criticker_progress

func set_criticker_progress(v: int) -> void:
	criticker_progress = v

func increment_criticker_progress() -> void:
	criticker_progress += 1


# ======================= DAMAGE TRACKER =======================

func get_damage_taken() -> int:
	return damage_taken

func set_damage_taken(v: int) -> void:
	damage_taken = v

func increment_damage_taken(v: int) -> void:
	damage_taken += v

func reset_damage_taken() -> void:
	damage_taken = 0


# ======================= REGENERATION =======================

func is_regen() -> bool:
	return regen

func set_regen(v: bool) -> void:
	regen = v


# ======================= RESCUED COUNT =======================

func get_rescued() -> int:
	return rescued

func set_rescued(v: int) -> void:
	rescued = v

func increment_rescue() -> void:
	rescued += 1

func decrement_rescue(v: int) -> void:
	rescued -= v

func get_total_rescued() -> int:
	return total_rescued

func increment_total_rescued(v: int) -> void:
	total_rescued += v

func get_dead_pals() -> int:
	return dead_pals

func set_dead_pals(v: int) -> void:
	dead_pals = v

func increment_dead_pals() -> void:
	dead_pals += 1

func reset_dead_pals() -> void:
	dead_pals = 0


# ======================= CHARACTER TYPE =======================

func get_type() -> String:
	return type

func set_type(v: String) -> void:
	type = v


# ======================= KEYCHAIN USAGE =======================

# Number of equipped copies of a keychain (0, 1 or 2).
func get_keychain_copy_count(id: String) -> int:
	return inventory.count(id)


# True while another copy of the same keychain can be equipped.
func can_equip_keychain(id: String) -> bool:
	return id != "" and get_keychain_copy_count(id) < MAX_KEYCHAIN_COPIES


# Adds one copy of a keychain with fresh uses. Refuses duplicates over
# the cap and a full inventory. Returns true when the copy was added.
func add_keychain(id: String, max_uses: int = -1) -> bool:
	if not can_equip_keychain(id):
		return false
	if inventory.size() >= get_max_inventory_size():
		return false

	inventory.append(id)

	if KeychainConfig.has_uses(id):
		if max_uses < 0:
			max_uses = KeychainConfig.get_max_uses(id)
		var uses: Array = _uses_array(id)
		uses.append(max_uses)
		keychain_uses[id] = uses
	return true


# Removes one equipped copy. For limited-use keychains the most depleted
# copy is dropped first, so a swap or a Blessing never throws away the
# copy with the most charges left.
func remove_keychain_copy(id: String) -> bool:
	if not inventory.has(id):
		return false

	var uses: Array = _uses_array(id)
	if uses.is_empty():
		inventory.erase(id)
		return true

	var index: int = 0
	for i in range(uses.size()):
		if int(uses[i]) < int(uses[index]):
			index = i
	uses.remove_at(index)
	inventory.erase(id)

	if uses.is_empty():
		keychain_uses.erase(id)
	else:
		keychain_uses[id] = uses
	return true


# Normalizes the uses dictionary against the inventory: drops stale ids
# and turns legacy int values into one-entry arrays.
func sync_keychain_uses() -> void:
	for id in keychain_uses.keys().duplicate():
		if not inventory.has(id) or not KeychainConfig.has_uses(id):
			keychain_uses.erase(id)

	for id in inventory:
		if not KeychainConfig.has_uses(id):
			continue
		if not keychain_uses.has(id):
			var fresh: Array = []
			for _i in range(get_keychain_copy_count(id)):
				fresh.append(KeychainConfig.get_max_uses(id))
			keychain_uses[id] = fresh
		else:
			keychain_uses[id] = _uses_array(id)


# Initialize a keychain with max uses. Applies to every equipped copy,
# so tests and fresh pickups start with full charges.
# Only initializes if the keychain exists in inventory.
func init_keychain_uses(id: String, max_uses: int) -> bool:
	if not inventory.has(id):
		return false

	var uses: Array = []
	for _i in range(get_keychain_copy_count(id)):
		uses.append(max_uses)
	keychain_uses[id] = uses
	return true


# Get remaining uses of the active copy. With duplicates the first copy
# that still has charges is active; if every copy is empty (Pact) the
# first depleted copy is reported as 0.
func get_keychain_uses(id: String) -> int:
	var uses: Array = _uses_array(id)
	if uses.is_empty():
		return 0
	for value in uses:
		if int(value) > 0:
			return int(value)
	return int(uses[0])


# Check if keychain has uses left on any copy.
func has_keychain_uses(id: String) -> bool:
	return get_keychain_uses(id) > 0


# Check if keychain is active (has uses left, or is a passive keychain).
func is_keychain_active(id: String) -> bool:
	# If it's not in inventory, it's not active
	if not inventory.has(id):
		return false
	# If it has uses tracked, check if any copy > 0. Pact keeps depleted
	# keychains usable, so they still count as active.
	if keychain_uses.has(id):
		if has_keychain("pact"):
			return true
		for value in _uses_array(id):
			if int(value) > 0:
				return true
		return false
	# No uses tracked = always active (passive keychain)
	return true


# True when the keychain can be used right now: it is equipped and
# either still has charges or Pact will pay the use with HP.
func can_use_keychain(id: String) -> bool:
	if not inventory.has(id):
		return false
	if not keychain_uses.has(id):
		return true
	if has_keychain("pact"):
		return true
	for value in _uses_array(id):
		if int(value) > 0:
			return true
	return false


# Sets the remaining uses of the active copy (Reversion restores the
# snapshot's value after spending the rewind itself).
func set_active_keychain_uses(id: String, uses: int) -> void:
	if not inventory.has(id):
		return
	var values: Array = _uses_array(id)
	if values.is_empty():
		return
	var index: int = 0
	for i in range(values.size()):
		if int(values[i]) > 0:
			index = i
			break
	values[index] = maxi(0, uses)
	keychain_uses[id] = values


# Returns a normalized uses array (one entry per equipped copy).
# A keychain with no tracking entry returns [] (0 uses): limited-use
# keychains are initialized by add_keychain()/sync_keychain_uses().
# Legacy saves stored a single int per id; missing copies are padded
# with the keychain's max uses so a loaded duplicate is not born empty.
func _uses_array(id: String) -> Array:
	var count: int = get_keychain_copy_count(id)
	if not keychain_uses.has(id):
		return []

	var raw = keychain_uses.get(id, [])
	var uses: Array = []

	if raw is Array:
		for value in raw:
			uses.append(int(value))
	elif raw is int or raw is float:
		uses.append(int(raw))

	var default_uses: int = KeychainConfig.get_max_uses(id) if KeychainConfig.has_uses(id) else 0
	while uses.size() < count:
		uses.append(default_uses)
	if uses.size() > count:
		uses.resize(count)
	return uses


# ===== SAFEKEEPING =====
# Chance that Safekeeping (+ Fortune) saves a keychain use. 0 when the
# player does not own Safekeeping.
func get_safekeeping_chance() -> float:
	if not has_keychain("safekeeping"):
		return 0.0
	return 0.40 if has_keychain("fortune") else 0.20


# Rolls Safekeeping for one use. True means the use is not spent.
# Pact uses this for the HP payment: if the use is saved, it is free.
func safekeeping_saves_use() -> bool:
	var chance := get_safekeeping_chance()
	return chance > 0.0 and randf() <= chance


# Use one charge of a keychain. Returns true if a use was consumed.
# Safekeeping (+ Fortune) can save the charge with a % chance.
# Only the active copy is depleted; when it hits 0 without Pact just
# that copy is removed and the next copy becomes active with its own
# remaining uses.
func use_keychain(id: String) -> bool:
	var uses: Array = _uses_array(id)
	if uses.is_empty():
		return false

	var index: int = -1
	for i in range(uses.size()):
		if int(uses[i]) > 0:
			index = i
			break
	if index == -1:
		return false

	# ===== Safekeeping: Chance to not consume use =====
	if not safekeeping_saves_use():
		uses[index] = int(uses[index]) - 1
		if int(uses[index]) == 0:
			# ===== PACT: keep depleted keychains =====
			# With Pact the keychain stays in the inventory at 0 uses;
			# the next use is paid with 1 HP instead of a charge.
			if has_keychain("pact"):
				DebugLog.info("CHARACTER", "[Pact] %s kept at 0 uses" % id)
			else:
				# Remove only the depleted copy from the inventory.
				uses.remove_at(index)
				inventory.erase(id)

		if uses.is_empty():
			keychain_uses.erase(id)
		else:
			keychain_uses[id] = uses

		save_keychain_uses()
	else:
		DebugLog.info("CHARACTER", "[Safekeeping] Saved a use of %s!" % id)

	return true


# ===== PACT: break every keychain copy sitting at 0 uses =====
# Called by the controller when the player takes direct HP damage.
# The Pact fuel payment is excluded by the controller: paying for a use
# must not immediately break the keychain that was used, and AP/SP
# absorption is not direct damage either.
# Returns how many copies were destroyed. With duplicates, only the
# depleted copies break; copies that still have charges stay equipped.
func break_depleted_keychains() -> int:
	var broken: int = 0
	var broken_ids: Array = []

	for id in keychain_uses.keys().duplicate():
		if not KeychainConfig.has_uses(id) or not inventory.has(id):
			continue

		var kept: Array = []
		var depleted: int = 0
		for value in _uses_array(id):
			if int(value) > 0:
				kept.append(int(value))
			else:
				depleted += 1

		if depleted <= 0:
			continue

		for _i in range(depleted):
			inventory.erase(id)
		broken += depleted
		broken_ids.append(id)

		if kept.is_empty():
			keychain_uses.erase(id)
		else:
			keychain_uses[id] = kept

	if broken > 0:
		DebugLog.info("CHARACTER", "[Pact] Broken depleted keychains: " + str(broken_ids))
		save_keychain_uses()

	return broken


# ===== SAVE KEYCHAIN USES (for Legacy mode) =====
func save_keychain_uses() -> void:
	if _game_manager == null:
		return

	# Only save if in Legacy mode
	var config = _game_manager.get("config")
	if config == null:
		return
	if config.get("mode") != "legacy":
		return

	if _save_manager == null:
		return

	# Save current uses
	_save_manager.set_legacy_keychain_uses(keychain_uses)
	DebugLog.info("CHARACTER", str("[SaveManager] Keychain uses saved after use: ") + str(keychain_uses))
