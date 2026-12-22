class_name AlternityRules
extends "res://scripts/alternity_rules_constants.gd"

# Sub-modules
var mutations = preload('res://scripts/alternity_rules_mutations.gd').new(self)
var cybertech = preload('res://scripts/alternity_rules_cybertech.gd').new(self)
var equipment = preload('res://scripts/alternity_rules_equipment.gd').new(self)
var combat = preload('res://scripts/alternity_rules_combat.gd').new(self)
var achievements = preload('res://scripts/alternity_rules_achievements.gd').new(self)
var fx = preload('res://scripts/alternity_rules_fx.gd').new(self)
var companions = preload('res://scripts/alternity_rules_companions.gd').new(self)
var track = preload('res://scripts/alternity_rules_track.gd').new(self)

# Delegation wrappers removed. Sub-modules are exposed directly.


var _cached_summary: Dictionary = {}
var _last_character_hash: int = 0

func clear_cache() -> void:
	_cached_summary.clear()
	_last_character_hash = 0

var data: Dictionary = {}
var species: Array = []
var species_by_id: Dictionary = {}
var professions_by_id: Dictionary = {}
var perks_by_id: Dictionary = {}
var flaws_by_id: Dictionary = {}
var skills: Array = []
var equipment_sources: Array = []
var equipment_catalog: Array = []
var equipment_by_id: Dictionary = {}
var achievement_profiles: Array = []
var achievement_sources: Array = []
var achievement_rules: Array = []
var achievement_catalog: Array = []
var achievements_by_id: Dictionary = {}
var mutation_rules: Array = []
var mutation_origins: Array = []
var mutation_origins_by_id: Dictionary = {}
var mutation_uniqueness_by_id: Dictionary = {}
var mutation_advantages: Array = []
var mutation_drawbacks: Array = []
var mutation_advantages_by_id: Dictionary = {}
var mutation_drawbacks_by_id: Dictionary = {}
var cybertech_catalog: Array = []
var cybertech_catalog_by_id: Dictionary = {}
var skills_by_id: Dictionary = {}
var broad_skills: Array = []
var specialty_skills_by_broad_id: Dictionary = {}
var fx_broad_skills: Array = []
var fx_broad_skills_by_name: Dictionary = {}
var fx_specialty_skills_by_broad: Dictionary = {}
var fx_specialty_skills_by_name: Dictionary = {}
var skills_by_name: Dictionary = {}
var career_packages: Array = []
var career_packages_by_id: Dictionary = {}


func _load_json_data(path: String, expected_type: int, label: String, log_errors: bool = true) -> Variant:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		if log_errors:
			push_error("Unable to load Alternity %s data: %s" % [label, path])
		return null
	var parsed = JSON.parse_string(file.get_as_text())
	if typeof(parsed) != expected_type:
		if log_errors:
			push_error("Alternity %s data is not valid JSON: %s" % [label, path])
		return null
	return parsed


func load_core_data(path := "res://data/rules/alternity_core.json") -> void:
	var parsed = _load_json_data(path, TYPE_DICTIONARY, "rule")
	if parsed == null:
		return

	data = parsed
	species = data.get("species", [])
	skills = data.get("skills", [])
	_index_constants()
	_load_psionics_catalog()
	_index_skills()
	_load_equipment_catalog()
	_load_achievement_catalog()
	_load_mutation_catalog()
	_load_cybertech_catalog()
	_load_fx_catalog()
	_load_career_packages_catalog()
	companions.load_templates()


func _index_constants() -> void:
	species_by_id.clear()
	for item in species:
		var item_id := _as_int(item.get("id", -1))
		if item_id != -1:
			species_by_id[item_id] = item

	professions_by_id.clear()
	for item in PROFESSION_DEFINITIONS:
		var item_id := _as_int(item.get("id", -1))
		if item_id != -1:
			professions_by_id[item_id] = item

	perks_by_id.clear()
	for item in PERK_DEFINITIONS:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var item_id := String(item.get("id", ""))
		if not item_id.is_empty():
			perks_by_id[item_id] = item

	flaws_by_id.clear()
	for item in FLAW_DEFINITIONS:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var item_id := String(item.get("id", ""))
		if not item_id.is_empty():
			flaws_by_id[item_id] = item


func _load_equipment_catalog(path := "res://data/rules/equipment_core.json") -> void:
	equipment_sources.clear()
	equipment_catalog.clear()
	equipment_by_id.clear()

	var parsed = _load_json_data(path, TYPE_DICTIONARY, "equipment")
	if parsed == null:
		return

	equipment_sources = parsed.get("sources", [])
	equipment_catalog = parsed.get("items", [])
	_index_equipment()


func _load_achievement_catalog(path := "res://data/rules/achievements_core.json") -> void:
	achievement_profiles.clear()
	achievement_sources.clear()
	achievement_rules.clear()
	achievement_catalog.clear()
	achievements_by_id.clear()

	var parsed = _load_json_data(path, TYPE_DICTIONARY, "achievement")
	if parsed == null:
		return

	achievement_profiles = parsed.get("profiles", [])
	achievement_sources = parsed.get("sources", [])
	achievement_rules = parsed.get("rules", [])
	achievement_catalog = parsed.get("items", [])
	_index_achievements()


func _load_mutation_catalog(path := "res://data/rules/mutations_core.json") -> void:
	mutation_rules.clear()
	mutation_origins.clear()
	mutation_origins_by_id.clear()
	mutation_uniqueness_by_id.clear()
	mutation_advantages.clear()
	mutation_drawbacks.clear()
	mutation_advantages_by_id.clear()
	mutation_drawbacks_by_id.clear()

	var parsed = _load_json_data(path, TYPE_DICTIONARY, "mutation")
	if parsed == null:
		return

	mutation_rules = parsed.get("rules", [])
	mutation_origins = parsed.get("origins", [])
	for item_value in mutation_origins:
		if typeof(item_value) != TYPE_DICTIONARY:
			continue
		var item: Dictionary = item_value
		var item_id := String(item.get("id", ""))
		if not item_id.is_empty():
			mutation_origins_by_id[item_id] = item

			var uniqueness_dict: Dictionary = {}
			for uniqueness_value in item.get("uniqueness", []):
				if typeof(uniqueness_value) != TYPE_DICTIONARY:
					continue
				var uniqueness: Dictionary = uniqueness_value
				var uniqueness_id := String(uniqueness.get("id", ""))
				if not uniqueness_id.is_empty():
					uniqueness_dict[uniqueness_id] = uniqueness
			mutation_uniqueness_by_id[item_id] = uniqueness_dict

	mutation_advantages = parsed.get("advantages", [])
	mutation_drawbacks = parsed.get("drawbacks", [])
	for item_value in mutation_advantages:
		if typeof(item_value) != TYPE_DICTIONARY:
			continue
		var item: Dictionary = item_value
		var item_id := String(item.get("id", ""))
		if not item_id.is_empty():
			mutation_advantages_by_id[item_id] = item
	for item_value in mutation_drawbacks:
		if typeof(item_value) != TYPE_DICTIONARY:
			continue
		var item: Dictionary = item_value
		var item_id := String(item.get("id", ""))
		if not item_id.is_empty():
			mutation_drawbacks_by_id[item_id] = item


func _load_cybertech_catalog(path := "res://data/rules/cybertech_core.json") -> void:
	cybertech_catalog.clear()
	cybertech_catalog_by_id.clear()

	var parsed = _load_json_data(path, TYPE_ARRAY, "cybertech")
	if parsed == null:
		return

	cybertech_catalog = parsed
	for item_value in cybertech_catalog:
		if typeof(item_value) != TYPE_DICTIONARY:
			continue
		var item: Dictionary = item_value
		var item_id := String(item.get("id", ""))
		if not item_id.is_empty():
			cybertech_catalog_by_id[item_id] = item


func _load_fx_catalog(path := "res://data/rules/fx_core.json") -> void:
	fx_broad_skills.clear()
	fx_broad_skills_by_name.clear()
	fx_specialty_skills_by_broad.clear()
	fx_specialty_skills_by_name.clear()

	var parsed = _load_json_data(path, TYPE_DICTIONARY, "fx")
	if parsed == null:
		return

	var broad_dict = parsed.get("broad_skills", {})
	for key in broad_dict.keys():
		var broad = broad_dict[key]
		var b_name := String(broad.get("name", ""))
		fx_broad_skills.append(broad)
		fx_broad_skills_by_name[b_name] = broad
		fx_broad_skills_by_name[key] = broad
		fx_broad_skills_by_name[b_name.to_lower()] = broad
		fx_broad_skills_by_name[key.to_lower()] = broad
		fx_specialty_skills_by_broad[b_name] = []
		
	var spec_dict = parsed.get("specialty_skills", {})
	for key in spec_dict.keys():
		var spec = spec_dict[key]
		var s_name := String(spec.get("name", ""))
		fx_specialty_skills_by_name[s_name] = spec
		fx_specialty_skills_by_name[key] = spec
		fx_specialty_skills_by_name[s_name.to_lower()] = spec
		fx_specialty_skills_by_name[key.to_lower()] = spec
		var broad_name = String(spec.get("broad_skill", ""))
		if fx_specialty_skills_by_broad.has(broad_name):
			fx_specialty_skills_by_broad[broad_name].append(spec)


func _load_career_packages_catalog(path := "res://data/rules/career_packages.json") -> void:
	career_packages.clear()
	career_packages_by_id.clear()

	var parsed = _load_json_data(path, TYPE_DICTIONARY, "career packages", false)
	if parsed == null:
		return

	career_packages = parsed.get("packages", [])
	for pkg in career_packages:
		if typeof(pkg) == TYPE_DICTIONARY:
			var pkg_id := String(pkg.get("id", ""))
			if not pkg_id.is_empty():
				career_packages_by_id[pkg_id] = pkg


func _load_psionics_catalog(path := "res://data/rules/psionics_core.json") -> void:
	var parsed = _load_json_data(path, TYPE_DICTIONARY, "psionics")
	if parsed == null:
		return

	var psionics_skills: Array = parsed.get("skills", [])
	skills.append_array(psionics_skills)


func default_character() -> Dictionary:
	return {
		"hero_name": "New Hero",
		"player_name": "",
		"career": "",
		"notes": "",
		"setting": data.get("setting", "Core"),
		"achievement_level": 1,
		"achievement_points": 0,
		"achievement_points_available": 0,
		"achievement_points_spent_other": 0,
		"species_id": 0,
		"profession_id": 0,
		"age_category": "young_adult",
		"fx_campaign_scale": FX_CAMPAIGN_SCALE_DEFAULT,
		"abilities": {
			"STR": 10,
			"DEX": 10,
			"CON": 10,
			"INT": 10,
			"WIL": 10,
			"PER": 10,
		},
		"sold_species_skills": [],
		"heightened_ability_stat": "",
		"fx_mastery_skill": "",
		"fx_awareness_type": "",
		"fx_resistance_type": "",
		"track_terrains": [],
		"track_attempt_failures": 0,
		"skill_ranks_at_level": {},
		"selected_skills": {},
		"selected_perks": {},
		"selected_flaws": {},
		"selected_achievements": [],
		"mutations": {
			"generation_mode": "random",
			"origin": "engineered",
			"uniqueness": "engineered_community",
			"advantage_points": 0,
			"drawback_points": 0,
			"advantage_distribution": {},
			"drawback_distribution": {},
			"advantages": [],
			"drawbacks": [],
		},
		"optional_rules": {
			"2a": false,
			"2b": false,
			"2c": false,
		},
		"supplements": _default_supplements(),
		"damage": {
			"stun": 0,
			"wound": 0,
			"mortal": 0,
			"fatigue": 0,
		},
		"last_resorts_used": 0,
		"psionic_energy_used": 0,
		"equipment": {
			"carried": [],
			"custom_items": [],
		},
	}


func ensure_character_shape(character: Dictionary) -> Dictionary:
	if not character.has("abilities") or typeof(character["abilities"]) != TYPE_DICTIONARY:
		character["abilities"] = {}
	for ability in ABILITIES:
		if not character["abilities"].has(ability):
			character["abilities"][ability] = 10

	if not character.has("age_category") or String(character["age_category"]).strip_edges().is_empty():
		character["age_category"] = "young_adult"
	if not character.has("fx_campaign_scale") or fx_campaign_scale(character).is_empty():
		character["fx_campaign_scale"] = FX_CAMPAIGN_SCALE_DEFAULT
	if not character.has("heightened_ability_stat"):
		character["heightened_ability_stat"] = ""
	if not character.has("fx_mastery_skill"):
		character["fx_mastery_skill"] = ""
	if not character.has("track_terrains") or typeof(character.get("track_terrains")) != TYPE_ARRAY:
		character["track_terrains"] = []
	if not character.has("track_attempt_failures"):
		character["track_attempt_failures"] = 0
	else:
		character["track_attempt_failures"] = clampi(_as_int(character.get("track_attempt_failures", 0)), 0, AlternityRulesTrack.MAX_FAILURES)
	if not character.has("fx_awareness_type"):
		character["fx_awareness_type"] = ""
	if not character.has("fx_resistance_type"):
		character["fx_resistance_type"] = ""

	# Normalize achievement points and level first: skill rank clamping below
	# depends on the achievement level being up to date.
	character["achievement_points"] = max(0, _as_int(character.get("achievement_points", 0)))
	var previous_level := _as_int(character.get("achievement_level", 1), 1)
	character["achievement_level"] = achievements.achievement_level_for_points(_as_int(character.get("achievement_points", 0)))
	# Reaching a new level starts a fresh one-rank allowance for every skill.
	if _as_int(character.get("achievement_level", 1), 1) > previous_level:
		snapshot_skill_ranks(character)
	character["achievement_points_spent_other"] = max(0, _as_int(character.get("achievement_points_spent_other", 0)))

	# Migrate saves written with the old dotted character keys.
	if character.has("achievements.selected_achievements"):
		if not character.has("selected_achievements") and typeof(character["achievements.selected_achievements"]) == TYPE_ARRAY:
			character["selected_achievements"] = character["achievements.selected_achievements"]
		character.erase("achievements.selected_achievements")
	character.erase("achievements.achievement_points_available")

	if character.has("custom_skills"):
		_normalize_custom_skills(character)

	if not character.has("selected_skills") or typeof(character["selected_skills"]) != TYPE_DICTIONARY:
		character["selected_skills"] = {}
	else:
		_normalize_selected_skills(character)
	if not character.has("sold_species_skills") or typeof(character["sold_species_skills"]) != TYPE_ARRAY:
		character["sold_species_skills"] = []
	else:
		# Deduplicated as well as coerced. A real saved character carries
		# [43, 43, 3] -- the old UI could record the same species broad as sold
		# twice. It does not double-count today, because the budget walks the
		# species' free ids and asks whether each is in this list rather than
		# summing the list, but it is corruption and it should not persist.
		var norm_sold := []
		for s_id in character["sold_species_skills"]:
			var sold_id := _as_int(s_id)
			if not norm_sold.has(sold_id):
				norm_sold.append(sold_id)
		character["sold_species_skills"] = norm_sold

	# Where each specialty stood when the hero reached their current level. A
	# specialty may gain one rank per level, and "one rank" has to be measured
	# from somewhere fixed -- measured from the live rank instead, a player could
	# climb 3 to 4 to 5 in a single sitting, each step legal on its own.
	#
	# A character saved before this existed is seeded from their present ranks,
	# which lets every skill gain its next rank and takes nothing away.
	if not character.has("skill_ranks_at_level") or typeof(character["skill_ranks_at_level"]) != TYPE_DICTIONARY:
		character["skill_ranks_at_level"] = _skill_rank_snapshot(character)
	else:
		var norm_snapshot := {}
		for key in character["skill_ranks_at_level"]:
			norm_snapshot[str(_as_int(key))] = _as_int(character["skill_ranks_at_level"][key])
		character["skill_ranks_at_level"] = norm_snapshot

	if not character.has("selected_perks") or typeof(character["selected_perks"]) != TYPE_DICTIONARY:
		character["selected_perks"] = {}
	else:
		_normalize_selected_character_options(character, "selected_perks", PERK_DEFINITIONS, "cost_options")
	if not character.has("selected_flaws") or typeof(character["selected_flaws"]) != TYPE_DICTIONARY:
		character["selected_flaws"] = {}
	else:
		_normalize_selected_character_options(character, "selected_flaws", FLAW_DEFINITIONS, "bonus_options")
	if not character.has("selected_achievements") or typeof(character["selected_achievements"]) != TYPE_ARRAY:
		character["selected_achievements"] = []
	else:
		achievements._normalize_selected_achievements(character)
	if not character.has("mutations") or typeof(character["mutations"]) != TYPE_DICTIONARY:
		character["mutations"] = {}
	mutations._normalize_mutations(character)
	if not character.has("cybertech") or typeof(character["cybertech"]) != TYPE_DICTIONARY:
		character["cybertech"] = {}
	cybertech._normalize_cybertech(character)
	if not character.has("fx") or typeof(character["fx"]) != TYPE_DICTIONARY:
		character["fx"] = {}
	fx._normalize_fx(character)
	if character.has("companions"):
		companions._normalize_companions(character)
	if not character.has("optional_rules") or typeof(character["optional_rules"]) != TYPE_DICTIONARY:
		character["optional_rules"] = {}
	for rule in OPTIONAL_RULES:
		var rule_id := String(rule.get("id", ""))
		if not character["optional_rules"].has(rule_id):
			character["optional_rules"][rule_id] = false
	if not character.has("supplements") or typeof(character["supplements"]) != TYPE_DICTIONARY:
		character["supplements"] = {}
	# Each supplement's own default, not false. A character saved before the field
	# existed has no opinion about Beyond Science, and reading that silence as "off"
	# would take nineteen of their twenty-one FX schools away on next load.
	for supplement in SUPPLEMENTS:
		var supplement_id := String(supplement.get("id", ""))
		if not character["supplements"].has(supplement_id):
			character["supplements"][supplement_id] = bool(supplement.get("default", false))
	if not character.has("species_id"):
		character["species_id"] = 0
	if not character.has("profession_id"):
		character["profession_id"] = 0
	if not character.has("notes"):
		character["notes"] = ""
	character["notes"] = String(character.get("notes", ""))
	character["achievement_points_available"] = achievements.achievement_points_available(character)
	if not character.has("damage") or typeof(character["damage"]) != TYPE_DICTIONARY:
		character["damage"] = {}
	for damage_type in ["stun", "wound", "mortal", "fatigue"]:
		if not character["damage"].has(damage_type):
			character["damage"][damage_type] = 0
	if not character.has("last_resorts_used"):
		character["last_resorts_used"] = 0
	if not character.has("psionic_energy_used"):
		character["psionic_energy_used"] = 0
	if not character.has("last_resorts_rebought"):
		character["last_resorts_rebought"] = 0
	if not character.has("equipment") or typeof(character["equipment"]) != TYPE_DICTIONARY:
		character["equipment"] = {}
	equipment._normalize_equipment(character)
	clamp_trackers(character)
	return character



func get_species_by_id(species_id: int) -> Dictionary:
	if species_by_id.has(species_id):
		return species_by_id[species_id]
	return species[0] if not species.is_empty() else {}


func get_profession_by_id(profession_id: int) -> Dictionary:
	if professions_by_id.has(profession_id):
		return professions_by_id[profession_id]
	return PROFESSION_DEFINITIONS[0] if not PROFESSION_DEFINITIONS.is_empty() else {}


const CUSTOM_SKILL_ID_BASE := 100000


func is_custom_skill(skill: Dictionary) -> bool:
	return bool(skill.get("custom", false)) or _as_int(skill.get("id", -1), -1) >= CUSTOM_SKILL_ID_BASE


func custom_skills(character: Dictionary) -> Array:
	var raw_list = character.get("custom_skills", [])
	if typeof(raw_list) != TYPE_ARRAY:
		return []
	var out: Array = []
	for item in raw_list:
		if typeof(item) == TYPE_DICTIONARY:
			out.append(item)
	return out


func get_skill_by_id(skill_id: int, character: Dictionary = {}) -> Dictionary:
	if skills_by_id.has(skill_id):
		return skills_by_id[skill_id]
	if not character.is_empty() and skill_id >= CUSTOM_SKILL_ID_BASE:
		for custom in custom_skills(character):
			if _as_int(custom.get("id", -1), -1) == skill_id:
				return custom
	var feat_ability := feat_check_ability_for_id(skill_id)
	if not feat_ability.is_empty():
		return feat_check_skill(feat_ability)
	return {}


## Resolve a check target back to a skill dictionary, supporting numbered skills,
## custom skills, ability feat checks, and FX broad/specialty skills (whose id is -1).
func resolve_check_skill(
	skill_id: int,
	fx_skill_name: String = "",
	skill_label_text: String = "",
	character: Dictionary = {}
) -> Dictionary:
	if skill_id >= 0:
		return get_skill_by_id(skill_id, character)
	if fx != null:
		var candidates: Array[String] = []
		var trimmed_fx := fx_skill_name.strip_edges()
		if not trimmed_fx.is_empty():
			candidates.append(trimmed_fx)
		var trimmed_label := skill_label_text.strip_edges()
		if not trimmed_label.is_empty():
			var sep := trimmed_label.find(" - ")
			if sep >= 0:
				var after := trimmed_label.substr(sep + 3).strip_edges()
				if not after.is_empty() and not candidates.has(after):
					candidates.append(after)
			if not candidates.has(trimmed_label):
				candidates.append(trimmed_label)
		for candidate in candidates:
			var spec: Dictionary = fx.get_specialty_skill(candidate)
			if not spec.is_empty():
				var out := spec.duplicate(true)
				out["type"] = "specialty"
				return out
			var broad: Dictionary = fx.get_broad_skill(candidate)
			if not broad.is_empty():
				var out := broad.duplicate(true)
				out["type"] = "broad"
				return out
	return {}


func broad_skills_for_character(character: Dictionary) -> Array:
	var out: Array = []
	for broad in broad_skills:
		if typeof(broad) == TYPE_DICTIONARY:
			out.append(broad)
	for custom in custom_skills(character):
		if String(custom.get("type", "")) == "broad":
			out.append(custom)
	out.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
	return out


func specialty_skills_for_broad(character: Dictionary, broad_id: int) -> Array:
	var out: Array = []
	for spec in specialty_skills_by_broad_id.get(broad_id, []):
		if typeof(spec) == TYPE_DICTIONARY:
			out.append(spec)
	for custom in custom_skills(character):
		if String(custom.get("type", "")) == "specialty" and _as_int(custom.get("broad_id", -1), -1) == broad_id:
			out.append(custom)
	out.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
	return out


func standalone_custom_specialties(character: Dictionary) -> Array:
	var out: Array = []
	for custom in custom_skills(character):
		if String(custom.get("type", "")) == "specialty" and _as_int(custom.get("broad_id", -1), -1) < 0:
			out.append(custom)
	out.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
	return out


func add_custom_skill(character: Dictionary, definition: Dictionary, auto_select: bool = true) -> Dictionary:
	var skill_name := String(definition.get("name", "")).strip_edges()
	if skill_name.is_empty():
		return {"ok": false, "reason": "Skill name is required."}

	var existing: Array = custom_skills(character)
	var skill_id := _next_custom_skill_id(existing)
	var skill_type := "broad" if String(definition.get("type", "specialty")).strip_edges().to_lower() == "broad" else "specialty"
	var broad_id := -1
	var broad_name := ""
	var ability := String(definition.get("stat", definition.get("ability", "INT"))).strip_edges().to_upper()
	if not ABILITIES.has(ability):
		ability = "INT"

	if skill_type == "specialty":
		var requested_broad_id := _as_int(definition.get("broad_id", -1), -1)
		if requested_broad_id >= 0:
			var parent_broad := get_skill_by_id(requested_broad_id, character)
			if not parent_broad.is_empty() and String(parent_broad.get("type", "")) == "broad":
				broad_id = requested_broad_id
				broad_name = String(parent_broad.get("name", ""))
				var parent_stat := String(parent_broad.get("stat", ability)).strip_edges().to_upper()
				if ABILITIES.has(parent_stat):
					ability = parent_stat

	var price := maxi(1, _as_int(definition.get("base_price", definition.get("cost", 3)), 3))
	var description := String(definition.get("description", "")).strip_edges()
	var untrained := bool(definition.get("untrained", true))

	var entry := {
		"id": skill_id,
		"name": skill_name,
		"type": skill_type,
		"stat": ability,
		"broad_id": broad_id,
		"base_price": price,
		"description": description,
		"untrained": untrained,
		"professions": "",
		"custom": true,
	}
	if not broad_name.is_empty():
		entry["broad_name"] = broad_name

	existing.append(entry)
	character["custom_skills"] = existing
	if auto_select:
		set_skill_rank(character, skill_id, 1)
	return {"ok": true, "id": skill_id, "skill": entry}


func remove_custom_skill(character: Dictionary, skill_id: int) -> void:
	if skill_id < CUSTOM_SKILL_ID_BASE:
		return
	var existing: Array = custom_skills(character)
	var kept: Array = []
	var removed_ids: Array = [skill_id]
	for item in existing:
		var item_id := _as_int(item.get("id", -1), -1)
		var parent_id := _as_int(item.get("broad_id", -1), -1)
		if item_id == skill_id or parent_id == skill_id:
			if not removed_ids.has(item_id):
				removed_ids.append(item_id)
			continue
		kept.append(item)

	var selected: Dictionary = character.get("selected_skills", {})
	var snapshot: Dictionary = character.get("skill_ranks_at_level", {})
	for rid in removed_ids:
		selected.erase(str(rid))
		snapshot.erase(str(rid))
	character["selected_skills"] = selected
	character["skill_ranks_at_level"] = snapshot

	if kept.is_empty():
		character.erase("custom_skills")
	else:
		character["custom_skills"] = kept


func _next_custom_skill_id(custom_list: Array) -> int:
	var max_id := CUSTOM_SKILL_ID_BASE
	for item in custom_list:
		if typeof(item) == TYPE_DICTIONARY:
			max_id = maxi(max_id, _as_int(item.get("id", CUSTOM_SKILL_ID_BASE), CUSTOM_SKILL_ID_BASE))
	return max_id + 1


