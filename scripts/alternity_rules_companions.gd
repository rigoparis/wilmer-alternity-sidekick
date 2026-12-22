class_name AlternityRulesCompanions
extends RefCounted
##
## Companion, servant, minion, and familiar subcharacter rules and stat-block helpers.
##
## Owned inside `character["companions"]` on the player's character document so
## single-document ownership (AGENTS.md §8) stays intact and active companions
## travel automatically inside CharacterSnapshot for GM visibility and ActionRound
## encounter participation.
##

const TEMPLATES_PATH := "res://data/rules/companions_core.json"

var _parent_ref: WeakRef
var _templates: Array = []
var _templates_by_id: Dictionary = {}


func _init(p_parent: RefCounted) -> void:
	_parent_ref = weakref(p_parent)


func _get_parent():
	return _parent_ref.get_ref()


func load_templates(path: String = TEMPLATES_PATH) -> void:
	_templates.clear()
	_templates_by_id.clear()
	var parent = _get_parent()
	if parent == null:
		return
	var parsed = parent._load_json_data(path, TYPE_DICTIONARY, "companions")
	if parsed == null:
		return
	var entries = parsed.get("templates", [])
	if typeof(entries) != TYPE_ARRAY:
		return
	for raw in entries:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = raw.duplicate(true)
		var tid := String(entry.get("id", "")).strip_edges()
		if tid.is_empty():
			continue
		_templates.append(entry)
		_templates_by_id[tid] = entry


func get_templates(source_skill_filter: String = "") -> Array:
	var needle := source_skill_filter.strip_edges().to_lower()
	if needle.is_empty():
		return _templates.duplicate(true)
	var out: Array = []
	for entry in _templates:
		if String(entry.get("source_skill", "")).strip_edges().to_lower() == needle:
			out.append(entry.duplicate(true))
	return out


func get_template(template_id: String) -> Dictionary:
	var tid := template_id.strip_edges()
	if _templates_by_id.has(tid):
		return (_templates_by_id[tid] as Dictionary).duplicate(true)
	return {}


func _normalize_companions(character: Dictionary) -> void:
	if not character.has("companions") or typeof(character["companions"]) != TYPE_ARRAY:
		character["companions"] = []
		return
	var cleaned: Array = []
	for item in character["companions"]:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var comp: Dictionary = item
		if String(comp.get("id", "")).strip_edges().is_empty():
			comp["id"] = CampaignSession.new_id()
		if not comp.has("name"):
			comp["name"] = "Companion"
		if not comp.has("active"):
			comp["active"] = true
		if not comp.has("count"):
			comp["count"] = 1
		comp["count"] = maxi(1, AlternityNum.as_int(comp.get("count", 1), 1))
		if not comp.has("slot_cost"):
			comp["slot_cost"] = 0.0
		comp["slot_cost"] = maxf(0.0, AlternityNum.as_float(comp.get("slot_cost", 0.0), 0.0))
		if not comp.has("control_pool"):
			comp["control_pool"] = ""
		if not comp.has("dismiss_label"):
			comp["dismiss_label"] = "Remove / Destroy" if String(comp.get("control_pool", "")) == "animate_dead" else "Dismiss / Remove"
		if not comp.has("durability") or typeof(comp["durability"]) != TYPE_DICTIONARY:
			comp["durability"] = {"stun": 10, "wound": 10, "mortal": 5, "fatigue": 5}
		if not comp.has("damage") or typeof(comp["damage"]) != TYPE_DICTIONARY:
			comp["damage"] = {"stun": 0, "wound": 0, "mortal": 0, "fatigue": 0}
		for track in ["stun", "wound", "mortal", "fatigue"]:
			var cap := maxi(0, AlternityNum.as_int(comp["durability"].get(track, 0)))
			comp["durability"][track] = cap
			comp["damage"][track] = clampi(AlternityNum.as_int(comp["damage"].get(track, 0)), 0, cap)
		if not comp.has("traits") or typeof(comp["traits"]) != TYPE_DICTIONARY:
			comp["traits"] = {}
		if not comp.has("attacks") or typeof(comp["attacks"]) != TYPE_ARRAY:
			comp["attacks"] = []
		if not comp.has("skills") or typeof(comp["skills"]) != TYPE_ARRAY:
			comp["skills"] = []
		if not comp.has("action_check") or typeof(comp["action_check"]) != TYPE_DICTIONARY:
			comp["action_check"] = {"marginal": 10, "ordinary": 9, "good": 4, "amazing": 2}
		comp["actions"] = maxi(1, AlternityNum.as_int(comp.get("actions", 1), 1))
		cleaned.append(comp)
	character["companions"] = cleaned


