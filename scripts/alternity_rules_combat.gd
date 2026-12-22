class_name AlternityRulesCombat
extends RefCounted
##
## Tactical combat: defence, weapon failures, death, recovery and blasts.
##
## Its own submodule for the same reason equipment and mutations are -- the main
## rules file is already three thousand lines, and this is a coherent body of
## rules that a reader wants to find in one place.
##
## What is deliberately *not* here is anything the engine already does. Degrees
## of success, the step die chain, action check scores, and the whole damage
## pipeline -- armor on primary only, secondary derivation, both overflows --
## live in alternity_rules.gd and are called into rather than restated.
##
## These rules are sourced to the books through a reading assistant rather than
## verified page by page, and every one carries its citation so a later reader
## knows which claims to re-check first.
##

var _parent_ref: WeakRef


func _init(p_parent: RefCounted) -> void:
	_parent_ref = weakref(p_parent)


func _get_parent():
	return _parent_ref.get_ref()


# --- Weapons ---------------------------------------------------------------

## What kind of weapon this is, for the range table.
##
## Range modifiers depend on the weapon, and the weapon tables do not carry that
## classification directly -- but the skill used to fire it is exactly it. A
## weapon fired with Modern Ranged Weapons - pistol is a pistol for the purposes
## of Table P22, and there is nothing else it could be.
##
## Returns "" for anything not fired at range, which is a caller's cue to use the
## melee table instead of asking for a range band.
const RANGE_CLASS_BY_SKILL := {
	31: "pistol",
	32: "rifle",
	33: "smg",
	34: "primitive",
	8: "heavy_direct",
}


func weapon_range_class(skill_id: int) -> String:
	return String(RANGE_CLASS_BY_SKILL.get(skill_id, ""))


func is_ranged_weapon(skill_id: int) -> bool:
	return not weapon_range_class(skill_id).is_empty()


## Split a weapon's type into the two things it means.
##
## The tables write it as one field -- "HI/O", "En/G" -- and it is two facts
## bolted together: which of the target's three armor ratings answers the attack,
## and the weapon's firepower grade for the degradation comparison. Reading it as
## one string is how a weapon ends up compared against the wrong armor.
##
## Returns {impact, firepower} with impact lowercased for IMPACT_KEYS and
## firepower uppercased for FIREPOWER_GRADES.
func split_weapon_type(type_text: String) -> Dictionary:
	var parts := type_text.split("/", false)
	var impact := String(parts[0]).strip_edges().to_lower() if parts.size() > 0 else "hi"
	var firepower := String(parts[1]).strip_edges().to_upper() if parts.size() > 1 else "O"
	if not IMPACT_KEYS.has(impact):
		impact = "hi"
	# The constants live on the rules class rather than on this submodule.
	if not AlternityRulesConstants.FIREPOWER_GRADES.has(firepower):
		firepower = "O"
	return {"impact": impact, "firepower": firepower}


## Split a weapon's damage into its three entries.
##
## The tables write damage as "d4+1w/d4+2w/d4m" -- what an Ordinary, Good and
## Amazing hit each do. The degree of success picks one; it is not a single roll
## scaled afterwards.
##
## Returns {ordinary, good, amazing}. A weapon written with fewer than three
## entries repeats its last, so a caller always has something to roll rather than
## an empty string.
func damage_entries(damage_text: String) -> Dictionary:
	var parts := damage_text.split("/", false)
	if parts.is_empty():
		return {"ordinary": "", "good": "", "amazing": ""}
	var ordinary := String(parts[0]).strip_edges()
	var good := String(parts[1]).strip_edges() if parts.size() > 1 else ordinary
	var amazing := String(parts[2]).strip_edges() if parts.size() > 2 else good
	return {"ordinary": ordinary, "good": good, "amazing": amazing}


## The entry a hit of this quality rolls.
func damage_entry_for(damage_text: String, degree: String) -> String:
	var entries := damage_entries(damage_text)
	return String(entries.get(degree.to_lower(), entries.get("ordinary", "")))


## A weapon's three range bands in metres, from its "8/16/60" stat.
##
## Returns {short, medium, long}. A weapon with no range at all -- a sword --
## comes back as zeroes, which range_band_for reads as out of range for any
## distance, and that is correct: you cannot shoot with it.
func range_bands(range_text: String) -> Dictionary:
	var parts := range_text.split("/", false)
	return {
		"short": AlternityNum.as_float(parts[0]) if parts.size() > 0 else 0.0,
		"medium": AlternityNum.as_float(parts[1]) if parts.size() > 1 else 0.0,
		"long": AlternityNum.as_float(parts[2]) if parts.size() > 2 else 0.0,
	}


