class_name AlternityRulesTrack
extends RefCounted
##
## Investigate–track rules engine (PHB pp. 63–67, 93–94; GMG p. 79).
##
## Pure functions, no UI dependency. Covers:
##   * Terrain Repertoire (1 terrain at Rank 1, +1 per additional rank;
##     -1 step in repertoire, +1 step outside repertoire)
##   * Base die adjustments (Trained +d0; Investigate broad-only +d4 plus +1
##     Investigate sidebar penalty; Untrained +d4 against floor(WIL / 2))
##   * Follow a Trail (Fast/Moderate/Careful pace, half movement rate,
##     duration before next check: Ordinary 2, Good 3, Amazing 4 time units,
##     3 cumulative Failures = Critical Failure)
##   * Obscure a Trail / Counter-Tracking (Crit Fail -3, Fail -1, Ord +1,
##     Good +2, Amazing +3 step modifier to pursuer)
##   * Investigate Situation Modifiers (surface, site age, target size, clues,
##     related skill synergy)
##

const SKILL_INVESTIGATE := 130
const SKILL_TRACK := 133

const MODE_FOLLOW := "follow"
const MODE_OBSCURE := "obscure"

const MAX_FAILURES := 3

const STANDARD_TERRAINS := [
	"Forest",
	"Desert",
	"Mountain",
	"Arctic",
	"Jungle",
	"Swamp",
	"Ocean",
	"Urban / City",
	"Urban / Space Station",
	"Urban / Spaceship",
]

const TIME_UNITS := ["phases", "minutes", "hours", "days"]

const PACE_OPTIONS := {
	"fast": {
		"label": "Fast (1 time unit)",
		"step": 3,
		"scope": "Follow a physical trail over a short distance while it remains readable.",
	},
	"moderate": {
		"label": "Moderate (2–3 time units)",
		"step": 1,
		"scope": "Check likely avenues of escape, hiding places, or destinations for a known suspect.",
	},
	"careful": {
		"label": "Careful (4+ time units)",
		"step": -2,
		"scope": "Systematic hunt beyond footprints — credit reports, financial logs, transport logs, witnesses.",
	},
}

const SURFACE_OPTIONS := {
	"average": {"label": "Average / Neutral (+0)", "step": 0},
	"soft": {"label": "Soft ground (-1)", "step": -1},
	"hard": {"label": "Hard ground (+1)", "step": 1},
	"urban": {"label": "Urban setting (+3)", "step": 3},
}

const SITE_AGE_OPTIONS := {
	"fresh": {"label": "Fresh (-2)", "step": -2},
	"recent": {"label": "Recent (+0)", "step": 0},
	"cold": {"label": "Cold (+2)", "step": 2},
	"old": {"label": "Old (+4)", "step": 4},
}

const TARGET_SIZE_OPTIONS := {
	"single": {"label": "Single target (+0)", "step": 0},
	"group": {"label": "Group of characters/creatures (-2)", "step": -2},
}

const CLUE_MODIFIERS := [
	{"id": "hidden", "label": "Hidden / concealed clue", "step": 3},
	{"id": "small", "label": "Small clue", "step": 3},
	{"id": "large", "label": "Large clue", "step": -1},
	{"id": "known", "label": "Knows what they're looking for", "step": -1},
]

const OBSCURE_PURSUER_STEPS := {
	"critical failure": -3,
	"failure": -1,
	"ordinary": 1,
	"good": 2,
	"amazing": 3,
}

## Classic related skill names promoted to the top of the synergy picker.
const PREFERRED_SYNERGY_KEYWORDS := [
	"street smart",
	"deduce",
	"awareness",
	"perception",
	"survival",
	"security",
	"computer",
	"search",
	"interrogate",
	"shadow",
]

var _parent_ref: WeakRef


func _init(parent) -> void:
	_parent_ref = weakref(parent)


func _get_parent():
	return _parent_ref.get_ref() if _parent_ref != null else null


# --- Terrain Repertoire (PHB p. 94) ----------------------------------------

## Number of Terrain Types unlocked by the character's Track rank (1 per rank).
func terrain_slots(character: Dictionary) -> int:
	var parent = _get_parent()
	if parent == null:
		return 0
	return maxi(0, parent.skill_rank(character, SKILL_TRACK))


