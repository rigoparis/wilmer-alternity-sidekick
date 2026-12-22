class_name CampaignSession
extends RefCounted
##
## A campaign that persists between sittings.
##
## Alternity campaigns run for months or years, so a session is not a lobby that
## exists while everyone is connected. It is a document the GM keeps: who is at
## the table, which character each person plays, and what has happened.
##
## The load-bearing decision is that a player is identified by a `player_id`
## generated once and stored here -- never by a network peer id. ENet assigns
## peer ids randomly per connection, so a returning player gets a different one
## every time. Reconnecting is therefore "match this peer to an existing seat",
## not "add a player", and that only works if identity outlives the connection.
##
## No networking here. This is the document; NetTransport moves it around.
##

## Bumped when the stored shape changes, so old campaign files can be migrated.
const FORMAT_VERSION := 2

# Event kinds recorded in the log.
const EVENT_ROLL := "roll"
const EVENT_CHAT := "chat"
const EVENT_NOTE := "note"
const EVENT_JOIN := "join"
const EVENT_AP_AWARD := "ap_award"
const EVENT_AP_SET := "ap_set"

## A GM called for a check. Logged because it is something the GM did at the
## table, and it stands whether or not anybody answered it.
##
## A player's own request is not logged: if they roll, the roll event carries the
## whole check, and if they change their mind nothing happened.
const EVENT_CHECK := "check"

## The scene ended: the shooting has stopped and everyone catches their breath.
##
## Table-wide rather than per-seat, because a scene is a thing that happens to
## the table. What it does happens on each player's own device: stun clears all
## at once and anybody it knocked out wakes up, and only the device that owns a
## character may write that.
const EVENT_SCENE_END := "scene_end"

## An attack was declared against a seat, and what it did.
##
## Logged once, when the target's device has reported back, so the line says both
## halves of it. A declaration that is still in flight is not history yet.
const EVENT_ATTACK := "attack"

## A beneficial skill, healing, or buff (e.g. Fortitude) was cast on a seat.
const EVENT_BUFF := "buff"

## The GM granted a GM-given perk or flaw to a player seat.
##
## Follows the same ownership rule as AP awards: the campaign records the grant
## as an event, and the player's device applies it to their committed hero as
## `gm_given = true` (0 SP cost/bonus, exempt from the 3-perk / 3-flaw limit).
const EVENT_PERK_FLAW_GRANT := "perk_flaw_grant"

## A player's durability tracks were changed by the GM or approved by the GM.
##
## Follows the same ownership rule as AP awards and perk/flaw grants: the
## campaign records the change as an event, and the player's device applies it
## to its authoritative character file and pushes back an updated snapshot.
const EVENT_DAMAGE_CHANGE := "damage_change"

## A player's FX energy spent was changed by the GM or approved by the GM.
const EVENT_FX_ENERGY_CHANGE := "fx_energy_change"

## AP Award reasons based on core Alternity GM guidelines
const AP_REASON_COMPLETION := "Adventure Completion"
const AP_REASON_ROLEPLAYING := "Roleplaying Bonus"
const AP_REASON_HEROISM := "Heroism Bonus"
const AP_REASON_CUSTOM := "Custom Award"

## The reasons that can sensibly be given to everyone at once.
##
## Completing the adventure is something the whole party did. Roleplaying and
## heroism are things one person did, and awarding them table-wide says the
## opposite of what they mean -- so award_table_ap refuses them rather than
## leaving it to whichever screen happens to be offering the choice.
const AP_TABLE_REASONS := [AP_REASON_COMPLETION, AP_REASON_CUSTOM]

var campaign_id: String = ""
var display_name: String = "New Campaign"
var created_at: int = 0
var format_version: int = FORMAT_VERSION

## Seats at the table, one per player. See add_seat().
var seats: Array = []

## Append-only history: rolls, chat, GM notes. Never rewritten, so a session can
## be replayed or audited months later.
var events: Array = []

## Campaign-level optional rules set by the GM and synced to all players at the table.
var optional_rules: Dictionary = {}

## Campaign-level supplement books ("Books in play") set by the GM and synced to all players.
var supplements: Dictionary = {}

## The fight in progress, as a serialised ActionRound, or {} when there is none.
##
## Kept on the campaign rather than on the GM's screen because it is table state,
## not screen state: a theme change, a reconnect or reopening the campaign should
## not lose track of whose turn it is. It is also what gets sent to the players,
## so there is one copy and the GM's is it.
var active_round: Dictionary = {}

## Work that has not reached a settled fact yet. Unlike the event log, these are
## current state: they disappear when answered and must survive a GM screen
## rebuild, campaign reopen, or a player's reconnect.
var pending_check_requests: Array = []
var pending_durability_requests: Array = []
var pending_called_checks: Dictionary = {}
var pending_attacks: Dictionary = {}
var cancelled_attacks: Dictionary = {}
var closing_state: Dictionary = {}

## skill_id -> how many times the GM has called for or ruled on that skill.
##
## A table checks the same handful of things over and over -- Awareness, Stamina,
## whatever the current adventure turns on -- and making the GM walk the whole
## catalogue each time is the difference between a tool and a chore. Kept on the
## campaign rather than on the device: it describes this table's habits, and a GM
## who reinstalls should not lose them.
var check_counts: Dictionary = {}

## Highest sequence number issued so far.
##
## Tracked rather than derived from events.size() because the stored log may be
## compacted -- a year of play is unbounded, and only the tail is worth keeping.
## Deriving the next number from the array length would then reissue sequence 1
## over a trimmed log, and reconnect replay ("everything after seq N") would
## silently resend or skip.
var _last_seq: int = 0


func _init(name: String = "New Campaign") -> void:
	campaign_id = new_id()
	display_name = name
	created_at = int(Time.get_unix_time_from_system())
	optional_rules = {}
	supplements = _default_supplements()


static func _default_supplements() -> Dictionary:
	var out := {}
	for entry in AlternityRules.SUPPLEMENTS:
		var supp_id := String(entry.get("id", ""))
		if not supp_id.is_empty():
			out[supp_id] = bool(entry.get("default", false))
	return out


## Random identifier, used for both campaigns and players.
##
## Crypto rather than randi(): these must not collide across devices that have
## never met, and the global RNG is seeded per-process.
static func new_id() -> String:
	return Crypto.new().generate_random_bytes(16).hex_encode()


# --- Seats -----------------------------------------------------------------

