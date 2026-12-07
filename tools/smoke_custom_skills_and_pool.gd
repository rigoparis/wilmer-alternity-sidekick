extends "res://tools/test_harness.gd"
##
## Regression suite for:
##   1. Unified Skill Points pool across Skills, Perks/Flaws, and Achievements.
##   2. Custom skills (broad, specialty under built-in/custom broad, standalone).
##   3. Desktop maximized window startup config.
##

const RulesScript := preload("res://scripts/alternity_rules.gd")
const TAB_SKILLS := preload("res://scenes/ui/tabs/tab_skills.tscn")
const TAB_PERKS_FLAWS := preload("res://scenes/ui/tabs/tab_perks_flaws.tscn")
const TAB_ACHIEVEMENTS := preload("res://scenes/ui/tabs/tab_achievements.tscn")
const CUSTOM_SKILL_ROUTE := preload("res://scenes/ui/routes/custom_skill_route.tscn")
const SKILL_DETAIL_ROUTE := preload("res://scenes/ui/routes/skill_detail_route.tscn")
const SKILL_PICK_ROUTE := preload("res://scenes/ui/routes/skill_pick_route.tscn")
const FX_CAST_ROUTE := preload("res://scenes/ui/routes/fx_cast_route.tscn")
const ROLL_DETAIL_ROUTE := preload("res://scenes/ui/routes/roll_detail_route.tscn")
const NPC_SHEET_SCRIPT := preload("res://scripts/ui/routes/npc_sheet_route.gd")


class FakeRouter extends UiRouter:
	var responses: Array = []
	func _init() -> void:
		super._init(null)
	func push(_scene: PackedScene, _props: Dictionary = {}, _presentation: int = Presentation.AUTO) -> Variant:
		if responses.is_empty():
			return null
		return responses.pop_front()

var _rules: AlternityRules


func _init() -> void:
	begin_async("custom skills and unified pool", 600)
	_run.call_deferred()


func _run() -> void:
	_rules = RulesScript.new()
	_rules.load_core_data()

	await _test_unified_pool_ui()
	await _test_custom_skills_rules_and_roundtrip()
	await _test_custom_skills_ui_and_routes()
	await _test_review_regressions()
	_test_desktop_window_config()

	finish()


func _mount(scene: PackedScene, doc: CharacterDoc, wide: bool = true) -> Control:
	var tab: Control = scene.instantiate()
	tab.set_anchors_preset(Control.PRESET_TOP_LEFT)
	tab.size = Vector2(1200 if wide else 390, 720)
	root.add_child(tab)
	var ctx := SheetContext.new(doc, _rules, null, ThemePalette.new(), wide)
	tab.bind(ctx)
	return tab


func _labels_in(node: Node) -> Array:
	var out: Array = []
	for child in node.get_children():
		if child is Label:
			out.append((child as Label).text)
		out.append_array(_labels_in(child))
	return out


func _any_label_contains(labels: Array, needle: String) -> bool:
	for text in labels:
		if String(text).contains(needle):
			return true
	return false


