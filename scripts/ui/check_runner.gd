class_name CheckRunner
extends RefCounted
##
## Runs an action check from "I want to try this" to a settled result.
##
## The flow crosses a screen, a network round trip and a physics simulation, and
## none of those three should have to know about the other two. A skill row wants
## to say "roll this"; the GM screen wants to say "here is the step"; the tray
## wants two dice and a target number. This is what joins them.
##
## Three paths, one ending:
##
##   at a table     request -> wait for the GM's step -> tray -> broadcast
##   GM called it   the step is already set -> tray -> broadcast
##   no table       the player sets the step themselves -> tray -> local only
##
## The no-table path is not a degraded mode. Every other part of this feature was
## built to work on one device first, and a player rolling against their own
## sheet in solo prep is an ordinary thing to do.
##

## A check the GM called for, which nobody on this device asked for.
##
## Raised rather than handled here: whether an unprompted check interrupts the
## player is a screen's decision, not this object's.
signal check_arrived(check: SkillCheck)

const TRAY_ROUTE := preload("res://scenes/ui/routes/dice_tray_route.tscn")
const CHECK_STEP_ROUTE := preload("res://scenes/ui/routes/check_step_route.tscn")
const CHECK_WAITING_ROUTE := preload("res://scenes/ui/routes/check_waiting_route.tscn")
const BACKFIRE_ROUTE := preload("res://scenes/ui/routes/necromancy_backfire_route.tscn")
const LIFE_BATTERY_ROUTE := preload("res://scenes/ui/routes/life_battery_route.tscn")
const COMPANION_ADD_ROUTE := preload("res://scenes/ui/routes/companion_add_route.tscn")
const THROW_SETUP_ROUTE := preload("res://scenes/ui/routes/throw_setup_route.tscn")
const THROW_RESULT_ROUTE := preload("res://scenes/ui/routes/throw_result_route.tscn")
const TRACK_SETUP_ROUTE := preload("res://scenes/ui/routes/track_setup_route.tscn")
const TRACK_RESULT_ROUTE := preload("res://scenes/ui/routes/track_result_route.tscn")

var last_notation: Dictionary = {}
var last_check: Dictionary = {}

var _rules: AlternityRules
var _router: UiRouter
var _palette: ThemePalette

## The table, when there is one. Null means solo, which is a supported way to
## play rather than an error.
var _transport: EnetTransport
var _table: TableSession

## Rulings that arrived, keyed by check id, so a reply is matched to its request
## rather than to whatever was asked most recently.
var _rulings: Dictionary = {}
var _pending_requests: Dictionary = {}
var _listening: bool = false


func _init(rules: AlternityRules, router: UiRouter, palette: ThemePalette) -> void:
	_rules = rules
	_router = router
	_palette = palette


## Keep future check routes aligned with the active app theme.
##
## The runner outlives screen rebuilds, so the palette it received at startup
## otherwise becomes stale after ThemeService switches themes.
func use_palette(palette: ThemePalette) -> void:
	_palette = palette if palette != null else ThemePalette.new()


## Point the runner at a table, or at nothing.
func use_transport(transport: EnetTransport) -> void:
	if _transport != null and _listening and is_instance_valid(_transport):
		if _transport.check_ruled.is_connected(_on_check_ruled):
			_transport.check_ruled.disconnect(_on_check_ruled)
	_transport = transport
	if _transport == null:
		_table = null
	_listening = false
	_rulings.clear()
	_pending_requests.clear()
	if _transport != null:
		_transport.check_ruled.connect(_on_check_ruled)
		_listening = true


func use_table(table_session: TableSession) -> void:
	_table = table_session


func has_table() -> bool:
	return _transport != null and _transport.is_connected_to_table()


# --- Starting a check ------------------------------------------------------

