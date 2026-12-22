extends "res://tools/test_harness.gd"
##
## Smoke tests for Investigate–track (PHB pp. 63–67, 93–94; GMG p. 79)
## and the GM Decisions addendum for Athletics–throw (PHB pp. 44, 57; GMG pp. 10, 46–47).
##

const TRACK_TERRAINS_ROUTE := preload("res://scenes/ui/routes/track_terrains_route.tscn")
const TRACK_SETUP_ROUTE := preload("res://scenes/ui/routes/track_setup_route.tscn")
const TRACK_RESULT_ROUTE := preload("res://scenes/ui/routes/track_result_route.tscn")
const CHECK_STEP_ROUTE := preload("res://scenes/ui/routes/check_step_route.tscn")
const THROW_RESULT_ROUTE := preload("res://scenes/ui/routes/throw_result_route.tscn")
const TAB_SKILLS_SCENE := preload("res://scenes/ui/tabs/tab_skills.tscn")


func _init() -> void:
	begin_async("track and gm decisions", 2000)
	_run.call_deferred()


func _new_rules() -> AlternityRules:
	var r := AlternityRules.new()
	r.load_core_data()
	return r


func _run() -> void:
	await _test_track_rules_math()
	await _test_track_ui_and_repertoire()
	await _test_gm_track_decisions_in_check_step()
	await _test_gm_throw_decisions_and_override()
	finish()


func _make_tracker(rules: AlternityRules, track_rank: int = 2, has_investigate: bool = true) -> Dictionary:
	var c := rules.default_character()
	c["hero_name"] = "Maya"
	c["abilities"]["WIL"] = 12
	if has_investigate:
		c["selected_skills"][str(AlternityRulesTrack.SKILL_INVESTIGATE)] = 1
	if track_rank > 0:
		c["selected_skills"][str(AlternityRulesTrack.SKILL_TRACK)] = track_rank
	# Give a related specialty skill at rank 5 (-2 synergy)
	for s in rules.skills:
		if String(s.get("type", "")) == "specialty" and String(s.get("name", "")).to_lower() == "deduce":
			c["selected_skills"][str(int(s.get("broad_id", -1)))] = 1
			c["selected_skills"][str(int(s.get("id", -1)))] = 5
			break
	return c


