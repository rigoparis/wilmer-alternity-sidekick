class_name EnetTransport
extends NetTransport
##
## NetTransport over ENet on a local network. The GM device hosts; players join.
##
## Built on ENetMultiplayerPeer's packet interface rather than on MultiplayerAPI
## and @rpc, for three reasons:
##
##   * There is no scene to replicate. The whole protocol is seven message kinds
##     over an already-serialisable document; RPC's authority model, spawners and
##     synchronizers would all be scaffolding around a Dictionary.
##   * MultiplayerAPI is scoped to a SceneTree branch, so putting a host and a
##     client in one process means two scoped APIs and two node subtrees. With
##     raw packets it is two objects, which is what makes the two-peer test in
##     smoke_enet_transport possible at all.
##   * This class stays RefCounted and headless, like the rest of core/.
##
## Polling is explicit. Pass a SceneTree to _init() and the transport polls
## itself each frame; pass nothing and the caller drives poll(), which is what
## the tests do so that they are deterministic rather than frame-timed.
##
## The two rules NetTransport exists to enforce are enforced here:
##
##   1. A peer id never leaves this class. Peers are mapped to player_ids by the
##      handshake and only the stable id is emitted upward.
##   2. Rolls arrive as settled facts and are logged, never re-rolled.
##

## Bumped when the message shapes change. A peer speaking a different version is
## refused with a reason rather than left to misparse packets.
const PROTOCOL_VERSION := 2

## The port the GM hosts on unless told otherwise. Chosen in the dynamic range,
## clear of anything registered.
const DEFAULT_PORT := 47811

const MAX_CLIENTS := 16

## ENet disconnects on LAN as soon as `PEER_TIMEOUT_MIN_MS` elapses once a
## reliable packet (including ENet's own periodic ping) reaches
## `PEER_TIMEOUT_LIMIT` retries -- which takes under two seconds on low-RTT Wi-Fi.
## Mobile apps stop polling while Android suspends them, so `PEER_TIMEOUT_MIN_MS`
## itself must cover typical app switches (messages, PDFs, calls) rather than
## relying on `PEER_TIMEOUT_MAX_MS`. Five minutes keeps ordinary switches alive
## without dropping the peer; `probe_connection()` detects genuinely dead sockets
## within seconds as soon as the app returns to the foreground.
const PEER_TIMEOUT_LIMIT := 32
const PEER_TIMEOUT_MIN_MS := 300_000
const PEER_TIMEOUT_MAX_MS := 600_000
const PEER_PING_INTERVAL_MS := 2_000

## Application-level liveness check used on app resume and during idle foreground
## play so a silently dropped mobile socket is replaced quickly despite the long
## ENet timeout window above.
const LIVENESS_TIMEOUT_MS := 3_000
const FOREGROUND_PROBE_INTERVAL_MS := 15_000
## Ceiling for an initial connect or reconnect handshake before expiring a
## stalled socket (e.g. while mobile Wi-Fi is still waking up after app switch).
const CONNECT_TIMEOUT_MS := 5_000

# Message kinds. The client speaks the first three; the host speaks the rest.
const MSG_HELLO := "hello"
const MSG_TABLE_INFO := "table_info"
const MSG_ROLL := "roll"
const MSG_CHAT := "chat"

## A player device telling the GM what their hero's numbers are now.
##
## Snapshot on change, not live sync. MULTIPLAYER.md leaves the choice open and
## this is the cheaper half: a snapshot is one message when something actually
## changes, where live sync would make every CharacterDoc signal a network
## event -- and the GM only ever reads these numbers, so there is nothing a live
## connection would buy.
const MSG_CHARACTER := "character"

## A player asking to attempt a skill, and the GM's answer.
##
## Two messages rather than one because they travel in opposite directions and
## mean different things: a request is "may I, and how hard is it", a ruling is
## "here is the step". A GM calling for a check unprompted sends a ruling with no
## request in front of it, which is exactly what a ruling already is.
const MSG_CHECK_REQUEST := "check_request"
const MSG_CHECK_RULING := "check_ruling"
const MSG_CHECK_DISMISS := "check_dismiss"
const MSG_DURABILITY_REQUEST := "durability_request"
const MSG_DURABILITY_RULING := "durability_ruling"

## The fight. The host owns the round and sends it whole on every change; a
## player device answers with its action check when one is owed.
const MSG_ROUND := "round"
const MSG_ROSTER := "roster"
signal roster_changed
const MSG_ACTION_CHECK := "action_check"

## A player declared a dodge, and how well they rolled it.
##
## Client to host, and it has to arrive before the next attack rather than with
## it: a dodge is a step penalty on everyone shooting at them for the rest of the
## round, and the GM is the one who rolls those attacks. A parry travels the
## other way, on the attack result, because it answers one attack rather than
## the round.
const MSG_DEFENCE := "defence"
const MSG_POSTPONE := "postpone"
const MSG_PHASE_COMMIT := "phase_commit"
const MSG_PHASE_COMMITTED := "phase_committed"
const MSG_CANCEL_ATTACK := "cancel_attack"

## An attack, and what the target made of it. Two messages because they travel
## in opposite directions and mean different things: one is a settled fact about
## what the attacker did, the other a settled fact about what it cost.
const MSG_ATTACK := "attack"
const MSG_ATTACK_RESULT := "attack_result"
const MSG_BUFF := "buff"
const MSG_WELCOME := "welcome"
const MSG_DENIED := "denied"
const MSG_EVENT := "event"
const MSG_REPLAY := "replay"
const MSG_PING := "ping"
const MSG_PONG := "pong"

## Address a private line to the GM without knowing which seat that is.
##
## A player device is never told the seat list -- it has no business holding one
## -- so it cannot name the GM's player_id. The host resolves this on arrival, so
## what lands in the log is the real seat id and a GM handover later does not
## leave a trail of messages addressed to a sentinel.
const TO_GM := "gm"

## Whether an unrecognised player_id is seated automatically.
##
## The GM's call, per MULTIPLAYER.md: a stranger on the Wi-Fi joining a campaign
## in progress is not the normal case. Off means only players who already have a
## seat can connect.
var allow_new_players: bool = true