## Roll `skill` for the character in `doc`.
##
## Returns the resolved SkillCheck, or null if the person backed out. The caller
## does not need to know which of the three paths was taken.
func run(doc: CharacterDoc, skill: Dictionary, target_id: String = "", label_override: String = "", preselected_weapon_id: String = ""):
	if doc == null or _rules == null:
		return null

	var score: Dictionary = _rules.skill_score(doc.raw(), skill)
	if not bool(score.get("usable", false)):
		# A skill this hero cannot attempt is not a check. Say so rather than
		# throwing dice against a score of zero.
		await _explain_unusable(skill, score)
		return null

	# Interactive Athletics–throw flow (PHB pp. 57, 67; GMG pp. 46-47):
	# Object/Weapon -> Aiming Point -> STR Distance/Band -> Situational Modifiers.
	var throw_plan: Dictionary = {}
	if _is_throw_skill(skill) and _router != null:
		var chosen_throw = await _prompt_throw_setup(doc, target_id, preselected_weapon_id)
		if not (chosen_throw is Dictionary):
			return null
		throw_plan = chosen_throw
		var t_step := AlternityNum.as_int(throw_plan.get("step_delta", 0))
		var t_bd: Array = throw_plan.get("step_breakdown", [])
		if t_step != 0 or not t_bd.is_empty():
			score = score.duplicate(true)
			score["step"] = AlternityNum.as_int(score.get("step", 0)) + t_step
			var merged_tbd: Array = score.get("step_breakdown", []).duplicate(true)
			for entry in t_bd:
				merged_tbd.append(entry)
			score["step_breakdown"] = merged_tbd
			score["die"] = _rules.action_step_die(AlternityNum.as_int(score.get("step", 0)))

	# Interactive Investigate–track flow (PHB pp. 93–94; GMG p. 79):
	# Mode (Follow/Obscure) -> Pace & half movement -> Related Skill Synergy -> Terrain/Failures.
	var track_plan: Dictionary = {}
	if _is_track_skill(skill) and _router != null:
		var chosen_track = await _prompt_track_setup(doc)
		if not (chosen_track is Dictionary):
			return null
		track_plan = chosen_track
		if bool(track_plan.get("reset_failures", false)):
			doc.apply([CharacterDoc.SKILLS], func(c): c["track_attempt_failures"] = 0)
		var tr_step := AlternityNum.as_int(track_plan.get("step_delta", 0))
		var tr_bd: Array = track_plan.get("step_breakdown", [])
		if tr_step != 0 or not tr_bd.is_empty():
			score = score.duplicate(true)
			score["step"] = AlternityNum.as_int(score.get("step", 0)) + tr_step
			var merged_trbd: Array = score.get("step_breakdown", []).duplicate(true)
			for entry in tr_bd:
				merged_trbd.append(entry)
			score["step_breakdown"] = merged_trbd
			score["die"] = _rules.action_step_die(AlternityNum.as_int(score.get("step", 0)))

	# Confirm FX cast options (recipients, track, extra FX, situational modifiers)
	# BEFORE requesting a GM difficulty ruling so a cancelled cast never wastes the GM's time.
	var casting: Dictionary = {}
	if _needs_fx_cast_route(doc, skill):
		var chosen = await _prompt_fx_cast(doc, skill, target_id)
		if not (chosen is Dictionary):
			return null
		casting = chosen
		var cast_step := AlternityNum.as_int(casting.get("cast_step", 0))
		var cast_bd: Array = casting.get("cast_step_breakdown", [])
		if cast_step != 0 or not cast_bd.is_empty():
			score = score.duplicate(true)
			score["step"] = AlternityNum.as_int(score.get("step", 0)) + cast_step
			var merged_bd: Array = score.get("step_breakdown", []).duplicate(true)
			for entry in cast_bd:
				merged_bd.append(entry)
			score["step_breakdown"] = merged_bd
			score["die"] = _rules.action_step_die(AlternityNum.as_int(score.get("step", 0)))

	var check_label := label_override.strip_edges()
	if check_label.is_empty() and not throw_plan.is_empty():
		var obj_str := String(throw_plan.get("object_name", "Object"))
		var aim_str := String(throw_plan.get("target_name", "")).strip_edges()
		var band_str := String(throw_plan.get("band", "short")).capitalize()
		var dist_val := AlternityNum.as_int(throw_plan.get("distance_m", 0))
		if not aim_str.is_empty():
			check_label = "Throw: %s → %s (%s %dm)" % [obj_str, aim_str, band_str, dist_val]
		else:
			check_label = "Throw: %s (%s %dm)" % [obj_str, band_str, dist_val]
	if check_label.is_empty() and not track_plan.is_empty():
		var t_mode := String(track_plan.get("mode", AlternityRulesTrack.MODE_FOLLOW))
		if t_mode == AlternityRulesTrack.MODE_OBSCURE:
			check_label = "Track: Obscure Trail (Counter-Tracking)"
		else:
			var t_pace := String(track_plan.get("pace", "moderate")).capitalize()
			check_label = "Track: Follow Trail (%s)" % t_pace
	if check_label.is_empty():
		check_label = _rules.skill_label(skill)
	var check := SkillCheck.request(_local_player_id(), skill, score, check_label)
	if not throw_plan.is_empty():
		check.check_context = throw_plan.duplicate(true)
	elif not track_plan.is_empty():
		check.check_context = track_plan.duplicate(true)

	if has_table():
		if not await _await_ruling(check):
			return null
	else:
		# Nobody to ask. The player sets the difficulty themselves, which is the
		# same dial the GM would have used.
		if not await _ask_for_own_step(check, "", _rules.track.terrains_of(doc.raw()) if not track_plan.is_empty() else []):
			return null

	var resolved = await _throw(check, doc, skill, target_id, casting)
	if resolved != null and not throw_plan.is_empty() and _router != null:
		var merged_throw := throw_plan.duplicate(true)
		for k in check.check_context:
			merged_throw[k] = check.check_context[k]
		await _router.push(THROW_RESULT_ROUTE, {
			"palette": _palette,
			"rules": _rules,
			"checks": self,
			"throw_plan": merged_throw,
			"degree": (resolved as SkillCheck).degree(),
		})
	elif resolved != null and not track_plan.is_empty():
		var merged_track := track_plan.duplicate(true)
		for k in check.check_context:
			merged_track[k] = check.check_context[k]
		var deg := (resolved as SkillCheck).degree()
		if String(merged_track.get("mode", AlternityRulesTrack.MODE_FOLLOW)) == AlternityRulesTrack.MODE_FOLLOW:
			var prior_f := AlternityNum.as_int(merged_track.get("prior_failures", 0))
			var outcome := _rules.track.resolve_follow_outcome(deg, prior_f, String(merged_track.get("time_unit", "minutes")))
			var next_f := 0 if bool(outcome.get("permanent", false)) else AlternityNum.as_int(outcome.get("failures", prior_f))
			doc.apply([CharacterDoc.SKILLS], func(c): c["track_attempt_failures"] = next_f)
		if _router != null:
			await _router.push(TRACK_RESULT_ROUTE, {
				"palette": _palette,
				"rules": _rules,
				"track_plan": merged_track,
				"degree": deg,
			})
	return resolved