## Add a player and return their permanent id.
##
## `character_file` is informational -- the name of the file on the player's own
## device. What the GM actually reads is the committed snapshot, which the player
## sends via commit_character() once they have chosen a hero.
func add_seat(player_name: String, character_file: String = "") -> String:
	var player_id := new_id()
	seats.append({
		"player_id": player_id,
		"player_name": player_name,
		# What the player committed. The GM never sets this -- see commit_character.
		"character_file": character_file,
		"character_snapshot": {},
		"is_gm": false,
		"achievement_points": 0,
		"pending_ap_awards": [],
		"joined_at": int(Time.get_unix_time_from_system()),
		"last_seen": 0,
	})
	return player_id


func seat_for(player_id: String) -> Dictionary:
	for seat in seats:
		if String(seat.get("player_id", "")) == player_id:
			return seat
	return {}


func has_seat(player_id: String) -> bool:
	return not seat_for(player_id).is_empty()


## Record the character a player has committed to this campaign.
##
## The player's device calls this, never the GM's. A GM choosing which hero
## somebody plays is the one thing the ownership rule exists to prevent, and it
## used to be possible: the GM screen had a dropdown on every seat.
##
## Returns false for an unknown player, and for a snapshot this build cannot
## read -- a seat showing a half-understood character is worse than one showing
## none.
func commit_character(player_id: String, snapshot: Dictionary) -> bool:
	var seat := seat_for(player_id)
	if seat.is_empty():
		return false
	if not CharacterSnapshot.is_usable(snapshot):
		return false
	seat["character_snapshot"] = snapshot.duplicate(true)
	seat["character_file"] = String(snapshot.get("source_file", ""))
	return true


## The character a player has committed, or {} if they have not yet.
func committed_character(player_id: String) -> Dictionary:
	var seat := seat_for(player_id)
	if seat.is_empty():
		return {}
	var snapshot = seat.get("character_snapshot", {})
	return snapshot if typeof(snapshot) == TYPE_DICTIONARY else {}


func has_committed_character(player_id: String) -> bool:
	return CharacterSnapshot.is_usable(committed_character(player_id))


func remove_seat(player_id: String) -> bool:
	for i in seats.size():
		if String(seats[i].get("player_id", "")) == player_id:
			seats.remove_at(i)
			for request_i in range(pending_check_requests.size() - 1, -1, -1):
				var request = pending_check_requests[request_i]
				if typeof(request) == TYPE_DICTIONARY and String(request.get("player_id", "")) == player_id:
					pending_check_requests.remove_at(request_i)
			for dur_i in range(pending_durability_requests.size() - 1, -1, -1):
				var dur_req = pending_durability_requests[dur_i]
				if typeof(dur_req) == TYPE_DICTIONARY and String(dur_req.get("player_id", "")) == player_id:
					pending_durability_requests.remove_at(dur_i)
			for check_id in pending_called_checks.keys():
				resolve_called_check(String(check_id), player_id)
			var removed_attack_ids: Array = []
			for attack_id in pending_attacks.keys():
				var pending = pending_attacks[attack_id]
				if typeof(pending) == TYPE_DICTIONARY and String(pending.get("target_player_id", "")) == player_id:
					removed_attack_ids.append(String(attack_id))
					pending_attacks.erase(attack_id)
			if not closing_state.is_empty():
				var expected = closing_state.get("expected_player_attacks", {})
				if typeof(expected) == TYPE_DICTIONARY and expected.has(player_id):
					var player_aids = expected.get(player_id, [])
					if typeof(player_aids) == TYPE_ARRAY:
						for aid in player_aids:
							removed_attack_ids.append(String(aid))
					expected.erase(player_id)
					closing_state["expected_player_attacks"] = expected
				var closing_pending = closing_state.get("pending_attack_ids", [])
				if typeof(closing_pending) == TYPE_ARRAY:
					for aid in removed_attack_ids:
						closing_pending.erase(aid)
					closing_state["pending_attack_ids"] = closing_pending
			return true
	return false


## The public view of seats for table members to see who is present.
##
## Carries only in-fiction public status (hero name, portrait, online presence,
## general condition, active FX names, species/profession/level). Never exposes
## raw character sheets or hidden NPC stats.
func public_seats(connected_ids: Array = []) -> Array:
	var list: Array = []
	for s in seats:
		var pid := String(s.get("player_id", ""))
		var is_gm := bool(s.get("is_gm", false))
		var snapshot = s.get("character_snapshot", {})
		var snap_dict: Dictionary = snapshot if typeof(snapshot) == TYPE_DICTIONARY else {}
		var char_data: Dictionary = CharacterSnapshot.character_of(snap_dict)
		var active_fx = snap_dict.get("active_fx", [])
		if typeof(active_fx) != TYPE_ARRAY or (active_fx as Array).is_empty():
			active_fx = CharacterSnapshot.active_fx_names(char_data) if not char_data.is_empty() else []
		var cond := String(snap_dict.get("condition", ""))
		var injured := bool(snap_dict.get("injured", false))
		if cond.is_empty() and not char_data.is_empty():
			var dmg: Dictionary = char_data.get("damage", {})
			var mortal := AlternityNum.as_int(dmg.get("mortal", 0))
			injured = (
				AlternityNum.as_int(dmg.get("stun", 0)) > 0
				or AlternityNum.as_int(dmg.get("wound", 0)) > 0
				or mortal > 0
				or AlternityNum.as_int(dmg.get("fatigue", 0)) > 0
			)
			cond = "Dying" if mortal > 0 else "Unhurt"
		var dur_summary: Dictionary = {}
		var raw_dur_summary = snap_dict.get("durability_summary", {})
		if typeof(raw_dur_summary) == TYPE_DICTIONARY and not raw_dur_summary.is_empty():
			dur_summary = (raw_dur_summary as Dictionary).duplicate(true)
		elif not char_data.is_empty():
			dur_summary = CharacterSnapshot.durability_summary_of(char_data)
		var fx_summary: Dictionary = {}
		var raw_fx_summary = snap_dict.get("fx_energy_summary", {})
		if typeof(raw_fx_summary) == TYPE_DICTIONARY and not raw_fx_summary.is_empty():
			fx_summary = (raw_fx_summary as Dictionary).duplicate(true)
		list.append({
			"player_id": pid,
			"player_name": String(s.get("player_name", "Player")),
			"character_name": String(char_data.get("hero_name", "")),
			"portrait": String(char_data.get("portrait", "")),
			"is_gm": is_gm,
			"is_npc": false,
			"connected": is_gm or connected_ids.has(pid),
			"level": AlternityNum.as_int(snap_dict.get("level", 0)),
			"species_name": String(snap_dict.get("species_name", "")),
			"profession_name": String(snap_dict.get("profession_name", "")),
			"condition": cond,
			"injured": injured,
			"active_fx": (active_fx as Array).duplicate(true),
			"durability": dur_summary,
			"fx_energy": fx_summary,
		})
	return list