func companions_for(character: Dictionary, active_only: bool = false) -> Array:
	if not character.has("companions") or typeof(character["companions"]) != TYPE_ARRAY:
		return []
	_normalize_companions(character)
	var out: Array = []
	for item in character.get("companions", []):
		if active_only and not bool(item.get("active", true)):
			continue
		out.append(item)
	return out


func find_companion(character: Dictionary, companion_id: String) -> Dictionary:
	if not character.has("companions") or typeof(character["companions"]) != TYPE_ARRAY:
		return {}
	_normalize_companions(character)
	for item in character.get("companions", []):
		if String(item.get("id", "")) == companion_id:
			return item
	return {}


## Instantiate a companion from a catalog template, automatically applying
## caster-derived bonuses (e.g., Animate Dead Rank 6 / Rank 12 More Durable Zombies ⊗).
func create_from_template(character: Dictionary, template_id: String, overrides: Dictionary = {}) -> Dictionary:
	var tmpl := get_template(template_id)
	if tmpl.is_empty():
		return {}
	var comp := tmpl.duplicate(true)
	comp["id"] = CampaignSession.new_id()
	comp["template_id"] = template_id
	comp["active"] = true
	comp["count"] = maxi(1, AlternityNum.as_int(overrides.get("count", 1), 1))
	comp["duration"] = String(overrides.get("duration", "")).strip_edges()
	comp["commands"] = String(overrides.get("commands", "")).strip_edges()
	comp["notes"] = String(overrides.get("notes", "")).strip_edges()
	comp["durability_bonus_applied"] = 0

	var custom_name := String(overrides.get("name", "")).strip_edges()
	if not custom_name.is_empty():
		comp["name"] = custom_name

	# Apply Animate Dead Rank 6 (+1) / Rank 12 (+2) More Durable Zombies ⊗ bonus
	var parent = _get_parent()
	if parent != null and String(comp.get("control_pool", "")) == "animate_dead":
		var bonus: int = parent.fx.zombie_durability_bonus(character)
		if bonus > 0:
			var dur: Dictionary = comp.get("durability", {})
			for track in ["stun", "wound", "mortal", "fatigue"]:
				dur[track] = AlternityNum.as_int(dur.get(track, 0)) + bonus
			comp["durability"] = dur
			comp["durability_bonus_applied"] = bonus

	comp["damage"] = {"stun": 0, "wound": 0, "mortal": 0, "fatigue": 0}
	return comp


func add_companion(character: Dictionary, companion: Dictionary) -> Dictionary:
	_normalize_companions(character)
	var copy := companion.duplicate(true)
	if String(copy.get("id", "")).strip_edges().is_empty():
		copy["id"] = CampaignSession.new_id()
	character["companions"].append(copy)
	_normalize_companions(character)
	return find_companion(character, String(copy.get("id", ""))).duplicate(true)


func add_from_template(character: Dictionary, template_id: String, overrides: Dictionary = {}) -> Dictionary:
	var comp := create_from_template(character, template_id, overrides)
	if comp.is_empty():
		return {}
	return add_companion(character, comp)