## Roll a check the GM asked for. `check` arrives with its step already set.
func run_called(check: SkillCheck, doc: CharacterDoc, skill: Dictionary, on_settled: Callable = Callable()):
	last_check = {}
	if doc == null or check == null:
		return null
	var score: Dictionary = _rules.skill_score(doc.raw(), skill)
	if not bool(score.get("usable", false)):
		await _explain_unusable(skill, score)
		return null
	var casting: Dictionary = {}
	if _needs_fx_cast_route(doc, skill):
		var chosen = await _prompt_fx_cast(doc, skill)
		if not (chosen is Dictionary):
			return null
		casting = chosen
		var cast_step := AlternityNum.as_int(casting.get("cast_step", 0))
		var cast_bd: Array = casting.get("cast_step_breakdown", [])
		if cast_step != 0 or not cast_bd.is_empty():
			score = score.duplicate(true)
			score["step"] = AlternityNum.as_int(score.get("step", 0)) + cast_step
			var merged_bd: Array = score.get("step_breakdown", []).duplicate(true)
			for entry in cast_bd:
				merged_bd.append(entry)
			score["step_breakdown"] = merged_bd
			score["die"] = _rules.action_step_die(AlternityNum.as_int(score.get("step", 0)))
	if _is_track_skill(skill):
		var tr_adj: Dictionary = _rules.track.training_adjustment(doc.raw())
		var tr_delta := AlternityNum.as_int(tr_adj.get("step_delta", 0))
		if tr_delta != 0:
			score = score.duplicate(true)
			score["step"] = AlternityNum.as_int(score.get("step", 0)) + tr_delta
			var merged_tbd: Array = score.get("step_breakdown", []).duplicate(true)
			merged_tbd.append({
				"source": String(tr_adj.get("source", "Track Base")),
				"step": tr_delta,
				"detail": String(tr_adj.get("detail", "")),
			})
			score["step_breakdown"] = merged_tbd
			score["die"] = _rules.action_step_die(AlternityNum.as_int(score.get("step", 0)))
	check.accept(score)
	var resolved = await _throw(check, doc, skill, "", casting, on_settled)
	if resolved != null and _is_track_skill(skill):
		var called_plan := check.check_context.duplicate(true)
		if not called_plan.has("mode"):
			called_plan["mode"] = AlternityRulesTrack.MODE_FOLLOW
		if not called_plan.has("prior_failures"):
			called_plan["prior_failures"] = AlternityNum.as_int(doc.raw().get("track_attempt_failures", 0))
		if not called_plan.has("time_unit"):
			called_plan["time_unit"] = "minutes"
		var deg := (resolved as SkillCheck).degree()
		if String(called_plan.get("mode", AlternityRulesTrack.MODE_FOLLOW)) == AlternityRulesTrack.MODE_FOLLOW:
			var prior_f := AlternityNum.as_int(called_plan.get("prior_failures", 0))
			var outcome := _rules.track.resolve_follow_outcome(deg, prior_f, String(called_plan.get("time_unit", "minutes")))
			var next_f := 0 if bool(outcome.get("permanent", false)) else AlternityNum.as_int(outcome.get("failures", prior_f))
			doc.apply([CharacterDoc.SKILLS], func(c): c["track_attempt_failures"] = next_f)
		if _router != null:
			await _router.push(TRACK_RESULT_ROUTE, {
				"palette": _palette,
				"rules": _rules,
				"track_plan": called_plan,
				"degree": deg,
			})
	return resolved


# --- The three paths -------------------------------------------------------

## Ask the GM, and wait. Returns false if the person gave up waiting.
## Roll this character's action check for a round of combat.
##
## An action check is an ordinary check with two differences: it is rolled
## against the character's own action check score rather than a skill, and there
## is nothing to ask the GM -- the difficulty of acting is whatever the character
## carries. So it skips the ruling round trip and goes straight to the tray.
##
## Returns the settled SkillCheck, or null if the throw was abandoned. The caller
## reads `degree()` for the phase and `ordinary` for the score that orders it.
func run_action_check(doc: CharacterDoc, on_settled: Callable = Callable()):
	if doc == null or _rules == null:
		return null
	var score: Dictionary = _rules.action_check(doc.raw())

	var check := SkillCheck.new(_local_player_id(), SkillCheck.ORIGIN_GM)
	check.skill_label = "Action check"
	check.ordinary = AlternityNum.as_int(score.get("ordinary", 0))
	check.good = AlternityNum.as_int(score.get("good", 0))
	check.amazing = AlternityNum.as_int(score.get("amazing", 0))
	# Everything the character brings to acting quickly -- species, cybertech,
	# armor, and how hurt they are -- is already netted into this by the rules.
	check.player_step = AlternityNum.as_int(score.get("step", 0))
	check.step_breakdown = score.get("step_breakdown", []).duplicate(true)

	if not check.is_rollable():
		return null
	return await _throw(check, doc, {}, "", {}, on_settled)


## Roll this character's requisition check for equipment in Dark*Matter.
##
## Rolled against Administration-bureaucracy (or Will feat check if untrained),
## with step modifiers for availability, urgency, and necessity.
func run_requisition_check(doc: CharacterDoc, options: Dictionary = {}):
	if doc == null or _rules == null:
		return null
	var score: Dictionary = _rules.requisition_check_score(doc.raw(), options)

	var check := SkillCheck.new(_local_player_id(), SkillCheck.ORIGIN_GM)
	check.skill_id = AlternityRulesConstants.REQUISITION_SKILL_ID
	check.skill_label = "Requisition check"
	check.ordinary = AlternityNum.as_int(score.get("ordinary", 10))
	check.good = AlternityNum.as_int(score.get("good", 5))
	check.amazing = AlternityNum.as_int(score.get("amazing", 2))
	check.player_step = AlternityNum.as_int(score.get("step", 0))
	check.step_breakdown = score.get("step_breakdown", []).duplicate(true)

	if not check.is_rollable():
		return null
	return await _throw(check, doc)



## Throw a piece of dice notation on the tray and hand back the total.
##
## Not a check: armor and damage are numbers, with no score to beat and no degree
## to read, so there is nothing to ask the GM and nothing to broadcast.
##
## Returns -1 when the throw was abandoned, which a caller must not read as a
## zero -- rolling no armor at all and walking away from the tray are different
## answers.
func roll_notation(notation: String, label: String) -> int:
	last_notation = {}
	if _router == null:
		return -1
	var term := DiceNotation.parse(notation)
	if not bool(term.get("ok", false)):
		return -1
	var outcome = await _router.push(TRAY_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"terms": [term],
		"label": label,
	})
	if typeof(outcome) != TYPE_DICTIONARY or not outcome.has("total"):
		return -1
	last_notation = outcome.duplicate(true)
	last_notation["label"] = label
	return AlternityNum.as_int(outcome.get("total", 0))


