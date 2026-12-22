extends "res://tools/test_harness.gd"
##
## Verification suite for Companions / Minions / Familiars (subcharacters),
## Druidism summoning helpers, undead combat traits, and ActionRound companion
## encounter ownership & round transitions.
##

const RulesScript := preload("res://scripts/alternity_rules.gd")
const CharacterDocScript := preload("res://scripts/core/character_doc.gd")

var _rules: AlternityRules


func _init() -> void:
	begin("companions and druidism summoning")
	_rules = RulesScript.new()
	_rules.load_core_data()

	_test_template_catalog()
	_test_zombie_durability_scaling_and_pools()
	_test_undead_vs_living_traits()
	_test_druidism_summoning_helpers()
	_test_action_round_companion_integration()

	finish()


func _hero() -> Dictionary:
	var c: Dictionary = _rules.default_character()
	c["hero_name"] = "Malakor"
	_rules.ensure_character_shape(c)
	_rules.fx.set_fx_talent(c, true)
	_rules.fx.set_energy_pool(c, 10)
	return c


func _test_template_catalog() -> void:
	var all_templates: Array = _rules.companions.get_templates()
	check_eq(all_templates.size(), 19, "All 19 manual companion templates loaded")

	var zombie_templates: Array = _rules.companions.get_templates("Animate dead")
	check_eq(zombie_templates.size(), 8, "Animate dead has 8 templates (5 species + dog/cat-monkey/rat)")

	var earth_templates: Array = _rules.companions.get_templates("Child of the earth mother")
	check_eq(earth_templates.size(), 1, "Child of the earth mother has Earth Elemental template")
	var ee: Dictionary = earth_templates[0]
	check_eq(AlternityNum.as_int(ee.get("durability", {}).get("stun", 0)), 16, "Earth Elemental Stun = 16 (Beyond Science p. 78)")
	check_eq(AlternityNum.as_int(ee.get("durability", {}).get("mortal", 0)), 8, "Earth Elemental Mortal = 8")
	check_true(bool(ee.get("traits", {}).get("immune_mental", false)), "Earth Elemental is immune to mental effects")

	var beast_templates: Array = _rules.companions.get_templates("Kinship of beasts")
	check_eq(beast_templates.size(), 5, "Kinship of beasts has 5 animal templates (including boar/pig)")

	var familiar_templates: Array = _rules.companions.get_templates("Familiar")
	check_eq(familiar_templates.size(), 5, "Familiar catalog has all 5 Beyond Science p. 86 species")