func _normalize_custom_skills(character: Dictionary) -> void:
	var raw_list = character.get("custom_skills", [])
	if typeof(raw_list) != TYPE_ARRAY:
		character.erase("custom_skills")
		return
	var normalized: Array = []
	var seen_ids := {}
	for item in raw_list:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var entry: Dictionary = item
		var skill_name := String(entry.get("name", "")).strip_edges()
		if skill_name.is_empty():
			continue
		var skill_id := _as_int(entry.get("id", -1), -1)
		if skill_id < CUSTOM_SKILL_ID_BASE or seen_ids.has(skill_id):
			skill_id = _next_custom_skill_id(normalized)
		seen_ids[skill_id] = true

		var skill_type := "broad" if String(entry.get("type", "specialty")).strip_edges().to_lower() == "broad" else "specialty"
		var ability := String(entry.get("stat", entry.get("ability", "INT"))).strip_edges().to_upper()
		if not ABILITIES.has(ability):
			ability = "INT"
		var broad_id := -1 if skill_type == "broad" else _as_int(entry.get("broad_id", -1), -1)
		var price := maxi(1, _as_int(entry.get("base_price", entry.get("cost", 3)), 3))
		var row := {
			"id": skill_id,
			"name": skill_name,
			"type": skill_type,
			"stat": ability,
			"broad_id": broad_id,
			"base_price": price,
			"description": String(entry.get("description", "")).strip_edges(),
			"untrained": bool(entry.get("untrained", true)),
			"professions": String(entry.get("professions", "")),
			"custom": true,
		}
		var broad_name := String(entry.get("broad_name", "")).strip_edges()
		if skill_type == "specialty" and broad_id >= 0:
			var parent_broad := get_skill_by_id(broad_id)
			if parent_broad.is_empty():
				for prior in normalized:
					if _as_int(prior.get("id", -1), -1) == broad_id:
						parent_broad = prior
						break
			if not parent_broad.is_empty():
				broad_name = String(parent_broad.get("name", broad_name))
				var parent_stat := String(parent_broad.get("stat", ability)).strip_edges().to_upper()
				if ABILITIES.has(parent_stat):
					row["stat"] = parent_stat
		if not broad_name.is_empty() and skill_type == "specialty":
			row["broad_name"] = broad_name
		normalized.append(row)

	if normalized.is_empty():
		character.erase("custom_skills")
	else:
		character["custom_skills"] = normalized


func feat_check_ability_for_id(skill_id: int) -> String:
	for ability in ABILITIES:
		if _as_int(FEAT_CHECK_IDS.get(ability, -1), -1) == skill_id:
			return String(ability)
	return ""


func feat_check_skill(ability: String) -> Dictionary:
	var key := ability.strip_edges().to_upper()
	if not FEAT_CHECK_IDS.has(key):
		return {}
	return {
		"id": _as_int(FEAT_CHECK_IDS[key]),
		"name": "%s Feat Check" % String(ABILITY_NAMES.get(key, key)),
		"stat": key,
		"ability": key,
		"type": "feat",
		"untrained": true,
	}


func feat_check_skills() -> Array:
	var out: Array = []
	for ability in ABILITIES:
		var entry := feat_check_skill(String(ability))
		if not entry.is_empty():
			out.append(entry)
	return out


func is_feat_check_skill(skill: Dictionary) -> bool:
	return String(skill.get("type", "")) == "feat"


func get_equipment_item_by_id(item_id: String) -> Dictionary:
	return equipment_by_id.get(item_id, {})


func get_achievement_by_id(achievement_id: String) -> Dictionary:
	return achievements_by_id.get(achievement_id, {})


func get_mutation_advantage_by_id(mutation_id: String) -> Dictionary:
	return mutation_advantages_by_id.get(mutation_id, {})


func get_mutation_drawback_by_id(drawback_id: String) -> Dictionary:
	return mutation_drawbacks_by_id.get(drawback_id, {})


## Broad skills whose specialties may carry the Combat Spec situation bonus.
##
## Armor Operation, Heavy Weapons, Melee Weapons, Unarmed Attack, Modern Ranged
## Weapons, Primitive Ranged Weapons. Source: Player's Handbook p. 30.
const COMBAT_SPEC_BONUS_BROAD_IDS := [0, 8, 11, 15, 30, 34]


## Specialties a Combat Spec may choose for their bonus, sorted by name.
##
## The eligibility list was previously inlined in the Basics renderer, which put
## a rules citation inside the UI and meant any other view offering the choice
## would have to repeat it.
func combat_spec_bonus_specialties(_character: Dictionary = {}) -> Array:
	var out: Array = []
	for skill in skills:
		if typeof(skill) != TYPE_DICTIONARY:
			continue
		if String(skill.get("type", "")) != "specialty":
			continue
		if COMBAT_SPEC_BONUS_BROAD_IDS.has(AlternityNum.as_int(skill.get("broad_id", -1), -1)):
			out.append(skill)
	out.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
	return out


## Whether a catalog entry is available to this character, by its own "setting".
##
## Every gated catalog repeats the same idiom: read the entry's setting, treat
## an empty one as always available, otherwise ask is_setting_available. That is
## five call sites already (FX broads and specialties, mutation advantages and
## drawbacks, and random mutation rolling), and every migrated tab that shows a
## catalog would add another chance to forget it.
##
## Filtering belongs at the catalog boundary, not in each view: a tab that omits
## the check does not fail loudly, it just quietly offers Dark Matter content in
## a Core campaign.
func is_entry_available(character: Dictionary, entry: Dictionary) -> bool:
	var req_species := String(entry.get("required_species", "")).strip_edges()
	if not req_species.is_empty():
		var sp := get_species_by_id(_as_int(character.get("species_id", -1)))
		if String(sp.get("name", "")) != req_species:
			return false
	if is_dark_matter(character):
		var tier := String(entry.get("tier", ""))
		if tier == "Amazing" or tier == "Extreme":
			return false
	# Both gates, and an entry may carry either or neither. A supplement entry is
	# available in any setting the table plays, so long as the book is on the
	# table; a setting entry is available in that setting whatever books are out.
	var supplement := String(entry.get("supplement", "")).strip_edges()
	if not supplement.is_empty() and not supplement_enabled(character, supplement):
		return false
	var required := String(entry.get("setting", "")).strip_edges()
	if required.is_empty():
		return true
	return is_setting_available(character, required)


## Every species is available in every campaign.
##
## Setting labels remain useful catalog metadata, but the character builder does
## not enforce campaign fiction. The GM reviews whether a species fits the table.
func available_species(_character: Dictionary) -> Array:
	var out: Array = []
	for entry in species:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		out.append(entry)
	return out


## Whether the selected profession includes formal Adept training.
##
## This is profession data, not an FX-tab mode. Beyond Science makes Adept a
## profession and explicitly lets Diplomat take it as a secondary profession.
func is_adept_profession(character: Dictionary) -> bool:
	var profession := get_profession_by_id(_as_int(character.get("profession_id", 0)))
	return (
		String(profession.get("code", "")) == "A"
		or String(profession.get("secondary_code", "")) == "A"
	)


func is_primary_adept_profession(character: Dictionary) -> bool:
	var profession := get_profession_by_id(_as_int(character.get("profession_id", 0)))
	return String(profession.get("code", "")) == "A"


## Every profession is available in every campaign.
##
## Supplements and settings still determine rules and catalog content, but they
## never remove a profession from character creation. The GM owns setting fit.
func available_professions(_character: Dictionary) -> Array:
	var out: Array = []
	for entry in PROFESSION_DEFINITIONS:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		out.append(entry)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return _as_int(a.get("id", -1), -1) < _as_int(b.get("id", -1), -1))
	return out


## Filter a catalog to the entries this character's setting permits.
func available_entries(character: Dictionary, entries: Array) -> Array:
	var out: Array = []
	for entry in entries:
		if typeof(entry) == TYPE_DICTIONARY and is_entry_available(character, entry):
			out.append(entry)
	return out


func is_setting_available(character: Dictionary, target_setting: String) -> bool:
	var s := target_setting.strip_edges().to_lower()
	if s.is_empty() or s == "core" or s == "all":
		return true
	var char_setting := String(character.get("setting", "Core")).strip_edges().to_lower()
	if (s.contains("dark") or s.contains("matter")) and (char_setting.contains("dark") or char_setting.contains("matter")):
		return true
	if (s.contains("star") or s.contains("drive")) and (char_setting.contains("star") or char_setting.contains("drive")):
		return true
	return char_setting == s



func skill_name_for_id(skill_id: int) -> String:
	var skill := get_skill_by_id(skill_id)
	if not skill.is_empty():
		return skill_label(skill)
	return String(MISSING_SKILL_LABELS.get(skill_id, ""))


func get_perk_by_id(perk_id: String) -> Dictionary:
	return perks_by_id.get(perk_id, {})


func get_flaw_by_id(flaw_id: String) -> Dictionary:
	return flaws_by_id.get(flaw_id, {})


func get_free_skill_ids(character: Dictionary) -> Array:
	var current_species := get_species_by_id(_as_int(character.get("species_id", 0)))
	var result := []
	for skill_id in current_species.get("free_skill_ids", []):
		result.append(_as_int(skill_id))
	return result


func get_free_specialty_skill_ids(character: Dictionary) -> Array:
	var species_id := _as_int(character.get("species_id", 0))
	var result := []
	for skill_id in SPECIES_FREE_SPECIALTY_IDS.get(species_id, []):
		result.append(_as_int(skill_id))
	return result


func free_species_skill_rank(character: Dictionary, skill_id: int) -> int:
	var skill := get_skill_by_id(skill_id)
	if skill.is_empty():
		return 0
	if character.get("sold_species_skills", []).has(skill_id):
		return 0
	if skill.get("type", "") == "broad" and get_free_skill_ids(character).has(skill_id):
		return 1
	if skill.get("type", "") == "specialty" and get_free_specialty_skill_ids(character).has(skill_id):
		return 1
	return 0


func is_normally_free_species_skill(character: Dictionary, skill_id: int) -> bool:
	var skill := get_skill_by_id(skill_id)
	if skill.is_empty():
		return false
	if skill.get("type", "") == "broad" and get_free_skill_ids(character).has(skill_id):
		return true
	if skill.get("type", "") == "specialty" and get_free_specialty_skill_ids(character).has(skill_id):
		return true
	return false


func species_rule_notes(character: Dictionary) -> Array:
	return _species_notes_for_character(character, SPECIES_RULE_NOTES)


func species_roll_notes_for_character(character: Dictionary) -> Array:
	return _species_notes_for_character(character, SPECIES_ROLL_NOTES)


func optional_rule_enabled(character: Dictionary, rule_id: String) -> bool:
	var optional_rules: Dictionary = character.get("optional_rules", {})
	return bool(optional_rules.get(rule_id, false))


## What a character starts with when nobody has said otherwise.
func _default_supplements() -> Dictionary:
	var out: Dictionary = {}
	for supplement in SUPPLEMENTS:
		out[String(supplement.get("id", ""))] = bool(supplement.get("default", false))
	return out


func supplement_enabled(character: Dictionary, supplement_id: String) -> bool:
	var supplements: Dictionary = character.get("supplements", {})
	if supplements.has(supplement_id):
		return bool(supplements[supplement_id])
	for supplement in SUPPLEMENTS:
		if String(supplement.get("id", "")) == supplement_id:
			return bool(supplement.get("default", false))
	return false


func set_supplement(character: Dictionary, supplement_id: String, enabled: bool) -> void:
	var supplements: Dictionary = character.get("supplements", {})
	supplements[supplement_id] = enabled
	character["supplements"] = supplements


func set_optional_rule(character: Dictionary, rule_id: String, enabled: bool) -> void:
	var optional_rules: Dictionary = character.get("optional_rules", {})
	optional_rules[rule_id] = enabled
	character["optional_rules"] = optional_rules


func base_abilities(character: Dictionary) -> Dictionary:
	return character.get("abilities", {})


## Which FX scale the campaign runs at, deciding what a point of FX energy pool
## costs in achievement points. Source: Beyond Science ch. 1 p. 8.
func fx_campaign_scale(character: Dictionary) -> String:
	var scale := String(character.get("fx_campaign_scale", "")).strip_edges().to_lower()
	for entry in FX_CAMPAIGN_SCALES:
		if String(entry.get("id", "")) == scale:
			return scale
	return ""


func fx_campaign_scale_entry(character: Dictionary) -> Dictionary:
	var scale := fx_campaign_scale(character)
	if scale.is_empty():
		scale = FX_CAMPAIGN_SCALE_DEFAULT
	for entry in FX_CAMPAIGN_SCALES:
		if String(entry.get("id", "")) == scale:
			return entry
	return {}


func set_fx_campaign_scale(character: Dictionary, scale: String) -> void:
	for entry in FX_CAMPAIGN_SCALES:
		if String(entry.get("id", "")) == scale:
			character["fx_campaign_scale"] = scale
			return


func age_category(character: Dictionary) -> String:
	var cat := String(character.get("age_category", "young_adult")).strip_edges().to_lower()
	return cat if AGE_MODIFIERS.has(cat) else "young_adult"


## The age category used for rules purposes.
##
## With the age optional rule off the campaign treats every hero as a young
## adult -- the zero-modifier row. The recorded category is deliberately left
## alone and still displayed, so a player can note how old their hero is without
## it moving any ability score.
func effective_age_category(character: Dictionary) -> String:
	if not optional_rule_enabled(character, "age_effects"):
		return "young_adult"
	return age_category(character)


func age_modifier(character: Dictionary, ability: String) -> int:
	var cat := effective_age_category(character)
	var mods: Dictionary = AGE_MODIFIERS.get(cat, {})
	return _as_int(mods.get(ability, 0))


func age_adjusted_abilities(character: Dictionary) -> Dictionary:
	var result := {}
	var abilities: Dictionary = character.get("abilities", {})
	var cat := effective_age_category(character)
	var mods: Dictionary = AGE_MODIFIERS.get(cat, {})
	var current_species := get_species_by_id(_as_int(character.get("species_id", 0)))
	var limits_dict: Dictionary = current_species.get("ability_limits", {})
	for ability in ABILITIES:
		var score := _as_int(abilities.get(ability, 10))
		var age_mod := _as_int(mods.get(ability, 0))
		var spec_lim: Array = limits_dict.get(ability, [4, 14])
		# Age modifiers cannot raise or lower scores outside species minimums and maximums.
		result[ability] = clampi(score + age_mod, _as_int(spec_lim[0]), _as_int(spec_lim[1]))
	return result


## Which ability the Heightened Ability perk raises, if one has been chosen.
##
## Older saves recorded it under heightened_ability_target, so that is still
## read as a fallback.
func heightened_ability_target(character: Dictionary) -> String:
	var chosen := String(character.get("heightened_ability_stat", "")).strip_edges().to_upper()
	if chosen.is_empty():
		chosen = String(character.get("heightened_ability_target", "")).strip_edges().to_upper()
	return chosen if ABILITIES.has(chosen) else ""


func set_heightened_ability_target(character: Dictionary, ability: String) -> void:
	var upper := ability.strip_edges().to_upper()
	character["heightened_ability_stat"] = upper if ABILITIES.has(upper) else ""


const FX_TYPES := ["Arcane Magic", "Faith", "Super Power"]


## Which FX specialty skill the FX Mastery perk applies its -1 step bonus to.
## Source: Beyond Science: A Guide to FX p. 4; Table F1.
func fx_mastery_target(character: Dictionary) -> String:
	var chosen := String(character.get("fx_mastery_skill", "")).strip_edges()
	if chosen.is_empty():
		return ""
	if fx != null:
		var spec: Dictionary = fx.get_specialty_skill(chosen)
		if spec.is_empty():
			return ""
		return String(spec.get("name", chosen))
	return chosen


func set_fx_mastery_target(character: Dictionary, skill_name: String) -> void:
	var cleaned := skill_name.strip_edges()
	if cleaned.is_empty():
		character["fx_mastery_skill"] = ""
		return
	if fx != null:
		var spec: Dictionary = fx.get_specialty_skill(cleaned)
		character["fx_mastery_skill"] = String(spec.get("name", "")) if not spec.is_empty() else ""
	else:
		character["fx_mastery_skill"] = cleaned


func _normalize_fx_type(fx_type: String) -> String:
	var needle := fx_type.strip_edges().to_lower()
	for option in FX_TYPES:
		if String(option).to_lower() == needle:
			return String(option)
	return ""


## Which FX type FX Awareness detects (Arcane Magic, Faith, or Super Power).
func fx_awareness_target(character: Dictionary) -> String:
	return _normalize_fx_type(String(character.get("fx_awareness_type", "")))


func set_fx_awareness_target(character: Dictionary, fx_type: String) -> void:
	character["fx_awareness_type"] = _normalize_fx_type(fx_type)


## Which FX type FX Resistance grants +2 RM against (Arcane Magic, Faith, or Super Power).
func fx_resistance_target(character: Dictionary) -> String:
	return _normalize_fx_type(String(character.get("fx_resistance_type", "")))


func set_fx_resistance_target(character: Dictionary, fx_type: String) -> void:
	character["fx_resistance_type"] = _normalize_fx_type(fx_type)


func achievement_adjusted_abilities(character: Dictionary) -> Dictionary:
	var result := age_adjusted_abilities(character)

	# Heightened Ability raises one chosen ability by a point, clamped to the
	# species maximum.
	#
	# The choice used to be looked for in four places -- two character fields and
	# two keys inside the stored perk -- and written in none of them. There was no
	# screen to make it, nothing defaulted it, and selected_perks holds a plain
	# cost rather than a dictionary, so the perk-level lookups could never have
	# found anything either. A hero paid ten skill points for nothing.
	if is_perk_selected(character, "heightened_ability"):
		var target_stat := heightened_ability_target(character)
		if ABILITIES.has(target_stat):
			var limits := ability_limits(character, target_stat)
			result[target_stat] = clampi(_as_int(result.get(target_stat, 10)) + 1, _as_int(limits[0]), _as_int(limits[1]))

	for entry in achievements.selected_achievements(character):
		var achievement: Dictionary = entry.get("achievement", {})
		var effect: Dictionary = achievement.get("effect", {})
		if String(effect.get("type", "")) != "ability":
			continue
		var ability := String(effect.get("ability", ""))
		if not ABILITIES.has(ability):
			continue
		var limits := ability_limits(character, ability)
		result[ability] = clampi(_as_int(result.get(ability, 10)) + _as_int(effect.get("amount", 1)), _as_int(limits[0]), _as_int(limits[1]))
	return result


func effective_abilities(character: Dictionary) -> Dictionary:
	var result := achievement_adjusted_abilities(character)
	for ability in ABILITIES:
		result[ability] = max(1, _as_int(result.get(ability, 10)) + mutations.mutation_ability_bonus(character, ability) + cybertech.cybertech_stat_bonus(character, ability) + fx.permanent_fx_stat_bonus(character, ability))
		result[ability] += FxEffects.modifier(character, ability)
	return result


func achievement_ability_bonus(character: Dictionary, ability: String) -> int:
	return _as_int(effective_abilities(character).get(ability, 10)) - _as_int(character.get("abilities", {}).get(ability, 10))


func ability_total(character: Dictionary) -> int:
	var total := 0
	var abilities: Dictionary = character.get("abilities", {})
	for ability in ABILITIES:
		total += _as_int(abilities.get(ability, 0))
	return total


func ability_point_total(character: Dictionary = {}) -> int:
	if not character.is_empty() and character.has("custom_ability_target"):
		return _as_int(character["custom_ability_target"])
	return _as_int(data.get("ability_point_total", 60))


func profession_ability_minimums(character: Dictionary) -> Dictionary:
	var profession := get_profession_by_id(_as_int(character.get("profession_id", 0)))
	var minimums: Dictionary = profession.get("ability_minimums", {})
	return minimums


func profession_ability_minimum(character: Dictionary, ability: String) -> int:
	return _as_int(profession_ability_minimums(character).get(ability, 0))


func ability_limits(character: Dictionary, ability: String) -> Array:
	var current_species := get_species_by_id(_as_int(character.get("species_id", 0)))
	var limits: Dictionary = current_species.get("ability_limits", {})
	var species_limits: Array = limits.get(ability, [4, 14])
	var minimum: int = max(_as_int(species_limits[0]), profession_ability_minimum(character, ability))
	var maximum: int = _as_int(species_limits[1])
	return [minimum, maximum]


func effective_ability_limits(character: Dictionary, ability: String) -> Array:
	var limits := ability_limits(character, ability)
	var bonus := mutations.mutation_ability_bonus(character, ability)
	var maximum: int = _as_int(limits[1]) + maxi(0, bonus)
	if bonus < 0:
		maximum += bonus
	return [_as_int(limits[0]), maximum]


func clamp_abilities_to_species(character: Dictionary) -> void:
	var abilities: Dictionary = character.get("abilities", {})
	for ability in ABILITIES:
		var limits := ability_limits(character, ability)
		abilities[ability] = clampi(_as_int(abilities.get(ability, 10)), _as_int(limits[0]), _as_int(limits[1]))
	character["abilities"] = abilities


func untrained_score(score: int) -> int:
	return int(floor(score / 2.0))


# Table P2: Resistance Modifiers. Source: Player's Handbook p. 32.
func resistance_modifier(score: int) -> int:
	if score <= 4:
		return -2
	if score <= 6:
		return -1
	if score <= 10:
		return 0
	if score <= 12:
		return 1
	if score <= 14:
		return 2
	if score <= 16:
		return 3
	if score <= 18:
		return 4
	return 5


func is_passive_resistance_ability(ability: String) -> bool:
	return PASSIVE_RESISTANCE_ABILITIES.has(ability)


## The passive step penalty an opponent takes when acting against this hero.
##
## Two of the six abilities have no entry on Table P2 and never grant one.
## Constitution is rolled actively to endure hazards, and Personality is
## deployed actively to shift attitudes -- an opponent resisting a Personality
## skill rolls against their own Intelligence or Will modifier instead, never
## against the hero's Personality.
##
## Personality used to fall through to the generic table here and quietly hand
## out a modifier it should never have had.
##
## Source: Player's Handbook Table P2; Table P10 for what resists what.
func character_resistance_modifier(character: Dictionary, ability: String) -> int:
	if ability == "CON" or ability == "PER":
		return 0

	var score = 10
	var abilities := effective_abilities(character)
	if abilities.has(ability):
		score = _as_int(abilities[ability])
	var rm = resistance_modifier(score)

	# Free Agent RM Bonus (+1 to one modifier chosen by the player)
	if _as_int(character.get("profession_id", 0)) == 4: # Free Agent primary
		if String(character.get("free_agent_rm_bonus", "")) == ability:
			rm += 1

	# Perk Adjustments
	if ability == "STR" and is_perk_selected(character, "tough_as_nails"):
		rm += 1
	elif ability == "DEX" and is_perk_selected(character, "reflexes"):
		rm += 1
	elif ability == "WIL" and is_perk_selected(character, "willpower"):
		rm += 1

	# Flaw Adjustments
	if ability == "WIL" and is_flaw_selected(character, "spineless"):
		var val := flaw_bonus_selected(character, "spineless")
		rm -= int(val / 2.0)

	# Skill Rank Benefits
	var skill_bonus := 0
	if ability == "STR":
		# Every close-combat specialty that hardens the hero's Strength
		# resistance modifier with the same +1/+2/+3 rank template: Blade,
		# Bludgeon and Powered Weapon ("any Melee Weapons specialty skill
		# provides an improvement to a hero's Strength resistance modifier. It
		# improves by +1 at rank 4, by +1 again at rank 8, and by +1 again at
		# rank 12" -- Player's Handbook p. 68), plus the two martial arts that
		# carry the identical wording on pp. 69-70. They do not stack: the rule
		# is a single modifier, so the best-qualifying specialty answers.
		var max_melee_bonus := 0
		for skill_id in [12, 13, 14, 17, 20]: # Blade, Bludgeon, Powered Weapon, Power Martial Arts, Defensive Martial Arts
			var r := skill_rank(character, skill_id)
			var b := 0
			if r >= 12:
				b = 3
			elif r >= 8:
				b = 2
			elif r >= 4:
				b = 1
			if b > max_melee_bonus:
				max_melee_bonus = b
		skill_bonus += max_melee_bonus
	elif ability == "DEX":
		# Dodge improves a hero's Dexterity resistance modifier by +1 at rank 4,
		# +1 again at rank 8, and +1 again at rank 12. Source: Player's Handbook p. 71.
		var r := skill_rank(character, 21) # Dodge
		if r >= 12:
			skill_bonus += 3
		elif r >= 8:
			skill_bonus += 2
		elif r >= 4:
			skill_bonus += 1
	elif ability == "INT":
		var r := skill_rank(character, 71) # Deduction
		if r >= 12:
			skill_bonus += 3
		elif r >= 8:
			skill_bonus += 2
		elif r >= 4:
			skill_bonus += 1
	elif ability == "WIL":
		var r := skill_rank(character, 135) # Resolve
		if r >= 12:
			skill_bonus += 3
		elif r >= 8:
			skill_bonus += 2
		elif r >= 4:
			skill_bonus += 1

	rm += skill_bonus

	# Table P12 Encumbrance: +1/+2/+3 step penalty to STR and DEX checks/resistance
	if ability == "STR" or ability == "DEX":
		var enc := encumbrance(character)
		rm -= _as_int(enc.get("penalty", 0))

	# Armor Operation penalty to DEX Resistance Modifier
	if ability == "DEX":
		rm -= equipment.equipped_armor_action_penalty(character)

	return rm + FxEffects.modifier(character, "resistance") + (FxEffects.modifier(character, "physical_resistance") if ability in ["STR", "DEX"] else 0)


## Returns the Alternity Ordinary / Good / Amazing thresholds for a target score.
static func check_thresholds(score: int) -> Dictionary:
	return {
		"ordinary": score,
		"good": int(floor(score / 2.0)),
		"amazing": int(floor(score / 4.0)),
	}


## Returns the untrained score (floor(Ability Score / 2)) used for untrained skill checks.
func untrained_ability_score(character: Dictionary, ability: String) -> int:
	var abilities := effective_abilities(character)
	var score := _as_int(abilities.get(ability, 10))
	return int(floor(score / 2.0))


## Calculates the target score, degrees of success thresholds, and situation die for an Ability Feat Check.
## Target Score: Full effective ability score. Base situation die: +d4 (step 1).
## Degrees: Ordinary <= Score, Good <= floor(Score / 2), Amazing <= floor(Score / 4), Marginal = Score + 1.
func feat_check_score(character: Dictionary, ability: String) -> Dictionary:
	var abilities := effective_abilities(character)
	var key := ability.strip_edges().to_upper()
	var score := _as_int(abilities.get(key, 10))
	var step := 1 # Base +d4
	var step_breakdown: Array = [
		{"source": "Ability Feat Check", "step": 1, "detail": "Feat checks suffer a +1 step penalty (+d4)"}
	]
	var dazed := dazed_penalty(character)
	if dazed != 0:
		step += dazed
		step_breakdown.append({"source": "Damage / Dazed Condition", "step": dazed, "detail": "Penalty from marked Mortal/Fatigue damage or Dazed state"})
	if key == "STR" or key == "DEX":
		var enc := encumbrance(character)
		var enc_penalty := _as_int(enc.get("penalty", 0))
		step += enc_penalty
		if enc_penalty != 0:
			step_breakdown.append({"source": "Encumbrance", "step": enc_penalty, "detail": "Penalty from carrying heavy load"})
	var support_step := FxEffects.modifier(character, "skill", {"stat": key, "type": "feat"})
	if support_step != 0:
		step += support_step
		step_breakdown.append({"source": "Active FX", "step": support_step})
	var die := action_step_die(step)
	return {
		"ability": key,
		"target_score": score,
		"ordinary": score,
		"good": int(floor(score / 2.0)),
		"amazing": int(floor(score / 4.0)),
		"marginal": score + 1,
		"step": step,
		"step_breakdown": step_breakdown,
		"die": die,
		"base_die": die,
		"usable": score > 0,
		"trained_only": false,
		"assist_only": false,
		"via_broad": false,
	}


