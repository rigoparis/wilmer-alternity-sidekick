extends "res://tools/test_harness.gd"
##
## Two ENet peers in one process, over the loopback.
##
## MULTIPLAYER.md asks for exactly this before trusting reconnect, and it is the
## reason the transport is built on packets rather than on MultiplayerAPI: a
## scoped MultiplayerAPI per peer would need two node subtrees to talk to each
## other inside one SceneTree.
##
## Polling is driven by hand rather than by a frame signal, so each step waits
## for the packet it expects instead of hoping a fixed number of frames was
## enough. A test that sleeps for three frames and asserts is a test that fails
## on a loaded CI machine and nowhere else.
##

const Session := preload("res://scripts/core/session/campaign_session.gd")
const Transport := preload("res://scripts/core/session/enet_transport.gd")

## Away from the default so a real GM app running on this machine does not make
## the suite fail.
const PORT := 47899

var _host
var _client
var _session


func _init() -> void:
	begin_async("enet transport", 3000)
	_run.call_deferred()


func _run() -> void:
	await _test_host_reports_a_port_in_use()
	await _test_handshake_seats_a_new_player()
	await _test_roll_travels_as_a_fact()
	await _test_chat_and_private_lines()
	await _test_gm_events_reach_the_player()
	await _test_check_round_trip()
	await _test_gm_calls_for_a_check()
	await _test_the_round_travels()
	await _test_reconnect_replays_the_gap()
	await _test_unknown_player_can_be_refused()
	await _test_a_moved_table_is_not_joined_by_accident()
	await _test_peer_ids_never_escape()
	await _test_large_reconnect_replay_chunks_above_packet_limit()
	await _test_mobile_timeout_disconnect_and_liveness_probe()

	_teardown()
	finish()


func _teardown() -> void:
	for peer in _peers:
		peer.leave()
	_peers.clear()
	_client = null
	_host = null


## Every transport currently in play. A peer that is not polled receives
## nothing, so an extra client has to be registered here or the test that uses
## it fails for a reason that has nothing to do with the transport.
var _peers: Array = []


func _track(transport):
	_peers.append(transport)
	return transport


func _untrack(transport) -> void:
	_peers.erase(transport)
	transport.leave()


## Pump every peer until `condition` holds, or give up after `max_polls`.
##
## Returns whether it held. Everything in this suite waits on an observable
## outcome rather than on a frame count: a test that pumps a fixed number of
## frames and then asserts is a test that fails on a loaded machine only.
func _pump_until(condition: Callable, max_polls: int = 240) -> bool:
	for _i in max_polls:
		if condition.call():
			return true
		for peer in _peers:
			peer.poll()
		await process_frame
	return condition.call()


func _new_session() -> CampaignSession:
	var session = Session.new("Loopback")
	var gm := session.add_seat("Rodri")
	session.set_gm(gm)
	return session


# --- Hosting ---------------------------------------------------------------

## A port already in use must be reported, not swallowed.
##
## This is the failure that otherwise looks exactly like a hang: create_server()
## returns ERR_CANT_CREATE and, unchecked, the GM sees an app that simply never
## accepts anyone.
func _test_host_reports_a_port_in_use() -> void:
	_session = _new_session()
	_host = _track(Transport.new())
	check_eq(_host.host(_session, PORT), OK, "the host starts on a free port")
	check_true(_host.is_connected_to_table(), "the host counts as at the table immediately")
	check_eq(_host.local_role(), Transport.Role.GM, "the hosting device is the GM")

	# The engine logs "Couldn't create an ENet host" here. That is the failure
	# being provoked, not a fault in the suite.
	var second = Transport.new()
	var reported := []
	second.transport_error.connect(func(message: String): reported.append(message))
	var result: int = second.host(_new_session(), PORT)
	check_ne(result, OK, "hosting twice on one port fails rather than hanging")
	check_eq(reported.size(), 1, "and says so")
	check_true(String(reported[0]).contains(str(PORT)), "the message names the port")
	second.leave()


# --- Handshake -------------------------------------------------------------

