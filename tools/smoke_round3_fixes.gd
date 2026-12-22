extends "res://tools/test_harness.gd"
##
## Smoke tests for Round 3 playtest fixes:
##   1. Athletics - Throw (skill_id = 6): STR range bands, Table P14 object
##      categories & heavy cap, Table P20 accuracy/miss distance, scatter
##      1d12 / 1d4, grenade vs thrown melee STR damage bonus, ThrowSetupRoute
##      & ThrowResultRoute UI validation, and GM CombatAttackRoute thrown ranges.
##   2. GM Encounter phase status wording (shows active table phase + next
##      acting phase instead of negative "Not acting in <phase>").
##   3. GM Encounter screen Checks panel showing Pending (player requests +
##      GM-called checks) and Completed rolls, updating live.
##   4. Your Turn banner: switches to Table & scrolls when away; changes to
##      "Play Turn" and opens TurnGuideRoute when already on Table tab.
##

const ENCOUNTER_ROUTE := preload("res://scenes/ui/routes/encounter_route.tscn")
const THROW_SETUP_ROUTE := preload("res://scenes/ui/routes/throw_setup_route.tscn")
const THROW_RESULT_ROUTE := preload("res://scenes/ui/routes/throw_result_route.tscn")
const COMBAT_ATTACK_ROUTE := preload("res://scenes/ui/routes/combat_attack_route.tscn")
const TURN_GUIDE_ROUTE := preload("res://scenes/ui/routes/turn_guide_route.tscn")
const GM_SCREEN_SCENE := preload("res://scenes/ui/screens/gm_screen.tscn")
const SHEET_SCENE := preload("res://scenes/ui/screens/character_sheet.tscn")

const SCRATCH_DIR := "user://smoke_round3_fixes"


func _init() -> void:
	begin_async("round 3 playtest fixes", 2500)
	_run.call_deferred()


func _new_rules() -> AlternityRules:
	var rules := AlternityRules.new()
	rules.load_core_data()
	return rules


func _run() -> void:
	_reset_dir(SCRATCH_DIR)
	await _test_thrown_rules()
	await _test_thrown_ui_routes()
	await _test_encounter_phase_and_checks_panel()
	await _test_your_turn_banner_and_guide()
	finish()


func _make_throw_hero(rules: AlternityRules, str_score: int = 10) -> Dictionary:
	var c: Dictionary = rules.default_character()
	c["hero_name"] = "Rico"
	c["abilities"]["STR"] = str_score
	c["abilities"]["DEX"] = 12
	c["abilities"]["CON"] = 12
	c["abilities"]["WIL"] = 10
	# Train Athletics (3) and Athletics - Throw (6) rank 2
	c["selected_skills"]["3"] = 1
	c["selected_skills"]["6"] = 2
	# Give a Grenade, frag. and a thrown melee weapon from the catalog
	var added_grenade := false
	var added_melee_thrown := false
	for item in rules.equipment_catalog:
		var combat: Dictionary = item.get("combat", {}) if typeof(item.get("combat")) == TYPE_DICTIONARY else {}
		if not bool(combat.get("thrown", false)):
			continue
		var n := String(item.get("name", "")).to_lower()
		var item_id := String(item.get("id", ""))
		if not added_grenade and n.contains("grenade") and n.contains("frag"):
			var lid := rules.equipment.add_equipment_to_character(c, item_id, 2)
			rules.equipment.update_carried_equipment(c, lid, 2, true, "", "")
			added_grenade = true
		elif not added_melee_thrown and not n.contains("grenade"):
			var lid := rules.equipment.add_equipment_to_character(c, item_id, 1)
			rules.equipment.update_carried_equipment(c, lid, 1, true, "", "")
			added_melee_thrown = true
		if added_grenade and added_melee_thrown:
			break
	return c