## Clean list of terrain names in the character's Track repertoire.
func terrains_of(character: Dictionary) -> Array:
	var raw = character.get("track_terrains", [])
	if typeof(raw) != TYPE_ARRAY:
		return []
	var out: Array = []
	var seen: Dictionary = {}
	for entry in raw:
		var cleaned := String(entry).strip_edges()
		if cleaned.is_empty():
			continue
		var key := cleaned.to_lower()
		if seen.has(key):
			continue
		seen[key] = true
		out.append(cleaned)
	return out


## Store a clean, deduplicated terrain repertoire capped at the hero's Track rank.
func set_terrains(character: Dictionary, terrains: Array) -> void:
	var slots := terrain_slots(character)
	var clean: Array = []
	var seen: Dictionary = {}
	for entry in terrains:
		if slots > 0 and clean.size() >= slots:
			break
		var text := String(entry).strip_edges()
		if text.is_empty():
			continue
		var key := text.to_lower()
		if seen.has(key):
			continue
		seen[key] = true
		clean.append(text)
	character["track_terrains"] = clean


func has_terrain(character: Dictionary, terrain_name: String) -> bool:
	var needle := terrain_name.strip_edges().to_lower()
	if needle.is_empty():
		return false
	for owned in terrains_of(character):
		if String(owned).to_lower() == needle:
			return true
	return false


func has_terrain_in_list(terrains: Array, terrain_name: String) -> bool:
	var needle := terrain_name.strip_edges().to_lower()
	if needle.is_empty():
		return false
	for owned in terrains:
		if String(owned).strip_edges().to_lower() == needle:
			return true
	return false


## Terrain modifier: -1 step if in repertoire, +1 step if not (PHB p. 94).
func terrain_step_for_list(terrains: Array, terrain_name: String) -> Dictionary:
	var cleaned := terrain_name.strip_edges()
	if cleaned.is_empty():
		return {"step": 0, "in_repertoire": false, "terrain": "", "label": ""}
	var known := has_terrain_in_list(terrains, cleaned)
	return {
		"step": -1 if known else 1,
		"in_repertoire": known,
		"terrain": cleaned,
		"label": ("Familiar terrain: %s" % cleaned) if known else ("Unfamiliar terrain: %s" % cleaned),
	}


func terrain_step(character: Dictionary, terrain_name: String) -> Dictionary:
	return terrain_step_for_list(terrains_of(character), terrain_name)


# --- Base Training & Synergy (PHB pp. 63, 67, 93) --------------------------

## Additional step adjustment on top of AlternityRules.skill_score() to honour
## Track's exact PHB pp. 63, 67, 93 base situation die:
##   * Trained in Investigate–track: +0 (skill_score is already +d0 vs WIL + Rank)
##   * Trained only in Investigate: +1 Investigate sidebar penalty on top of
##     skill_score's broad +1 (+d4) -> total +2 (+d6) vs WIL
##   * Untrained: +1 (+d4 base die, PHB p. 63 Table P18) vs floor(WIL / 2)
func training_adjustment(character: Dictionary) -> Dictionary:
	var parent = _get_parent()
	if parent == null:
		return {"training": "trained", "step_delta": 0, "source": "", "detail": ""}
	var track_rank: int = parent.skill_rank(character, SKILL_TRACK)
	if track_rank > 0:
		return {
			"training": "trained",
			"step_delta": 0,
			"source": "",
			"detail": "Trained in Investigate–track (Rank %d): +d0 base die." % track_rank,
		}
	if parent.is_skill_selected(character, SKILL_INVESTIGATE):
		return {
			"training": "broad_only",
			"step_delta": 1,
			"source": "Investigate Broad-Only (PHB p. 93)",
			"detail": "Trained only in Investigate broad skill: +d4 base die plus +1 Investigate sidebar penalty.",
		}
	return {
		"training": "untrained",
		"step_delta": 1,
		"source": "Untrained Track Base Die (PHB p. 63)",
		"detail": "Untrained: +d4 base die (+1 step) against floor(WIL / 2).",
	}


## Related skill synergy step bonus (PHB p. 93):
## Rank 1-4 -> -1, Rank 5-8 -> -2, Rank 9-12+ -> -3.
func synergy_step_for_rank(rank: int) -> int:
	if rank <= 0:
		return 0
	if rank <= 4:
		return -1
	if rank <= 8:
		return -2
	return -3


