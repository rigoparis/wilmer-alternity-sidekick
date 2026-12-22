class_name GmHostSession
extends RefCounted
##
## The GM-side host session: owns the ENet transport, LAN advertisement,
## persistence of incoming host events, and outbound broadcasts for a
## CampaignSession.
##
## Headless counterpart to TableSession so hosting lifecycle and incoming
## network state mutations live in scripts/core/session/ instead of inside
## GmScreen.
##

signal player_connected(player_id: String, is_reconnect: bool)
signal player_disconnected(player_id: String)
signal event_processed(event: Dictionary, roster_dirty: bool)
signal character_received(player_id: String, snapshot: Dictionary)
signal check_requested(player_id: String, data: Dictionary)
signal check_dismissed(player_id: String, check_id: String)
signal durability_change_requested(player_id: String, request: Dictionary)
signal action_check_received(player_id: String, result: Dictionary)
signal attack_resolved(player_id: String, data: Dictionary)
signal defence_declared(player_id: String, defence: Dictionary)
signal postpone_declared(player_id: String, round_id: String, phase_id: String, command_id: String)
signal phase_committed_received(player_id: String, data: Dictionary)
signal transport_error(message: String)

var session: CampaignSession
var store: CampaignStore
var rules: AlternityRules

var _transport: EnetTransport
var _discovery: LanDiscovery
var _hosting: bool = false

## Live CharacterDoc instances currently open in an NPC sheet editor, keyed by
## npc_id. Routing incoming FX/scene-end mutations through these docs keeps the
## open editor and campaign storage on one authoritative state.
var _active_npc_docs: Dictionary = {}


func _init(
	campaign_session: CampaignSession,
	campaign_store: CampaignStore,
	rules_engine: AlternityRules
) -> void:
	session = campaign_session
	store = campaign_store
	rules = rules_engine


## Open the table on `port` and advertise on the LAN.
##
## Ensures the campaign has a GM seat (hosting is what makes this device the GM)
## and sends `initial_round` when a fight is already in progress.
func start_hosting(
	port: int = EnetTransport.DEFAULT_PORT,
	initial_round: Dictionary = {}
) -> Error:
	if session == null:
		return ERR_UNCONFIGURED
	if _hosting:
		return OK

	# A campaign made from the campaign list has no seats at all, and a table with
	# no GM seat has nowhere to put a private line -- the host resolves "to the
	# GM" against this seat, and without it a whispered message would be
	# broadcast to everyone. Hosting is what makes this device the GM, so this is
	# the moment to say so.
	if session.gm_seat().is_empty():
		session.set_gm(session.add_seat("Game Master"))
		if store != null:
			store.save(session)

	if _transport == null:
		_transport = EnetTransport.new()
		_connect_transport(_transport)

	var err: Error = _transport.host(session, port)
	if err != OK:
		return err

	_hosting = true
	if not initial_round.is_empty():
		_transport.send_round(initial_round)

	# Discovery is allowed to fail on its own: a table that cannot be searched for
	# can still be joined by address.
	_discovery = LanDiscovery.new()
	_discovery.advertise(session, port)
	return OK


## Close the table and stop advertising on the LAN.
func stop_hosting() -> void:
	_hosting = false
	if _transport != null:
		_transport.leave()
	if _discovery != null:
		_discovery.stop()
		_discovery = null


## Stop hosting and sever transport signal connections to break RefCounted cycles.
func dispose() -> void:
	stop_hosting()
	_active_npc_docs.clear()
	if _transport != null:
		_disconnect_transport(_transport)
		_transport = null


## Return the authoritative CharacterDoc for an NPC while its sheet is open.
##
## Creating or reusing a single live document per open NPC ensures incoming
## healing/buffs and sheet edits mutate the same CharacterDoc instead of racing.
func open_npc_doc(npc_id: String) -> CharacterDoc:
	if _active_npc_docs.has(npc_id) and _active_npc_docs[npc_id] != null:
		return _active_npc_docs[npc_id]
	var data: Dictionary = session.npcs.get(npc_id, {}) if session != null else {}
	var doc := CharacterDoc.from_dict(rules, data)
	if not npc_id.is_empty():
		_active_npc_docs[npc_id] = doc
	return doc


func register_npc_doc(npc_id: String, doc: CharacterDoc) -> void:
	if npc_id.is_empty() or doc == null:
		return
	_active_npc_docs[npc_id] = doc


func close_npc_doc(npc_id: String, doc: CharacterDoc = null) -> void:
	if not _active_npc_docs.has(npc_id):
		return
	if doc == null or _active_npc_docs[npc_id] == doc:
		_active_npc_docs.erase(npc_id)


func active_npc_doc(npc_id: String) -> CharacterDoc:
	return _active_npc_docs.get(npc_id, null)


func is_hosting() -> bool:
	return _hosting


func transport() -> EnetTransport:
	return _transport


func connected_players() -> Array:
	if not _hosting or _transport == null:
		return []
	return _transport.connected_players()


func is_player_connected(player_id: String) -> bool:
	return _transport != null and _transport.is_player_connected(player_id)