func _test_handshake_seats_a_new_player() -> void:
	var seated := []
	_host.player_connected.connect(func(player_id: String, is_reconnect: bool): seated.append([player_id, is_reconnect]))

	_client = _track(Transport.new())
	var welcomed := []
	_client.player_connected.connect(func(player_id: String, is_reconnect: bool): welcomed.append([player_id, is_reconnect]))

	check_eq(_client.join("127.0.0.1", PORT, "", "Alice"), OK, "the client starts connecting")
	var arrived := await _pump_until(func(): return welcomed.size() > 0)
	check_true(arrived, "the client is welcomed")
	if not arrived:
		return

	check_true(_client.is_connected_to_table(), "the client is at the table once welcomed")
	check_eq(_client.local_role(), Transport.Role.PLAYER, "the joining device is a player")
	check_eq(seated.size(), 1, "the host saw one player connect")
	check_false(bool(seated[0][1]), "a player with no id is a new arrival, not a reconnect")

	var player_id := String(welcomed[0][0])
	check_false(player_id.is_empty(), "the client is told its permanent id")
	check_eq(player_id, String(seated[0][0]), "both ends agree on that id")
	check_eq(_session.seats.size(), 2, "the host seated them")
	check_eq(
		String(_session.seat_for(player_id).get("player_name", "")), "Alice",
		"the seat carries the name they gave"
	)
	check_true(
		AlternityNum.as_int(_session.seat_for(player_id).get("last_seen", 0)) > 0,
		"connecting records last_seen"
	)
	check_eq(_host.connected_players(), [player_id], "the host lists them as connected")

	# A first-time join is worth a log line.
	var joins := 0
	for event in _session.events:
		if String(event.get("kind", "")) == Session.EVENT_JOIN:
			joins += 1
	check_eq(joins, 1, "the arrival is logged once")


# --- Rolls -----------------------------------------------------------------

## The load-bearing rule: a roll travels as a settled fact.
##
## Nothing here re-rolls or re-simulates. The faces the player saw are the faces
## the GM sees, which is also how physical dice at a table work.
func _test_roll_travels_as_a_fact() -> void:
	var received := []
	_host.roll_received.connect(func(player_id: String, roll: Dictionary): received.append([player_id, roll]))

	var settled := {
		"notation": "d20+d4",
		"dice": [17, 3],
		"total": 20,
		"label": "Action check",
		"source": "physical",
	}
	_client.send_roll(settled)
	var arrived := await _pump_until(func(): return received.size() > 0)
	check_true(arrived, "the roll reaches the GM")
	if not arrived:
		return

	var roll: Dictionary = received[0][1]
	check_eq(AlternityNum.as_int(roll.get("total", 0)), 20, "the total arrives unchanged")
	check_eq(String(roll.get("source", "")), "physical", "the source of the faces is preserved")

	# JSON has one number type, so the faces arrive as 17.0 and 3.0 -- exactly as
	# they do coming back off disk. Read them the way a consumer does rather than
	# comparing the raw Variants, which is the check that would pass here and
	# still leave the GM's feed showing "17.0".
	var parsed := RollResult.from_dict(roll)
	check_eq(parsed.dice, [17, 3] as Array[int], "the individual faces arrive, so the GM sees what the player saw")
	check_eq(parsed.total, 20, "and rebuild into the same result the player saw")
	check_eq(parsed.notation, "d20+d4", "with the notation that produced them")

	var logged: Dictionary = _session.events[_session.events.size() - 1]
	check_eq(String(logged.get("kind", "")), Session.EVENT_ROLL, "the roll is appended to the campaign log")
	check_eq(String(logged.get("player_id", "")), String(received[0][0]), "attributed to the player who rolled")
	check_eq(
		AlternityNum.as_int(logged.get("payload", {}).get("total", 0)), 20,
		"with the settled total, not a re-rolled one"
	)


# --- Chat ------------------------------------------------------------------