## The track a damage entry marks: "s", "w", "m" or "f".
##
## Written as a suffix on the notation -- "d4+2w" is wound damage. Stun is the
## fallback because an entry with no suffix is an unarmed or improvised attack,
## which is the one that does not kill anybody.
func damage_track_of(entry: String) -> String:
	var trimmed := entry.strip_edges().to_lower()
	if trimmed.is_empty():
		return "s"
	var last := trimmed.substr(trimmed.length() - 1, 1)
	return last if DAMAGE_SUFFIXES.has(last) else "s"


const DAMAGE_SUFFIXES := ["s", "w", "m", "f"]


# --- Armor -----------------------------------------------------------------

## Which of a piece of armor's three ratings answers this attack.
##
## Decided by the attack, not by the armor: an attack is low impact, high impact
## or energy, and the matching rating is the only one that rolls.
##
## The value is the key inside an item's `combat` block, which is where the
## catalogue, cybertech, mutation and psionic armor all write their ratings.
const IMPACT_KEYS := {
	"li": "li",
	"hi": "hi",
	"en": "en",
}

## The same three ratings as a species' natural armor writes them.
##
## species_armor_rows builds its item flat rather than with a `combat` block, so
## a layer search that knew only one shape would find a T'sa's hide and miss
## every suit of armor in the book -- or the other way round.
const LEGACY_IMPACT_KEYS := {
	"li": "armor_li",
	"hi": "armor_hi",
	"en": "armor_en",
}


const SKILL_DODGE := 21
const SKILL_THROW := 6
const PARRY_SKILL_IDS := [11, 15]


func _all_armor_rows(character: Dictionary) -> Array:
	var rows: Array = []
	var summary: Dictionary = _get_parent().equipment.equipment_summary(character)
	var equipped = summary.get("equipped_armor", [])
	if typeof(equipped) == TYPE_ARRAY:
		rows.append_array(equipped)
	# Cybertech plating is not part of the equipment summary's armor list, so it
	# is gathered here rather than silently left out of the comparison.
	rows.append_array(_get_parent().cybertech.cybertech_armor_rows(character))
	return rows


## Best trained parry skill (Melee Weapons - blade or Unarmed Attack - brawl)
## for defending against a melee attack, or {} if untrained in both.
func parry_skill_for(character: Dictionary) -> Dictionary:
	var parent = _get_parent()
	var best: Dictionary = {}
	var best_ordinary := -1
	for skill_id in PARRY_SKILL_IDS:
		var skill: Dictionary = parent.get_skill_by_id(skill_id)
		if skill.is_empty():
			continue
		var score: Dictionary = parent.skill_score(character, skill)
		if not bool(score.get("usable", false)):
			continue
		var ordinary := AlternityNum.as_int(score.get("ordinary", 0))
		if ordinary > best_ordinary:
			best_ordinary = ordinary
			best = skill
	return best


## Every layer of armor that could absorb this kind of attack.
##
## Returns [{name, notation}] -- worn armor, a species' natural hide, cybertech
## plating, mutation and psionic shields alike. They do not add up; see
## best_absorption. Handing back the list rather than a number is what lets a
## caller roll each one, which is what the rule asks for.
func armor_layers(character: Dictionary, impact_type: String) -> Array:
	var impact := impact_type.to_lower()
	var key := String(IMPACT_KEYS.get(impact, ""))
	if key.is_empty():
		return []
	var legacy_key := String(LEGACY_IMPACT_KEYS.get(impact, ""))

	var layers: Array = []
	for row in _all_armor_rows(character):
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var item: Dictionary = row.get("item", {})
		var combat: Dictionary = item.get("combat", {})
		var notation := String(combat.get(key, item.get(legacy_key, ""))).strip_edges()
		if notation.is_empty() or notation == "-":
			continue
		layers.append({
			"name": String(item.get("name", row.get("name", "Armor"))),
			"notation": notation,
		})
	return layers


