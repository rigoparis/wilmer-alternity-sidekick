class_name TableSession
extends RefCounted
##
## Everything a player device holds while it is at somebody's table.
##
## Pulled out of a screen on purpose. A player at a table is still playing their
## character -- editing skills, spending points, marking damage -- so the table
## cannot be a screen they have to leave the sheet to look at. It is a tab on the
## sheet, and the connection has to outlive whatever tab is showing.
##
## Two ownership rules decide what lives here:
##
##   * The GM's device owns the campaign. Seats, the log and its sequence
##     numbers are all assigned there; this only receives them.
##   * This device owns the character. Achievement points awarded by the GM
##     arrive as events and are applied here, to the hero committed to this
##     campaign -- the GM never writes to a character file they cannot see.
##
## The event list here is a local copy for display, not a second authority. It is
## deliberately never written to a campaign file: two devices with two campaign
## documents is exactly the drift the one-owner rule exists to prevent.
##

## Anything the table tab renders has changed.
signal changed

## A buff or beneficial skill (e.g. Fortitude) arrived and was applied.
signal buff_applied(buff: Dictionary)

## The GM awarded points, and they have been applied to the committed hero.
signal ap_applied(amount: int, reason: String)

## The GM granted a GM-given perk or flaw, and it has been applied to the committed hero.
signal perk_flaw_applied(kind: String, option_name: String, reason: String)

## The GM updated this hero's durability (directly or by approving a request).
signal damage_changed_by_table(source: String, summary: String)

## This player's pending manual durability change request was created, updated, or cleared.
signal durability_request_changed

## The GM rejected this player's manual durability change request.
signal durability_request_rejected(summary: String)

## The GM updated this hero's FX energy (directly or by approving a request).
signal fx_energy_changed_by_table(source: String, summary: String)

## This player's pending manual FX energy change request was created, updated, or cleared.
signal fx_energy_request_changed

## The GM rejected this player's manual FX energy change request.
signal fx_energy_request_rejected(summary: String)

## The GM asked for a check, or answered one.
signal check_arrived(check: SkillCheck)

## The fight changed. The whole round arrives each time, so there is nothing to
## reconcile -- this device simply holds the newest copy the GM sent.
signal round_changed

## The round is waiting on this device's action check.
signal action_check_wanted

## An attack has landed on this device and is waiting to be resolved.
##
## Raised rather than resolved here: rolling the armor is a trip to the dice
## tray, which is a screen's business. This object only holds the attack until
## somebody deals with it.
signal attack_arrived(attack: CombatAttack)

## An attack on this device has been resolved (damage applied or parried).
signal attack_resolved(attack: CombatAttack)

## The scene ended and this character's stun has cleared.
##
## Carries how much was cleared, so a screen can say what happened rather than a
## damage track silently emptying itself.
signal scene_ended(stun_cleared: int)

## Something went wrong that a player should see.
signal trouble(message: String)

## The player asked to leave.
##
## A signal rather than something the tab does itself: leaving means taking the
## sheet down and putting the character list back, which only the shell can do.
@warning_ignore("unused_signal")
signal leave_requested

## An incoming attack was cancelled/dismissed by the GM.
signal attack_cancelled(attack_id: String)

## How much of the feed to keep. The GM's copy is the one that has to be
## complete; this is what a player scrolls through mid-session.
const FEED_LENGTH := 60
const RECONNECT_MAX_DELAY_MS := 10_000
const RESUME_PROBE_TIMEOUT_MS := 2_000
const REDISCOVERY_ASK_INTERVAL_MS := 2_500

var transport: EnetTransport
var identity: PlayerIdentity
var store: CharacterStore
var rules

## The hero this device committed to this campaign. Owned here, and the only
var doc: CharacterDoc:
	set(value):
		if doc != value:
			if doc != null and doc.changed.is_connected(_on_character_changed):
				doc.changed.disconnect(_on_character_changed)
			_staged_attacks.clear()
			_simulated_character_state.clear()
		doc = value
		if doc != null and not doc.changed.is_connected(_on_character_changed):
			doc.changed.connect(_on_character_changed)
		_recover_staged_attacks()


func _character_key() -> String:
	if doc == null:
		return ""
	var key := String(doc.raw().get("combat_character_key", ""))
	if key.is_empty():
		# Keep the legacy binding when adopting an existing character, but store
		# it in the document so a later name/file rename cannot strand its journal.
		key = doc.source_file if not doc.source_file.is_empty() else doc.get_hero_name()
		if key.is_empty():
			key = CampaignSession.new_id()
		_apply_without_auto_sync([CharacterDoc.META], func(character): character["combat_character_key"] = key)
	return key

var campaign_name: String = ""

## Events this device has been sent, oldest first. Display only.
var events: Array = []

## The fight in progress, as the GM last sent it, or null when there is none.
##
## Named active_round rather than round because a class member called `round`
## shadows the global round() function, which parses and then confuses whoever
## next writes arithmetic in this file.
##
## Read-only here. The GM's device owns the round and assigns every phase; this
## is a copy to look at, exactly like the event log.
var active_round: ActionRound

## The round this device has already rolled an action check for, so a resend of
## the same round does not ask twice.
var _checked_round: String = ""

## Attacks sent here that nobody has resolved yet, oldest first.
##
## A queue rather than one attack: two enemies can fire in the same phase, and
## the second must not quietly replace the first.
var incoming_attacks: Array = []

## Checks the GM called for that nobody has resolved yet, oldest first.
var incoming_checks: Array = []

## Attacks applied during an active combat phase whose damage is staged until phase end.
var _staged_attacks: Array = []
var _simulated_character_state: Dictionary = {}
var _reconnect_due_msec: int = 0
var _reconnect_attempts: int = 0
var _rediscovery: LanDiscovery
var _rediscovery_last_ask_msec: int = 0
var _syncing_character := false
var _pending_trait_grants: Array = []
var _pending_damage_changes: Array = []
var pending_durability_request: Dictionary = {}
var _pending_fx_energy_changes: Array = []
var pending_fx_energy_request: Dictionary = {}


func _apply_without_auto_sync(sections: Array, action: Callable) -> Variant:
	var prev := _syncing_character
	_syncing_character = true
	var result: Variant = doc.apply(sections, action)
	_syncing_character = prev
	return result


func _on_character_changed(_sections: PackedStringArray) -> void:
	if _syncing_character:
		return
	_syncing_character = true
	_apply_campaign_rules()
	if store != null:
		store.save(doc)
	push_character()
	_syncing_character = false



func _init(
	p_transport: EnetTransport,
	p_identity: PlayerIdentity,
	p_store: CharacterStore,
	p_rules,
	p_campaign_name: String = ""
) -> void:
	transport = p_transport
	identity = p_identity
	store = p_store
	rules = p_rules
	campaign_name = p_campaign_name

	# A GM-owned NPC resolves locally without a network connection.
	if transport == null:
		return
	transport.event_received.connect(_on_event)
	transport.events_replayed.connect(_on_replay)
	transport.check_ruled.connect(_on_check_ruled)
	transport.durability_change_ruled.connect(_on_durability_ruling)
	transport.round_updated.connect(_on_round_updated)
	transport.roster_changed.connect(_on_roster_changed)
	transport.attack_received.connect(_on_attack_received)
	transport.pending_work_received.connect(_on_pending_work_received)
	transport.player_connected.connect(_on_transport_connected)
	transport.phase_commit_requested.connect(_on_phase_commit_requested)
	transport.attack_cancelled.connect(_on_attack_cancelled)
	transport.transport_error.connect(_on_transport_error)