func _test_unified_pool_ui() -> void:
	var doc := CharacterDoc.new(_rules)
	doc.apply(CharacterDoc.ALL, func(c):
		_rules.achievements.set_achievement_points(c, 13) # Level 3 -> +13 SP banked
		_rules.set_skill_rank(c, 3, 1) # Athletics (broad)
		_rules.set_skill_rank(c, 4, 2) # Climb rank 2
		_rules.set_perk_selected(c, "ambidextrous", 4)
		_rules.set_flaw_selected(c, "clumsy", 4)
		_rules.achievements.add_achievement_purchase(c, "action_check_increase")
	)

	var summary := doc.summary()
	var sp_used := AlternityNum.as_int(summary.get("skill_points_used", 0))
	var sp_left := AlternityNum.as_int(summary.get("skill_points_remaining", 0))
	var sp_total := sp_used + sp_left
	var expected_ratio := "%d / %d" % [sp_used, sp_total]

	check_true(sp_used > _rules.perk_points_used(doc.raw()), "total SP used exceeds perks-only spend")

	var perks_tab = _mount(TAB_PERKS_FLAWS, doc, true)
	var skills_tab = _mount(TAB_SKILLS, doc, true)
	var ach_tab = _mount(TAB_ACHIEVEMENTS, doc, true)
	await process_frame
	await process_frame

	var perks_labels := _labels_in(perks_tab)
	var skills_labels := _labels_in(skills_tab)
	var ach_labels := _labels_in(ach_tab)

	check_true(_any_label_contains(perks_labels, "Skill points"), "Perks/Flaws tab shows shared Skill points pool")
	check_true(_any_label_contains(perks_labels, expected_ratio), "Perks/Flaws tab shows full shared SP ratio (%s)" % expected_ratio)
	check_false(_any_label_contains(perks_labels, "Perk points spent"), "Perks/Flaws tab no longer shows separate Perk points spent bar")
	check_true(_any_label_contains(perks_labels, "Spent on perks"), "Perks/Flaws tab shows Spent on perks breakdown")
	check_true(_any_label_contains(skills_labels, expected_ratio), "Skills tab shows same shared SP ratio")
	check_true(_any_label_contains(skills_labels, "Shared pool:"), "Skills tab shows shared pool breakdown when perks/achievements also spend SP")
	check_true(_any_label_contains(ach_labels, expected_ratio), "Achievements tab shows same shared SP ratio")

	var perk_budget: String = perks_tab._budget_text(["heightened_ability|10"], "perk")
	check_true(
		perk_budget.contains("Available %d SP" % sp_left) and perk_budget.contains("=  %d SP remaining" % (sp_left - 10)),
		"Perks catalog budget subtracts from shared remaining SP (got: %s)" % perk_budget
	)

	var flaw_budget: String = perks_tab._budget_text(["slow|4"], "flaw")
	check_true(
		flaw_budget.contains("Available %d SP" % sp_left) and flaw_budget.contains("=  %d SP remaining" % (sp_left + 4)),
		"Flaws catalog budget adds to shared remaining SP (got: %s)" % flaw_budget
	)

	# Remove Flaw budget preview includes both the 2x cost and lost flaw bonus.
	var rm_budget: String = ach_tab._budget_text(["remove_flaw|clumsy|4"])
	check_true(
		rm_budget.contains("=  %d SP remaining" % (sp_left - 12)),
		"Remove Flaw budget accounts for cost + lost flaw SP bonus (got: %s)" % rm_budget
	)

	perks_tab.queue_free()
	skills_tab.queue_free()
	ach_tab.queue_free()
	await process_frame