func _test_chat_and_private_lines() -> void:
	var heard := []
	_host.chat_received.connect(func(player_id: String, text: String, to: String): heard.append([player_id, text, to]))

	_client.send_chat("we take the left corridor")
	var arrived := await _pump_until(func(): return heard.size() > 0)
	check_true(arrived, "table chat reaches the GM")
	if not arrived:
		return
	check_eq(String(heard[0][1]), "we take the left corridor", "the text arrives intact")
	check_eq(String(heard[0][2]), "", "a table-wide line names no recipient")

	var gm_id := String(_session.gm_seat().get("player_id", ""))
	_client.send_chat("can I check for traps quietly?", gm_id)
	arrived = await _pump_until(func(): return heard.size() > 1)
	check_true(arrived, "a private line reaches the GM")
	if not arrived:
		return
	check_eq(String(heard[1][2]), gm_id, "and is marked as addressed to the GM")

	var logged: Dictionary = _session.events[_session.events.size() - 1]
	check_eq(
		String(logged.get("payload", {}).get("to", "")), gm_id,
		"the log records who a private line was for, so it is not mistaken for table chat later"
	)


# --- GM to player ----------------------------------------------------------

## An AP award is an ordinary event as far as the wire is concerned, which is
## what keeps the GM from needing a message kind per kind of thing that happens.
func _test_gm_events_reach_the_player() -> void:
	var events := []
	_client.event_received.connect(func(event: Dictionary): events.append(event))
	var player_id := String(_host.connected_players()[0])

	var awarded: Dictionary = _session.award_ap(player_id, 3, Session.AP_REASON_HEROISM)
	_host._deliver(awarded)
	var arrived := await _pump_until(func(): return events.size() > 0)
	check_true(arrived, "the award reaches the player device")
	if not arrived:
		return

	check_eq(String(events[0].get("kind", "")), Session.EVENT_AP_AWARD, "as an ap_award event")
	check_eq(AlternityNum.as_int(events[0].get("payload", {}).get("amount", 0)), 3, "carrying the amount")
	check_eq(
		String(events[0].get("payload", {}).get("reason", "")), Session.AP_REASON_HEROISM,
		"and the reason, which is what makes it readable a month later"
	)
	check_eq(
		AlternityNum.as_int(events[0].get("seq", 0)), AlternityNum.as_int(awarded.get("seq", 0)),
		"with the host's sequence number, not one the client invented"
	)
	check_eq(_client.last_seen_seq(), AlternityNum.as_int(awarded.get("seq", 0)),
		"the client tracks how far its log has got")


# --- Checks ----------------------------------------------------------------

## The round trip: a player asks, the GM sets the difficulty, the answer comes
## back. The dice are thrown after this, on the player's device.
func _test_check_round_trip() -> void:
	var Check = preload("res://scripts/core/session/skill_check.gd")
	var player_id := String(_host.connected_players()[0])

	var asked := []
	_host.check_requested.connect(func(from: String, check: Dictionary): asked.append([from, check]))
	var ruled := []
	_client.check_ruled.connect(func(check: Dictionary): ruled.append(check))

	var request = Check.request(player_id, {"id": 1}, {"ordinary": 12, "good": 6, "amazing": 3, "step": 1}, "Athletics - Climb")
	_client.request_check(request.to_dict())
	var arrived := await _pump_until(func(): return asked.size() > 0)
	check_true(arrived, "the request reaches the GM")
	if not arrived:
		return

	var received: Dictionary = asked[0][1]
	check_eq(String(asked[0][0]), player_id, "the GM knows who asked")
	check_eq(String(received.get("skill_label", "")), "Athletics - Climb", "and what they want to attempt")
	check_eq(AlternityNum.as_int(received.get("ordinary", 0)), 12, "and the score to roll against")
	check_eq(AlternityNum.as_int(received.get("player_step", 0)), 1, "and the steps the character already carries")
	check_eq(AlternityNum.as_int(received.get("gm_step", 0)), 0, "with nothing from the GM yet")

	# The GM rules on it.
	var ruling = Check.from_dict(received)
	check_true(ruling.rule(2, "the ledge is wet"), "the GM sets a step")
	_host.send_ruling(ruling.to_dict(), player_id)
	arrived = await _pump_until(func(): return ruled.size() > 0)
	check_true(arrived, "the ruling comes back")
	if not arrived:
		return

	var answered = Check.from_dict(ruled[0])
	check_eq(answered.check_id, request.check_id, "answering the check that was asked")
	check_eq(answered.gm_step, 2, "with the GM's steps")
	check_eq(answered.reason, "the ledge is wet", "and their reason")
	check_eq(answered.player_step, 1, "the character's own steps came back untouched")
	# Both halves, which is the number the tray throws against.
	check_eq(answered.total_step(), 3, "and the total is both contributions")
	check_true(answered.is_rollable(), "the check is ready to roll")


