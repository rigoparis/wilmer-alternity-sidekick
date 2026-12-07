extends "res://tools/test_harness.gd"

class ScriptedRouter extends UiRouter:
	var cancel_tray := false
	var success := true
	var push_log: Array[String] = []
	func push(scene: PackedScene, props: Dictionary = {}, _presentation: int = Presentation.AUTO) -> Variant:
		push_log.append(scene.resource_path.get_file())
		if scene.resource_path.ends_with("fx_cast_route.tscn"):
			return {"targets": [{"id": "", "name": "Self"}], "track": "wound", "extra": 0}
		if scene.resource_path.ends_with("check_step_route.tscn"):
			return {"step": 0}
		if scene.resource_path.ends_with("dice_tray_route.tscn"):
			if cancel_tray: return null
			var check := SkillCheck.from_dict(props["check"])
			check.resolve({"degree": "Good" if success else "Failure", "is_success": success, "total": 5})
			return {"check": check.to_dict()}
		return null

var rules: AlternityRules
var peers: Array = []

func _init() -> void:
	begin_async("play session fixes", 4000)
	_run.call_deferred()

func hero() -> Dictionary:
	var c := rules.default_character()
	rules.fx.set_fx_talent(c, true)
	rules.fx.set_energy_pool(c, 20)
	c["fx"]["selected_skills"] = {"Hermeticism": 1, "Sleep of Morpheus": 2, "Necromancy": 1, "Energy drain": 2, "Fortitude": 4}
	return c