## The toughness grade an attack is compared against: "O", "G" or "A".
##
## Toughness is a property of what the target is wearing, and it is the other
## half of the firepower comparison -- a weapon below it has its damage track
## degraded, a weapon above it may have its hit quality raised. An unarmored
## person is Ordinary toughness, which is also the floor: armor cannot make
## somebody easier to hurt than being in a shirt.
##
## Where layers disagree, the best one answers, for the same reason the best
## absorption does.
func toughness_of(character: Dictionary) -> String:
	var best := 0
	for row in _all_armor_rows(character):
		if typeof(row) != TYPE_DICTIONARY:
			continue
		var combat: Dictionary = row.get("item", {}).get("combat", {})
		var grade := String(combat.get("toughness", "")).strip_edges().to_upper()
		best = maxi(best, AlternityRulesConstants.FIREPOWER_GRADES.find(grade))
	return String(AlternityRulesConstants.FIREPOWER_GRADES[maxi(0, best)])


## The absorption from a set of layer rolls: the best one, and only the best.
##
## Layers do not add up. A character in a vest under a hide under a shield rolls
## all three and uses whichever came out highest; the rest are thrown away.
##
## The mirror of that is that the *penalties* all stack, which is what makes
## layering a real decision rather than free protection -- see
## equipped_armor_action_penalty.
##
## A negative roll absorbs nothing rather than adding damage.
func best_absorption(rolls: Array) -> int:
	var best := 0
	for value in rolls:
		best = maxi(best, AlternityNum.as_int(value))
	return best


# --- Defence ---------------------------------------------------------------

## What a target's own body is worth against an attack, in steps.
##
## The resistance modifier is a situation modifier like any other: it is added to
## the attacker's step total before the situation die is chosen. Ranged attacks
## are resisted by Dexterity, melee and unarmed by Strength.
##
## It is worth nothing at all against a target who cannot use it. Somebody
## unaware, immobilised or unconscious is not resisting -- which is most of why
## surprise and a rear attack are so much better than the step bonuses alone
## suggest. Source: Player's Handbook p. 32.
## Passive ranged barrier penalty (e.g. Energy Spiral rank 4) that applies to
## all incoming ranged attacks regardless of whether the target is aware or pinned.
func ranged_barrier_step(target: Dictionary, is_melee: bool) -> int:
	return 0 if is_melee else FxEffects.modifier(target, "ranged_resistance")


func resistance_step(target: Dictionary, is_melee: bool, target_aware: bool = true) -> int:
	var barrier := ranged_barrier_step(target, is_melee)
	if not target_aware:
		return barrier
	var ability := "STR" if is_melee else "DEX"
	var base := AlternityNum.as_int(_get_parent().character_resistance_modifier(target, ability))
	return base + barrier


## What a dodge is worth, by how well it was rolled.
##
## Not an opposed check: the roll amplifies the dodger's own resistance modifier,
## and the result is a step penalty on everyone shooting at them. A failed dodge
## is simply worth nothing, and a critical failure hands the attacker a bonus --
## which is the risk that makes spending the action a decision.
##
## One dodge covers every attack against that character for the rest of the
## round, so this is rolled once and applied many times.
## Source: Player's Handbook p. 71.
func dodge_step(degree: String) -> int:
	match degree.to_lower():
		"amazing":
			return 3
		"good":
			return 2
		"ordinary":
			return 1
		"critical failure":
			return -2
	return 0


## What dodging costs beyond the action itself.
##
## The dodge is declared in the first phase the character has an action in, and
## takes that action. It then puts +1 step on everything they do for the rest of
## the round -- so a dodge is not only an action spent, it makes the actions that
## follow it worse. Source: Player's Handbook pp. 71-72.
const DODGE_LATER_PENALTY := 1


## Two related activities in one phase, on a single action.
##
## Not two actions: this is how a character with one action per round does two
## things at once, and it costs them accuracy rather than another action.
## Source: Player's Handbook p. 51.
const TWO_ACTIONS_STEPS := {"primary": 2, "secondary": 4}


## Whether a parry stops an attack outright.
##
## An opposed comparison of degrees rather than of numbers: a parry equal to or
## better than the attack blocks it completely and no primary damage is
## inflicted. Unlike a dodge it covers exactly one attack.
## Source: Gamemaster Guide p. 45.
func parry_blocks(attack_degree: String, parry_degree: String) -> bool:
	var order := ["failure", "marginal", "ordinary", "good", "amazing"]
	var attack := order.find(attack_degree.to_lower())
	var parry := order.find(parry_degree.to_lower())
	if attack == -1 or parry == -1:
		return false
	# A parry that missed blocks nothing, however badly the attack was rolled.
	if parry <= order.find("marginal"):
		return false
	return parry >= attack