func _is_npc_in_active_round(npc_id: String) -> bool:
	var combatants = active_round.get("combatants", [])
	if typeof(combatants) != TYPE_ARRAY:
		return false
	for entry in combatants:
		if typeof(entry) == TYPE_DICTIONARY and String(entry.get("id", "")) == npc_id:
			return true
	return false


## Record that a known player is connected again.
##
## This is the whole point of stable ids: the caller matches a freshly assigned
## peer id to a seat by player_id, and the seat carries on where it left off.
## Returns false for an unrecognised player, which the caller should treat as a
## request to join rather than a reconnect.
func mark_seen(player_id: String) -> bool:
	var seat := seat_for(player_id)
	if seat.is_empty():
		return false
	seat["last_seen"] = int(Time.get_unix_time_from_system())
	return true


func gm_seat() -> Dictionary:
	for seat in seats:
		if bool(seat.get("is_gm", false)):
			return seat
	return {}


func set_gm(player_id: String) -> bool:
	var seat := seat_for(player_id)
	if seat.is_empty():
		return false
	for other in seats:
		other["is_gm"] = false
	seat["is_gm"] = true
	return true


# --- The fight -------------------------------------------------------------

## Start or update the round in progress.
func set_round(round_data: Dictionary) -> void:
	active_round = round_data.duplicate(true)


func current_round() -> Dictionary:
	return active_round.duplicate(true)


func has_round() -> bool:
	return not active_round.is_empty()


## End the fight. Nothing about it is kept: the log has what happened, and a
## finished round is a screenful of stale names.
func clear_round() -> void:
	active_round = {}


# --- Pending network work -------------------------------------------------

func queue_check_request(check: Dictionary) -> void:
	var check_id := String(check.get("check_id", ""))
	if check_id.is_empty():
		return
	for existing in pending_check_requests:
		if typeof(existing) == TYPE_DICTIONARY and String(existing.get("check_id", "")) == check_id:
			return
	pending_check_requests.append(check.duplicate(true))


func resolve_check_request(check_id: String) -> void:
	for i in range(pending_check_requests.size() - 1, -1, -1):
		var existing = pending_check_requests[i]
		if typeof(existing) == TYPE_DICTIONARY and String(existing.get("check_id", "")) == check_id:
			pending_check_requests.remove_at(i)


func check_requests() -> Array:
	return pending_check_requests.duplicate(true)


## Queue or replace a player's pending manual durability or FX energy change request.
## At most one pending request is held per (player_id, category) so rapid box taps update in place.
func queue_durability_request(request: Dictionary) -> void:
	var player_id := String(request.get("player_id", ""))
	if player_id.is_empty():
		return
	var clean := request.duplicate(true)
	var category := String(clean.get("category", "durability"))
	if category.is_empty():
		category = "durability"
	clean["category"] = category
	if String(clean.get("request_id", "")).is_empty():
		clean["request_id"] = new_id()
	if String(clean.get("character_name", "")).strip_edges().is_empty():
		clean["character_name"] = character_name_for(player_id)
	if AlternityNum.as_int(clean.get("at", 0)) <= 0:
		clean["at"] = int(Time.get_unix_time_from_system())
	for i in range(pending_durability_requests.size()):
		var existing = pending_durability_requests[i]
		if typeof(existing) == TYPE_DICTIONARY \
				and String(existing.get("player_id", "")) == player_id \
				and String(existing.get("category", "durability")) == category:
			pending_durability_requests[i] = clean
			return
	pending_durability_requests.append(clean)


func resolve_durability_request(request_id: String, player_id: String = "", category: String = "") -> Dictionary:
	for i in range(pending_durability_requests.size() - 1, -1, -1):
		var existing = pending_durability_requests[i]
		if typeof(existing) != TYPE_DICTIONARY:
			continue
		var matches_id := not request_id.is_empty() and String(existing.get("request_id", "")) == request_id
		var matches_player := not player_id.is_empty() and String(existing.get("player_id", "")) == player_id
		var matches_cat := category.is_empty() or String(existing.get("category", "durability")) == category
		if matches_id or (request_id.is_empty() and matches_player and matches_cat):
			pending_durability_requests.remove_at(i)
			return (existing as Dictionary).duplicate(true)
	return {}


func durability_requests() -> Array:
	return pending_durability_requests.duplicate(true)


## Human-readable summary of what changed between two damage states.
static func describe_damage_diff(
	before_damage: Dictionary,
	after_damage: Dictionary,
	before_temp: Dictionary = {},
	after_temp: Dictionary = {}
) -> String:
	var parts: Array = []
	for track in ["stun", "wound", "mortal", "fatigue"]:
		var prev := AlternityNum.as_int(before_damage.get(track, 0))
		var curr := AlternityNum.as_int(after_damage.get(track, 0))
		if prev != curr:
			parts.append("%s %d -> %d" % [track.capitalize(), prev, curr])
	if before_temp != after_temp:
		if after_temp.is_empty() and not before_temp.is_empty():
			parts.append("Temporary durability cleared")
		else:
			for track in ["stun", "wound", "mortal", "fatigue"]:
				var prev_t := AlternityNum.as_int(before_temp.get(track, 0))
				var curr_t := AlternityNum.as_int(after_temp.get(track, 0))
				var prev_m := AlternityNum.as_int(before_temp.get("max_" + track, 0))
				var curr_m := AlternityNum.as_int(after_temp.get("max_" + track, 0))
				if prev_t != curr_t or prev_m != curr_m:
					parts.append("Temp %s %d -> %d" % [track.capitalize(), prev_t, curr_t])
	return ", ".join(parts)