func _test_thrown_rules() -> void:
	var rules := _new_rules()
	var c10 := _make_throw_hero(rules, 10)
	var ranges10: Dictionary = rules.combat.thrown_ranges(c10)
	check_eq(int(ranges10["str"]), 10, "STR 10 recorded in thrown_ranges")
	check_eq(int(ranges10["short"]), 10, "STR 10 Short range is 10 m")
	check_eq(int(ranges10["medium"]), 20, "STR 10 Medium range is 20 m")
	check_eq(int(ranges10["long"]), 40, "STR 10 Long range is 40 m")
	check_eq(int(ranges10["max_heavy_kg"]), 5, "STR 10 Heavy cap is floor(10/2) = 5 kg")

	var c13 := _make_throw_hero(rules, 13)
	var ranges13: Dictionary = rules.combat.thrown_ranges(c13)
	check_eq(int(ranges13["short"]), 13, "STR 13 Short range is 13 m")
	check_eq(int(ranges13["medium"]), 26, "STR 13 Medium range is 26 m")
	check_eq(int(ranges13["long"]), 52, "STR 13 Long range is 52 m")
	check_eq(int(ranges13["max_heavy_kg"]), 6, "STR 13 Heavy cap is floor(13/2) = 6 kg")

	# Table P14 category step modifiers
	check_eq(int(rules.combat.thrown_category_step(AlternityRulesCombat.THROW_CATEGORY_DESIGNED, "short")["step"]), -1, "Designed Short = -1 step")
	check_eq(int(rules.combat.thrown_category_step(AlternityRulesCombat.THROW_CATEGORY_DESIGNED, "medium")["step"]), 1, "Designed Medium = +1 step")
	check_eq(int(rules.combat.thrown_category_step(AlternityRulesCombat.THROW_CATEGORY_DESIGNED, "long")["step"]), 2, "Designed Long = +2 steps")
	check_eq(int(rules.combat.thrown_category_step(AlternityRulesCombat.THROW_CATEGORY_LIGHT, "short")["step"]), 1, "Light improvised Short = +1 step")
	check_eq(int(rules.combat.thrown_category_step(AlternityRulesCombat.THROW_CATEGORY_LIGHT, "medium")["step"]), 2, "Light improvised Medium = +2 steps")
	check_eq(int(rules.combat.thrown_category_step(AlternityRulesCombat.THROW_CATEGORY_LIGHT, "long")["step"]), 3, "Light improvised Long = +3 steps")
	check_eq(int(rules.combat.thrown_category_step(AlternityRulesCombat.THROW_CATEGORY_HEAVY, "short")["step"]), 4, "Heavy Short = +4 steps")
	check_false(bool(rules.combat.thrown_category_step(AlternityRulesCombat.THROW_CATEGORY_HEAVY, "medium")["allowed"]), "Heavy Medium blocked")
	check_false(bool(rules.combat.thrown_category_step(AlternityRulesCombat.THROW_CATEGORY_HEAVY, "long")["allowed"]), "Heavy Long blocked")

	# Range band resolution & hard caps
	var b_short: Dictionary = rules.combat.thrown_range_band(c10, 10, AlternityRulesCombat.THROW_CATEGORY_DESIGNED)
	check_eq(String(b_short["band"]), "short", "10 m at STR 10 is Short")
	check_true(bool(b_short["ok"]), "10 m Designed is allowed")

	var b_med: Dictionary = rules.combat.thrown_range_band(c10, 11, AlternityRulesCombat.THROW_CATEGORY_DESIGNED)
	check_eq(String(b_med["band"]), "medium", "11 m at STR 10 is Medium")
	check_true(bool(b_med["ok"]), "11 m Designed is allowed")

	var b_heavy_med: Dictionary = rules.combat.thrown_range_band(c10, 11, AlternityRulesCombat.THROW_CATEGORY_HEAVY)
	check_false(bool(b_heavy_med["ok"]), "11 m Heavy object is blocked beyond Short (STR m)")

	var b_over: Dictionary = rules.combat.thrown_range_band(c10, 41, AlternityRulesCombat.THROW_CATEGORY_DESIGNED)
	check_false(bool(b_over["ok"]), "41 m at STR 10 exceeds Long (40 m) and is blocked")

	# Table P20 Accuracy / Miss Distance
	check_eq(int(rules.combat.thrown_accuracy("Critical Failure", "short")["miss_m"]), 4, "P20 Crit Fail Short = 4 m")
	check_eq(int(rules.combat.thrown_accuracy("Critical Failure", "medium")["miss_m"]), 8, "P20 Crit Fail Medium = 8 m")
	check_eq(int(rules.combat.thrown_accuracy("Critical Failure", "long")["miss_m"]), 12, "P20 Crit Fail Long = 12 m")
	check_eq(int(rules.combat.thrown_accuracy("Failure", "short")["miss_m"]), 2, "P20 Fail Short = 2 m")
	check_eq(int(rules.combat.thrown_accuracy("Failure", "medium")["miss_m"]), 4, "P20 Fail Medium = 4 m")
	check_eq(int(rules.combat.thrown_accuracy("Failure", "long")["miss_m"]), 6, "P20 Fail Long = 6 m")
	check_true(bool(rules.combat.thrown_accuracy("Ordinary", "short")["on_target"]), "P20 Ordinary Short = On target")
	check_eq(int(rules.combat.thrown_accuracy("Ordinary", "medium")["miss_m"]), 2, "P20 Ordinary Medium = 2 m")
	check_eq(int(rules.combat.thrown_accuracy("Ordinary", "long")["miss_m"]), 4, "P20 Ordinary Long = 4 m")
	check_true(bool(rules.combat.thrown_accuracy("Good", "medium")["on_target"]), "P20 Good Medium = On target")
	check_eq(int(rules.combat.thrown_accuracy("Good", "long")["miss_m"]), 2, "P20 Good Long = 2 m")
	check_true(bool(rules.combat.thrown_accuracy("Amazing", "long")["on_target"]), "P20 Amazing Long = On target")

	# Scatter direction helpers
	var s12: Dictionary = rules.combat.thrown_scatter_direction(12, "d12")
	check_true(String(s12["direction"]).contains("12 o'clock"), "d12 roll 12 maps to 12 o'clock")
	var s6: Dictionary = rules.combat.thrown_scatter_direction(6, "d12")
	check_true(String(s6["direction"]).contains("6 o'clock"), "d12 roll 6 maps to 6 o'clock")
	var s4: Dictionary = rules.combat.thrown_scatter_direction(3, "d4")
	check_true(String(s4["direction"]).to_lower().contains("left"), "d4 roll 3 maps to Left")

	# Grenades do NOT receive STR damage bonus; thrown melee weapons DO
	var forms: Array = rules.equipment.attack_forms_for_character(c13)
	var saw_grenade := false
	var saw_melee_thrown := false
	for form in forms:
		var fname := String(form.get("name", "")).to_lower()
		if fname.contains("grenade"):
			saw_grenade = true
			check_true(bool(form.get("thrown", false)), "grenade attack form marked thrown")
			check_true(String(form.get("range", "")).contains("13/26/52"), "grenade range resolves Per STR to 13/26/52 m")
			check_eq(String(form.get("damage", "")), "d4w/d4+2w/d6+2w", "grenade keeps base damage without STR 13 (+2) bonus")
		elif bool(form.get("thrown", false)):
			saw_melee_thrown = true
			check_true(String(form.get("range", "")).contains("13/26/52"), "thrown melee weapon resolves Per STR to 13/26/52 m")
	check_true(saw_grenade, "hero has a grenade attack form in catalog")
	check_true(saw_melee_thrown, "hero has a thrown melee attack form in catalog")