func _test_track_rules_math() -> void:
	var rules := _new_rules()
	var inv_skill: Dictionary = rules.get_skill_by_id(AlternityRulesTrack.SKILL_INVESTIGATE)
	var trk_skill: Dictionary = rules.get_skill_by_id(AlternityRulesTrack.SKILL_TRACK)
	check_eq(String(inv_skill.get("name", "")), "Investigate", "Investigate skill id 130 exists")
	check_eq(String(trk_skill.get("name", "")), "Track", "Track skill id 133 exists")
	check_true(bool(trk_skill.get("untrained", false)), "Track allows untrained use")

	# Training base die adjustments
	var trained := _make_tracker(rules, 2, true)
	var adj_trained: Dictionary = rules.track.training_adjustment(trained)
	check_eq(String(adj_trained["training"]), "trained", "Track rank 2 classified as trained")
	check_eq(int(adj_trained["step_delta"]), 0, "Trained Track has +0 adjustment (+d0 base)")

	var broad_only := _make_tracker(rules, 0, true)
	var adj_broad: Dictionary = rules.track.training_adjustment(broad_only)
	check_eq(String(adj_broad["training"]), "broad_only", "Investigate-only classified as broad_only")
	check_eq(int(adj_broad["step_delta"]), 1, "Investigate-only adds +1 Investigate sidebar penalty")
	var score_broad: Dictionary = rules.skill_score(broad_only, trk_skill)
	check_eq(int(score_broad["ordinary"]), 12, "Investigate-only uses WIL (12)")
	check_eq(int(score_broad["step"]) + int(adj_broad["step_delta"]), 2, "Investigate-only total base is +2 (+d4 base + +1 sidebar)")

	var untrained := _make_tracker(rules, 0, false)
	var adj_untrained: Dictionary = rules.track.training_adjustment(untrained)
	check_eq(String(adj_untrained["training"]), "untrained", "No Investigate/Track classified as untrained")
	check_eq(int(adj_untrained["step_delta"]), 1, "Untrained Track adds +1 (+d4 base die)")
	var score_untrained: Dictionary = rules.skill_score(untrained, trk_skill)
	check_eq(int(score_untrained["ordinary"]), 6, "Untrained Track uses floor(WIL/2) = 6")

	# Terrain repertoire slots & cap
	check_eq(rules.track.terrain_slots(trained), 2, "Track Rank 2 unlocks 2 terrain slots")
	rules.track.set_terrains(trained, ["Forest", "Urban / City", "Desert"])
	check_eq(rules.track.terrains_of(trained).size(), 2, "set_terrains caps at Track rank (2)")
	check_true(rules.track.has_terrain(trained, "forest"), "has_terrain is case-insensitive")
	check_eq(int(rules.track.terrain_step(trained, "Forest")["step"]), -1, "Familiar terrain grants -1 step")
	check_eq(int(rules.track.terrain_step(trained, "Swamp")["step"]), 1, "Unfamiliar terrain imposes +1 step")

	# Pace & Synergy
	check_eq(rules.track.pace_step("fast"), 3, "Fast pace = +3 steps")
	check_eq(rules.track.pace_step("moderate"), 1, "Moderate pace = +1 step")
	check_eq(rules.track.pace_step("careful"), -2, "Careful pace = -2 steps")
	check_eq(rules.track.synergy_step_for_rank(0), 0, "Synergy rank 0 = 0")
	check_eq(rules.track.synergy_step_for_rank(4), -1, "Synergy rank 1-4 = -1")
	check_eq(rules.track.synergy_step_for_rank(5), -2, "Synergy rank 5-8 = -2")
	check_eq(rules.track.synergy_step_for_rank(9), -3, "Synergy rank 9-12 = -3")

	# Follow outcomes + 3 Failures = Critical Failure escalation
	var f1: Dictionary = rules.track.resolve_follow_outcome("Failure", 0, "hours")
	check_true(bool(f1["lost"]) and not bool(f1["permanent"]), "1st Failure loses trail temporarily")
	check_eq(int(f1["failures"]), 1, "1st Failure records 1/3")
	var f3: Dictionary = rules.track.resolve_follow_outcome("Failure", 2, "hours")
	check_true(bool(f3["permanent"]) and bool(f3["escalated"]), "3rd Failure escalates to Critical Failure (permanent loss)")
	var cf: Dictionary = rules.track.resolve_follow_outcome("Critical Failure", 0, "hours")
	check_true(bool(cf["permanent"]), "Critical Failure permanently loses trail")
	check_eq(int(rules.track.resolve_follow_outcome("Ordinary", 0, "hours")["next_check_units"]), 2, "Ordinary follows for 2 time units")
	check_eq(int(rules.track.resolve_follow_outcome("Good", 0, "hours")["next_check_units"]), 3, "Good follows for 3 time units")
	check_eq(int(rules.track.resolve_follow_outcome("Amazing", 0, "hours")["next_check_units"]), 4, "Amazing follows for 4 time units")

	# Obscure (Counter-Tracking) outcomes
	check_eq(int(rules.track.resolve_obscure_outcome("Critical Failure")["pursuer_step"]), -3, "Obscure Crit Fail = -3 to pursuer")
	check_eq(int(rules.track.resolve_obscure_outcome("Failure")["pursuer_step"]), -1, "Obscure Failure = -1 to pursuer")
	check_eq(int(rules.track.resolve_obscure_outcome("Ordinary")["pursuer_step"]), 1, "Obscure Ordinary = +1 to pursuer")
	check_eq(int(rules.track.resolve_obscure_outcome("Good")["pursuer_step"]), 2, "Obscure Good = +2 to pursuer")
	check_eq(int(rules.track.resolve_obscure_outcome("Amazing")["pursuer_step"]), 3, "Obscure Amazing = +3 to pursuer")

	# GM Scene modifiers stacking
	var gm_mod: Dictionary = rules.track.gm_scene_modifiers({
		"terrain": "Forest",
		"hero_terrains": ["Forest"],
		"surface": "urban",
		"site_age": "cold",
		"target_size": "group",
		"clues": ["hidden", "known"],
		"counter_step": 2,
		"time_unit": "hours",
	})
	# -1 (Forest) + 3 (urban) + 2 (cold) - 2 (group) + 3 (hidden) - 1 (known) + 2 (counter) = +6
	check_eq(int(gm_mod["step"]), 6, "GM Track scene modifiers stack accurately (-1+3+2-2+3-1+2 = +6)")

	# SkillCheck check_context serialization round-trip
	var sc := SkillCheck.request("p1", trk_skill, rules.skill_score(trained, trk_skill), "Track: Follow Trail")
	sc.check_context = {"mode": "follow", "prior_failures": 1, "hero_terrains": ["Forest"]}
	sc.rule(2, "Cold trail", {"time_unit": "hours", "terrain": "Forest"})
	var restored := SkillCheck.from_dict(sc.to_dict())
	check_eq(String(restored.check_context.get("time_unit", "")), "hours", "SkillCheck preserves GM time_unit in check_context")
	check_eq(String(restored.check_context.get("terrain", "")), "Forest", "SkillCheck preserves GM terrain in check_context")