## Record a GM-applied or GM-approved durability update for a player seat.
## Updates the seat's cached snapshot immediately so the GM roster and party
## view stay in sync while the player's device absorbs the event into its sheet.
func record_damage_change(
	player_id: String,
	after_damage: Dictionary,
	after_temp: Dictionary = {},
	source: String = "gm",
	before_damage: Dictionary = {},
	before_temp: Dictionary = {},
	rules = null
) -> Dictionary:
	var seat := seat_for(player_id)
	var prev_damage := before_damage.duplicate(true)
	var prev_temp := before_temp.duplicate(true)
	if not seat.is_empty():
		var snap = seat.get("character_snapshot", {})
		if typeof(snap) == TYPE_DICTIONARY and CharacterSnapshot.is_usable(snap):
			var raw_char := CharacterSnapshot.character_of(snap)
			if prev_damage.is_empty() and typeof(raw_char.get("damage")) == TYPE_DICTIONARY:
				prev_damage = (raw_char.get("damage") as Dictionary).duplicate(true)
			if prev_temp.is_empty() and typeof(raw_char.get("temporary_durability")) == TYPE_DICTIONARY:
				prev_temp = (raw_char.get("temporary_durability") as Dictionary).duplicate(true)
			var updated_snap := CharacterSnapshot.with_updated_damage(snap, after_damage, after_temp, rules)
			seat["character_snapshot"] = updated_snap
			var updated_char := CharacterSnapshot.character_of(updated_snap)
			if typeof(updated_char.get("damage")) == TYPE_DICTIONARY:
				after_damage = (updated_char.get("damage") as Dictionary).duplicate(true)
			if typeof(updated_char.get("temporary_durability")) == TYPE_DICTIONARY:
				after_temp = (updated_char.get("temporary_durability") as Dictionary).duplicate(true)
			else:
				after_temp = {}
	var clean_after := {}
	for track in ["stun", "wound", "mortal", "fatigue"]:
		clean_after[track] = maxi(0, AlternityNum.as_int(after_damage.get(track, 0)))
	var clean_before := {}
	for track in ["stun", "wound", "mortal", "fatigue"]:
		clean_before[track] = maxi(0, AlternityNum.as_int(prev_damage.get(track, 0)))
	var summary := describe_damage_diff(clean_before, clean_after, prev_temp, after_temp)
	if summary.is_empty():
		summary = "Durability updated"
	return append_event(EVENT_DAMAGE_CHANGE, player_id, {
		"source": source,
		"damage": clean_after,
		"temporary_durability": after_temp.duplicate(true),
		"before_damage": clean_before,
		"before_temp": prev_temp.duplicate(true),
		"summary": summary,
	})


## Record a GM-applied or GM-approved FX energy update for a player seat.
func record_fx_energy_change(
	player_id: String,
	after_used: int,
	source: String = "gm",
	before_used: int = -1,
	rules = null
) -> Dictionary:
	var seat := seat_for(player_id)
	var prev_used := before_used
	var final_used := maxi(0, after_used)
	var spendable := 0
	if not seat.is_empty():
		var snap = seat.get("character_snapshot", {})
		if typeof(snap) == TYPE_DICTIONARY and CharacterSnapshot.is_usable(snap):
			var raw_char := CharacterSnapshot.character_of(snap)
			if prev_used < 0:
				prev_used = AlternityNum.as_int(raw_char.get("fx", {}).get("energy_used", 0))
			var updated_snap := CharacterSnapshot.with_updated_fx_energy(snap, final_used, rules)
			seat["character_snapshot"] = updated_snap
			var updated_char := CharacterSnapshot.character_of(updated_snap)
			final_used = AlternityNum.as_int(updated_char.get("fx", {}).get("energy_used", final_used))
			var fx_sum: Dictionary = updated_snap.get("fx_energy_summary", {}) if typeof(updated_snap.get("fx_energy_summary")) == TYPE_DICTIONARY else {}
			spendable = AlternityNum.as_int(fx_sum.get("spendable", 0))
	if prev_used < 0:
		prev_used = 0
	var summary := "FX Energy spent %d -> %d" % [prev_used, final_used]
	return append_event(EVENT_FX_ENERGY_CHANGE, player_id, {
		"source": source,
		"energy_used": final_used,
		"before_energy_used": prev_used,
		"spendable": spendable,
		"summary": summary,
	})


## Keep a ruled GM check until every intended player rolls or dismisses it.
func queue_called_check(check: Dictionary, target_player_id: String = "") -> void:
	var check_id := String(check.get("check_id", ""))
	if check_id.is_empty():
		return
	var waiting_for: Array = []
	if not target_player_id.is_empty():
		if has_seat(target_player_id):
			waiting_for.append(target_player_id)
	else:
		for seat in seats:
			if not bool(seat.get("is_gm", false)):
				waiting_for.append(String(seat.get("player_id", "")))
	if waiting_for.is_empty():
		pending_called_checks.erase(check_id)
		return
	pending_called_checks[check_id] = {
		"check": check.duplicate(true),
		"waiting_for": waiting_for,
	}


func pending_checks_for(player_id: String) -> Array:
	var out: Array = []
	for check_id in pending_called_checks:
		var entry = pending_called_checks[check_id]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var waiting = entry.get("waiting_for", [])
		if typeof(waiting) != TYPE_ARRAY or not waiting.has(player_id):
			continue
		var check = entry.get("check", {})
		if typeof(check) == TYPE_DICTIONARY:
			out.append(check.duplicate(true))
	return out


func resolve_called_check(check_id: String, player_id: String) -> bool:
	var entry = pending_called_checks.get(check_id, null)
	if typeof(entry) != TYPE_DICTIONARY:
		return false
	var waiting = entry.get("waiting_for", [])
	if typeof(waiting) != TYPE_ARRAY or not waiting.has(player_id):
		return false
	waiting.erase(player_id)
	if waiting.is_empty():
		pending_called_checks.erase(check_id)
	else:
		entry["waiting_for"] = waiting
	return true


func queue_attack(attack: Dictionary, target_player_id: String) -> void:
	var attack_id := String(attack.get("attack_id", ""))
	if attack_id.is_empty() or target_player_id.is_empty():
		return
	pending_attacks[attack_id] = {
		"target_player_id": target_player_id,
		"attack": attack.duplicate(true),
		"status": "pending",
		"round_id": String(attack.get("round_id", "")),
		"phase": String(attack.get("phase", "")),
	}


func pending_attacks_for(player_id: String, include_prepared: bool = false) -> Array:
	var out: Array = []
	for attack_id in pending_attacks:
		var entry = pending_attacks[attack_id]
		if typeof(entry) != TYPE_DICTIONARY or String(entry.get("target_player_id", "")) != player_id:
			continue
		if not include_prepared and String(entry.get("status", "pending")) != "pending":
			continue
		var attack = entry.get("attack", {})
		if typeof(attack) == TYPE_DICTIONARY:
			out.append(attack.duplicate(true))
	return out


func resolve_attack(attack_id: String, player_id: String, is_combat_phase: bool = false, resolved_data: Dictionary = {}) -> bool:
	var entry = pending_attacks.get(attack_id, null)
	if typeof(entry) != TYPE_DICTIONARY or String(entry.get("target_player_id", "")) != player_id:
		return false
	if is_combat_phase:
		entry["status"] = "prepared"
		entry["resolved"] = resolved_data.duplicate(true)
		pending_attacks[attack_id] = entry
	else:
		pending_attacks.erase(attack_id)
	return true