## Resolves an Ability Feat Check given a control die (1-20), situation die roll, and extra modifier steps.
func resolve_feat_check(character: Dictionary, ability: String, control_die: int, situation_roll: int, extra_steps: int = 0) -> Dictionary:
	var feat_info := feat_check_score(character, ability)
	var total_step := _as_int(feat_info.get("step", 1)) + extra_steps
	var die_str := action_step_die(total_step)
	var target := _as_int(feat_info.get("target_score", 10))
	return resolve_check(control_die, situation_roll, target, die_str)


## Strength Feat lifting ladder (deadlift / short hoist). Distinct from Table P12
## encumbrance, which governs sustained carried loads -- see encumbrance().
##
##   Marginal  up to STR *  5 kg   +0 steps  (base +d4 feat die)
##   Slight    up to STR * 10 kg   +1 step   (+d6)
##   Moderate  up to STR * 15 kg   +2 steps  (+d8)
##   Extreme   up to STR * 20 kg   +3 steps  (+d12)
##
## Clean-and-jerk / overhead press adds a further +2 steps and requires a
## Stamina-endurance fatigue check. Weights above STR * 20 kg need an Amazing
## success on an Extreme feat check and inflict fatigue damage.
## Source: Gamemaster Guide p. 70; Player's Handbook p. 63-64.
const LIFTING_TIERS := [
	{"id": "marginal", "name": "Marginal", "multiplier": 5.0, "extra_steps": 0},
	{"id": "slight", "name": "Slight", "multiplier": 10.0, "extra_steps": 1},
	{"id": "moderate", "name": "Moderate", "multiplier": 15.0, "extra_steps": 2},
	{"id": "extreme", "name": "Extreme", "multiplier": 20.0, "extra_steps": 3},
]

## Extra step penalty for a clean-and-jerk / overhead press, on top of the tier.
const LIFTING_CLEAN_AND_JERK_STEPS := 2


func lifting_capacity(character_or_str) -> Dictionary:
	var str_score := 10
	if typeof(character_or_str) == TYPE_DICTIONARY:
		var abilities := effective_abilities(character_or_str)
		str_score = _as_int(abilities.get("STR", 10))
	else:
		str_score = _as_int(character_or_str)

	var tiers := []
	for tier in LIFTING_TIERS:
		var base_step: int = 1 + _as_int(tier.get("extra_steps", 0))
		tiers.append({
			"id": String(tier.get("id", "")),
			"name": String(tier.get("name", "")),
			"limit_kg": str_score * _as_float(tier.get("multiplier", 1.0)),
			"extra_steps": _as_int(tier.get("extra_steps", 0)),
			"step": base_step,
			"situation_die": action_step_die(base_step),
			"clean_and_jerk_step": base_step + LIFTING_CLEAN_AND_JERK_STEPS,
			"clean_and_jerk_die": action_step_die(base_step + LIFTING_CLEAN_AND_JERK_STEPS),
		})

	return {
		"strength": str_score,
		# Table P12 normal load: carried without a check or penalty.
		"automatic_carry_kg": str_score * 2.0,
		"marginal_feat_kg": str_score * 5.0,
		"slight_feat_kg": str_score * 10.0,
		"moderate_feat_kg": str_score * 15.0,
		"extreme_feat_kg": str_score * 20.0,
		"max_lift_kg": str_score * 20.0,
		"tiers": tiers,
		"clean_and_jerk_extra_steps": LIFTING_CLEAN_AND_JERK_STEPS,
		"note": "Clean-and-jerk adds +2 steps and a Stamina-endurance fatigue check. Above STR x 20 kg requires an Amazing success on an Extreme feat check and inflicts fatigue damage.",
	}


## The lightest lifting tier that can move `mass_kg`, or an empty dictionary when
## the weight exceeds STR * 20 kg (Amazing-on-Extreme territory).
func lifting_tier_for_mass(character_or_str, mass_kg: float) -> Dictionary:
	for tier in lifting_capacity(character_or_str).get("tiers", []):
		if mass_kg <= _as_float(tier.get("limit_kg", 0.0)):
			return tier
	return {}


## Table G21: Resolves Strength Feat parameters for breaking objects.
func breaking_object_feat(character_or_str, toughness: String = "ordinary") -> Dictionary:
	var str_score := 10
	if typeof(character_or_str) == TYPE_DICTIONARY:
		var abilities := effective_abilities(character_or_str)
		str_score = _as_int(abilities.get("STR", 10))
	else:
		str_score = _as_int(character_or_str)

	var key := toughness.to_lower()
	var obj_data: Dictionary = BREAKING_OBJECTS_TABLE.get(key, BREAKING_OBJECTS_TABLE.get("ordinary", {}))
	var base_step := 1 # Base feat check is +d4
	var total_step := base_step + _as_int(obj_data.get("step_modifier", 0))
	return {
		"target_score": str_score,
		"ordinary": str_score,
		"good": int(floor(str_score / 2.0)),
		"amazing": int(floor(str_score / 4.0)),
		"marginal": str_score + 1,
		"step": total_step,
		"situation_die": action_step_die(total_step),
		"toughness": String(obj_data.get("toughness", "Ordinary")),
		"durability": String(obj_data.get("durability", "Fragile")),
		"examples": String(obj_data.get("examples", "")),
	}


func action_check(character: Dictionary) -> Dictionary:
	var abilities := effective_abilities(character)
	var profession := get_profession_by_id(_as_int(character.get("profession_id", 0)))
	var current_species := get_species_by_id(_as_int(character.get("species_id", 0)))
	var base := int(floor((_as_int(abilities.get("DEX", 10)) + _as_int(abilities.get("INT", 10))) / 2.0))
	var ordinary := base + _as_int(profession.get("action_bonus", 0)) + achievements.achievement_effect_total(character, "action_check_score")
	var good := int(floor(ordinary / 2.0))
	var amazing := int(floor(ordinary / 4.0))
	var sp_step := _as_int(current_species.get("action_step", 0))
	var ach_step := achievements.achievement_effect_total(character, "action_check_step")
	var mut_step := mutations.mutation_action_check_step(character)
	var cyb_step := cybertech.cybertech_action_check_step(character)
	var slow_selected := is_flaw_selected(character, "slow")
	var armor_penalty := equipment.equipped_armor_action_penalty(character)
	var dazed := dazed_penalty(character)
	var fx_step := FxEffects.modifier(character, "action")

	var action_step := sp_step + ach_step + mut_step + cyb_step + (1 if slow_selected else 0) + fx_step
	var penalty := dazed + armor_penalty

	var step_breakdown: Array = []
	if fx_step != 0:
		step_breakdown.append({"source": "Active FX", "step": fx_step})
	if sp_step != 0:
		step_breakdown.append({"source": "Species Trait", "step": sp_step, "detail": "Species inherent action speed modifier"})
	if ach_step != 0:
		step_breakdown.append({"source": "Perks / Achievements", "step": ach_step, "detail": "Achievement bonus"})
	if mut_step != 0:
		step_breakdown.append({"source": "Mutations", "step": mut_step, "detail": "Mutation action modifier"})
	if cyb_step != 0:
		step_breakdown.append({"source": "Cybertech", "step": cyb_step, "detail": "Cybernetic neural reflex enhancement"})
	if slow_selected:
		step_breakdown.append({"source": "Flaw: Slow", "step": 1, "detail": "Slow flaw adds +1 step penalty to initiative"})
	if armor_penalty != 0:
		step_breakdown.append({"source": "Equipped Armor", "step": armor_penalty, "detail": "Armor bulk penalty to action check"})
	if dazed != 0:
		step_breakdown.append({"source": "Damage / Dazed Condition", "step": dazed, "detail": "Penalty from marked Mortal/Fatigue damage or Dazed state"})

	return {
		"marginal": ordinary + 1,
		"ordinary": ordinary,
		"good": good,
		"amazing": amazing,
		# The raw step as well as the die it produces, for the same reason
		# skill_score reports one: the notation cannot be turned back into a
		# number, and an action check rolled at the table needs the step to build
		# its situation die from.
		"step": action_step + penalty,
		"step_breakdown": step_breakdown,
		"die": action_step_die(action_step + penalty),
		"actions": actions_per_round(character),
	}


func action_check_base_score(character: Dictionary) -> int:
	var abilities := effective_abilities(character)
	return int(floor((_as_int(abilities.get("DEX", 10)) + _as_int(abilities.get("INT", 10))) / 2.0))


func action_check_score_breakdown(character: Dictionary) -> Array:
	var breakdown: Array = []
	var abilities := effective_abilities(character)
	var dex_val := _as_int(abilities.get("DEX", 10))
	var int_val := _as_int(abilities.get("INT", 10))
	var base := int(floor((dex_val + int_val) / 2.0))
	breakdown.append({
		"source": "Base Ability Average",
		"amount": base,
		"detail": "1/2 (DEX %d + INT %d) rounded down" % [dex_val, int_val],
	})

	var profession := get_profession_by_id(_as_int(character.get("profession_id", 0)))
	var prof_bonus := _as_int(profession.get("action_bonus", 0))
	if prof_bonus != 0:
		breakdown.append({
			"source": "Profession Bonus",
			"amount": prof_bonus,
			"detail": "%s profession bonus" % String(profession.get("name", "Profession")),
		})

	var ach_bonus := achievements.achievement_effect_total(character, "action_check_score")
	if ach_bonus != 0:
		breakdown.append({
			"source": "Achievement Benefits",
			"amount": ach_bonus,
			"detail": "Action Check Increase (%d purchased)" % ach_bonus,
		})

	return breakdown


func dazed_threshold(total_durability: int) -> int:
	return int(floor(total_durability / 2.0))


func is_dazed_track(track_name: String) -> bool:
	return track_name == "stun" or track_name == "wound"


func dazed_penalty(character: Dictionary) -> int:
	var penalty := 0
	var dmg: Dictionary = character.get("damage", {})
	# Core: Mortal and Fatigue damage always add +1 step penalty per marked point (PHB Chapter 3 p. 54; GMG Chapter 3 p. 54).
	penalty += _as_int(dmg.get("mortal", 0))
	penalty += _as_int(dmg.get("fatigue", 0))

	# Optional Rule: Dazed (> 50% Stun or Wound adds +1 step each; PHB Chapter 3 p. 51; GMG Chapter 3 p. 54).
	if optional_rule_enabled(character, "dazed"):
		var max_durability := durability(character)
		if _as_int(dmg.get("stun", 0)) > dazed_threshold(_as_int(max_durability.get("stun", 0))):
			penalty += 1
		if _as_int(dmg.get("wound", 0)) > dazed_threshold(_as_int(max_durability.get("wound", 0))):
			penalty += 1

	return FxEffects.damage_penalty(character, penalty)


func durability(character: Dictionary) -> Dictionary:
	var abilities := effective_abilities(character)
	var current_species := get_species_by_id(_as_int(character.get("species_id", 0)))
	var constitution := _as_int(abilities.get("CON", 10))
	var multiplier := _as_float(current_species.get("durability_multiplier", 1.0))
	var durability_base := int(floor(constitution * multiplier))
	var stun_bonus := 0
	var wound_bonus := 0
	var mortal_bonus := 0
	var fatigue_bonus := 0
	if is_perk_selected(character, "vigor"):
		var val := perk_cost_selected(character, "vigor")
		if val == 2:
			stun_bonus += 1
		elif val == 3:
			wound_bonus += 1
		elif val == 4:
			mortal_bonus += 1
			fatigue_bonus += 1
		elif val >= 9:
			stun_bonus += 1
			wound_bonus += 1
			mortal_bonus += 1
			fatigue_bonus += 1
	return {
		"stun": durability_base + stun_bonus + achievements.achievement_durability_bonus(character, "stun") + mutations.mutation_durability_bonus(character, "stun") + cybertech.cybertech_durability_bonus(character, "stun"),
		"wound": durability_base + wound_bonus + achievements.achievement_durability_bonus(character, "wound") + mutations.mutation_durability_bonus(character, "wound") + cybertech.cybertech_durability_bonus(character, "wound"),
		"mortal": int(ceil(durability_base / 2.0)) + mortal_bonus + achievements.achievement_durability_bonus(character, "mortal") + mutations.mutation_durability_bonus(character, "mortal") + cybertech.cybertech_durability_bonus(character, "mortal"),
		"fatigue": int(ceil(durability_base / 2.0)) + fatigue_bonus + achievements.achievement_durability_bonus(character, "fatigue") + mutations.mutation_durability_bonus(character, "fatigue") + cybertech.cybertech_durability_bonus(character, "fatigue"),
	}


## Table P12: Encumbrance. Source: Player's Handbook p. 34.
func encumbrance(character: Dictionary) -> Dictionary:
	var abilities := effective_abilities(character)
	var str_score := _as_int(abilities.get("STR", 10))
	var mass: float = equipment.carried_mass(character)
	var light_limit := float(str_score * 2)
	var heavy_limit := float(str_score * 4)
	var severe_limit := float(str_score * 5)
	var extreme_limit := float(str_score * 6)

	var tier_name := "Normal"
	var movement_mult := 1.0
	var penalty := 0

	if mass <= light_limit:
		tier_name = "Normal"
		movement_mult = 1.0
		penalty = 0
	elif mass <= heavy_limit:
		tier_name = "Heavy"
		movement_mult = 0.75
		penalty = 1
	elif mass <= severe_limit:
		tier_name = "Severe"
		movement_mult = 0.50
		penalty = 2
	elif mass <= extreme_limit:
		tier_name = "Extreme"
		movement_mult = 0.25
		penalty = 3
	else:
		tier_name = "Immobile"
		movement_mult = 0.0
		penalty = 3

	return {
		"mass": mass,
		"tier": tier_name,
		"movement_multiplier": movement_mult,
		"penalty": penalty,
		"light_limit": light_limit,
		"heavy_limit": heavy_limit,
		"severe_limit": severe_limit,
		"extreme_limit": extreme_limit,
	}


## Table P8: Combat Movement Rates (Meters per Phase). Source: Player's Handbook p. 33.
func movement(character: Dictionary) -> Dictionary:
	var abilities := effective_abilities(character)
	var current_species := get_species_by_id(_as_int(character.get("species_id", 0)))
	var movement_total := _as_int(abilities.get("STR", 10)) + _as_int(abilities.get("DEX", 10))
	var table_key := clampi(movement_total, 6, 32)
	if table_key % 2 != 0:
		table_key -= 1
	var rates: Dictionary = MOVEMENT_RATES_TABLE.get(table_key, {"sprint": 12, "run": 8, "walk": 2, "easy_swim": 1, "swim": 2, "glide": 12, "fly": 24})
	var sprint := _as_int(rates.get("sprint", 12))
	var run := _as_int(rates.get("run", 8))
	var walk := _as_int(rates.get("walk", 2))
	var easy_swim := _as_int(rates.get("easy_swim", 1))
	var swim := _as_int(rates.get("swim", 2))
	var can_glide := bool(current_species.get("can_glide", false)) or bool(mutations.mutation_movement_modes(character).get("glide", false))
	var can_fly := bool(current_species.get("can_fly", false)) or bool(mutations.mutation_movement_modes(character).get("fly", false))

	var enc := encumbrance(character)
	var mult: float = _as_float(enc.get("movement_multiplier", 1.0), 1.0)

	# A hero untrained in Armor Operation who is wearing armor that carries an
	# Armor Operation penalty is restricted to a walk: no running, sprinting, or
	# jumping. Source: Player's Handbook p. 64; Gamemaster Guide p. 70.
	var armor_locked := equipment.armor_restricts_untrained_movement(character)

	var result := {
		"total": movement_total,
		"sprint": int(floor(sprint * mult)),
		"run": int(floor(run * mult)),
		"walk": int(floor(walk * mult)),
		"easy_swim": int(floor(easy_swim * mult)),
		"swim": int(floor(swim * mult)),
		"glide": str(int(floor(sprint * mult))) if can_glide else "-",
		"fly": str(int(floor(sprint * 2 * mult))) if can_fly else "-",
		"effects": MOVEMENT_EFFECTS,
		"encumbrance": enc,
		"armor_restricted": armor_locked,
	}
	if armor_locked:
		result["sprint"] = 0
		result["run"] = 0
		result["can_jump"] = false
		result["armor_restriction_note"] = "Untrained in Armor Operation while wearing penalty-bearing armor: walk only, no running, sprinting, or jumping. Source: Player's Handbook p. 64."
	else:
		result["can_jump"] = true
	return result


## Table P7: Actions Per Round. Source: Player's Handbook p. 33.
func actions_per_round(character: Dictionary) -> int:
	var abilities := effective_abilities(character)
	var total := _as_int(abilities.get("CON", 10)) + _as_int(abilities.get("WIL", 10))
	var bonus := achievements.achievement_effect_total(character, "extra_action")
	var base := 1
	if total <= 15:
		base = 1
	elif total <= 23:
		base = 2
	elif total <= 31:
		base = 3
	else:
		base = 4
	return min(4, base + bonus)


func is_psionic_skill(skill: Dictionary) -> bool:
	if String(skill.get("category", "")) == "psionic" or String(skill.get("source", "")) == "psionics":
		return true
	var broad_id := _as_int(skill.get("broad_id", -1))
	var id := _as_int(skill.get("id", -1))
	return broad_id in [525, 900, 901, 902, 903, 904, 905] or id in [525, 900, 901, 902, 903, 904, 905]


## Whether a skill dictionary describes an FX broad skill or specialty (Arcane
## Magic, Faith, or Super Hero). FX skills have string names and live in the FX
## catalog, not in the numbered skill catalog, so their id is always -1.
func is_fx_skill(skill: Dictionary) -> bool:
	# Numbered catalog skills and custom skills (id >= 0) are never FX powers,
	# even when their name matches an FX specialty (e.g. a custom "Healing" skill).
	if is_custom_skill(skill) or _as_int(skill.get("id", -1), -1) >= 0:
		return false
	var cat := String(skill.get("category", ""))
	if cat in ["Arcane Magic", "Faith", "Super Hero"]:
		return true
	var name_str := String(skill.get("name", ""))
	if name_str.is_empty():
		return false
	# Check against the FX catalog directly.
	return not fx.get_broad_skill(name_str).is_empty() or not fx.get_specialty_skill(name_str).is_empty()


func is_mindwalker_profession(character: Dictionary) -> bool:
	var prof_id := _as_int(character.get("profession_id", 0))
	var profession := get_profession_by_id(prof_id)
	return String(profession.get("code", "")) == "M" or String(profession.get("secondary_code", "")) == "M" or prof_id == 6 or prof_id == 7


## Whether the hero has a psionic energy pool at all.
##
## Mindwalkers always do. Everyone else needs an actual psionic skill: enabling
## the Psionic Talents optional rule only makes those skills purchasable, it
## does not by itself grant a pool. Fraal qualify automatically because Telepathy
## is one of their free species broad skills (Table P4), not because they are
## Fraal -- so a Fraal who sold Telepathy off has no pool.
## Source: Player's Handbook Chapter 14; Table P4 p. 34.
func is_psionic_character(character: Dictionary) -> bool:
	if is_mindwalker_profession(character):
		return true
	# In Dark*Matter the perk is what makes somebody a talent, and a talent has a
	# pool before they have any powers -- otherwise they could never afford the
	# first one. Gated on the setting because the core Psionic Awareness perk is
	# a different thing entirely: it lets a hero notice psionics being used
	# nearby, and grants no energy at all (Player's Handbook p. 106).
	if is_dark_matter(character) and is_perk_selected(character, "psionic_awareness"):
		return true
	return has_psionic_skill(character)


## True when the hero holds at least one psionic skill, whether purchased or
## granted free by species.
func has_psionic_skill(character: Dictionary) -> bool:
	for skill_id in get_free_skill_ids(character):
		if free_species_skill_rank(character, skill_id) > 0 and is_psionic_skill(get_skill_by_id(skill_id)):
			return true
	var selected: Dictionary = character.get("selected_skills", {})
	for key in selected.keys():
		if skill_rank(character, _as_int(key)) > 0 and is_psionic_skill(get_skill_by_id(_as_int(key))):
			return true
	return false


func psionic_energy_points(character: Dictionary) -> int:
	if not is_psionic_character(character):
		return 0
	var will := _as_int(effective_abilities(character).get("WIL", 10))
	# Read off the species rather than checked by name. Fraal were the only
	# species with this pattern when it was written, so it was spelled "is this
	# the Fraal"; Dark*Matter's Greys have exactly the same one, and a second
	# name in the condition would have been the start of a list.
	var species_record := get_species_by_id(_as_int(character.get("species_id", 0)))
	var talent_draws_full_will: bool = bool(species_record.get("psi_talent_full_will", false))
	var psi_multiplier: float = float(species_record.get("psi_multiplier", 1.0))
	var is_mw := is_mindwalker_profession(character)
	var prof_id := _as_int(character.get("profession_id", 0))
	var is_primary_mindwalker := prof_id == 6 or (is_mw and String(get_profession_by_id(prof_id).get("code", "")) == "M")

	# "Each Mindwalker starts with psionic energy points equal to his Will score.
	# A Diplomat with the Mindwalker secondary profession has psionic energy
	# points equal to one-half his Will score." (Player's Handbook p. 228.)
	#
	# That second sentence was being ignored: a Diplomat (Mindwalker) drew the
	# full Will score, the same as a full Mindwalker, which is the profession's
	# whole cost -- psionics at half strength in exchange for a second career.
	#
	# Fraal are the exception to all of it. "A fraal who is a talent, or one who
	# is a Diplomat with Mindwalker as his secondary profession, has psionic
	# energy points equal to his Will score (instead of one-half Will for other
	# such characters). A fraal who selects the Mindwalker profession has psionic
	# energy points equal to his Will score x 1.5." (Player's Handbook p. 22.)
	var base: int = 0
	if talent_draws_full_will:
		base = int(will * psi_multiplier) if is_primary_mindwalker else will
	elif is_primary_mindwalker:
		base = will
	else:
		# A Diplomat (Mindwalker) and an ordinary talent land in the same place.
		base = int(ceil(will * 0.5))
	var bought := _as_int(character.get("psionic_energy_bought", 0))
	return base + bought


## The live psionic energy pool: its size, what has been spent out of it, and
## what is left.
##
## psionic_energy_points() only ever gave the size. A Mindwalker at the table
## needs the other two, because every power costs points and the pool is the
## whole constraint on how often they can act.
## Source: Player's Handbook Chapter 14: Psionics.
func psionic_energy(character: Dictionary) -> Dictionary:
	var max_points := psionic_energy_points(character)
	var used := clampi(_as_int(character.get("psionic_energy_used", 0)), 0, max_points)
	character["psionic_energy_used"] = used
	return {
		"max": max_points,
		"used": used,
		"available": max_points - used,
	}


## What one psionic action costs.
##
## Flat, and the same for every discipline: 1 point for a specialty check,
## 2 for leaning on the broad skill instead, 3 for a Critical Failure. A few
## powers name their own price and override it.
## Source: Player's Handbook p. 228, p. 233.
func psionic_activation_cost(character: Dictionary, skill: Dictionary) -> Dictionary:
	var skill_id := _as_int(skill.get("id", -1))
	var is_broad: bool = String(skill.get("type", "")) == "broad"
	var holds_specialty: bool = (not is_broad) and skill_rank(character, skill_id) > 0

	var points := PSIONIC_COST_SPECIALTY
	var through_broad := false
	if is_broad or not holds_specialty:
		points = PSIONIC_COST_BROAD
		through_broad = true
	if PSIONIC_ACTIVATION_OVERRIDES.has(skill_id) and not through_broad:
		points = _as_int(PSIONIC_ACTIVATION_OVERRIDES[skill_id])

	return {
		"points": points,
		"through_broad": through_broad,
		"critical_failure": PSIONIC_COST_CRITICAL_FAILURE,
		"affordable": _as_int(psionic_energy(character).get("available", 0)) >= points,
	}


## Eight unbroken hours without a psionic skill refill the pool, no check.
## Source: Player's Handbook p. 228.
func full_rest_psionic_energy(character: Dictionary) -> int:
	var pool := psionic_energy(character)
	var restored := _as_int(pool.get("used", 0))
	set_psionic_energy_used(character, 0)
	return restored


func set_psionic_energy_used(character: Dictionary, used: int) -> void:
	character["psionic_energy_used"] = clampi(used, 0, psionic_energy_points(character))


## Spend points, returning how many actually came out of the pool -- which is
## fewer than asked for when the pool cannot cover it.
func spend_psionic_energy(character: Dictionary, points: int) -> int:
	if points <= 0:
		return 0
	var pool := psionic_energy(character)
	var spent := mini(points, _as_int(pool.get("available", 0)))
	set_psionic_energy_used(character, _as_int(pool.get("used", 0)) + spent)
	return spent


## Put points back, returning how many the pool had room for.
func restore_psionic_energy(character: Dictionary, points: int) -> int:
	if points <= 0:
		return 0
	var pool := psionic_energy(character)
	var restored := mini(points, _as_int(pool.get("used", 0)))
	set_psionic_energy_used(character, _as_int(pool.get("used", 0)) - restored)
	return restored


## How many points one uninterrupted hour of rest gives back, by how well the
## Resolve -- mental resolve check went. Source: Player's Handbook p. 202.
func energy_recovered_for_result(result: String) -> int:
	return _as_int(ENERGY_RECOVERY_PER_HOUR.get(result.strip_edges().to_lower(), 0))


## Rest for an hour and take what the check earned.
##
## A Critical Failure runs the other way: the hero loses a point, and takes
## fatigue instead if there was none to lose. Source: Player's Handbook p. 228.
func rest_psionic_energy(character: Dictionary, result: String) -> int:
	if result.strip_edges().to_lower() in ["critical failure", "critical_failure"]:
		var pool := psionic_energy(character)
		var spare := _as_int(pool.get("available", 0))
		if spare <= 0:
			var damage: Dictionary = character.get("damage", {})
			damage["fatigue"] = _as_int(damage.get("fatigue", 0)) + PSIONIC_REST_CRITICAL_FAILURE_LOSS
			character["damage"] = damage
			clamp_trackers(character)
			return 0
		set_psionic_energy_used(
			character, _as_int(pool.get("used", 0)) + PSIONIC_REST_CRITICAL_FAILURE_LOSS
		)
		return -PSIONIC_REST_CRITICAL_FAILURE_LOSS
	return restore_psionic_energy(character, energy_recovered_for_result(result))