const MAX_PACKETS_PER_POLL := 64
const MAX_PACKET_BYTES := 2 * 1024 * 1024

## Target ceiling for each MSG_REPLAY packet so long reconnect histories split
## cleanly below MAX_PACKET_BYTES while preserving strict event order.
const MAX_REPLAY_CHUNK_BYTES := 512 * 1024

var _peer: ENetMultiplayerPeer
var _session: CampaignSession
var _role: Role = Role.PLAYER

## Host side: peer id -> player_id. The only place the two are associated.
var _peer_to_player: Dictionary = {}
## Host side: player_id -> peer id, for addressing a private line.
var _player_to_peer: Dictionary = {}

## Client side: who this device is, and how far its log has got.
var _local_player_id: String = ""
var _local_player_name: String = ""

## Client side: what the welcome said the table was. A player joining by typed
## address has no idea which campaign it is until this arrives.
var _campaign_id: String = ""
var _campaign_name: String = ""
var _campaign_optional_rules: Dictionary = {}
var _campaign_supplements: Dictionary = {}
var _table_seats: Array = []
var _known_npcs: Array = []
var _since_seq: int = 0
var _handshaken: bool = false
## Campaign id -> {player_id, last_seq}. Kept on the client only. A manual IP
## join cannot choose the right claim until the host identifies its campaign.
var _reconnect_claims: Dictionary = {}
var _expected_campaign_id: String = ""
var _remote_address: String = ""
var _remote_port: int = DEFAULT_PORT
var _disconnect_reported: bool = false
var _socket_lost: bool = false
var _reconnect_blocked: bool = false
var _host_supports_ping: bool = false
var _last_host_rx_msec: int = 0
var _probe_deadline_msec: int = 0
var _probe_nonce: int = 0
var _connect_started_msec: int = -1
var connect_timeout_ms: int = CONNECT_TIMEOUT_MS


func _init() -> void:
	pass


# --- Hosting ---------------------------------------------------------------

## Start hosting `session` on `port`.
##
## The create_server() result is checked rather than assumed: a port already in
## use returns ERR_CANT_CREATE and otherwise looks exactly like a silent hang,
## which is the failure a GM would report as "it just does nothing".
func host(session: CampaignSession, port: int = DEFAULT_PORT) -> Error:
	leave()
	if session == null:
		transport_error.emit("Cannot host without a campaign")
		return ERR_INVALID_PARAMETER

	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_server(port, MAX_CLIENTS)
	if result != OK:
		transport_error.emit("Could not host on port %d (error %d). Another copy may already be running." % [port, result])
		return result

	_peer = peer
	_session = session
	_role = Role.GM
	_handshaken = true
	_bind_peer()
	return OK


# --- Joining ---------------------------------------------------------------

## Join a hosted session, identifying as `player_id` where possible.
##
## `player_id` is the id this device was given previously; the host matches it to
## an existing seat and answers is_reconnect. Pass "" only for a genuinely new
## player, who will be seated if the GM allows it.
##
## `since_seq` is the last sequence number this device already holds, so the host
## can replay only what was missed.
func join(
	address: String,
	port: int = DEFAULT_PORT,
	player_id: String = "",
	player_name: String = "",
	since_seq: int = 0,
	reconnect_claims: Dictionary = {},
	expected_campaign_id: String = ""
) -> Error:
	_close_peer()

	_role = Role.PLAYER
	_remote_address = address
	_remote_port = port
	_local_player_id = player_id
	_local_player_name = player_name
	_since_seq = since_seq
	_reconnect_claims = reconnect_claims.duplicate(true)
	_expected_campaign_id = expected_campaign_id
	_handshaken = false
	return _open_client()


## Reopen the last player connection without replacing this transport object.
## TableSession's signal wiring therefore survives a dropped socket.
func reconnect() -> Error:
	if _role != Role.PLAYER or _remote_address.is_empty():
		return ERR_UNCONFIGURED
	_close_peer()
	_handshaken = false
	return _open_client()


func can_reconnect() -> bool:
	return _role == Role.PLAYER and not _remote_address.is_empty()


func remote_address() -> String:
	return _remote_address


func remote_port() -> int:
	return _remote_port


## Update the host address/port for future reconnects (for example when LAN
## discovery locates the same campaign after the GM's Wi-Fi IP changed).
func update_remote_address(address: String, port: int = DEFAULT_PORT) -> void:
	var trimmed := address.strip_edges()
	if trimmed.is_empty():
		return
	_remote_address = trimmed
	_remote_port = port if port > 0 else DEFAULT_PORT


## A refusal can arrive over a healthy socket (for example, when app versions
## differ). Only retry when the socket itself is gone or could not be opened.
##
## `_socket_lost` is checked alongside `get_connection_status()` because Godot's
## ENetMultiplayerPeer emits `peer_disconnected` while its status is still
## CONNECTION_CONNECTED; checking status alone inside the signal handler misses
## server-initiated drops and timeouts and leaves the client stranded forever.
func needs_reconnect() -> bool:
	if _reconnect_blocked or not can_reconnect():
		return false
	return (
		_socket_lost
		or _peer == null
		or _peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED
	)


## True while an ENet client handshake is in flight (not yet connected or failed).
func is_connecting() -> bool:
	return (
		_role == Role.PLAYER
		and _peer != null
		and not _socket_lost
		and _peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTING
	)


## Send a lightweight ping to verify a still-open connection actually survived
## mobile suspension. If the host does not answer within `timeout_ms`, poll()
## closes the stale socket and raises the normal disconnect path so TableSession
## reconnects immediately instead of waiting minutes for ENet to notice.
func probe_connection(timeout_ms: int = LIVENESS_TIMEOUT_MS) -> void:
	if _role != Role.PLAYER or not is_connected_to_table() or not _host_supports_ping:
		return
	var now := Time.get_ticks_msec()
	if _probe_deadline_msec > 0 and now < _probe_deadline_msec:
		return
	_probe_nonce += 1
	_probe_deadline_msec = now + maxi(200, timeout_ms)
	_send_to_host({"kind": MSG_PING, "nonce": _probe_nonce})