func _await_ruling(check: SkillCheck) -> bool:
	_pending_requests[check.check_id] = true
	_transport.request_check(check.to_dict())

	var waiting_route: RouteScene = null
	var cancel_box: Array[bool] = [false]

	if _router != null:
		waiting_route = _router.present_modal(CHECK_WAITING_ROUTE, {
			"palette": _palette,
			"check": check.to_dict(),
			"title": "Waiting for GM...",
		}, UiRouter.Presentation.DIALOG)
		if waiting_route != null:
			if waiting_route.has_signal("request_cancelled"):
				waiting_route.connect("request_cancelled", func(): cancel_box[0] = true)
			waiting_route.closed.connect(func(_result):
				if not _rulings.has(check.check_id):
					cancel_box[0] = true)

	var tree := Engine.get_main_loop() as SceneTree
	var ruling_received: SkillCheck = null

	# Wait patiently until the GM sets steps (or refuses), or the player cancels
	# or leaves the table. Never auto-timeout and bypass the GM's difficulty step.
	while true:
		if cancel_box[0]:
			break

		if _rulings.has(check.check_id):
			ruling_received = _rulings[check.check_id]
			_rulings.erase(check.check_id)
			break

		if _transport == null or not is_instance_valid(_transport) or not _pending_requests.has(check.check_id):
			cancel_box[0] = true
			break

		if waiting_route != null and not is_instance_valid(waiting_route):
			cancel_box[0] = true
			break

		if tree == null:
			break
		await tree.process_frame

	_pending_requests.erase(check.check_id)
	_rulings.erase(check.check_id)

	if waiting_route != null and _router != null:
		_router.dismiss_modal(waiting_route)

	if cancel_box[0] or ruling_received == null:
		return false

	if ruling_received.state == SkillCheck.STATE_CANCELLED:
		return false
	check.gm_step = ruling_received.gm_step
	check.reason = ruling_received.reason
	for k in ruling_received.check_context:
		check.check_context[k] = ruling_received.check_context[k]
	check.state = SkillCheck.STATE_READY
	return true


func _ask_for_own_step(check: SkillCheck, note: String = "", hero_terrains: Array = []) -> bool:
	if _router == null:
		check.rule(0)
		return true
	var props := {
		"palette": _palette,
		"rules": _rules,
		"check": check.to_dict(),
		"note": note,
		"title": "How hard is it?",
		"confirm_text": "Roll",
	}
	if not hero_terrains.is_empty():
		props["hero_terrains"] = hero_terrains
	var chosen = await _router.push(CHECK_STEP_ROUTE, props)
	if typeof(chosen) != TYPE_DICTIONARY:
		return false
	var updates = chosen.get("context_updates", {})
	check.rule(
		AlternityNum.as_int(chosen.get("step", 0)),
		String(chosen.get("reason", "")),
		updates if typeof(updates) == TYPE_DICTIONARY else {}
	)
	return true


func _is_track_skill(skill: Dictionary) -> bool:
	if skill.is_empty():
		return false
	return AlternityNum.as_int(skill.get("id", -1), -1) == AlternityRulesTrack.SKILL_TRACK


func _prompt_track_setup(doc: CharacterDoc) -> Variant:
	if _router == null or doc == null:
		return null
	return await _router.push(TRACK_SETUP_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"character": doc.raw(),
	})


func _is_throw_skill(skill: Dictionary) -> bool:
	if skill.is_empty():
		return false
	return AlternityNum.as_int(skill.get("id", -1), -1) == AlternityRulesCombat.SKILL_THROW


func _throw_target_lists() -> Dictionary:
	var player_targets: Array = []
	var npc_targets: Array = []
	var allow_unnamed := true
	var gm_session = get("session")
	if gm_session is CampaignSession:
		var sess: CampaignSession = gm_session
		allow_unnamed = false
		for seat in sess.public_seats():
			if bool(seat.get("is_gm", false)) or bool(seat.get("is_npc", false)):
				continue
			var hero := String(seat.get("character_name", "")).strip_edges()
			if not hero.is_empty():
				player_targets.append({
					"id": String(seat.get("player_id", "")),
					"name": hero,
					"subtitle": String(seat.get("player_name", "")),
				})
		for nid in sess.npcs:
			npc_targets.append({
				"id": String(nid),
				"name": String(sess.npcs[nid].get("hero_name", "NPC")),
				"subtitle": "Campaign NPC",
			})
	elif has_table():
		for seat in _transport.table_seats():
			if bool(seat.get("is_gm", false)) or bool(seat.get("is_npc", false)):
				continue
			var hero := String(seat.get("character_name", "")).strip_edges()
			if not hero.is_empty():
				player_targets.append({
					"id": String(seat.get("player_id", "")),
					"name": hero,
					"subtitle": String(seat.get("player_name", "")),
				})
		for kn in _transport.known_npcs():
			if typeof(kn) != TYPE_DICTIONARY:
				continue
			npc_targets.append({
				"id": String(kn.get("npc_id", "")),
				"name": String(kn.get("name", "NPC")),
				"subtitle": "Known NPC",
			})
	return {
		"player_targets": player_targets,
		"npc_targets": npc_targets,
		"allow_unnamed_npc": allow_unnamed,
	}