## Whether a target may defend at all.
##
## A character who did not see it coming cannot dodge or parry, and loses their
## passive resistance modifier as well. Source: Player's Handbook p. 32.
func can_defend(target_aware: bool) -> bool:
	return target_aware


## Everything the target contributes to an attack against them.
##
## Awareness is not one flag, because the books do not treat it as one. Three
## situations look similar and are not:
##
##   they cannot see the attacker   no resistance, no dodge, no parry --
##                                  a sniper, or someone sneaking up
##   the attack comes from behind   resistance still applies; they simply cannot
##                                  turn to meet it, so no dodge or parry
##   they are pinned                immobilised, so no resistance and no defence
##
## Prone and held are deliberately absent: both are miserable to be in and
## neither makes a character unaware. They keep their resistance and can still
## defend. Source: Player's Handbook p. 32, Gamemaster Guide pp. 44-45.
##
## Returns {resistance_step, can_dodge, can_parry, reason}.
func target_defence(
	target: Dictionary,
	is_melee: bool,
	sees_attacker: bool = true,
	from_rear: bool = false,
	pinned: bool = false
) -> Dictionary:
	if pinned:
		return {
			"resistance_step": ranged_barrier_step(target, is_melee),
			"can_dodge": false,
			"can_parry": false,
			"reason": "Pinned: immobilised, so nothing is resisted and nothing is dodged.",
		}
	if not sees_attacker:
		return {
			"resistance_step": ranged_barrier_step(target, is_melee),
			"can_dodge": false,
			"can_parry": false,
			"reason": "They never saw it coming.",
		}
	if from_rear:
		return {
			"resistance_step": resistance_step(target, is_melee, true),
			"can_dodge": false,
			"can_parry": false,
			"reason": "From behind: they resist as normal but cannot turn to meet it.",
		}
	return {
		"resistance_step": resistance_step(target, is_melee, true),
		"can_dodge": true,
		"can_parry": true,
		"reason": "",
	}


# --- Critical failures -----------------------------------------------------

## What goes wrong on a natural 20 in combat.
##
## Table G8: Weapon Failures, Gamemaster Guide p. 45. `roll` is a d8; firearms
## and melee weapons read different columns off the same roll.
##
## Returns {result, detail}, where result is one of "breakage", "dropped",
## "jammed" or "out_of_ammo".
func weapon_failure(roll: int, is_firearm: bool = true) -> Dictionary:
	var clamped := clampi(roll, 1, 8)
	var result := ""
	if is_firearm:
		if clamped == 1:
			result = "breakage"
		elif clamped <= 4:
			result = "dropped"
		elif clamped <= 7:
			result = "jammed"
		else:
			result = "out_of_ammo"
	else:
		# A melee weapon cannot jam or run out of ammunition, so its column is
		# breakage twice and then dropped the rest of the way down.
		result = "breakage" if clamped <= 2 else "dropped"

	return {"result": result, "detail": WEAPON_FAILURE_DETAIL.get(result, "")}


const WEAPON_FAILURE_DETAIL := {
	"breakage": "A Personality feat check: on a failure the weapon breaks, on any success it holds together.",
	"dropped": "The weapon is dropped. Readying it again costs an action.",
	"jammed": "Jammed. Clearing it costs an action and an Ordinary check with the weapon's own skill.",
	"out_of_ammo": "The clip or magazine is spent and must be reloaded.",
}


# --- Death and dying -------------------------------------------------------

## Whether the character is dead.
##
## The last mortal box is the end: there is no dying state past it and nothing to
## stabilise. Source: Gamemaster Guide p. 54.
func is_dead(character: Dictionary) -> bool:
	var durability: Dictionary = _get_parent().durability(character)
	var damage: Dictionary = character.get("damage", {})
	var maximum := AlternityNum.as_int(durability.get("mortal", 0))
	if maximum <= 0:
		return false
	return AlternityNum.as_int(damage.get("mortal", 0)) >= maximum


## Whether the character is dying: some mortal damage taken, but a box still open.
##
## A dying character makes a Stamina-endurance check at the end of the scene and
## every hour after, or takes more mortal damage. Source: Gamemaster Guide p. 54.
func is_dying(character: Dictionary) -> bool:
	if is_dead(character):
		return false
	return AlternityNum.as_int(character.get("damage", {}).get("mortal", 0)) > 0