func _test_custom_skills_rules_and_roundtrip() -> void:
	var c := _rules.default_character()
	_rules.ensure_character_shape(c)
	var base_used := _rules.skill_points_used(c)
	var base_broads := _rules.broad_skills_used(c)

	# Reject empty name.
	var bad := _rules.add_custom_skill(c, {"name": "   ", "type": "broad", "base_price": 5})
	check_false(bool(bad.get("ok", true)), "empty custom skill name is rejected")

	# 1. Add a custom broad skill.
	var broad_res := _rules.add_custom_skill(c, {
		"name": "Astrogation",
		"type": "broad",
		"stat": "INT",
		"base_price": 6,
		"description": "Navigating jump routes across uncharted sectors.",
	})
	check_true(bool(broad_res.get("ok", false)), "custom broad skill created")
	var broad_id := AlternityNum.as_int(broad_res.get("id", -1), -1)
	check_true(broad_id >= AlternityRules.CUSTOM_SKILL_ID_BASE, "custom broad gets high non-colliding id")
	check_eq(_rules.skill_rank(c, broad_id), 1, "custom broad is auto-selected at rank 1")
	check_eq(_rules.skill_points_used(c), base_used + 6, "custom broad charges its custom SP cost")
	check_eq(_rules.broad_skills_used(c), base_broads + 1, "custom broad counts toward broad_skills_used")

	var broad_def := _rules.get_skill_by_id(broad_id, c)
	var broad_score := _rules.skill_score(c, broad_def)
	check_eq(AlternityNum.as_int(broad_score.get("ordinary", 0)), 10, "custom broad score uses governing ability")
	check_eq(String(broad_score.get("die", "")), "+d4", "custom broad uses +d4 situation die")
	var broad_detail := _rules.skill_detail(broad_def, c)
	check_eq(String(broad_detail.get("summary", "")), "Navigating jump routes across uncharted sectors.", "custom broad description appears in skill_detail")
	check_eq(broad_detail.get("sources", []), ["Custom skill"], "custom skill source is Custom skill")

	# 2. Add a custom specialty under the custom broad skill.
	var spec_res := _rules.add_custom_skill(c, {
		"name": "Slipspace Plotting",
		"type": "specialty",
		"broad_id": broad_id,
		"base_price": 4,
		"description": "Calculates high-risk slipspace jumps.",
	})
	check_true(bool(spec_res.get("ok", false)), "custom specialty under custom broad created")
	var spec_id := AlternityNum.as_int(spec_res.get("id", -1), -1)
	var spec_def := _rules.get_skill_by_id(spec_id, c)
	check_eq(String(spec_def.get("stat", "")), "INT", "specialty inherits parent broad stat")
	check_eq(_rules.skill_label(spec_def, c), "Astrogation - Slipspace Plotting", "specialty label includes custom parent broad")
	check_eq(_rules.skill_points_used(c), base_used + 6 + 4, "custom specialty rank 1 charges custom cost")

	_rules.set_skill_rank(c, spec_id, 2)
	check_eq(_rules.skill_points_used(c), base_used + 6 + 4 + 5, "custom specialty rank 2 charges base_price + 1")
	var spec_score := _rules.skill_score(c, spec_def)
	check_eq(AlternityNum.as_int(spec_score.get("ordinary", 0)), 12, "custom specialty score is ability + rank")
	check_eq(String(spec_score.get("die", "")), "+d0", "custom specialty uses +d0 situation die")

	# 3. Add a standalone custom specialty (no parent broad).
	var solo_res := _rules.add_custom_skill(c, {
		"name": "Zero-G Origami",
		"type": "specialty",
		"stat": "DEX",
		"broad_id": -1,
		"base_price": 2,
		"description": "Folding foil in microgravity.",
	})
	check_true(bool(solo_res.get("ok", false)), "standalone custom specialty created")
	var solo_id := AlternityNum.as_int(solo_res.get("id", -1), -1)
	check_false(c.get("selected_skills", {}).has("-1"), "standalone specialty never writes -1 to selected_skills")

	var validations := _rules.validate(c)
	var has_parent_err := false
	for msg in validations:
		if String(msg).contains("Zero-G Origami") and String(msg).contains("requires"):
			has_parent_err = true
	check_false(has_parent_err, "standalone custom specialty does not trigger parent-broad validation error")

	# 4. JSON roundtrip + ensure_character_shape preserves custom skills & ranks.
	var reloaded: Dictionary = JSON.parse_string(JSON.stringify(c))
	_rules.ensure_character_shape(reloaded)
	check_eq(_rules.custom_skills(reloaded).size(), 3, "all 3 custom skills survive JSON roundtrip")
	check_eq(_rules.skill_rank(reloaded, broad_id), 1, "custom broad rank survives roundtrip")
	check_eq(_rules.skill_rank(reloaded, spec_id), 2, "custom specialty rank survives roundtrip")
	check_eq(_rules.skill_rank(reloaded, solo_id), 1, "standalone specialty rank survives roundtrip")

	# 5. Removing custom broad cascades to its custom specialty and refunds SP.
	_rules.remove_custom_skill(reloaded, broad_id)
	check_true(_rules.get_skill_by_id(broad_id, reloaded).is_empty(), "removed custom broad no longer resolves")
	check_true(_rules.get_skill_by_id(spec_id, reloaded).is_empty(), "child custom specialty removed with custom broad")
	check_eq(_rules.skill_points_used(reloaded), base_used + 2, "SP refunded after removing custom broad & specialty")

	_rules.remove_custom_skill(reloaded, solo_id)
	check_false(reloaded.has("custom_skills"), "custom_skills key removed when empty")
	check_eq(_rules.skill_points_used(reloaded), base_used, "all custom skill SP refunded")