func _test_track_ui_and_repertoire() -> void:
	var rules := _new_rules()
	var palette := ThemePalette.new()
	var hero := _make_tracker(rules, 2, true)
	rules.track.set_terrains(hero, ["Forest"])
	hero["track_attempt_failures"] = 2

	# 1. TrackTerrainsRoute enforces 2-slot cap
	var t_route = TRACK_TERRAINS_ROUTE.instantiate()
	root.add_child(t_route)
	t_route.configure({"palette": palette, "slots": 2, "terrains": ["Forest"]})
	await process_frame
	var desert_cb: CheckBox = t_route.find_child("TerrainToggle_desert", true, false)
	var swamp_cb: CheckBox = t_route.find_child("TerrainToggle_swamp", true, false)
	check_true(desert_cb != null and swamp_cb != null, "TrackTerrainsRoute renders standard terrain toggles")
	desert_cb.button_pressed = true
	await process_frame
	check_true(swamp_cb.disabled, "Selecting 2/2 terrains disables unchecked terrain toggles")
	t_route.queue_free()

	# 2. TabSkills displays Track Terrains card when hero has Track rank >= 1
	var doc := CharacterDoc.new(rules, hero)
	var modal := ModalHost.new()
	root.add_child(modal)
	var router := UiRouter.new(modal)
	var ctx := SheetContext.new(doc, rules, router, palette, false)
	var skills_tab = TAB_SKILLS_SCENE.instantiate()
	root.add_child(skills_tab)
	skills_tab.bind(ctx)
	await process_frame
	var edit_terrains_btn: Button = skills_tab.find_child("EditTrackTerrainsButton", true, false)
	check_true(edit_terrains_btn != null, "TabSkills shows EditTrackTerrainsButton for heroes with Track rank >= 1")
	skills_tab.queue_free()
	modal.queue_free()

	# 3. TrackSetupRoute mode switch, pace, synergy, and failure reset
	var setup = TRACK_SETUP_ROUTE.instantiate()
	root.add_child(setup)
	setup.configure({"palette": palette, "rules": rules, "character": hero})
	await process_frame
	var reset_btn: Button = setup.find_child("ResetTrackFailuresButton", true, false)
	var obscure_btn: Button = setup.find_child("TrackModeObscureButton", true, false)
	var fast_btn: Button = setup.find_child("TrackPace_fast", true, false)
	check_true(reset_btn != null and reset_btn.visible, "Reset failures button visible when prior_failures == 2")
	fast_btn.pressed.emit()
	await process_frame
	check_eq(int(setup._compute_plan_steps()["step_delta"]), 3, "Fast pace yields +3 step_delta for trained tracker")
	obscure_btn.pressed.emit()
	await process_frame
	check_eq(int(setup._compute_plan_steps()["step_delta"]), 0, "Obscure mode clears Follow pace penalty")
	reset_btn.pressed.emit()
	await process_frame
	check_eq(setup._prior_failures, 0, "Reset button resets prior_failures to 0")
	setup.queue_free()

	# 4. TrackResultRoute displays Follow 3rd failure escalation & Obscure modifier
	var res_fail = TRACK_RESULT_ROUTE.instantiate()
	root.add_child(res_fail)
	res_fail.configure({
		"palette": palette,
		"rules": rules,
		"degree": "Failure",
		"track_plan": {"mode": "follow", "prior_failures": 2, "time_unit": "hours", "physical_movement": true},
	})
	await process_frame
	var fail_text := "\n".join(_collect_labels(res_fail))
	check_true(fail_text.contains("TRAIL PERMANENTLY LOST"), "TrackResultRoute flags 3rd Failure as permanently lost")
	res_fail.queue_free()

	var res_obs = TRACK_RESULT_ROUTE.instantiate()
	root.add_child(res_obs)
	res_obs.configure({
		"palette": palette,
		"rules": rules,
		"degree": "Good",
		"track_plan": {"mode": "obscure"},
	})
	await process_frame
	var obs_text := "\n".join(_collect_labels(res_obs))
	check_true(obs_text.contains("PURSUERS SUFFER +2 STEP"), "TrackResultRoute displays Good Obscure +2 step penalty")
	res_obs.queue_free()
	await process_frame