func campaign_id() -> String:
	if transport != null:
		var tid := transport.campaign_id()
		if not tid.is_empty():
			return tid
	if identity != null:
		var act := identity.active_table()
		var cid := String(act.get("campaign_id", ""))
		if not cid.is_empty():
			return cid
	return ""


func _on_roster_changed() -> void:
	var applied := _apply_campaign_rules()
	if not applied.is_empty():
		push_character()
	changed.emit()


func is_connected_to_table() -> bool:
	return transport != null and transport.is_connected_to_table()


func is_reconnecting() -> bool:
	if transport == null or transport.is_connected_to_table():
		return false
	return _reconnect_due_msec > 0 or transport.needs_reconnect() or transport.is_connecting()


func can_reconnect() -> bool:
	return transport != null and transport.can_reconnect()


## Trigger an immediate reconnect attempt (e.g. from the Reconnect button),
## resetting exponential backoff and clearing any stale retry delay.
func reconnect_now() -> Error:
	if transport == null or not transport.can_reconnect():
		return ERR_UNCONFIGURED
	if transport.is_connected_to_table():
		return OK
	_reconnect_attempts = 0
	_reconnect_due_msec = 0
	var err := transport.reconnect()
	if err != OK:
		_schedule_reconnect()
	changed.emit()
	return err


## Deliver whatever has arrived. Driven by whoever owns this -- the shell -- so
## the connection survives the player moving between tabs.
func poll() -> void:
	if transport == null:
		return
	transport.poll()
	if transport.is_connected_to_table():
		_stop_rediscovery()
		return
	if transport.needs_reconnect() and _reconnect_due_msec <= 0:
		_schedule_reconnect()
	if _reconnect_attempts >= 2:
		_poll_rediscovery()
	if _reconnect_due_msec <= 0 or Time.get_ticks_msec() < _reconnect_due_msec:
		return
	_reconnect_due_msec = 0
	if transport.reconnect() != OK:
		_schedule_reconnect()


func _poll_rediscovery() -> void:
	var wanted_cid := campaign_id()
	if wanted_cid.is_empty():
		return
	if _rediscovery == null:
		_rediscovery = LanDiscovery.new()
		_rediscovery.host_found.connect(_on_rediscovery_host_found)
		if _rediscovery.search() != OK:
			_rediscovery = null
			return
		_rediscovery_last_ask_msec = 0
	var now := Time.get_ticks_msec()
	if _rediscovery_last_ask_msec == 0 or now - _rediscovery_last_ask_msec >= REDISCOVERY_ASK_INTERVAL_MS:
		_rediscovery_last_ask_msec = now
		_rediscovery.ask()
	_rediscovery.poll()


func _on_rediscovery_host_found(address: String, port: int, _found_name: String, found_campaign_id: String) -> void:
	if transport == null or transport.is_connected_to_table():
		_stop_rediscovery()
		return
	if found_campaign_id.is_empty() or found_campaign_id != campaign_id():
		return
	if address != transport.remote_address() or port != transport.remote_port():
		transport.update_remote_address(address, port)
		if identity != null:
			identity.remember_active_table(
				address, port, found_campaign_id, campaign_name,
				doc.source_file if doc != null else ""
			)
	_reconnect_attempts = 0
	_reconnect_due_msec = 0
	if transport.reconnect() != OK:
		_schedule_reconnect()
	changed.emit()


func _stop_rediscovery() -> void:
	if _rediscovery != null:
		_rediscovery.stop()
		_rediscovery = null
	_rediscovery_last_ask_msec = 0


## Called when the app returns to the foreground after mobile app switching.
##
## Reconnects immediately if the socket dropped or stalled while suspended
## (bypassing backoff), or probes the existing connection with a short timeout
## so a socket silently killed by the OS is detected and replaced right away.
func on_app_resumed() -> void:
	if transport == null:
		return
	if transport.is_connected_to_table():
		transport.probe_connection(RESUME_PROBE_TIMEOUT_MS)
		return
	if transport.can_reconnect():
		_reconnect_attempts = 0
		_reconnect_due_msec = 0
		if transport.reconnect() != OK:
			_schedule_reconnect()
		changed.emit()


# --- The committed character -----------------------------------------------

## Reattach the local hero during cold-start recovery without sending before
## the transport has completed its handshake. _on_resumed_table_connected in
## the shell calls commit() once the GM has supplied the campaign rules.
func restore_character(character_doc: CharacterDoc) -> void:
	doc = character_doc


## Bind a hero to this table and tell the GM about it.
##
## Brings the character into line with the campaign's optional rules first.
## Several of those change ability limits and the starting skill budget, so a
## hero built under different ones has wrong numbers for this table rather than
## merely different preferences.
##
## Returns the rules that were changed, so a screen can say what it did.
func commit(character_doc: CharacterDoc) -> Dictionary:
	doc = character_doc
	var applied := _apply_campaign_rules()
	if not _pending_trait_grants.is_empty():
		var queued := _pending_trait_grants.duplicate(true)
		_pending_trait_grants.clear()
		for grant_payload in queued:
			if typeof(grant_payload) == TYPE_DICTIONARY:
				_apply_perk_flaw_grant(grant_payload)
	if not _pending_damage_changes.is_empty():
		var queued_dmg := _pending_damage_changes.duplicate(true)
		_pending_damage_changes.clear()
		for dmg_payload in queued_dmg:
			if typeof(dmg_payload) == TYPE_DICTIONARY:
				_apply_table_damage_change(dmg_payload)
	if not _pending_fx_energy_changes.is_empty():
		var queued_fx := _pending_fx_energy_changes.duplicate(true)
		_pending_fx_energy_changes.clear()
		for fx_payload in queued_fx:
			if typeof(fx_payload) == TYPE_DICTIONARY:
				_apply_table_fx_energy_change(fx_payload)
	push_character()
	changed.emit()
	return applied


func apply_campaign_rules() -> Dictionary:
	var applied := _apply_campaign_rules()
	if not applied.is_empty():
		push_character()
	return applied


func _apply_campaign_rules() -> Dictionary:
	var applied := {}
	if doc == null or rules == null or transport == null:
		return applied
	var table_rules := transport.campaign_optional_rules()
	for rule in AlternityRules.OPTIONAL_RULES:
		var rule_id := String(rule.get("id", ""))
		var wanted := bool(table_rules.get(rule_id, false))
		if bool(doc.raw().get("optional_rules", {}).get(rule_id, false)) != wanted:
			applied[rule_id] = wanted
	var applied_supps := {}
	var table_supps := transport.campaign_supplements()
	if not table_supps.is_empty():
		for supp in AlternityRules.SUPPLEMENTS:
			var supp_id := String(supp.get("id", ""))
			if supp_id.is_empty():
				continue
			var wanted := bool(table_supps.get(supp_id, bool(supp.get("default", false))))
			if rules.supplement_enabled(doc.raw(), supp_id) != wanted:
				applied_supps[supp_id] = wanted
	if not applied.is_empty() or not applied_supps.is_empty():
		_apply_without_auto_sync(CharacterDoc.ALL, func(character):
			for rule_id in applied:
				rules.set_optional_rule(character, String(rule_id), applied[rule_id])
			for supp_id in applied_supps:
				rules.set_supplement(character, String(supp_id), applied_supps[supp_id]))

	if (not applied.is_empty() or not applied_supps.is_empty()) and store != null:
		store.save(doc)
	for supp_id in applied_supps:
		applied["supplement:" + String(supp_id)] = applied_supps[supp_id]
	return applied


## Send the GM the current state of the committed hero.
##
## Snapshot on change: called on commit and after anything here edits the
## character. The GM only ever reads it.
func push_character() -> void:
	if doc == null or transport == null:
		return
	transport.send_character(CharacterSnapshot.of_doc(doc))