func _open_client() -> Error:
	_socket_lost = false
	_reconnect_blocked = false
	_host_supports_ping = false
	_probe_deadline_msec = 0
	var now := Time.get_ticks_msec()
	_last_host_rx_msec = now
	_connect_started_msec = now
	var peer := ENetMultiplayerPeer.new()
	var result := peer.create_client(_remote_address, _remote_port)
	if result != OK:
		_socket_lost = true
		transport_error.emit("Could not reach %s:%d (error %d)" % [_remote_address, _remote_port, result])
		return result
	_peer = peer
	_bind_peer()
	return OK


func _bind_peer() -> void:
	_disconnect_reported = false
	_peer.set_transfer_mode(MultiplayerPeer.TRANSFER_MODE_RELIABLE)
	_peer.peer_connected.connect(_on_peer_connected)
	_peer.peer_disconnected.connect(_on_peer_disconnected)


func leave() -> void:
	_close_peer()
	_remote_address = ""
	_remote_port = DEFAULT_PORT
	_local_player_id = ""
	_local_player_name = ""
	_campaign_id = ""
	_campaign_name = ""
	_campaign_optional_rules.clear()
	_campaign_supplements.clear()
	_table_seats.clear()
	_known_npcs.clear()
	_since_seq = 0
	_reconnect_claims.clear()
	_expected_campaign_id = ""
	_socket_lost = false
	_reconnect_blocked = false
	_host_supports_ping = false
	_connect_started_msec = -1
	_probe_deadline_msec = 0
	_last_host_rx_msec = 0


func _close_peer() -> void:
	if _peer != null:
		_peer.close()
	_peer = null
	_session = null
	_peer_to_player.clear()
	_player_to_peer.clear()
	_handshaken = false
	_probe_deadline_msec = 0
	_connect_started_msec = -1


func is_connected_to_table() -> bool:
	if _peer == null or _socket_lost:
		return false
	if _role == Role.GM:
		return true
	# A client is not at the table until the handshake has answered: the socket
	# being up says nothing about whether the GM accepted the seat.
	return _handshaken and _peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func local_role() -> Role:
	return _role


func local_player_id() -> String:
	return _local_player_id


## The campaign at the other end. On the host this is the session it is serving;
## on a client it is what the welcome named, and empty until then.
func campaign_id() -> String:
	return _session.campaign_id if _session != null else _campaign_id


func campaign_name() -> String:
	return _session.display_name if _session != null else _campaign_name


## The optional rules this table plays with.
##
## Set by the welcome on a client. A player's character has to be brought into
## line with these before it is committed: several change ability limits and the
## starting skill budget, so a hero built under different ones has wrong numbers
## rather than different preferences.
func campaign_optional_rules() -> Dictionary:
	if _session != null:
		return _session.get_campaign_optional_rules()
	return _campaign_optional_rules.duplicate(true)


func campaign_supplements() -> Dictionary:
	if _session != null:
		return _session.get_campaign_supplements()
	return _campaign_supplements.duplicate(true)


## Public view of table seats known to this connection.
func table_seats() -> Array:
	if _session != null:
		return _session.public_seats(connected_players())
	return _table_seats.duplicate(true)


## NPCs the GM has explicitly marked "Known to players" (portrait, name, GM notes).
func known_npcs() -> Array:
	if _session != null:
		return _session.known_npcs_public()
	return _known_npcs.duplicate(true)


## Player ids currently connected. Host side; the GM's own seat is not among
## them because the GM is not a peer of itself.
func connected_players() -> Array:
	return _player_to_peer.keys()


# --- Pumping ---------------------------------------------------------------

## Advance the connection: deliver queued packets and raise signals.
##
## Safe to call when not connected, so a caller can drive it unconditionally
## from a _process without checking state first.
func poll() -> void:
	if _peer == null:
		return

	# Checked before pumping, not after. A client whose host has gone holds a
	# peer whose ENet host is already destroyed, and calling poll() on that logs
	# an engine error every frame for as long as the screen stays open.
	if _role == Role.PLAYER and (_socket_lost or _peer.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED):
		# Local state is kept: the whole point of a stable player_id is that
		# rejoining resumes rather than restarts.
		_socket_lost = true
		_handshaken = false
		_probe_deadline_msec = 0
		_report_disconnect()
		return

	_peer.poll()

	# Re-checked each turn: handling a packet can tear the session down --
	# leave() drops the peer -- and the condition would then dereference null.
	var processed := 0
	while _peer != null and _peer.get_available_packet_count() > 0 and processed < MAX_PACKETS_PER_POLL:
		processed += 1
		# Peer first, then the packet: get_packet_peer() reports the sender of
		# the packet still queued, and reading the packet advances past it.
		var from_peer := _peer.get_packet_peer()
		var raw := _peer.get_packet()
		if raw.size() > MAX_PACKET_BYTES:
			continue
		var message = _decode(raw)
		if typeof(message) != TYPE_DICTIONARY:
			# A malformed packet is data from somewhere else on the network, not
			# a fault of ours. Drop it rather than tearing the session down.
			continue
		if _role == Role.GM:
			_handle_as_host(from_peer, message)
		else:
			_handle_as_client(message)

	if _role == Role.PLAYER and _peer != null and not _socket_lost and not _reconnect_blocked:
		var now := Time.get_ticks_msec()
		if is_connected_to_table():
			if _host_supports_ping:
				if _probe_deadline_msec > 0:
					if now >= _probe_deadline_msec:
						_expire_stale_connection()
				elif _last_host_rx_msec > 0 and now - _last_host_rx_msec >= FOREGROUND_PROBE_INTERVAL_MS:
					probe_connection()
		elif _connect_started_msec >= 0 and now - _connect_started_msec >= connect_timeout_ms:
			# Socket hung in CONNECTION_CONNECTING or lost its handshake packet
			# (common right after mobile wake-up). Drop and let TableSession retry.
			_expire_stale_connection()