## A device must not be able to ask as somebody else. The asker is whoever the
## socket says it is, not whoever the message claims -- otherwise a ruling meant
## for one player could be steered at another.
func _test_gm_calls_for_a_check() -> void:
	var Check = preload("res://scripts/core/session/skill_check.gd")
	var real_id := String(_host.connected_players()[0])

	var asked := []
	_host.check_requested.connect(func(from: String, check: Dictionary): asked.append([from, check]))
	var spoofed = Check.request("somebody-else-entirely", {"id": 1}, {"ordinary": 10, "step": 0}, "Athletics")
	_client.request_check(spoofed.to_dict())
	var arrived := await _pump_until(func(): return asked.size() > 0)
	check_true(arrived, "the spoofed request still arrives")
	if arrived:
		check_eq(String(asked[0][0]), real_id, "but the GM is told who really sent it")
		check_eq(
			String(asked[0][1].get("player_id", "")), real_id,
			"and the check itself is corrected before the GM sees it"
		)

	# The other direction: the GM calls for a check nobody asked for.
	var called := []
	_client.check_ruled.connect(func(check: Dictionary): called.append(check))
	var call = Check.call_for("Awareness - Perception", 1, "the corridor is dark", 12)
	_host.send_ruling(call.to_dict(), real_id)
	arrived = await _pump_until(func(): return called.size() > 0)
	check_true(arrived, "a called check reaches the player")
	if not arrived:
		return

	var incoming = Check.from_dict(called[called.size() - 1])
	check_eq(incoming.origin, Check.ORIGIN_GM, "marked as the GM asking")
	check_eq(incoming.gm_step, 1, "with the step already set")
	check_eq(incoming.ordinary, 0, "and no score, which the GM does not have")
	check_false(incoming.is_rollable(), "so it is not rollable until the player supplies one")
	check_true(incoming.accept({"ordinary": 11, "step": 0}), "the player's device supplies it")
	check_true(incoming.is_rollable(), "and then it can be rolled")

	# Called to the whole table rather than one seat.
	var broadcast_count: int = called.size()
	_host.send_ruling(Check.call_for("Awareness", 0).to_dict())
	arrived = await _pump_until(func(): return called.size() > broadcast_count)
	check_true(arrived, "a check called to the whole table reaches a player")


# --- The fight -------------------------------------------------------------