## Whether stun damage has filled and the character is unconscious.
## Source: Gamemaster Guide p. 54.
func is_knocked_out(character: Dictionary) -> bool:
	var durability: Dictionary = _get_parent().durability(character)
	var maximum := AlternityNum.as_int(durability.get("stun", 0))
	if maximum <= 0:
		return false
	return AlternityNum.as_int(character.get("damage", {}).get("stun", 0)) >= maximum


## A one-line description of how badly off a character is, for a GM's roster.
func condition_of(character: Dictionary) -> String:
	if is_dead(character):
		return "Dead"
	if is_knocked_out(character):
		return "Unconscious"
	if is_dying(character):
		return "Dying"
	var penalty := AlternityNum.as_int(_get_parent().dazed_penalty(character))
	if penalty > 0:
		return "Hurt (+%d step%s)" % [penalty, "" if penalty == 1 else "s"]
	return "Unhurt"


## How long a knockout lasts before the character may try to wake.
##
## The round it happened in and all of the next, with no exceptions -- not even a
## teammate with a trauma pack shortens it. Only after that do the Resolve checks
## start. Source: Gamemaster Guide p. 53.
const KNOCKOUT_ROUNDS := 2


# --- Recovery --------------------------------------------------------------

## End the scene: stun clears and anybody it knocked out wakes up.
##
## Stun is the one track that comes back on its own and it comes back all at
## once. The round-by-round Resolve check is an in-scene loop for waking before
## the shooting stops; once the scene ends it is moot.
##
## Mutates the character and returns how much stun was cleared, so a screen can
## say what happened rather than silently changing a sheet.
## Source: Player's Handbook p. 54, Gamemaster Guide p. 53.
func end_scene(character: Dictionary) -> int:
	FxEffects.end_scene(character)
	var damage: Dictionary = character.get("damage", {})
	var cleared := AlternityNum.as_int(damage.get("stun", 0))
	if cleared > 0:
		damage["stun"] = 0
		character["damage"] = damage
	if character.has("temporary_durability"):
		character.erase("temporary_durability")
	return cleared




## How each damage track comes back.
##
## The cadences are wildly different and that is the point: stun is gone by the
## end of the scene, wounds take weeks, and mortal damage does not heal on its
## own at all. A campaign that runs for months needs this to be right or a hero
## either never recovers or never suffers.
## Source: Gamemaster Guide p. 54.
const RECOVERY := {
	"stun": {
		"cadence": "scene",
		"skill": "",
		"note": "Recovers completely at the end of the scene. Knowledge-first aid can restore some of it sooner.",
	},
	"fatigue": {
		"cadence": "hour",
		"skill": "Resolve - physical resolve",
		"skill_id": 136,
		"by_degree": {"marginal": 0, "ordinary": 1, "good": 2, "amazing": 3},
		"note": "Requires complete rest. One check per hour.",
	},
	"wound": {
		"cadence": "week",
		"skill": "Resolve - physical resolve",
		"skill_id": 136,
		"by_degree": {"marginal": 1, "ordinary": 2, "good": 3, "amazing": 4},
		"note": "Requires rest. One check per week, or treatment with Medical Science.",
	},
	"mortal": {
		"cadence": "never",
		"skill": "Medical Science - surgery",
		"note": "Does not heal naturally. Only surgery repairs it.",
	},
}


## How much of a track one successful recovery check restores.
##
## Zero for a track that does not recover by checking -- stun comes back on its
## own and mortal damage does not come back at all.
func recovery_amount(track: String, degree: String) -> int:
	var row = RECOVERY.get(track, {})
	if typeof(row) != TYPE_DICTIONARY:
		return 0
	var by_degree = row.get("by_degree", {})
	if typeof(by_degree) != TYPE_DICTIONARY:
		return 0
	return AlternityNum.as_int(by_degree.get(degree.to_lower(), 0))


func recovers_naturally(track: String) -> bool:
	var row = RECOVERY.get(track, {})
	return typeof(row) == TYPE_DICTIONARY and String(row.get("cadence", "never")) != "never"


# --- Last resort points ----------------------------------------------------