func has_pending_durability_request() -> bool:
	return not pending_durability_request.is_empty()


## Propose a manual durability edit to the GM while connected at a table.
##
## The character document stays untouched until the GM accepts; if the proposed
## state matches the committed state again, any pending request is cancelled.
func request_durability_change(after_damage: Dictionary, after_temp: Dictionary = {}) -> bool:
	if doc == null or transport == null or not is_connected_to_table():
		return false
	var raw := doc.raw()
	var before_damage: Dictionary = {}
	var raw_dmg: Dictionary = raw.get("damage", {}) if typeof(raw.get("damage")) == TYPE_DICTIONARY else {}
	var max_dur: Dictionary = rules.durability(raw) if rules != null else {}
	var clean_after_dmg: Dictionary = {}
	for track in ["stun", "wound", "mortal", "fatigue"]:
		var prev_val := maxi(0, AlternityNum.as_int(raw_dmg.get(track, 0)))
		before_damage[track] = prev_val
		var next_val := maxi(0, AlternityNum.as_int(after_damage.get(track, prev_val)))
		var cap := AlternityNum.as_int(max_dur.get(track, 0))
		if cap > 0:
			next_val = mini(next_val, cap)
		clean_after_dmg[track] = next_val
	var before_temp: Dictionary = raw.get("temporary_durability", {}).duplicate(true) if typeof(raw.get("temporary_durability")) == TYPE_DICTIONARY else {}
	var clean_after_temp: Dictionary = after_temp.duplicate(true) if typeof(after_temp) == TYPE_DICTIONARY else {}
	if not clean_after_temp.is_empty():
		var s := AlternityNum.as_int(clean_after_temp.get("stun", 0))
		var w := AlternityNum.as_int(clean_after_temp.get("wound", 0))
		var m := AlternityNum.as_int(clean_after_temp.get("mortal", 0))
		var f := AlternityNum.as_int(clean_after_temp.get("fatigue", 0))
		var ms := AlternityNum.as_int(clean_after_temp.get("max_stun", 0))
		var mw := AlternityNum.as_int(clean_after_temp.get("max_wound", 0))
		var mm := AlternityNum.as_int(clean_after_temp.get("max_mortal", 0))
		var mf := AlternityNum.as_int(clean_after_temp.get("max_fatigue", 0))
		if s >= ms and w >= mw and m >= mm and f >= mf:
			clean_after_temp.clear()
	var summary := CampaignSession.describe_damage_diff(before_damage, clean_after_dmg, before_temp, clean_after_temp)
	if summary.is_empty():
		cancel_durability_request()
		return false
	var req_id := String(pending_durability_request.get("request_id", ""))
	if req_id.is_empty():
		req_id = CampaignSession.new_id()
	pending_durability_request = {
		"category": "durability",
		"request_id": req_id,
		"player_id": transport.local_player_id(),
		"character_name": doc.get_hero_name(),
		"before_damage": before_damage,
		"after_damage": clean_after_dmg,
		"before_temp": before_temp,
		"after_temp": clean_after_temp,
		"summary": summary,
		"at": int(Time.get_unix_time_from_system()),
	}
	transport.request_durability_change(pending_durability_request)
	durability_request_changed.emit()
	changed.emit()
	return true


## Withdraw a pending manual durability change request before the GM rules on it.
func cancel_durability_request(notify_host: bool = true) -> void:
	if pending_durability_request.is_empty():
		return
	var req_id := String(pending_durability_request.get("request_id", ""))
	pending_durability_request.clear()
	if notify_host and transport != null and is_connected_to_table():
		transport.request_durability_change({
			"category": "durability",
			"request_id": req_id,
			"cancelled": true,
		})
	durability_request_changed.emit()
	changed.emit()


func has_pending_fx_energy_request() -> bool:
	return not pending_fx_energy_request.is_empty()


## Propose a manual FX energy change to the GM while connected at a table.
##
## The character document stays untouched until the GM accepts; returning the
## value to the committed count cancels any pending request.
func request_fx_energy_change(after_used: int) -> bool:
	if doc == null or rules == null or rules.fx == null or transport == null or not is_connected_to_table():
		return false
	var pool: Dictionary = rules.fx.fx_energy(doc.raw().duplicate(true))
	var spendable := AlternityNum.as_int(pool.get("spendable", 0))
	var before_used := AlternityNum.as_int(pool.get("used", 0))
	var clean_after := clampi(after_used, 0, maxi(0, spendable))
	if clean_after == before_used:
		cancel_fx_energy_request()
		return false
	var req_id := String(pending_fx_energy_request.get("request_id", ""))
	if req_id.is_empty():
		req_id = CampaignSession.new_id()
	var summary := "FX Energy spent %d -> %d" % [before_used, clean_after]
	pending_fx_energy_request = {
		"category": "fx_energy",
		"request_id": req_id,
		"player_id": transport.local_player_id(),
		"character_name": doc.get_hero_name(),
		"before_energy_used": before_used,
		"after_energy_used": clean_after,
		"spendable": spendable,
		"summary": summary,
		"at": int(Time.get_unix_time_from_system()),
	}
	transport.request_durability_change(pending_fx_energy_request)
	fx_energy_request_changed.emit()
	changed.emit()
	return true


## Withdraw a pending manual FX energy change request before the GM rules on it.
func cancel_fx_energy_request(notify_host: bool = true) -> void:
	if pending_fx_energy_request.is_empty():
		return
	var req_id := String(pending_fx_energy_request.get("request_id", ""))
	pending_fx_energy_request.clear()
	if notify_host and transport != null and is_connected_to_table():
		transport.request_durability_change({
			"category": "fx_energy",
			"request_id": req_id,
			"cancelled": true,
		})
	fx_energy_request_changed.emit()
	changed.emit()


# --- Talking to the table --------------------------------------------------

func send_chat(text: String, private_to_gm: bool = false) -> void:
	if transport == null or text.strip_edges().is_empty():
		return
	# A player device is never told the seat list, so it addresses the GM by a
	# sentinel and the host resolves it to the real seat.
	transport.send_chat(text.strip_edges(), EnetTransport.TO_GM if private_to_gm else "")


## Cast a buff or beneficial skill (e.g. Fortitude) on a table ally.
func send_buff(target_player_id: String, buff: Dictionary) -> void:
	if transport == null:
		return
	var my_name := doc.get_hero_name() if doc != null else "Character"
	buff["caster_name"] = my_name
	transport.send_buff(target_player_id, buff)


## List of allies/other players seated at the table available for targeting.
func table_allies() -> Array:
	var allies: Array = []
	var my_id := transport.local_player_id() if transport != null else ""
	if transport != null:
		for s in transport.table_seats():
			var pid := String(s.get("player_id", ""))
			if pid == my_id or bool(s.get("is_gm", false)):
				continue
			var char_name := String(s.get("character_name", "")).strip_edges()
			var p_name := String(s.get("player_name", "Ally")).strip_edges()
			var display := char_name if not char_name.is_empty() else p_name
			if not char_name.is_empty() and char_name != p_name:
				display = "%s (%s)" % [char_name, p_name]
			allies.append({
				"id": pid,
				"name": display,
			})
	if active_round != null:
		for c in active_round.combatants:
			var cid := String(c.get("id", ""))
			if cid == my_id:
				continue
			var already := false
			for a in allies:
				if String(a.get("id", "")) == cid:
					already = true
					break
			if not already:
				allies.append({
					"id": cid,
					"name": String(c.get("name", "Combatant")),
				})
	return allies