func _test_thrown_ui_routes() -> void:
	var rules := _new_rules()
	var palette := ThemePalette.new()
	var c10 := _make_throw_hero(rules, 10)

	# ThrowSetupRoute: Heavy blocks Medium & Long; out of range disables Roll
	var setup = THROW_SETUP_ROUTE.instantiate()
	root.add_child(setup)
	setup.configure({
		"palette": palette,
		"rules": rules,
		"character": c10,
		"player_targets": [{"id": "p1", "name": "Sela", "subtitle": "Player"}],
		"npc_targets": [{"id": "npc1", "name": "Guard", "subtitle": "NPC"}],
	})
	await process_frame

	var med_btn: Button = setup.find_child("ThrowBand_medium", true, false)
	var long_btn: Button = setup.find_child("ThrowBand_long", true, false)
	var confirm_btn: Button = setup.find_child("ConfirmThrowButton", true, false)
	check_true(med_btn != null and long_btn != null and confirm_btn != null, "ThrowSetupRoute controls exist")
	check_false(med_btn.disabled, "Designed weapon allows Medium range")
	check_false(long_btn.disabled, "Designed weapon allows Long range")

	# Switch to Improvised Heavy
	var obj_opt: OptionButton = setup.find_child("ThrowObjectPicker", true, false)
	var heavy_idx := -1
	for i in obj_opt.item_count:
		if obj_opt.get_item_text(i).contains("Heavy"):
			heavy_idx = i
			break
	check_true(heavy_idx >= 0, "ThrowSetupRoute lists Improvised Heavy option")
	obj_opt.select(heavy_idx)
	obj_opt.item_selected.emit(heavy_idx)
	await process_frame
	check_true(med_btn.disabled, "Improvised Heavy disables Medium range button")
	check_true(long_btn.disabled, "Improvised Heavy disables Long range button")

	# Set distance beyond Short (15 m > STR 10 m) for Heavy -> Roll disabled
	var dist_spin: SpinBox = setup.find_child("ThrowDistanceSpin", true, false)
	dist_spin.value = 15
	await process_frame
	check_true(confirm_btn.disabled, "Heavy throw at 15 m (STR 10) blocks confirmation")
	setup.queue_free()

	# ThrowResultRoute: displays Table P20 miss distance and Scatter buttons for grenade
	var result_route = THROW_RESULT_ROUTE.instantiate()
	root.add_child(result_route)
	result_route.configure({
		"palette": palette,
		"rules": rules,
		"degree": "Failure",
		"throw_plan": {
			"object_name": "Grenade, frag.",
			"band": "medium",
			"distance_m": 15,
			"is_area": true,
			"target_name": "Point on ground",
			"damage": "d4w/d4+2w/d6+2w",
			"damage_type": "HI/G",
		},
	})
	await process_frame
	var res_text := "\n".join(_collect_label_texts(result_route))
	check_true(res_text.contains("Grenade, frag."), "ThrowResultRoute displays thrown weapon name")
	check_true(res_text.contains("MISSED BY 4 METRES"), "ThrowResultRoute displays Table P20 Medium Failure = 4 m miss")
	var d12_btn: Button = result_route.find_child("RollScatterD12Button", true, false)
	var d4_btn: Button = result_route.find_child("RollScatterD4Button", true, false)
	check_true(d12_btn != null and d4_btn != null, "ThrowResultRoute shows 1d12 and 1d4 scatter buttons on area miss")
	result_route.queue_free()

	# GM CombatAttackRoute resolves STR range for thrown weapons
	var gm_atk = COMBAT_ATTACK_ROUTE.instantiate()
	root.add_child(gm_atk)
	var grenade_item: Dictionary = {}
	for item in rules.equipment_catalog:
		var n := String(item.get("name", "")).to_lower()
		if n.contains("grenade") and n.contains("frag"):
			grenade_item = item
			break
	gm_atk.configure({
		"palette": palette,
		"rules": rules,
		"target_id": "p2",
		"target_name": "Guard",
		"attackers": [{"id": "att1", "name": "Rico", "character": c10}],
		"default_attacker": "att1",
	})
	await process_frame
	gm_atk._weapon = grenade_item
	check_true(gm_atk._is_thrown(), "CombatAttackRoute recognises grenade as thrown")
	gm_atk._band = "short"
	check_eq(gm_atk._range_step(), -1, "CombatAttackRoute thrown Short step = -1")
	gm_atk._band = "medium"
	check_eq(gm_atk._range_step(), 1, "CombatAttackRoute thrown Medium step = +1")
	gm_atk._band = "long"
	check_eq(gm_atk._range_step(), 2, "CombatAttackRoute thrown Long step = +2")
	check_true(gm_atk._band_label("medium").contains("20m"), "CombatAttackRoute displays STR-resolved range in meters")
	gm_atk.queue_free()
	await process_frame