func _test_gm_track_decisions_in_check_step() -> void:
	var rules := _new_rules()
	var palette := ThemePalette.new()
	var step_route = CHECK_STEP_ROUTE.instantiate()
	root.add_child(step_route)
	step_route.configure({
		"palette": palette,
		"rules": rules,
		"title": "How hard is it?",
		"confirm_text": "Send",
		"hero_terrains": ["Forest"],
		"check": {
			"skill_id": AlternityRulesTrack.SKILL_TRACK,
			"skill_label": "Track: Follow Trail (Moderate)",
			"ordinary": 14,
			"good": 7,
			"amazing": 3,
			"player_step": 1,
			"check_context": {"mode": "follow", "prior_failures": 2},
		},
	})
	await process_frame

	var track_sec := step_route.find_child("GmTrackDecisionsSection", true, false)
	check_true(track_sec != null, "CheckStepRoute renders GM Track Decisions section for Track checks")

	# Pick Forest (in hero repertoire -> -1) + Urban surface (+3) + Cold age (+2) + Hidden clue (+3) = +7
	var terr_opt: OptionButton = step_route.find_child("GmTrackTerrain", true, false)
	for i in terr_opt.item_count:
		if String(terr_opt.get_item_metadata(i)) == "Forest":
			terr_opt.select(i)
			terr_opt.item_selected.emit(i)
			break
	var surf_opt: OptionButton = step_route.find_child("GmTrackSurface", true, false)
	for i in surf_opt.item_count:
		if String(surf_opt.get_item_metadata(i)) == "urban":
			surf_opt.select(i)
			surf_opt.item_selected.emit(i)
			break
	var age_opt: OptionButton = step_route.find_child("GmTrackAge", true, false)
	for i in age_opt.item_count:
		if String(age_opt.get_item_metadata(i)) == "cold":
			age_opt.select(i)
			age_opt.item_selected.emit(i)
			break
	var hidden_cb: CheckBox = step_route.find_child("GmTrackClue_hidden", true, false)
	hidden_cb.button_pressed = true
	await process_frame

	check_eq(step_route.chosen_step(), 7, "GM Track Decisions auto-sums -1 (Forest) + 3 (Urban) + 2 (Cold) + 3 (Hidden) = +7")
	var ctx_updates: Dictionary = step_route._collect_context_updates()
	check_eq(String(ctx_updates.get("terrain", "")), "Forest", "GM Track context_updates carries selected terrain")
	step_route.queue_free()
	await process_frame


func _test_gm_throw_decisions_and_override() -> void:
	var rules := _new_rules()
	var palette := ThemePalette.new()
	var step_route = CHECK_STEP_ROUTE.instantiate()
	root.add_child(step_route)
	step_route.configure({
		"palette": palette,
		"rules": rules,
		"title": "How hard is it?",
		"confirm_text": "Send",
		"check": {
			"skill_id": AlternityRulesCombat.SKILL_THROW,
			"skill_label": "Throw: Grenade, frag. (Medium 18m)",
			"ordinary": 14,
			"good": 7,
			"amazing": 3,
			"player_step": 1,
			"check_context": {"object_name": "Grenade, frag.", "category": "designed", "max_heavy_kg": 6},
		},
	})
	await process_frame

	var throw_sec := step_route.find_child("GmThrowDecisionsSection", true, false)
	check_true(throw_sec != null, "CheckStepRoute renders GM Throw Decisions section for Throw checks")
	var cov_opt: OptionButton = step_route.find_child("GmThrowCover", true, false)
	var illum_opt: OptionButton = step_route.find_child("GmThrowIllumination", true, false)
	var restrict_cb: CheckBox = step_route.find_child("GmThrowRestrictMelee", true, false)
	var override_cb: CheckBox = step_route.find_child("GmThrowTerrainOverride", true, false)
	cov_opt.select(2) # Medium cover (+2)
	cov_opt.item_selected.emit(2)
	illum_opt.select(1) # Dim light (+1)
	illum_opt.item_selected.emit(1)
	restrict_cb.button_pressed = true # +2
	override_cb.button_pressed = true
	await process_frame

	check_eq(step_route.chosen_step(), 5, "GM Throw Decisions auto-sums +2 cover + 1 dim + 2 melee restriction = +5")
	var updates: Dictionary = step_route._collect_context_updates()
	check_true(bool(updates.get("terrain_scatter_override", false)), "GM Throw context_updates carries terrain_scatter_override")
	step_route.queue_free()

	# ThrowResultRoute renders the GM Terrain Override card when flagged on a miss
	var res = THROW_RESULT_ROUTE.instantiate()
	root.add_child(res)
	res.configure({
		"palette": palette,
		"rules": rules,
		"degree": "Failure",
		"throw_plan": {
			"object_name": "Grenade, frag.",
			"band": "medium",
			"distance_m": 18,
			"is_area": true,
			"terrain_scatter_override": true,
			"friendly_fire_risk": true,
		},
	})
	await process_frame
	var ov_card := res.find_child("ThrowTerrainOverrideCard", true, false)
	check_true(ov_card != null, "ThrowResultRoute renders GM Terrain Override card on missed throw")
	var res_text := "\n".join(_collect_labels(res))
	check_true(res_text.contains("Friendly Fire Note"), "ThrowResultRoute renders GM Friendly Fire note on missed throw")
	res.queue_free()
	await process_frame


func _collect_labels(node: Node) -> Array:
	var out: Array = []
	if node is Label:
		out.append((node as Label).text)
	for child in node.get_children():
		out.append_array(_collect_labels(child))
	return out