func _prompt_throw_setup(doc: CharacterDoc, target_id: String = "", weapon_id: String = ""):
	if _router == null:
		return null
	var lists := _throw_target_lists()
	return await _router.push(THROW_SETUP_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"character": doc.raw(),
		"weapon_id": weapon_id,
		"target_id": target_id,
		"player_targets": lists["player_targets"],
		"npc_targets": lists["npc_targets"],
		"allow_unnamed_npc": lists["allow_unnamed_npc"],
	})


func _needs_fx_cast_route(doc: CharacterDoc, skill: Dictionary) -> bool:
	if doc == null or _rules == null or skill.is_empty():
		return false
	var fx_name := String(skill.get("name", ""))
	return _rules.is_fx_skill(skill) and not _rules.fx.get_specialty_skill(fx_name).is_empty()


func _fx_cast_targets(doc: CharacterDoc) -> Array:
	var my_id := _local_player_id()
	var targets: Array = [{"id": my_id, "name": doc.get_hero_name() + " (you)"}]
	var seen: Dictionary = {my_id: true}
	if has_table():
		for seat in _transport.table_seats():
			if bool(seat.get("is_npc", false)):
				continue
			var id := String(seat.get("player_id", ""))
			var hero := String(seat.get("character_name", ""))
			if not id.is_empty() and not seen.has(id) and not hero.is_empty():
				seen[id] = true
				targets.append({"id": id, "name": hero})
		for kn in _transport.known_npcs():
			if typeof(kn) != TYPE_DICTIONARY:
				continue
			var kid := String(kn.get("npc_id", ""))
			if kid.is_empty() or seen.has(kid):
				continue
			seen[kid] = true
			targets.append({"id": kid, "name": String(kn.get("name", "NPC")) + " (Known NPC)"})
	return targets


func _prompt_fx_cast(doc: CharacterDoc, skill: Dictionary, target_id: String = ""):
	if _router == null:
		return null
	var targets := _fx_cast_targets(doc)
	return await _router.push(preload("res://scenes/ui/routes/fx_cast_route.tscn"), {
		"palette": _palette,
		"rules": _rules,
		"character": doc.raw(),
		"skill": skill,
		"targets": targets,
		"target_id": _local_player_id() if target_id.is_empty() else target_id,
	})


func _throw(check: SkillCheck, doc: CharacterDoc, skill: Dictionary = {}, target_id: String = "", preselected_casting: Dictionary = {}, on_settled: Callable = Callable()):
	if _router == null:
		return null
	var casting: Dictionary = preselected_casting
	var payment: Dictionary = {}
	var fx_name := String(skill.get("name", ""))
	if _needs_fx_cast_route(doc, skill):
		if casting.is_empty():
			var selected = await _prompt_fx_cast(doc, skill, target_id)
			if not (selected is Dictionary):
				return null
			casting = selected
		var battery_id := String(casting.get("life_battery_id", "")).strip_edges()
		if not battery_id.is_empty():
			var paid_battery := await _pay_from_life_battery(doc, fx_name, battery_id, AlternityNum.as_int(casting.get("extra", 0)))
			if not paid_battery:
				return null
		else:
			payment = doc.apply([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character):
				return _rules.fx.pay_activation(character, fx_name, int(casting.get("extra", 0))))
			if not bool(payment.get("ok", false)):
				await _explain_unusable(skill, payment)
				return null

	var committed_box: Array = [false, null]
	var commit_outcome := func(settled_outcome: Dictionary) -> void:
		if committed_box[0]:
			return
		if typeof(settled_outcome) != TYPE_DICTIONARY or not settled_outcome.has("check"):
			return
		committed_box[0] = true
		var resolved_check := SkillCheck.from_dict(settled_outcome["check"])
		committed_box[1] = resolved_check
		last_check = resolved_check.to_dict()
		if settled_outcome.get("control") is Dictionary:
			last_check["control"] = (settled_outcome["control"] as Dictionary).duplicate(true)
		if settled_outcome.get("situation") is Dictionary:
			last_check["situation"] = (settled_outcome["situation"] as Dictionary).duplicate(true)
		_broadcast(resolved_check, settled_outcome, doc)
		if on_settled.is_valid():
			on_settled.call(resolved_check)

	var outcome = await _router.push(TRAY_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"check": check.to_dict(),
		"on_settled": commit_outcome,
	})
	if not committed_box[0]:
		if typeof(outcome) != TYPE_DICTIONARY or not outcome.has("check"):
			if not payment.is_empty():
				doc.apply([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character):
					_rules.fx.refund_activation(character, payment))
			return null
		commit_outcome.call(outcome)

	var resolved: SkillCheck = committed_box[1]
	if resolved == null:
		return null
	if not casting.is_empty():
		var targets: Array = casting.get("targets", [])
		var cost_count := maxi(1, targets.size())
		var self_cost := FxEffects.caster_self_damage(fx_name, cost_count)
		if not self_cost.is_empty() and bool(self_cost.get("on_use", false)):
			doc.apply([CharacterDoc.DAMAGE], func(character):
				FxEffects.apply_caster_self_damage(character, fx_name, cost_count)
				_rules.clamp_trackers(character))
		if resolved.is_success():
			await _apply_cast(doc, skill, resolved, casting)
		elif _rules.is_fx_skill(skill) and _rules.fx.is_necromancy_skill(fx_name) and bool(resolved.result.get("is_critical_failure", false)):
			await run_necromancy_backfire(doc, "Critical Failure (natural 20) on %s! Roll a Personality feat check; failure inflicts Poor Looks, Obsessed, or Phobia (Beyond Science, p. 31)." % fx_name)
	return resolved


func _deliver_fx_buff(doc: CharacterDoc, target_id: String, payload: Dictionary) -> void:
	if has_table():
		_transport.send_buff(target_id, payload)
	else:
		doc.apply([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character): FxEffects.apply(character, payload, _rules))


