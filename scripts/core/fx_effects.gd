class_name FxEffects
extends RefCounted
## Settled support effects. The recipient owns application and removal.
## Names and mechanics follow data/rules/fx_core.json; never infer ally support
## from the word 'target' (many such powers are attacks or self-only).
const ALLY_POWERS := [
	"Fortitude", "Knit wounds", "Cure", "Loa of healing", "Life endures", "Lifeblood",
	"Blessing", "Encourage", "Confidence", "Battle spirits", "Blood debt", "Bloodlust",
	"Conceal", "Gris-gris", "Heart of the Cosimir", "Reward of toil", "Talisman",
	"Grace", "Peaceful shroud", "Bend Space", "Tongue of the Infinite Stars",
	"Energy Field", "Energy spiral", "Ghost dance", "Erzuli's fetish", "Legba rides",
	"Rend the weave", "Negate the spirit", "Unravel enchantment",
	"Swords into plowshares", "Demon ward",
]
const HEALING := ["Knit wounds", "Cure", "Loa of healing", "Life endures", "Lifeblood"]
const SELF_HEALING := ["Healing", "Embryonic breathing"]


static func _canonical_in(name: String, list: Array) -> String:
	var needle := name.strip_edges().to_lower()
	for entry in list:
		if String(entry).to_lower() == needle:
			return String(entry)
	return ""


static func canonical_name(name: String) -> String:
	var hit := _canonical_in(name, ALLY_POWERS)
	if not hit.is_empty():
		return hit
	hit = _canonical_in(name, SELF_HEALING)
	if not hit.is_empty():
		return hit
	return name.strip_edges()


static func can_target_ally(name: String) -> bool:
	return not _canonical_in(name, ALLY_POWERS).is_empty()


static func can_self_heal(name: String) -> bool:
	return not _canonical_in(name, SELF_HEALING).is_empty()


static func target_limit(name: String, rank: int) -> int:
	match canonical_name(name):
		"Blessing", "Battle spirits", "Tongue of the Infinite Stars", "Swords into plowshares", "Demon ward": return 1000
		"Encourage", "Confidence": return 1000 if rank >= 8 else 1
		"Bend Space": return 12 if rank >= 8 else (8 if rank >= 4 else 4)
		"Ghost dance": return 250 if rank >= 12 else (50 if rank >= 4 else 1)
		"Energy Field": return 1 + mini(3, int(rank / 3.0))
		"Energy spiral": return 3 if rank >= 8 else 1
		"Legba rides": return 1000 if rank >= 12 else 0
	return 1


static func healing_tracks(name: String, rank: int) -> Array:
	match canonical_name(name):
		"Cure": return ["stun", "wound", "mortal", "fatigue"]
		"Loa of healing": return ["stun", "wound", "mortal"]
		"Lifeblood": return ["stun", "wound", "mortal"] if rank >= 6 else ["stun", "wound"]
		"Knit wounds", "Life endures": return ["wound", "mortal"] if rank >= 6 else ["wound"]
		"Healing": return ["wound"]
		"Embryonic breathing": return ["stun", "wound"]
	return []


static func healing_amount(name: String, rank: int, degree: String, track: String) -> int:
	var cname := canonical_name(name)
	var tier := ["ordinary", "good", "amazing"].find(degree.to_lower()) + 1
	if tier == 0 or track not in healing_tracks(cname, rank):
		return 0
	match cname:
		"Cure": return tier * int({"stun": 4, "wound": 2, "mortal": 1, "fatigue": 1}.get(track, 0))
		"Loa of healing":
			var amount := (1 if tier == 3 else 0) if track == "mortal" else tier * (2 if track == "stun" else 1)
			return int(floor(amount * 1.5)) if rank >= 6 else amount
		"Knit wounds", "Life endures", "Lifeblood":
			if rank >= 6:
				return maxi(0, tier - 1) if track == "mortal" else tier + 1
			return tier if track == "wound" else 0
		"Healing":
			if track != "wound":
				return 0
			var rank_bonus := 2 if rank >= 8 else (1 if rank >= 4 else 0)
			return tier + 1 + rank_bonus
		"Embryonic breathing":
			return tier * 2 if track == "stun" else (tier if track == "wound" else 0)
	return 0