func _test_encounter_phase_and_checks_panel() -> void:
	var rules := _new_rules()
	var palette := ThemePalette.new()
	var camp_store := CampaignStore.new(SCRATCH_DIR + "/campaigns")
	var char_store := CharacterStore.new(rules, SCRATCH_DIR + "/chars")
	var session := CampaignSession.new("Round 3 Table")
	var p1_id: String = session.add_seat("Alice")
	var p2_id: String = session.add_seat("Bob")
	var hero1 := _make_throw_hero(rules, 12)
	hero1["hero_name"] = "Vex"
	var hero2 := _make_throw_hero(rules, 10)
	hero2["hero_name"] = "Kael"
	session.commit_character(p1_id, CharacterSnapshot.of_doc(CharacterDoc.new(rules, hero1)))
	session.commit_character(p2_id, CharacterSnapshot.of_doc(CharacterDoc.new(rules, hero2)))
	camp_store.save(session)

	var modal := ModalHost.new()
	root.add_child(modal)
	var router := UiRouter.new(modal)
	var gm = GM_SCREEN_SCENE.instantiate()
	root.add_child(gm)
	gm.setup(session, camp_store, char_store, rules, router, palette)
	await process_frame

	# Start an active round where Vex acts in Amazing and Kael acts in Ordinary
	var fight := ActionRound.new(1)
	fight.add_combatant(p1_id, "Vex", 2, ActionRound.KIND_PLAYER)
	fight.add_combatant(p2_id, "Kael", 2, ActionRound.KIND_PLAYER)
	fight.record_check(p1_id, "amazing", 14, 3, false)
	fight.record_check(p2_id, "ordinary", 11, 10, false)
	fight.start()
	gm._fight = fight
	check_eq(fight.next_phase_for(p2_id), "Ordinary", "ActionRound.next_phase_for returns Ordinary for Kael in Amazing phase")

	# Add a pending player check request, a pending GM-called check, and a completed roll
	var throw_skill: Dictionary = rules.get_skill_by_id(AlternityRulesCombat.SKILL_THROW, hero1)
	var throw_score: Dictionary = rules.skill_score(hero1, throw_skill)
	var req := SkillCheck.request(p1_id, throw_skill, throw_score, "Athletics - Throw")
	req.reason = "Throwing a frag grenade"
	gm._on_check_requested(p1_id, req.to_dict())
	var called := SkillCheck.call_for("Awareness - Perception", 1, "Spot ambush", 15)
	session.queue_called_check(called.to_dict(), p2_id)
	session.append_event(CampaignSession.EVENT_ROLL, p2_id, {
		"character_name": "Kael",
		"label": "Stealth - Hide",
		"degree": "Good",
		"total": 6,
		"ordinary": 12,
		"dice": [{"sides": 20, "value": 6}],
	})

	# Open EncounterRoute and inspect its rendered text
	var route = ENCOUNTER_ROUTE.instantiate()
	root.add_child(route)
	route.configure({"palette": palette, "controller": gm})
	await process_frame
	await process_frame

	var labels := _collect_label_texts(route)
	var joined := "\n".join(labels)

	# Item 2: Positive current phase wording, never negative "Not acting in"
	check_false(joined.contains("Not acting in"), "EncounterRoute never uses negative 'Not acting in' wording")
	check_true(joined.contains("Current table phase: Amazing"), "EncounterRoute header explicitly names Current table phase: Amazing")
	check_true(joined.contains("Table in Amazing phase · Next acts in Ordinary"), "Off-phase combatant states current table phase and next acting phase")

	# Item 4: GM Encounter Checks panel shows Pending + Completed
	var checks_section := route.find_child("EncounterChecksSection", true, false)
	check_true(checks_section != null, "EncounterRoute renders EncounterChecksSection")
	var checks_text := "\n".join(_collect_label_texts(checks_section))
	check_true(checks_text.contains("Pending (2)"), "Checks panel shows count of pending checks (player request + GM call)")
	check_true(checks_text.contains("Vex is waiting to roll Athletics - Throw"), "Checks panel shows player-initiated pending check")
	check_true(checks_text.contains("Waiting on Kael: Awareness - Perception (+1 step)"), "Checks panel shows GM-called pending check")
	check_true(checks_text.contains("Completed (1)"), "Checks panel shows Completed section with count")
	check_true(checks_text.contains("Stealth - Hide"), "Checks panel shows completed player check")

	# Verify live update: ruling on pending request moves it to waiting-on-player and updates EncounterRoute
	gm._on_rule_pressed(req, 2, "Heavy smoke")
	await process_frame
	await process_frame
	var updated_section := route.find_child("EncounterChecksSection", true, false)
	var updated_text := "\n".join(_collect_label_texts(updated_section))
	check_false(updated_text.contains("Vex is waiting to roll"), "Pending player request clears from EncounterRoute once ruled")
	check_true(updated_text.contains("Waiting on Vex: Athletics - Throw (+2 step)"), "Ruled check appears as waiting on player in EncounterRoute")

	route.queue_free()
	if gm.host_session() != null:
		gm.host_session().dispose()
	gm.queue_free()
	modal.queue_free()
	await process_frame