func _apply_cast(doc: CharacterDoc, skill: Dictionary, check: SkillCheck, casting: Dictionary) -> void:
	var skill_name := String(skill.get("name", ""))
	var rank := _rules.fx.fx_skill_rank(doc.raw(), skill_name)
	var healing_roll: Dictionary = {}
	var track := String(casting.get("track", "wound"))
	var notation := FxEffects.healing_roll_notation(skill_name, rank, track)
	if not notation.is_empty():
		if await roll_notation(notation, "%s healing" % skill_name) < 0:
			return
		healing_roll = last_notation.duplicate(true)
	var targets: Array = casting.get("targets", [])
	var cost_count := maxi(1, targets.size())
	var self_cost := FxEffects.caster_self_damage(skill_name, cost_count)
	if not self_cost.is_empty() and not bool(self_cost.get("on_use", false)):
		doc.apply([CharacterDoc.DAMAGE], func(character):
			FxEffects.apply_caster_self_damage(character, skill_name, cost_count)
			_rules.clamp_trackers(character))
	if FxEffects.can_self_heal(skill_name) and not FxEffects.can_target_ally(skill_name):
		var self_payload := {
			"cast_id": check.check_id,
			"skill_name": skill_name,
			"rank": rank,
			"degree": check.degree(),
			"track": track,
			"healing_roll": healing_roll,
			"caster_name": doc.get_hero_name(),
			"target_name": doc.get_hero_name(),
			"source_player_id": _local_player_id(),
			"target_player_id": _local_player_id(),
			"at": int(Time.get_unix_time_from_system()),
		}
		doc.apply([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character): FxEffects.apply(character, self_payload, _rules))
		return
	for target in targets:
		var payload := {
			"cast_id": check.check_id, "skill_name": skill_name, "rank": rank,
			"degree": check.degree(), "track": track,
			"healing_roll": healing_roll, "caster_name": doc.get_hero_name(),
			"target_name": target.get("name", "Character"), "at": int(Time.get_unix_time_from_system()),
		}
		var id := String(target.get("id", ""))
		payload["source_player_id"] = _local_player_id()
		payload["target_player_id"] = id
		_deliver_fx_buff(doc, id, payload)

	await _post_cast_hooks(doc, skill_name, check, casting)


## Post-success hooks for summoning/animation spells and Steal the Soul.
func _post_cast_hooks(doc: CharacterDoc, skill_name: String, check: SkillCheck, casting: Dictionary) -> void:
	if _router == null or doc == null or _rules == null:
		return
	var lower := skill_name.strip_edges().to_lower()
	var degree := check.degree()
	if lower == "steal the soul":
		var res = await _router.push(LIFE_BATTERY_ROUTE, {
			"palette": _palette,
			"mode": "fill",
			"batteries": _rules.fx.life_batteries(doc.raw()),
		})
		if typeof(res) != TYPE_DICTIONARY:
			return
		var target_bid := String(res.get("battery_id", ""))
		if target_bid.is_empty():
			doc.apply([CharacterDoc.FX], func(c):
				_rules.fx.add_life_battery(
					c,
					String(res.get("label", "")),
					String(res.get("victim_name", "")),
					AlternityNum.as_int(res.get("mortal_points", 1)),
					AlternityNum.as_int(res.get("endurance_score", 10))
				))
		else:
			var fill_res: Dictionary = doc.apply([CharacterDoc.FX], func(c):
				return _rules.fx.fill_life_battery(
					c,
					target_bid,
					String(res.get("victim_name", "")),
					AlternityNum.as_int(res.get("mortal_points", 1)),
					AlternityNum.as_int(res.get("endurance_score", 10))
				))
			if bool(fill_res.get("backfire", false)):
				await run_necromancy_backfire(doc, String(fill_res.get("reason", "")))
		return

	if lower in ["animate dead", "child of the earth mother", "kinship of beasts"]:
		var duration_str := ""
		var subtitle := ""
		if lower == "animate dead":
			duration_str = _rules.fx.animate_dead_duration(degree)
			subtitle = "%s success — Duration: %s (Beyond Science, p. 32)." % [degree, duration_str]
		elif lower == "child of the earth mother":
			var extra_fx := AlternityNum.as_int(casting.get("extra", 0))
			duration_str = _rules.fx.child_of_earth_duration(degree, extra_fx)
			subtitle = "%s success — Duration: %s (Beyond Science, p. 41)." % [degree, duration_str]
		elif lower == "kinship of beasts":
			var mins: int = _rules.fx.kinship_of_beasts_duration_minutes(doc.raw())
			duration_str = "%d minutes" % mins
			subtitle = "%s success — Arrives in d4+1 min; Duration: %s (Beyond Science, pp. 40–41)." % [degree, duration_str]

		var chosen = await _router.push(COMPANION_ADD_ROUTE, {
			"palette": _palette,
			"rules": _rules,
			"character": doc.raw(),
			"source_skill": skill_name,
			"duration": duration_str,
			"title": "Add %s Companion" % skill_name,
			"subtitle": subtitle,
		})
		if typeof(chosen) == TYPE_DICTIONARY and not String(chosen.get("template_id", "")).is_empty():
			doc.apply([CharacterDoc.COMPANIONS], func(c):
				_rules.companions.add_from_template(c, String(chosen["template_id"]), chosen))