func _expire_stale_connection() -> void:
	_probe_deadline_msec = 0
	_close_peer()
	_socket_lost = true
	_report_disconnect()


# --- Sending ---------------------------------------------------------------

## Send a settled roll to the table.
##
## On the GM's own device this logs and broadcasts directly; on a player device
## it is sent to the host, which assigns the sequence number. Either way the
## faces are already decided -- nothing here re-rolls anything.
func send_roll(roll: Dictionary) -> void:
	if _role == Role.GM:
		_log_and_broadcast(CampaignSession.EVENT_ROLL, _gm_player_id(), roll)
		return
	_send_to_host({"kind": MSG_ROLL, "roll": roll})


## Push each connected player their own scoped view of the fight.
##
## Players never see NPCs, other combatants, or initiative order -- only the
## current round/phase and their own controlled combatants.
func send_round(round_data: Dictionary) -> void:
	if _role != Role.GM:
		push_error("EnetTransport.send_round is the host's job")
		return
	var round_obj: ActionRound = ActionRound.from_dict(round_data) if not round_data.is_empty() else null
	for peer_id in _peer_to_player:
		var pid := String(_peer_to_player[peer_id])
		var scoped: Dictionary = round_obj.to_player_dict(pid) if round_obj != null else {}
		_send_to_peer(int(peer_id), {"kind": MSG_ROUND, "round": scoped})
	send_roster()


func send_roster() -> void:
	if _role == Role.GM and _session != null:
		_send_to_peer(MultiplayerPeer.TARGET_PEER_BROADCAST, {
			"kind": MSG_ROSTER,
			"seats": _session.public_seats(connected_players()),
			"known_npcs": _session.known_npcs_public(),
			"optional_rules": _session.get_campaign_optional_rules(),
			"supplements": _session.get_campaign_supplements(),
		})


## Send a declared attack to the seat it lands on.
##
## Host side. Addressed rather than broadcast: an attack is between the GM and
## one character, and the rest of the table learns about it from the log.
func send_attack(attack: Dictionary, to_player_id: String) -> void:
	if _role != Role.GM:
		push_error("EnetTransport.send_attack is the host's job")
		return
	if _session == null:
		return
	_session.queue_attack(attack, to_player_id)
	var target := AlternityNum.as_int(_player_to_peer.get(to_player_id, 0))
	if target > 0:
		_send_to_peer(target, {"kind": MSG_ATTACK, "attack": _session.sanitize_attack_for_player(attack)})


## Report what an attack did to this character.
func send_attack_result(attack: Dictionary) -> void:
	if _role == Role.GM:
		return
	_send_to_host({"kind": MSG_ATTACK_RESULT, "attack": attack})


## Send a buff or beneficial skill (e.g. Fortitude) to an ally or the table.
func send_buff(target_player_id: String, buff: Dictionary) -> void:
	var copy := buff.duplicate(true)
	copy["target_player_id"] = target_player_id
	if _role == Role.GM:
		var event := _log_and_broadcast(CampaignSession.EVENT_BUFF, _gm_player_id(), copy)
		event_received.emit(event)
		return
	_send_to_host({"kind": MSG_BUFF, "target_player_id": target_player_id, "buff": copy})


## Tell the GM about a dodge, so the attacks that follow it are harder.
func send_defence(defence: Dictionary) -> void:
	if _role == Role.GM:
		return
	_send_to_host({"kind": MSG_DEFENCE, "defence": defence})


## Tell the GM about postponing an action in this phase.
func send_postpone(round_id: String, phase_id: String, command_id: String = "") -> void:
	if _role == Role.GM:
		return
	_send_to_host({
		"kind": MSG_POSTPONE,
		"round_id": round_id,
		"phase_id": phase_id,
		"command_id": command_id,
	})


## Tell players to commit staged damage at phase end.
func send_phase_commit(round_id: String, phase_id: String, operation_id: String = "", expected_attack_ids: Array = []) -> void:
	if _role != Role.GM:
		return
	_send_to_peer(MultiplayerPeer.TARGET_PEER_BROADCAST, {
		"kind": MSG_PHASE_COMMIT,
		"round_id": round_id,
		"phase_id": phase_id,
		"operation_id": operation_id,
		"expected_attack_ids": expected_attack_ids,
	})


## Notify a player that an attack was cancelled/dismissed.
func send_cancel_attack(attack_id: String, target_player_id: String = "") -> void:
	if _role != Role.GM or _peer == null:
		return
	var msg := {
		"kind": MSG_CANCEL_ATTACK,
		"attack_id": attack_id,
	}
	if target_player_id.is_empty():
		_send_to_peer(MultiplayerPeer.TARGET_PEER_BROADCAST, msg)
		return
	var target := AlternityNum.as_int(_player_to_peer.get(target_player_id, 0))
	if target > 0:
		_send_to_peer(target, msg)


## Confirm to GM that staged damage has been committed.
func send_phase_committed(data: Dictionary) -> void:
	if _role == Role.GM:
		return
	_send_to_host({
		"kind": MSG_PHASE_COMMITTED,
		"data": data,
	})


func is_player_connected(player_id: String) -> bool:
	return _player_to_peer.has(player_id)


## Answer the action check the round is waiting on.
func send_action_check(result: Dictionary) -> void:
	if _role == Role.GM:
		return
	_send_to_host({"kind": MSG_ACTION_CHECK, "result": result})



## Ask the GM to set the difficulty of a check.
##
## The reply comes back as `check_ruled`. With no table open there is nobody to
## ask, and the caller is expected to set the step itself rather than wait -- see
## the roll screen, which stays usable on one device.
func request_check(check: Dictionary) -> void:
	if _role == Role.GM:
		return
	_send_to_host({"kind": MSG_CHECK_REQUEST, "check": check})


## Tell the GM that a durable called-check prompt was deliberately declined.
func dismiss_check(check_id: String) -> void:
	if _role == Role.GM or check_id.is_empty():
		return
	_send_to_host({"kind": MSG_CHECK_DISMISS, "check_id": check_id})