func _test_zombie_durability_scaling_and_pools() -> void:
	var hero := _hero()
	_rules.fx.add_fx_skill(hero, "Necromancy")
	hero["fx"]["selected_skills"]["Animate dead"] = 2

	# Rank 2: +0 durability bonus, 2 slots max
	var z1: Dictionary = _rules.companions.add_from_template(hero, "zombie_human", {"duration": "1 week", "commands": "Guard"})
	check_eq(AlternityNum.as_int(z1.get("durability", {}).get("stun", 0)), 14, "Rank 2 Human Zombie Stun = 14")
	check_eq(AlternityNum.as_int(z1.get("durability", {}).get("mortal", 0)), 7, "Rank 2 Human Zombie Mortal = 7")
	check_eq(String(z1.get("dismiss_label", "")), "Remove / Destroy", "Zombie uses Remove / Destroy label, not Dismiss")

	# Add 2 medium zombie dogs = 1.0 slot -> total 2.0 / 2.0 (fits!)
	var cap_dogs := _rules.companions.check_pool_capacity(hero, "zombie_dog", 2)
	check_true(bool(cap_dogs.get("within_limit", false)), "1 human + 2 dogs fits in 2 Animate dead slots")
	_rules.companions.add_from_template(hero, "zombie_dog", {"count": 2})

	# Adding another rat puts it over 2.0 -> warns (not hard-blocked!)
	var cap_over := _rules.companions.check_pool_capacity(hero, "zombie_rat", 1)
	check_false(bool(cap_over.get("within_limit", true)), "Exceeding Animate dead rank warns")
	check_true(not String(cap_over.get("warning", "")).is_empty(), "Warning text provided for override")

	# Adding an Earth Elemental or Boar must NOT consume Animate dead slots!
	_rules.companions.add_from_template(hero, "earth_elemental", {"duration": "30 minutes"})
	_rules.companions.add_from_template(hero, "animal_boar_pig", {"duration": "10 minutes"})
	var pool := _rules.companions.pool_usage(hero, "animate_dead")
	check_eq(AlternityNum.as_float(pool.get("used", -1.0)), 2.0, "Non-zombie companions do not eat into Animate dead slots")
	check_false(bool(pool.get("over_limit", true)), "Animate dead pool stays at 2.0 / 2")

	# Rank 6 (+1) and Rank 12 (+2) More Durable Zombies ⊗
	hero["fx"]["selected_skills"]["Animate dead"] = 6
	var z6: Dictionary = _rules.companions.create_from_template(hero, "zombie_weren")
	check_eq(AlternityNum.as_int(z6.get("durability", {}).get("stun", 0)), 16, "Rank 6 Weren Zombie Stun = 15 + 1 = 16")
	check_eq(AlternityNum.as_int(z6.get("durability", {}).get("mortal", 0)), 9, "Rank 6 Weren Zombie Mortal = 8 + 1 = 9")

	hero["fx"]["selected_skills"]["Animate dead"] = 12
	var z12: Dictionary = _rules.companions.create_from_template(hero, "zombie_human")
	check_eq(AlternityNum.as_int(z12.get("durability", {}).get("stun", 0)), 16, "Rank 12 Human Zombie Stun = 14 + 2 = 16")
	check_eq(AlternityNum.as_int(z12.get("durability", {}).get("mortal", 0)), 9, "Rank 12 Human Zombie Mortal = 7 + 2 = 9")


func _test_undead_vs_living_traits() -> void:
	var hero := _hero()
	_rules.fx.add_fx_skill(hero, "Necromancy")
	hero["fx"]["selected_skills"]["Animate dead"] = 3

	var z: Dictionary = _rules.companions.add_from_template(hero, "zombie_human")
	var zid := String(z.get("id", ""))

	# Mark full Stun and full Wound and 6/7 Mortal on zombie: NEVER dazed, NOT down!
	_rules.companions.set_companion_damage(hero, zid, "stun", 14)
	_rules.companions.set_companion_damage(hero, zid, "wound", 14)
	_rules.companions.set_companion_damage(hero, zid, "mortal", 6)
	var live_z: Dictionary = _rules.companions.find_companion(hero, zid)
	check_eq(_rules.companions.companion_dazed_penalty(live_z), 0, "Zombie is never dazed by stun/wound/mortal damage")
	check_false(_rules.companions.companion_is_down(live_z), "Zombie fights on with 1 mortal point left")

	# Round-start stun clear
	var cleared: Array = _rules.companions.clear_round_stun(hero)
	check_eq(cleared.size(), 1, "clear_round_stun clears stun on active zombie")
	check_eq(AlternityNum.as_int(_rules.companions.find_companion(hero, zid).get("damage", {}).get("stun", -1)), 0, "Zombie stun is now 0")

	# At 7/7 Mortal, zombie is Destroyed
	_rules.companions.set_companion_damage(hero, zid, "mortal", 7)
	check_true(_rules.companions.companion_is_down(_rules.companions.find_companion(hero, zid)), "Zombie is down at 0 mortal left")
	check_eq(_rules.companions.companion_condition(_rules.companions.find_companion(hero, zid)), "Destroyed", "Zombie condition reports Destroyed")

	# Living companion (Boar/Pig) IS dazed and drops on full Stun
	var pig: Dictionary = _rules.companions.add_from_template(hero, "animal_boar_pig")
	var pid := String(pig.get("id", ""))
	_rules.companions.set_companion_damage(hero, pid, "stun", 8)
	check_eq(_rules.companions.companion_dazed_penalty(_rules.companions.find_companion(hero, pid)), 1, "Boar/Pig is dazed past half stun")
	_rules.companions.set_companion_damage(hero, pid, "stun", 13)
	check_true(_rules.companions.companion_is_down(_rules.companions.find_companion(hero, pid)), "Boar/Pig drops when Stun fills")