## What spending a last resort point does to a result.
##
## Declared after the dice are rolled and before anything is worked out from
## them. One point shifts the outcome one grade; a critical failure is the
## exception, where one point only reaches an ordinary failure and it takes two
## -- which only some professions can spend at once -- to reach a success.
##
## `points` is how many are being spent. Source: Player's Handbook p. 59.
func last_resort_shift(degree: String, points: int = 1) -> String:
	var order := ["critical failure", "failure", "marginal", "ordinary", "good", "amazing"]
	var current := order.find(degree.to_lower())
	if current == -1 or points <= 0:
		return degree
	# A critical failure is stubborn: the first point spent only makes it an
	# ordinary failure, and a second is needed to buy a success.
	return String(order[mini(order.size() - 1, current + points)])


## The other direction: a defender spending a point to blunt an incoming hit.
##
## Shifts the attacker's result down a grade -- an Amazing hit becomes Good --
## before damage is rolled. It cannot absorb damage after the fact.
## Source: Player's Handbook p. 59.
func last_resort_blunt(attack_degree: String, points: int = 1) -> String:
	var order := ["failure", "marginal", "ordinary", "good", "amazing"]
	var current := order.find(attack_degree.to_lower())
	if current == -1 or points <= 0:
		return attack_degree
	return String(order[maxi(0, current - points)])


# --- Explosions ------------------------------------------------------------

## Which blast zone a target is standing in.
##
## An explosive lists three damage entries and the zones they apply to, measured
## outward from the point of impact: everything close takes the Amazing entry,
## the middle band takes Good, the outer band Ordinary, and past that nothing.
## Source: Player's Handbook p. 57 and the explosives table p. 182.
##
## Returns "amazing", "good", "ordinary", or "" for out of the blast entirely.
func blast_zone(metres: float, inner: float, middle: float, outer: float) -> String:
	if metres <= inner:
		return "amazing"
	if metres <= middle:
		return "good"
	if metres <= outer:
		return "ordinary"
	return ""


## Hitting the deck: a successful dodge drops the blast one grade.
##
## Ordinary is the bottom of the ladder, so a target in the outer band who throws
## themselves flat takes nothing at all. Source: Player's Handbook p. 71.
func blast_after_dodge(zone: String, dodged: bool) -> String:
	if not dodged:
		return zone
	match zone.to_lower():
		"amazing":
			return "good"
		"good":
			return "ordinary"
		"ordinary":
			return ""
	return zone


# --- Thrown weapons & Athletics–throw (PHB pp. 57, 67; GMG pp. 46-47) -------

const THROW_CATEGORY_DESIGNED := "designed"
const THROW_CATEGORY_LIGHT := "light"
const THROW_CATEGORY_HEAVY := "heavy"

## Table P14: Thrown Object Modifiers by Category & Range Band (PHB p. 57).
## Heavy objects (> 3 kg up to floor(STR/2) kg) cannot be thrown past Short.
const THROW_CATEGORY_MODIFIERS := {
	THROW_CATEGORY_DESIGNED: {"short": -1, "medium": 1, "long": 2},
	THROW_CATEGORY_LIGHT: {"short": 1, "medium": 2, "long": 3},
	THROW_CATEGORY_HEAVY: {"short": 4},
}

## Table P20: Accuracy by Range — miss distance in metres (PHB p. 67; GMG p. 47).
## 0 means On Target (hits target or lands inside 2-metre-diameter target hex).
const THROW_MISS_METRES := {
	"short": {
		"critical failure": 4,
		"failure": 2,
		"marginal": 2,
		"ordinary": 0,
		"good": 0,
		"amazing": 0,
	},
	"medium": {
		"critical failure": 8,
		"failure": 4,
		"marginal": 4,
		"ordinary": 2,
		"good": 0,
		"amazing": 0,
	},
	"long": {
		"critical failure": 12,
		"failure": 6,
		"marginal": 6,
		"ordinary": 4,
		"good": 2,
		"amazing": 0,
	},
}

## Situational modifiers specific to Athletics–throw (PHB p. 57; GMG p. 46).
const THROW_SITUATIONAL_MODIFIERS := [
	{"id": "aimed", "name": "Aimed last phase", "step": -1, "group": "attacker"},
	{"id": "higher_ground", "name": "Higher ground", "step": -1, "group": "attacker"},
	{"id": "flank", "name": "Flank attack", "step": -1, "group": "attacker"},
	{"id": "rear", "name": "Rear attack", "step": -2, "group": "attacker"},
	{"id": "running", "name": "Attacker running", "step": 2, "group": "attacker"},
	{"id": "sprinting", "name": "Attacker sprinting", "step": 3, "group": "attacker"},
	{"id": "prone", "name": "Attacker prone", "step": 2, "group": "attacker"},
	{"id": "off_balance", "name": "Attacker off-balance", "step": 2, "group": "attacker"},
	{"id": "target_dodging", "name": "Target dodging / prone", "step": 2, "group": "target"},
	{"id": "cover_light", "name": "Light cover", "step": 1, "group": "target"},
	{"id": "cover_medium", "name": "Medium cover", "step": 2, "group": "target"},
	{"id": "cover_heavy", "name": "Heavy cover", "step": 3, "group": "target"},
	{"id": "illum_dim", "name": "Dim light", "step": 1, "group": "environment"},
	{"id": "illum_dark", "name": "Darkness", "step": 2, "group": "environment"},
	{"id": "illum_pitch", "name": "Pitch black", "step": 3, "group": "environment"},
]