func _run() -> void:
	rules = AlternityRules.new()
	rules.load_core_data()
	var router := ScriptedRouter.new()
	var runner := CheckRunner.new(rules, router, ThemePalette.new())
	var doc := CharacterDoc.from_dict(rules, hero())
	router.push_log.clear()
	await runner.run(doc, rules.fx.get_specialty_skill("Sleep of Morpheus"))
	check_eq(rules.fx.energy_used(doc.raw()), 1, "Morpheus spends one FX")
	check_true(
		router.push_log.size() >= 3 and router.push_log[0] == "fx_cast_route.tscn" and router.push_log[1] == "check_step_route.tscn",
		"FX cast route opens before step ruling/difficulty"
	)
	router.success = false
	await runner.run(doc, rules.fx.get_specialty_skill("Energy drain"))
	check_eq(rules.fx.energy_used(doc.raw()), 3, "failed Energy drain still spends two FX")
	router.cancel_tray = true
	await runner.run(doc, rules.fx.get_specialty_skill("Energy drain"))
	check_eq(rules.fx.energy_used(doc.raw()), 3, "cancelled tray spends nothing")
	router.cancel_tray = false
	router.success = true
	await runner.run(doc, rules.fx.get_specialty_skill("Fortitude"))
	check_eq(int(doc.raw().get("temporary_durability", {}).get("max_stun", 0)), 4, "Fortitude uses caster rank and settled degree")
	var c := hero()
	rules.fx.set_energy_used(c, 20)
	var paid := rules.fx.pay_activation(c, "Energy drain")
	check_true(bool(paid.get("ok", false)), "Necromancy can substitute life force")
	check_eq(int(c["damage"]["fatigue"]), 4, "missing two FX costs four fatigue")
	var target := rules.default_character()
	target["damage"]["wound"] = 5
	var effect := {"cast_id": "one", "skill_name": "Knit wounds", "degree": "Good", "rank": 6, "track": "wound"}
	check_true(FxEffects.apply(target, effect, rules), "ally healing applies")
	check_eq(int(target["damage"]["wound"]), 2, "rank six good heals three wounds")
	check_eq(int(target["damage"]["fatigue"]), 1, "Knit wounds costs target fatigue")
	check_true(not FxEffects.apply(target, effect, rules), "replay cannot heal twice")
	var baseline := rules.action_check(target)
	var rm := rules.character_resistance_modifier(target, "STR")
	FxEffects.apply(target, {"cast_id": "bless", "skill_name": "Blessing", "degree": "Ordinary", "rank": 4}, rules)
	check_eq(int(rules.action_check(target)["step"]), int(baseline["step"]) - 2, "Blessing affects action checks")
	check_eq(rules.character_resistance_modifier(target, "STR"), rm + 2, "Blessing affects resistance")
	rules.combat.end_scene(target)
	check_true(target.get("active_fx_effects", {}).is_empty(), "scene buffs expire")
	var table_transport := EnetTransport.new()
	table_transport._campaign_optional_rules = {"dazed": true}
	var table := TableSession.new(table_transport, PlayerIdentity.new(), null, rules)
	var local := CharacterDoc.from_dict(rules, hero())
	local.raw()["optional_rules"]["psionic_talents"] = true
	table.commit(local)
	check_true(bool(local.raw()["optional_rules"]["dazed"]), "GM enabled rule enforced")
	check_true(not bool(local.raw()["optional_rules"]["psionic_talents"]), "omitted table rule is disabled")
	local.apply(CharacterDoc.ALL, func(character): rules.set_optional_rule(character, "dazed", false))
	check_true(bool(local.raw()["optional_rules"]["dazed"]), "player mutation cannot override table rule")
	var route = load("res://scenes/ui/routes/optional_rules_route.tscn").instantiate()
	root.add_child(route)
	route.configure({"palette": ThemePalette.new(), "rules": rules, "character": local.raw(), "table_locked": true})
	check_true(route._table_locked, "settings route is locked")
	route.queue_free()
	# Every catalog specialty must flow through the same payment helper.
	var audited := 0
	for name_text in rules.fx_specialty_skills_by_name:
		var skill: Dictionary = rules.fx.get_specialty_skill(String(name_text))
		if String(skill.get("name", "")) != String(name_text): continue
		check_true(skill.has("fx_cost"), "%s declares activation cost" % name_text)
		var audit_hero := hero()
		audit_hero["fx"]["selected_skills"][String(skill.get("broad_skill", ""))] = 1
		audit_hero["fx"]["selected_skills"][name_text] = 1
		var charged := rules.fx.pay_activation(audit_hero, String(name_text))
		check_true(bool(charged.get("ok", false)), "%s can pay declared cost" % name_text)
		check_eq(rules.fx.energy_used(audit_hero), int(skill.get("fx_cost", 1)), "%s actually consumes its cost" % name_text)
		audited += 1
	check_true(audited > 100, "audited full FX catalog")
	var shielded := rules.default_character()
	FxEffects.apply(shielded, {"cast_id": "energy-field", "skill_name": "Energy Field", "rank": 1, "degree": "Good", "source_player_id": "a", "target_player_id": "b"}, rules)
	check_true(bool(rules.apply_damage(shielded, 8, "wound", 0, "O", "O").get("negated", false)), "Energy Field stops Ordinary firepower")
	check_eq(FxEffects.weapon_grade(shielded, "A"), "G", "ally Energy Field reduces one firepower grade")
	var fort := rules.default_character()
	FxEffects.apply(fort, {"cast_id": "fort1", "skill_name": "Fortitude", "rank": 4, "degree": "Good"}, rules)
	fort["temporary_durability"]["stun"] = 1
	FxEffects.apply(fort, {"cast_id": "fort2", "skill_name": "Fortitude", "rank": 4, "degree": "Good"}, rules)
	check_eq(int(fort["temporary_durability"]["stun"]), 1, "recasting does not refill non-stackable Fortitude")
	await _extra_regression_checks()
	await _network_effects()
	finish()


func _collect_labels(node: Node, out: Array[String]) -> void:
	if node is Label:
		out.append((node as Label).text)
	for child in node.get_children():
		_collect_labels(child, out)


func _collect_checkboxes(node: Node, out: Array[CheckBox]) -> void:
	if node is CheckBox:
		out.append(node as CheckBox)
	for child in node.get_children():
		_collect_checkboxes(child, out)