## Ask the GM to approve (or cancel) a manual durability change on this hero.
func request_durability_change(request: Dictionary) -> void:
	if _role == Role.GM:
		return
	_send_to_host({"kind": MSG_DURABILITY_REQUEST, "request": request})


## Host side: tell one player the outcome of a manual durability request.
func send_durability_ruling(ruling: Dictionary, to_player_id: String) -> void:
	if _role != Role.GM or to_player_id.is_empty():
		return
	var target := AlternityNum.as_int(_player_to_peer.get(to_player_id, 0))
	if target > 0:
		_send_to_peer(target, {"kind": MSG_DURABILITY_RULING, "ruling": ruling})


## Answer a request, or call for a check unprompted.
##
## Host side. `to_player_id` empty means the whole table, which is only
## meaningful for a check the GM is calling -- a ruling answers one request and
## carries the asker's id inside it.
func send_ruling(check: Dictionary, to_player_id: String = "") -> void:
	if _role != Role.GM:
		push_error("EnetTransport.send_ruling is the host's job")
		return
	var message := {"kind": MSG_CHECK_RULING, "check": check}
	if to_player_id.is_empty():
		_send_to_peer(MultiplayerPeer.TARGET_PEER_BROADCAST, message)
		return
	var target := AlternityNum.as_int(_player_to_peer.get(to_player_id, 0))
	if target > 0:
		_send_to_peer(target, message)


## Push this device's character numbers to the GM.
##
## `snapshot` is a summary, not a character: enough for the GM to read out a
## durability track, and nothing they could edit. The player's device stays the
## only writer of the character file, which is the conflict rule this exists
## under.
func send_character(snapshot: Dictionary) -> void:
	if _role == Role.GM:
		return
	_send_to_host({"kind": MSG_CHARACTER, "snapshot": snapshot})


## Send a chat message. Empty `to_player_id` means the whole table.
func send_chat(text: String, to_player_id: String = "") -> void:
	if _role == Role.GM:
		_log_and_broadcast(CampaignSession.EVENT_CHAT, _gm_player_id(), {"text": text, "to": to_player_id})
		return
	_send_to_host({"kind": MSG_CHAT, "text": text, "to": to_player_id})


## Host side: record an event and push it to whoever should see it.
##
## The one place a log event is created during play, so the host is the sole
## assigner of sequence numbers. Two devices numbering their own events would
## produce two different histories that could never be reconciled.
func broadcast_event(kind: String, player_id: String, payload: Dictionary) -> Dictionary:
	if _role != Role.GM:
		push_error("EnetTransport.broadcast_event is the host's job")
		return {}
	return _log_and_broadcast(kind, player_id, payload)


func _log_and_broadcast(kind: String, player_id: String, payload: Dictionary) -> Dictionary:
	if _session == null:
		return {}
	var event := _session.append_event(kind, player_id, payload)
	_deliver(event)
	return event


## Send one event to the peers entitled to see it.
##
## A private line goes only to the seat it names. The GM already holds it -- the
## host is where the log lives -- so nothing is sent back to the sender either.
func deliver_event(event: Dictionary) -> void:
	if _role != Role.GM:
		return
	_deliver(event)


func _deliver(event: Dictionary) -> void:
	if _peer == null:
		return
	var payload = event.get("payload", {})
	if typeof(payload) == TYPE_DICTIONARY and bool(payload.get("gm_only", false)):
		return
	var to := ""
	if typeof(payload) == TYPE_DICTIONARY:
		to = String(payload.get("to", ""))

	var projected := _session.project_public_event(event) if _session != null else CampaignSession.public_event(event)
	var message := {"kind": MSG_EVENT, "event": projected}
	if to.is_empty():
		_send_to_peer(MultiplayerPeer.TARGET_PEER_BROADCAST, message)
		return

	var target := AlternityNum.as_int(_player_to_peer.get(to, 0))
	if target > 0:
		_send_to_peer(target, message)
	# The author sees their own private line echoed back, so their feed matches
	# the GM's. Skipped when the author is the GM, who is not a peer.
	var author := String(event.get("player_id", ""))
	var author_peer := AlternityNum.as_int(_player_to_peer.get(author, 0))
	if author_peer > 0 and author_peer != target:
		_send_to_peer(author_peer, message)


# --- Host handlers ---------------------------------------------------------