## STR-based thrown range thresholds in metres (PHB p. 57).
##   Short:  1 to STR
##   Medium: (STR + 1) to (STR * 2)
##   Long:   (STR * 2 + 1) to (STR * 4)
##   Heavy limit: > 3 kg up to floor(STR / 2) kg (Short range only).
func thrown_ranges(character: Dictionary) -> Dictionary:
	var str_score := 10
	var parent = _get_parent()
	if parent != null and not character.is_empty():
		var eff: Dictionary = parent.effective_abilities(character)
		str_score = maxi(1, AlternityNum.as_int(eff.get("STR", 10), 10))
	elif character.has("abilities"):
		str_score = maxi(1, AlternityNum.as_int(character.get("abilities", {}).get("STR", 10), 10))
	var short_max := str_score
	var medium_max := str_score * 2
	var long_max := str_score * 4
	return {
		"str": str_score,
		"short": short_max,
		"medium": medium_max,
		"long": long_max,
		"max_heavy_kg": int(floor(str_score / 2.0)),
		"text": "%d/%d/%d" % [short_max, medium_max, long_max],
	}


## Table P14 step modifier and eligibility for one object category + range band.
func thrown_category_step(category: String, band: String) -> Dictionary:
	var cat := category.strip_edges().to_lower()
	if not THROW_CATEGORY_MODIFIERS.has(cat):
		cat = THROW_CATEGORY_DESIGNED
	var b := band.strip_edges().to_lower()
	if not (b in ["short", "medium", "long"]):
		return {"allowed": false, "step": 0, "reason": "Choose Short, Medium, or Long range."}
	var table: Dictionary = THROW_CATEGORY_MODIFIERS[cat]
	if not table.has(b):
		return {
			"allowed": false,
			"step": 0,
			"reason": "Heavy objects (> 3 kg) cannot be thrown beyond Short range.",
		}
	return {"allowed": true, "step": AlternityNum.as_int(table[b], 0), "reason": ""}


## Resolve a thrown distance in metres into a range band + Table P14 step.
func thrown_range_band(character: Dictionary, distance_m: float, category: String = THROW_CATEGORY_DESIGNED) -> Dictionary:
	var ranges := thrown_ranges(character)
	if distance_m < 0.0:
		return {
			"ok": false,
			"band": "",
			"step": 0,
			"ranges": ranges,
			"reason": "Distance cannot be negative.",
		}
	var band := "short"
	if distance_m <= float(ranges["short"]):
		band = "short"
	elif distance_m <= float(ranges["medium"]):
		band = "medium"
	elif distance_m <= float(ranges["long"]):
		band = "long"
	else:
		return {
			"ok": false,
			"band": "out_of_range",
			"step": 0,
			"ranges": ranges,
			"reason": "Out of range: maximum thrown distance for STR %d is %d m." % [ranges["str"], ranges["long"]],
		}
	var cat_res := thrown_category_step(category, band)
	if not bool(cat_res.get("allowed", false)):
		return {
			"ok": false,
			"band": band,
			"step": 0,
			"ranges": ranges,
			"reason": "Heavy objects (> 3 kg up to %d kg) cannot be thrown beyond Short range (%d m)." % [
				ranges["max_heavy_kg"],
				ranges["short"],
			],
		}
	return {
		"ok": true,
		"band": band,
		"step": AlternityNum.as_int(cat_res.get("step", 0)),
		"ranges": ranges,
		"reason": "",
	}