func last_resorts(character: Dictionary) -> Dictionary:
	var abilities := effective_abilities(character)
	var profession := get_profession_by_id(_as_int(character.get("profession_id", 0)))
	var personality := _as_int(abilities.get("PER", 10))
	var base := _last_resort_base(personality)
	var bonus := _as_int(profession.get("last_resort_bonus", 0))
	var max_points := _as_int(base.get("max", 0)) + bonus
	var used := clampi(_as_int(character.get("last_resorts_used", 0)), 0, max_points)
	character["last_resorts_used"] = used
	return {
		"personality": personality,
		"base_max": _as_int(base.get("max", 0)),
		"profession_bonus": bonus,
		"max": max_points,
		"used": used,
		"available": max_points - used,
		"cost": _as_int(base.get("cost", 0)),
	}


func set_damage_used(character: Dictionary, damage_type: String, used: int) -> void:
	var damage: Dictionary = character.get("damage", {})
	var durability_scores := durability(character)
	damage[damage_type] = clampi(used, 0, _as_int(durability_scores.get(damage_type, 0)))
	character["damage"] = damage


func set_last_resorts_used(character: Dictionary, used: int) -> void:
	var current := last_resorts(character)
	character["last_resorts_used"] = clampi(used, 0, _as_int(current.get("max", 0)))


func clamp_trackers(character: Dictionary) -> void:
	var damage: Dictionary = character.get("damage", {})
	var durability_scores := durability(character)
	for damage_type in ["stun", "wound", "mortal", "fatigue"]:
		damage[damage_type] = clampi(_as_int(damage.get(damage_type, 0)), 0, _as_int(durability_scores.get(damage_type, 0)))
	character["damage"] = damage
	set_last_resorts_used(character, _as_int(character.get("last_resorts_used", 0)))
	set_psionic_energy_used(character, _as_int(character.get("psionic_energy_used", 0)))
	fx.set_energy_used(character, fx.energy_used(character))


## Table P5: Starting Skill Point Budget. Source: Player's Handbook p. 34.
func starting_skill_budget(character: Dictionary) -> int:
	var abilities := effective_abilities(character)
	var current_species := get_species_by_id(_as_int(character.get("species_id", 0)))
	var is_human := String(current_species.get("name", "")) == "Human"
	var human_bonus := 5 if is_human else 0
	var flaw_bonus := flaw_skill_points_bonus(character)

	# Sold species broad skills bonus (+3 SP per sold skill)
	var sold_bonus := 0
	var sold_list: Array = character.get("sold_species_skills", [])
	for skill_id in get_free_skill_ids(character):
		if sold_list.has(skill_id):
			sold_bonus += 3

	var int_score := _as_int(abilities.get("INT", 10))
	var base := 0
	if optional_rule_enabled(character, "2a"):
		base = 30 + (3 * int_score) + human_bonus + flaw_bonus
	else:
		# Table P5: Aliens = (INT * 5) - 5, Humans = (INT * 5)
		base = (int_score * 5) - 5 + human_bonus + flaw_bonus
	return base + sold_bonus


func skill_budget(character: Dictionary) -> int:
	var total_ap := _as_int(character.get("achievement_points", 0))
	var ap_for_sp := achievements.achievement_points_for_current_level(total_ap)
	return starting_skill_budget(character) + ap_for_sp + achievements.achievement_skill_bonus(character)


## Table P5: Broad Skills Cap. Source: Player's Handbook p. 34.
func max_broad_skills(character: Dictionary) -> int:
	return racial_broad_skills_count(character) + additional_broad_skill_limit(character)


func racial_broad_skills_count(character: Dictionary) -> int:
	var count := 0
	for skill_id in get_free_skill_ids(character):
		if not skill_name_for_id(skill_id).is_empty():
			count += 1
	return count


## Table P5: Additional Broad Skills Allowance (excluding racial). Source: Player's Handbook p. 34.
func additional_broad_skill_limit(character: Dictionary) -> int:
	var current_species := get_species_by_id(_as_int(character.get("species_id", 0)))
	var is_human := String(current_species.get("name", "")) == "Human" or _as_int(character.get("species_id", 0)) == 0
	var human_bonus := 1 if is_human else 0
	var abilities := effective_abilities(character)
	var int_score := _as_int(abilities.get("INT", 10))
	if optional_rule_enabled(character, "2b"):
		# Raw Table P2 modifier from the INT score only. Broad skill capacity
		# reflects innate mental processing, so it deliberately excludes perks,
		# the Free Agent RM pick, and gear/cyber modifiers that
		# character_resistance_modifier() folds in.
		return max(0, 6 + resistance_modifier(int_score) + human_bonus)
	return int(floor(int_score / 2.0)) + human_bonus


func profession_codes(character: Dictionary) -> Array:
	var profession := get_profession_by_id(_as_int(character.get("profession_id", 0)))
	var codes := []
	var code := String(profession.get("code", ""))
	var secondary_code := String(profession.get("secondary_code", ""))
	if not code.is_empty():
		codes.append(code)
	if not secondary_code.is_empty():
		codes.append(secondary_code)
	return codes


func skill_cost(character: Dictionary, skill: Dictionary) -> int:
	if skill.get("type", "") == "broad" and is_free_species_skill(character, _as_int(skill.get("id", -1))):
		return 0

	var cost := _as_int(skill.get("base_price", 0))
	var skill_professions := String(skill.get("professions", ""))
	var matches_prof := false
	for code in profession_codes(character):
		if skill_professions.contains(String(code)):
			matches_prof = true
			break

	if matches_prof:
		cost -= 1
	elif is_psionic_skill(skill) and not is_mindwalker_profession(character):
		# Psionic Talents surcharge: +1 SP above listed cost (PHB Ch. 14)
		cost += 1

	return max(1, cost)


func skill_purchase_cost(character: Dictionary, skill: Dictionary, next_rank: int = 1) -> int:
	var free_rank := free_species_skill_rank(character, _as_int(skill.get("id", -1)))
	if next_rank <= free_rank:
		return 0
	if skill.get("type", "") == "broad":
		return skill_cost(character, skill) if next_rank <= 1 else 0

	var base_cost := skill_cost(character, skill)
	if next_rank <= 1 or optional_rule_enabled(character, "2c"):
		return base_cost
	return base_cost + max(0, next_rank - 1)


func skill_rank_total_cost(character: Dictionary, skill: Dictionary) -> int:
	var skill_id := _as_int(skill.get("id", -1))
	var rank := skill_rank(character, skill_id)
	if rank <= 0:
		return 0
	var free_rank := free_species_skill_rank(character, skill_id)
	if rank <= free_rank:
		return 0
	if skill.get("type", "") == "broad":
		return skill_cost(character, skill)

	var total := 0
	for next_rank in range(free_rank + 1, rank + 1):
		total += skill_purchase_cost(character, skill, next_rank)
	return total


## Specialty skill ranks are capped at Rank 3 at creation (Level 1), and Level + 2 in play (capped at 12).
## Source: Player's Handbook p. 34.
## Every specialty's current rank, as the baseline for the coming level.
func _skill_rank_snapshot(character: Dictionary) -> Dictionary:
	var snapshot := {}
	var selected: Dictionary = character.get("selected_skills", {})
	for key in selected.keys():
		var skill_id := _as_int(key)
		var skill := get_skill_by_id(skill_id, character)
		if skill.get("type", "") != "specialty":
			continue
		snapshot[str(skill_id)] = _selected_skill_entry_rank(selected[key])
	return snapshot


## Freeze the current ranks as the baseline for the level just reached.
##
## Called when the hero gains a level. Everything they hold now is what "one
## more rank" is measured against until the next level.
func snapshot_skill_ranks(character: Dictionary) -> void:
	character["skill_ranks_at_level"] = _skill_rank_snapshot(character)


## What this specialty's rank was when the hero reached their current level.
func skill_rank_at_level_start(character: Dictionary, skill_id: int) -> int:
	var snapshot: Dictionary = character.get("skill_ranks_at_level", {})
	return _as_int(snapshot.get(str(skill_id), snapshot.get(skill_id, 0)))


## The highest rank a specialty may legally sit at for this hero.
##
## According to Gamemaster Guide Table G4 (p. 31), specialty skill rank limits scale
## with achievement level: min(level + 2, 12).
## Level 1: Rank 3 (Creation maximum)
## Level 2: Rank 4
## Level 3: Rank 5
## Level 4: Rank 6
## Level 5: Rank 7
## Level 6: Rank 8
## Level 10+: Rank 12 (System maximum)
##
## Sources: Player's Handbook Table P28 p. 125; Gamemaster Guide Table G4 p. 31.
func max_skill_rank_for_character(character: Dictionary) -> int:
	if character.is_empty():
		return CREATION_SPECIALTY_RANK
	var level := _as_int(character.get("achievement_level", 1), 1)
	return clampi(level + 2, CREATION_SPECIALTY_RANK, MAX_SPECIALTY_RANK)


## The highest rank this particular specialty may be raised to right now.
##
## Governed by the character's achievement level rank ceiling (Table G4 p. 31),
## with additional restrictions for Psionic Talents (Player's Handbook p. 228;
## Dark Matter p. 60, 71).
func max_rank_for_skill(character: Dictionary, skill_id: int) -> int:
	if character.is_empty():
		return CREATION_SPECIALTY_RANK
	var skill := get_skill_by_id(skill_id, character)
	if skill.is_empty():
		return 0
	if skill.get("type", "") == "broad":
		return 1

	var general_cap := max_skill_rank_for_character(character)

	# Psionic talent specialty caps (PHB p. 228 / Dark Matter p. 60, 71)
	if is_psionic_skill(skill) and not is_mindwalker_profession(character):
		var psi_cap := _max_rank_for_psionic_talent_specialty(character, skill_id)
		return mini(general_cap, psi_cap)

	return general_cap


func _max_rank_for_psionic_talent_specialty(character: Dictionary, skill_id: int) -> int:
	var is_dm: bool = is_setting_available(character, "Dark*Matter")
	var has_superior_talent: bool = is_perk_selected(character, "superior_talent")
	var superior_talent_cost: int = perk_cost_selected(character, "superior_talent") if has_superior_talent else 0

	var top_cap := 6
	var second_cap := 3
	var max_top_slots := 1

	if is_dm:
		if has_superior_talent and (superior_talent_cost == 4 or superior_talent_cost == 6):
			top_cap = 12
			second_cap = 6
			max_top_slots = 1
		else:
			top_cap = 12
			second_cap = 6
			max_top_slots = 1
	else:
		top_cap = 6
		second_cap = 3
		max_top_slots = 1

	var other_above_second := 0
	for other_id in selected_skill_ids(character):
		var o_id := _as_int(other_id)
		if o_id == skill_id:
			continue
		var o_skill := get_skill_by_id(o_id)
		if o_skill.is_empty() or not is_psionic_skill(o_skill) or String(o_skill.get("type", "")) != "specialty":
			continue
		if skill_rank(character, o_id) > second_cap:
			other_above_second += 1

	if other_above_second >= max_top_slots:
		return second_cap
	return top_cap



func next_skill_rank_cost(character: Dictionary, skill: Dictionary) -> int:
	var skill_id := _as_int(skill.get("id", -1))
	var rank := skill_rank(character, skill_id)
	if skill.get("type", "") == "broad":
		return skill_purchase_cost(character, skill, 1) if rank <= 0 else 0
	if rank >= max_rank_for_skill(character, skill_id):
		return 0
	return skill_purchase_cost(character, skill, rank + 1)


func is_free_species_skill(character: Dictionary, skill_id: int) -> bool:
	return free_species_skill_rank(character, skill_id) > 0


func skill_rank(character: Dictionary, skill_id: int) -> int:
	var free_rank := free_species_skill_rank(character, skill_id)

	var selected: Dictionary = character.get("selected_skills", {})
	var raw_val = selected.get(str(skill_id), selected.get(skill_id, null))
	if raw_val == null:
		return free_rank

	var skill := get_skill_by_id(skill_id, character)
	var rank := _selected_skill_entry_rank(raw_val)
	if skill.get("type", "") == "broad":
		return 1 if rank > 0 or free_rank > 0 else 0
	# The ceiling, not the purchase cap. This is skill_rank itself, so asking
	# max_rank_for_skill -- which reads the current rank -- would recurse; and a
	# rank the character already holds is bounded by what is legal to hold, not
	# by how far it may be raised in one step.
	return max(free_rank, clampi(rank, 0, max_skill_rank_for_character(character)))


func is_skill_selected(character: Dictionary, skill_id: int) -> bool:
	return skill_rank(character, skill_id) > 0


func set_skill_selected(character: Dictionary, skill_id: int, selected: bool) -> void:
	set_skill_rank(character, skill_id, 1 if selected else 0)


## Buy or sell a skill rank, honouring the one-rank-at-a-time purchase limit.
##
## This is the player-facing path. To restore an arbitrary legal rank -- loading
## a character, or a Gamemaster awarding one outright -- use force_skill_rank,
## which skips the step limit but still respects the rank ceiling.
func set_skill_rank(character: Dictionary, skill_id: int, rank: int) -> void:
	_write_skill_rank(character, skill_id, rank, false)


## Set a rank outright, ignoring the one-rank-at-a-time limit.
##
## For imports and Gamemaster awards, where the rank is a given rather than
## something being purchased a step at a time. The rank ceiling still applies.
func force_skill_rank(character: Dictionary, skill_id: int, rank: int) -> void:
	_write_skill_rank(character, skill_id, rank, true)
	# The awarded rank becomes the baseline too, or the hero would be unable to
	# raise the skill they were just given.
	var snapshot: Dictionary = character.get("skill_ranks_at_level", {})
	snapshot[str(skill_id)] = skill_rank(character, skill_id)
	character["skill_ranks_at_level"] = snapshot


func _write_skill_rank(character: Dictionary, skill_id: int, rank: int, allow_jump: bool) -> void:
	var selected: Dictionary = character.get("selected_skills", {})
	var skill := get_skill_by_id(skill_id, character)
	if skill.is_empty():
		return
	var is_broad: bool = skill.get("type", "") == "broad"
	var free_rank := free_species_skill_rank(character, skill_id)

	if is_broad and free_rank > 0:
		# Selling a racial broad back is a supported move that was unreachable.
		# skill_budget pays +3 SP for each id in sold_species_skills, and both
		# selected_skill_ids and summary() read the list -- but nothing ever
		# added to it, so the sell button was drawn and did nothing.
		if rank <= 0:
			var sold_list: Array = character.get("sold_species_skills", [])
			if not sold_list.has(skill_id):
				sold_list.append(skill_id)
				character["sold_species_skills"] = sold_list
			selected.erase(str(skill_id))
			for specialty in specialty_skills_for_broad(character, skill_id):
				selected.erase(str(_as_int(specialty.get("id", -1))))
			character["selected_skills"] = selected
		# Already granted at rank 1; there is no higher rank for a broad.
		return

	if rank > free_rank:
		# Taking back a racial broad that was sold restores the free grant
		# instead of charging for it, mirroring what the specialty path below
		# already does for its parent.
		if is_broad and is_normally_free_species_skill(character, skill_id):
			var sold_list: Array = character.get("sold_species_skills", [])
			if sold_list.has(skill_id):
				sold_list.erase(skill_id)
				character["sold_species_skills"] = sold_list
				character["selected_skills"] = selected
				return

		var rank_cap := (
			max_skill_rank_for_character(character) if allow_jump
			else max_rank_for_skill(character, skill_id)
		)
		selected[str(skill_id)] = 1 if is_broad else clampi(rank, 1, rank_cap)
		if skill.get("type", "") == "specialty":
			var broad_id := _as_int(skill.get("broad_id", -1))
			if broad_id >= 0:
				if is_normally_free_species_skill(character, broad_id):
					var sold_list: Array = character.get("sold_species_skills", [])
					if sold_list.has(broad_id):
						sold_list.erase(broad_id)
						character["sold_species_skills"] = sold_list
				elif not is_free_species_skill(character, broad_id):
					selected[str(broad_id)] = 1
	else:
		selected.erase(str(skill_id))
		if is_broad:
			for specialty in specialty_skills_for_broad(character, skill_id):
				selected.erase(str(_as_int(specialty.get("id", -1))))
	character["selected_skills"] = selected


func change_skill_rank(character: Dictionary, skill_id: int, delta: int) -> void:
	set_skill_rank(character, skill_id, skill_rank(character, skill_id) + delta)


func set_perk_selected(character: Dictionary, perk_id: String, cost: int) -> void:
	_set_character_option_selected(character, "selected_perks", PERK_DEFINITIONS, "cost_options", perk_id, cost)


func set_flaw_selected(character: Dictionary, flaw_id: String, bonus: int) -> void:
	_set_character_option_selected(character, "selected_flaws", FLAW_DEFINITIONS, "bonus_options", flaw_id, bonus)



func is_flaw_selected(character: Dictionary, flaw_id: String) -> bool:
	var selected: Dictionary = character.get("selected_flaws", {})
	return selected.has(flaw_id)


func is_perk_selected(character: Dictionary, perk_id: String) -> bool:
	var selected: Dictionary = character.get("selected_perks", {})
	return selected.has(perk_id) or achievements.is_perk_granted_by_achievement(character, perk_id)


func perk_cost_selected(character: Dictionary, perk_id: String) -> int:
	var selected: Dictionary = character.get("selected_perks", {})
	return _selected_character_option_entry_value(selected.get(perk_id, 0))


func flaw_bonus_selected(character: Dictionary, flaw_id: String) -> int:
	var selected: Dictionary = character.get("selected_flaws", {})
	return _selected_character_option_entry_value(selected.get(flaw_id, 0))


func selected_perks(character: Dictionary) -> Array:
	var rows := _selected_character_options(character, "selected_perks", PERK_DEFINITIONS, "cost")
	for granted in achievements.achievement_granted_perks(character):
		var granted_id := String(granted.get("id", ""))
		var already_listed := false
		for row in rows:
			if String(row.get("id", "")) == granted_id:
				already_listed = true
		if not already_listed:
			rows.append(granted)
	return rows


func selected_flaws(character: Dictionary) -> Array:
	return _selected_character_options(character, "selected_flaws", FLAW_DEFINITIONS, "bonus")


func perk_points_used(character: Dictionary) -> int:
	var total := 0
	for perk in _selected_character_options(character, "selected_perks", PERK_DEFINITIONS, "cost"):
		if not perk.get("gm_given", false):
			total += _as_int(perk.get("cost", 0))
	return total


func flaw_skill_points_bonus(character: Dictionary) -> int:
	var total := 0
	for flaw in selected_flaws(character):
		if not flaw.get("gm_given", false):
			total += _as_int(flaw.get("bonus", 0))
	return total


func selected_perk_count(character: Dictionary) -> int:
	return selected_perks(character).size()


func selected_flaw_count(character: Dictionary) -> int:
	return selected_flaws(character).size()


## Perks that count against the three-perk career limit.
##
## A perk bought as an achievement benefit is still a purchase and still counts;
## only one the Gamemaster handed over as a story reward is exempt. This used to
## exempt every achievement perk, which let a hero buy an unlimited number of
## them after creation.
func non_gm_perk_count(character: Dictionary) -> int:
	var count := 0
	for perk in selected_perks(character):
		if not perk.get("gm_given", false):
			count += 1
	return count


func non_gm_flaw_count(character: Dictionary) -> int:
	var count := 0
	for flaw in selected_flaws(character):
		if not flaw.get("gm_given", false):
			count += 1
	return count


func set_perk_gm_given(character: Dictionary, perk_id: String, gm_given: bool) -> void:
	_set_character_option_gm_given(character, "selected_perks", perk_id, gm_given)


func set_flaw_gm_given(character: Dictionary, flaw_id: String, gm_given: bool) -> void:
	_set_character_option_gm_given(character, "selected_flaws", flaw_id, gm_given)


func _set_character_option_gm_given(character: Dictionary, selected_key: String, option_id: String, gm_given: bool) -> void:
	var selected: Dictionary = character.get(selected_key, {})
	if not selected.has(option_id):
		return
	var raw_val = selected[option_id]
	var value := _selected_character_option_entry_value(raw_val)
	if gm_given:
		selected[option_id] = {
			"value": value,
			"gm_given": true
		}
	else:
		selected[option_id] = value
	character[selected_key] = selected


func skill_purchase_points_used(character: Dictionary) -> int:
	var selected: Dictionary = character.get("selected_skills", {})
	var used := 0
	for key in selected.keys():
		var skill := get_skill_by_id(_as_int(key), character)
		if skill.is_empty():
			continue
		used += skill_rank_total_cost(character, skill)
	return used


func skill_points_used(character: Dictionary) -> int:
	var lr_rebought := _as_int(character.get("last_resorts_rebought", 0))
	var lr_cost := _as_int(last_resorts(character).get("cost", 0))
	var lr_spent := lr_rebought * lr_cost
	return skill_purchase_points_used(character) + perk_points_used(character) + achievements.achievement_points_spent(character) + cybertech.cybertech_skill_points_used(character) + fx.fx_skill_purchase_points_used(character) + lr_spent


func broad_skills_used(character: Dictionary) -> int:
	var used_ids := {}
	for skill_id in get_free_skill_ids(character):
		if not skill_name_for_id(skill_id).is_empty():
			used_ids[_as_int(skill_id)] = true

	var selected: Dictionary = character.get("selected_skills", {})
	for key in selected.keys():
		var skill := get_skill_by_id(_as_int(key), character)
		if skill.get("type", "") == "broad":
			used_ids[_as_int(skill.get("id", -1))] = true
	return used_ids.size()


func additional_broad_skills_used(character: Dictionary) -> int:
	var used_ids := {}
	var selected: Dictionary = character.get("selected_skills", {})
	for key in selected.keys():
		var skill := get_skill_by_id(_as_int(key), character)
		if skill.get("type", "") == "broad" and not is_free_species_skill(character, _as_int(skill.get("id", -1))):
			used_ids[_as_int(skill.get("id", -1))] = true
	return used_ids.size()


func selected_skill_ids(character: Dictionary) -> Array:
	var ids := []
	var sold: Array = character.get("sold_species_skills", [])
	for skill_id in get_free_skill_ids(character):
		if not sold.has(skill_id) or skill_rank(character, skill_id) > 0:
			if not ids.has(skill_id):
				ids.append(skill_id)
	for skill_id in get_free_specialty_skill_ids(character):
		if not ids.has(skill_id):
			ids.append(skill_id)

	var selected: Dictionary = character.get("selected_skills", {})
	for key in selected.keys():
		var id := _as_int(key)
		if not ids.has(id):
			if skill_rank(character, id) > 0:
				ids.append(id)

	ids.sort()
	return ids


func selected_skills(character: Dictionary) -> Array:
	var rows := []
	for skill_id in selected_skill_ids(character):
		var skill := get_skill_by_id(skill_id, character)
		if skill.is_empty():
			continue
		var row := skill.duplicate(true)
		row["rank"] = skill_rank(character, skill_id)
		row["cost"] = skill_rank_total_cost(character, skill)
		row["next_cost"] = next_skill_rank_cost(character, skill)
		row["free"] = is_free_species_skill(character, skill_id)
		row["free_rank"] = free_species_skill_rank(character, skill_id)
		row["score"] = skill_score(character, skill)
		rows.append(row)
	return rows