func commit_attack(attack_id: String, player_id: String = "") -> bool:
	var entry = pending_attacks.get(attack_id, null)
	if typeof(entry) != TYPE_DICTIONARY:
		return false
	if not player_id.is_empty() and String(entry.get("target_player_id", "")) != player_id:
		return false
	pending_attacks.erase(attack_id)
	if not closing_state.is_empty():
		var pending: Array = closing_state.get("pending_attack_ids", [])
		pending.erase(attack_id)
		closing_state["pending_attack_ids"] = pending
	return true


func dismiss_pending_attack(attack_id: String) -> bool:
	var entry = pending_attacks.get(attack_id, null)
	if typeof(entry) != TYPE_DICTIONARY:
		return false
	if String(entry.get("status", "pending")) != "pending":
		# As required, an already-resolved hit awaiting damage commit cannot be dismissed!
		return false
	cancelled_attacks[attack_id] = entry.duplicate(true)
	pending_attacks.erase(attack_id)
	return true


func is_attack_cancelled(attack_id: String) -> bool:
	return cancelled_attacks.has(attack_id)


func begin_phase_closing(round_id: String, phase: String, operation_id: String = "") -> Dictionary:
	var op_id := operation_id if not operation_id.is_empty() else new_id()
	var prepared_ids: Array = []
	var player_map: Dictionary = {}
	for entry in prepared_attacks_for_phase(round_id, phase):
		var aid: String = String(entry.get("attack_id", ""))
		var target_pid: String = String(entry.get("target_player_id", ""))
		if not aid.is_empty():
			prepared_ids.append(aid)
			if not target_pid.is_empty():
				var list: Array = player_map.get(target_pid, [])
				list.append(aid)
				player_map[target_pid] = list
	closing_state = {
		"operation_id": op_id,
		"round_id": round_id,
		"phase": phase,
		"started_at": int(Time.get_unix_time_from_system()),
		"pending_attack_ids": prepared_ids,
		"expected_player_attacks": player_map,
	}
	return closing_state.duplicate(true)


func is_phase_closing() -> bool:
	return not closing_state.is_empty()


func closing_operation_id() -> String:
	return String(closing_state.get("operation_id", ""))


func acknowledge_closing_attack(operation_id: String, attack_id: String) -> void:
	if String(closing_state.get("operation_id", "")) == operation_id:
		var pending: Array = closing_state.get("pending_attack_ids", [])
		pending.erase(attack_id)
		closing_state["pending_attack_ids"] = pending


func is_closing_complete(operation_id: String = "") -> bool:
	if closing_state.is_empty():
		return true
	if not operation_id.is_empty() and String(closing_state.get("operation_id", "")) != operation_id:
		return false
	var pending: Array = closing_state.get("pending_attack_ids", [])
	return pending.is_empty()


func finish_phase_closing() -> void:
	closing_state.clear()


func cancel_phase_closing() -> void:
	closing_state.clear()


func unresolved_attacks_for_phase(round_id: String, phase: String) -> Array:
	var out: Array = []
	for attack_id in pending_attacks:
		var entry = pending_attacks[attack_id]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		if String(entry.get("round_id", "")) == round_id and String(entry.get("phase", "")) == phase:
			if String(entry.get("status", "pending")) == "pending":
				out.append(entry.duplicate(true))
	return out


func prepared_attacks_for_phase(round_id: String, phase: String) -> Array:
	var out: Array = []
	for attack_id in pending_attacks:
		var entry = pending_attacks[attack_id]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var atk = entry.get("attack", {}) if typeof(entry.get("attack")) == TYPE_DICTIONARY else {}
		var ent_round := String(entry.get("round_id", atk.get("round_id", "")))
		var ent_phase := String(entry.get("phase", atk.get("phase", "")))
		if ent_round == round_id and ent_phase == phase:
			if String(entry.get("status", "pending")) == "prepared":
				var item: Dictionary = entry.duplicate(true)
				item["attack_id"] = attack_id
				out.append(item)
	return out


# --- What this table checks ------------------------------------------------

## Count one more check on a skill, and return the new total.
##
## Called when the GM rules on a request or calls for a check -- both are the GM
## deciding that this skill matters right now, which is what the shortcuts are
## trying to predict.
func note_check(skill_id: int) -> int:
	if skill_id < 0:
		return 0
	var key := str(skill_id)
	var count := AlternityNum.as_int(check_counts.get(key, 0)) + 1
	check_counts[key] = count
	return count


func check_count(skill_id: int) -> int:
	return AlternityNum.as_int(check_counts.get(str(skill_id), 0))


## The skills this table checks most, commonest first.
##
## Returns [{skill_id, count}], at most `limit` of them. Ties break by skill id
## so the shortcut row does not reshuffle itself between renders for no reason.
func most_checked(limit: int = 6) -> Array:
	var rows: Array = []
	for key in check_counts:
		rows.append({
			"skill_id": AlternityNum.as_int(key, -1),
			"count": AlternityNum.as_int(check_counts[key]),
		})
	rows.sort_custom(func(a, b):
		if AlternityNum.as_int(a["count"]) == AlternityNum.as_int(b["count"]):
			return AlternityNum.as_int(a["skill_id"]) < AlternityNum.as_int(b["skill_id"])
		return AlternityNum.as_int(a["count"]) > AlternityNum.as_int(b["count"]))
	return rows.slice(0, maxi(0, limit))


# --- Event log -------------------------------------------------------------

## Append one event. Stamps time and a monotonic sequence number so the log
## stays ordered even when two events share a timestamp.
func append_event(kind: String, player_id: String, payload: Dictionary) -> Dictionary:
	payload = payload.duplicate(true)
	if npcs.has(player_id):
		payload["npc"] = true
		# NPC information (checks, rolls, stats, names, NPC-targeted damage) is
		# strictly private to the GM and never broadcast to players.
		var keep_public_buff := (
			kind == EVENT_BUFF
			and not String(payload.get("target_player_id", "")).is_empty()
			and not npcs.has(String(payload.get("target_player_id", "")))
		)
		if not keep_public_buff:
			payload["gm_only"] = true
	if String(payload.get("character_name", "")).strip_edges().is_empty():
		var seat := seat_for(player_id)
		if npcs.has(player_id) or player_id.is_empty() or bool(seat.get("is_gm", false)) or not CharacterSnapshot.hero_name_of(seat.get("character_snapshot", {})).is_empty():
			payload["character_name"] = character_name_for(player_id)
	_last_seq += 1
	var event := {
		"seq": _last_seq,
		"kind": kind,
		"player_id": player_id,
		"at": int(Time.get_unix_time_from_system()),
		"payload": payload,
	}
	events.append(event)
	return event