## The round goes out whole, and the action checks come back.
##
## Sent whole rather than diffed on purpose: it is a small dictionary that
## changes a few times a round, and sending it entire means a player joining
## mid-fight needs no catch-up path at all -- which this test checks by having
## the client read a round it never saw the start of.
func _test_the_round_travels() -> void:
	var Round = preload("res://scripts/core/session/action_round.gd")
	var player_id := String(_host.connected_players()[0])

	var seen := []
	_client.round_updated.connect(func(data: Dictionary): seen.append(data))

	var fight = Round.new()
	fight.add_combatant(player_id, "Alice", 3)
	fight.add_combatant("gm-thug", "Thug", 1, Round.KIND_NPC)
	_host.send_round(fight.to_dict())

	var arrived := await _pump_until(func(): return seen.size() > 0)
	check_true(arrived, "the round reaches the player")
	if not arrived:
		return

	var received = Round.from_dict(seen[0])
	check_eq(received.round_id, fight.round_id, "as the same round")
	check_eq(received.combatants.size(), 1, "scoped to the player's own combatant (hiding NPCs and initiative order)")
	check_false(received.has_combatant("gm-thug"), "NPC combatant is not leaked to players in round updates")
	check_true(received.awaiting_checks().has(player_id), "and knows it is waiting on this player")

	# The answer comes back, and the host is told whose it is by the socket
	# rather than by the message -- a device must not roll initiative for
	# somebody else.
	var answered := []
	_host.action_check_received.connect(func(from: String, result: Dictionary): answered.append([from, result]))
	_client.send_action_check({
		"round_id": fight.round_id,
		"degree": "Good",
		"check_score": 13,
		"roll": 6,
		"critical": false,
	})
	arrived = await _pump_until(func(): return answered.size() > 0)
	check_true(arrived, "the action check reaches the GM")
	if not arrived:
		return

	check_eq(String(answered[0][0]), player_id, "attributed to the player who rolled it")
	var result: Dictionary = answered[0][1]
	check_eq(String(result.get("degree", "")), "Good", "carrying the degree that sets their phase")
	check_eq(AlternityNum.as_int(result.get("check_score", 0)), 13, "and the score that orders it")
	check_eq(AlternityNum.as_int(result.get("roll", 0)), 6, "and what the dice showed")

	# The GM records it and pushes the round again; the client should now see
	# itself scheduled rather than owed.
	fight.record_check(player_id, "Good", 13, 6)
	fight.record_check("gm-thug", "Ordinary", 9, 12)
	fight.start()
	_host.send_round(fight.to_dict())
	arrived = await _pump_until(func(): return seen.size() > 1)
	check_true(arrived, "the started round reaches the player")
	if not arrived:
		return

	var running = Round.from_dict(seen[seen.size() - 1])
	check_eq(running.phase(), "amazing", "which opens at the Amazing phase")
	check_false(running.awaiting_checks().has(player_id), "and owes nothing further")
	var acting: Array = []
	for entry in running.acting_in("good"):
		acting.append(String(entry["id"]))
	check_true(acting.has(player_id), "the player acts in the phase they earned")

	# A dodge travels on its own, before the attack it is defending against --
	# the GM rolls the attacks, so the penalty has to be in their hands first.
	var dodges := []
	_host.defence_declared.connect(func(from: String, data: Dictionary): dodges.append([from, data]))
	_client.send_defence({
		"round_id": fight.round_id,
		"kind": "dodge",
		"degree": "Good",
		"roll": 5,
	})
	arrived = await _pump_until(func(): return dodges.size() > 0)
	check_true(arrived, "the dodge reaches the GM")
	if not arrived:
		return
	check_eq(String(dodges[0][0]), player_id, "attributed by the socket, not by the message")
	check_eq(String((dodges[0][1] as Dictionary).get("degree", "")), "Good", "carrying how well it was rolled")
	check_eq(String((dodges[0][1] as Dictionary).get("kind", "")), "dodge", "and what kind of defence it was")

	# Ending the fight is an empty round, which is how a client knows to put the
	# board away rather than leaving a stale one on screen.
	_host.send_round({})
	arrived = await _pump_until(func(): return seen.size() > 3 or (seen.size() > 2 and (seen[seen.size() - 1] as Dictionary).is_empty()))
	check_true(arrived, "ending the fight reaches the player")
	if arrived:
		check_true((seen[seen.size() - 1] as Dictionary).is_empty(), "as an empty round")


# --- Reconnect -------------------------------------------------------------