func _handle_as_host(from_peer: int, message: Dictionary) -> void:
	var kind := String(message.get("kind", ""))
	match kind:
		MSG_HELLO:
			_handle_hello(from_peer, message)
		MSG_PING:
			_send_to_peer(from_peer, {
				"kind": MSG_PONG,
				"nonce": AlternityNum.as_int(message.get("nonce", 0)),
			})
		MSG_ROLL:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			# A packet from a peer that never handshook has no seat behind it and
			# is dropped: without this an unannounced peer could write to the log.
			if player_id.is_empty():
				return
			var roll: Dictionary = message.get("roll", {}).duplicate(true) if typeof(message.get("roll")) == TYPE_DICTIONARY else {}
			roll["player_id"] = player_id
			roll.erase("gm_only")
			roll.erase("to")
			var event := _log_and_broadcast(CampaignSession.EVENT_ROLL, player_id, roll)
			roll_received.emit(player_id, roll)
			event_received.emit(event)
		MSG_ATTACK_RESULT:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty() or _session == null:
				return
			var resolved: Dictionary = message.get("attack", {}) if typeof(message.get("attack")) == TYPE_DICTIONARY else {}
			var is_combat: bool = _session.has_round()
			if _session.resolve_attack(String(resolved.get("attack_id", "")), player_id, is_combat, resolved):
				attack_resolved.emit(player_id, resolved)
		MSG_DEFENCE:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty():
				return
			var defence: Dictionary = message.get("defence", {}) if typeof(message.get("defence")) == TYPE_DICTIONARY else {}
			# Whose dodge it is comes from the socket, for the same reason an
			# action check does: a device speaks only for itself.
			defence_declared.emit(player_id, defence)
		MSG_POSTPONE:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty():
				return
			var round_id := String(message.get("round_id", ""))
			var phase_id := String(message.get("phase_id", ""))
			var command_id := String(message.get("command_id", ""))
			postpone_declared.emit(player_id, round_id, phase_id, command_id)
		MSG_PHASE_COMMITTED:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty():
				return
			var data: Dictionary = message.get("data", {}) if typeof(message.get("data")) == TYPE_DICTIONARY else {}
			phase_committed_received.emit(player_id, data)

		MSG_ACTION_CHECK:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty():
				return
			var result: Dictionary = message.get("result", {}) if typeof(message.get("result")) == TYPE_DICTIONARY else {}
			# Whose check it is comes from the socket, not the message: a device
			# must not be able to roll initiative on somebody else's behalf.
			action_check_received.emit(player_id, result)
		MSG_CHECK_REQUEST:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty():
				return
			var check: Dictionary = message.get("check", {}) if typeof(message.get("check")) == TYPE_DICTIONARY else {}
			# The asker is whoever the socket says it is, not whoever the message
			# claims: a device must not be able to request a check as somebody
			# else and have the GM's ruling go to them.
			check["player_id"] = player_id
			check_requested.emit(player_id, check)
		MSG_CHECK_DISMISS:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty() or _session == null:
				return
			var check_id := String(message.get("check_id", ""))
			if _session.resolve_called_check(check_id, player_id):
				check_dismissed.emit(player_id, check_id)
		MSG_DURABILITY_REQUEST:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty():
				return
			var req: Dictionary = message.get("request", {}).duplicate(true) if typeof(message.get("request")) == TYPE_DICTIONARY else {}
			req["player_id"] = player_id
			durability_change_requested.emit(player_id, req)
		MSG_CHARACTER:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty() or _session == null:
				return
			var snapshot: Dictionary = message.get("snapshot", {}) if typeof(message.get("snapshot")) == TYPE_DICTIONARY else {}
			# Stored on the seat rather than logged. It is current state, and
			# putting a whole character in an append-only log on every edit is
			# how a year of play stops fitting on a phone.
			#
			# Through commit_character() rather than written straight onto the
			# seat, so a snapshot this build cannot read is refused here instead
			# of surfacing later as a seat with an unopenable sheet.
			if not _session.commit_character(player_id, snapshot):
				return
			character_received.emit(player_id, snapshot)
			send_roster()
		MSG_CHAT:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty():
				return
			var to := _resolve_recipient(String(message.get("to", "")))
			var text := String(message.get("text", ""))
			var event := _log_and_broadcast(CampaignSession.EVENT_CHAT, player_id, {"text": text, "to": to})
			chat_received.emit(player_id, text, to)
			event_received.emit(event)
		MSG_BUFF:
			var player_id := String(_peer_to_player.get(from_peer, ""))
			if player_id.is_empty():
				return
			var buff: Dictionary = message.get("buff", {}).duplicate(true) if typeof(message.get("buff")) == TYPE_DICTIONARY else {}
			buff["source_player_id"] = player_id
			buff["target_player_id"] = String(message.get("target_player_id", ""))
			buff.erase("gm_only")
			buff.erase("to")
			var event := _log_and_broadcast(CampaignSession.EVENT_BUFF, player_id, buff)
			buff_received.emit(buff)
			event_received.emit(event)


## The handshake, and the whole reason player_id exists.
##
## The peer id in hand is fresh and meaningless; the id inside the message is the
## one that survived since last week. Matching them is what turns a new
## connection into a returning player.
func _handle_hello(from_peer: int, message: Dictionary) -> void:
	if _session == null:
		return
	if AlternityNum.as_int(message.get("protocol", 0)) != PROTOCOL_VERSION:
		_send_to_peer(from_peer, {
			"kind": MSG_DENIED,
			"reason": "This app is a different version from the GM's.",
		})
		return

	var claimed := String(message.get("player_id", ""))
	var player_name := String(message.get("player_name", "Player"))
	var is_reconnect := not claimed.is_empty() and _session.has_seat(claimed)

	var player_id := claimed
	if not is_reconnect:
		if not allow_new_players:
			_send_to_peer(from_peer, {
				"kind": MSG_DENIED,
				"reason": "The GM is not seating new players.",
			})
			return
		player_id = _session.add_seat(player_name)

	# One connection per seat. A second device claiming a seat that is already
	# connected would otherwise leave the map pointing at whichever arrived last
	# and silently strand the first.
	var existing := AlternityNum.as_int(_player_to_peer.get(player_id, 0))
	if existing > 0 and existing != from_peer:
		_peer_to_player.erase(existing)
		_peer.disconnect_peer(existing)

	_peer_to_player[from_peer] = player_id
	_player_to_peer[player_id] = from_peer
	_session.mark_seen(player_id)

	var seat := _session.seat_for(player_id)
	_send_to_peer(from_peer, {
		"kind": MSG_WELCOME,
		"player_id": player_id,
		"player_name": String(seat.get("player_name", player_name)),
		"is_reconnect": is_reconnect,
		"campaign_id": _session.campaign_id,
		"campaign_name": _session.display_name,
		"last_seq": _session.last_seq(),
		# The campaign's optional rules travel with the welcome so a player
		# joining with a character made under different ones can be brought into
		# line before they roll anything. Several of these change ability limits
		# and the starting skill budget, so a hero built without them is not
		# merely differently configured -- their numbers are wrong for this table.
		"optional_rules": _session.get_campaign_optional_rules(),
		"supplements": _session.get_campaign_supplements(),
		"seats": _session.public_seats(connected_players()),
		"known_npcs": _session.known_npcs_public(),
		# Current state belongs in the welcome, not in a later broadcast. A
		# returning player is not fully reconnected until they know the fight the
		# GM is currently running (scoped to their own controlled combatants).
		"round": ActionRound.from_dict(_session.current_round()).to_player_dict(player_id) if not _session.current_round().is_empty() else {},
		"pending_checks": _session.pending_checks_for(player_id),
		"pending_attacks": _sanitize_pending_attacks(_session.pending_attacks_for(player_id, true)),
		"supports_ping": true,
	})

	# Replay what they missed. A first-time joiner asks from 0 and gets the tail
	# the host still holds, which is history rather than state -- their seat
	# already carries the AP and the character binding.
	var since := AlternityNum.as_int(message.get("since_seq", 0))
	var missed := _session.visible_events_since(player_id, since)
	if not missed.is_empty():
		_send_replay(from_peer, missed)

	if not is_reconnect:
		# A new seat is worth a log line; a returning one is not, or a campaign
		# would accumulate a join event per week per player.
		_log_and_broadcast(CampaignSession.EVENT_JOIN, player_id, {"player_name": player_name})

	player_connected.emit(player_id, is_reconnect)
	send_roster()