func leave() -> void:
	if transport != null:
		for sig_pair in [
			[transport.event_received, _on_event],
			[transport.events_replayed, _on_replay],
			[transport.check_ruled, _on_check_ruled],
			[transport.durability_change_ruled, _on_durability_ruling],
			[transport.round_updated, _on_round_updated],
			[transport.roster_changed, _on_roster_changed],
			[transport.attack_received, _on_attack_received],
			[transport.pending_work_received, _on_pending_work_received],
			[transport.player_connected, _on_transport_connected],
			[transport.phase_commit_requested, _on_phase_commit_requested],
			[transport.attack_cancelled, _on_attack_cancelled],
			[transport.transport_error, _on_transport_error],
		]:
			if (sig_pair[0] as Signal).is_connected(sig_pair[1]):
				(sig_pair[0] as Signal).disconnect(sig_pair[1])
		transport.leave()
		transport = null
	# Break the RefCounted cycle (TableSession -> doc -> changed -> TableSession).
	doc = null
	_stop_rediscovery()
	_reconnect_due_msec = 0
	_reconnect_attempts = 0
	_pending_trait_grants.clear()
	_pending_damage_changes.clear()
	pending_durability_request.clear()
	_pending_fx_energy_changes.clear()
	pending_fx_energy_request.clear()


# --- Incoming --------------------------------------------------------------

func _on_transport_error(message: String) -> void:
	trouble.emit(message)
	_schedule_reconnect()
	changed.emit()


func _schedule_reconnect() -> void:
	if transport == null or not transport.needs_reconnect() or _reconnect_due_msec > 0:
		return
	var delay := mini(1_000 * (1 << mini(_reconnect_attempts, 3)), RECONNECT_MAX_DELAY_MS)
	_reconnect_attempts += 1
	_reconnect_due_msec = Time.get_ticks_msec() + delay


func _on_transport_connected(player_id: String, is_reconnect: bool) -> void:
	_stop_rediscovery()
	_reconnect_due_msec = 0
	_reconnect_attempts = 0
	if identity != null and transport != null:
		identity.remember(campaign_id(), player_id, transport.last_seen_seq(), campaign_name)
		if not transport.remote_address().is_empty():
			identity.remember_active_table(
				transport.remote_address(),
				transport.remote_port(),
				campaign_id(),
				campaign_name,
				doc.source_file if doc != null else ""
			)
	_recover_staged_attacks()
	if is_reconnect and doc != null:
		_apply_campaign_rules()
		push_character()
		if not pending_durability_request.is_empty() and transport != null:
			transport.request_durability_change(pending_durability_request)
		if not pending_fx_energy_request.is_empty() and transport != null:
			transport.request_durability_change(pending_fx_energy_request)
	changed.emit()

func _on_event(event: Dictionary) -> void:
	_absorb(event)
	_remember(event)
	changed.emit()


func _on_replay(replayed: Array) -> void:
	for event in replayed:
		_absorb(event)
		_remember(event, false)
	if identity != null and not replayed.is_empty():
		identity.flush()
	changed.emit()


func _on_check_ruled(data: Dictionary) -> void:
	var check := SkillCheck.from_dict(data)
	if check.origin == SkillCheck.ORIGIN_GM:
		var my_id := transport.local_player_id() if transport != null else ""
		if check.player_id.is_empty() or check.player_id == my_id:
			var exists := false
			for c in incoming_checks:
				if (c as SkillCheck).check_id == check.check_id:
					exists = true
					break
			if not exists:
				incoming_checks.append(check)
	check_arrived.emit(check)
	changed.emit()


func _on_durability_ruling(ruling: Dictionary) -> void:
	var approved := bool(ruling.get("approved", false))
	var category := String(ruling.get("category", "durability"))
	if category == "fx_energy":
		var fx_summary := String(ruling.get("summary", pending_fx_energy_request.get("summary", ""))).strip_edges()
		var had_fx_pending := not pending_fx_energy_request.is_empty()
		pending_fx_energy_request.clear()
		if had_fx_pending:
			fx_energy_request_changed.emit()
		if not approved:
			fx_energy_request_rejected.emit(fx_summary)
		changed.emit()
		return
	var summary := String(ruling.get("summary", pending_durability_request.get("summary", ""))).strip_edges()
	var had_pending := not pending_durability_request.is_empty()
	pending_durability_request.clear()
	if had_pending:
		durability_request_changed.emit()
	if not approved:
		durability_request_rejected.emit(summary)
	changed.emit()


## Dismiss a check called by the GM without rolling it.
func dismiss_called_check(check: SkillCheck) -> void:
	if check == null:
		return
	for i in incoming_checks.size():
		if (incoming_checks[i] as SkillCheck).check_id == check.check_id:
			incoming_checks.remove_at(i)
			if transport != null:
				transport.dismiss_check(check.check_id)
			changed.emit()
			return


## Clear a called check that has been rolled.
func resolve_called_check(check: SkillCheck) -> void:
	dismiss_called_check(check)


func _on_round_updated(data: Dictionary) -> void:
	if data.is_empty():
		# The fight is over.
		commit_staged_damage()
		active_round = null
		_checked_round = ""
		round_changed.emit()
		changed.emit()
		return

	var incoming_round := ActionRound.from_dict(data)
	var is_new_round: bool = (active_round == null or active_round.round_id != incoming_round.round_id)
	if active_round != null:
		if active_round.round_id != incoming_round.round_id or active_round.phase() != incoming_round.phase() or active_round.state != incoming_round.state:
			commit_staged_damage()
	active_round = incoming_round
	# Beyond Science p. 82: any stun damage a zombie takes vanishes at the start
	# of the next combat round. Trigger automatically when advancing into round 2+.
	if is_new_round and incoming_round.number > 1 and doc != null and rules != null and rules.companions != null:
		var cleared: Array = doc.apply([CharacterDoc.COMPANIONS], func(c):
			return rules.companions.clear_round_stun(c))
		if not cleared.is_empty():
			if store != null:
				store.save(doc)
			push_character()
	round_changed.emit()
	changed.emit()

	# Ask for an action check only when this round is actually waiting on ours,
	# and only once per round -- the GM resends the whole round on every change,
	# so a naive check would prompt again after every phase.
	if _checked_round == active_round.round_id:
		return
	if not owes_action_check():
		return
	_checked_round = active_round.round_id
	action_check_wanted.emit()



# --- Attacks ---------------------------------------------------------------

func _on_attack_received(data: Dictionary) -> void:
	var attack := CombatAttack.from_dict(data)
	if identity != null and identity.is_attack_cancelled(campaign_id(), attack.attack_id):
		return
	var progress := identity.attack_progress(campaign_id(), attack.attack_id) if identity != null else {}
	var resolved = progress.get("resolved", {}) if typeof(progress) == TYPE_DICTIONARY else {}
	if typeof(resolved) == TYPE_DICTIONARY and not resolved.is_empty():
		# The GM did not receive the previous result. Re-send the settled fact;
		# never ask the player to absorb and apply the same damage again.
		transport.send_attack_result(resolved)
		return
	for existing in incoming_attacks:
		if (existing as CombatAttack).attack_id == attack.attack_id:
			return
	incoming_attacks.append(attack)
	attack_arrived.emit(attack)
	changed.emit()


## The attack waiting at the front of the queue, or null.
func next_attack() -> CombatAttack:
	return incoming_attacks[0] if not incoming_attacks.is_empty() else null


## Whether attacks should stage damage until the end of the phase.
## In an active combat phase, damage applies simultaneously at phase end per PHB p. 50.
func is_phase_staging_active(attack: CombatAttack) -> bool:
	if active_round == null or active_round.state != ActionRound.STATE_ACTIVE:
		return false
	if attack == null or attack.phase.is_empty():
		return false
	return attack.round_id == active_round.round_id and attack.phase == active_round.phase()


