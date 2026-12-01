class_name AttackResolutionRunner
extends RefCounted
##
## Unified incoming attack resolution: armor-layer soak rolls, damage
## application, Amazing-hit Stamina-endurance knockout check, and reporting.
##
## Replaces three slightly diverged copies in CharacterSheetScreen, TabTable,
## and GmScreen so players (from banner or Table tab) and GM-owned NPCs all
## follow the exact same rules path.
##


## Resolve `attack` against `doc` through `table` and `checks`.
##
## Returns {completed, absorbed, outcome, down}. `completed` is false when the
## roller walked away from an armor roll, leaving the attack unresolved.
static func resolve(
	attack: CombatAttack,
	doc: CharacterDoc,
	table: TableSession,
	rules: AlternityRules,
	checks: CheckRunner
) -> Dictionary:
	if attack == null or doc == null or table == null or rules == null or checks == null:
		return {"completed": false, "absorbed": 0, "outcome": {}, "down": false}

	attack.details["armor_rolls"] = []
	var absorbed := 0
	if attack.hits():
		for layer in rules.combat.armor_layers(doc.raw(), attack.impact_type):
			var rolled: int = await checks.roll_notation(
				String(layer.get("notation", "")),
				"%s absorbs" % String(layer.get("name", "Armor"))
			)
			# Walking away from the tray is not an answer; leave the attack queued.
			if rolled < 0:
				return {"completed": false, "absorbed": 0, "outcome": {}, "down": false}
			# Layers do not add up: every layer is rolled, and the highest answers.
			attack.details["armor_rolls"].append(checks.last_notation.duplicate(true))
			absorbed = maxi(absorbed, rolled)

	var knockout: Dictionary = table.knockout_check_for(attack)
	var outcome: Dictionary = table.apply_attack(attack, absorbed)

	var down := false
	if bool(knockout.get("required", false)) and not bool(outcome.get("negated", false)):
		var skill_id := AlternityNum.as_int(knockout.get("skill_id", -1), -1)
		var skill: Dictionary = rules.get_skill_by_id(skill_id)
		if not skill.is_empty():
			var check := SkillCheck.call_for(
				rules.skill_label(skill),
				0,
				String(knockout.get("reason", "")),
				skill_id
			)
			var rolled = await checks.run_called(check, doc, skill)
			if rolled != null:
				if not checks.last_check.is_empty():
					attack.details["knockout_check"] = checks.last_check.duplicate(true)
				else:
					attack.details["knockout_check"] = (rolled as SkillCheck).to_dict()
				down = not (rolled as SkillCheck).is_success()
				if down:
					outcome["knocked_out"] = true
					outcome["endurance_failed"] = true

	table.report_attack(attack, absorbed, outcome, down)
	return {"completed": true, "absorbed": absorbed, "outcome": outcome, "down": down}