## The checkpoint: a mid-session reconnect that loses nothing.
##
## The player drops, the table carries on, and rejoining replays exactly the gap.
## This is what the stable player_id and the append-only sequence are both for.
func _test_reconnect_replays_the_gap() -> void:
	var player_id := String(_host.connected_players()[0])
	var seq_before: int = _client.last_seen_seq()

	var dropped := []
	_host.player_disconnected.connect(func(id: String): dropped.append(id))

	_client.leave()
	var noticed := await _pump_until(func(): return dropped.size() > 0)
	check_true(noticed, "the host notices the player drop")
	check_eq(String(dropped[0]) if noticed else "", player_id, "and names them by their stable id")
	check_eq(_host.connected_players().size(), 0, "the host no longer lists them as connected")
	# The seat stays. A campaign is not a lobby; dropping out is not leaving.
	check_true(_session.has_seat(player_id), "their seat survives the disconnection")

	# The table carries on without them.
	_host.broadcast_event(Session.EVENT_NOTE, "", {"text": "the door gives way"})
	_host.broadcast_event(Session.EVENT_NOTE, "", {"text": "something moves inside"})
	# A private line between the GM and itself is after the same sequence mark,
	# but Alice was never entitled to receive it live and must not get it through
	# reconnect replay either.
	var gm_id := String(_session.gm_seat().get("player_id", ""))
	_host.broadcast_event(Session.EVENT_CHAT, gm_id, {"text": "private planning", "to": gm_id})
	var missed_count := 2

	# Next week, a new process and a typed address. The client does not know the
	# campaign until the host introduces it, then selects the matching saved id.
	_client = _track(Transport.new())
	var welcomed := []
	_client.player_connected.connect(func(id: String, is_reconnect: bool): welcomed.append([id, is_reconnect]))
	var replayed := []
	_client.events_replayed.connect(func(events: Array): replayed.append(events))

	_client.join("127.0.0.1", PORT, "", "Alice", 0, {
		_session.campaign_id: {"player_id": player_id, "last_seq": seq_before},
	})
	var back := await _pump_until(func(): return welcomed.size() > 0 and replayed.size() > 0)
	check_true(back, "the player rejoins and is replayed to")
	if not back:
		return

	check_true(bool(welcomed[0][1]), "the host recognises them as a reconnect, not a new player")
	check_eq(String(welcomed[0][0]), player_id, "and hands back the same stable id")
	check_eq(_session.seats.size(), 2, "reconnecting does not add a second seat")

	var events: Array = replayed[0]
	check_eq(events.size(), missed_count, "exactly what was missed is replayed")
	check_eq(
		AlternityNum.as_int(events[0].get("seq", 0)), seq_before + 1,
		"replay starts at the event after the last one the client saw"
	)
	check_eq(
		String(events[events.size() - 1].get("payload", {}).get("text", "")), "something moves inside",
		"and excludes private lines the player could not see live"
	)
	check_eq(_client.last_seen_seq(), seq_before + 2, "the client advances through the visible replay")

	# A client that never dropped asks from where it is and gets nothing, which
	# is the case that a naive "replay everything" would get wrong.
	var idle = _track(Transport.new())
	var idle_replays := []
	var idle_welcomes := []
	idle.events_replayed.connect(func(events_in: Array): idle_replays.append(events_in))
	idle.player_connected.connect(func(_id: String, _r: bool): idle_welcomes.append(true))
	idle.join("127.0.0.1", PORT, "", "Bob", _session.last_seq())
	var joined := await _pump_until(func(): return idle_welcomes.size() > 0)
	check_true(joined, "a second player joins")
	# Give any replay that was going to arrive a chance to.
	await _pump_until(func(): return false, 20)
	check_eq(idle_replays.size(), 0, "a client already up to date is replayed nothing")
	_untrack(idle)
	await _pump_until(func(): return _host.connected_players().size() == 1)


# --- Refusal ---------------------------------------------------------------

func _test_unknown_player_can_be_refused() -> void:
	_host.allow_new_players = false
	var seats_before: int = _session.seats.size()

	var stranger = _track(Transport.new())
	var refusals := []
	var welcomes := []
	stranger.transport_error.connect(func(message: String): refusals.append(message))
	stranger.player_connected.connect(func(_id: String, _r: bool): welcomes.append(true))
	stranger.join("127.0.0.1", PORT, "", "Uninvited")

	var refused := await _pump_until(func(): return refusals.size() > 0)
	check_true(refused, "an unknown player is refused when the GM has closed the table")
	check_eq(welcomes.size(), 0, "and is never welcomed")
	check_eq(_session.seats.size(), seats_before, "no seat is created for them")
	check_false(stranger.is_connected_to_table(), "the stranger is not at the table")
	_untrack(stranger)

	# Closing the table is about strangers, not about locking out the people
	# already playing: a seat that exists still gets in.
	var known := String(_session.seats[1].get("player_id", ""))
	var returning = _track(Transport.new())
	var back := []
	returning.player_connected.connect(func(id: String, is_reconnect: bool): back.append([id, is_reconnect]))
	returning.join("127.0.0.1", PORT, known, "Alice", _session.last_seq())
	var admitted := await _pump_until(func(): return back.size() > 0)
	check_true(admitted, "a player who already has a seat gets in with the table closed")
	if admitted:
		check_true(bool(back[0][1]), "and is recognised as a reconnect")
		check_eq(String(back[0][0]), known, "keeping the same stable id")
	_untrack(returning)

	_host.allow_new_players = true


