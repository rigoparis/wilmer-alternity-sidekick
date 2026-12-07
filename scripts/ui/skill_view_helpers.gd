class_name SkillViewHelpers
extends RefCounted
##
## Shared grouping and formatting helpers for skills and FX powers across
## TabSummary, TabSkills, and TabFx so display logic does not drift between tabs.
##

const ABILITY_ORDER := {
	"STR": 0, "DEX": 1, "CON": 2, "INT": 3, "WIL": 4, "PER": 5,
}


## Group selected skills under their parent broad skills, sorted by ability order
## then name, with ungrouped skills returned in `standalone`.
static func group_skills(
	rows: Array,
	rules: AlternityRules,
	raw: Dictionary,
	sort_children: bool = true
) -> Dictionary:
	var broad_map: Dictionary = {}
	var standalone: Array = []

	for skill in rows:
		var is_broad: bool = String(skill.get("type", "")) == "broad"
		var skill_id: int = AlternityNum.as_int(skill.get("id", -1), -1)
		if is_broad:
			if not broad_map.has(skill_id):
				broad_map[skill_id] = {"broad": skill, "specialties": []}
			else:
				broad_map[skill_id]["broad"] = skill
		else:
			var broad_id: int = AlternityNum.as_int(skill.get("broad_id", -1), -1)
			if broad_id >= 0:
				if not broad_map.has(broad_id):
					var broad_def: Dictionary = rules.get_skill_by_id(broad_id, raw)
					if not broad_def.is_empty():
						var broad_copy := broad_def.duplicate(true)
						broad_copy["rank"] = rules.skill_rank(raw, broad_id)
						broad_copy["score"] = rules.skill_score(raw, broad_def)
						broad_copy["type"] = "broad"
						broad_map[broad_id] = {"broad": broad_copy, "specialties": []}
					else:
						standalone.append(skill)
						continue
				broad_map[broad_id]["specialties"].append(skill)
			else:
				standalone.append(skill)

	var sorted_groups: Array = broad_map.values()
	sorted_groups.sort_custom(func(a, b):
		var broad_a: Dictionary = a.get("broad", {})
		var broad_b: Dictionary = b.get("broad", {})
		var stat_a: String = String(broad_a.get("stat", "STR"))
		var stat_b: String = String(broad_b.get("stat", "STR"))
		var order_a: int = ABILITY_ORDER.get(stat_a, 99)
		var order_b: int = ABILITY_ORDER.get(stat_b, 99)
		if order_a != order_b:
			return order_a < order_b
		return String(broad_a.get("name", "")) < String(broad_b.get("name", ""))
	)

	if sort_children:
		for group in sorted_groups:
			group["specialties"].sort_custom(func(a, b):
				return String(a.get("name", "")) < String(b.get("name", ""))
			)
		standalone.sort_custom(func(a, b):
			return String(a.get("name", "")) < String(b.get("name", ""))
		)

	return {"groups": sorted_groups, "standalone": standalone}


## Group selected FX powers under their broad school skills, sorted alphabetically,
## with any standalone powers in a trailing `{broad: {}, specialties: [...]}` group.
static func group_fx_powers(rows: Array, rules: AlternityRules) -> Array:
	var broad_map: Dictionary = {}
	var standalone: Array = []

	for item in rows:
		var is_broad: bool = String(item.get("type", "")) == "broad"
		var item_name: String = String(item.get("name", ""))
		if is_broad:
			if not broad_map.has(item_name):
				broad_map[item_name] = {"broad": item, "specialties": []}
			else:
				broad_map[item_name]["broad"] = item
		else:
			var broad_name: String = String(item.get("broad_skill", ""))
			if not broad_name.is_empty():
				if not broad_map.has(broad_name):
					var broad_def: Dictionary = rules.fx.get_broad_skill(broad_name)
					if not broad_def.is_empty():
						var broad_copy := broad_def.duplicate(true)
						broad_copy["type"] = "broad"
						broad_copy["rank"] = 1
						broad_map[broad_name] = {"broad": broad_copy, "specialties": []}
					else:
						standalone.append(item)
						continue
				broad_map[broad_name]["specialties"].append(item)
			else:
				standalone.append(item)

	var sorted_groups: Array = broad_map.values()
	sorted_groups.sort_custom(func(a, b):
		var broad_a: Dictionary = a.get("broad", {})
		var broad_b: Dictionary = b.get("broad", {})
		return String(broad_a.get("name", "")) < String(broad_b.get("name", ""))
	)

	var result: Array = []
	for group in sorted_groups:
		result.append(group)
	if not standalone.is_empty():
		result.append({"broad": {}, "specialties": standalone})
	return result


## Format the FX cost column cell for a power row (broad, permanent, variable, or fixed).
static func format_fx_cost(
	rules: AlternityRules,
	raw: Dictionary,
	item: Dictionary,
	is_broad: bool
) -> String:
	if is_broad:
		return "-"
	var item_name := String(item.get("name", ""))
	if rules.fx.is_fx_skill_permanent(raw, item_name):
		return "%d (Perm)" % AlternityNum.as_int(item.get("permanent_cost", 0))
	var act: Dictionary = rules.fx.fx_activation_cost(raw, item_name)
	var base_pts := AlternityNum.as_int(act.get("points", 1))
	var max_pts := AlternityNum.as_int(act.get("points_max", base_pts))
	var surcharge := AlternityNum.as_int(act.get("untrained_surcharge", 0))
	if max_pts > base_pts:
		return "%d-%d" % [base_pts + surcharge, max_pts + surcharge]
	return str(AlternityNum.as_int(act.get("total", base_pts)))