func remove_companion(character: Dictionary, companion_id: String) -> bool:
	_normalize_companions(character)
	var list: Array = character.get("companions", [])
	for i in list.size():
		if String(list[i].get("id", "")) == companion_id:
			list.remove_at(i)
			return true
	return false


func set_companion_active(character: Dictionary, companion_id: String, active: bool) -> bool:
	var comp := find_companion(character, companion_id)
	if comp.is_empty():
		return false
	comp["active"] = active
	return true


func update_companion_meta(character: Dictionary, companion_id: String, updates: Dictionary) -> bool:
	var comp := find_companion(character, companion_id)
	if comp.is_empty():
		return false
	if updates.has("name"):
		var clean_name := String(updates["name"]).strip_edges()
		if not clean_name.is_empty():
			comp["name"] = clean_name
	if updates.has("commands"):
		comp["commands"] = String(updates["commands"]).strip_edges()
	if updates.has("duration"):
		comp["duration"] = String(updates["duration"]).strip_edges()
	if updates.has("notes"):
		comp["notes"] = String(updates["notes"]).strip_edges()
	if updates.has("count"):
		comp["count"] = maxi(1, AlternityNum.as_int(updates["count"], 1))
	return true


# --- Spell-Scoped Control Pool / Brain-Mass Accounting ---------------------

## Computes usage vs. limit for a specific control pool (e.g. "animate_dead").
## Only companions tagged with that exact `control_pool` count toward its cap;
## Druidism animals, Earth Elementals, and Familiars never consume zombie slots.
func pool_usage(character: Dictionary, pool_name: String) -> Dictionary:
	var clean_pool := pool_name.strip_edges().to_lower()
	var used := 0.0
	var count := 0
	for comp in companions_for(character, true):
		if String(comp.get("control_pool", "")).strip_edges().to_lower() != clean_pool:
			continue
		var qty := maxi(1, AlternityNum.as_int(comp.get("count", 1), 1))
		used += AlternityNum.as_float(comp.get("slot_cost", 1.0), 1.0) * float(qty)
		count += qty

	var limit := 0
	var parent = _get_parent()
	if clean_pool == "animate_dead" and parent != null:
		limit = parent.fx.zombie_control_limit(character)

	# Allow tiny float epsilon (e.g. 3 * 0.3333 = 0.9999 vs 1.0)
	var over_limit := limit >= 0 and (used - float(limit)) > 0.01
	return {
		"pool": clean_pool,
		"used": snappedf(used, 0.01),
		"limit": limit,
		"remaining": snappedf(maxf(0.0, float(limit) - used), 0.01),
		"over_limit": over_limit,
		"count": count,
	}


## Check whether adding `count` copies of `template_id` fits within its control pool.
## Designed for Warn + Override: never hard-blocks GM rulings or special FX items.
func check_pool_capacity(character: Dictionary, template_id: String, count: int = 1) -> Dictionary:
	var tmpl := get_template(template_id)
	var pool := String(tmpl.get("control_pool", "")).strip_edges().to_lower()
	if pool.is_empty():
		return {"within_limit": true, "pool": "", "used_after": 0.0, "limit": 0, "warning": ""}
	var current := pool_usage(character, pool)
	var slot_cost := AlternityNum.as_float(tmpl.get("slot_cost", 1.0), 1.0)
	var added := slot_cost * float(maxi(1, count))
	var used_after := snappedf(AlternityNum.as_float(current.get("used", 0.0)) + added, 0.01)
	var limit := AlternityNum.as_int(current.get("limit", 0))
	var within := (used_after - float(limit)) <= 0.01
	var warning := ""
	if not within:
		if limit <= 0:
			warning = "You have 0 %s control slots (skill rank 0). Adding this exceeds your limit (%.2f / %d) — override if permitted by GM." % [pool.replace("_", " ").capitalize(), used_after, limit]
		else:
			warning = "Adding this would use %.2f / %d %s slots (exceeds skill rank cap). You may still override for a GM ruling or FX device." % [used_after, limit, pool.replace("_", " ").capitalize()]
	return {
		"within_limit": within,
		"pool": pool,
		"used_after": used_after,
		"limit": limit,
		"warning": warning,
	}