## Poll both sockets explicitly; owned by the caller so teardown closes the sockets.
func poll() -> void:
	if not _hosting:
		return
	if _transport != null:
		_transport.poll()
	if _discovery != null:
		_discovery.poll()


## Every address this device can be reached at, for the read-it-out fallback.
##
## Loopback is filtered out: 127.0.0.1 is the one address guaranteed not to work
## from another device, and offering it is worse than offering nothing. IPv6 is
## dropped too -- reading one aloud is not a thing anyone will do successfully.
static func local_addresses() -> String:
	var usable: Array = []
	for address in IP.get_local_addresses():
		var text := String(address)
		if text.begins_with("127.") or text.contains(":"):
			continue
		usable.append(text)
	return "this device's IP address" if usable.is_empty() else ", ".join(usable)


# --- Outbound host operations ----------------------------------------------

## Push the most recently appended event on `session` out to connected players.
func broadcast_recent() -> void:
	if not _hosting or _transport == null or session == null or session.events.is_empty():
		return
	_transport.deliver_event(session.events[session.events.size() - 1])


## Push every event in `events_to_send` in sequence order to connected players.
## Used by multi-event host actions (such as party-wide AP awards) so no seat's
## event is skipped when several events are appended at once.
func broadcast_events(events_to_send: Array) -> void:
	if not _hosting or _transport == null:
		return
	for event in events_to_send:
		if typeof(event) == TYPE_DICTIONARY and not event.is_empty():
			_transport.deliver_event(event)


## Bring every existing GM-owned NPC into line with the campaign's optional rules
## and supplements (including any NPC sheet currently open in the editor).
func sync_npc_campaign_rules() -> void:
	if session == null or rules == null:
		return
	var table_rules := session.get_campaign_optional_rules()
	var table_supps := session.get_campaign_supplements()
	for id in session.npcs.keys():
		_mutate_npc(String(id), CharacterDoc.ALL, func(character: Dictionary):
			for rule in AlternityRules.OPTIONAL_RULES:
				var rule_id := String(rule.get("id", ""))
				if not rule_id.is_empty():
					rules.set_optional_rule(character, rule_id, bool(table_rules.get(rule_id, false)))
			for supp in AlternityRules.SUPPLEMENTS:
				var supp_id := String(supp.get("id", ""))
				if not supp_id.is_empty():
					rules.set_supplement(character, supp_id, bool(table_supps.get(supp_id, bool(supp.get("default", false)))))
			return true
		)


func send_round(round_dict: Dictionary) -> void:
	if _hosting and _transport != null:
		_transport.send_round(round_dict)


func send_roster() -> void:
	if _transport != null:
		_transport.send_roster()


func send_ruling(check_dict: Dictionary, recipient_player_id: String, require_hosting: bool = false) -> void:
	if _transport == null:
		return
	if require_hosting and not _hosting:
		return
	_transport.send_ruling(check_dict, recipient_player_id)


func send_durability_ruling(ruling: Dictionary, recipient_player_id: String) -> void:
	if _hosting and _transport != null:
		_transport.send_durability_ruling(ruling, recipient_player_id)


func send_attack(attack_dict: Dictionary, target_player_id: String) -> void:
	if _hosting and _transport != null:
		_transport.send_attack(attack_dict, target_player_id)


func send_cancel_attack(attack_id: String, target_player_id: String) -> void:
	if _hosting and _transport != null:
		_transport.send_cancel_attack(attack_id, target_player_id)


func send_phase_commit(round_id: String, phase: String, operation_id: String, attack_ids: Array) -> void:
	if _hosting and _transport != null:
		_transport.send_phase_commit(round_id, phase, operation_id, attack_ids)


## Send a chat message as GM (via transport when hosting, or directly to the log offline).
func send_chat(text: String, to_player_id: String = "") -> void:
	if session == null or text.is_empty():
		return
	if _hosting and _transport != null:
		# Hosting: the transport logs it and delivers it, so the GM's own line
		# gets a sequence number from the same place every other event does.
		_transport.send_chat(text, to_player_id)
	else:
		# Not hosting. Still worth recording -- a GM running the table on one
		# device uses the log as their notes.
		session.append_chat(String(session.gm_seat().get("player_id", "")), text, to_player_id)
	if store != null:
		store.flush_events(session)


## Clear stun on all campaign-owned NPCs, append EVENT_SCENE_END, save, and broadcast.
func end_scene() -> void:
	if session == null or rules == null:
		return
	for id in session.npcs:
		_mutate_npc(String(id), [CharacterDoc.DAMAGE], func(c): return rules.combat.end_scene(c))
	session.append_event(CampaignSession.EVENT_SCENE_END, "", {
		"text": "The scene ended. Stun clears and anybody it knocked out wakes up.",
	})
	if store != null:
		store.save(session)
	broadcast_recent()