## Table P20: Accuracy by Range (PHB p. 67; GMG p. 47).
func thrown_accuracy(degree: String, band: String) -> Dictionary:
	var b := band.strip_edges().to_lower()
	if not THROW_MISS_METRES.has(b):
		b = "short"
	var deg := degree.strip_edges().to_lower()
	var row: Dictionary = THROW_MISS_METRES[b]
	var miss_m := AlternityNum.as_int(row.get(deg, row.get("failure", 2)), 2)
	var on_target := miss_m == 0
	var summary := (
		"On target (hits target or lands inside 2 m target hex)."
		if on_target
		else "Missed by %d m (%s range, %s)." % [miss_m, b.capitalize(), degree.capitalize()]
	)
	return {
		"miss_m": miss_m,
		"on_target": on_target,
		"band": b,
		"degree": degree,
		"summary": summary,
	}


## Scatter direction for missed area-effect throws (PHB p. 57 1d4; GMG p. 47 1d12).
func thrown_scatter_direction(roll: int, method: String = "d12") -> Dictionary:
	if method.strip_edges().to_lower() == "d4":
		var r4 := clampi(roll, 1, 4)
		var dir4 := ""
		match r4:
			1: dir4 = "Ahead (past target)"
			2: dir4 = "Behind (short, toward thrower)"
			3: dir4 = "Left of target"
			4: dir4 = "Right of target"
		return {"roll": r4, "method": "d4", "direction": dir4}
	var r12 := clampi(roll, 1, 12)
	var clock_desc := ""
	match r12:
		12: clock_desc = "12 o'clock (directly past target)"
		1: clock_desc = "1 o'clock (past-right)"
		2: clock_desc = "2 o'clock (past-right)"
		3: clock_desc = "3 o'clock (right of target)"
		4: clock_desc = "4 o'clock (short-right)"
		5: clock_desc = "5 o'clock (short-right)"
		6: clock_desc = "6 o'clock (short, toward thrower)"
		7: clock_desc = "7 o'clock (short-left)"
		8: clock_desc = "8 o'clock (short-left)"
		9: clock_desc = "9 o'clock (left of target)"
		10: clock_desc = "10 o'clock (past-left)"
		11: clock_desc = "11 o'clock (past-left)"
	return {"roll": r12, "method": "d12", "direction": clock_desc}


## Whether a thrown weapon is an area-effect explosive / grenade (STR damage
## does not apply; scatter applies on a miss).
func is_area_thrown_weapon(item: Dictionary) -> bool:
	var lower_name := String(item.get("name", "")).to_lower()
	if lower_name.contains("grenade") or lower_name.contains("explosive") or lower_name.contains("mine") or lower_name.contains("charge"):
		return true
	var combat: Dictionary = item.get("combat", {}) if typeof(item.get("combat")) == TYPE_DICTIONARY else {}
	return bool(combat.get("thrown", false)) and String(item.get("class", "")).to_lower().contains("heavy")


## Complete thrown-weapon profile derived from an equipment item + character STR.
func thrown_weapon_profile(character: Dictionary, item: Dictionary) -> Dictionary:
	var parent = _get_parent()
	var combat: Dictionary = item.get("combat", {}) if typeof(item.get("combat")) == TYPE_DICTIONARY else {}
	var is_area := is_area_thrown_weapon(item)
	var acc_enabled: bool = parent != null and bool(parent.optional_rule_enabled(character, "weapon_accuracy"))
	var acc_step := AlternityNum.as_int(combat.get("accuracy", 0)) if acc_enabled else 0
	var str_applies := bool(combat.get("strength_based", false)) and not is_area
	var ranges := thrown_ranges(character)
	var str_bonus := 0
	var damage := String(combat.get("damage", ""))
	if str_applies and parent != null:
		str_bonus = parent.equipment.strength_damage_bonus(AlternityNum.as_int(ranges["str"], 10))
		damage = parent.equipment._damage_with_bonus(damage, str_bonus)
	return {
		"item_id": String(item.get("id", "")),
		"name": String(item.get("name", "Thrown object")),
		"category": THROW_CATEGORY_DESIGNED,
		"is_area": is_area,
		"accuracy_step": acc_step,
		"raw_accuracy": AlternityNum.as_int(combat.get("accuracy", 0)),
		"strength_damage_applies": str_applies,
		"strength_damage_bonus": str_bonus,
		"damage": damage,
		"damage_type": String(combat.get("damage_type", combat.get("type", ""))),
		"actions": AlternityNum.as_int(combat.get("actions", 1), 1),
		"mass": AlternityNum.as_float(item.get("mass", 0.5), 0.5),
		"ranges": ranges,
	}