## Split missed history into ordered replay chunks each below MAX_PACKET_BYTES.
static func chunk_replay_events(events: Array, max_bytes: int = MAX_REPLAY_CHUNK_BYTES) -> Array:
	if events.is_empty():
		return []
	var budget := maxi(1, mini(max_bytes, MAX_PACKET_BYTES))
	var envelope_bytes := JSON.stringify({"kind": MSG_REPLAY, "events": []}).to_utf8_buffer().size()
	var chunks: Array = []
	var current: Array = []
	var current_bytes := envelope_bytes
	for event in events:
		var event_bytes := JSON.stringify(event).to_utf8_buffer().size()
		var extra := event_bytes + (0 if current.is_empty() else 1)
		if not current.is_empty() and current_bytes + extra > budget:
			chunks.append(current)
			current = []
			current_bytes = envelope_bytes
			extra = event_bytes
		current.append(event)
		current_bytes += extra
	if not current.is_empty():
		chunks.append(current)
	return chunks


func _send_replay(peer_id: int, events: Array) -> void:
	for chunk in chunk_replay_events(events):
		_send_to_peer(peer_id, {"kind": MSG_REPLAY, "events": chunk})


func _sanitize_pending_attacks(attacks: Array) -> Array:
	if _session == null:
		return attacks
	var out: Array = []
	for atk in attacks:
		if typeof(atk) == TYPE_DICTIONARY:
			out.append(_session.sanitize_attack_for_player(atk))
	return out


## Turn what a client addressed a line to into a seat id.
##
## Only the GM sentinel needs translating; anything else is already a player_id
## or is the empty string that means the whole table.
func _resolve_recipient(to: String) -> String:
	if to != TO_GM:
		return to
	return _gm_player_id()


func _on_peer_connected(peer_id: int) -> void:
	_configure_peer(peer_id)
	# The host introduces the table before the client identifies itself. This is
	# what makes a typed-address reconnect safe: only the host knows which saved
	# campaign identity the client should present.
	if _role == Role.GM:
		_send_to_peer(peer_id, {
			"kind": MSG_TABLE_INFO,
			"protocol": PROTOCOL_VERSION,
			"campaign_id": _session.campaign_id,
			"campaign_name": _session.display_name,
		})


func _configure_peer(peer_id: int) -> void:
	if _peer == null:
		return
	var remote := _peer.get_peer(peer_id)
	if remote == null:
		return
	remote.set_timeout(PEER_TIMEOUT_LIMIT, PEER_TIMEOUT_MIN_MS, PEER_TIMEOUT_MAX_MS)
	remote.ping_interval(PEER_PING_INTERVAL_MS)


func _on_peer_disconnected(peer_id: int) -> void:
	if _role == Role.PLAYER:
		if peer_id == MultiplayerPeer.TARGET_PEER_SERVER:
			_handshaken = false
			_socket_lost = true
			_probe_deadline_msec = 0
			_report_disconnect()
		return

	var player_id := String(_peer_to_player.get(peer_id, ""))
	_peer_to_player.erase(peer_id)
	if player_id.is_empty():
		return
	# Only if this peer is still the one holding the seat; a reconnect that
	# displaced an old peer must not have the old peer's cleanup unseat it.
	if AlternityNum.as_int(_player_to_peer.get(player_id, 0)) == peer_id:
		_player_to_peer.erase(player_id)
	player_disconnected.emit(player_id)
	send_roster()


func _report_disconnect() -> void:
	if _disconnect_reported:
		return
	_disconnect_reported = true
	transport_error.emit("Lost the connection to the GM. Reconnecting...")


# --- Client handlers -------------------------------------------------------