## Skill check score. Callers reach this for skills the hero actually holds, but
## it also answers honestly for one they do not:
##   * a trained-only skill (blue type in Table P19 -- Powered Armor, Power
##     Martial Arts, Computer Operation, First Aid, ...) at rank 0 reports
##     usable = false; it cannot be attempted at all, at any score.
##   * any other skill at rank 0 falls back to the untrained score,
##     floor(ability / 2), rather than the full ability score.
## Source: Player's Handbook p. 63; Table P19.
func skill_score(character: Dictionary, skill: Dictionary) -> Dictionary:
	# Ability feat checks roll the full effective ability score at +1 step (+d4).
	if is_feat_check_skill(skill):
		return feat_check_score(character, String(skill.get("stat", skill.get("ability", "STR"))))
	# FX skills (Arcane Magic / Faith / Super Hero) live in the FX catalog and
	# need their own scoring logic.  Delegate rather than trying to run them
	# through the numbered-skill path, which would always report usable = false.
	if is_fx_skill(skill):
		return fx.fx_skill_score(character, String(skill.get("name", "")))

	var abilities := effective_abilities(character)
	var skill_id := _as_int(skill.get("id", -1))
	var ability := String(skill.get("stat", "STR"))
	var is_broad: bool = String(skill.get("type", "")) == "broad"
	var rank := skill_rank(character, skill_id)
	var trained_only: bool = not bool(skill.get("untrained", true))
	# A third state between trained-only and freely usable. An untrained hero
	# may not resolve one of these alone, but may still help someone who is
	# trained, contributing a step bonus under the assistance rules. Stored as
	# its own flag because a plain untrained boolean has no way to say it, and
	# reading it as "untrained: true" would permit an illegal solo check.
	var assist_only: bool = bool(skill.get("assist_only", false))
	var held: bool = rank > 0 or (is_broad and is_skill_selected(character, skill_id))

	# A broad skill covers every specialty beneath it. A hero holding Athletics
	# but no rank in Climb still rolls climb at the Athletics score with the
	# broad skill's +d4 die -- not as an untrained stranger at half Strength.
	#
	# skill_roll_notes_for_character() has told players this since the app was
	# written; nothing computed it, so owning the parent broad made a specialty
	# row read WORSE than rolling the broad directly. The exclusion in that same
	# sentence still holds: a specialty barred from untrained use stays barred.
	var parent_broad_id := _as_int(skill.get("broad_id", -1))
	var covered_by_broad: bool = (
		not is_broad
		and parent_broad_id >= 0
		and parent_broad_id != skill_id
		and is_skill_selected(character, parent_broad_id)
	)
	var using_broad_score: bool = (not held) and covered_by_broad

	var rank_bonus := 0 if is_broad else rank
	var base_ability := _as_int(abilities.get(ability, 10))
	if not held:
		if trained_only:
			return {
				"ordinary": 0,
				"good": 0,
				"amazing": 0,
				"die": "+d0",
				"usable": false,
				"trained_only": true,
				"assist_only": false,
				"reason": "%s cannot be attempted untrained. Source: Player's Handbook p. 63." % skill_label(skill),
			}
		if assist_only:
			return {
				"ordinary": 0,
				"good": 0,
				"amazing": 0,
				"die": "+d0",
				"usable": false,
				"trained_only": false,
				"assist_only": true,
				"reason": "%s cannot be resolved untrained on its own. An untrained hero may only assist someone who is trained, adding a step bonus to their check. Source: Player's Handbook p. 63; Table P19." % skill_label(skill),
			}
		if is_psionic_skill(skill) and not is_broad and is_setting_available(character, "Dark*Matter") and not is_mindwalker_profession(character):
			return {
				"ordinary": 0,
				"good": 0,
				"amazing": 0,
				"die": "+d0",
				"usable": false,
				"trained_only": true,
				"assist_only": false,
				"via_broad": false,
				"reason": "%s cannot be used untrained by human talents in Dark*Matter. Source: Dark*Matter Campaign Setting p. 71." % skill_label(skill),
			}
		if not using_broad_score:
			# Psionics is a closed system. Every discipline says so in its own
			# words -- "This skill can't be used untrained" -- and a specialty
			# marked untrained means "reachable with the broad skill alone",
			# not "reachable by a hero with no psionic training whatsoever".
			# Read the other way, twenty powers were rollable by anyone.
			if is_psionic_skill(skill):
				return {
					"ordinary": 0,
					"good": 0,
					"amazing": 0,
					"die": "+d0",
					"usable": false,
					"trained_only": true,
					"assist_only": false,
					"via_broad": false,
					"reason": "%s needs the %s broad skill. Psionic powers cannot be reached without training in their discipline. Source: Player's Handbook Chapter 14: Psionics." % [
						skill_label(skill), skill_name_for_id(parent_broad_id)
					],
				}
			base_ability = untrained_score(base_ability)
	var ordinary := base_ability + rank_bonus
	var good := int(floor(ordinary / 2.0))
	var sp_skill_bonus := _species_skill_step_bonus(character, skill_id)
	var mut_skill_bonus := mutations.mutation_skill_step_bonus(character, skill_id)
	var dazed := dazed_penalty(character)
	var step := (1 if is_broad or using_broad_score else 0) + sp_skill_bonus + mut_skill_bonus + dazed

	var step_breakdown: Array = []
	if is_broad:
		step_breakdown.append({"source": "Broad Skill Check", "step": 1, "detail": "Broad skills suffer a +1 step penalty (+d4)"})
	elif using_broad_score:
		step_breakdown.append({"source": "Covered by Broad Skill", "step": 1, "detail": "Untrained specialty covered by broad skill (+1 step penalty)"})
	if sp_skill_bonus != 0:
		step_breakdown.append({"source": "Species Aptitude", "step": sp_skill_bonus, "detail": "Inherent species trait modifier"})
	if mut_skill_bonus != 0:
		step_breakdown.append({"source": "Mutation Trait", "step": mut_skill_bonus, "detail": "Mutation modifier"})
	if dazed != 0:
		step_breakdown.append({"source": "Damage / Dazed Condition", "step": dazed, "detail": "Penalty from marked Mortal/Fatigue damage or Dazed state"})

	# Table P12 Encumbrance: +1/+2/+3 step penalty to STR and DEX checks
	if ability == "STR" or ability == "DEX":
		var enc := encumbrance(character)
		var enc_penalty := _as_int(enc.get("penalty", 0))
		step += enc_penalty
		if enc_penalty != 0:
			step_breakdown.append({"source": "Encumbrance", "step": enc_penalty, "detail": "Penalty from carrying heavy load"})

	# Mindwalker profession bonus (-1 step to focused broad skill and its specialties)
	if _as_int(character.get("profession_id", 0)) == 6:
		var broad_id := skill_id if skill.get("type", "") == "broad" else _as_int(skill.get("broad_id", -1))
		if _as_int(character.get("mindwalker_psionic_focus", -1)) == broad_id:
			step -= 1
			step_breakdown.append({"source": "Mindwalker Focus", "step": -1, "detail": "Psionic focus -1 step bonus"})
			
	# Combat Spec profession bonus (-1 step to chosen combat specialty skill)
	var effect_skill := skill.duplicate()
	effect_skill["broad_name"] = String(get_skill_by_id(parent_broad_id, character).get("name", skill.get("broad_name", "")))
	var support_step := FxEffects.modifier(character, "skill", effect_skill)
	step += support_step
	if support_step != 0:
		step_breakdown.append({"source": "Active FX", "step": support_step})
	if _as_int(character.get("profession_id", 0)) == 0: # Combat Spec primary
		if skill.get("type", "") == "specialty" and _as_int(character.get("combat_spec_bonus_specialty", -1)) == skill_id:
			step -= 1
			step_breakdown.append({"source": "Combat Specialist", "step": -1, "detail": "Chosen combat specialty -1 step bonus"})

	step += _perk_skill_step_bonus(character, skill_id, parent_broad_id, step_breakdown)

	return {
		"ordinary": ordinary,
		"good": good,
		"amazing": int(floor(ordinary / 4.0)),
		# The raw step total as well as the die it produces. `die` is what a sheet
		# shows; `step` is what a GM's situation modifier gets added to, and it
		# cannot be recovered from the notation -- action_step_die() caps at -5 and
		# collapses everything past +7 into a count of d20s.
		"step": step,
		"step_breakdown": step_breakdown,
		"die": action_step_die(step),
		"usable": true,
		"trained_only": trained_only,
		"assist_only": assist_only,
		"via_broad": using_broad_score,
	}



func _species_skill_step_bonus(character: Dictionary, skill_id: int) -> int:
	var species_id := _as_int(character.get("species_id", 0))
	if species_id == 2 and (skill_id == 62 or skill_id == 70):
		return -1
	if species_id == 4 and skill_id == 116:
		return -1
	return 0


func _perk_skill_step_bonus(character: Dictionary, skill_id: int, parent_broad_id: int, step_breakdown: Array) -> int:
	var bonus := 0
	if is_perk_selected(character, "animal_friend") and (skill_id == 122 or parent_broad_id == 122):
		bonus -= 1
		step_breakdown.append({
			"source": "Animal Friend",
			"step": -1,
			"detail": "Animal Friend perk grants a -1 step bonus to Animal Handling checks. Source: Player's Handbook p. 104.",
		})
	if is_perk_selected(character, "danger_sense") and skill_id == 126:
		bonus -= 2
		step_breakdown.append({
			"source": "Danger Sense",
			"step": -2,
			"detail": "Danger Sense perk grants a -2 step bonus to Awareness-intuition checks. Source: Player's Handbook p. 104.",
		})
	if is_perk_selected(character, "fortitude") and skill_id == 53:
		bonus -= 1
		step_breakdown.append({
			"source": "Fortitude",
			"step": -1,
			"detail": "Fortitude perk grants a -1 step bonus to Stamina-endurance checks. Source: Player's Handbook p. 105.",
		})
	if is_perk_selected(character, "observant") and skill_id == 127:
		bonus -= 1
		step_breakdown.append({
			"source": "Observant",
			"step": -1,
			"detail": "Observant perk grants a -1 step bonus to Awareness-perception checks. Source: Player's Handbook p. 105.",
		})
	if is_perk_selected(character, "gearhead") and (skill_id == 116 or skill_id == 117):
		bonus -= 1
		step_breakdown.append({
			"source": "Gearhead",
			"step": -1,
			"detail": "Gearhead perk grants a -1 step bonus to Technical Science-repair and juryrig checks. Source: Dark Matter Campaign Setting p. 59.",
		})
	return bonus


func validate(character: Dictionary) -> Array:
	var messages := []

	_validate_profession(character, messages)
	_validate_abilities(character, messages)
	_validate_skills(character, messages)
	_validate_perks_and_flaws(character, messages)
	_validate_achievements(character, messages)
	_validate_psionics(character, messages)
	_validate_fx(character, messages)
	_validate_mutations(character, messages)
	_validate_cybertech(character, messages)
	_validate_dark_matter(character, messages)

	return messages


func _validate_profession(character: Dictionary, messages: Array) -> void:
	var profession := get_profession_by_id(_as_int(character.get("profession_id", -1), -1))
	if profession.is_empty():
		messages.append("Select a recognized profession.")


## Whether this character is played in Dark*Matter.
##
## One reading, here rather than in each module, because the stored value has
## varied -- "Dark*Matter" and "Dark Matter" both appear in saved files -- and a
## check written afresh each time is a check that will eventually be written
## strictly and silently stop matching half of them.
func is_dark_matter(character: Dictionary) -> bool:
	return is_setting_available(character, "Dark*Matter")


## What Dark*Matter changes mechanically from the core rules.
##
## Dark*Matter-specific mechanical validation.
##
## Species and profession fit are intentionally absent: those are campaign
## choices for the GM, not character-builder legality checks.
func _validate_dark_matter(character: Dictionary, messages: Array) -> void:
	if not is_dark_matter(character):
		return

	_validate_dark_matter_fx(character, messages)
	_validate_dark_matter_psionic_energy(character, messages)


## What a Dark*Matter talent may add to their psionic energy pool.
##
## Bought with achievement points from 6th level, three in a lifetime. The
## per-level half of the rule -- one point at any given level -- is deliberately
## not enforced: the book does not say whether an unspent level's allowance
## carries forward, and a hero who reached 9th level having bought none has
## either three waiting or one, depending on a reading nobody has written down.
## Source: Dark Matter Campaign Setting Part 1: Player Rules p. 59.
func _validate_dark_matter_psionic_energy(character: Dictionary, messages: Array) -> void:
	var bought := _as_int(character.get("psionic_energy_bought", 0))
	if bought <= 0:
		return

	var level := achievements.achievement_level_for_points(
		_as_int(character.get("achievement_points", 0))
	)
	if level < DARK_MATTER_PEP_PURCHASE_MIN_LEVEL:
		messages.append(
			"Psionic energy may not be bought before %dth level, and this hero is %d. Source: Dark Matter Campaign Setting Part 1: Player Rules p. 59."
			% [DARK_MATTER_PEP_PURCHASE_MIN_LEVEL, level]
		)
	if bought > DARK_MATTER_PEP_PURCHASE_MAX:
		messages.append(
			"A Dark*Matter talent may buy at most %d psionic energy points in a lifetime, and this hero has %d. Source: Dark Matter Campaign Setting Part 1: Player Rules p. 59."
			% [DARK_MATTER_PEP_PURCHASE_MAX, bought]
		)


## The FX rules Dark*Matter substitutes for the Beyond Science ones.
##
## A hero wishing to use FX simply chooses to be an FX talent -- there is no perk
## to buy. What the setting does impose is a single broad skill. A GM-approved
## Adept instead follows the explicit Adept crossover rules below.
## Source: Dark Matter Campaign Setting p. 76.
func _validate_dark_matter_fx(character: Dictionary, messages: Array) -> void:
	var held: Array = []
	for broad in fx.get_broad_skills():
		if typeof(broad) != TYPE_DICTIONARY:
			continue
		var broad_name := String(broad.get("name", ""))
		if fx.is_fx_skill_selected(character, broad_name):
			held.append(broad_name)
	if held.is_empty():
		return

	var is_adept := fx.is_fx_adept(character)
	if not is_adept and held.size() > DARK_MATTER_FX_TALENT_MAX_BROADS:
		held.sort()
		messages.append(
			"A Dark*Matter FX talent may buy only %d FX broad skill, and this hero holds %d (%s). Source: Dark Matter Campaign Setting p. 76."
			% [DARK_MATTER_FX_TALENT_MAX_BROADS, held.size(), ", ".join(held)]
		)

	var selected: Dictionary = character.get("fx", {}).get("selected_skills", {})
	if is_adept:
		if optional_rule_enabled(character, "dm_adept_unrestricted_ranks"):
			return
		var primary_group := fx.primary_broad_group(character)
		for key in selected.keys():
			var name := String(key)
			var specialty := fx.get_specialty_skill(name)
			if specialty.is_empty():
				continue
			var skill_broad := String(specialty.get("broad_skill", ""))
			var cap := (
				DARK_MATTER_FX_TALENT_TOP_RANK
				if not primary_group.is_empty() and skill_broad == primary_group
				else DARK_MATTER_FX_TALENT_OTHER_RANK
			)
			var rank := fx.fx_skill_rank(character, name)
			if rank > cap:
				messages.append(
					"%s is at rank %d; with full Adept ranks off, Dark*Matter caps chosen-school specialties at rank 6 and other schools at rank 3."
					% [name, rank]
				)
		return

	# One specialty may reach rank 6 and every other is held to rank 3. Counted
	# rather than checked per skill, because the rule is about the set: two
	# specialties at rank 6 is legal for neither of them individually.
	var above_the_line: Array = []
	var over_the_cap: Array = []
	# Walked from the hero's own selections rather than the catalog: the same
	# spell appears under more than one school, so a catalog sweep counted one
	# rank-6 specialty three times and reported a hero who had broken a rule they
	# had not broken.
	for key in selected.keys():
		var name := String(key)
		if fx.get_specialty_skill(name).is_empty():
			continue
		var rank := fx.fx_skill_rank(character, name)
		if rank > DARK_MATTER_FX_TALENT_TOP_RANK:
			over_the_cap.append("%s at rank %d" % [name, rank])
		elif rank > DARK_MATTER_FX_TALENT_OTHER_RANK:
			above_the_line.append("%s at rank %d" % [name, rank])

	for entry in over_the_cap:
		messages.append(
			"A Dark*Matter FX talent may not exceed rank %d in any specialty, and has %s. Source: Dark Matter Campaign Setting, Chapter 3: Heroes of Dark Matter."
			% [DARK_MATTER_FX_TALENT_TOP_RANK, entry]
		)

	if above_the_line.size() > 1:
		messages.append(
			"A Dark*Matter FX talent may raise one specialty above rank %d, and has %d (%s). Source: Dark Matter Campaign Setting, Chapter 3: Heroes of Dark Matter."
			% [DARK_MATTER_FX_TALENT_OTHER_RANK, above_the_line.size(), ", ".join(above_the_line)]
		)


func _validate_abilities(character: Dictionary, messages: Array) -> void:
	var total := ability_total(character)
	var target := ability_point_total(character)
	if total != target:
		if target == 60:
			messages.append("Ability total must be 60; current total is %d. Source: Player's Handbook Table P4 p. 31." % total)
		else:
			messages.append("Ability total must be %d (campaign target); current total is %d." % [target, total])

	var abilities: Dictionary = character.get("abilities", {})
	var ach_abilities := achievement_adjusted_abilities(character)
	for ability in ABILITIES:
		var limits := ability_limits(character, ability)
		var score := _as_int(abilities.get(ability, 0))
		if score < _as_int(limits[0]) or score > _as_int(limits[1]):
			messages.append("%s must be between %d and %d for this species and profession. Source: Player's Handbook Tables P1 and P3." % [ability, _as_int(limits[0]), _as_int(limits[1])])
		var achievement_adjusted_score := _as_int(ach_abilities.get(ability, score))
		if achievement_adjusted_score > _as_int(limits[1]):
			messages.append("%s achievement increases exceed the species maximum of %d. Source: Player's Handbook Table P29." % [ability, _as_int(limits[1])])


func _validate_skills(character: Dictionary, messages: Array) -> void:
	var remaining := skill_budget(character) - skill_points_used(character)
	if remaining < 0:
		messages.append("Skill points are overspent by %d. Source: Player's Handbook Chapter 4 p. 34." % abs(remaining))

	if optional_rule_enabled(character, "2b"):
		var additional_broad_remaining := additional_broad_skill_limit(character) - additional_broad_skills_used(character)
		if additional_broad_remaining < 0:
			messages.append("Additional broad skills exceed Optional Rule 2B by %d." % abs(additional_broad_remaining))
	else:
		var broad_remaining := max_broad_skills(character) - broad_skills_used(character)
		if broad_remaining < 0:
			messages.append("Broad skills exceed the allowed maximum by %d. Source: Player's Handbook Table P5 p. 34." % abs(broad_remaining))

	var selected: Dictionary = character.get("selected_skills", {})
	var species_info := get_species_by_id(_as_int(character.get("species_id", 0)))
	var prof_id := _as_int(character.get("profession_id", 0))
	if String(species_info.get("name", "")) == "Fraal" and prof_id != 6 and prof_id != 7:
		for key in selected.keys():
			var skill := get_skill_by_id(_as_int(key))
			if skill.get("category", "") == "psionic" or skill.get("source", "") == "psionics":
				var broad_id := _as_int(skill.get("broad_id", -1))
				if skill.get("type", "") == "specialty" and broad_id != 525 and broad_id != 901:
					messages.append("Fraal Psionic Talents (non-Mindwalkers) must select all specialty skills from the Telepathy discipline. Source: Player's Handbook p. 22.")
					break
	elif is_dark_matter(character):
		# Dark*Matter reaches psionics through a perk rather than a career or an
		# optional rule: there is no Mindwalker to be, so Psionic Awareness is the
		# only door in and every psionic hero in the setting is a talent.
		if not is_perk_selected(character, "psionic_awareness"):
			for key in selected.keys():
				if is_psionic_skill(get_skill_by_id(_as_int(key))):
					messages.append("Dark*Matter psionics require the Psionic Awareness perk; a hero without it is not a talent. Source: Dark Matter Campaign Setting, Chapter 3: Heroes of Dark Matter.")
					break
	elif String(species_info.get("name", "")) != "Fraal" and not is_mindwalker_profession(character) and not optional_rule_enabled(character, "psionic_talents"):
		for key in selected.keys():
			var skill := get_skill_by_id(_as_int(key))
			if is_psionic_skill(skill):
				messages.append("Psionic skills are only available to Mindwalkers or when the Psionic Talents optional rule is permitted. Source: Player's Handbook Chapter 14.")
				break

	for key in selected.keys():
		var skill := get_skill_by_id(_as_int(key), character)
		var rank := skill_rank(character, _as_int(key))
		var max_rank := max_skill_rank_for_character(character)
		if skill.get("type", "") == "specialty" and rank > max_rank:
			messages.append("%s cannot exceed rank %d. Source: Player's Handbook Table P28 p. 125." % [skill_label(skill, character), max_rank])
		if skill.get("type", "") != "specialty":
			continue
		var broad_id := _as_int(skill.get("broad_id", -1))
		if broad_id < 0 and is_custom_skill(skill):
			continue
		if not is_skill_selected(character, broad_id):
			var broad_skill := get_skill_by_id(broad_id, character)
			messages.append("%s requires the %s broad skill. Source: Player's Handbook p. 35." % [skill.get("name", "Specialty"), broad_skill.get("name", "parent")])


## What a psionic talent -- anyone who is not a Mindwalker -- may hold.
##
## "A talent is entitled to purchase one psionic broad skill... He is allowed to
## purchase as many as two psionic specialty skills... One of those specialty
## skills can be improved to as high as rank 6, while the other one can be
## raised to rank 3." (Player's Handbook p. 228.)
##
## None of it was enforced. A Combat Spec could hold all four disciplines and
## every power under them, each at rank 12.
func _validate_psionics(character: Dictionary, messages: Array) -> void:
	if is_mindwalker_profession(character):
		return

	var is_dm: bool = is_setting_available(character, "Dark*Matter")
	var has_superior_talent: bool = is_perk_selected(character, "superior_talent")
	var superior_talent_cost: int = perk_cost_selected(character, "superior_talent") if has_superior_talent else 0

	var broads := []
	var specialties := []
	var specialties_by_broad: Dictionary = {}

	for skill_id in selected_skill_ids(character):
		var skill := get_skill_by_id(_as_int(skill_id))
		if skill.is_empty() or not is_psionic_skill(skill):
			continue
		if String(skill.get("type", "")) == "broad":
			broads.append(skill_label(skill))
		elif skill_rank(character, _as_int(skill_id)) > 0:
			var broad_id := _as_int(skill.get("broad_id", -1))
			specialties.append([skill_label(skill), skill_rank(character, _as_int(skill_id)), broad_id])
			if not specialties_by_broad.has(broad_id):
				specialties_by_broad[broad_id] = 0
			specialties_by_broad[broad_id] += 1

	if broads.is_empty():
		return

	var max_broads: int = PSIONIC_TALENT_MAX_BROADS
	var max_specialties: int = PSIONIC_TALENT_MAX_SPECIALTIES
	var rank_caps: Array = PSIONIC_TALENT_RANK_CAPS

	if is_dm:
		if has_superior_talent and superior_talent_cost == 4:
			max_broads = 2
			max_specialties = 4
			rank_caps = [12, 6, 6, 6]
			for b_id in specialties_by_broad:
				if specialties_by_broad[b_id] > 2:
					var b_name := skill_name_for_id(b_id)
					messages.append(
						"Superior Talent (4 SP) allows at most 2 specialty skills per broad skill, but %s has %d. Source: Dark Matter p. 60."
						% [b_name, specialties_by_broad[b_id]]
					)
		elif has_superior_talent and superior_talent_cost == 6:
			max_broads = 1
			max_specialties = 4
			rank_caps = [12, 6, 6, 6]
		else:
			max_broads = 1
			max_specialties = 2
			rank_caps = [12, 6]

	if broads.size() > max_broads:
		var src := "Dark Matter p. 60" if (is_dm and has_superior_talent) else ("Dark Matter p. 71" if is_dm else "Player's Handbook p. 228")
		messages.append(
			"A psionic talent may hold only %d psionic broad skill(s), and this hero holds %d (%s). Source: %s."
			% [max_broads, broads.size(), ", ".join(broads), src]
		)

	if specialties.size() > max_specialties:
		var src := "Dark Matter p. 60" if (is_dm and has_superior_talent) else ("Dark Matter p. 71" if is_dm else "Player's Handbook p. 228")
		messages.append(
			"A psionic talent may buy at most %d psionic specialty skills, and this hero has %d. Source: %s."
			% [max_specialties, specialties.size(), src]
		)

	# Sort by rank and hold each to the cap at its position.
	specialties.sort_custom(func(a, b): return _as_int(a[1]) > _as_int(b[1]))
	for index in specialties.size():
		var cap := 0
		if index < rank_caps.size():
			cap = _as_int(rank_caps[index])
		var rank := _as_int(specialties[index][1])
		if rank > cap:
			if is_dm:
				messages.append(
					"%s is at rank %d. In Dark*Matter, a talent may raise one specialty to rank 12 and other specialties to rank 6. Source: Dark Matter p. 71."
					% [specialties[index][0], rank]
				)
			else:
				messages.append(
					"%s is at rank %d. A psionic talent may raise one specialty to rank 6 and a second to rank 3. Source: Player's Handbook p. 228."
					% [specialties[index][0], rank]
				)


## How many schools, faiths and categories a hero may hold at once.
##
## The three pillars answer this differently, and none of the three was checked:
## a hero could hold two religions and two arcane schools at the same time.
## Source: Beyond Science: A Guide to FX.
func _validate_fx(character: Dictionary, messages: Array) -> void:
	var faiths := []
	var schools := []
	var broads := []
	for broad in fx.get_broad_skills():
		if typeof(broad) != TYPE_DICTIONARY:
			continue
		var broad_name := String(broad.get("name", ""))
		if not fx.is_fx_skill_selected(character, broad_name):
			continue
		broads.append(broad_name)
		match String(broad.get("category", "")):
			"Faith":
				faiths.append(broad_name)
			"Arcane Magic":
				schools.append(broad_name)

	# A believer holds one faith. Taking up another abandons the first outright,
	# along with its miracles.
	if faiths.size() > 1:
		messages.append(
			"A hero may hold only one Faith at a time, and currently holds %d (%s). Taking up a new faith forfeits the old one and its miracles. Source: Beyond Science: A Guide to FX."
			% [faiths.size(), ", ".join(faiths)]
		)

	# An arcanist studies one school to the exclusion of the others.
	if schools.size() > 1:
		messages.append(
			"Arcane Magic is studied one school at a time, and this hero holds %d (%s). Source: Beyond Science: A Guide to FX."
			% [schools.size(), ", ".join(schools)]
		)

	# Faith and Arcane Magic are mutually incompatible traditions.
	if not faiths.is_empty() and not schools.is_empty():
		messages.append(
			"A hero cannot practice both Faith and Arcane Magic (%s and %s). Source: Beyond Science: A Guide to FX p. 5."
			% [", ".join(faiths), ", ".join(schools)]
		)

	# Super Power categories are deliberately not checked here: they are the one
	# pillar a hero may mix freely.

	var is_dm := is_dark_matter(character)
	var is_talent := fx.is_fx_talent(character)
	if is_talent and broads.size() > 1:
		messages.append(
			"An FX Talent may purchase only one FX broad skill, and currently holds %d (%s). Source: Beyond Science: A Guide to FX p. 6."
			% [broads.size(), ", ".join(broads)]
		)
	var max_top_slots := 1 if is_dm else 2
	var fx_specialties_above_3 := []

	for skill_name in character.get("fx", {}).get("selected_skills", {}).keys():
		var name := String(skill_name)
		var specialty := fx.get_specialty_skill(name)
		if specialty.is_empty():
			continue
		var rank := fx.fx_skill_rank(character, name)
		var max_rank := max_skill_rank_for_character(character)
		if rank > max_rank:
			messages.append("%s cannot exceed rank %d. Source: Player's Handbook Table P28 p. 125; Beyond Science p. 5." % [name, max_rank])
		if is_talent:
			if rank > 6:
				messages.append(
					"%s is at rank %d, exceeding the FX talent maximum rank of 6. Source: Beyond Science: A Guide to FX p. 3."
					% [name, rank]
				)
			elif rank > 3:
				fx_specialties_above_3.append(name)
		var parent := String(specialty.get("broad_skill", ""))
		if not fx.is_fx_skill_selected(character, parent):
			messages.append("%s requires the %s broad skill. Source: Beyond Science: A Guide to FX p. 5." % [name, parent])

	if is_talent and fx_specialties_above_3.size() > max_top_slots:
		if is_dm:
			messages.append(
				"In Dark*Matter, an FX talent may raise only a single specialty to rank 6, with all others capped at rank 3 (%d specialties exceed rank 3: %s). Source: Dark Matter p. 74-75; Beyond Science p. 3."
				% [fx_specialties_above_3.size(), ", ".join(fx_specialties_above_3)]
			)
		else:
			messages.append(
				"An FX talent may raise at most two specialties to rank 6, with all others capped at rank 3 (%d specialties exceed rank 3: %s). Source: Beyond Science: A Guide to FX p. 3."
				% [fx_specialties_above_3.size(), ", ".join(fx_specialties_above_3)]
			)

	var sp_info := get_species_by_id(_as_int(character.get("species_id", -1)))
	var sp_name := String(sp_info.get("name", ""))
	if fx.is_fx_skill_selected(character, "Incantation") and sp_name != "Sasquatch":
		messages.append("Only Sasquatch are capable of Incantation Faith FX. Source: Beyond Science p. 47; Dark Matter Chapter 10 p. 261.")