## Apply an attack to the committed hero.
##
## This device's half of the round trip, and the half that writes to a character
## file. The GM rolled the hit and the damage; everything from here is the
## character's own -- their armor, already rolled by the caller, their toughness,
## and their damage tracks.
##
func _on_attack_cancelled(attack_id: String) -> void:
	for i in range(incoming_attacks.size() - 1, -1, -1):
		if incoming_attacks[i].attack_id == attack_id:
			incoming_attacks.remove_at(i)
	for i in range(_staged_attacks.size() - 1, -1, -1):
		var atk: CombatAttack = _staged_attacks[i].get("attack")
		if atk != null and atk.attack_id == attack_id:
			_staged_attacks.remove_at(i)
	_recalculate_simulated_damage()
	if identity != null:
		identity.remember_attack_cancelled(campaign_id(), attack_id)
	attack_cancelled.emit(attack_id)
	changed.emit()


func _recalculate_simulated_damage() -> void:
	if doc == null or rules == null or _staged_attacks.is_empty():
		_simulated_character_state.clear()
		return
	_simulated_character_state = doc.raw().duplicate(true)
	for staged in _staged_attacks:
		var atk: CombatAttack = staged.get("attack")
		var abs_val: int = AlternityNum.as_int(staged.get("absorbed", 0))
		var parried_val: bool = bool(staged.get("parried", false))
		if atk != null and atk.hits() and not parried_val:
			var toughness: String = rules.combat.toughness_of(_simulated_character_state)
			rules.apply_damage(
				_simulated_character_state,
				atk.damage,
				atk.track_name(),
				abs_val,
				atk.firepower,
				toughness
			)


## Apply an attack to the committed hero.
##
## This device's half of the round trip, and the half that writes to a character
## file. The GM rolled the hit and the damage; everything from here is the
## character's own -- their armor, already rolled by the caller, their toughness,
## and their damage tracks.
##
## `absorbed` is the best armor layer's roll, not the sum of them, because layers
## do not add up.
##
## Returns what apply_damage returned. Applying and reporting are separate calls
## because an Amazing hit puts an endurance check between them, and that check is
## rolled against the character as the hit left them.
func apply_attack(attack: CombatAttack, absorbed: int, parried: bool = false) -> Dictionary:
	incoming_attacks.erase(attack)
	var cid := campaign_id()
	if identity != null and identity.is_attack_cancelled(cid, attack.attack_id):
		changed.emit()
		return {}
	var progress := identity.attack_progress(cid, attack.attack_id) if identity != null else {}
	if not progress.is_empty():
		changed.emit()
		var stored = progress.get("outcome", {})
		return stored.duplicate(true) if typeof(stored) == TYPE_DICTIONARY else {}
	var char_key := _character_key()
	var my_pid := transport.local_player_id() if transport != null else ""
	if doc == null or rules == null or not attack.hits() or parried:
		# A parry that beat the attack stops it outright: no primary damage, so
		# there is nothing to apply and nothing to save.
		if identity != null:
			identity.remember_attack_applied(cid, attack.to_dict(), absorbed, {}, parried, char_key, my_pid)
			identity.remember_attack_committed(cid, attack.attack_id)
		changed.emit()
		return {}

	if is_phase_staging_active(attack):
		if _simulated_character_state.is_empty():
			_simulated_character_state = doc.raw().duplicate(true)
		var toughness: String = rules.combat.toughness_of(_simulated_character_state)
		var outcome: Dictionary = rules.apply_damage(
			_simulated_character_state,
			attack.damage,
			attack.track_name(),
			absorbed,
			attack.firepower,
			toughness
		)
		_staged_attacks.append({
			"attack": attack,
			"absorbed": absorbed,
			"outcome": outcome,
			"parried": parried,
		})
		if identity != null:
			identity.remember_attack_applied(cid, attack.to_dict(), absorbed, outcome, parried, char_key, my_pid)
		changed.emit()
		return outcome

	# Through apply() rather than around it: a lambda captures a local by value,
	# so an outcome assigned inside one would be lost on the way out, and the
	# damage would land on the sheet while the report said nothing happened.
	var toughness: String = rules.combat.toughness_of(doc.raw())
	var outcome: Dictionary = _apply_without_auto_sync([CharacterDoc.DAMAGE], func(character):
		return rules.apply_damage(
			character,
			attack.damage,
			attack.track_name(),
			absorbed,
			attack.firepower,
			toughness
		))
	if store != null:
		store.save(doc)
	if not pending_durability_request.is_empty():
		cancel_durability_request()
	if identity != null:
		identity.remember_attack_applied(cid, attack.to_dict(), absorbed, outcome, parried, char_key, my_pid)
		identity.remember_attack_committed(cid, attack.attack_id)
	# The GM's roster reads the character they hold, so it has to follow the
	# damage or the badge will say Unhurt at somebody who is bleeding.
	push_character()
	changed.emit()
	return outcome


## Commit all staged damage from the phase to the character document and save.
func commit_staged_damage() -> Dictionary:
	if _staged_attacks.is_empty():
		return {"ok": true, "committed_ids": []}
	if doc == null or rules == null:
		return {"ok": false, "committed_ids": [], "reason": "Character unavailable"}
	if identity != null and store == null:
		return {"ok": false, "committed_ids": [], "reason": "Character storage unavailable"}
	var committed_attack_ids: Array = []
	for item in _staged_attacks:
		var attack: CombatAttack = item.get("attack")
		var absorbed: int = AlternityNum.as_int(item.get("absorbed", 0))
		var parried: bool = bool(item.get("parried", false))
		if attack != null:
			if attack.hits() and not parried and not doc.has_applied_attack(attack.attack_id):
				var toughness: String = rules.combat.toughness_of(doc.raw())
				_apply_without_auto_sync([CharacterDoc.DAMAGE], func(character):
					var res = rules.apply_damage(
						character,
						attack.damage,
						attack.track_name(),
						absorbed,
						attack.firepower,
						toughness
					)
					var applied: Array = character.get("applied_attacks", [])
					if not applied.has(attack.attack_id):
						applied.append(attack.attack_id)
						character["applied_attacks"] = applied
					return res
				)
			committed_attack_ids.append(attack.attack_id)
	if store != null:
		var save_res: Dictionary = store.save(doc)
		if not bool(save_res.get("ok", false)):
			return {"ok": false, "committed_ids": [], "reason": String(save_res.get("reason", "Save failed"))}
	_staged_attacks.clear()
	_simulated_character_state.clear()
	if identity != null:
		var cid := campaign_id()
		if not cid.is_empty():
			for attack_id in committed_attack_ids:
				identity.remember_attack_committed(cid, attack_id, false)
			if not committed_attack_ids.is_empty():
				identity.flush()
	if not pending_durability_request.is_empty():
		cancel_durability_request()
	push_character()
	changed.emit()
	return {"ok": true, "committed_ids": committed_attack_ids}


func _recover_staged_attacks() -> void:
	if identity == null or doc == null or rules == null:
		return
	var cid := campaign_id()
	if cid.is_empty():
		return
	var char_key := _character_key()
	var uncommitted: Array = identity.uncommitted_attacks(cid, char_key)
	if uncommitted.is_empty():
		return
	var added := false
	for item in uncommitted:
		var attack_dict: Dictionary = item.get("attack", {})
		var attack := CombatAttack.from_dict(attack_dict)
		var attack_id := attack.attack_id
		if attack_id.is_empty() or identity.is_attack_cancelled(cid, attack_id):
			continue
		if doc.has_applied_attack(attack_id):
			identity.remember_attack_committed(cid, attack_id)
			continue
		var already := false
		for existing in _staged_attacks:
			var ea: CombatAttack = existing.get("attack")
			if ea != null and ea.attack_id == attack_id:
				already = true
				break
		if not already:
			_staged_attacks.append({
				"attack": attack,
				"absorbed": AlternityNum.as_int(item.get("absorbed", 0)),
				"outcome": item.get("outcome", {}),
				"parried": bool(item.get("parried", false)),
			})
			added = true
	if added or (not _staged_attacks.is_empty() and _simulated_character_state.is_empty()):
		_recalculate_simulated_damage()
		changed.emit()