static func apply(character: Dictionary, payload: Dictionary, rules: AlternityRules) -> bool:
	var raw_name := String(payload.get("skill_name", ""))
	var name := canonical_name(raw_name)
	var degree := String(payload.get("degree", "")).to_lower()
	if (not can_target_ally(name) and not can_self_heal(name)) or degree not in ["ordinary", "good", "amazing"]:
		return false
	var rank := clampi(AlternityNum.as_int(payload.get("rank", 0)), 0, 12)
	# Persist the cast identity with the character, so reconnect/replay cannot
	# heal twice or refill a partially spent shield.
	var id := String(payload.get("cast_id", ""))
	var applied: Dictionary = character.get("applied_fx_casts", {})
	if not id.is_empty() and applied.has(id):
		return false
	if name == "Fortitude":
		# Recasting cannot refill an existing, non-stackable Fortitude shield.
		if character.get("temporary_durability", {}).is_empty():
			rules.fx.apply_fortitude(character, degree, rank)
			var temp_dur: Dictionary = character.get("temporary_durability", {})
			if not temp_dur.is_empty():
				var caster := String(payload.get("caster_name", "")).strip_edges()
				if not caster.is_empty():
					temp_dur["caster_name"] = caster
				character["temporary_durability"] = temp_dur
	elif name in HEALING or name in SELF_HEALING:
		var track := String(payload.get("track", "wound"))
		var amount := healing_amount(name, rank, degree, track)
		if name == "Lifeblood" and rank < 6:
			amount = maxi(0, AlternityNum.as_int(payload.get("healing_roll", {}).get("total", 0)))
		if track in healing_tracks(name, rank):
			character["damage"][track] = maxi(0, AlternityNum.as_int(character["damage"].get(track, 0)) - amount)
		if name == "Knit wounds":
			character["damage"]["fatigue"] = AlternityNum.as_int(character["damage"].get("fatigue", 0)) + 1
	else:
		var effects: Dictionary = character.get("active_fx_effects", {})
		var stored := payload.duplicate(true)
		stored["skill_name"] = name
		effects[name] = stored
		character["active_fx_effects"] = effects
		if name == "Encourage" and rank >= 12 and character.get("temporary_durability", {}).is_empty():
			var temp_enc := {"source": name, "degree": degree.capitalize(), "max_stun": 2, "stun": 0}
			var caster := String(payload.get("caster_name", "")).strip_edges()
			if not caster.is_empty():
				temp_enc["caster_name"] = caster
			character["temporary_durability"] = temp_enc
	if not id.is_empty():
		applied[id] = true
		character["applied_fx_casts"] = applied
	return true