func _handle_as_client(message: Dictionary) -> void:
	_last_host_rx_msec = Time.get_ticks_msec()
	_probe_deadline_msec = 0
	match String(message.get("kind", "")):
		MSG_PONG:
			return
		MSG_ROSTER:
			if message.get("optional_rules") is Dictionary:
				_campaign_optional_rules = message["optional_rules"].duplicate(true)
			if message.get("supplements") is Dictionary:
				_campaign_supplements = message["supplements"].duplicate(true)
			var changed_any := false
			var seats = message.get("seats", [])
			if seats is Array:
				_table_seats = seats.duplicate(true)
				changed_any = true
			if message.has("known_npcs") and message.get("known_npcs") is Array:
				_known_npcs = (message["known_npcs"] as Array).duplicate(true)
				changed_any = true
			if changed_any:
				roster_changed.emit()
		MSG_TABLE_INFO:
			if AlternityNum.as_int(message.get("protocol", 0)) != PROTOCOL_VERSION:
				_reconnect_blocked = true
				transport_error.emit("This app is a different version from the GM's.")
				return
			_campaign_id = String(message.get("campaign_id", ""))
			_campaign_name = String(message.get("campaign_name", ""))
			if not _expected_campaign_id.is_empty() and _campaign_id != _expected_campaign_id:
				# A saved IP can later belong to another campaign. Never turn a
				# background resume into an unsolicited new seat at that table.
				_remote_address = ""
				_close_peer()
				transport_error.emit("The GM is hosting a different campaign now. Leave this table and join it deliberately if you want to switch.")
				return
			var known = _reconnect_claims.get(_campaign_id, {})
			if _local_player_id.is_empty() and typeof(known) == TYPE_DICTIONARY:
				_local_player_id = String(known.get("player_id", ""))
				_since_seq = AlternityNum.as_int(known.get("last_seq", _since_seq))
			_send_to_host({
				"kind": MSG_HELLO,
				"protocol": PROTOCOL_VERSION,
				"player_id": _local_player_id,
				"player_name": _local_player_name,
				"since_seq": _since_seq,
			})
		MSG_WELCOME:
			_local_player_id = String(message.get("player_id", _local_player_id))
			_local_player_name = String(message.get("player_name", _local_player_name))
			_campaign_id = String(message.get("campaign_id", ""))
			_campaign_name = String(message.get("campaign_name", ""))
			var table_rules = message.get("optional_rules", {})
			_campaign_optional_rules = table_rules.duplicate(true) if typeof(table_rules) == TYPE_DICTIONARY else {}
			var table_supps = message.get("supplements", {})
			_campaign_supplements = table_supps.duplicate(true) if typeof(table_supps) == TYPE_DICTIONARY else {}
			var s_list = message.get("seats", [])
			_table_seats = s_list.duplicate(true) if typeof(s_list) == TYPE_ARRAY else []
			var k_list = message.get("known_npcs", [])
			_known_npcs = k_list.duplicate(true) if typeof(k_list) == TYPE_ARRAY else []
			_host_supports_ping = bool(message.get("supports_ping", false))
			_socket_lost = false
			_reconnect_blocked = false
			_handshaken = true
			_connect_started_msec = -1
			player_connected.emit(_local_player_id, bool(message.get("is_reconnect", false)))
			var round_data = message.get("round", {})
			if typeof(round_data) == TYPE_DICTIONARY:
				round_updated.emit(round_data)
			var pending_checks = message.get("pending_checks", [])
			var pending_attacks = message.get("pending_attacks", [])
			pending_work_received.emit(
				pending_checks if typeof(pending_checks) == TYPE_ARRAY else [],
				pending_attacks if typeof(pending_attacks) == TYPE_ARRAY else []
			)
			if typeof(pending_checks) == TYPE_ARRAY:
				for check in pending_checks:
					if typeof(check) == TYPE_DICTIONARY:
						check_ruled.emit(check)
			if typeof(pending_attacks) == TYPE_ARRAY:
				for attack in pending_attacks:
					if typeof(attack) == TYPE_DICTIONARY:
						attack_received.emit(attack)
		MSG_DENIED:
			_handshaken = false
			_reconnect_blocked = true
			transport_error.emit(String(message.get("reason", "The GM refused the connection.")))
		MSG_REPLAY:
			var events = message.get("events", [])
			if typeof(events) != TYPE_ARRAY or events.is_empty():
				return
			_note_seq(events[events.size() - 1])
			events_replayed.emit(events)
		MSG_ATTACK:
			var incoming = message.get("attack", {})
			if typeof(incoming) != TYPE_DICTIONARY:
				return
			attack_received.emit(incoming)
		MSG_BUFF:
			var buff = message.get("buff", {})
			if typeof(buff) == TYPE_DICTIONARY:
				buff_received.emit(buff)
		MSG_ROUND:
			var round_data = message.get("round", {})
			if typeof(round_data) != TYPE_DICTIONARY:
				return
			round_updated.emit(round_data)
		MSG_PHASE_COMMIT:
			var round_id := String(message.get("round_id", ""))
			var phase_id := String(message.get("phase_id", message.get("phase", "")))
			var op_id := String(message.get("operation_id", ""))
			var expected: Array = message.get("expected_attack_ids", []) if typeof(message.get("expected_attack_ids")) == TYPE_ARRAY else []
			phase_commit_requested.emit(round_id, phase_id, op_id, expected)
		MSG_CANCEL_ATTACK:
			var attack_id := String(message.get("attack_id", ""))
			if not attack_id.is_empty():
				attack_cancelled.emit(attack_id)
		MSG_CHECK_RULING:
			var check = message.get("check", {})
			if typeof(check) != TYPE_DICTIONARY:
				return
			check_ruled.emit(check)
		MSG_DURABILITY_RULING:
			var ruling = message.get("ruling", {})
			if typeof(ruling) != TYPE_DICTIONARY:
				return
			durability_change_ruled.emit(ruling)
		MSG_EVENT:
			var event = message.get("event", {})
			if typeof(event) != TYPE_DICTIONARY:
				return
			_note_seq(event)
			_emit_specific(event)
			event_received.emit(event)


## Remember how far this device's log has got, so a later rejoin asks for the
## right window rather than the whole campaign.
func _note_seq(event: Dictionary) -> void:
	_since_seq = maxi(_since_seq, AlternityNum.as_int(event.get("seq", 0)))


func _emit_specific(event: Dictionary) -> void:
	var payload: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
	var who := String(event.get("player_id", ""))
	match String(event.get("kind", "")):
		CampaignSession.EVENT_ROLL:
			roll_received.emit(who, payload)
		CampaignSession.EVENT_CHAT:
			chat_received.emit(who, String(payload.get("text", "")), String(payload.get("to", "")))
		CampaignSession.EVENT_BUFF:
			buff_received.emit(payload)


## How far this device's log has got, to hand back to join() next time.
func last_seen_seq() -> int:
	return _since_seq


# --- Wire ------------------------------------------------------------------

func _gm_player_id() -> String:
	return "" if _session == null else String(_session.gm_seat().get("player_id", ""))


func _send_to_host(message: Dictionary) -> void:
	_send_to_peer(MultiplayerPeer.TARGET_PEER_SERVER, message)


func _send_to_peer(target: int, message: Dictionary) -> void:
	if _peer == null:
		return
	_peer.set_target_peer(target)
	_peer.put_packet(JSON.stringify(message).to_utf8_buffer())


## JSON rather than var_to_bytes: the payloads are the same Dictionaries the
## campaign file stores, and a packet that can be read in a capture is worth more
## than the bytes it saves. JSON.parse() rather than parse_string() so a stray
## packet from something else on the network is dropped quietly instead of
## pushing an engine error per packet.
func _decode(raw: PackedByteArray) -> Variant:
	return JsonUtil.parse(raw.get_string_from_utf8())