func _validate_perks_and_flaws(character: Dictionary, messages: Array) -> void:
	var perks_limit_count := non_gm_perk_count(character)
	if perks_limit_count > 3:
		messages.append("A starting hero can have no more than three standard perks (excluding GM-given). Current: %d. Source: Player's Handbook p. 103." % perks_limit_count)

	var perk_pts := perk_points_used(character)
	if perk_pts > 10:
		messages.append("A starting hero can spend at most 10 skill points on perks (currently %d). Source: Player's Handbook p. 103." % perk_pts)

	var flaws_limit_count := non_gm_flaw_count(character)
	if flaws_limit_count > 3:
		messages.append("A starting hero can have no more than three standard flaws (excluding GM-given). Current: %d. Source: Player's Handbook p. 107." % flaws_limit_count)

	var flaw_pts := flaw_skill_points_bonus(character)
	if flaw_pts > 10:
		messages.append("A starting hero can gain at most 10 bonus skill points from flaws (currently %d). Source: Player's Handbook p. 107." % flaw_pts)

	if is_perk_selected(character, "heightened_ability") and heightened_ability_target(character).is_empty():
		messages.append("Heightened Ability perk requires selecting an ability to increase. Source: Player's Handbook p. 104.")

	if is_perk_selected(character, "fx_mastery") and fx_mastery_target(character).is_empty():
		messages.append("FX Mastery perk requires selecting an FX specialty skill. Source: Beyond Science: A Guide to FX p. 4.")

	if is_perk_selected(character, "fx_awareness") and fx_awareness_target(character).is_empty():
		messages.append("FX Awareness perk requires selecting an FX type (Arcane Magic, Faith, or Super Power). Source: Beyond Science: A Guide to FX p. 4.")

	if is_perk_selected(character, "fx_resistance") and fx_resistance_target(character).is_empty():
		messages.append("FX Resistance perk requires selecting an FX type (Arcane Magic, Faith, or Super Power). Source: Beyond Science: A Guide to FX p. 4.")

	# Dark Matter: Dilettante (no skill rank may exceed current hero level)
	if is_flaw_selected(character, "dilettante"):
		var lvl := _as_int(character.get("achievement_level", 1), 1)
		for skill in selected_skills(character):
			var r := skill_rank(character, _as_int(skill.get("id", -1)))
			if r > lvl:
				messages.append("Dilettante flaw restricts skill ranks to hero level (%d). %s has rank %d. Source: Dark Matter p. 61." % [lvl, skill_label(skill), r])

	# Dark Matter: Criminal Record incompatible with Hidden Identity (3 pt)
	if is_flaw_selected(character, "criminal_record") and is_perk_selected(character, "hidden_identity"):
		if perk_cost_selected(character, "hidden_identity") == 3:
			messages.append("Criminal Record flaw is incompatible with the 3-point version of Hidden Identity. Source: Dark Matter p. 61.")

	# Dataware: Unarmored incompatible with Hidden System
	if is_flaw_selected(character, "unarmored") and is_perk_selected(character, "hidden_system"):
		messages.append("Unarmored flaw cannot be taken with the Hidden System perk. Source: Dataware p. 81.")


func _validate_achievements(character: Dictionary, messages: Array) -> void:
	var available_ap := achievements.achievement_points_available(character)
	if available_ap < 0:
		messages.append("Achievement points are overspent by %d. Source: Player's Handbook Table P29." % abs(available_ap))

	for entry in achievements.selected_achievements(character):
		var achievement: Dictionary = entry.get("achievement", {})
		var min_level := _as_int(achievements.achievement_cost_entry(achievement, character).get("min_level", 99))
		var bought_level := _as_int(entry.get("level", 1))
		if bought_level < min_level:
			messages.append("%s requires hero level %d for the current profession." % [String(entry.get("name", achievement.get("name", "Achievement"))), min_level])
		var effect: Dictionary = achievement.get("effect", {})
		if String(effect.get("type", "")) == "remove_flaw" and String(entry.get("target_id", "")).is_empty():
			messages.append("Remove Flaw requires a selected flaw target.")


func _validate_mutations(character: Dictionary, messages: Array) -> void:
	var raw_mutations: Dictionary = character.get("mutations", {})
	var raw_adv: Array = raw_mutations.get("advantages", [])
	var raw_drawbacks: Array = raw_mutations.get("drawbacks", [])
	var has_mutation_data: bool = not raw_adv.is_empty() or not raw_drawbacks.is_empty()
	var species_info := get_species_by_id(_as_int(character.get("species_id", 0)))
	var species_name := String(species_info.get("name", ""))
	if (mutations.mutations_enabled(character) or has_mutation_data) and (species_name != "Human" and species_name != "Mutant"):
		messages.append("Mutations are only available to human heroes. Source: Player's Handbook Chapter 13.")

	if mutations.mutations_enabled(character):
		var advantages := mutations.selected_mutation_advantages(character)
		var drawbacks := mutations.selected_mutation_drawbacks(character)
		if advantages.is_empty():
			messages.append("A mutant hero must have at least one advantageous mutation. Source: Player's Handbook p. 214.")
		if drawbacks.is_empty():
			messages.append("A mutant hero must have at least one mutation drawback. Source: Player's Handbook p. 214.")
		if mutations.mutation_advantage_points_remaining(character) < 0:
			messages.append("Advantageous mutation points are overspent by %d." % abs(mutations.mutation_advantage_points_remaining(character)))
		if mutations.mutation_drawback_points_remaining(character) < 0:
			messages.append("Mutation drawback points are overspent by %d." % abs(mutations.mutation_drawback_points_remaining(character)))
		for tier in ["Ordinary", "Good", "Amazing"]:
			var cap := mutations._mutation_advantage_tier_cap(tier)
			var count := mutations._mutation_tier_count(advantages, tier)
			var allowed_count := _as_int(mutations.mutation_distribution(character, "advantage").get(tier, 0))
			if count > allowed_count:
				messages.append("Advantageous mutations exceed the selected point distribution for %s by %d." % [tier, count - allowed_count])
			if cap > 0 and count > cap:
				messages.append("A mutant can have no more than %d %s advantageous mutation%s. Source: Player's Handbook p. 216." % [cap, tier, "" if cap == 1 else "s"])
		for tier in ["Slight", "Moderate", "Extreme"]:
			var count := mutations._mutation_tier_count(drawbacks, tier)
			var allowed_count := _as_int(mutations.mutation_distribution(character, "drawback").get(tier, 0))
			if count > allowed_count:
				messages.append("Mutation drawbacks exceed the selected point distribution for %s by %d." % [tier, count - allowed_count])
		if is_dark_matter(character):
			for adv in advantages:
				if String(adv.get("tier", "")) == "Amazing":
					messages.append("Mutant heroes in Dark*Matter are restricted to Ordinary and Good advantages; %s is Amazing. Source: Dark Matter Campaign Setting p. 59, 74." % adv.get("name", ""))
			for drw in drawbacks:
				if String(drw.get("tier", "")) == "Extreme":
					messages.append("Mutant heroes in Dark*Matter are restricted to Slight and Moderate drawbacks; %s is Extreme. Source: Dark Matter Campaign Setting p. 59, 74." % drw.get("name", ""))


func _validate_cybertech(character: Dictionary, messages: Array) -> void:
	if not cybertech.cybertech_enabled(character):
		return
	var remaining := cybertech.cyber_tolerance_remaining(character)
	if remaining < 0:
		messages.append("Installed cybertech exceeds cyber tolerance by %d (%d of %d used). Source: Player's Handbook Chapter 15." % [
			abs(remaining),
			cybertech.cyber_tolerance_used(character),
			cybertech.cyber_tolerance_total(character),
		])


func summary(character: Dictionary) -> Dictionary:
	ensure_character_shape(character)

	var used_points := skill_points_used(character)
	var total_skill_budget := skill_budget(character)
	var broad_used := broad_skills_used(character)
	var max_broads := max_broad_skills(character)
	var additional_broad_used := additional_broad_skills_used(character)
	var additional_broad_max := additional_broad_skill_limit(character)
	var achievement_points := _as_int(character.get("achievement_points", 0))
	var achievement_used := achievements.achievement_points_used(character)
	var achievement_available := achievements.achievement_points_available(character)
	var perk_points := perk_points_used(character)
	var flaw_bonus := flaw_skill_points_bonus(character)
	var skill_purchase_points := skill_purchase_points_used(character)
	var achievement_spending := achievements.achievement_points_spent(character)
	var sold_list: Array = character.get("sold_species_skills", [])
	var sold_broads_count := 0
	for skill_id in get_free_skill_ids(character):
		if sold_list.has(skill_id):
			sold_broads_count += 1

	character["achievement_points_available"] = achievement_available
	return {
		"achievement_level": achievements.achievement_level_for_points(achievement_points),
		"achievement_points": achievement_points,
		"achievement_points_for_sp": achievements.achievement_points_for_current_level(achievement_points),
		"achievements.achievement_points_used": achievement_used,
		"achievements.achievement_points_available": achievement_available,
		"achievements.achievement_next_level_points": achievements.achievement_next_level_points(achievement_points),
		"achievements.achievement_points_to_next_level": achievements.achievement_points_to_next_level(character),
		"achievements.achievement_skill_bonus": achievements.achievement_skill_bonus(character),
		"starting_skill_budget": starting_skill_budget(character),
		"sold_broads_count": sold_broads_count,
		"ability_total": ability_total(character),
		"ability_target": ability_point_total(character),
		"effective_abilities": effective_abilities(character),
		"skill_budget": total_skill_budget,
		"skill_points_used": used_points,
		"skill_purchase_points_used": skill_purchase_points,
		"skill_points_remaining": total_skill_budget - used_points,
		"achievement_benefit_points_used": achievement_spending,
		"achievements.selected_achievements": achievements.selected_achievements(character),
		"perk_points_used": perk_points,
		"perk_count": selected_perk_count(character),
		"flaw_skill_points_bonus": flaw_bonus,
		"flaw_count": selected_flaw_count(character),
		"broad_skills_used": broad_used,
		"max_broad_skills": max_broads,
		"broad_skills_remaining": max_broads - broad_used,
		"racial_broad_skills": racial_broad_skills_count(character),
		"additional_broad_skills_used": additional_broad_used,
		"additional_broad_skill_limit": additional_broad_max,
		"additional_broad_skills_remaining": additional_broad_max - additional_broad_used,
		"action_check": action_check(character),
		"durability": durability(character),
		"movement": movement(character),
		"encumbrance": encumbrance(character),
		"age_category": age_category(character),
		"last_resorts": last_resorts(character),
		"equipment": equipment.equipment_summary(character),
		"mutations": mutations.mutation_summary(character),
		"cybertech": cybertech.cybertech_summary(character),
		"permanent_fx_effects": fx.permanent_fx_effects_summary(character),
		"fx_defense_forms": fx.fx_defense_forms(character),
		"validations": validate(character),
	}


## Evaluate a dice check against a target score.
## Core formula: Roll 1d20 (Control Die) +/- Situation Die <= Target Score.
## Degrees of Success: Critical Failure (natural 20), Failure (> target),
## Marginal (= target + 1), Ordinary (<= target), Good (<= target / 2),
## Amazing (<= target / 4), Auto Success (natural 1 unless situation die >= +d20).
func resolve_check(control_die: int, situation_roll: int, target_score: int, situation_die_str: String = "", allow_marginal: bool = true) -> Dictionary:
	var total := control_die + situation_roll
	var is_crit_fail := control_die == 20
	var is_auto_success := false
	if control_die == 1:
		var parsed := DiceNotation.parse(situation_die_str)
		var sides := _as_int(parsed.get("sides", 0))
		var sign_val := _as_int(parsed.get("sign", 1), 1)
		# Automatic Success unless situation die is +d20 or higher (step >= 5)
		if not (sign_val > 0 and sides >= 20):
			is_auto_success = true

	var degree := ""
	if is_crit_fail:
		degree = "Critical Failure"
	elif is_auto_success and total > target_score:
		degree = "Ordinary" # Auto success ensures at least Ordinary
	elif total <= int(floor(target_score / 4.0)):
		degree = "Amazing"
	elif total <= int(floor(target_score / 2.0)):
		degree = "Good"
	elif total <= target_score:
		degree = "Ordinary"
	elif allow_marginal and total == target_score + 1:
		degree = "Marginal"
	else:
		degree = "Failure"

	return {
		"control_die": control_die,
		"situation_roll": situation_roll,
		"total": total,
		"target_score": target_score,
		"degree": degree,
		"is_success": degree in ["Ordinary", "Good", "Amazing", "Marginal"],
		"is_critical_failure": is_crit_fail,
		"is_auto_success": is_auto_success,
	}


## Applies damage according to Alternity damage propagation & degradation rules.
## Damage types: "stun", "wound", "mortal", "fatigue".
## Armor absorbs primary damage only; armor never absorbs secondary damage.
## Secondary Stun from Wound: floor(attack_damage / 2).
## Secondary Damage from Mortal: floor(attack_damage / 2) Wound and floor(attack_damage / 2) Stun.
## Heavy Stun overflow: 2 excess stun -> 1 wound.
## Heavy Wound overflow: 2 excess wound -> 1 mortal.
## Applies one incoming hit, in the printed order (Player's Handbook p. 52):
##   1. firepower degradation, which is core and always applies
##   2. subtract armor absorption from the primary damage
##   3. assess the remaining primary damage to its track
##   4. derive secondary damage from what actually got through, not the raw roll
##      -- 1 stun per 2 points of wound; 1 wound and 1 stun per 2 points of mortal
##   5. overflow stun into wound and wound into mortal, 2 points to 1
##
## `weapon_grade` and `target_toughness` are "O" / "G" / "A". Leave them empty to
## skip degradation entirely. Set `strikes_armor` false for damage the armor
## cannot intercept -- suffocation, vacuum, heat, psionic attacks -- which
## disables the Shaking Off Stuns reduction.
func apply_damage(character: Dictionary, attack_damage: int, damage_type: String, armor_absorption: int = 0, weapon_grade: String = "", target_toughness: String = "", strikes_armor: bool = true) -> Dictionary:
	var original_type := damage_type
	damage_type = character_degraded_damage_grade(character, damage_type, weapon_grade, target_toughness)
	if damage_type == "none":
		return {
			"primary_damage": 0,
			"secondary_stun": 0,
			"secondary_wound": 0,
			"damage_type": "none",
			"original_damage_type": original_type,
			"negated": true,
			"damage": character.get("damage", {}),
		}

	var primary_dmg: int = max(0, attack_damage - armor_absorption)
	var secondary_stun := 0
	var secondary_wound := 0

	if damage_type == "wound":
		secondary_stun = int(floor(primary_dmg / 2.0))
	elif damage_type == "mortal":
		secondary_wound = int(floor(primary_dmg / 2.0))
		secondary_stun = int(floor(primary_dmg / 2.0))

	# Shaking Off Stuns: the Armor Operation rank benefit soaks stun from attacks
	# that strike the armor. `strikes_armor` is false for suffocation, vacuum,
	# heat, and psionic attacks, which the benefit does not cover.
	var stun_soak := 0
	if strikes_armor:
		stun_soak = equipment.equipped_armor_stun_reduction(character)
		if damage_type == "stun":
			primary_dmg = max(0, primary_dmg - stun_soak)
		secondary_stun = max(0, secondary_stun - stun_soak)

	var dur := durability(character)
	var damage: Dictionary = character.get("damage", {}).duplicate()
	var current_stun := _as_int(damage.get("stun", 0))
	var current_wound := _as_int(damage.get("wound", 0))
	var current_mortal := _as_int(damage.get("mortal", 0))
	var current_fatigue := _as_int(damage.get("fatigue", 0))

	var max_stun := _as_int(dur.get("stun", 0))
	var max_wound := _as_int(dur.get("wound", 0))
	var max_mortal := _as_int(dur.get("mortal", 0))
	var max_fatigue := _as_int(dur.get("fatigue", 0))

	# Temporary durability boxes (e.g. Fortitude Vitality Shield) absorb damage first.
	var temp_absorbed := {"stun": 0, "wound": 0, "mortal": 0, "fatigue": 0}
	var temp: Dictionary = character.get("temporary_durability", {}).duplicate(true)
	if not temp.is_empty():
		var max_s: int = _as_int(temp.get("max_stun", 0))
		var max_w: int = _as_int(temp.get("max_wound", 0))
		var max_m: int = _as_int(temp.get("max_mortal", 0))
		var max_f: int = _as_int(temp.get("max_fatigue", 0))

		var cur_s: int = _as_int(temp.get("stun", 0))
		var cur_w: int = _as_int(temp.get("wound", 0))
		var cur_m: int = _as_int(temp.get("mortal", 0))
		var cur_f: int = _as_int(temp.get("fatigue", 0))

		var avail_p := 0
		if damage_type == "stun":
			avail_p = maxi(0, max_s - cur_s)
		elif damage_type == "wound":
			avail_p = maxi(0, max_w - cur_w)
		elif damage_type == "mortal":
			avail_p = maxi(0, max_m - cur_m)
		elif damage_type == "fatigue":
			avail_p = maxi(0, max_f - cur_f)

		var p_soak: int = mini(primary_dmg, avail_p)
		if p_soak > 0:
			temp[damage_type] = _as_int(temp.get(damage_type, 0)) + p_soak
			primary_dmg -= p_soak
			temp_absorbed[damage_type] = _as_int(temp_absorbed.get(damage_type, 0)) + p_soak

		if secondary_wound > 0:
			cur_w = _as_int(temp.get("wound", 0))
			var avail_w: int = maxi(0, max_w - cur_w)
			var w_soak: int = mini(secondary_wound, avail_w)
			if w_soak > 0:
				temp["wound"] = cur_w + w_soak
				secondary_wound -= w_soak
				temp_absorbed["wound"] = _as_int(temp_absorbed.get("wound", 0)) + w_soak

		if secondary_stun > 0:
			cur_s = _as_int(temp.get("stun", 0))
			var avail_s: int = maxi(0, max_s - cur_s)
			var s_soak: int = mini(secondary_stun, avail_s)
			if s_soak > 0:
				temp["stun"] = cur_s + s_soak
				secondary_stun -= s_soak
				temp_absorbed["stun"] = _as_int(temp_absorbed.get("stun", 0)) + s_soak

	# 1. Apply primary damage
	if damage_type == "stun":
		current_stun += primary_dmg
	elif damage_type == "wound":
		current_wound += primary_dmg
	elif damage_type == "mortal":
		current_mortal += primary_dmg
	elif damage_type == "fatigue":
		current_fatigue = min(max_fatigue, current_fatigue + primary_dmg)

	# 2. Apply secondary damage
	current_stun += secondary_stun
	current_wound += secondary_wound

	# 3. Handle Heavy Stun overflow (2 stun -> 1 wound)
	if current_stun > max_stun:
		var overflow_stun := current_stun - max_stun
		current_stun = max_stun
		var ov_wound := int(floor(overflow_stun / 2.0))
		if not temp.is_empty():
			var max_w: int = _as_int(temp.get("max_wound", 0))
			var cur_w: int = _as_int(temp.get("wound", 0))
			var avail_w: int = maxi(0, max_w - cur_w)
			var ov_w_soak: int = mini(ov_wound, avail_w)
			if ov_w_soak > 0:
				temp["wound"] = cur_w + ov_w_soak
				ov_wound -= ov_w_soak
				temp_absorbed["wound"] = _as_int(temp_absorbed.get("wound", 0)) + ov_w_soak
		current_wound += ov_wound

	# 4. Handle Heavy Wound overflow (2 wound -> 1 mortal)
	if current_wound > max_wound:
		var overflow_wound := current_wound - max_wound
		current_wound = max_wound
		var ov_mortal := int(floor(overflow_wound / 2.0))
		if not temp.is_empty():
			var max_m: int = _as_int(temp.get("max_mortal", 0))
			var cur_m: int = _as_int(temp.get("mortal", 0))
			var avail_m: int = maxi(0, max_m - cur_m)
			var ov_m_soak: int = mini(ov_mortal, avail_m)
			if ov_m_soak > 0:
				temp["mortal"] = cur_m + ov_m_soak
				ov_mortal -= ov_m_soak
				temp_absorbed["mortal"] = _as_int(temp_absorbed.get("mortal", 0)) + ov_m_soak
		current_mortal += ov_mortal

	current_mortal = min(max_mortal, current_mortal)

	if not temp.is_empty():
		var max_s: int = _as_int(temp.get("max_stun", 0))
		var max_w: int = _as_int(temp.get("max_wound", 0))
		var max_m: int = _as_int(temp.get("max_mortal", 0))
		var max_f: int = _as_int(temp.get("max_fatigue", 0))
		if (_as_int(temp.get("stun", 0)) >= max_s
			and _as_int(temp.get("wound", 0)) >= max_w
			and _as_int(temp.get("mortal", 0)) >= max_m
			and _as_int(temp.get("fatigue", 0)) >= max_f):
			character.erase("temporary_durability")
		else:
			character["temporary_durability"] = temp

	damage["stun"] = current_stun
	damage["wound"] = current_wound
	damage["mortal"] = current_mortal
	damage["fatigue"] = current_fatigue
	character["damage"] = damage

	return {
		"primary_damage": primary_dmg,
		"secondary_stun": secondary_stun,
		"secondary_wound": secondary_wound,
		"damage_type": damage_type,
		"original_damage_type": original_type,
		"negated": false,
		"stun_soaked": stun_soak,
		"temporary_durability_absorbed": temp_absorbed,
		"damage": damage,
	}


## Table G1: Returns the age category boundary thresholds for a species and Progress Level.
## Progress Levels supported: 0 to 9. Source: Gamemaster Guide p. 21.
func age_thresholds_for_species(species_val, pl: int = 5) -> Dictionary:
	var species_key := "human"
	if typeof(species_val) == TYPE_INT:
		var sp := get_species_by_id(species_val)
		species_key = String(sp.get("name", "human")).to_lower().replace("'", "_")
	elif typeof(species_val) == TYPE_STRING:
		species_key = species_val.to_lower().replace("'", "_")

	var species_data: Dictionary = AGE_THRESHOLDS_TABLE.get(species_key, AGE_THRESHOLDS_TABLE.get("human", {}))
	var pl_idx := 0
	if pl <= 3:
		pl_idx = 0
	elif pl == 4:
		pl_idx = 1
	elif pl == 5:
		pl_idx = 2
	elif pl == 6:
		pl_idx = 3
	elif pl == 7:
		pl_idx = 4
	elif pl == 8:
		pl_idx = 5
	else:
		pl_idx = 6

	var ad_list: Array = species_data.get("adolescent", [17, 17, 17, 17, 17, 17, 17])
	var ya_list: Array = species_data.get("young_adult", [25, 25, 25, 35, 50, 72, 99])
	var ma_list: Array = species_data.get("mature", [40, 40, 40, 79, 122, 229, 549])
	var md_list: Array = species_data.get("middle_aged", [62, 62, 62, 130, 172, 304, 849])
	var od_list: Array = species_data.get("old", [85, 85, 85, 153, 201, 349, 999])
	var an_dice: Array = species_data.get("ancient_die", ["+2d12", "+2d12", "+2d12", "+3d12", "+4d12", "+6d12", "+10d12"])

	return {
		"adolescent": _as_int(ad_list[pl_idx]),
		"young_adult": _as_int(ya_list[pl_idx]),
		"mature": _as_int(ma_list[pl_idx]),
		"middle_aged": _as_int(md_list[pl_idx]),
		"old": _as_int(od_list[pl_idx]),
		"ancient_die": String(an_dice[pl_idx]),
	}


## Determines the age category string for a hero's chronological age in years at a given PL.
func age_category_for_years(species_val, age_years: int, pl: int = 5) -> String:
	var thresholds := age_thresholds_for_species(species_val, pl)
	if age_years < _as_int(thresholds.get("adolescent", 17)):
		return "adolescent"
	elif age_years < _as_int(thresholds.get("young_adult", 25)):
		return "young_adult"
	elif age_years < _as_int(thresholds.get("mature", 40)):
		return "mature"
	elif age_years < _as_int(thresholds.get("middle_aged", 62)):
		return "middle_aged"
	elif age_years < _as_int(thresholds.get("old", 85)):
		return "old"
	else:
		return "ancient"


## Table P30: Returns starting funds dice expression for a profession or character.
## A character with Dirt Poor gets 1 die (e.g. 1d6); Filthy Rich gets double (10 dice).
func starting_funds_dice(character_or_prof_id) -> String:
	var prof_id := 0
	var is_dirt_poor := false
	var is_filthy_rich := false
	if typeof(character_or_prof_id) == TYPE_DICTIONARY:
		var c: Dictionary = character_or_prof_id
		prof_id = _as_int(c.get("profession_id", 0))
		is_dirt_poor = is_flaw_selected(c, "dirt_poor")
		is_filthy_rich = is_perk_selected(c, "filthy_rich")
	else:
		prof_id = _as_int(character_or_prof_id)
	var formula := String(STARTING_FUNDS_BY_PROFESSION.get(prof_id, "5d6"))
	if is_dirt_poor:
		return formula.replace("5d", "1d")
	elif is_filthy_rich:
		return formula.replace("5d", "10d")
	return formula


## Table G2: Returns the random ability roll formulas for a profession.
func roll_random_abilities_by_profession(profession_id: int) -> Dictionary:
	var profession := get_profession_by_id(profession_id)
	var prof_key := String(profession.get("advancement_profile", ""))
	if prof_key.is_empty():
		var code := String(profession.get("code", ""))
		match code:
			"C": prof_key = "combat_spec"
			"D": prof_key = "diplomat"
			"F": prof_key = "free_agent"
			"T": prof_key = "tech_op"
			"M": prof_key = "mindwalker"
			_: return {}
	return RANDOM_ABILITY_ROLLS_BY_PROFESSION.get(prof_key, {})


## Table G3: Returns the random ability roll formulas for a species.
func roll_random_abilities_by_species(species_id: int) -> Dictionary:
	var sp := get_species_by_id(species_id)
	var sp_key := String(sp.get("name", "human")).to_lower().replace("'", "_")
	return RANDOM_ABILITY_ROLLS_BY_SPECIES.get(sp_key, RANDOM_ABILITY_ROLLS_BY_SPECIES.get("human", {}))


## Rolls Table G2 (Method I, by profession) into concrete ability scores.
## Returns {} when the profession has no table row.
func roll_abilities_method_1(profession_id: int, rng: RngSource = null) -> Dictionary:
	return _roll_ability_formulas(roll_random_abilities_by_profession(profession_id), rng)


## Rolls Table G3 (Method II, by species) into concrete ability scores.
## Returns {} when the species has no table row.
func roll_abilities_method_2(species_id: int, rng: RngSource = null) -> Dictionary:
	return _roll_ability_formulas(roll_random_abilities_by_species(species_id), rng)


func _roll_ability_formulas(formulas: Dictionary, rng: RngSource = null) -> Dictionary:
	if formulas.is_empty():
		return {}
	var source := rng if rng != null else RngSource.new()
	var scores := {}
	for ability in ABILITIES:
		if not formulas.has(ability):
			continue
		var term := DiceNotation.parse(String(formulas[ability]))
		if not bool(term.get("ok", false)):
			push_error("Unparseable random ability formula for %s: %s" % [ability, formulas[ability]])
			continue
		scores[ability] = source.roll(term, ability).total
	return scores


## Method III: Die Allocation Pool (Gamemaster Guide Chapter 2 p. 14).
## Rolls 7d6. All 6 Ability Scores start at a baseline of 5.
## The player distributes the 7 rolled die values freely among the abilities.
func roll_method_3_dice(rng: RandomNumberGenerator = null) -> Array:
	var dice := []
	for i in range(7):
		if rng != null:
			dice.append(rng.randi_range(1, 6))
		else:
			dice.append(randi_range(1, 6))
	return dice