func _test_druidism_summoning_helpers() -> void:
	var hero := _hero()
	_rules.fx.add_fx_skill(hero, "Druidism")
	hero["fx"]["selected_skills"]["Kinship of beasts"] = 1

	check_eq(_rules.fx.kinship_of_beasts_duration_minutes(hero), 10, "Kinship rank 1 duration = 10 min")
	hero["fx"]["selected_skills"]["Kinship of beasts"] = 3
	check_eq(_rules.fx.kinship_of_beasts_duration_minutes(hero), 20, "Kinship rank 3 duration = 20 min")
	hero["fx"]["selected_skills"]["Kinship of beasts"] = 6
	check_eq(_rules.fx.kinship_of_beasts_duration_minutes(hero), 30, "Kinship rank 6 duration = 30 min")
	hero["fx"]["selected_skills"]["Kinship of beasts"] = 9
	check_eq(_rules.fx.kinship_of_beasts_duration_minutes(hero), 40, "Kinship rank 9 duration = 40 min")

	hero["fx"]["selected_skills"]["Kinship of beasts"] = 4
	check_eq(AlternityNum.as_int(_rules.fx.kinship_of_beasts_limits(hero).get("multiplier", 0)), 2, "Kinship rank 4 doubles animal counts")
	hero["fx"]["selected_skills"]["Kinship of beasts"] = 8
	check_eq(AlternityNum.as_int(_rules.fx.kinship_of_beasts_limits(hero).get("multiplier", 0)), 4, "Kinship rank 8 quadruples animal counts")

	check_eq(_rules.fx.child_of_earth_duration("Ordinary", 0), "20 minutes", "Earth Elemental Ordinary = 20 min")
	check_eq(_rules.fx.child_of_earth_duration("Good", 0), "30 minutes", "Earth Elemental Good = 30 min")
	check_eq(_rules.fx.child_of_earth_duration("Amazing", 1), "60 minutes", "Earth Elemental Amazing +1 extra FX (+50%) = 60 min")
	check_eq(AlternityNum.as_int(_rules.fx.child_of_earth_cast_modifiers({"stone_material": "worked"}).get("step", -1)), 1, "Worked stone = +1")
	check_eq(AlternityNum.as_int(_rules.fx.child_of_earth_cast_modifiers({"stone_material": "manufactured"}).get("step", -1)), 2, "Manufactured stone = +2")


func _test_action_round_companion_integration() -> void:
	var hero := _hero()
	var doc := CharacterDocScript.new(_rules, hero)
	var z: Dictionary = doc.apply([CharacterDocScript.COMPANIONS], func(c):
		return _rules.companions.add_from_template(c, "zombie_human", {"name": "Shambler"}))
	var zid := String(z.get("id", ""))

	# Companions travel inside CharacterSnapshot automatically
	var snap: Dictionary = CharacterSnapshot.of_doc(doc)
	var snap_comps: Array = _rules.companions.companions_for(CharacterSnapshot.character_of(snap), true)
	check_eq(snap_comps.size(), 1, "Active companion travels inside CharacterSnapshot")

	# ActionRound ownership & persistence across next_round()
	var fight := ActionRound.new(1)
	fight.add_combatant("p1", "Malakor", 2, ActionRound.KIND_PLAYER)
	fight.add_combatant("p1::" + zid, "Shambler (Malakor)", 2, ActionRound.KIND_COMPANION, "p1", zid)
	fight.add_combatant("p2", "Other Hero", 2, ActionRound.KIND_PLAYER)

	check_true(fight.is_controlled_by("p1", "p1"), "Player controls self")
	check_true(fight.is_controlled_by("p1::" + zid, "p1"), "Player controls own companion")
	check_false(fight.is_controlled_by("p1::" + zid, "p2"), "Other player cannot control p1's companion")
	check_eq(fight.combatants_controlled_by("p1").size(), 2, "p1 controls self + companion")

	# Round 2 carries owner_player_id & companion_id forward
	var r2 := fight.next_round()
	check_true(r2.is_controlled_by("p1::" + zid, "p1"), "Companion ownership survives next_round()")
	check_eq(String(r2.combatant("p1::" + zid).get("companion_id", "")), zid, "companion_id survives next_round()")