func _test_your_turn_banner_and_guide() -> void:
	var rules := _new_rules()
	var palette := ThemePalette.new()
	var char_store := CharacterStore.new(rules, SCRATCH_DIR + "/sheet_chars")
	var doc := CharacterDoc.new(rules, _make_throw_hero(rules, 12))
	var transport := EnetTransport.new()
	transport._local_player_id = "p1"
	var table := TableSession.new(transport, null, char_store, rules, "Round 3 Table")
	table.doc = doc

	var modal := ModalHost.new()
	root.add_child(modal)
	var router := UiRouter.new(modal)
	var ctx := SheetContext.new(doc, rules, router, palette, false)
	ctx.table = table
	var sheet = SHEET_SCENE.instantiate()
	root.add_child(sheet)
	sheet.setup(ctx, null)
	await process_frame

	# Active player-scoped round where p1 IS the current actor in Good phase
	var fight := ActionRound.new(2)
	fight.add_combatant("p1", "Rico", 2, ActionRound.KIND_PLAYER)
	fight.add_combatant("npc1", "Drone", 1, ActionRound.KIND_NPC)
	fight.record_check("p1", "good", 14, 5, false)
	fight.record_check("npc1", "good", 10, 8, false)
	fight.start()
	fight.advance_phase() # -> Good
	var projected := ActionRound.from_dict(fight.to_player_dict("p1"))
	table.active_round = projected
	table.round_changed.emit()
	await process_frame

	check_true(table.acting_now(), "player_scoped acting_now() is true when p1 is current actor")
	check_eq(sheet.active_tab_id(), "basics", "sheet starts on basics tab")
	check_eq(sheet._banner_roll_btn.text, "Open Table", "banner button says Open Table when away from Table tab")

	# Clicking Open Table switches to Table tab and updates button label to Play Turn
	sheet._on_banner_roll_pressed()
	await process_frame
	await process_frame
	check_eq(sheet.active_tab_id(), "table", "clicking Open Table switches to table tab")
	check_eq(sheet._banner_roll_btn.text, "Play Turn", "banner button updates to Play Turn once on Table tab")

	# Clicking Play Turn while already on Table tab opens TurnGuideRoute
	sheet._on_banner_roll_pressed()
	await process_frame
	check_true(router.is_presenting(), "clicking Play Turn while already on Table tab opens TurnGuideRoute")
	var guide_route: RouteScene = modal.find_child("TurnGuideRoute", true, false) as RouteScene
	check_true(guide_route != null and guide_route.title() == "Your Turn", "active modal is TurnGuideRoute")
	var attack_btn: Button = guide_route.find_child("TurnActionAttack", true, false)
	var throw_btn: Button = guide_route.find_child("TurnActionThrow", true, false)
	var postpone_btn: Button = guide_route.find_child("TurnActionPostpone", true, false)
	check_true(attack_btn != null and throw_btn != null and postpone_btn != null, "TurnGuideRoute offers Attack, Throw, and Postpone")

	# Choosing Attack closes TurnGuideRoute and switches to Summary tab
	attack_btn.pressed.emit()
	await process_frame
	await process_frame
	check_false(router.is_presenting(), "TurnGuideRoute closes after choosing an action")
	check_eq(sheet.active_tab_id(), "summary", "choosing Attack navigates to Summary tab")
	check_eq(sheet._banner_roll_btn.text, "Open Table", "banner switches back to Open Table on Summary tab")

	# Verify player_scoped acting_now() is false when another actor is up before p1
	var fight2 := ActionRound.new(2)
	fight2.add_combatant("p1", "Rico", 2, ActionRound.KIND_PLAYER)
	fight2.add_combatant("npc1", "Fast Drone", 1, ActionRound.KIND_NPC)
	fight2.record_check("p1", "good", 10, 5, false)
	fight2.record_check("npc1", "good", 16, 4, false)
	fight2.start()
	fight2.advance_phase() # -> Good, Fast Drone acts first
	table.active_round = ActionRound.from_dict(fight2.to_player_dict("p1"))
	table.round_changed.emit()
	await process_frame
	check_false(table.acting_now(), "player_scoped acting_now() is false while waiting for an earlier actor")

	sheet.queue_free()
	modal.queue_free()
	table.leave()
	await process_frame


func _collect_label_texts(node: Node) -> Array:
	var out: Array = []
	if node is Label:
		out.append((node as Label).text)
	for child in node.get_children():
		out.append_array(_collect_label_texts(child))
	return out


func _reset_dir(virtual_path: String) -> void:
	var abs_path := ProjectSettings.globalize_path(virtual_path)
	if DirAccess.dir_exists_absolute(abs_path):
		var d := DirAccess.open(abs_path)
		if d != null:
			_clear_recursive(abs_path)
	DirAccess.make_dir_recursive_absolute(abs_path)


func _clear_recursive(abs_path: String) -> void:
	var d := DirAccess.open(abs_path)
	if d == null:
		return
	d.list_dir_begin()
	var name := d.get_next()
	while not name.is_empty():
		if name != "." and name != "..":
			var full := abs_path.path_join(name)
			if d.current_is_dir():
				_clear_recursive(full)
				DirAccess.remove_absolute(full)
			else:
				DirAccess.remove_absolute(full)
		name = d.get_next()
	d.list_dir_end()