func has_staged_damage() -> bool:
	return not _staged_attacks.is_empty()


func staged_attacks() -> Array:
	return _staged_attacks.duplicate(true)



## Tell the GM what the attack cost, and close it.
##
## What goes back is an outcome, never the character: the GM needs to know they
## put somebody down, not what is on their sheet.
func report_attack(
	attack: CombatAttack,
	absorbed: int,
	outcome: Dictionary,
	knocked_out: bool = false,
	parried: bool = false
) -> void:
	var progress := identity.attack_progress(campaign_id(), attack.attack_id) if identity != null else {}
	if not progress.is_empty():
		absorbed = AlternityNum.as_int(progress.get("absorbed", absorbed))
		parried = bool(progress.get("parried", parried))
	var down := knocked_out or bool(outcome.get("knocked_out", false))
	var char_state: Dictionary = {}
	if doc != null and rules != null:
		char_state = _simulated_character_state if not _simulated_character_state.is_empty() else doc.raw()
		down = down or rules.combat.is_knocked_out(char_state)
	attack.details["armor_rule"] = "Roll every armor layer; only the highest absorption applies."
	attack.resolve({
		"parried": parried,
		"primary_damage": AlternityNum.as_int(outcome.get("primary_damage", 0)),
		"secondary_stun": AlternityNum.as_int(outcome.get("secondary_stun", 0)),
		"secondary_wound": AlternityNum.as_int(outcome.get("secondary_wound", 0)),
		"absorbed": absorbed,
		"negated": bool(outcome.get("negated", false)),
		"damage_type": String(outcome.get("damage_type", attack.track_name())),
		"knocked_out": down,
		"endurance_failed": bool(outcome.get("endurance_failed", false)),
		"condition": rules.combat.condition_of(char_state) if not char_state.is_empty() and rules != null else "",
	})
	if identity != null:
		identity.remember_attack_resolved(campaign_id(), attack.to_dict())
	if transport != null:
		transport.send_attack_result(attack.to_dict())
	attack_resolved.emit(attack)
	changed.emit()



func _on_pending_work_received(_checks: Array, attacks: Array) -> void:
	var ids: Array = []
	for attack in attacks:
		if typeof(attack) == TYPE_DICTIONARY:
			ids.append(String(attack.get("attack_id", "")))
	# Clean up incoming attacks dismissed by GM
	for i in range(incoming_attacks.size() - 1, -1, -1):
		var atk = incoming_attacks[i]
		if not ids.has(atk.attack_id):
			incoming_attacks.remove_at(i)
			attack_cancelled.emit(atk.attack_id)
	# Clean up staged attacks dismissed by GM
	var staged_changed := false
	for i in range(_staged_attacks.size() - 1, -1, -1):
		var satk: CombatAttack = _staged_attacks[i].get("attack")
		if satk != null and not ids.has(satk.attack_id):
			_staged_attacks.remove_at(i)
			if identity != null:
				identity.remember_attack_cancelled(campaign_id(), satk.attack_id)
			attack_cancelled.emit(satk.attack_id)
			staged_changed = true
	if staged_changed:
		_recalculate_simulated_damage()
	if identity != null:
		identity.reconcile_attacks(campaign_id(), ids)
	changed.emit()


## Whether an Amazing hit forces this character to check for consciousness.
##
## Asked before the damage is applied, because whether the firepower rule
## degraded it is one of the two exemptions and that has to be read off the
## attack rather than off what it did.
func knockout_check_for(attack: CombatAttack) -> Dictionary:
	if doc == null or rules == null or not attack.hits():
		return {"required": false}
	var degraded: bool = rules.character_degraded_damage_grade(
		doc.raw(), attack.track_name(), attack.firepower, rules.combat.toughness_of(doc.raw())
	) != attack.track_name()
	return rules.amazing_damage_knockout(doc.raw(), attack.degree, degraded)


## All combatants controlled by this device (the hero plus any owned companions in the fight).
func my_combatants() -> Array:
	if active_round == null or transport == null:
		return []
	return active_round.combatants_controlled_by(transport.local_player_id())


## Controlled combatants (hero and/or companions) that still owe an action check this round.
func controlled_awaiting_checks() -> Array:
	if active_round == null or transport == null:
		return []
	var awaiting := active_round.awaiting_checks()
	var out: Array = []
	for entry in my_combatants():
		if awaiting.has(String(entry.get("id", ""))):
			out.append(entry)
	return out


## Whether the round is waiting on this device's action check (hero or owned companion).
func owes_action_check() -> bool:
	return not controlled_awaiting_checks().is_empty()


## Where this device stands in the fight, or {} when it is not in one.
func my_combatant() -> Dictionary:
	if active_round == null or transport == null:
		return {}
	return active_round.combatant(transport.local_player_id())


## Whether it is this device's turn (hero or owned companion) in the phase now running.
func acting_now() -> bool:
	if active_round == null or transport == null:
		return false
	if active_round.state != ActionRound.STATE_ACTIVE:
		return false
	if active_round.player_scoped:
		return not active_round.current_actor().is_empty()
	var my_id := transport.local_player_id()
	var curr_phase := active_round.phase()
	for entry in active_round.acting_now():
		var cid := String(entry.get("id", ""))
		if active_round.is_controlled_by(cid, my_id) and active_round.status_in_phase(cid, curr_phase) == ActionRound.STATUS_WAITING:
			return true
	return false


## Tell the GM this character (or an owned companion) is dodging, and how well.
##
## Sent rather than applied: the dodge is a step penalty on every attack against
## them for the rest of the round, and the GM's device is the one rolling those
## attacks. The local copy of the round is updated too, so the board says so
## without waiting for the GM to send it back.
func send_dodge(check: SkillCheck, combatant_id: String = "") -> void:
	if transport == null or check == null:
		return
	var target_id := combatant_id if not combatant_id.is_empty() else transport.local_player_id()
	var degree := check.degree()
	if active_round != null:
		active_round.declare_dodge(target_id, degree)
		round_changed.emit()
	transport.send_defence({
		"round_id": active_round.round_id if active_round != null else "",
		"combatant_id": target_id,
		"kind": "dodge",
		"degree": degree,
		"roll": AlternityNum.as_int(check.result.get("total", 0)),
	})


## Tell the GM that this player is postponing their action in this phase.
func send_postpone(phase_id: String) -> void:
	var my_id := transport.local_player_id() if transport != null else ""
	var round_id := active_round.round_id if active_round != null else ""
	var command_id := CampaignSession.new_id()
	if active_round != null and not my_id.is_empty():
		active_round.postpone(my_id, phase_id)
		round_changed.emit()
	if transport != null:
		transport.send_postpone(round_id, phase_id, command_id)
	changed.emit()