func _extra_regression_checks() -> void:
	# 1. Roll breakdown dialog shows control + situation dice faces (and uses DIALOG presentation).
	var roll_route = load("res://scenes/ui/routes/roll_detail_route.tscn").instantiate()
	root.add_child(roll_route)
	check_eq(roll_route.preferred_presentation(), UiRouter.Presentation.DIALOG, "roll breakdown uses compact DIALOG")
	roll_route.configure({
		"palette": ThemePalette.new(),
		"summary": "Alice rolled Stealth: Good (15)",
		"event": {
			"kind": CampaignSession.EVENT_ROLL,
			"payload": {
				"notation": "d20",
				"dice": [12],
				"total": 12,
				"situation": {"notation": "+d4", "dice": [3], "total": 3},
				"check": {"skill_label": "Stealth", "result": {"total": 15, "degree": "Good"}},
			},
		},
	})
	await process_frame
	var roll_lines: Array[String] = []
	_collect_labels(roll_route, roll_lines)
	var roll_text := "\n".join(roll_lines)
	check_true(roll_text.contains("Control d20: [12]"), "roll breakdown displays control die face")
	check_true(roll_text.contains("Situation +d4: [3]"), "roll breakdown displays situation die face")
	check_true(roll_text.contains("Total: 15 (Good)"), "roll breakdown displays total and degree")
	root.remove_child(roll_route)
	roll_route.free()

	# 1b. Older knockout check records with nested result.control / result.situation still show dice faces.
	var ko_route = load("res://scenes/ui/routes/roll_detail_route.tscn").instantiate()
	root.add_child(ko_route)
	ko_route.configure({
		"palette": ThemePalette.new(),
		"summary": "Raider hit Vance (Amazing)",
		"event": {
			"kind": CampaignSession.EVENT_ATTACK,
			"payload": {
				"details": {
					"knockout_check": {
						"skill_label": "Stamina - Endurance",
						"result": {
							"total": 19,
							"degree": "Failure",
							"control": {"notation": "d20", "dice": [17], "total": 17},
							"situation": {"notation": "+d4", "dice": [2], "total": 2},
						},
					},
				},
			},
		},
	})
	await process_frame
	var ko_lines: Array[String] = []
	_collect_labels(ko_route, ko_lines)
	var ko_text := "\n".join(ko_lines)
	check_true(ko_text.contains("Control d20: [17]"), "older knockout check renders nested result.control die")
	check_true(ko_text.contains("Situation +d4: [2]"), "older knockout check renders nested result.situation die")
	check_true(ko_text.contains("Total: 19 (Failure)"), "older knockout check renders total and degree")
	root.remove_child(ko_route)
	ko_route.free()

	# 2. Optional rules + Supplements locked for table players and editable by GM in table_settings.
	var lock_char := hero()
	var locked_route = load("res://scenes/ui/routes/optional_rules_route.tscn").instantiate()
	root.add_child(locked_route)
	locked_route.configure({"palette": ThemePalette.new(), "rules": rules, "character": lock_char, "table_locked": true})
	await process_frame
	var locked_boxes: Array[CheckBox] = []
	_collect_checkboxes(locked_route, locked_boxes)
	check_true(locked_boxes.size() >= AlternityRules.SUPPLEMENTS.size() + 2, "locked route renders both supplements and optional rules")
	var all_disabled := true
	for cb in locked_boxes:
		if not cb.disabled:
			all_disabled = false
	check_true(all_disabled, "every supplement and optional rule toggle is disabled while at a table")
	root.remove_child(locked_route)
	locked_route.free()

	# 2b. Campaign NPC sheets lock optional rules & supplements and align stale NPC settings to campaign.
	var npc_dir := "user://smoke_npc_rules_lock_%d/" % Time.get_ticks_usec()
	var npc_store := CampaignStore.new(npc_dir)
	var npc_camp := CampaignSession.new("NPC Lock")
	npc_camp.set_gm(npc_camp.add_seat("GM"))
	var stale_npc := rules.default_character()
	stale_npc["hero_name"] = "Drone"
	rules.set_optional_rule(stale_npc, "dazed", true)
	rules.set_supplement(stale_npc, "dataware", true)
	var npc_id := npc_camp.add_npc(stale_npc)
	npc_store.save(npc_camp)
	var npc_host := GmHostSession.new(npc_camp, npc_store, rules)
	var npc_route = load("res://scenes/ui/routes/npc_sheet_route.tscn").instantiate()
	npc_route.configure({
		"session": npc_camp, "store": npc_store, "npc_id": npc_id, "host": npc_host,
		"rules": rules, "router": null, "palette": ThemePalette.new(), "transport": null,
	})
	root.add_child(npc_route)
	await process_frame
	check_false(bool(npc_route._doc.raw()["optional_rules"].get("dazed", false)), "opening NPC sheet aligns stale optional rules to campaign")
	check_false(rules.supplement_enabled(npc_route._doc.raw(), "dataware"), "opening NPC sheet aligns stale supplements to campaign")
	var npc_sheet: CharacterSheetScreen = npc_route.get_child(0) as CharacterSheetScreen
	check_true(npc_sheet != null and npc_sheet._ctx.is_rules_locked(), "NPC sheet locks campaign optional rules and books in play")
	root.remove_child(npc_route)
	npc_route.free()
	npc_host.dispose()
	var npc_d := DirAccess.open(npc_dir)
	if npc_d != null:
		for f in npc_d.get_files():
			DirAccess.remove_absolute(npc_dir + f)
		DirAccess.remove_absolute(npc_dir)

	# 3. Audited FX costs & ally powers (case fixes, Energy spiral, Runs cold, Stigmata, Healing, variable caps).
	check_true(FxEffects.can_target_ally("Bend Space"), "Bend Space matches exact fx_core casing")
	check_true(FxEffects.can_target_ally("Tongue of the Infinite Stars"), "Tongue of the Infinite Stars matches exact fx_core casing")
	check_true(FxEffects.can_target_ally("Energy spiral"), "Energy spiral can target allies")
	check_eq(FxEffects.target_limit("Energy spiral", 8), 3, "Energy spiral rank 8 protects 3 targets")
	var spiral_target := rules.default_character()
	var base_ranged := rules.combat.resistance_step(spiral_target, false, true)
	FxEffects.apply(spiral_target, {"cast_id": "es1", "skill_name": "Energy spiral", "rank": 4, "degree": "Good"}, rules)
	check_eq(rules.combat.resistance_step(spiral_target, false, true), base_ranged + 1, "Energy spiral rank 4 adds +1 ranged resistance")
	check_eq(rules.combat.resistance_step(spiral_target, false, false), 1, "Energy spiral rank 4 still adds +1 ranged penalty when unaware")
	check_eq(int(rules.combat.target_defence(spiral_target, false, false, false, false).get("resistance_step", 0)), 1, "Energy spiral rank 4 protects against surprise ranged attacks")
	check_eq(int(rules.combat.target_defence(spiral_target, false, true, false, true).get("resistance_step", 0)), 1, "Energy spiral rank 4 protects pinned targets against ranged attacks")
	check_eq(int(rules.combat.target_defence(spiral_target, true, false, false, false).get("resistance_step", 0)), 0, "Energy spiral ranged barrier does not apply to surprise melee attacks")
	check_eq(int(FxEffects.caster_self_damage("Runs cold", 1).get("points", 0)), 1, "Runs cold costs 1 stun")
	check_eq(int(FxEffects.caster_self_damage("Stigmata", 1).get("points", 0)), 1, "Stigmata costs 1 stun")
	check_eq(int(FxEffects.caster_self_damage("Healing", 1).get("points", 0)), 1, "Chi Healing costs 1 fatigue")
	var heal_self := rules.default_character()
	heal_self["damage"]["wound"] = 4
	check_true(FxEffects.apply(heal_self, {"cast_id": "chi-heal", "skill_name": "Healing", "rank": 1, "degree": "Good", "track": "wound"}, rules), "Chi Healing self-heals")
	check_eq(int(heal_self["damage"]["wound"]), 1, "Chi Healing rank 1 Good heals 3 wounds")
	check_eq(FxEffects.healing_amount("Healing", 4, "Good", "wound"), 4, "Chi Healing rank 4 Good heals 4 wounds")
	check_eq(FxEffects.healing_amount("Healing", 8, "Good", "wound"), 5, "Chi Healing rank 8 Good heals 5 wounds")
	check_eq(FxEffects.healing_amount("Healing", 8, "Amazing", "wound"), 6, "Chi Healing rank 8 Amazing heals 6 wounds")
	check_eq(int(rules.fx.fx_activation_cost(hero(), "Call the sky father").get("points_max", 0)), 3, "Call the sky father declares variable FX max")
	check_eq(int(rules.fx.fx_activation_cost(hero(), "Child of the earth mother").get("points_max", 0)), 5, "Child of the earth mother declares variable FX max")

	# 4. DamageTrack appends temporary boxes inline onto the normal track.
	var track := DamageTrack.new()
	root.add_child(track)
	track.setup(ThemePalette.new(), "Stun", 2, 10)
	track.set_temp(0, 3, "Fortitude")
	check_true(track.find_child("TempDivider", true, false) != null, "DamageTrack appends temp divider inline")
	check_true(track.find_child("TempBox_2", true, false) != null, "DamageTrack appends all 3 temp boxes inline")
	var temp_tapped := [-1]
	track.temp_value_changed.connect(func(v: int): temp_tapped[0] = v)
	(track.find_child("TempBox_1", true, false) as Button).pressed.emit()
	check_eq(temp_tapped[0], 2, "tapping inline temp box emits temp_value_changed")
	root.remove_child(track)
	track.free()

	# 5. Table AP award accepts custom typed reasons and still rejects single-player reasons.
	var ap_camp := CampaignSession.new("AP check")
	ap_camp.set_gm(ap_camp.add_seat("GM"))
	var p1 := ap_camp.add_seat("P1")
	var p2 := ap_camp.add_seat("P2")
	check_eq(ap_camp.award_table_ap(2, CampaignSession.AP_REASON_HEROISM).size(), 0, "table AP still rejects Heroism Bonus")
	var custom_events := ap_camp.award_table_ap(2, "Escaped the station")
	check_eq(custom_events.size(), 2, "table AP accepts custom typed reason for all non-GM seats")
	check_eq(ap_camp.get_seat_ap(p1), 2, "first player seat got custom table AP")
	check_eq(ap_camp.get_seat_ap(p2), 2, "second player seat got custom table AP")