## Process an incoming player event against campaign state and persist it.
##
## Exposed publicly so tests can exercise NPC buff application and called-check
## resolution headlessly without standing up ENet.
func apply_incoming_event(event: Dictionary) -> Dictionary:
	var saved_state := false
	var roster_dirty := false
	if session != null:
		var kind := String(event.get("kind", ""))
		if kind == CampaignSession.EVENT_BUFF and rules != null:
			var effect = event.get("payload", {})
			if typeof(effect) == TYPE_DICTIONARY:
				var target := String(effect.get("target_player_id", ""))
				if session.npcs.has(target):
					saved_state = _mutate_npc(
						target,
						CharacterDoc.ALL,
						func(character): return FxEffects.apply(character, effect, rules)
					)
					roster_dirty = saved_state
		if kind == CampaignSession.EVENT_ROLL:
			var payload = event.get("payload", {})
			if typeof(payload) == TYPE_DICTIONARY:
				var check = payload.get("check", {})
				if typeof(check) == TYPE_DICTIONARY:
					saved_state = session.resolve_called_check(
						String(check.get("check_id", "")),
						String(event.get("player_id", ""))
					) or saved_state
		if store != null:
			if saved_state:
				store.save(session)
			else:
				store.flush_events(session)
	return {"saved": saved_state, "roster_dirty": roster_dirty}


func _mutate_npc(npc_id: String, sections: Array, mutator: Callable) -> bool:
	if session == null or rules == null or not session.npcs.has(npc_id):
		return false
	var active: CharacterDoc = _active_npc_docs.get(npc_id, null)
	var target_doc: CharacterDoc = active if active != null else CharacterDoc.from_dict(rules, session.npcs[npc_id])
	var res: Variant = target_doc.apply(sections, mutator)
	session.npcs[npc_id] = target_doc.to_dict()
	return bool(res) if typeof(res) == TYPE_BOOL else true


# --- Transport signal wiring -----------------------------------------------

func _connect_transport(t: EnetTransport) -> void:
	t.player_connected.connect(_on_player_connected)
	t.player_disconnected.connect(_on_player_disconnected)
	t.event_received.connect(_on_networked_event)
	t.character_received.connect(_on_character_received)
	t.check_requested.connect(_on_check_requested)
	t.check_dismissed.connect(_on_check_dismissed)
	t.durability_change_requested.connect(_on_durability_change_requested)
	t.action_check_received.connect(_on_action_check_received)
	t.attack_resolved.connect(_on_attack_resolved)
	t.defence_declared.connect(_on_defence_declared)
	t.postpone_declared.connect(_on_postpone_declared)
	t.phase_committed_received.connect(_on_phase_committed_received)
	t.transport_error.connect(_on_transport_error)


func _disconnect_transport(t: EnetTransport) -> void:
	var pairs := [
		[t.player_connected, _on_player_connected],
		[t.player_disconnected, _on_player_disconnected],
		[t.event_received, _on_networked_event],
		[t.character_received, _on_character_received],
		[t.check_requested, _on_check_requested],
		[t.check_dismissed, _on_check_dismissed],
		[t.durability_change_requested, _on_durability_change_requested],
		[t.action_check_received, _on_action_check_received],
		[t.attack_resolved, _on_attack_resolved],
		[t.defence_declared, _on_defence_declared],
		[t.postpone_declared, _on_postpone_declared],
		[t.phase_committed_received, _on_phase_committed_received],
		[t.transport_error, _on_transport_error],
	]
	for pair in pairs:
		var sig: Signal = pair[0]
		var cb: Callable = pair[1]
		if sig.is_connected(cb):
			sig.disconnect(cb)


func _on_player_connected(player_id: String, is_reconnect: bool) -> void:
	if store != null and session != null:
		store.save(session)
	player_connected.emit(player_id, is_reconnect)


func _on_player_disconnected(player_id: String) -> void:
	player_disconnected.emit(player_id)


func _on_networked_event(event: Dictionary) -> void:
	var res := apply_incoming_event(event)
	event_processed.emit(event, bool(res.get("roster_dirty", false)))


func _on_character_received(player_id: String, snapshot: Dictionary) -> void:
	if store != null and session != null:
		store.save(session)
	character_received.emit(player_id, snapshot)


func _on_check_requested(player_id: String, data: Dictionary) -> void:
	check_requested.emit(player_id, data)


func _on_check_dismissed(player_id: String, check_id: String) -> void:
	if store != null and session != null:
		store.save(session)
	check_dismissed.emit(player_id, check_id)


func _on_durability_change_requested(player_id: String, request: Dictionary) -> void:
	durability_change_requested.emit(player_id, request)


func _on_action_check_received(player_id: String, result: Dictionary) -> void:
	action_check_received.emit(player_id, result)


func _on_attack_resolved(player_id: String, data: Dictionary) -> void:
	attack_resolved.emit(player_id, data)


func _on_defence_declared(player_id: String, defence: Dictionary) -> void:
	defence_declared.emit(player_id, defence)


func _on_postpone_declared(player_id: String, round_id: String, phase_id: String, command_id: String) -> void:
	postpone_declared.emit(player_id, round_id, phase_id, command_id)


func _on_phase_committed_received(player_id: String, data: Dictionary) -> void:
	phase_committed_received.emit(player_id, data)


func _on_transport_error(message: String) -> void:
	transport_error.emit(message)