func _on_phase_commit_requested(round_id: String, phase_id: String, operation_id: String = "", expected_attack_ids: Array = []) -> void:
	if active_round != null and (active_round.round_id != round_id or active_round.phase() != phase_id):
		return
	var commit_res := commit_staged_damage()
	if not bool(commit_res.get("ok", true)):
		# Persistence failed: withhold acknowledgment so work remains recoverable
		return
	var attack_ids: Array = commit_res.get("committed_ids", []).duplicate()
	var cid := campaign_id()

	# Re-acknowledge committed and no-damage attacks repeatably
	if not expected_attack_ids.is_empty():
		for aid in expected_attack_ids:
			var aid_str := String(aid)
			if attack_ids.has(aid_str):
				continue
			if doc != null and doc.has_applied_attack(aid_str):
				attack_ids.append(aid_str)
			elif identity != null:
				var prog: Dictionary = identity.attack_progress(cid, aid_str)
				if _can_acknowledge_attack(prog, round_id, phase_id):
					attack_ids.append(aid_str)
	else:
		if identity != null and not cid.is_empty():
			for item in identity.attacks_for_phase(cid, round_id, phase_id):
				var atk_dict: Dictionary = item.get("attack", {})
				var aid_str := String(atk_dict.get("attack_id", ""))
				if not aid_str.is_empty() and not attack_ids.has(aid_str):
					if doc != null and doc.has_applied_attack(aid_str):
						attack_ids.append(aid_str)
					elif _can_acknowledge_attack(item, round_id, phase_id):
						attack_ids.append(aid_str)

	var down := false
	var cond := ""
	if doc != null and rules != null:
		down = bool(rules.combat.is_knocked_out(doc.raw()))
		cond = rules.combat.condition_of(doc.raw())
	if identity != null and not cid.is_empty():
		for aid in attack_ids:
			var prog: Dictionary = identity.attack_progress(cid, aid)
			var raw_outcome: Variant = prog.get("outcome")
			var outcome: Dictionary = raw_outcome if raw_outcome is Dictionary else {}
			if bool(outcome.get("knocked_out", false)) or bool(outcome.get("endurance_failed", false)):
				down = true
			var raw_resolved: Variant = prog.get("resolved")
			var resolved: Dictionary = raw_resolved if raw_resolved is Dictionary else {}
			var raw_res_result: Variant = resolved.get("result")
			var res_result: Dictionary = raw_res_result if raw_res_result is Dictionary else {}
			if bool(resolved.get("knocked_out", false)) or bool(resolved.get("endurance_failed", false)) or bool(res_result.get("knocked_out", false)) or bool(res_result.get("endurance_failed", false)):
				down = true
	if down and cond.is_empty():
		cond = "knocked out"

	if transport != null:
		transport.send_phase_committed({
			"operation_id": operation_id,
			"round_id": round_id,
			"phase": phase_id,
			"knocked_out": down,
			"condition": cond,
			"attack_ids": attack_ids,
		})



func _can_acknowledge_attack(progress: Dictionary, round_id: String, phase_id: String) -> bool:
	var attack: Dictionary = progress.get("attack", {})
	return not bool(progress.get("cancelled", false)) \
		and bool(progress.get("committed", false)) \
		and String(progress.get("character_key", "")) == _character_key() \
		and String(attack.get("round_id", "")) == round_id \
		and String(attack.get("phase", "")) == phase_id


## Whether this device's character has already dodged this round.
func is_dodging() -> bool:
	if active_round == null or transport == null:
		return false
	return active_round.is_dodging(transport.local_player_id())


## Send the action check this device just rolled (for hero or owned companion).
func send_action_check(check: SkillCheck, expected_round_id: String = "", combatant_id: String = "") -> void:
	if transport == null or check == null:
		return
	if not expected_round_id.is_empty() and (active_round == null or active_round.round_id != expected_round_id):
		return
	var target_id := combatant_id if not combatant_id.is_empty() else transport.local_player_id()
	if active_round != null:
		active_round.record_check(
			target_id,
			check.degree(),
			check.ordinary,
			AlternityNum.as_int(check.result.get("total", 0)),
			bool(check.result.get("is_critical_failure", false))
		)
		round_changed.emit()
		changed.emit()
	transport.send_action_check({
		"round_id": active_round.round_id if active_round != null else "",
		"combatant_id": target_id,
		"degree": check.degree(),
		"check_score": check.ordinary,
		"roll": AlternityNum.as_int(check.result.get("total", 0)),
		"critical": bool(check.result.get("is_critical_failure", false)),
	})


func _remember(event: Dictionary, persist_seq: bool = true) -> void:
	events.append(event)
	if events.size() > FEED_LENGTH:
		events = events.slice(events.size() - FEED_LENGTH)
	# Remember how far this device's copy got, so a reconnect asks for the gap
	# rather than the whole campaign.
	if identity != null:
		identity.note_seq(campaign_id(), AlternityNum.as_int(event.get("seq", 0)), persist_seq)


## Apply anything in an event that this device owns the consequences of.
##
## Only achievement points so far, and they land on the committed hero without
## being asked about. A player at a table is playing one character -- the one
## they committed -- so a picker asking which hero should receive the award is
## a question with one possible answer.
func _absorb(event: Dictionary) -> void:
	var kind := String(event.get("kind", ""))
	if kind == CampaignSession.EVENT_SCENE_END:
		_end_the_scene()
		return
	if kind == CampaignSession.EVENT_BUFF:
		_absorb_buff(event)
		return
	if kind == CampaignSession.EVENT_PERK_FLAW_GRANT:
		_absorb_perk_flaw_grant(event)
		return
	if kind == CampaignSession.EVENT_DAMAGE_CHANGE:
		_absorb_damage_change(event)
		return
	if kind == CampaignSession.EVENT_FX_ENERGY_CHANGE:
		_absorb_fx_energy_change(event)
		return
	if kind == CampaignSession.EVENT_AP_SET:
		if transport != null and String(event.get("player_id", "")) == transport.local_player_id() and doc != null:
			var payload_set: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
			var new_ap := AlternityNum.as_int(payload_set.get("new_ap", 0))
			_apply_without_auto_sync(CharacterDoc.ALL, func(character):
				character["achievement_points"] = new_ap)
			if store != null:
				store.save(doc)
			push_character()
			ap_applied.emit(new_ap, "Total adjusted by GM")
		return
	if kind != CampaignSession.EVENT_AP_AWARD:
		return
	if transport == null or String(event.get("player_id", "")) != transport.local_player_id():
		return

	var payload: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
	var amount := AlternityNum.as_int(payload.get("amount", 0))
	var reason := String(payload.get("reason", ""))
	if amount <= 0:
		return

	if doc == null:
		# Nothing committed yet. The GM's seat ledger still records the award, so
		# nothing is lost -- it lands when the player commits and reconnects.
		trouble.emit("The GM awarded %d AP, but no hero is committed to this table yet." % amount)
		return

	_apply_without_auto_sync(CharacterDoc.ALL, func(character):
		character["achievement_points"] = AlternityNum.as_int(character.get("achievement_points", 0)) + amount)
	if store != null:
		store.save(doc)
	# The GM's roster shows the hero's numbers, and achievement points change
	# them, so the copy the GM holds has to follow.
	push_character()
	ap_applied.emit(amount, reason)


## The GM granted a GM-given perk or flaw to this seat.
func _absorb_perk_flaw_grant(event: Dictionary) -> void:
	if transport == null or String(event.get("player_id", "")) != transport.local_player_id():
		return
	var payload: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
	var option_id := String(payload.get("option_id", "")).strip_edges()
	if option_id.is_empty():
		return
	if doc == null:
		_pending_trait_grants.append(payload.duplicate(true))
		var trait_kind := "perk" if String(payload.get("kind", "")) == "perk" else "flaw"
		var opt_name := String(payload.get("option_name", option_id))
		trouble.emit("The GM gave you the %s \"%s\"; it will apply once you choose a hero." % [trait_kind, opt_name])
		return
	_apply_perk_flaw_grant(payload)