# --- Damage, Undead Traits & Combat Checks ---------------------------------

func set_companion_damage(character: Dictionary, companion_id: String, track: String, value: int) -> bool:
	var comp := find_companion(character, companion_id)
	if comp.is_empty():
		return false
	if not (track in ["stun", "wound", "mortal", "fatigue"]):
		return false
	var cap := AlternityNum.as_int(comp.get("durability", {}).get(track, 0))
	comp["damage"][track] = clampi(value, 0, cap)
	return true


## Clears stun damage on all active undead companions whose stun vanishes at the
## start of each combat round (Beyond Science p. 82). Returns affected names.
func clear_round_stun(character: Dictionary) -> Array:
	if not character.has("companions") or typeof(character["companions"]) != TYPE_ARRAY:
		return []
	_normalize_companions(character)
	var cleared: Array = []
	for comp in companions_for(character, true):
		var traits: Dictionary = comp.get("traits", {})
		if bool(traits.get("undead_stun_clear", false)):
			var cur_stun := AlternityNum.as_int(comp.get("damage", {}).get("stun", 0))
			if cur_stun > 0:
				comp["damage"]["stun"] = 0
				cleared.append(String(comp.get("name", "Undead")))
	return cleared


## Dazed step penalty for a companion.
## Zombies and other `no_daze` undead are never dazed by stun, wound, or mortal
## damage (Beyond Science p. 82).
func companion_dazed_penalty(companion: Dictionary) -> int:
	var traits: Dictionary = companion.get("traits", {})
	if bool(traits.get("no_daze", false)):
		return 0
	var dur: Dictionary = companion.get("durability", {})
	var dmg: Dictionary = companion.get("damage", {})
	var penalty := 0
	for track in ["stun", "wound", "fatigue"]:
		var max_val := AlternityNum.as_int(dur.get(track, 0))
		var cur_val := AlternityNum.as_int(dmg.get(track, 0))
		if max_val > 0 and cur_val > int(floor(max_val / 2.0)):
			penalty += 1
	var mortal := AlternityNum.as_int(dmg.get("mortal", 0))
	if mortal > 0:
		penalty += mortal
	return penalty


func companion_is_down(companion: Dictionary) -> bool:
	var traits: Dictionary = companion.get("traits", {})
	var dur: Dictionary = companion.get("durability", {})
	var dmg: Dictionary = companion.get("damage", {})
	var max_m := AlternityNum.as_int(dur.get("mortal", 0))
	var cur_m := AlternityNum.as_int(dmg.get("mortal", 0))
	if max_m > 0 and cur_m >= max_m:
		return true
	if bool(traits.get("no_daze", false)):
		# Beyond Science p. 82: zombies continue to fight as long as they have >= 1 mortal point left.
		return false
	for track in ["stun", "wound", "fatigue"]:
		var max_val := AlternityNum.as_int(dur.get(track, 0))
		var cur_val := AlternityNum.as_int(dmg.get(track, 0))
		if max_val > 0 and cur_val >= max_val:
			return true
	return false


func companion_condition(companion: Dictionary) -> String:
	var traits: Dictionary = companion.get("traits", {})
	var dmg: Dictionary = companion.get("damage", {})
	if companion_is_down(companion):
		return "Destroyed" if bool(traits.get("undead_stun_clear", false)) or String(companion.get("category", "")) == "undead" else "Out"
	var total_dmg := (
		AlternityNum.as_int(dmg.get("stun", 0))
		+ AlternityNum.as_int(dmg.get("wound", 0))
		+ AlternityNum.as_int(dmg.get("mortal", 0))
		+ AlternityNum.as_int(dmg.get("fatigue", 0))
	)
	if total_dmg <= 0:
		return "Unhurt"
	if companion_dazed_penalty(companion) > 0:
		return "Dazed (+%d)" % companion_dazed_penalty(companion)
	return "Damaged"