static func modifier(character: Dictionary, kind: String, skill: Dictionary = {}) -> int:
	var total := 0
	for raw_name in character.get("active_fx_effects", {}):
		var effect: Dictionary = character["active_fx_effects"][raw_name]
		var name := canonical_name(String(raw_name))
		var rank := AlternityNum.as_int(effect.get("rank", 0))
		match name:
			"Blessing":
				if kind == "action": total -= 2 if rank >= 4 else 1
				if kind == "resistance": total += 2 if rank >= 4 else 1
			"Encourage":
				if kind == "action": total -= 2 if rank >= 4 else 1
			"Battle spirits":
				if kind == "action": total -= 1
				if kind == "skill" and String(skill.get("name", "")).to_lower() == "mental resolve":
					total -= ["ordinary", "good", "amazing"].find(String(effect.get("degree", "")).to_lower()) + 1
			"Confidence":
				if kind == "skill" and (String(skill.get("name", "")).to_lower() == "mental resolve" or String(skill.get("broad_name", "")).to_lower() == "interaction"):
					total -= 3 if rank >= 4 else 2
			"Heart of the Cosimir":
				if kind in ["skill", "action"]: total -= 3
			"Bloodlust":
				if kind == "STR": total += 1
				if kind == "skill":
					if String(skill.get("name", "")).to_lower() == "endurance": total -= 1
					if String(skill.get("stat", "")) == "PER": total += 1
			"Reward of toil":
				if kind == "skill" and String(skill.get("broad_name", "")).to_lower() == "movement": total -= 1
			"Gris-gris":
				# The rank-4 benefit explicitly extends protection to all RMs.
				if kind == "resistance" and rank >= 4: total += 2
			"Ghost dance":
				if kind == "physical_resistance": total += 3
			"Energy spiral":
				# Rank 4 adds a +1 step penalty to incoming ranged attacks.
				if kind == "ranged_resistance" and rank >= 4: total += 1
			"Erzuli's fetish":
				if kind == "PER" and rank >= 12: total += 1
				if kind == "skill" and String(skill.get("broad_name", "")).to_lower() == "interaction":
					if rank >= 8 or String(skill.get("name", "")).to_lower() in ["charm", "seduce", "seduction"]: total -= 2
	return total


static func damage_penalty(character: Dictionary, penalty: int) -> int:
	var effects: Dictionary = character.get("active_fx_effects", {})
	if effects.has("Encourage"):
		return AlternityNum.as_int(character.get("damage", {}).get("mortal", 0)) + AlternityNum.as_int(character.get("damage", {}).get("fatigue", 0))
	return penalty


static func weapon_grade(character: Dictionary, grade: String) -> String:
	var effect: Dictionary = character.get("active_fx_effects", {}).get("Energy Field", {})
	if effect.is_empty() or grade not in ["O", "G", "A"]:
		return grade
	var self_cast := String(effect.get("source_player_id", "")) == String(effect.get("target_player_id", ""))
	var reduction := 2 if self_cast and AlternityNum.as_int(effect.get("rank", 0)) >= 12 else 1
	var index := ["O", "G", "A"].find(grade) - reduction
	return "none" if index < 0 else String(["O", "G", "A"][index])


## Healing dice notation when a spell requires a separate healing roll, or "".
static func healing_roll_notation(skill_name: String, rank: int, track: String) -> String:
	if canonical_name(skill_name) == "Lifeblood" and rank < 6:
		return "d6+1" if track == "stun" else "d4+1"
	return ""


## Self-damage suffered by the caster, or {} if none.
## `on_use = true` powers charge whenever the cast resolves (even on failure);
## `on_use = false` powers (e.g. Battle spirits, per affected target) charge on success.
static func caster_self_damage(skill_name: String, target_count: int) -> Dictionary:
	match skill_name.strip_edges().to_lower():
		"bloodlust":
			return {"track": "wound", "points": 1, "on_use": true}
		"lifeblood", "runs cold", "stigmata":
			return {"track": "stun", "points": 1, "on_use": true}
		"healing":
			return {"track": "fatigue", "points": 1, "on_use": true}
		"battle spirits":
			return {"track": "stun", "points": maxi(0, target_count), "on_use": false}
	return {}


static func apply_caster_self_damage(character: Dictionary, skill_name: String, target_count: int) -> void:
	var cost := caster_self_damage(skill_name, target_count)
	if cost.is_empty():
		return
	var track := String(cost.get("track", ""))
	var points := AlternityNum.as_int(cost.get("points", 0))
	if points > 0 and typeof(character.get("damage")) == TYPE_DICTIONARY:
		character["damage"][track] = AlternityNum.as_int(character["damage"].get(track, 0)) + points


static func end_scene(character: Dictionary) -> void:
	var effects: Dictionary = character.get("active_fx_effects", {})
	for name in ["Blessing", "Encourage", "Confidence", "Talisman", "Energy spiral"]:
		effects.erase(name)
	character["active_fx_effects"] = effects