func _test_custom_skills_ui_and_routes() -> void:
	var doc := CharacterDoc.new(_rules)
	var broad_res: Dictionary = doc.apply(CharacterDoc.ALL, func(c):
		var b := _rules.add_custom_skill(c, {
			"name": "Xenology",
			"type": "broad",
			"stat": "INT",
			"base_price": 5,
			"description": "Study of alien biology.",
		})
		var bid := AlternityNum.as_int(b.get("id", -1), -1)
		_rules.add_custom_skill(c, {
			"name": "First Contact",
			"type": "specialty",
			"broad_id": bid,
			"base_price": 3,
			"description": "Protocols for alien contact.",
		})
		return b
	)
	var broad_id := AlternityNum.as_int(broad_res.get("id", -1), -1)

	# TabSkills renders + Custom button and lists custom skills in view and catalog modes.
	var tab = _mount(TAB_SKILLS, doc, true)
	await process_frame
	var add_btn := tab.find_child("AddCustomSkillButton", true, false)
	check_true(add_btn != null and add_btn is Button, "Skills tab has + Custom button")
	var labels := _labels_in(tab)
	check_true(_any_label_contains(labels, "5 SP"), "Skills view shows custom skill SP cost")

	tab._set_editing_skills(true)
	await process_frame
	if tab._picker != null:
		tab._picker._select_ability("INT")
		await process_frame
		var picker_labels := _labels_in(tab._picker)
		check_true(_any_label_contains(picker_labels, "Xenology"), "SkillPicker shows custom broad under its ability")
		check_true(_any_label_contains(picker_labels, "First Contact"), "SkillPicker shows custom specialty under custom broad")
	tab.queue_free()

	# SkillPickRoute includes custom skills for rolling.
	var pick = SKILL_PICK_ROUTE.instantiate()
	root.add_child(pick)
	pick.configure({
		"palette": ThemePalette.new(),
		"rules": _rules,
		"character": doc.raw(),
		"title": "Pick skill",
	})
	await process_frame
	var pick_labels := _labels_in(pick)
	check_true(_any_label_contains(pick_labels, "Xenology"), "SkillPickRoute lists custom broad skill")
	pick.queue_free()

	# CustomSkillRoute creates a custom broad payload on submit.
	var route = CUSTOM_SKILL_ROUTE.instantiate()
	root.add_child(route)
	var result_box := {"payload": null}
	route.closed.connect(func(v): result_box["payload"] = v)
	route.configure({
		"palette": ThemePalette.new(),
		"rules": _rules,
		"character": doc.raw(),
	})
	await process_frame
	route._set_skill_type("broad")
	check_eq(route._cost_stepper.value(), 5, "switching to broad defaults cost to 5 SP")
	route._name_field.text = "Temporal Mechanics"
	route._cost_stepper.set_value_silent(7)
	route._description_field.text = "Understanding timelines."
	route._submit()
	await process_frame
	check_true(typeof(result_box["payload"]) == TYPE_DICTIONARY, "CustomSkillRoute closes with dictionary")
	if typeof(result_box["payload"]) == TYPE_DICTIONARY:
		var payload: Dictionary = result_box["payload"]
		check_eq(String(payload.get("name", "")), "Temporal Mechanics", "route preserves name")
		check_eq(String(payload.get("type", "")), "broad", "route preserves broad type")
		check_eq(AlternityNum.as_int(payload.get("base_price", 0)), 7, "route preserves cost")
		check_eq(String(payload.get("description", "")), "Understanding timelines.", "route preserves description")
	route.queue_free()

	# SkillDetailRoute shows Delete Skill button when can_delete is true.
	var detail_route = SKILL_DETAIL_ROUTE.instantiate()
	root.add_child(detail_route)
	var custom_broad := _rules.get_skill_by_id(broad_id, doc.raw())
	detail_route.configure({
		"palette": ThemePalette.new(),
		"data": _rules.skill_detail(custom_broad, doc.raw()),
		"skill": custom_broad,
		"title": "Xenology",
		"can_roll": true,
		"can_delete": true,
	})
	await process_frame
	var del_btn := detail_route.find_child("DeleteCustomSkillButton", true, false)
	check_true(del_btn != null and del_btn is Button, "SkillDetailRoute shows Delete Skill button for custom skills")
	detail_route.queue_free()
	await process_frame


