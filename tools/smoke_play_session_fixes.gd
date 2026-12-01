extends "res://tools/test_harness.gd"

class ScriptedRouter extends UiRouter:
	var cancel_tray := false
	var success := true
	func push(scene: PackedScene, props: Dictionary = {}, _presentation: int = Presentation.AUTO) -> Variant:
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
	await runner.run(doc, rules.fx.get_specialty_skill("Sleep of Morpheus"))
	check_eq(rules.fx.energy_used(doc.raw()), 1, "Morpheus spends one FX")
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
	await _network_effects()
	finish()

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
		host.send_roster()
		check_true(await pump_until(func(): return bool(target_doc.raw()["optional_rules"]["dazed"])), "live table rule change reaches players")
		caster_table.leave()
		target_table.leave()
	for peer in peers: peer.leave()
	peers.clear()