## Draw FX energy from a Necromancy Life Battery, rolling the trapped spirit's
## Stamina–endurance check (+d0) on the physical dice tray for each point drawn.
func _pay_from_life_battery(doc: CharacterDoc, skill_name: String, battery_id: String, extra_points: int) -> bool:
	var cost_info: Dictionary = _rules.fx.fx_activation_cost(doc.raw(), skill_name)
	var total_cost := AlternityNum.as_int(cost_info.get("total", 1), 1) + maxi(0, extra_points)
	for _i in range(total_cost):
		var battery := {}
		for b in _rules.fx.life_batteries(doc.raw()):
			if String(b.get("id", "")) == battery_id:
				battery = b
				break
		if battery.is_empty():
			return false
		var end_score := AlternityNum.as_int(battery.get("endurance_score", 10), 10)
		var spirit_name := String(battery.get("victim_name", "Trapped Spirit"))
		if spirit_name.is_empty():
			spirit_name = "Trapped Spirit"
		var end_check := SkillCheck.new(_local_player_id(), SkillCheck.ORIGIN_GM)
		end_check.skill_label = "Life Battery (%s) — Stamina–endurance" % spirit_name
		end_check.ordinary = end_score
		end_check.good = int(floor(end_score / 2.0))
		end_check.amazing = int(floor(end_check.good / 2.0))
		end_check.player_step = 0
		end_check.step_breakdown = [{
			"source": "Life Battery Draw",
			"step": 0,
			"detail": "Trapped spirit must pass a Stamina–endurance check or dissipate (Beyond Science, p. 31).",
		}]
		var end_committed: Array = [false, null]
		var commit_end := func(settled_outcome: Dictionary) -> void:
			if end_committed[0] or typeof(settled_outcome) != TYPE_DICTIONARY or not settled_outcome.has("check"):
				return
			end_committed[0] = true
			var r_end := SkillCheck.from_dict(settled_outcome["check"])
			end_committed[1] = r_end
			_broadcast(r_end, settled_outcome, doc)
		var outcome = await _router.push(TRAY_ROUTE, {
			"palette": _palette,
			"rules": _rules,
			"check": end_check.to_dict(),
			"on_settled": commit_end,
		})
		if not end_committed[0]:
			if typeof(outcome) != TYPE_DICTIONARY or not outcome.has("check"):
				return false
			commit_end.call(outcome)
		var resolved_end: SkillCheck = end_committed[1]
		var draw_res: Dictionary = doc.apply([CharacterDoc.FX], func(c):
			return _rules.fx.draw_from_life_battery(c, battery_id, resolved_end.is_success()))
		if not bool(draw_res.get("ok", false)):
			await _router.push(preload("res://scenes/ui/routes/confirm_route.tscn"), {
				"palette": _palette,
				"title": "Life Battery Empty",
				"message": String(draw_res.get("reason", "The trapped spirit has already dissipated.")),
				"confirm_text": "Understood",
				"cancel_text": "Back",
			})
			return false
		if bool(draw_res.get("dissipated", false)):
			await _router.push(preload("res://scenes/ui/routes/confirm_route.tscn"), {
				"palette": _palette,
				"title": "Spirit Dissipated",
				"message": "1 FX point was drawn, and the spirit in the life battery has now dissipated forever (Beyond Science, p. 31).",
				"confirm_text": "Continue",
				"cancel_text": "Close",
			})
	return true


## Necromancy Critical Failure backfire flow (Beyond Science, p. 31):
## Forces an immediate Personality feat check; failure inflicts Poor Looks,
## Obsessed, or Phobia (stackable).
func run_necromancy_backfire(doc: CharacterDoc, message: String) -> void:
	if _router == null or doc == null or _rules == null:
		return
	var proceed = await _router.push(preload("res://scenes/ui/routes/confirm_route.tscn"), {
		"palette": _palette,
		"title": "Necromancy Critical Failure!",
		"message": message,
		"confirm_text": "Roll Personality feat check",
		"cancel_text": "Skip",
	})
	if not bool(proceed):
		return
	var per_score: Dictionary = _rules.feat_check_score(doc.raw(), "PER")
	var per_check := SkillCheck.new(_local_player_id(), SkillCheck.ORIGIN_GM)
	per_check.skill_label = "Personality feat check (Necromancy Backfire)"
	per_check.ordinary = AlternityNum.as_int(per_score.get("ordinary", 10))
	per_check.good = AlternityNum.as_int(per_score.get("good", 5))
	per_check.amazing = AlternityNum.as_int(per_score.get("amazing", 2))
	per_check.player_step = AlternityNum.as_int(per_score.get("step", 1))
	per_check.step_breakdown = per_score.get("step_breakdown", []).duplicate(true)
	var per_committed: Array = [false, null]
	var commit_per := func(settled_outcome: Dictionary) -> void:
		if per_committed[0] or typeof(settled_outcome) != TYPE_DICTIONARY or not settled_outcome.has("check"):
			return
		per_committed[0] = true
		var r_per := SkillCheck.from_dict(settled_outcome["check"])
		per_committed[1] = r_per
		_broadcast(r_per, settled_outcome, doc)
	var outcome = await _router.push(TRAY_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"check": per_check.to_dict(),
		"on_settled": commit_per,
	})
	if not per_committed[0]:
		if typeof(outcome) != TYPE_DICTIONARY or not outcome.has("check"):
			return
		commit_per.call(outcome)
	var resolved_per: SkillCheck = per_committed[1]
	if resolved_per.is_success():
		return
	var picked = await _router.push(BACKFIRE_ROUTE, {
		"palette": _palette,
		"stacks": _rules.fx.necromancy_flaw_stacks(doc.raw()),
		"reason": "Personality feat check failed (%s). Apply one of the three Necromancy backfire flaws (stackable; Beyond Science, p. 31):" % resolved_per.degree(),
	})
	if typeof(picked) == TYPE_DICTIONARY and not String(picked.get("flaw_id", "")).is_empty():
		doc.apply([CharacterDoc.PERKS_FLAWS, CharacterDoc.FX], func(c):
			_rules.fx.apply_necromancy_backfire_flaw(c, String(picked["flaw_id"])))


# --- Companion Rolls (Dice Tray + Table Broadcast) -------------------------