## Table G13 / Chapter 3: Firepower vs Toughness Damage Degradation (Gamemaster Guide p. 48).
## When weapon firepower is lower than armor/target toughness:
## 1 step difference: Mortal -> Wound, Wound -> Stun, Stun -> None.
## 2 steps difference: Mortal -> Stun, Wound -> None, Stun -> None.
## degrade_damage_grade() gated on the Firepower Scaling optional rule. Returns
## `damage_type` unchanged when the rule is off or either grade is unspecified.
## Degradation, which is core and always applies.
##
## This used to be gated behind an optional rule called "Firepower Scaling",
## citing Gamemaster Guide p. 48. That citation was wrong -- p. 48 is about
## supporting cast action checks -- and so was the gating. Firepower versus
## toughness is a standard rule on p. 52, woven into the equipment tables
## themselves: a weapon's type is written HI/O or En/G precisely so this
## comparison can be made, and armor carries a toughness rating for the same
## reason. A table cannot opt out of it without the weapon stats meaning
## something else.
##
## `character` is still taken, because the parameter is what every caller passes
## and because the upgrade half genuinely is optional -- see
## character_upgraded_damage_degree.
func character_degraded_damage_grade(_character: Dictionary, damage_type: String, weapon_grade: String, target_toughness: String) -> String:
	weapon_grade = FxEffects.weapon_grade(_character, weapon_grade)
	if weapon_grade == "none":
		return "none"
	if weapon_grade.is_empty() or target_toughness.is_empty():
		return damage_type
	return degrade_damage_grade(damage_type, weapon_grade, target_toughness)


## The step a judged situation is worth.
##
## Looks in the general Situation Die Modifiers scale and in the combat tables,
## so a caller can mix "the circumstances are Extreme" with "heavy cover" without
## caring which book the row came from.
##
## Unknown ids are worth nothing rather than guessed at: a GM who taps something
## this build does not know should get an unmodified check, not a silently
## invented penalty.
func situation_step_for(category_id: String) -> int:
	for row in SITUATION_MODIFIERS:
		if String(row.get("id", "")) == category_id:
			return _as_int(row.get("step", 0))
	for row in ATTACK_MODIFIERS:
		if String(row.get("id", "")) == category_id:
			return _as_int(row.get("step", 0))
	return 0


## Net several situations into one step total.
##
## What "figuring the odds" actually is: the modifiers add. The GM can still
## overrule the total, which is why this returns a number rather than applying it.
func net_situation_steps(category_ids: Array) -> int:
	var total := 0
	for id in category_ids:
		total += situation_step_for(String(id))
	return total


## The modifiers that apply to one kind of attack.
##
## Two rows genuinely disagree between the ranged and melee tables -- a prone
## target is harder to shoot and easier to club -- so offering one list for both
## would make lying down a universal defence.
func attack_modifiers_for(scope: String) -> Array:
	var out: Array = []
	for row in ATTACK_MODIFIERS:
		var row_scope := String(row.get("scope", "both"))
		if row_scope == "both" or row_scope == scope:
			out.append(row)
	return out


## The step a shot takes for the band it falls in.
##
## Table P22: range modifiers depend on the weapon, not just the distance. A
## rifle at long range is +1; a pistol at the same band is +3.
##
## `band` is "short", "medium" or "long". Anything else -- including a distance
## past the weapon's long range, which cannot be fired at all -- returns 0, so a
## caller must check the range itself rather than relying on a penalty to stand
## in for "impossible".
func range_step_for(weapon_type: String, band: String) -> int:
	var table = RANGE_MODIFIERS_BY_WEAPON.get(weapon_type, {})
	if typeof(table) != TYPE_DICTIONARY:
		return 0
	return _as_int(table.get(band, 0))


## Which band a distance falls in, given a weapon's own short/medium/long range.
##
## Returns "short", "medium", "long", or "" when the shot is out of range --
## there is no band past long, and no shot can be fired there.
func range_band_for(metres: float, short_range: float, medium_range: float, long_range: float) -> String:
	if metres <= short_range:
		return "short"
	if metres <= medium_range:
		return "medium"
	if metres <= long_range:
		return "long"
	return ""


## A called shot that lands is promoted one degree. Gamemaster Guide p. 50.
##
## The same promotion the firepower rule gives, so both go through one place.
func promote_degree(degree: String) -> String:
	match degree.to_lower():
		"ordinary":
			return "good"
		"good":
			return "amazing"
	return degree


## Raise a hit's quality when firepower outclasses toughness.
##
## The other half of the firepower rule. degrade_damage_grade() handles the case
## where a weapon is too weak and the damage *track* drops; this handles the case
## where it is too strong and the *hit quality* rises, which is a different axis:
## degradation changes mortal to wound, upgrading changes which of the weapon's
## three damage entries gets rolled.
##
##   firepower one grade above toughness   ordinary -> good, good -> amazing
##   two or more grades above              anything -> amazing
##
## Amazing is the ceiling; there is nothing above it to be promoted to.
func upgrade_damage_degree(degree: String, weapon_grade: String, target_toughness: String) -> String:
	var order := ["ordinary", "good", "amazing"]
	var current := order.find(degree.to_lower())
	if current == -1:
		return degree

	var w_idx := FIREPOWER_GRADES.find(weapon_grade.to_upper())
	var t_idx := FIREPOWER_GRADES.find(target_toughness.to_upper())
	if w_idx == -1 or t_idx == -1 or w_idx <= t_idx:
		return degree

	var steps: int = w_idx - t_idx
	return String(order[mini(order.size() - 1, current + (1 if steps == 1 else 2))])


## upgrade_damage_degree, gated on the campaign's optional rules.
##
## Gated where degradation is not, which looks inconsistent and is not. The
## Gamemaster Guide gives degradation as a standard rule and then says, in a
## sidebar on the same page, that "no standard rule exists to consider upgrading
## damage when a weapon's firepower exceeds the toughness of its target" before
## offering one as a guideline. So one is the game and the other is a suggestion,
## and a table gets to decide about the suggestion.
func character_upgraded_damage_degree(character: Dictionary, degree: String, weapon_grade: String, target_toughness: String) -> String:
	weapon_grade = FxEffects.weapon_grade(character, weapon_grade)
	if weapon_grade == "none":
		return degree
	if weapon_grade.is_empty() or target_toughness.is_empty():
		return degree
	if not optional_rule_enabled(character, "damage_upgrading"):
		return degree
	return upgrade_damage_degree(degree, weapon_grade, target_toughness)


## Whether an Amazing hit forces a Stamina-endurance check to stay conscious.
##
## "Any character suffering an Amazing hit must pass a Stamina-endurance check or
## be knocked unconscious for the rest of the round and all of the next."
##
## Two exemptions, and one of them cannot be worked out from the data. Armor in
## this game's catalogue has no powered or body-tank subtype, so whether the
## target is in heavy armor is something the GM knows and this function is told;
## inventing a lookup would be worse than asking. The other exemption -- that the
## damage was already degraded by the firepower rule -- is knowable, and is what
## `was_degraded` reports.
##
## Returns {required, skill_id, score, reason}. The score is the character's own
## Stamina-endurance, so the check runs through the same path as any other.
func amazing_damage_knockout(character: Dictionary, hit_degree: String, was_degraded: bool = false, in_heavy_armor: bool = false) -> Dictionary:
	var endurance := get_skill_by_id(SKILL_ENDURANCE)
	var out := {
		"required": false,
		"skill_id": SKILL_ENDURANCE,
		"score": skill_score(character, endurance) if not endurance.is_empty() else {},
		"reason": "",
	}

	if hit_degree.to_lower() != "amazing":
		out["reason"] = "Only an Amazing hit forces the check."
		return out
	if in_heavy_armor:
		out["reason"] = "Heavy armor: a body tank or powered armor is immune."
		return out
	if was_degraded:
		out["reason"] = "The damage was degraded before it landed, so no check is required."
		return out

	out["required"] = true
	out["reason"] = "An Amazing hit: pass Stamina-endurance or fall unconscious for the rest of this round and all of the next."
	return out


func degrade_damage_grade(damage_type: String, weapon_grade: String, target_toughness: String) -> String:
	var w_idx := FIREPOWER_GRADES.find(weapon_grade.to_upper())
	var t_idx := FIREPOWER_GRADES.find(target_toughness.to_upper())
	if w_idx == -1 or t_idx == -1 or w_idx >= t_idx:
		return damage_type
	var diff := t_idx - w_idx
	var dt := damage_type.to_lower()
	if diff == 1:
		if dt == "mortal" or dt == "m":
			return "wound"
		elif dt == "wound" or dt == "w":
			return "stun"
		else:
			return "none"
	elif diff >= 2:
		if dt == "mortal" or dt == "m":
			return "stun"
		else:
			return "none"
	return damage_type


func skill_detail(skill: Dictionary, character: Dictionary = {}) -> Dictionary:

	var skill_id := _as_int(skill.get("id", -1))
	var broad := get_skill_by_id(_as_int(skill.get("broad_id", skill_id)), character)
	var type_label := "Broad skill" if skill.get("type", "") == "broad" else "Specialty skill"
	var ability := String(skill.get("stat", "STR"))
	var current_rank := skill_rank(character, skill_id) if not character.is_empty() else 0
	var summary_text := _skill_summary(skill, character)
	var roll_notes := _skill_roll_notes(skill)
	var complex_note := String(COMPLEX_SKILL_NOTES.get(skill_id, ""))
	var rank_benefits: Dictionary = RANK_BENEFIT_NOTES.get(skill_id, {})
	var sources: Array = _skill_sources(skill)

	var sections: Array = []
	if NON_FX_STRUCTURED_SECTIONS.has(skill_id):
		sections = NON_FX_STRUCTURED_SECTIONS[skill_id].duplicate(true)
		var rolling_lines: Array = []
		if not ability.is_empty():
			var aname := String(ABILITY_NAMES.get(ability, ability))
			rolling_lines.append("Governing ability: %s (%s)" % [aname, ability])
		for note in roll_notes:
			var text := String(note).strip_edges()
			if not text.is_empty():
				rolling_lines.append(text)
		if not rolling_lines.is_empty():
			sections.append({"kind": "text", "title": "How it is rolled", "body": "\n".join(rolling_lines)})
		if not sources.is_empty():
			sections.append({"kind": "text", "title": "Source", "body": "; ".join(sources)})

	return {
		"id": skill_id,
		"name": skill_label(skill, character),
		"type_label": type_label,
		"ability": ability,
		"ability_name": ABILITY_NAMES.get(ability, ability),
		"broad_name": String(broad.get("name", skill.get("broad_name", ""))),
		"rank": current_rank,
		"max_rank": max_rank_for_skill(character, skill_id) if skill.get("type", "") == "specialty" else 1,
		"base_price": _as_int(skill.get("base_price", 0)),
		"rank_one_cost": skill_cost(character, skill) if not character.is_empty() else _as_int(skill.get("base_price", 0)),
		"next_cost": next_skill_rank_cost(character, skill) if not character.is_empty() else _as_int(skill.get("base_price", 0)),
		"profession_codes": String(skill.get("professions", "")),
		"untrained": bool(skill.get("untrained", true)),
		"assist_only": bool(skill.get("assist_only", false)),
		"multi": bool(skill.get("multi", false)),
		"custom_name": bool(skill.get("custom_name", false)),
		"custom": is_custom_skill(skill),
		"summary": summary_text,
		"roll_notes": roll_notes,
		"complex_check": complex_note,
		"rank_benefits": rank_benefits,
		"sources": sources,
		"sections": sections,
	}


func _skill_sources(skill: Dictionary) -> Array:
	if is_custom_skill(skill):
		return ["Custom skill"]
	var skill_id := _as_int(skill.get("id", -1))
	var broad_id := _as_int(skill.get("broad_id", skill_id))
	var sources := []
	if SKILL_SOURCE_REFERENCES.has(skill_id):
		sources.append_array(SKILL_SOURCE_REFERENCES[skill_id])
	elif SKILL_SOURCE_REFERENCES.has(broad_id):
		sources.append_array(SKILL_SOURCE_REFERENCES[broad_id])
	else:
		if skill.get("source", "") == "psionics":
			sources.append("Player's Handbook Chapter 14: Psionics.")
		elif skill.get("source", "") == "mutations":
			sources.append("Player's Handbook Chapter 13: Mutants.")
		else:
			sources.append("Player's Handbook Chapter 4.")
	return _unique_strings(sources)


func flaw_roll_notes_for_character(character: Dictionary) -> Array:
	var notes := []
	for flaw in selected_flaws(character):
		var id := String(flaw.get("id", ""))
		var bonus := _as_int(flaw.get("bonus", 0))
		match id:
			"bad_luck":
				notes.append("Bad Luck: A Critical Failure occurs whenever the control die shows 19 or 20. Source: Player's Handbook p. 108.")
			"clumsy":
				notes.append("Clumsy: Suffers a +1 step penalty to all Dexterity-based skill checks and Dexterity feat checks. Source: Player's Handbook p. 108; Gamemaster Guide p. 84.")
			"slow":
				notes.append("Slow: Suffers a +1 step penalty to action checks (and +2 steps in pure reaction contests). Source: Player's Handbook p. 110; Gamemaster Guide p. 86.")
			"delicate":
				notes.append("Delicate: Successful Unarmed Attack checks inflict 1 stun on the hero; cannot attack unarmed while stun is below half. Source: Player's Handbook p. 109.")
			"forgetful":
				notes.append("Forgetful: Suffers a +1 step penalty to all Intelligence-based skill checks. Source: Player's Handbook p. 109.")
			"fragile":
				notes.append("Fragile: Suffers a +1 step penalty to Stamina-endurance checks caused by damage. Source: Player's Handbook p. 109.")
			"oblivious":
				notes.append("Oblivious: Suffers a +1 step penalty to Awareness-perception checks (and Investigate-search/track when perceptiveness matters). Source: Player's Handbook p. 109; Gamemaster Guide p. 85.")
			"poor_looks":
				notes.append("Poor Looks: Suffers a +1 step penalty to Personality-based skill checks when appearance could hurt the encounter. Source: Player's Handbook p. 110.")
			"infamy":
				var step := 1 if bonus <= 2 else (2 if bonus <= 4 else 3)
				notes.append("Infamy: Suffers a +%d step penalty to Personality-based skill checks when recognized. Source: Player's Handbook p. 109." % step)
			"obsessed":
				var step := 1 if bonus <= 2 else (2 if bonus <= 4 else 3)
				notes.append("Obsessed: Suffers a +%d step penalty to actions not related to the obsession when distracted. Source: Player's Handbook p. 109." % step)
			"old_injury":
				var dmg_desc := "1 wound" if bonus <= 2 else ("2 wound + 1 stun" if bonus <= 4 else "3 wound + 1 stun")
				notes.append("Old Injury: Physical triggers cause %s damage once per scene (armor does not reduce). Source: Player's Handbook p. 109." % dmg_desc)
			"phobia":
				var effect := "+1 step penalty to all actions" if bonus <= 2 else ("+2 step penalty to all actions" if bonus <= 4 else "freezes or flees")
				notes.append("Phobia: Suffers %s while exposed to the fear. Source: Player's Handbook p. 109-110." % effect)
			"primitive":
				var step := 1 if bonus <= 2 else (2 if bonus <= 4 else 3)
				notes.append("Primitive: Suffers a +%d step penalty when using higher-PL technology. Source: Player's Handbook p. 110." % step)
			"spineless":
				var step := 1 if bonus <= 2 else (2 if bonus <= 4 else 3)
				notes.append("Spineless: Will resistance modifier reduced by %d step(s); +%d step penalty to Resolve-mental resolve on courage issues. Source: Player's Handbook p. 110; Gamemaster Guide p. 86." % [step, step])
			"temper":
				var step := 1 if bonus <= 2 else (2 if bonus <= 4 else 3)
				notes.append("Temper: Suffers a +%d step penalty to actions while enraged. Source: Player's Handbook p. 110." % step)
			"clueless":
				var step := 1 if bonus <= 2 else (2 if bonus <= 4 else 3)
				notes.append("Clueless: Overestimates ability in a secret specialty skill with a +%d step penalty. Source: Player's Handbook p. 108." % step)
			"dirt_poor":
				notes.append("Dirt Poor: Starts with 1 die of funds and takes a +1 step penalty to Personality checks dealing upward socially/financially. Source: Player's Handbook p. 109, 132.")
			"abductee":
				notes.append("Abductee: Must make Resolve-mental resolve check each round near abductor aliens or fight/flee. Source: Dark Matter p. 61.")
			"rebellious":
				notes.append("Rebellious: Suffers a +2 step penalty to Personality-based skill checks with law enforcement/government. Source: Dark Matter p. 62.")
			"wild_talent":
				notes.append("Wild Talent: If dazed or failing Stamina/Resolve, must make Will feat check or psionics unleash uncontrollably for d4 phases. Source: Dark Matter p. 62.")
			"rampant_paranoia":
				notes.append("Rampant Paranoia: Personality feat check when trusting someone; failure adds +1 step penalty to actions for d6 hours. Source: Dark Matter p. 62.")
			"doublespeak":
				notes.append("Doublespeak: +1 step penalty to all Personality skill checks and feats; repeats words. Source: Dataware p. 79.")
			"honesty":
				notes.append("Honesty: Cannot lie; failure on Personality checks compels embarrassing truth; Will feat to lie (Crit Fail knocks out). Source: Dataware p. 79.")
			"incomplete_coding":
				notes.append("Incomplete Coding: Faulty code causes actions to stall or execute erroneous commands on Marginal/Critical Failure. Source: Dataware p. 79-80.")
			"inferior_tech":
				notes.append("Inferior Tech: Has a fatigue rating; Critical Failure on STR/DEX/CON skill checks inflicts 1 fatigue. Source: Dataware p. 80.")
			"memory_lapse":
				notes.append("Memory Lapse: +1 step penalty to all Intelligence-based skill checks. Source: Dataware p. 80.")
			"overheat":
				notes.append("Overheat: Fatigue-inducing conditions require Stamina-endurance check or emergency shutdown knockout. Source: Dataware p. 80.")
			"short_circuit":
				notes.append("Short Circuit: Critical Failures inflict 2 stun damage; drains power at 1.5x rate. Source: Dataware p. 80.")
			"unarmored":
				notes.append("Unarmored: Uncovered chassis suffers full damage and hazard penalties; cannot take Hidden System. Source: Dataware p. 81.")
			"fx_susceptibility":
				notes.append("FX Susceptibility: Suffers a -2 step penalty to resistance modifier against FX powers. Source: Beyond Science p. 7.")
	return notes


func skill_roll_notes_for_character(character: Dictionary) -> Array:
	var notes := []
	var selected := selected_skills(character)

	if not selected.is_empty():
		notes.append("Broad skills roll the ability score with a +d4 base situation die; specialty skills roll ability + rank with +d0. %s" % CORE_SKILL_ROLL_SOURCE)
		notes.append("A trained broad skill can be used for related specialties at the broad skill score unless the specialty is prohibited from untrained use. %s" % CORE_SKILL_ROLL_SOURCE)

	for note in species_roll_notes_for_character(character):
		notes.append(String(note))
	for note in mutations.mutation_roll_notes_for_character(character):
		notes.append(String(note))
	for note in flaw_roll_notes_for_character(character):
		notes.append(String(note))
	if selected.is_empty():
		return _unique_strings(notes)

	for skill in selected:
		var skill_id := _as_int(skill.get("id", -1))
		var complex_note := String(COMPLEX_SKILL_NOTES.get(skill_id, ""))
		if not complex_note.is_empty():
			notes.append("%s: %s %s %s %s" % [
				skill_label(skill),
				complex_note,
				COMPLEX_CHECK_RULES["successes"],
				COMPLEX_CHECK_RULES["failures"],
				COMPLEX_CHECK_SOURCE,
			])

		for note in _skill_summary_roll_notes(skill):
			notes.append("%s: %s" % [skill_label(skill), note])

	return _unique_strings(notes)


func skill_rank_benefit_groups(character: Dictionary) -> Array:
	var groups := []
	for skill in selected_skills(character):
		var skill_id := _as_int(skill.get("id", -1))
		var benefits: Dictionary = RANK_BENEFIT_NOTES.get(skill_id, {})
		if benefits.is_empty():
			continue

		var rank := _as_int(skill.get("rank", skill_rank(character, skill_id)))
		var entries := []
		var thresholds := benefits.keys()
		thresholds.sort()
		for threshold in thresholds:
			var required_rank := _as_int(threshold)
			if rank >= required_rank:
				entries.append({
					"rank": required_rank,
					"text": String(benefits[threshold]),
				})
		if not entries.is_empty():
			groups.append({
				"skill": skill_label(skill),
				"entries": entries,
			})
			
	# FX skills rank benefits (both Talents and Adepts)
	if fx.is_fx_active(character):
		for s in fx.selected_fx_skills(character):
			if s.get("type", "") == "specialty":
				var s_name = String(s.get("name", ""))
				var rank = fx.fx_skill_rank(character, s_name)
				var benefits: Dictionary = s.get("rank_benefits", {})
				if benefits.is_empty():
					continue

				var entries := []
				var thresholds := benefits.keys()
				thresholds.sort_custom(func(a, b): return _as_int(a) < _as_int(b))
				for threshold in thresholds:
					var required_rank := _as_int(threshold)
					if rank >= required_rank:
						entries.append({
							"rank": required_rank,
							"text": String(benefits[threshold]),
						})
				if not entries.is_empty():
					groups.append({
						"skill": s_name,
						"entries": entries,
					})
	return groups


const ACTION_STEP_DICE := {
	-5: "-d20",
	-4: "-d12",
	-3: "-d8",
	-2: "-d6",
	-1: "-d4",
	0: "+d0",
	1: "+d4",
	2: "+d6",
	3: "+d8",
	4: "+d12",
	5: "+d20",
	6: "+2d20",
	7: "+3d20",
}


func action_step_die(step: int) -> String:
	if step < -5:
		return "-d20" # Cap at -5
	if step > 7:
		return "+%dd20" % (step - 4) # Pattern continues: +8 is +4d20 etc.
	return ACTION_STEP_DICE.get(step, "+d0")


func skill_label(skill: Dictionary, character: Dictionary = {}) -> String:
	if is_feat_check_skill(skill):
		return String(skill.get("name", ""))
	# FX specialty skills carry a broad_skill string instead of a broad_id int.
	var broad_name_str := String(skill.get("broad_skill", ""))
	if not broad_name_str.is_empty():
		return "%s - %s" % [broad_name_str, skill.get("name", "")]
	if skill.get("type", "") == "broad":
		return String(skill.get("name", ""))
	var broad := get_skill_by_id(_as_int(skill.get("broad_id", -1)), character)
	var parent_name := String(broad.get("name", skill.get("broad_name", ""))).strip_edges()
	if parent_name.is_empty():
		return String(skill.get("name", ""))
	return "%s - %s" % [parent_name, skill.get("name", "")]


func _index_skills() -> void:
	skills_by_id.clear()
	skills_by_name.clear()
	broad_skills.clear()
	specialty_skills_by_broad_id.clear()

	for skill in skills:
		var id := _as_int(skill.get("id", -1))
		skills_by_id[id] = skill
		var s_name := String(skill.get("name", "")).strip_edges().to_lower()
		if not s_name.is_empty():
			skills_by_name[s_name] = skill
		if skill.get("type", "") == "broad":
			broad_skills.append(skill)
		else:
			var broad_id := _as_int(skill.get("broad_id", -1))
			if not specialty_skills_by_broad_id.has(broad_id):
				specialty_skills_by_broad_id[broad_id] = []
			specialty_skills_by_broad_id[broad_id].append(skill)

	broad_skills.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
	for broad_id in specialty_skills_by_broad_id.keys():
		specialty_skills_by_broad_id[broad_id].sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))


func get_skill_by_name(skill_name: String, character: Dictionary = {}) -> Dictionary:
	var key := skill_name.strip_edges().to_lower()
	if key == "language" or key == "languages" or key == "(specific language)":
		return get_skill_by_id(73)
	if key == "protocols" or key == "security protocols" or key == "security-protocols":
		return get_skill_by_id(104)
	if skills_by_name.has(key):
		return skills_by_name[key]
	if not character.is_empty():
		for custom in custom_skills(character):
			if String(custom.get("name", "")).strip_edges().to_lower() == key:
				return custom
	return {}


func _index_equipment() -> void:
	equipment_by_id.clear()
	for item in equipment_catalog:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var item_id := String(item.get("id", ""))
		if item_id.is_empty():
			continue
		equipment_by_id[item_id] = item


func _index_achievements() -> void:
	achievements_by_id.clear()
	for item in achievement_catalog:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var item_id := String(item.get("id", ""))
		if item_id.is_empty():
			continue
		achievements_by_id[item_id] = item




func _normalize_selected_skills(character: Dictionary) -> void:
	var selected: Dictionary = character.get("selected_skills", {})
	var normalized := {}
	for key in selected.keys():
		var skill_id := _as_int(key, -1)
		var skill := get_skill_by_id(skill_id, character)
		if skill.is_empty():
			continue

		var rank := _selected_skill_entry_rank(selected[key])
		if rank <= 0:
			continue
		normalized[str(skill_id)] = 1 if skill.get("type", "") == "broad" else clampi(rank, 1, max_skill_rank_for_character(character))
	character["selected_skills"] = normalized


func _normalize_selected_character_options(character: Dictionary, selected_key: String, definitions: Array, value_options_key: String) -> void:
	var selected: Dictionary = character.get(selected_key, {})
	var normalized := {}
	for key in selected.keys():
		var option_id := String(key)
		var definition := _get_character_option_by_id(definitions, option_id)
		if definition.is_empty():
			continue

		var raw_val = selected[key]
		var value := _selected_character_option_entry_value(raw_val)
		if not _character_option_value_allowed(definition, value_options_key, value):
			continue
		if typeof(raw_val) == TYPE_DICTIONARY:
			var entry: Dictionary = raw_val
			var norm_entry := {}
			norm_entry["value"] = value
			if entry.get("gm_given", false):
				norm_entry["gm_given"] = true
			normalized[option_id] = norm_entry
		else:
			normalized[option_id] = value
	character[selected_key] = normalized


func _get_character_option_by_id(definitions: Array, option_id: String) -> Dictionary:
	# Keep O(1) optimization if definitions happens to match the core constants
	if is_same(definitions, PERK_DEFINITIONS):
		return get_perk_by_id(option_id)
	elif is_same(definitions, FLAW_DEFINITIONS):
		return get_flaw_by_id(option_id)

	for item in definitions:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var definition: Dictionary = item
		if String(definition.get("id", "")) == option_id:
			return definition
	return {}


func _set_character_option_selected(character: Dictionary, selected_key: String, definitions: Array, value_options_key: String, option_id: String, value: int) -> void:
	var selected: Dictionary = character.get(selected_key, {})
	var definition := _get_character_option_by_id(definitions, option_id)
	if definition.is_empty() or value <= 0 or not _character_option_value_allowed(definition, value_options_key, value):
		selected.erase(option_id)
	else:
		var existing = selected.get(option_id)
		if typeof(existing) == TYPE_DICTIONARY:
			var new_entry = existing.duplicate()
			new_entry["value"] = value
			selected[option_id] = new_entry
		else:
			selected[option_id] = value
	character[selected_key] = selected


