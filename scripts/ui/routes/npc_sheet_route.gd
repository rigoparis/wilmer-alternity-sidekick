extends RouteScene
## Reuses the full editor while keeping NPC writes in the owning campaign.

func preferred_presentation() -> int:
	return UiRouter.Presentation.PAGE

func title() -> String:
	return "NPC sheet"

var _props: Dictionary = {}
var _doc: CharacterDoc
var _store: NpcCharacterStore
var _host: GmHostSession
var _npc_id: String = ""

func configure(props: Dictionary) -> void:
	_props = props

func _ready() -> void:
	var props := _props
	var session: CampaignSession = props.get("session")
	if session == null:
		return
	var id := String(props.get("npc_id", ""))
	var rules: AlternityRules = props.get("rules")
	var host: GmHostSession = props.get("host")
	var doc: CharacterDoc = host.open_npc_doc(id) if host != null else CharacterDoc.from_dict(rules, session.npcs.get(id, {}))
	_host = host
	_npc_id = id
	_doc = doc
	# Keep the NPC aligned with authoritative campaign optional rules & books in play.
	var table_rules := session.get_campaign_optional_rules()
	var table_supps := session.get_campaign_supplements()
	var needs_sync := false
	for rule in AlternityRules.OPTIONAL_RULES:
		var rule_id := String(rule.get("id", ""))
		if not rule_id.is_empty() and bool(doc.raw().get("optional_rules", {}).get(rule_id, false)) != bool(table_rules.get(rule_id, false)):
			needs_sync = true
			break
	if not needs_sync:
		for supp in AlternityRules.SUPPLEMENTS:
			var supp_id := String(supp.get("id", ""))
			if not supp_id.is_empty() and rules.supplement_enabled(doc.raw(), supp_id) != bool(table_supps.get(supp_id, bool(supp.get("default", false)))):
				needs_sync = true
				break
	var store := NpcCharacterStore.new(rules, session, props.get("store"), id)
	_store = store
	if needs_sync:
		doc.apply(CharacterDoc.ALL, func(c: Dictionary):
			for rule in AlternityRules.OPTIONAL_RULES:
				var rule_id := String(rule.get("id", ""))
				if not rule_id.is_empty():
					rules.set_optional_rule(c, rule_id, bool(table_rules.get(rule_id, false)))
			for supp in AlternityRules.SUPPLEMENTS:
				var supp_id := String(supp.get("id", ""))
				if not supp_id.is_empty():
					rules.set_supplement(c, supp_id, bool(table_supps.get(supp_id, bool(supp.get("default", false))))))
		_store.save(doc)
	var ctx := SheetContext.new(doc, rules, props.get("router"), props.get("palette"))
	ctx.rules_locked = true
	ctx.checks = NpcChecks.new(rules, ctx.router, ctx.palette)
	ctx.checks.session = session
	ctx.checks.campaigns = props.get("store")
	ctx.checks.host = host
	ctx.checks.npc_id = id
	ctx.checks.transport = props.get("transport")
	var sheet = preload("res://scenes/ui/screens/character_sheet.tscn").instantiate()
	sheet.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(sheet)
	sheet.setup(ctx, store)
	sheet.closed.connect(func(): close(null))
	# Route Back also saves; individual changes remain announced by doc.apply().
	doc.changed.connect(_on_doc_changed)

func _on_doc_changed(_sections: PackedStringArray) -> void:
	_store.save(_doc)

func _exit_tree() -> void:
	if _doc != null and _doc.changed.is_connected(_on_doc_changed):
		_doc.changed.disconnect(_on_doc_changed)
	if _host != null and not _npc_id.is_empty():
		_host.close_npc_doc(_npc_id, _doc)

class NpcChecks extends CheckRunner:
	var session: CampaignSession
	var campaigns: CampaignStore
	var host: GmHostSession
	var npc_id: String
	var transport: EnetTransport

	func _local_player_id() -> String:
		return npc_id

	func _fx_cast_targets(doc: CharacterDoc) -> Array:
		var targets: Array = [{"id": npc_id, "name": doc.get_hero_name() + " (self)"}]
		var seen: Dictionary = {npc_id: true}
		if session == null:
			return targets
		for other_id in session.npcs:
			var oid := String(other_id)
			if oid.is_empty() or seen.has(oid):
				continue
			seen[oid] = true
			var oname := String(session.npcs[oid].get("hero_name", "NPC"))
			targets.append({"id": oid, "name": oname + " (NPC)"})
		for seat in session.public_seats():
			var pid := String(seat.get("player_id", ""))
			var hero := String(seat.get("character_name", ""))
			if not pid.is_empty() and not seen.has(pid) and not hero.is_empty():
				seen[pid] = true
				targets.append({"id": pid, "name": hero})
		return targets

	func _deliver_fx_buff(doc: CharacterDoc, target_id: String, payload: Dictionary) -> void:
		if target_id == npc_id or target_id.is_empty():
			doc.apply([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character): FxEffects.apply(character, payload, _rules))
			return
		if session == null:
			return
		var event := session.append_event(CampaignSession.EVENT_BUFF, npc_id, payload)
		if session.npcs.has(target_id):
			if host != null:
				host.apply_incoming_event(event)
			else:
				var other_doc := CharacterDoc.from_dict(_rules, session.npcs[target_id])
				other_doc.apply([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character): FxEffects.apply(character, payload, _rules))
				session.npcs[target_id] = other_doc.to_dict()
		if campaigns != null:
			campaigns.save(session)
		if transport != null:
			transport.deliver_event(event)

	func _broadcast(check: SkillCheck, outcome: Dictionary, doc: CharacterDoc) -> void:
		check.player_id = npc_id
		var payload := outcome.duplicate(true)
		payload["check"] = check.to_dict()
		payload["character_name"] = doc.get_hero_name()
		payload["character_id"] = npc_id
		session.append_roll(npc_id, payload)
		if campaigns != null:
			campaigns.save(session)
		# NPC checks are strictly private to the GM and are never delivered to players.