func _test_review_regressions() -> void:
	# 1. Custom skill sharing an FX power's name ("Healing") is not misclassified as FX.
	var doc := CharacterDoc.new(_rules)
	var custom_res: Dictionary = doc.apply(CharacterDoc.ALL, func(c):
		return _rules.add_custom_skill(c, {
			"name": "Healing",
			"type": "specialty",
			"stat": "INT",
			"broad_id": -1,
			"base_price": 3,
			"description": "Custom non-FX medical healing.",
		})
	)
	var custom_id := AlternityNum.as_int(custom_res.get("id", -1), -1)
	var custom_healing := _rules.get_skill_by_id(custom_id, doc.raw())
	check_false(_rules.is_fx_skill(custom_healing), "custom skill named Healing is not classified as FX")
	var custom_score := _rules.skill_score(doc.raw(), custom_healing)
	check_true(bool(custom_score.get("usable", false)), "custom Healing skill is usable without Chi broad")
	check_eq(AlternityNum.as_int(custom_score.get("ordinary", 0)), 11, "custom Healing scores INT (10) + rank (1)")
	check_eq(String(custom_score.get("die", "")), "+d0", "custom Healing uses specialty +d0 die")
	var runner := CheckRunner.new(_rules, null, ThemePalette.new())
	check_false(runner._needs_fx_cast_route(doc, custom_healing), "custom Healing does not trigger FX cast route")

	# 2. NPC casting deduplicates encounter participants by stable ID.
	var session := CampaignSession.new("Dedup Test")
	var npc_a_dict := _rules.default_character()
	npc_a_dict["hero_name"] = "Shaman A"
	var npc_a_id := session.add_npc(npc_a_dict)
	var npc_b_dict := _rules.default_character()
	npc_b_dict["hero_name"] = "Scout B"
	var npc_b_id := session.add_npc(npc_b_dict)
	var fight := ActionRound.new()
	fight.add_combatant(npc_a_id, "Shaman A", 2, ActionRound.KIND_NPC)
	fight.add_combatant(npc_b_id, "Scout B", 2, ActionRound.KIND_NPC)
	session.set_round(fight.to_dict())

	var npc_checks = NPC_SHEET_SCRIPT.NpcChecks.new(_rules, null, ThemePalette.new())
	npc_checks.session = session
	npc_checks.npc_id = npc_a_id
	var npc_a_doc := CharacterDoc.from_dict(_rules, session.npcs[npc_a_id])
	var targets: Array = npc_checks._fx_cast_targets(npc_a_doc)
	var a_count := 0
	var b_count := 0
	for t in targets:
		if String(t.get("id", "")) == npc_a_id:
			a_count += 1
		elif String(t.get("id", "")) == npc_b_id:
			b_count += 1
	check_eq(a_count, 1, "NPC caster appears once even when also in encounter public_seats")
	check_eq(b_count, 1, "other encounter NPC appears once in FX cast targets")

	var fx_cast = FX_CAST_ROUTE.instantiate()
	root.add_child(fx_cast)
	var fort_doc := CharacterDoc.new(_rules)
	fort_doc.apply(CharacterDoc.ALL, func(c):
		_rules.fx.set_fx_talent(c, true)
		_rules.fx.set_energy_pool(c, 8)
		_rules.fx.add_fx_skill(c, "Necromancy")
		_rules.fx.add_fx_skill(c, "Fortitude")
	)
	fx_cast.configure({
		"palette": ThemePalette.new(),
		"rules": _rules,
		"character": fort_doc.raw(),
		"skill": _rules.fx.get_specialty_skill("Fortitude"),
		"targets": [
			{"id": npc_a_id, "name": "Shaman A (self)"},
			{"id": npc_a_id, "name": "Shaman A"},
		],
		"target_id": npc_a_id,
	})
	await process_frame
	check_eq(fx_cast._targets.size(), 1, "FxCastRoute deduplicates targets and respects 1-recipient limit")
	fx_cast.queue_free()

	# 3. Failed Healing cast still charges 1 fatigue; cancelled cast charges 0 and refunds FX;
	#    successful Healing cast charges 1 fatigue once (not twice); failed Battle spirits charges 0 stun.
	var chi_doc := CharacterDoc.new(_rules)
	chi_doc.apply(CharacterDoc.ALL, func(c):
		_rules.fx.set_fx_talent(c, true)
		_rules.fx.set_energy_pool(c, 10)
		_rules.fx.add_fx_skill(c, "Chi")
		_rules.fx.add_fx_skill(c, "Healing")
		c["damage"]["wound"] = 4
	)
	var fx_healing := _rules.fx.get_specialty_skill("Healing")
	var fake_router := FakeRouter.new()
	var fx_runner := CheckRunner.new(_rules, fake_router, ThemePalette.new())

	# 3a. Forced failed cast -> 1 FX spent, 1 fatigue charged, wounds unchanged.
	var fail_check := SkillCheck.new("hero", SkillCheck.ORIGIN_PLAYER)
	fail_check.accept(_rules.skill_score(chi_doc.raw(), fx_healing))
	fail_check.rule(0)
	var failed_copy := SkillCheck.from_dict(fail_check.to_dict())
	failed_copy.resolve({"control_die": 19, "situation_roll": 0, "total": 19, "target_score": 11, "degree": "Failure", "is_success": false})
	fake_router.responses = [{"check": failed_copy.to_dict()}]
	await fx_runner._throw(fail_check, chi_doc, fx_healing, "", {"targets": [], "track": "wound", "extra": 0})
	check_eq(_rules.fx.energy_used(chi_doc.raw()), 1, "failed Healing cast spends 1 FX")
	check_eq(AlternityNum.as_int(chi_doc.raw()["damage"]["fatigue"]), 1, "failed Healing cast charges 1 fatigue")
	check_eq(AlternityNum.as_int(chi_doc.raw()["damage"]["wound"]), 4, "failed Healing cast does not heal wounds")

	# 3b. Cancelled cast -> FX refunded, no additional fatigue.
	fake_router.responses = [null]
	await fx_runner._throw(fail_check, chi_doc, fx_healing, "", {"targets": [], "track": "wound", "extra": 0})
	check_eq(_rules.fx.energy_used(chi_doc.raw()), 1, "cancelled Healing cast refunds FX")
	check_eq(AlternityNum.as_int(chi_doc.raw()["damage"]["fatigue"]), 1, "cancelled Healing cast charges no fatigue")

	# 3c. Forced successful cast -> 1 more FX, 1 more fatigue (not 2!), wounds healed.
	var ok_check := SkillCheck.new("hero", SkillCheck.ORIGIN_PLAYER)
	ok_check.accept(_rules.skill_score(chi_doc.raw(), fx_healing))
	ok_check.rule(0)
	var ok_copy := SkillCheck.from_dict(ok_check.to_dict())
	ok_copy.resolve({"control_die": 5, "situation_roll": 0, "total": 5, "target_score": 11, "degree": "Good", "is_success": true})
	fake_router.responses = [{"check": ok_copy.to_dict()}]
	await fx_runner._throw(ok_check, chi_doc, fx_healing, "", {"targets": [], "track": "wound", "extra": 0})
	check_eq(_rules.fx.energy_used(chi_doc.raw()), 2, "successful Healing cast spends 1 FX")
	check_eq(AlternityNum.as_int(chi_doc.raw()["damage"]["fatigue"]), 2, "successful Healing cast charges 1 fatigue once")
	check_eq(AlternityNum.as_int(chi_doc.raw()["damage"]["wound"]), 1, "successful Healing Good heals 3 wounds")

	# 3d. Failed Battle spirits cast affects 0 targets -> 0 stun charged.
	var bs_doc := CharacterDoc.new(_rules)
	bs_doc.apply(CharacterDoc.ALL, func(c):
		c["setting"] = "Dark*Matter"
		_rules.fx.set_fx_talent(c, true)
		_rules.fx.set_energy_pool(c, 8)
		_rules.fx.add_fx_skill(c, "Incantation")
		_rules.fx.add_fx_skill(c, "Battle spirits")
	)
	var fx_bs := _rules.fx.get_specialty_skill("Battle spirits")
	var bs_check := SkillCheck.new("hero", SkillCheck.ORIGIN_PLAYER)
	bs_check.accept(_rules.skill_score(bs_doc.raw(), fx_bs))
	bs_check.rule(0)
	var bs_fail := SkillCheck.from_dict(bs_check.to_dict())
	bs_fail.resolve({"control_die": 19, "situation_roll": 0, "total": 19, "target_score": 11, "degree": "Failure", "is_success": false})
	fake_router.responses = [{"check": bs_fail.to_dict()}]
	await fx_runner._throw(bs_check, bs_doc, fx_bs, "", {"targets": [{"id": "p1", "name": "Ally"}], "track": "wound", "extra": 0})
	check_eq(_rules.fx.energy_used(bs_doc.raw()), 1, "failed Battle spirits spends 1 FX")
	check_eq(AlternityNum.as_int(bs_doc.raw()["damage"]["stun"]), 0, "failed Battle spirits charges 0 stun")

	# 4. RollDetailRoute renders weapon_failure_roll on critical failure attack events.
	var roll_route = ROLL_DETAIL_ROUTE.instantiate()
	root.add_child(roll_route)
	roll_route.configure({
		"palette": ThemePalette.new(),
		"event": {
			"kind": CampaignSession.EVENT_ATTACK,
			"payload": {
				"attacker_name": "Vex",
				"weapon_name": "9mm Pistol",
				"details": {
					"to_hit": {
						"control": {"notation": "d20", "dice": [20], "total": 20},
						"situation": {"notation": "+d0", "dice": [], "total": 0},
						"graded": {"total": 20, "degree": "Critical Failure"},
					},
					"weapon_failure_roll": {
						"results": [{"notation": "d8", "dice": [6], "total": 6}],
						"total": 6,
					},
					"weapon_failure": {
						"result": "jammed",
						"detail": "Weapon jams and must be cleared.",
					},
				},
			},
		},
	})
	await process_frame
	var roll_labels := _labels_in(roll_route)
	check_true(_any_label_contains(roll_labels, "Weapon failure"), "RollDetailRoute shows Weapon failure section")
	check_true(_any_label_contains(roll_labels, "d8: [6]"), "RollDetailRoute shows weapon failure d8 roll")
	check_true(_any_label_contains(roll_labels, "Jammed"), "RollDetailRoute shows weapon failure detail")
	roll_route.queue_free()
	await process_frame


func _test_desktop_window_config() -> void:
	var cfg := ConfigFile.new()
	var err := cfg.load("res://project.godot")
	check_eq(err, OK, "project.godot loads cleanly")
	check_eq(cfg.get_value("display", "window/size/mode.pc", -1), 2, "desktop opens maximized (framed fullscreen)")
	check_eq(cfg.get_value("display", "window/handheld/orientation", -1), 1, "mobile orientation stays integer 1 (Portrait)")