func run_companion_action_check(doc: CharacterDoc, companion: Dictionary, on_settled: Callable = Callable()):
	if doc == null or _rules == null or companion.is_empty():
		return null
	var score: Dictionary = _rules.companions.companion_action_check(companion)
	var check := SkillCheck.new(_local_player_id(), SkillCheck.ORIGIN_GM)
	check.skill_label = "%s — Action check" % String(companion.get("name", "Companion"))
	check.ordinary = AlternityNum.as_int(score.get("ordinary", 9))
	check.good = AlternityNum.as_int(score.get("good", 4))
	check.amazing = AlternityNum.as_int(score.get("amazing", 2))
	check.player_step = AlternityNum.as_int(score.get("step", 0))
	check.step_breakdown = score.get("step_breakdown", []).duplicate(true)
	if not check.is_rollable():
		return null
	return await _throw_companion(check, doc, companion, on_settled)


func run_companion_attack(doc: CharacterDoc, companion: Dictionary, attack_index: int):
	if doc == null or _rules == null or companion.is_empty():
		return null
	var score: Dictionary = _rules.companions.companion_attack_check(companion, attack_index)
	if score.is_empty():
		return null
	var check := SkillCheck.new(_local_player_id(), SkillCheck.ORIGIN_PLAYER)
	check.skill_label = "%s — %s" % [String(companion.get("name", "Companion")), String(score.get("name", "Attack"))]
	check.ordinary = AlternityNum.as_int(score.get("ordinary", 10))
	check.good = AlternityNum.as_int(score.get("good", 5))
	check.amazing = AlternityNum.as_int(score.get("amazing", 2))
	check.player_step = AlternityNum.as_int(score.get("step", 0))
	check.step_breakdown = score.get("step_breakdown", []).duplicate(true)
	if has_table():
		if not await _await_ruling(check):
			return null
	else:
		if not await _ask_for_own_step(check):
			return null
	return await _throw_companion(check, doc, companion)


func run_companion_skill(doc: CharacterDoc, companion: Dictionary, skill_index: int):
	if doc == null or _rules == null or companion.is_empty():
		return null
	var score: Dictionary = _rules.companions.companion_skill_check(companion, skill_index)
	if score.is_empty():
		return null
	var check := SkillCheck.new(_local_player_id(), SkillCheck.ORIGIN_PLAYER)
	check.skill_label = "%s — %s" % [String(companion.get("name", "Companion")), String(score.get("name", "Skill"))]
	check.ordinary = AlternityNum.as_int(score.get("ordinary", 10))
	check.good = AlternityNum.as_int(score.get("good", 5))
	check.amazing = AlternityNum.as_int(score.get("amazing", 2))
	check.player_step = AlternityNum.as_int(score.get("step", 0))
	check.step_breakdown = score.get("step_breakdown", []).duplicate(true)
	if has_table():
		if not await _await_ruling(check):
			return null
	else:
		if not await _ask_for_own_step(check):
			return null
	return await _throw_companion(check, doc, companion)


func _throw_companion(check: SkillCheck, doc: CharacterDoc, companion: Dictionary, on_settled: Callable = Callable()):
	if _router == null:
		return null
	var committed_box: Array = [false, null]
	var commit_comp := func(settled_outcome: Dictionary) -> void:
		if committed_box[0] or typeof(settled_outcome) != TYPE_DICTIONARY or not settled_outcome.has("check"):
			return
		committed_box[0] = true
		var resolved_comp := SkillCheck.from_dict(settled_outcome["check"])
		committed_box[1] = resolved_comp
		last_check = resolved_comp.to_dict()
		if has_table():
			var control: Dictionary = settled_outcome.get("control", {})
			var payload := control.duplicate(true)
			payload["label"] = resolved_comp.skill_label
			payload["check"] = resolved_comp.to_dict()
			payload["situation"] = settled_outcome.get("situation", {}).duplicate(true)
			var comp_label := "%s (%s)" % [String(companion.get("name", "Companion")), doc.get_hero_name()]
			payload["character_id"] = String(companion.get("id", ""))
			payload["character_name"] = comp_label
			_transport.send_roll(payload)
		if on_settled.is_valid():
			on_settled.call(resolved_comp)
	var outcome = await _router.push(TRAY_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"check": check.to_dict(),
		"on_settled": commit_comp,
	})
	if not committed_box[0]:
		if typeof(outcome) != TYPE_DICTIONARY or not outcome.has("check"):
			return null
		commit_comp.call(outcome)
	return committed_box[1]


## Send the settled result to the table, as a fact.
##
## The roll carries the whole check with it, so the GM's feed can say what was
## attempted and against what -- a bare total would be unreadable a week later.
func _broadcast(check: SkillCheck, outcome: Dictionary, doc: CharacterDoc) -> void:
	if not has_table():
		return
	var control: Dictionary = outcome.get("control", {})
	var payload := control.duplicate(true)
	payload["label"] = check.skill_label
	payload["check"] = check.to_dict()
	payload["situation"] = outcome.get("situation", {}).duplicate(true)
	if doc != null:
		payload["character_id"] = doc.get_hero_name()
		payload["character_name"] = doc.get_hero_name()
	_transport.send_roll(payload)


func _on_check_ruled(data: Dictionary) -> void:
	var check := SkillCheck.from_dict(data)
	if _pending_requests.has(check.check_id):
		_rulings[check.check_id] = check
	check_arrived.emit(check)


func _local_player_id() -> String:
	return _transport.local_player_id() if _transport != null else ""


func _explain_unusable(skill: Dictionary, score: Dictionary) -> void:
	if _router == null:
		return
	var reason := String(score.get("reason", ""))
	if reason.is_empty():
		reason = "%s cannot be attempted by this hero." % _rules.skill_label(skill)
	await _router.push(preload("res://scenes/ui/routes/confirm_route.tscn"), {
		"palette": _palette,
		"title": "Not a check this hero can make",
		"message": reason,
		"confirm_text": "Understood",
		"cancel_text": "Back",
	})