func companion_action_check(companion: Dictionary) -> Dictionary:
	var ac: Dictionary = companion.get("action_check", {})
	var ordinary := AlternityNum.as_int(ac.get("ordinary", 9), 9)
	var good := AlternityNum.as_int(ac.get("good", int(floor(ordinary / 2.0))))
	var amazing := AlternityNum.as_int(ac.get("amazing", int(floor(good / 2.0))))
	var dazed := companion_dazed_penalty(companion)
	var breakdown: Array = []
	if dazed > 0:
		breakdown.append({
			"source": "Damage / Dazed",
			"step": dazed,
			"detail": "Companion damage penalty (+%d step%s)." % [dazed, "" if dazed == 1 else "s"],
		})
	var parent = _get_parent()
	var die: String = parent.action_step_die(dazed) if parent != null else "+d0"
	return {
		"marginal": AlternityNum.as_int(ac.get("marginal", ordinary + 1), ordinary + 1),
		"ordinary": ordinary,
		"good": good,
		"amazing": amazing,
		"actions": maxi(1, AlternityNum.as_int(companion.get("actions", 1), 1)),
		"step": dazed,
		"step_breakdown": breakdown,
		"die": die,
	}


func companion_attack_check(companion: Dictionary, attack_index: int) -> Dictionary:
	var attacks: Array = companion.get("attacks", [])
	if attack_index < 0 or attack_index >= attacks.size():
		return {}
	var atk: Dictionary = attacks[attack_index]
	var ordinary := AlternityNum.as_int(atk.get("ordinary", 10), 10)
	var good := AlternityNum.as_int(atk.get("good", int(floor(ordinary / 2.0))))
	var amazing := AlternityNum.as_int(atk.get("amazing", int(floor(good / 2.0))))
	var dazed := companion_dazed_penalty(companion)
	var breakdown: Array = []
	if dazed > 0:
		breakdown.append({
			"source": "Damage / Dazed",
			"step": dazed,
			"detail": "Companion damage penalty (+%d step%s)." % [dazed, "" if dazed == 1 else "s"],
		})
	var parent = _get_parent()
	var die: String = parent.action_step_die(dazed) if parent != null else "+d0"
	return {
		"name": String(atk.get("name", "Attack")),
		"ordinary": ordinary,
		"good": good,
		"amazing": amazing,
		"step": dazed,
		"step_breakdown": breakdown,
		"die": die,
		"damage": String(atk.get("damage", "")),
		"type": String(atk.get("type", "LI/O")),
		"range": String(atk.get("range", "Melee")),
	}


func companion_skill_check(companion: Dictionary, skill_index: int) -> Dictionary:
	var skills_list: Array = companion.get("skills", [])
	if skill_index < 0 or skill_index >= skills_list.size():
		return {}
	var sk: Dictionary = skills_list[skill_index]
	var ordinary := AlternityNum.as_int(sk.get("ordinary", 10), 10)
	var good := AlternityNum.as_int(sk.get("good", int(floor(ordinary / 2.0))))
	var amazing := AlternityNum.as_int(sk.get("amazing", int(floor(good / 2.0))))
	var dazed := companion_dazed_penalty(companion)
	var breakdown: Array = []
	if dazed > 0:
		breakdown.append({
			"source": "Damage / Dazed",
			"step": dazed,
			"detail": "Companion damage penalty (+%d step%s)." % [dazed, "" if dazed == 1 else "s"],
		})
	var parent = _get_parent()
	var die: String = parent.action_step_die(dazed) if parent != null else "+d0"
	return {
		"name": String(sk.get("name", "Skill")),
		"ordinary": ordinary,
		"good": good,
		"amazing": amazing,
		"step": dazed,
		"step_breakdown": breakdown,
		"die": die,
	}
