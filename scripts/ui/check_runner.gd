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

## The GM has not answered within this many seconds.
##
## Not a failure: the ruling may still arrive. It exists so a player is told
## something is happening rather than watching a silent screen, and so a GM who
## walked away does not strand the table.
const RULING_PATIENCE := 20.0

const TRAY_ROUTE := preload("res://scenes/ui/routes/dice_tray_route.tscn")
const CHECK_STEP_ROUTE := preload("res://scenes/ui/routes/check_step_route.tscn")
const CHECK_WAITING_ROUTE := preload("res://scenes/ui/routes/check_waiting_route.tscn")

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
func run(doc: CharacterDoc, skill: Dictionary, target_id: String = ""):
	if doc == null or _rules == null:
		return null

	var score: Dictionary = _rules.skill_score(doc.raw(), skill)
	if not bool(score.get("usable", false)):
		# A skill this hero cannot attempt is not a check. Say so rather than
		# throwing dice against a score of zero.
		await _explain_unusable(skill, score)
		return null

	# Confirm FX cast options (recipients, track, extra FX) BEFORE requesting a
	# GM difficulty ruling so a cancelled cast never wastes the GM's time.
	var casting: Dictionary = {}
	if _needs_fx_cast_route(doc, skill):
		var chosen = await _prompt_fx_cast(doc, skill, target_id)
		if not (chosen is Dictionary):
			return null
		casting = chosen

	var check := SkillCheck.request(_local_player_id(), skill, score, _rules.skill_label(skill))

	if has_table():
		if not await _await_ruling(check):
			return null
	else:
		# Nobody to ask. The player sets the difficulty themselves, which is the
		# same dial the GM would have used.
		if not await _ask_for_own_step(check):
			return null

	return await _throw(check, doc, skill, target_id, casting)


## Roll a check the GM asked for. `check` arrives with its step already set.
func run_called(check: SkillCheck, doc: CharacterDoc, skill: Dictionary):
	last_check = {}
	if doc == null or check == null:
		return null
	var score: Dictionary = _rules.skill_score(doc.raw(), skill)
	if not bool(score.get("usable", false)):
		await _explain_unusable(skill, score)
		return null
	check.accept(score)
	return await _throw(check, doc, skill)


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
func run_action_check(doc: CharacterDoc):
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
	return await _throw(check, doc)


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
		if waiting_route != null and waiting_route.has_signal("request_cancelled"):
			waiting_route.connect("request_cancelled", func(): cancel_box[0] = true)

	var waited := 0.0
	var tree := Engine.get_main_loop() as SceneTree
	var ruling_received: SkillCheck = null

	while waited < RULING_PATIENCE:
		if cancel_box[0]:
			break

		if _rulings.has(check.check_id):
			ruling_received = _rulings[check.check_id]
			_rulings.erase(check.check_id)
			break

		if tree == null:
			break
		await tree.process_frame
		waited += tree.root.get_process_delta_time()

	_pending_requests.erase(check.check_id)
	_rulings.erase(check.check_id)

	if waiting_route != null and _router != null:
		_router.dismiss_modal(waiting_route)

	if cancel_box[0]:
		return false

	if ruling_received != null:
		if ruling_received.state == SkillCheck.STATE_CANCELLED:
			return false
		check.gm_step = ruling_received.gm_step
		check.reason = ruling_received.reason
		check.state = SkillCheck.STATE_READY
		return true

	# The GM did not answer. Rather than hang, let the player set it and get on
	# with the game -- a table can always argue about the number afterwards.
	return await _ask_for_own_step(check, "The GM has not answered. Set it yourself for now.")


func _ask_for_own_step(check: SkillCheck, note: String = "") -> bool:
	if _router == null:
		check.rule(0)
		return true
	var chosen = await _router.push(CHECK_STEP_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"check": check.to_dict(),
		"note": note,
		"title": "How hard is it?",
		"confirm_text": "Roll",
	})
	if typeof(chosen) != TYPE_DICTIONARY:
		return false
	check.rule(AlternityNum.as_int(chosen.get("step", 0)), String(chosen.get("reason", "")))
	return true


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
			var id := String(seat.get("player_id", ""))
			var hero := String(seat.get("character_name", ""))
			if not id.is_empty() and not seen.has(id) and not hero.is_empty():
				seen[id] = true
				targets.append({"id": id, "name": hero})
	if _table != null and _table.active_round != null:
		for combatant in _table.active_round.combatants:
			var cid := String(combatant.get("id", ""))
			if cid.is_empty() or seen.has(cid):
				continue
			seen[cid] = true
			var cname := String(combatant.get("name", "Combatant"))
			if String(combatant.get("kind", "")) == ActionRound.KIND_NPC:
				cname += " (NPC)"
			targets.append({"id": cid, "name": cname})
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


func _throw(check: SkillCheck, doc: CharacterDoc, skill: Dictionary = {}, target_id: String = "", preselected_casting: Dictionary = {}):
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
		payment = doc.apply([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character):
			return _rules.fx.pay_activation(character, fx_name, int(casting.get("extra", 0))))
		if not bool(payment.get("ok", false)):
			await _explain_unusable(skill, payment)
			return null
	var outcome = await _router.push(TRAY_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"check": check.to_dict(),
	})
	if typeof(outcome) != TYPE_DICTIONARY or not outcome.has("check"):
		if not payment.is_empty():
			doc.apply([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character):
				_rules.fx.refund_activation(character, payment))
		return null

	var resolved := SkillCheck.from_dict(outcome["check"])
	last_check = resolved.to_dict()
	if outcome.get("control") is Dictionary:
		last_check["control"] = (outcome["control"] as Dictionary).duplicate(true)
	if outcome.get("situation") is Dictionary:
		last_check["situation"] = (outcome["situation"] as Dictionary).duplicate(true)
	_broadcast(resolved, outcome, doc)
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