## Trained specialty skills the hero can declare for related-skill synergy.
func related_skills_for_character(character: Dictionary) -> Array:
	var parent = _get_parent()
	if parent == null:
		return []
	var preferred: Array = []
	var others: Array = []
	for skill in parent.selected_skills(character):
		if String(skill.get("type", "")) != "specialty":
			continue
		var sid: int = AlternityNum.as_int(skill.get("id", -1), -1)
		if sid == SKILL_TRACK:
			continue
		var rank: int = parent.skill_rank(character, sid)
		if rank <= 0:
			continue
		var label: String = parent.skill_label(skill)
		var entry := {
			"id": sid,
			"label": label,
			"rank": rank,
			"step": synergy_step_for_rank(rank),
		}
		var lower := label.to_lower()
		var is_pref := false
		for kw in PREFERRED_SYNERGY_KEYWORDS:
			if lower.contains(kw):
				is_pref = true
				break
		if is_pref:
			preferred.append(entry)
		else:
			others.append(entry)
	var out: Array = []
	out.append_array(preferred)
	out.append_array(others)
	return out


func pace_step(pace_id: String) -> int:
	var key := pace_id.strip_edges().to_lower()
	if not PACE_OPTIONS.has(key):
		return 0
	return AlternityNum.as_int(PACE_OPTIONS[key].get("step", 0))


# --- GM Scene Modifiers (PHB pp. 93-94) ------------------------------------

## Compute GM-side Track step modifier from scene parameters:
##   terrain, hero_terrains, surface, site_age, target_size, clues (Array), counter_step (-3..+3)
func gm_scene_modifiers(opts: Dictionary) -> Dictionary:
	var total := 0
	var breakdown: Array = []
	var summary_parts: PackedStringArray = []

	var terrain := String(opts.get("terrain", "")).strip_edges()
	var hero_terrains = opts.get("hero_terrains", [])
	var hero_list: Array = hero_terrains if typeof(hero_terrains) == TYPE_ARRAY else []
	if not terrain.is_empty():
		var t_res := terrain_step_for_list(hero_list, terrain)
		var t_step := AlternityNum.as_int(t_res.get("step", 0))
		total += t_step
		breakdown.append({"source": String(t_res.get("label", terrain)), "step": t_step})
		summary_parts.append("%s (%+d)" % [String(t_res.get("label", terrain)), t_step])

	var surface := String(opts.get("surface", "average")).strip_edges().to_lower()
	if SURFACE_OPTIONS.has(surface):
		var s_step := AlternityNum.as_int(SURFACE_OPTIONS[surface].get("step", 0))
		if s_step != 0:
			total += s_step
			var s_lbl := String(SURFACE_OPTIONS[surface].get("label", surface))
			breakdown.append({"source": s_lbl, "step": s_step})
			summary_parts.append(s_lbl)

	var site_age := String(opts.get("site_age", "recent")).strip_edges().to_lower()
	if SITE_AGE_OPTIONS.has(site_age):
		var a_step := AlternityNum.as_int(SITE_AGE_OPTIONS[site_age].get("step", 0))
		if a_step != 0:
			total += a_step
			var a_lbl := String(SITE_AGE_OPTIONS[site_age].get("label", site_age))
			breakdown.append({"source": "Trail age: " + a_lbl, "step": a_step})
			summary_parts.append("Trail " + site_age + " (%+d)" % a_step)

	var target_size := String(opts.get("target_size", "single")).strip_edges().to_lower()
	if TARGET_SIZE_OPTIONS.has(target_size):
		var tz_step := AlternityNum.as_int(TARGET_SIZE_OPTIONS[target_size].get("step", 0))
		if tz_step != 0:
			total += tz_step
			breakdown.append({"source": "Group target", "step": tz_step})
			summary_parts.append("Group (%+d)" % tz_step)

	var clues = opts.get("clues", [])
	if typeof(clues) == TYPE_ARRAY:
		for clue_def in CLUE_MODIFIERS:
			var cid := String(clue_def["id"])
			if (clues as Array).has(cid):
				var c_step := AlternityNum.as_int(clue_def["step"])
				total += c_step
				breakdown.append({"source": String(clue_def["label"]), "step": c_step})
				summary_parts.append("%s (%+d)" % [String(clue_def["label"]), c_step])

	var counter := clampi(AlternityNum.as_int(opts.get("counter_step", 0)), -3, 3)
	if counter != 0:
		total += counter
		breakdown.append({"source": "Counter-tracking", "step": counter})
		summary_parts.append("Counter-tracking (%+d)" % counter)

	var time_unit := String(opts.get("time_unit", "")).strip_edges().to_lower()
	if not time_unit.is_empty():
		summary_parts.append("Scale: %s" % time_unit)

	return {
		"step": total,
		"breakdown": breakdown,
		"summary": ", ".join(summary_parts),
	}


