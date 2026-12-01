extends "res://tools/test_harness.gd"
##
## Regression suite for bugs uncovered and fixed during the architecture audit.
##

const RulesScript := preload("res://scripts/alternity_rules.gd")


func _init() -> void:
	begin("audit fixes")

	var rules: AlternityRules = RulesScript.new()
	rules.load_core_data()

	_test_achievement_normalization_preserves_ap_cost_and_gm_given(rules)
	_test_character_snapshot_strips_transient_cache_and_singularizes(rules)
	_test_campaign_session_remove_seat_unblocks_phase_closing()
	_test_campaign_session_preserves_last_seq_roundtrip()
	_test_player_identity_prunes_cancelled_staged_attacks()
	_test_table_session_attack_description_and_leave_cleanup(rules)
	_test_dice_notation_negative_bounds_and_shape_cache()
	_test_dark_matter_mutation_reason_is_specific(rules)
	_test_fx_can_pay_is_readonly_and_refund_restores(rules)
	_test_adept_gets_fx_rank_benefits(rules)
	_test_damage_track_repositions_marker()
	_test_ui_router_dismisses_non_top_modal()

	finish()


func _test_achievement_normalization_preserves_ap_cost_and_gm_given(rules: AlternityRules) -> void:
	var c: Dictionary = rules.default_character()
	c["achievement_points"] = 20
	c["selected_achievements"] = [
		{
			"line_id": "ach_0001",
			"achievement_id": "fx_energy_pool_increase",
			"cost": 0,
			"ap_cost": 4,
			"level": 3,
			"target_id": "",
			"target_value": 1,
			"notes": "",
		},
		{
			"line_id": "ach_0002",
			"achievement_id": "new_perk_ambidextrous",
			"cost": 0,
			"level": 2,
			"target_id": "ambidextrous",
			"target_value": 3,
			"notes": "",
			"gm_given": true,
		},
	]
	rules.ensure_character_shape(c)
	var normalized: Array = c.get("selected_achievements", [])
	check_eq(normalized.size(), 2, "both achievement entries survive normalization")
	if normalized.size() == 2:
		check_eq(AlternityNum.as_int(normalized[0].get("ap_cost", 0)), 4, "ap_cost preserved across normalization")
		check_true(bool(normalized[1].get("gm_given", false)), "gm_given preserved across normalization")


func _test_character_snapshot_strips_transient_cache_and_singularizes(rules: AlternityRules) -> void:
	var doc := CharacterDoc.new(rules)
	doc.raw()["equipment"]["_custom_items_by_id"] = {"fake": {}}
	var snap := CharacterSnapshot.of_doc(doc)
	var eq: Dictionary = snap.get("character", {}).get("equipment", {})
	check_false(eq.has("_custom_items_by_id"), "snapshot strips transient _custom_items_by_id")
	var now := int(Time.get_unix_time_from_system())
	check_eq(CharacterSnapshot.freshness({"taken_at": now - 70}), "1 minute ago", "1 minute singular")
	check_eq(CharacterSnapshot.freshness({"taken_at": now - 3700}), "1 hour ago", "1 hour singular")


func _test_campaign_session_remove_seat_unblocks_phase_closing() -> void:
	var session := CampaignSession.new()
	var pid := session.add_seat("Alice")
	session.queue_attack({"attack_id": "atk_1", "round_id": "r1", "phase": "ordinary"}, pid)
	session.resolve_attack("atk_1", pid, true, {"attack_id": "atk_1"})
	session.begin_phase_closing("r1", "ordinary", "op_1")
	check_false(session.is_closing_complete("op_1"), "closing waits for Alice's attack")
	session.remove_seat(pid)
	check_true(session.is_closing_complete("op_1"), "removing Alice's seat clears her closing attack")


func _test_campaign_session_preserves_last_seq_roundtrip() -> void:
	var session := CampaignSession.new()
	session.append_event(CampaignSession.EVENT_NOTE, "", {"text": "one"})
	session.append_event(CampaignSession.EVENT_NOTE, "", {"text": "two"})
	session.trim_events(0)
	var restored := CampaignSession.from_dict(session.to_dict())
	check_eq(restored.last_seq(), 2, "last_seq survives to_dict/from_dict after trim_events(0)")


func _test_player_identity_prunes_cancelled_staged_attacks() -> void:
	var dir := "user://smoke_audit_identity_%d/" % Time.get_ticks_usec()
	var id := PlayerIdentity.new(dir)
	id.remember_attack_applied("camp1", {"attack_id": "atk_cancel"}, 0, {}, false, "hero1", "p1")
	id.remember_attack_cancelled("camp1", "atk_cancel")
	id.reconcile_attacks("camp1", [])
	check_true(id.attack_progress("camp1", "atk_cancel").is_empty(), "cancelled staged attack is pruned on reconcile")
	DirAccess.remove_absolute(dir + "player_identity.json")
	DirAccess.remove_absolute(dir)