func _apply_perk_flaw_grant(payload: Dictionary) -> void:
	if doc == null or rules == null:
		return
	var trait_kind := "perk" if String(payload.get("kind", "")) == "perk" else "flaw"
	var option_id := String(payload.get("option_id", "")).strip_edges()
	if option_id.is_empty():
		return
	var def: Dictionary = rules.get_perk_by_id(option_id) if trait_kind == "perk" else rules.get_flaw_by_id(option_id)
	if def.is_empty():
		return
	var value := AlternityNum.as_int(payload.get("value", 0))
	if value <= 0:
		var options: Array = def.get("cost_options" if trait_kind == "perk" else "bonus_options", [])
		if not options.is_empty():
			value = AlternityNum.as_int(options[0])
	if value <= 0:
		return
	var opt_name := String(payload.get("option_name", def.get("name", option_id))).strip_edges()
	var reason := String(payload.get("reason", "")).strip_edges()
	_apply_without_auto_sync(CharacterDoc.ALL, func(character):
		if trait_kind == "perk":
			rules.set_perk_selected(character, option_id, value)
			rules.set_perk_gm_given(character, option_id, true)
		else:
			rules.set_flaw_selected(character, option_id, value)
			rules.set_flaw_gm_given(character, option_id, true)
	)
	if store != null:
		store.save(doc)
	push_character()
	perk_flaw_applied.emit(trait_kind, opt_name, reason)


## The GM changed this hero's durability directly or approved a durability request.
func _absorb_damage_change(event: Dictionary) -> void:
	if transport == null or String(event.get("player_id", "")) != transport.local_player_id():
		return
	var payload: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
	if payload.is_empty():
		return
	if doc == null:
		_pending_damage_changes.append(payload.duplicate(true))
		return
	_apply_table_damage_change(payload)


func _apply_table_damage_change(payload: Dictionary) -> void:
	if doc == null:
		return
	var new_damage: Dictionary = payload.get("damage", {}) if typeof(payload.get("damage")) == TYPE_DICTIONARY else {}
	var has_temp := payload.has("temporary_durability")
	var new_temp: Dictionary = payload.get("temporary_durability", {}) if typeof(payload.get("temporary_durability")) == TYPE_DICTIONARY else {}
	var had_pending := not pending_durability_request.is_empty()
	pending_durability_request.clear()
	_apply_without_auto_sync([CharacterDoc.DAMAGE], func(character: Dictionary):
		var tracks: Dictionary = character.get("damage", {}) if typeof(character.get("damage")) == TYPE_DICTIONARY else {}
		for track in ["stun", "wound", "mortal", "fatigue"]:
			if new_damage.has(track):
				tracks[track] = maxi(0, AlternityNum.as_int(new_damage.get(track, 0)))
		character["damage"] = tracks
		if has_temp:
			if new_temp.is_empty():
				character.erase("temporary_durability")
			else:
				character["temporary_durability"] = new_temp.duplicate(true)
		if rules != null:
			rules.clamp_trackers(character)
	)
	if store != null:
		store.save(doc)
	if had_pending:
		durability_request_changed.emit()
	push_character()
	damage_changed_by_table.emit(
		String(payload.get("source", "gm")),
		String(payload.get("summary", "Durability updated"))
	)


## The GM changed this hero's FX energy directly or approved an FX energy request.
func _absorb_fx_energy_change(event: Dictionary) -> void:
	if transport == null or String(event.get("player_id", "")) != transport.local_player_id():
		return
	var payload: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
	if payload.is_empty():
		return
	if doc == null:
		_pending_fx_energy_changes.append(payload.duplicate(true))
		return
	_apply_table_fx_energy_change(payload)


func _apply_table_fx_energy_change(payload: Dictionary) -> void:
	if doc == null or rules == null or rules.fx == null:
		return
	var new_used := maxi(0, AlternityNum.as_int(payload.get("energy_used", 0)))
	var had_pending := not pending_fx_energy_request.is_empty()
	pending_fx_energy_request.clear()
	_apply_without_auto_sync([CharacterDoc.FX], func(character: Dictionary):
		rules.fx.set_energy_used(character, new_used)
	)
	if store != null:
		store.save(doc)
	if had_pending:
		fx_energy_request_changed.emit()
	push_character()
	fx_energy_changed_by_table.emit(
		String(payload.get("source", "gm")),
		String(payload.get("summary", "FX energy updated"))
	)


## A buff or beneficial skill (e.g. Fortitude) arrived for this character.
func _absorb_buff(event: Dictionary) -> void:
	var payload: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
	var target_id := String(payload.get("target_player_id", ""))
	var my_id := transport.local_player_id() if transport != null else ""
	if (target_id == my_id or (target_id.is_empty() and String(event.get("player_id", "")) == my_id)) and doc != null:
		if payload.has("skill_name") and payload.has("cast_id"):
			var cast_id := String(payload.get("cast_id", ""))
			var already_applied: Dictionary = doc.raw().get("applied_fx_casts", {})
			if not cast_id.is_empty() and already_applied.has(cast_id):
				return
			var applied: bool = _apply_without_auto_sync([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character):
				return FxEffects.apply(character, payload, rules))
			if applied:
				if store != null:
					store.save(doc)
				push_character()
				buff_applied.emit(payload)
			return
		var temp_boxes: Dictionary = payload.get("temporary_durability", {})
		if not temp_boxes.is_empty():
			_apply_without_auto_sync([CharacterDoc.DAMAGE], func(character):
				character["temporary_durability"] = temp_boxes.duplicate(true)
			)
			if store != null:
				store.save(doc)
			push_character()
			buff_applied.emit(payload)


## The shooting has stopped: clear the stun and wake up.
##
## Applied here rather than by the GM for the same reason damage is: this device
## owns the character. The GM says when the scene ended; what that does to a
## particular hero is worked out where the hero lives.
##
## Only stun. A scene ending does not mend a wound, and a dying character is
## still dying when the room goes quiet.
func _end_the_scene() -> void:
	if doc == null or rules == null:
		return
	var cleared: int = _apply_without_auto_sync([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character):
		return rules.combat.end_scene(character))
	if store != null:
		store.save(doc)
	if not pending_durability_request.is_empty():
		cancel_durability_request()
	push_character()
	scene_ended.emit(cleared)


## The most recent events, newest first, ready to render.
func recent() -> Array:
	var out := events.duplicate()
	out.reverse()
	return out


## One line of table log.
##
## A player device holds no seat list, so it cannot turn a player_id into a name.
## It says "you" for its own and leaves the rest unnamed rather than printing a
## 32-character id at somebody.
func describe(event: Dictionary) -> String:
	var payload: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
	var mine: bool = transport != null and String(event.get("player_id", "")) == transport.local_player_id()
	var who := _event_name(String(event.get("player_id", "")), payload)
	var target_name := _event_name(String(payload.get("target_player_id", "")), {"character_name": payload.get("target_name", "")})
	return TableEventFormatter.format_player(event, who, target_name, mine)


func _event_name(player_id: String, payload: Dictionary) -> String:
	var saved := String(payload.get("character_name", "")).strip_edges()
	if not saved.is_empty():
		return saved
	if transport != null:
		if player_id == transport.local_player_id() and doc != null:
			return doc.get_hero_name()
		for seat in transport.table_seats():
			if String(seat.get("player_id", "")) == player_id:
				if bool(seat.get("is_gm", false)):
					return "GM"
				var hero := String(seat.get("character_name", "")).strip_edges()
				return hero if not hero.is_empty() else String(seat.get("player_name", "Character"))
	if active_round != null and active_round.has_combatant(player_id):
		return String(active_round.combatant(player_id).get("name", "Character"))
	return String(payload.get("player_name", "GM" if player_id.is_empty() else "Departed character"))