## Public identity only; never expose a character sheet to identify a log entry.
func character_name_for(player_id: String) -> String:
	if player_id.is_empty():
		return "GM"
	if npcs.has(player_id):
		return String(npcs[player_id].get("hero_name", "NPC"))
	var seat := seat_for(player_id)
	if bool(seat.get("is_gm", false)):
		return "GM"
	var hero := CharacterSnapshot.hero_name_of(seat.get("character_snapshot", {})).strip_edges()
	return hero if not hero.is_empty() else String(seat.get("player_name", "Departed character"))


## Record a completed roll. Takes the serialized RollResult, which is what
## arrives from a player device once their dice have settled.
func append_roll(player_id: String, roll: Dictionary) -> Dictionary:
	return append_event(EVENT_ROLL, player_id, roll)


## Record a resolved attack against a seat. Takes the serialized CombatAttack.
func append_attack(player_id: String, attack: Dictionary) -> Dictionary:
	return append_event(EVENT_ATTACK, player_id, attack)


## Record a buff or beneficial skill (e.g. Fortitude) cast on a seat.
func append_buff(player_id: String, buff: Dictionary) -> Dictionary:
	return append_event(EVENT_BUFF, player_id, buff)


## Record a chat message. `to_player_id` empty means the whole table; set it for
## a private line between one player and the GM.
func append_chat(player_id: String, text: String, to_player_id: String = "") -> Dictionary:
	return append_event(EVENT_CHAT, player_id, {"text": text, "to": to_player_id})


## Events involving a player, newest last. Includes private messages addressed
## to them as well as their own.
func events_for(player_id: String) -> Array:
	var out: Array = []
	for event in events:
		if String(event.get("player_id", "")) == player_id:
			out.append(event)
			continue
		var payload = event.get("payload", {})
		if typeof(payload) == TYPE_DICTIONARY and String(payload.get("to", "")) == player_id:
			out.append(event)
	return out


## The most recent `count` events, for showing a returning player what they
## missed without loading a year of history.
func recent_events(count: int) -> Array:
	if count <= 0 or events.is_empty():
		return []
	return events.slice(maxi(0, events.size() - count))


## Everything issued after `seq`, which is what a reconnecting client asks for.
##
## The client remembers the last sequence number it saw; the host replays from
## there. Nothing is re-derived from the payloads -- seats already carry current
## state -- so a gap caused by log compaction costs history, never correctness.
func events_since(seq: int) -> Array:
	var out: Array = []
	for event in events:
		if AlternityNum.as_int(event.get("seq", 0)) > seq:
			out.append(event)
	return out


## Everything after `seq` that one player was entitled to receive live.
##
## Reconnect replay must obey the same privacy boundary as live delivery: table
## events are public, while a private line belongs only to its author and its
## addressee. Sending events_since() directly would reveal every missed whisper.
func visible_events_since(player_id: String, seq: int) -> Array:
	var out: Array = []
	for event in events:
		if AlternityNum.as_int(event.get("seq", 0)) <= seq:
			continue
		var payload = event.get("payload", {})
		var to := String(payload.get("to", "")) if typeof(payload) == TYPE_DICTIONARY else ""
		if typeof(payload) == TYPE_DICTIONARY and bool(payload.get("gm_only", false)):
			continue
		if to.is_empty() or to == player_id or String(event.get("player_id", "")) == player_id:
			out.append(project_public_event(event))
	return out


## Sanitize one event for delivery to player devices using this campaign's NPC
## registry, ensuring NPC checks, scores, and hidden NPC names never cross the wire.
func project_public_event(event: Dictionary) -> Dictionary:
	var copy := public_event(event)
	var kind := String(copy.get("kind", ""))
	var payload = copy.get("payload", {})
	if typeof(payload) != TYPE_DICTIONARY:
		return copy
	if kind == EVENT_ATTACK:
		copy["payload"] = sanitize_attack_for_player(payload)
	elif kind == EVENT_BUFF and bool(payload.get("npc", false)):
		var caster_id := String(copy.get("player_id", ""))
		if npcs.has(caster_id):
			payload["caster_name"] = character_name_for(caster_id) if is_npc_known(caster_id) else "Someone"
			payload["character_name"] = payload["caster_name"]
	return copy


## Strip GM-private NPC check data and hide NPC names on attacks sent to players.
##
## Players never see NPC roll details or hidden NPC identities; only the settled
## attack facts (weapon, degree, damage, impact, firepower) cross the wire.
func sanitize_attack_for_player(attack: Dictionary) -> Dictionary:
	var copy := attack.duplicate(true)
	var details = copy.get("details", {})
	var attacker_id := ""
	if typeof(details) == TYPE_DICTIONARY:
		attacker_id = String(details.get("attacker_id", ""))
		details.erase("to_hit")
		details.erase("step_breakdown")
		details.erase("target_defence")
		details.erase("dodge_step")
		if npcs.has(attacker_id):
			details.erase("attacker_id")
			details["attacker_name"] = "An attacker"
	if npcs.has(attacker_id):
		copy["attacker_name"] = "An attacker"
	return copy


static func public_event(event: Dictionary) -> Dictionary:
	var copy := event.duplicate(true)
	var payload: Dictionary = copy.get("payload", {})
	if bool(payload.get("npc", false)):
		_redact_npc_scores(payload)
	return copy


static func _redact_npc_scores(data: Dictionary) -> void:
	for key in ["ordinary", "good", "amazing", "player_step", "step_breakdown", "check_score", "character", "character_snapshot"]:
		data.erase(key)
	for value in data.values():
		if value is Dictionary:
			_redact_npc_scores(value)


## Highest sequence number issued, whether or not that event is still in memory.
func last_seq() -> int:
	return _last_seq


## Raise the sequence high-water mark without adding an event.
##
## Needed when a stored log has been compacted: the header remembers how far the
## campaign got, and the surviving lines start later than that. Only ever raises
## it -- lowering would reissue numbers that are already spent.
func restore_last_seq(seq: int) -> void:
	_last_seq = maxi(_last_seq, seq)


## Replace the in-memory log with events that already carry sequence numbers.
##
## Used by the store when loading, and by a client applying a replay. Sequence
## numbers are preserved rather than reassigned, and the counter advances to the
## highest one seen so later appends cannot collide with a trimmed prefix.
func adopt_events(loaded: Array) -> void:
	events = loaded.duplicate(true)
	for event in events:
		_last_seq = maxi(_last_seq, AlternityNum.as_int(event.get("seq", 0)))