func _test_table_session_attack_description_and_leave_cleanup(rules: AlternityRules) -> void:
	var doc := CharacterDoc.new(rules)
	var table := TableSession.new(null, null, null, rules, "Test")
	table.doc = doc
	check_true(doc.changed.is_connected(table._on_character_changed), "table listens to doc.changed")
	var atk := CombatAttack.new()
	atk.attacker_name = "Bandit"
	atk.weapon_name = "Pistol"
	atk.degree = "ordinary"
	var desc := table.describe({"kind": CampaignSession.EVENT_ATTACK, "payload": atk.to_dict()})
	check_true(desc != "attack" and desc.contains("Bandit"), "TableSession.describe formats EVENT_ATTACK")
	table.leave()
	check_true(table.doc == null, "TableSession.leave clears doc reference")
	check_false(doc.changed.is_connected(table._on_character_changed), "TableSession.leave disconnects doc.changed")


func _test_dice_notation_negative_bounds_and_shape_cache() -> void:
	var neg := DiceNotation.parse("-d4+2")
	check_eq(DiceNotation.bounds(neg), [-2, 1], "-d4+2 bounds keep modifier un-negated")
	var s1 := DieShape.for_sides(20)
	var s2 := DieShape.for_sides(20)
	check_true(s1 != null and s1 == s2, "DieShape.for_sides caches geometry per side count")


func _test_dark_matter_mutation_reason_is_specific(rules: AlternityRules) -> void:
	var c: Dictionary = rules.default_character()
	c["setting"] = "Dark*Matter"
	c["species_id"] = rules.mutations.mutant_species_id()
	rules.ensure_character_shape(c)
	var amazing_mut := {}
	for m in rules.mutation_advantages:
		if String(m.get("tier", "")) == "Amazing":
			amazing_mut = m
			break
	if check(not amazing_mut.is_empty(), "found an Amazing mutation"):
		var res := rules.mutations.can_add_mutation_advantage(c, amazing_mut)
		check_false(bool(res.get("allowed", true)), "Amazing mutation disallowed in Dark*Matter")
		check_true(String(res.get("reason", "")).contains("prohibited"), "returns specific prohibition reason")


func _test_fx_can_pay_is_readonly_and_refund_restores(rules: AlternityRules) -> void:
	var c: Dictionary = rules.default_character()
	rules.fx.set_fx_talent(c, true)
	rules.fx.set_energy_pool(c, 1)
	c["fx"]["selected_skills"] = {"Necromancy": 1, "Energy drain": 1}
	rules.ensure_character_shape(c)
	var dry := rules.fx.can_pay_activation(c, "Energy drain")
	check_true(bool(dry.get("ok", false)), "can_pay_activation allows necromancer fatigue substitution")
	check_eq(rules.fx.energy_used(c), 0, "can_pay_activation does not spend energy")
	check_eq(AlternityNum.as_int(c["damage"].get("fatigue", 0)), 0, "can_pay_activation does not add fatigue")
	var paid := rules.fx.pay_activation(c, "Energy drain")
	check_true(bool(paid.get("ok", false)), "pay_activation succeeds")
	rules.fx.refund_activation(c, paid)
	check_eq(rules.fx.energy_used(c), 0, "refund_activation restores energy")
	check_eq(AlternityNum.as_int(c["damage"].get("fatigue", 0)), 0, "refund_activation restores fatigue")


func _test_adept_gets_fx_rank_benefits(rules: AlternityRules) -> void:
	var c: Dictionary = rules.default_character()
	rules.ensure_character_shape(c)
	c["profession_id"] = 9 # Adept (Combat Spec)
	c["fx"]["selected_skills"] = {"Necromancy": 1, "Animate dead": 6}
	rules.fx.set_fx_talent(c, false)
	var groups := rules.skill_rank_benefit_groups(c)
	var found := false
	for g in groups:
		if String(g.get("skill", "")) == "Animate dead":
			found = true
	check_true(found, "FX Adept receives FX rank benefit groups")


func _test_damage_track_repositions_marker() -> void:
	var track := DamageTrack.new()
	track.setup(ThemePalette.new(), "Stun", 0, 10, 5)
	var idx_before := track._marker_node.get_index()
	track.set_marker(7)
	var idx_after := track._marker_node.get_index()
	check_eq(idx_before, 5, "initial marker placed at index 5")
	check_eq(idx_after, 7, "set_marker repositions marker to index 7")
	track.free()


func _test_ui_router_dismisses_non_top_modal() -> void:
	var host := ModalHost.new()
	host._build_chrome()
	var router := UiRouter.new(host)
	var confirm_scene := preload("res://scenes/ui/routes/confirm_route.tscn")
	var bottom := router.present_modal(confirm_scene, {"palette": ThemePalette.new(), "title": "A"})
	var top := router.present_modal(confirm_scene, {"palette": ThemePalette.new(), "title": "B"})
	check_eq(router.depth(), 2, "two modals stacked")
	router.dismiss_modal(bottom)
	check_eq(router.depth(), 1, "dismissing non-top modal removes it from ModalHost stack")
	check_eq(host.top_route(), top, "top modal remains intact")
	router.pop_all()
	check_eq(router.depth(), 0, "pop_all unwinds present_modal routes too")
	host.free()