func _selected_character_options(character: Dictionary, selected_key: String, definitions: Array, value_key: String) -> Array:
	var selected: Dictionary = character.get(selected_key, {})
	var rows := []
	for item in definitions:
		if typeof(item) != TYPE_DICTIONARY:
			continue
		var definition: Dictionary = item
		var option_id := String(definition.get("id", ""))
		if not selected.has(option_id):
			continue

		var row := definition.duplicate(true)
		var raw_val = selected.get(option_id)
		row[value_key] = _selected_character_option_entry_value(raw_val)
		if typeof(raw_val) == TYPE_DICTIONARY:
			row["gm_given"] = bool(raw_val.get("gm_given", false))
		else:
			row["gm_given"] = false
		rows.append(row)
	return rows


func _character_option_value_allowed(definition: Dictionary, value_options_key: String, value: int) -> bool:
	for option_value in definition.get(value_options_key, []):
		if _as_int(option_value) == value:
			return true
	return false


func _selected_character_option_entry_value(value) -> int:
	if typeof(value) == TYPE_DICTIONARY:
		var entry: Dictionary = value
		return _as_int(entry.get("value", entry.get("cost", entry.get("bonus", 0))))
	return _as_int(value, 0)


func _selected_skill_entry_rank(value) -> int:
	match typeof(value):
		TYPE_DICTIONARY:
			return _as_int(value.get("rank", value.get("level", 0)))
		TYPE_BOOL:
			return 1 if value else 0
	return _as_int(value, 0)


func _skill_summary(skill: Dictionary, character: Dictionary = {}) -> String:
	var custom_desc := String(skill.get("description", "")).strip_edges()
	if not custom_desc.is_empty():
		return custom_desc
	var skill_id := _as_int(skill.get("id", -1))
	if SPECIALTY_SUMMARIES.has(skill_id):
		return String(SPECIALTY_SUMMARIES[skill_id])
	if skill.get("type", "") == "broad":
		return String(BROAD_SKILL_SUMMARIES.get(skill_id, "Use this broad skill for its related specialty skills."))

	var broad := get_skill_by_id(_as_int(skill.get("broad_id", -1)), character)
	var parent_name := String(broad.get("name", skill.get("broad_name", ""))).strip_edges()
	var name := String(skill.get("name", "specialty"))
	if bool(skill.get("custom_name", false)) or name.contains("specific"):
		return "Choose a specific field when buying this specialty. It uses the %s broad skill and advances as a separate specialty." % (parent_name if not parent_name.is_empty() else "parent")
	if parent_name.is_empty():
		return "Custom specialty skill focused on %s." % name
	return "Specialized use of %s focused on %s." % [parent_name, name]


## Which ability a target resists this skill with, if any.
##
## Table P10 keys on the broad skill, so a specialty is resisted the same way as
## the broad it belongs to -- Melee Weapons - blade is opposed by Strength like
## every other melee attack. Psionics is one row for all four disciplines.
## Source: Player's Handbook p. 51; Table P10.
func resisted_by(skill: Dictionary) -> Array:
	if skill.is_empty():
		return []
	if is_psionic_skill(skill):
		return PSIONIC_RESISTED_BY.duplicate()

	var name := String(skill.get("name", ""))
	if String(skill.get("type", "")) != "broad":
		name = skill_name_for_id(_as_int(skill.get("broad_id", -1)))
	return RESISTED_BY.get(name, []).duplicate()


## The same thing said in words, for the reference sheet.
func resisted_by_note(skill: Dictionary) -> String:
	var abilities := resisted_by(skill)
	if abilities.is_empty():
		return ""
	var names := []
	for ability in abilities:
		names.append(ABILITY_NAMES.get(String(ability), String(ability)))
	return "A target resists this with their %s resistance modifier. %s" % [
		" or ".join(names), "Source: Player's Handbook p. 51; Table P10."
	]


func _skill_roll_notes(skill: Dictionary) -> Array:
	var notes := []
	if skill.get("type", "") == "broad":
		notes.append("Score is the linked ability score. Base situation die is +d4.")
	else:
		notes.append("Score is linked ability + current specialty rank. Base situation die is +d0.")

	var resisted := resisted_by_note(skill)
	if not resisted.is_empty():
		notes.append(resisted)
	if not bool(skill.get("untrained", true)):
		notes.append("This skill is prohibited from untrained use; the broad skill alone is not enough.")
	elif bool(skill.get("assist_only", false)):
		notes.append("Untrained, this skill can only assist a trained character's check, never resolve one alone. Everyday tasks it covers belong to Knowledge - computer operation, which is itself trained-only. Source: Player's Handbook p. 63; Table P19, p. 65.")
	elif skill.get("type", "") == "specialty":
		notes.append("If only the parent broad skill is trained, this specialty can be attempted at the broad skill score with +d4.")

	if bool(skill.get("multi", false)) or bool(skill.get("custom_name", false)):
		notes.append("This can be bought for multiple separate specialties or named fields.")

	for note in _skill_summary_roll_notes(skill):
		notes.append(note)

	return notes


const SKILL_SUMMARY_ROLL_NOTES := {
	# Alien technology, which Dark*Matter charges for twice over: once for
	# working on it, and once for merely using it.
	#
	# Building or repairing it is Technical Science, and always +3 steps, plus a
	# further step for every Progress Level the item stands above the hero's own.
	# Using it is its own penalty, and Xenoengineering is what reduces that --
	# by 1, 2 or 3 steps for an Ordinary, Good or Amazing result.
	# Source: Dark Matter Campaign Setting Part 1: Player Rules p. 55.
	115: ["Alien technology: +3 steps, and 1 more for every Progress Level the item is above the hero's own. Source: Dark Matter Campaign Setting Part 1: Player Rules p. 55."],
	116: ["Alien technology: +3 steps, and 1 more for every Progress Level the item is above the hero's own. Source: Dark Matter Campaign Setting Part 1: Player Rules p. 55."],
	117: ["Alien technology: +3 steps, and 1 more for every Progress Level the item is above the hero's own. Source: Dark Matter Campaign Setting Part 1: Player Rules p. 55."],
	175: ["A successful check cuts the penalty for using the device by 1, 2 or 3 steps for an Ordinary, Good or Amazing result. A Critical Failure ruins it outright. Source: Dark Matter Campaign Setting Part 1: Player Rules p. 55."],
		0: ["Armor can impose action check and Dexterity resistance penalties; Armor Operation can reduce those penalties."],
		1: ["Combat armor ranks reduce armor penalties for standard combat armor."],
		2: ["Powered armor ranks reduce armor penalties for powered armor."],
		4: ["Combat climbing distance depends on success; long climbs can use complex checks."],
		5: ["Jump distance is based on the success level; critical failures can cause a hard fall."],
		11: ["Melee parries compare the defender's result to the attacker's result."],
		15: ["Overpowering is an unarmed attack used to grab and restrain; multiple attackers can assist."],
		20: ["Blocks compare the defender's Defensive Martial Arts result to the attacker's result."],
		21: ["Dodge adjusts the relevant resistance modifier based on success and costs an action unless a rank benefit changes that."],
		22: ["Fall checks reduce impact damage from falling."],
		24: ["Zero-g conditions penalize many physical actions unless the hero has enough training."],
		28: ["Higher ranks make it harder for a target to notice the attempt."],
		39: ["Stealth usually opposes Awareness or Investigate, depending on whether the observer is actively searching."],
		40: ["Hide is checked again when the situation changes, such as movement, light, or noise."],
		41: ["Shadow is usually opposed by the target's Awareness-intuition."],
		42: ["Sneak is used to move quietly while avoiding observation."],
		52: ["Fatigue and worsening mortal damage can call for Stamina-endurance checks."],
		54: ["Resist Pain can keep a hero acting under injury or pain."],
		61: ["Computer tasks often become complex checks when security, time, or quality matters."],
		85: ["Serious medical care often uses complex checks and can be affected by equipment and conditions."],
		114: ["Technical tasks can vary from one quick juryrig check to long complex checks."],
		125: ["Awareness is a common defensive skill for surprise, hidden details, and being followed."],
		130: ["Investigate often opposes concealment and can become complex when evidence is extensive."],
		142: ["Culture skills can set or change social reactions across cultures."],
		146: ["Deception is often resisted by a target's judgment or resistance modifiers."],
		155: ["Interaction skills often change attitudes, extract information, or impose social pressure."],
		162: ["Leadership affects other characters; exact benefits depend on the scene and GM judgment."],
		900: ["Allows attempting related specialty skills (except untrained-only ones) at broad score with +1 energy point cost and +d4 situation die."],
		90001: ["Generates biokinetic melee weapon (requires Melee Attack-bludgeon to wield). Initial check determines damage type: Ordinary=stun, Good=wound, Amazing=mortal. Wielder STR bonus modifies damage (d4/d4+2/d6+2)."],
		90002: ["Simulates environmental protection: Ordinary=vacuum mask, Good=jumpsuit, Amazing=soft e-suit. Maintenance costs 1 energy point per hour. Can slow bodily functions to fake death."],
		90003: ["Heals wound damage (Ordinary=1, Good=2, Amazing=3 points) or disease (reduces severity by 1/2/3 grades). Max once per hour. Rank 6 allows healing mortal damage (results change to Ordinary=2 wounds, Good=3 wounds or 1 mortal, Amazing=4 wounds or 2 mortals)."],
		90004: ["Squeeze, stretch, or disguise. Take 1 round (4 phases) to morph. Lasts 1/2/3 rounds (Ordinary/Good/Amazing); extendable at 1 point/round. Morphed elongated fingers can grant a -1 step bonus to Manipulation-pickpocket checks."],
		90005: ["Offset fatigue/stun damage. Restores 1 stun per point, 1 fatigue per 2 points. Ordinary/Good/Amazing success grants 2/4/6 rejuvenation points. Max once per hour."],
		90006: ["Lay hands to absorb patient's wounds or disease. Critical Failure: hero takes 1 wound. Success absorbs 1/2/3 wounds or 1 mortal. Reduces disease by 1/2/all grades (transfers disease to hero)."],
		901: ["Allows sending or reading thoughts. Untrained-only specialty skills cannot be attempted with broad skill alone."],
		90101: ["Send/receive thoughts. Ordinary=simple concepts, Good=moderate discussion (notes back and forth), Amazing=detailed discussion. Targets apply Will resistance; unwilling target can expel user via Will or Resolve check with a +1/+2/+3 penalty."],
		90102: ["Link mind to operate computers/cybernetics within 6 meters (+1 penalty if >2m, +2 if >4m). Normal defenses apply as check penalties."],
		90103: ["Fool target's sight/sound. Range 5m/rank. Maintains at +1 penalty to other actions. Target's Awareness-intuition check has +1/+2/+3 penalty. Additional targets add a cumulative +1 penalty."],
		90104: ["Pure mental energy blast at another mind up to 40 meters. Penetrates armor. Damage depends on success and rank (Rank < 5: d4+1s/d4+2s/d6+2s, Rank 5-8: d4+2s/d6+2s/d8+2s, Rank >= 9: 2d4+2s/2d6+2s/2d8+2s)."],
		90105: ["Defense against contact, empathy, illusion, mind reading, mind blast, suggest, and tire. Imposes +1/+2/+3 penalty to attacker. Collapses after failing to stop a power or after d4+4 hours."],
		90106: ["Mesmerize target to plant suggestion lasting 1/2/3 hours. GM sets situation modifier based on extremity (+3 or worse penalty for opposed to nature, -1/-2 bonus for inclined acts). Target gets Will check after suggest wears off to realize they were suggested, with reverse modifier."],
		90107: ["Inflicts 1/2/3 fatigue points on target within 30 meters."],
		902: ["Allows manipulating physical environment. Untrained-only specialty skills cannot be attempted with broad skill alone."],
		90201: ["Direct electrical shock up to 16 meters. Building charge takes a check; discharging in same/next round takes another check. Prevent other psionics while charged. Damage depends on check and rank (Rank < 5: d4+2s/d6+2s/d4w, Rank 5-8: d6+2s/d4w/d4+2w, Rank >= 9: d4+2w/d6+2w/d8+2w)."],
		90202: ["Defensive barrier: Ordinary=HI +1/LI +2, Good=HI +2/LI +3, Amazing=HI +3/LI +4. Action checks while maintaining the shield receive a +1 penalty."],
		90203: ["Fly/hover. Ascend/descend speed: Ordinary=2m, Good=4m, Amazing=6m. Speed doubled in light gravity, halved in heavy. Mid-air collapse causes impact damage. Active actions while levitating receive a +1 penalty."],
		90204: ["Illuminate object for 2 rounds. Daylight radius: Ordinary=2m, Good=4m, Amazing=6m."],
		90205: ["Move objects using mind. Lift weight is Will x 10 kg, push is Will x 20 kg. Lift/push speed: Ordinary=1/2m, Good=2/4m, Amazing=3/6m (doubled in light gravity, halved in heavy). Dropped objects suffer impact damage."],
		90206: ["Ignite target up to 30 meters. Targets air for flash fire storm (grenade-like 6m area fire, damage reduced by 2/3/4 points at 2/4/6 meters). Targets object/character for intense burn (may continue burning). Damage depends on check and rank (Rank < 5: d4+2w/d6+2w/d8+2w, Rank 5-8: d6+2w/d8+2w/d4m, Rank >= 9: d8+2w/d4m/d4+2m)."],
		903: ["Experience environment beyond normal senses. Untrained-only specialty skills cannot be attempted with broad skill alone."],
		90301: ["Bonus to action checks: Ordinary -1, Good -2, Amazing -3 steps/points."],
		90302: ["Hear sounds at projected location for 1/2/3 rounds. Distance and familiarity modifiers apply."],
		90303: ["See around projected location for 1/2/3 rounds. Double vision if eyes are open. Distance and familiarity modifiers apply."],
		90304: ["Read surface emotions in visual contact. Identifies emotional state and provides a step bonus of -1/-2/-3 to subsequent encounter skills."],
		90305: ["Read surface thoughts in visual contact. Cannot be extended. Ordinary=random thoughts (names/identity) for 1 phase, Good=reasons/location for 2 phases, Amazing=complete surface thoughts and key facts for 3 phases."],
		90306: ["Instinctive navigation, replacing Navigation skill by spending energy. Rank 1 chooses one Navigation specialty; rank 5 chooses a second; rank 9 makes the last specialty available."],
		90307: ["Sense mood or see events in an area up to (rank) hours/days into past. Ordinary=general emotions, Good=brief flashes, Amazing=experience brief encounter."],
		90308: ["Receive unconscious future impressions up to (rank) hours/days. Ordinary=vague images, Good=brief flashes, Amazing=experience brief encounter. Forcing a flash doubles cost, applies a +3 penalty, and blocks use for 2d6 days."],
		90309: ["Touch object to read OWNER'S psychic impressions. Ordinary=simple emotions, Good=simple images, Amazing=experience ownership/use encounter."],
		90310: ["Detect psionic use within 20 meters. Persists for 1 minute (extendable at 1 point/minute). Ordinary=tells who, Good=identifies broad skill, Amazing=identifies exact specialty skill."]
}


func _skill_summary_roll_notes(skill: Dictionary) -> Array:
	var skill_id := _as_int(skill.get("id", -1))
	var sourced_notes := []
	var source_text := _source_text_for_skill(skill)
	for note in SKILL_SUMMARY_ROLL_NOTES.get(skill_id, []):
		var text := String(note)
		if text.contains("Source:"):
			sourced_notes.append(text)
		else:
			sourced_notes.append("%s Source: %s" % [text, source_text])
	return sourced_notes


func _source_text_for_skill(skill: Dictionary) -> String:
	var sources := []
	for source in _skill_sources(skill):
		var clean_source := String(source).strip_edges()
		if clean_source.ends_with("."):
			clean_source = clean_source.left(clean_source.length() - 1)
		sources.append(clean_source)
	return "; ".join(sources)


func _species_notes_for_character(character: Dictionary, note_map: Dictionary) -> Array:
	var species_id := _as_int(character.get("species_id", 0))
	var notes := []
	for note in note_map.get(species_id, []):
		notes.append(String(note))
	return _unique_strings(notes)


func _unique_strings(values: Array) -> Array:
	var seen := {}
	var result := []
	for value in values:
		var text := String(value)
		if text.is_empty() or seen.has(text):
			continue
		seen[text] = true
		result.append(text)
	return result


## Table P6: Last Resort Points & Recovery Cost. Source: Player's Handbook p. 33.
func _last_resort_base(personality: int) -> Dictionary:
	if personality <= 7:
		return {"max": 0, "cost": 0}
	if personality <= 10:
		return {"max": 1, "cost": 3}
	if personality <= 12:
		return {"max": 2, "cost": 2}
	if personality <= 14:
		return {"max": 3, "cost": 1}
	return {"max": 4, "cost": 1}



## Deprecated forwarders. The implementations moved to AlternityNum (see
## scripts/core/num.gd) because they are pure and were being reached from the
## sub-modules through a weakref dereference. These remain so the existing call
## sites keep working; new code should call AlternityNum.as_int / as_float.
func _as_int(value: Variant, default_value: int = 0) -> int:
	return AlternityNum.as_int(value, default_value)


func _as_float(value, default_value := 0.0) -> float:
	return AlternityNum.as_float(value, default_value)


func psionic_armor_rows(character: Dictionary) -> Array:
	var rows := []
	if is_skill_selected(character, 90202): # Kinetic Shield
		var item := {
			"id": "psionic_90202",
			"kind": "armor",
			"name": "Kinetic Shield",
			"source": "Psionics",
			"source_code": "psionics",
			"reference": "Player's Handbook Chapter 14: Psionics.",
			"category": "Psionic Power",
			"class": "Energy Shield",
			"availability": "-",
			"mass": 0,
			"cost": 0,
			"combat": {
				"role": "armor",
				"action_penalty": 1,
				"toughness": "O",
				"li": "+2",
				"hi": "+1",
				"en": "",
			},
		}
		rows.append({
			"line_id": "psionic_90202",
			"item_id": "psionic_90202",
			"quantity": 1,
			"equipped": true,
			"slot": "Psionic",
			"item": item,
		})
	return rows


# -----------------------------------------------------------------------------
# Career Packages & Subsystems (Core & Dark*Matter)
# -----------------------------------------------------------------------------

## Available career packages for this character based on setting.
func available_career_packages(character: Dictionary) -> Array:
	return available_entries(character, career_packages)


func get_career_package_by_id(package_id: String) -> Dictionary:
	return career_packages_by_id.get(package_id, {})


## Calculates the true canonical skill point cost of a career package dynamically
## based on the character's species free skills and profession discounts.
func career_package_cost(character: Dictionary, package: Dictionary, choice_index: int = 0) -> int:
	var total_cost := 0
	var broads_accounted: Dictionary = {}

	for item in package.get("skills", []):
		var s_name := String(item.get("name", ""))
		var s_type := String(item.get("type", "specialty"))
		var rank := _as_int(item.get("rank", 1))
		var skill := get_skill_by_name(s_name)
		if skill.is_empty():
			continue

		if s_type == "broad":
			var b_id := _as_int(skill.get("id", -1))
			if not broads_accounted.has(b_id):
				broads_accounted[b_id] = true
				total_cost += skill_cost(character, skill)
		else:
			var b_id := _as_int(skill.get("broad_id", -1))
			if b_id > 0 and not broads_accounted.has(b_id):
				broads_accounted[b_id] = true
				var parent_skill := get_skill_by_id(b_id)
				if not parent_skill.is_empty():
					total_cost += skill_cost(character, parent_skill)
			for r in range(1, rank + 1):
				total_cost += skill_purchase_cost(character, skill, r)

	var choices: Array = package.get("faith_choices", [])
	if not choices.is_empty():
		var idx: int = clampi(choice_index, 0, choices.size() - 1)
		var choice: Dictionary = choices[idx]
		for item in choice.get("skills", []):
			var f_name := String(item.get("name", ""))
			var f_type := String(item.get("type", ""))
			var rank := _as_int(item.get("rank", 1))
			if f_type == "fx_broad":
				total_cost += fx.fx_skill_cost(character, f_name)
			else:
				for r in range(1, rank + 1):
					total_cost += fx.fx_skill_cost_for_rank(character, f_name, r)

	return total_cost


## Applies a career package to the character dictionary.
func apply_career_package(character: Dictionary, package_id: String, choice_index: int = 0) -> Dictionary:
	var pkg: Dictionary = get_career_package_by_id(package_id)
	if pkg.is_empty():
		return {"ok": false, "reason": "Unknown career package: %s" % package_id}

	ensure_character_shape(character)
	character["career"] = String(pkg.get("name", ""))

	for item in pkg.get("skills", []):
		var s_name := String(item.get("name", ""))
		var s_type := String(item.get("type", "specialty"))
		var rank := _as_int(item.get("rank", 1))
		var skill := get_skill_by_name(s_name)
		if skill.is_empty():
			continue
		var s_id := _as_int(skill.get("id", -1))
		if s_type == "broad":
			set_skill_rank(character, s_id, maxi(1, skill_rank(character, s_id)))
		else:
			var b_id := _as_int(skill.get("broad_id", -1))
			if b_id > 0 and skill_rank(character, b_id) < 1:
				set_skill_rank(character, b_id, 1)
			set_skill_rank(character, s_id, maxi(rank, skill_rank(character, s_id)))

	var choices: Array = pkg.get("faith_choices", [])
	if not choices.is_empty():
		var idx: int = clampi(choice_index, 0, choices.size() - 1)
		var choice: Dictionary = choices[idx]
		for item in choice.get("skills", []):
			var f_name := String(item.get("name", ""))
			var f_type := String(item.get("type", ""))
			var rank := _as_int(item.get("rank", 1))
			fx.add_fx_skill(character, f_name)
			if f_type != "fx_broad":
				character["fx"]["selected_skills"][f_name] = rank

	return {"ok": true, "career": character["career"]}


## Requisition Subsystem (Arms & Equipment Guide p. 5)
## Check is rolled strictly against Administration-bureaucracy.
func requisition_step_modifier(options: Dictionary) -> int:
	var step := 0
	var avail := String(options.get("availability", "Common"))
	step += AlternityRulesConstants.REQUISITION_AVAILABILITY_MODIFIERS.get(avail, 0)
	var urgency := String(options.get("urgency", "standard"))
	step += AlternityRulesConstants.REQUISITION_URGENCY_MODIFIERS.get(urgency, 0)
	var necessity := String(options.get("necessity", "useful"))
	step += AlternityRulesConstants.REQUISITION_NECESSITY_MODIFIERS.get(necessity, 0)
	return step


func requisition_check_score(character: Dictionary, options: Dictionary = {}) -> Dictionary:
	var skill_id := AlternityRulesConstants.REQUISITION_SKILL_ID
	var bureaucracy := get_skill_by_id(skill_id)
	var base_check: Dictionary
	if bureaucracy.is_empty() or skill_rank(character, skill_id) <= 0:
		var admin := get_skill_by_id(119) # Administration broad
		if not admin.is_empty() and skill_rank(character, 119) > 0:
			base_check = skill_score(character, admin if bureaucracy.is_empty() else bureaucracy)
		else:
			base_check = feat_check_score(character, "WIL")
	else:
		base_check = skill_score(character, bureaucracy)

	var breakdown: Array = base_check.get("step_breakdown", []).duplicate(true)
	for spec in [
		["availability", "Common", AlternityRulesConstants.REQUISITION_AVAILABILITY_MODIFIERS],
		["urgency", "standard", AlternityRulesConstants.REQUISITION_URGENCY_MODIFIERS],
		["necessity", "useful", AlternityRulesConstants.REQUISITION_NECESSITY_MODIFIERS],
	]:
		var choice := String(options.get(spec[0], spec[1]))
		breakdown.append({"label": "%s: %s" % [String(spec[0]).capitalize(), choice], "steps": spec[2].get(choice, 0)})
	var step := _as_int(base_check.get("step", 0)) + requisition_step_modifier(options)
	return {
		"ordinary": _as_int(base_check.get("ordinary", 10)),
		"good": _as_int(base_check.get("good", 5)),
		"amazing": _as_int(base_check.get("amazing", 2)),
		"marginal": _as_int(base_check.get("marginal", 11)),
		"step": step,
		"step_breakdown": breakdown,
		"die": action_step_die(step),
		"outcomes": AlternityRulesConstants.REQUISITION_OUTCOMES,
	}


func resolve_requisition_check(character: Dictionary, control_die: int, situation_roll: int, options: Dictionary = {}) -> Dictionary:
	var score_info := requisition_check_score(character, options)
	var target := _as_int(score_info.get("ordinary", 10))
	var die_str := String(score_info.get("die", "+d0"))
	var result := resolve_check(control_die, situation_roll, target, die_str)
	var degree := String(result.get("degree", "Failure"))
	var outcome_key := degree.to_lower().replace(" ", "_")
	var desc := String(AlternityRulesConstants.REQUISITION_OUTCOMES.get(outcome_key, ""))
	result["outcome_description"] = desc
	return result


## Investigate Modifiers (Player's Handbook p. 93)
## Within each group, modifiers are mutually exclusive; across groups they are cumulative.
func investigate_step_modifier(options: Dictionary, related_skill_rank: int = 0) -> int:
	var step := 0
	var time_opt := String(options.get("time", "normal"))
	step += AlternityRulesConstants.INVESTIGATE_TIME_MODIFIERS.get(time_opt, 0)
	var fresh_opt := String(options.get("freshness", "recent"))
	step += AlternityRulesConstants.INVESTIGATE_FRESHNESS_MODIFIERS.get(fresh_opt, 0)
	var clue_opt := String(options.get("clue", "standard"))
	step += AlternityRulesConstants.INVESTIGATE_CLUE_MODIFIERS.get(clue_opt, 0)
	var site_opt := String(options.get("site", "undisturbed"))
	step += AlternityRulesConstants.INVESTIGATE_SITE_MODIFIERS.get(site_opt, 0)

	if related_skill_rank >= 9:
		step -= 3
	elif related_skill_rank >= 5:
		step -= 2
	elif related_skill_rank >= 1:
		step -= 1

	return step


## Contacts & Allegiances (Table D8, Dark Matter p. 245 / GMG p. 104-105)
func contact_step_modifier(options: Dictionary) -> int:
	var step := 0
	var favor := String(options.get("favor", "casual"))
	step += AlternityRulesConstants.CONTACT_RELATION_MODIFIERS.get(favor, 0)
	var abused := _as_int(options.get("abused_penalty", 0))
	step += max(0, abused)
	return step


func resolve_contact_check(control_die: int, situation_roll: int, target_score: int, options: Dictionary = {}) -> Dictionary:
	var step := contact_step_modifier(options)
	var die_str := action_step_die(step)
	var result := resolve_check(control_die, situation_roll, target_score, die_str)
	var degree := String(result.get("degree", "Failure"))
	var outcome_key := degree.to_lower().replace(" ", "_")
	var desc := String(AlternityRulesConstants.CONTACT_OUTCOMES.get(outcome_key, ""))
	result["outcome_description"] = desc
	return result