## Append an event that was issued elsewhere, keeping its sequence number.
##
## Returns false for one already present, so a replay that overlaps what the
## client already has is idempotent rather than duplicating the tail.
func adopt_event(event: Dictionary) -> bool:
	var seq := AlternityNum.as_int(event.get("seq", 0))
	for existing in events:
		if AlternityNum.as_int(existing.get("seq", 0)) == seq:
			return false
	events.append(event.duplicate(true))
	_last_seq = maxi(_last_seq, seq)
	return true


## Drop all but the newest `keep` events from memory.
##
## Safe because seats carry current state: AP totals, character bindings and GM
## designation all live on the seat, not in the log. Sequence numbers of what
## remains are untouched, so replay still lines up.
func trim_events(keep: int) -> int:
	if keep < 0 or events.size() <= keep:
		return 0
	var dropped := events.size() - keep
	events = events.slice(dropped)
	return dropped


## Award achievement points to a player seat.
## Works whether the player is currently connected or disconnected.
func award_ap(player_id: String, amount: int, reason: String = AP_REASON_COMPLETION) -> Dictionary:
	var safe_amount: int = max(0, amount)
	var seat := seat_for(player_id)
	var prev_ap: int = AlternityNum.as_int(seat.get("achievement_points", 0)) if not seat.is_empty() else 0
	var new_ap: int = prev_ap + safe_amount

	if not seat.is_empty():
		seat["achievement_points"] = new_ap
		var pending: Array = seat.get("pending_ap_awards", [])
		pending.append({
			"amount": safe_amount,
			"reason": reason,
			"at": int(Time.get_unix_time_from_system()),
		})
		seat["pending_ap_awards"] = pending

	return append_event(EVENT_AP_AWARD, player_id, {
		"amount": safe_amount,
		"reason": reason,
		"previous_ap": prev_ap,
		"new_ap": new_ap,
	})


## Award achievement points to all seats (e.g. all heroes completing an adventure).
##
## Refuses a reason that only makes sense for one person: a "Heroism Bonus" for
## everybody is not a heroism bonus. Returns an empty array in that case, so a
## caller that ignores the result awards nothing rather than the wrong thing.
func award_table_ap(amount: int, reason: String = AP_REASON_COMPLETION) -> Array:
	var events_out: Array = []
	var trimmed := reason.strip_edges()
	if trimmed.is_empty():
		trimmed = AP_REASON_COMPLETION
	if trimmed in [AP_REASON_ROLEPLAYING, AP_REASON_HEROISM]:
		push_warning("CampaignSession: %s is awarded to one player, not the table" % trimmed)
		return events_out
	for seat in seats:
		var pid := String(seat.get("player_id", ""))
		if not pid.is_empty() and not bool(seat.get("is_gm", false)):
			events_out.append(award_ap(pid, amount, trimmed))
	return events_out


## Manually set a seat's total achievement points.
func set_seat_ap(player_id: String, total_ap: int, reason: String = "GM Adjustment") -> Dictionary:
	var safe_ap: int = max(0, total_ap)
	var seat := seat_for(player_id)
	var prev_ap: int = AlternityNum.as_int(seat.get("achievement_points", 0)) if not seat.is_empty() else 0

	if not seat.is_empty():
		seat["achievement_points"] = safe_ap

	return append_event(EVENT_AP_SET, player_id, {
		"previous_ap": prev_ap,
		"new_ap": safe_ap,
		"reason": reason,
	})


## Grant a GM-given perk or flaw to a player seat.
## Works whether the player is currently connected or disconnected (replayed on reconnect).
func grant_perk_or_flaw(
	player_id: String,
	kind: String,
	option_id: String,
	option_name: String,
	value: int,
	reason: String = ""
) -> Dictionary:
	var safe_kind := "perk" if kind == "perk" else "flaw"
	var display := option_name.strip_edges()
	if display.is_empty():
		display = option_id
	return append_event(EVENT_PERK_FLAW_GRANT, player_id, {
		"kind": safe_kind,
		"option_id": option_id,
		"option_name": display,
		"value": maxi(0, value),
		"reason": reason.strip_edges(),
	})


func get_seat_ap(player_id: String) -> int:
	var seat := seat_for(player_id)
	return AlternityNum.as_int(seat.get("achievement_points", 0)) if not seat.is_empty() else 0


func get_pending_ap_awards(player_id: String) -> Array:
	var seat := seat_for(player_id)
	return seat.get("pending_ap_awards", []).duplicate(true) if not seat.is_empty() else []


func claim_pending_ap_awards(player_id: String) -> Array:
	var seat := seat_for(player_id)
	if seat.is_empty():
		return []
	var pending: Array = seat.get("pending_ap_awards", []).duplicate(true)
	seat["pending_ap_awards"] = []
	return pending


func set_campaign_optional_rule(rule_id: String, enabled: bool) -> void:
	optional_rules[rule_id] = enabled


func get_campaign_optional_rules() -> Dictionary:
	return optional_rules.duplicate(true)


func set_campaign_supplement(supplement_id: String, enabled: bool) -> void:
	if supplements.is_empty():
		supplements = _default_supplements()
	supplements[supplement_id] = enabled


func get_campaign_supplements() -> Dictionary:
	var out := _default_supplements()
	for supp_id in supplements:
		out[String(supp_id)] = bool(supplements[supp_id])
	return out


# --- Persistence -----------------------------------------------------------

## NPCs belong to the host campaign, never to player seats.
var npcs: Dictionary = {}
var staged_npc_attacks: Array = []
## Per-NPC campaign metadata owned by the GM, keyed by npc_id:
## { "known": bool, "public_notes": String }
var npc_meta: Dictionary = {}

func add_npc(character: Dictionary) -> String:
	var id := "npc_" + new_id()
	npcs[id] = character.duplicate(true)
	return id

func remove_npc(id: String) -> bool:
	npc_meta.erase(id)
	return npcs.erase(id)


func is_npc_known(npc_id: String) -> bool:
	if not npcs.has(npc_id):
		return false
	var meta = npc_meta.get(npc_id, {})
	return typeof(meta) == TYPE_DICTIONARY and bool(meta.get("known", false))


func npc_public_notes(npc_id: String) -> String:
	var meta = npc_meta.get(npc_id, {})
	if typeof(meta) != TYPE_DICTIONARY:
		return ""
	return String(meta.get("public_notes", ""))


func set_npc_known(npc_id: String, known: bool) -> void:
	if not npcs.has(npc_id):
		return
	var meta: Dictionary = npc_meta.get(npc_id, {}) if typeof(npc_meta.get(npc_id)) == TYPE_DICTIONARY else {}
	meta["known"] = known
	if not meta.has("public_notes"):
		meta["public_notes"] = ""
	npc_meta[npc_id] = meta