## A saved address is not a promise about who is behind it.
##
## Cold-start recovery dials whatever the player last joined. If that machine is
## now running a different campaign -- another GM on the same Wi-Fi, or the same
## GM having moved on to another game -- resuming in the background must not
## quietly seat the player at a table nobody invited them to.
func _test_a_moved_table_is_not_joined_by_accident() -> void:
	var seats_before: int = _session.seats.size()

	var resuming = _track(Transport.new())
	var refusals := []
	var welcomes := []
	resuming.transport_error.connect(func(message: String): refusals.append(message))
	resuming.player_connected.connect(func(_id: String, _r: bool): welcomes.append(true))
	resuming.join("127.0.0.1", PORT, "", "Alice", 0, {}, "not-the-campaign-that-is-here")

	var refused := await _pump_until(func(): return refusals.size() > 0)
	check_true(refused, "resuming onto a different campaign is refused")
	check_eq(welcomes.size(), 0, "and the player is never welcomed there")
	check_eq(_session.seats.size(), seats_before, "no unsolicited seat is created at the other table")
	check_false(
		resuming.can_reconnect(),
		"and the retry loop stops rather than hammering a stranger's GM"
	)
	_untrack(resuming)


## A peer id is an implementation detail of one connection. Nothing above the
## transport may ever see one, or reconnect would break the moment ENet handed
## out a different number.
func _test_peer_ids_never_escape() -> void:
	for player_id in _host.connected_players():
		check_eq(String(player_id).length(), 32, "connected players are reported as 32-hex ids")
		check_false(String(player_id).is_valid_int(), "never as a peer number")
	for event in _session.events:
		var who := String(event.get("player_id", ""))
		check_false(who.is_valid_int() and not who.is_empty(), "no log event is attributed to a peer id")


## A long offline gap can easily exceed MAX_PACKET_BYTES when serialized as one
## JSON array. Replay must split into ordered chunks below the packet cap so a
## reconnecting player never loses their history silently.
func _test_large_reconnect_replay_chunks_above_packet_limit() -> void:
	var player_id: String = _client.local_player_id()
	var seq_before: int = _session.last_seq()

	_untrack(_client)
	await _pump_until(func(): return _host.connected_players().is_empty())

	# Append 2,000 realistic roll events so an unchunked MSG_REPLAY packet
	# exceeds MAX_PACKET_BYTES (2 MiB).
	var padding := "x".repeat(1200)
	var count := 2000
	for i in count:
		_session.append_roll(player_id, {
			"label": "Awareness #%d" % i,
			"notation": "d20+d0",
			"total": (i % 20) + 1,
			"dice": [(i % 20) + 1],
			"detail": padding,
		})

	var missed: Array = _session.visible_events_since(player_id, seq_before)
	var single_packet_bytes := JSON.stringify({"kind": Transport.MSG_REPLAY, "events": missed}).to_utf8_buffer().size()
	check_true(
		single_packet_bytes > Transport.MAX_PACKET_BYTES,
		"test fixture exceeds MAX_PACKET_BYTES as a single packet (%d bytes)" % single_packet_bytes
	)

	var chunks := Transport.chunk_replay_events(missed)
	check_true(chunks.size() > 1, "chunk_replay_events splits large history into multiple chunks")
	var all_under_cap := true
	for chunk in chunks:
		var bytes := JSON.stringify({"kind": Transport.MSG_REPLAY, "events": chunk}).to_utf8_buffer().size()
		if bytes > Transport.MAX_PACKET_BYTES:
			all_under_cap = false
			break
	check_true(all_under_cap, "every replay chunk serializes under MAX_PACKET_BYTES")

	_client = _track(Transport.new())
	var welcomed := []
	var received: Array = []
	var chunk_count := [0]
	var live_chat := []
	_client.player_connected.connect(func(id: String, is_reconnect: bool): welcomed.append([id, is_reconnect]))
	_client.events_replayed.connect(func(events: Array):
		chunk_count[0] += 1
		received.append_array(events)
	)
	_client.chat_received.connect(func(_who: String, text: String, _to: String): live_chat.append(text))

	_client.join("127.0.0.1", PORT, player_id, "Alice", seq_before)
	var replayed_all := await _pump_until(func(): return welcomed.size() > 0 and received.size() >= count, 600)
	check_true(replayed_all, "reconnecting client receives full >2 MiB replay over real ENet")
	check_eq(received.size(), count, "all 2,000 missed events arrived")
	check_true(chunk_count[0] > 1, "large replay arrived across multiple MSG_REPLAY packets")

	var ordered := received.size() == count
	for i in received.size():
		if AlternityNum.as_int(received[i].get("seq", -1)) != seq_before + 1 + i:
			ordered = false
			break
	check_true(ordered, "replayed events preserve exact monotonic sequence order")
	check_eq(_client.last_seen_seq(), seq_before + count, "client last_seen_seq advances to the final replayed event")

	_host.send_chat("after large replay")
	var got_live := await _pump_until(func(): return live_chat.has("after large replay"))
	check_true(got_live, "subsequent live messages still arrive after chunked replay")