# --- Outcome Resolution (PHB p. 94) ----------------------------------------

## Resolve a Follow Trail check outcome, including the 3-Failures = Critical Failure rule.
func resolve_follow_outcome(degree: String, prior_failures: int = 0, time_unit: String = "minutes") -> Dictionary:
	var deg := degree.strip_edges().to_lower()
	var unit := time_unit.strip_edges().to_lower()
	if unit.is_empty():
		unit = "time units"
	var prior := maxi(0, prior_failures)
	match deg:
		"critical failure":
			return {
				"degree": "Critical Failure",
				"lost": true,
				"permanent": true,
				"escalated": false,
				"next_check_units": 0,
				"time_unit": unit,
				"failures": maxi(MAX_FAILURES, prior + 1),
				"summary": "Critical Failure: Trail is completely lost and cannot be picked up again.",
			}
		"failure":
			var next_fail := prior + 1
			if next_fail >= MAX_FAILURES:
				return {
					"degree": "Critical Failure",
					"lost": true,
					"permanent": true,
					"escalated": true,
					"next_check_units": 0,
					"time_unit": unit,
					"failures": next_fail,
					"summary": "3rd Failure (%d/%d) — escalates to Critical Failure! Trail is completely lost and cannot be picked up again." % [next_fail, MAX_FAILURES],
				}
			return {
				"degree": "Failure",
				"lost": true,
				"permanent": false,
				"escalated": false,
				"next_check_units": 0,
				"time_unit": unit,
				"failures": next_fail,
				"summary": "Failure (%d/%d): Trail is lost, but can be rediscovered on a later check. (%d more failure%s will lose it permanently.)" % [
					next_fail,
					MAX_FAILURES,
					MAX_FAILURES - next_fail,
					"" if (MAX_FAILURES - next_fail) == 1 else "s",
				],
			}
		"ordinary":
			return {
				"degree": "Ordinary",
				"lost": false,
				"permanent": false,
				"escalated": false,
				"next_check_units": 2,
				"time_unit": unit,
				"failures": prior,
				"summary": "Ordinary: Trail located — follow for 2 %s before the next check." % unit,
			}
		"good":
			return {
				"degree": "Good",
				"lost": false,
				"permanent": false,
				"escalated": false,
				"next_check_units": 3,
				"time_unit": unit,
				"failures": prior,
				"summary": "Good: Trail located — next check not needed for 3 %s." % unit,
			}
		"amazing":
			return {
				"degree": "Amazing",
				"lost": false,
				"permanent": false,
				"escalated": false,
				"next_check_units": 4,
				"time_unit": unit,
				"failures": prior,
				"summary": "Amazing: Trail located — next check not needed for 4 %s." % unit,
			}
	return {
		"degree": degree.capitalize(),
		"lost": true,
		"permanent": false,
		"escalated": false,
		"next_check_units": 0,
		"time_unit": unit,
		"failures": prior,
		"summary": "Trail check resolved.",
	}


## Resolve an Obscure Trail (Counter-Tracking) check outcome (PHB p. 94).
func resolve_obscure_outcome(degree: String) -> Dictionary:
	var deg := degree.strip_edges().to_lower()
	var step := AlternityNum.as_int(OBSCURE_PURSUER_STEPS.get(deg, 0))
	var summary := ""
	if step > 0:
		summary = "%s: Pursuers suffer a +%d step penalty to Track checks against this trail." % [degree.capitalize(), step]
	elif step < 0:
		summary = "%s: Pursuers gain a %d step bonus to Track checks against this trail!" % [degree.capitalize(), step]
	else:
		summary = "No counter-tracking modifier applied."
	return {
		"degree": degree.capitalize(),
		"pursuer_step": step,
		"summary": summary,
	}