func set_npc_public_notes(npc_id: String, notes: String) -> void:
	if not npcs.has(npc_id):
		return
	var meta: Dictionary = npc_meta.get(npc_id, {}) if typeof(npc_meta.get(npc_id)) == TYPE_DICTIONARY else {}
	meta["public_notes"] = notes.strip_edges()
	npc_meta[npc_id] = meta


## Public list of NPCs the GM has explicitly marked "Known to players".
## Carries only portrait, name, and the GM's shared note -- never stats or checks.
func known_npcs_public() -> Array:
	var out: Array = []
	for id in npcs:
		var npc_id := String(id)
		if not is_npc_known(npc_id):
			continue
		var npc_char: Dictionary = npcs[npc_id]
		out.append({
			"npc_id": npc_id,
			"name": String(npc_char.get("hero_name", "NPC")),
			"portrait": String(npc_char.get("portrait", "")),
			"notes": npc_public_notes(npc_id),
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return String(a.get("name", "")).naturalnocasecmp_to(String(b.get("name", ""))) < 0)
	return out

func stage_npc_attack(attack_data: Dictionary) -> void:
	staged_npc_attacks.append(attack_data.duplicate(true))

func clear_staged_npc_attacks() -> void:
	staged_npc_attacks.clear()

func commit_staged_npc_attacks(rules: AlternityRules) -> Array:
	var knockouts: Array = []
	if staged_npc_attacks.is_empty():
		return knockouts
	for staged in staged_npc_attacks:
		var id: String = String(staged.get("npc_id", ""))
		var attack_dict: Dictionary = staged.get("attack", {})
		var attack := CombatAttack.from_dict(attack_dict)
		var absorbed: int = AlternityNum.as_int(staged.get("absorbed", 0))
		var down: bool = bool(staged.get("down", false))
		if not npcs.has(id) or attack == null:
			continue
		var doc := CharacterDoc.from_dict(rules, npcs[id])
		if attack.hits():
			var toughness: String = rules.combat.toughness_of(doc.raw())
			doc.apply([CharacterDoc.DAMAGE], func(character):
				return rules.apply_damage(
					character,
					attack.damage,
					attack.track_name(),
					absorbed,
					attack.firepower,
					toughness
				)
			)
			npcs[id] = doc.to_dict()
			var is_ko: bool = down or bool(rules.combat.is_knocked_out(doc.raw()))
			if is_ko:
				knockouts.append({
					"npc_id": id,
					"condition": rules.combat.condition_of(doc.raw())
				})
	staged_npc_attacks.clear()
	return knockouts

func to_dict() -> Dictionary:
	return {
		"format_version": format_version,
		"campaign_id": campaign_id,
		"display_name": display_name,
		"created_at": created_at,
		"last_seq": _last_seq,
		"seats": seats.duplicate(true),
		"npcs": npcs.duplicate(true),
		"npc_meta": npc_meta.duplicate(true),
		"staged_npc_attacks": staged_npc_attacks.duplicate(true),
		"events": events.duplicate(true),
		"optional_rules": optional_rules.duplicate(true),
		"supplements": get_campaign_supplements(),
		"check_counts": check_counts.duplicate(true),
		"active_round": active_round.duplicate(true),
		"pending_check_requests": pending_check_requests.duplicate(true),
		"pending_durability_requests": pending_durability_requests.duplicate(true),
		"pending_called_checks": pending_called_checks.duplicate(true),
		"pending_attacks": pending_attacks.duplicate(true),
		"cancelled_attacks": cancelled_attacks.duplicate(true),
		"closing_state": closing_state.duplicate(true),
	}


static func from_dict(data: Dictionary) -> CampaignSession:
	var session := CampaignSession.new()
	session.format_version = FORMAT_VERSION
	session.campaign_id = String(data.get("campaign_id", new_id()))
	session.display_name = String(data.get("display_name", "New Campaign"))
	session.created_at = AlternityNum.as_int(data.get("created_at", 0))

	var npc_data = data.get("npcs", {})
	session.npcs = npc_data.duplicate(true) if npc_data is Dictionary else {}
	var npc_meta_data = data.get("npc_meta", {})
	session.npc_meta = npc_meta_data.duplicate(true) if npc_meta_data is Dictionary else {}
	var seats_data = data.get("seats", [])
	session.seats = seats_data.duplicate(true) if typeof(seats_data) == TYPE_ARRAY else []

	var events_data = data.get("events", [])
	session.adopt_events(events_data if typeof(events_data) == TYPE_ARRAY else [])
	session.restore_last_seq(AlternityNum.as_int(data.get("last_seq", 0)))

	var rules_data = data.get("optional_rules", {})
	session.optional_rules = rules_data.duplicate(true) if typeof(rules_data) == TYPE_DICTIONARY else {}

	var supp_data = data.get("supplements", {})
	session.supplements = _default_supplements()
	if typeof(supp_data) == TYPE_DICTIONARY:
		for supp_id in supp_data:
			session.supplements[String(supp_id)] = bool(supp_data[supp_id])

	var counts = data.get("check_counts", {})
	session.check_counts = counts.duplicate(true) if typeof(counts) == TYPE_DICTIONARY else {}

	var fight = data.get("active_round", {})
	session.active_round = fight.duplicate(true) if typeof(fight) == TYPE_DICTIONARY else {}
	var requests = data.get("pending_check_requests", [])
	session.pending_check_requests = requests.duplicate(true) if typeof(requests) == TYPE_ARRAY else []
	var dur_requests = data.get("pending_durability_requests", [])
	session.pending_durability_requests = dur_requests.duplicate(true) if typeof(dur_requests) == TYPE_ARRAY else []
	var called = data.get("pending_called_checks", {})
	session.pending_called_checks = called.duplicate(true) if typeof(called) == TYPE_DICTIONARY else {}
	var attacks = data.get("pending_attacks", {})
	session.pending_attacks = attacks.duplicate(true) if typeof(attacks) == TYPE_DICTIONARY else {}
	var cancelled = data.get("cancelled_attacks", {})
	session.cancelled_attacks = cancelled.duplicate(true) if typeof(cancelled) == TYPE_DICTIONARY else {}
	var closing = data.get("closing_state", {})
	session.closing_state = closing.duplicate(true) if typeof(closing) == TYPE_DICTIONARY else {}
	var staged = data.get("staged_npc_attacks", [])
	session.staged_npc_attacks = staged.duplicate(true) if typeof(staged) == TYPE_ARRAY else []
	return session