## Mobile app-switching resilience:
##  1. PEER_TIMEOUT_MIN_MS itself (not only MAX) must exceed a quick app switch
##     because ENet hits timeout_limit in ~1s on low-RTT LAN Wi-Fi.
##  2. A server-initiated disconnect fires `peer_disconnected` while Godot still
##     reports CONNECTION_CONNECTED; `needs_reconnect()` must already be true
##     inside the `transport_error` callback so TableSession schedules reconnect.
##  3. `probe_connection()` answers via MSG_PING/MSG_PONG on a live link and
##     marks a silently-dead socket for reconnect when the host stops answering.
func _test_mobile_timeout_disconnect_and_liveness_probe() -> void:
	check_true(
		Transport.PEER_TIMEOUT_MIN_MS >= 300_000,
		"LAN minimum peer timeout covers multi-minute mobile app switches"
	)

	# Liveness probe succeeds on a healthy connection.
	_client.probe_connection(1_000)
	check_true(_client._probe_deadline_msec > 0, "probe_connection arms a liveness deadline")
	var answered := await _pump_until(func(): return _client._probe_deadline_msec == 0)
	check_true(answered, "live host answers MSG_PING with MSG_PONG and clears the probe")
	check_true(_client.is_connected_to_table(), "healthy connection stays open after probe")

	# Server-initiated disconnect must make needs_reconnect() true *inside* the
	# transport_error signal (matching the race that stranded mobile clients).
	var saw_needs_reconnect := [false]
	var on_err := func(_msg: String):
		saw_needs_reconnect[0] = _client.needs_reconnect()
	_client.transport_error.connect(on_err)

	var peer_id := AlternityNum.as_int(_host._player_to_peer.get(_client.local_player_id(), 0))
	check_true(peer_id > 0, "host knows the client's current peer id")
	_host._peer.disconnect_peer(peer_id)
	var dropped := await _pump_until(func(): return not _client.is_connected_to_table())
	check_true(dropped, "server-initiated disconnect reaches the client")
	check_true(
		saw_needs_reconnect[0],
		"needs_reconnect() is already true inside transport_error on server disconnect"
	)
	_client.transport_error.disconnect(on_err)

	# Reconnecting re-establishes the seat cleanly.
	var reconnected := []
	var on_reconn := func(_pid: String, is_rec: bool): reconnected.append(is_rec)
	_client.player_connected.connect(on_reconn)
	check_eq(_client.reconnect(), OK, "client reopens the socket after server disconnect")
	var back := await _pump_until(func(): return not reconnected.is_empty())
	check_true(back, "client reconnects to the host")
	if back:
		check_true(bool(reconnected[0]), "host recognises the returning seat")
	_client.player_connected.disconnect(on_reconn)

	# Silent dead socket (OS killed UDP socket / host frozen): probe expires and
	# marks the transport for reconnect without waiting minutes for ENet.
	var probe_errors := []
	var on_probe_err := func(msg: String): probe_errors.append(msg)
	_client.transport_error.connect(on_probe_err)
	_client.probe_connection(200)
	_client._probe_deadline_msec = Time.get_ticks_msec() - 1
	_client.poll()
	check_false(_client.is_connected_to_table(), "expired liveness probe closes the stale socket")
	check_true(_client.needs_reconnect(), "and immediately marks the client for reconnect")
	check_true(probe_errors.size() > 0, "and notifies listeners so TableSession schedules retry")
	_client.transport_error.disconnect(on_probe_err)