func pump_until(condition: Callable) -> bool:
	for _i in 300:
		if condition.call(): return true
		for peer in peers: peer.poll()
		await process_frame
	return condition.call()

func _network_effects() -> void:
	var campaign := CampaignSession.new("FX regression")
	campaign.set_gm(campaign.add_seat("GM"))
	var host := EnetTransport.new()
	var caster := EnetTransport.new()
	var recipient := EnetTransport.new()
	peers = [host, caster, recipient]
	check_eq(host.host(campaign, 47918), OK, "FX table hosts")
	check_eq(caster.join("127.0.0.1", 47918, "", "Caster"), OK, "caster connects")
	check_eq(recipient.join("127.0.0.1", 47918, "", "Recipient"), OK, "recipient connects")
	var connected := await pump_until(func(): return caster.is_connected_to_table() and recipient.is_connected_to_table())
	check_true(connected, "both FX peers welcomed")
	if connected:
		var caster_table := TableSession.new(caster, PlayerIdentity.new(), null, rules)
		var target_table := TableSession.new(recipient, PlayerIdentity.new(), null, rules)
		var caster_doc := CharacterDoc.from_dict(rules, hero())
		caster_doc.set_hero_name("Caster hero")
		var target_doc := CharacterDoc.new(rules)
		target_doc.set_hero_name("Ally hero")
		caster_table.commit(caster_doc)
		target_table.commit(target_doc)
		check_true(await pump_until(func(): return caster.table_seats().any(func(seat): return String(seat.get("character_name", "")) == "Ally hero")), "player roster includes ally")
		var payload := {"cast_id": "network-fortitude", "skill_name": "Fortitude", "rank": 8, "degree": "Good", "target_name": "Ally hero"}
		caster.send_buff(recipient.local_player_id(), payload)
		check_true(await pump_until(func(): return target_doc.raw().has("temporary_durability")), "Fortitude crosses real ENet connection")
		check_eq(int(target_doc.raw().get("temporary_durability", {}).get("max_stun", 0)), 5, "recipient receives caster rank-eight boxes")
		check_true(not caster_doc.raw().has("temporary_durability"), "caster's shield is unchanged")
		target_doc.apply([CharacterDoc.DAMAGE], func(character): character["temporary_durability"]["stun"] = 1)
		caster.send_buff(recipient.local_player_id(), payload)
		var count := campaign.events.size()
		await pump_until(func(): return campaign.events.size() > count)
		for _i in 8:
			for peer in peers: peer.poll()
			await process_frame
		check_eq(int(target_doc.raw()["temporary_durability"]["stun"]), 1, "duplicate network cast cannot refill shield")
		campaign.set_campaign_optional_rule("dazed", true)
		campaign.set_campaign_supplement("dataware", true)
		host.send_roster()
		check_true(await pump_until(func(): return bool(target_doc.raw()["optional_rules"]["dazed"]) and rules.supplement_enabled(target_doc.raw(), "dataware")), "live table rule and supplement changes reach players")
		# Party-wide AP award broadcasts EVERY seat's event so ALL players receive their AP!
		var host_session := GmHostSession.new(campaign, null, rules)
		host_session._transport = host
		host_session._hosting = true
		var ap_events := campaign.award_table_ap(3, "Survived the ambush")
		host_session.broadcast_events(ap_events)
		check_true(
			await pump_until(func():
				return int(caster_doc.raw().get("achievement_points", 0)) == 3 and int(target_doc.raw().get("achievement_points", 0)) == 3),
			"party-wide AP award reaches EVERY connected player over ENet"
		)
		host_session._transport = null
		host_session._hosting = false
		caster_table.leave()
		target_table.leave()
	for peer in peers: peer.leave()
	peers.clear()
