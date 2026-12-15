extends "res://tools/test_harness.gd"
##
## The single-device half of the multiplayer feature, driven through the real
## shell: campaign list, GM screen, seats, AP awards and the event feed.
##
## Phase M1's checkpoint stated as a test -- a GM can run a session on one
## device, award AP, and reopen the campaign later with the log intact. The
## reopen is done by tearing the shell down and building a second one against
## the same directory, because "it is still in memory" is not the claim.
##
## Runs against scratch directories for both stores. Without that it would read
## and overwrite real characters and real campaigns.
##

const SHELL := preload("res://scenes/ui/app_shell.tscn")
const Session := preload("res://scripts/core/session/campaign_session.gd")
const ATTACK_ROUTE := preload("res://scenes/ui/routes/combat_attack_route.tscn")
const BLAST_ROUTE := preload("res://scenes/ui/routes/combat_blast_route.tscn")

const TEST_DIR := "user://__gm_test__/"
const TEST_CAMPAIGN_DIR := "user://__gm_test_campaigns__/"

var _shell


func _init() -> void:
	begin_async("gm screen", 1200)
	_run.call_deferred()


func _run() -> void:
	_wipe(TEST_DIR)
	_wipe(TEST_CAMPAIGN_DIR)

	_shell = _new_shell()
	await process_frame
	await process_frame

	await _test_reaches_the_campaign_list()
	await _test_create_campaign()
	await _test_seats_come_from_joining()
	await _test_players_commit_their_own_character()
	await _test_award_ap()
	await _test_table_award()
	await _test_set_ap()
	await _test_grant_perk_and_flaw()
	await _test_feed()
	await _test_manual_attack_steps()
	await _test_attack_targets()
	await _test_combat_flow_barriers_and_ledger()
	await _test_a_blast()
	await _test_remove_seat()
	await _test_back_unwinds()
	await _test_rename_and_delete()
	await _test_reopen_a_week_later()

	if is_instance_valid(_shell):
		_shell.queue_free()
	_wipe(TEST_DIR)
	_wipe(TEST_CAMPAIGN_DIR)
	finish()


func _new_shell():
	var shell = SHELL.instantiate()
	shell.store_directory = TEST_DIR
	shell.campaign_directory = TEST_CAMPAIGN_DIR
	root.add_child(shell)
	return shell


func _wipe(dir_path: String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for file_name in dir.get_files():
		DirAccess.remove_absolute(dir_path + file_name)


func _screens() -> Control:
	return _shell.get_node_or_null("Screens")


func _find(script_fragment: String) -> Node:
	var host := _screens()
	if host == null:
		return null
	for child in host.get_children():
		var script = child.get_script()
		if script != null and String(script.resource_path).contains(script_fragment):
			return child
	return null


func _campaign_screen():
	return _find("campaign_select")


func _gm_screen():
	return _find("gm_screen")


## Answer whatever route is open, the way a person would.
func _answer(result: Variant) -> void:
	var responder := func() -> void:
		await process_frame
		var route = _shell.router._host.top_route()
		if route != null:
			route.close(result)
	responder.call_deferred()


# --- Getting there ---------------------------------------------------------

func _test_reaches_the_campaign_list() -> void:
	var select = _find("character_select")
	if not check(select != null, "the shell opens on the character list"):
		return
	check_true(_shell.campaigns != null, "the shell built a campaign store")
	check_eq(_shell.campaigns.list().size(), 0, "the scratch campaign store starts empty")

	select.campaigns_opened.emit()
	await process_frame
	check_true(_campaign_screen() != null, "the campaign list is reachable from the character list")
	check_true(_find("character_select") == null, "and it replaces the character list rather than stacking on it")


func _test_create_campaign() -> void:
	var screen = _campaign_screen()
	if not check(screen != null, "the campaign list is showing"):
		return

	# Cancelling the name prompt must not leave a nameless campaign behind.
	_answer(null)
	await screen._on_create_pressed()
	check_eq(_shell.campaigns.list().size(), 0, "cancelling the name prompt creates nothing")

	_answer("The Verge")
	await screen._on_create_pressed()
	await process_frame

	check_eq(_shell.campaigns.list().size(), 1, "naming it creates and saves the campaign")
	var gm = _gm_screen()
	check_true(gm != null, "creating a campaign opens the GM screen")
	if gm != null:
		check_eq(gm.session().display_name, "The Verge", "the GM screen shows the new campaign")
		check_eq(gm.session().seats.size(), 0, "a new campaign starts with no seats")


# --- Seats -----------------------------------------------------------------

## Seats come from joining, not from the GM adding them.
##
## The GM screen used to have an "Add seat" button, which was a way to describe
## a player rather than to have one -- a seat with a name and nothing behind it,
## that no device would ever connect to. A seat now means somebody joined.
func _test_seats_come_from_joining() -> void:
	var gm = _gm_screen()
	if not check(gm != null, "the GM screen is showing"):
		return

	check_false(
		gm.has_method("_on_add_seat_pressed"),
		"the GM cannot add a seat by hand -- joining is what makes one"
	)
	check_false(
		gm.has_method("_on_make_gm_pressed"),
		"and cannot hand the GM role to somebody else"
	)
	check_eq(gm.session().seats.size(), 0, "a new campaign has nobody at it")

	# What the handshake does when a player joins. Driving the model directly
	# rather than standing up a second shell: this suite is about the screen, and
	# smoke_table_session already runs the real join end to end.
	gm.session().set_gm(gm.session().add_seat("Rodri"))
	for name in ["Alice", "Bob"]:
		var joined: String = gm.session().add_seat(name)
		gm.session().append_event(Session.EVENT_JOIN, joined, {"player_name": name})
	_shell.campaigns.save(gm.session())
	gm.refresh()
	await process_frame

	check_eq(gm.session().seats.size(), 3, "the GM and two players are seated")
	check_eq(
		String(gm.session().gm_seat().get("player_name", "")), "Rodri",
		"the hosting device is the GM"
	)

	var stored = _shell.campaigns.load_session(gm.session().campaign_id)
	check_eq(stored.seats.size(), 3, "seats are written to disk")

	# Every join is in the log, so a GM can see who arrived when.
	var joins := 0
	for event in gm.session().events:
		if String(event.get("kind", "")) == Session.EVENT_JOIN:
			joins += 1
	check_eq(joins, 2, "each arrival is logged as a join event")


func _seat_id(gm, player_name: String) -> String:
	for seat in gm.session().seats:
		if String(seat.get("player_name", "")) == player_name:
			return String(seat.get("player_id", ""))
	return ""


## A player commits their own character; the GM reads it and cannot change it.
##
## The GM screen used to carry a dropdown on every seat listing the heroes on the
## GM's device, which let a GM put a player on a character the player had never
## seen -- and could only ever offer characters the GM happened to have.
func _test_players_commit_their_own_character() -> void:
	var gm = _gm_screen()
	if not check(gm != null, "the GM screen is showing"):
		return

	check_false(
		gm.has_method("_on_character_chosen"),
		"the GM cannot choose which hero a player uses"
	)

	# What the player's device sends when they commit. Built here from a real
	# document so the snapshot has a real character inside it.
	var doc = CharacterDoc.new(_shell.rules)
	doc.set_hero_name("Vance Kellar")
	var picture := Image.create(64, 64, false, Image.FORMAT_RGB8)
	picture.fill(Color.CORNFLOWER_BLUE)
	doc.apply([CharacterDoc.META], func(c): c["portrait"] = CharacterPortrait.encode(picture))
	var alice := _seat_id(gm, "Alice")
	check_true(
		gm.session().commit_character(alice, CharacterSnapshot.of_doc(doc)),
		"the player commits their character"
	)
	_shell.campaigns.save(gm.session())
	gm.refresh()
	await process_frame

	check_true(gm.session().has_committed_character(alice), "the seat holds it")
	check_eq(
		CharacterSnapshot.hero_name_of(gm.session().committed_character(alice)), "Vance Kellar",
		"and the GM can see who they are playing"
	)

	var stored = _shell.campaigns.load_session(gm.session().campaign_id)
	check_true(
		stored.has_committed_character(alice),
		"the committed character is persisted, so it survives reopening the campaign"
	)

	# The numbers the roster shows come from the committed character through the
	# rules engine, so this screen and the player's own sheet cannot disagree.
	var summary: Dictionary = gm._summary_of(gm.session().committed_character(alice))
	check_false(summary.is_empty(), "the committed character summarises")
	check_eq(
		AlternityNum.as_int(summary.get("durability", {}).get("stun", 0)),
		AlternityNum.as_int(doc.summary().get("durability", {}).get("stun", -1)),
		"the GM sees the same durability the sheet does"
	)

	# The whole sheet crossed the wire, which is what lets the GM open it. The
	# ownership rule is about who writes, not about what is sent.
	var committed := CharacterSnapshot.character_of(gm.session().committed_character(alice))
	check_false(committed.is_empty(), "the whole character is there to open")
	check_eq(String(committed.get("hero_name", "")), "Vance Kellar", "and it is the right one")
	var opened = CharacterSnapshot.doc_of(gm.session().committed_character(alice), _shell.rules)
	check(opened != null, "it opens as a document the sheet can render")
	if opened != null:
		check_eq(
			opened.source_file, "",
			"with no file behind it, so the GM's copy has nothing to save over"
		)

	# A seat nobody has committed to yet reads as empty rather than as a hero
	# with no numbers.
	var bob := _seat_id(gm, "Bob")
	check_false(gm.session().has_committed_character(bob), "an uncommitted seat has no character")
	check_true(gm._summary_of(gm.session().committed_character(bob)).is_empty(), "and no numbers")

	# The roster shows the committed hero's picture; a seat with no hero has none
	# to show, and an initial would put a face on "No character yet".
	var portraits: Array = gm._roster_list.find_children("RosterPortrait", "", true, false)
	check_eq(portraits.size(), 1, "the roster shows a portrait for the committed hero only")
	if portraits.size() == 1:
		check_eq(
			portraits[0].find_children("", "TextureRect", true, false).size(), 1,
			"and it is their picture, not the initial"
		)

	# Opening the committed sheet presents CHARACTER_VIEW_ROUTE, and on desktop
	# the tab context is updated to wide layout in _ready.
	var top_seen := [null]
	var inspector := func() -> void:
		await process_frame
		var route = _shell.router._host.top_route()
		top_seen[0] = route
		if route != null:
			check_true(route._tab.ctx.is_wide_layout, "sheet context was updated to wide layout in _ready")
			route.close(null)
	inspector.call_deferred()

	await gm._on_open_sheet_pressed(alice)
	check(top_seen[0] != null, "opening the sheet presented the character view route")

	# Live condition, damage readouts, and quick GM actions (Whisper + targeted Call check).
	doc.apply([CharacterDoc.DAMAGE, CharacterDoc.FX], func(c):
		c["damage"]["mortal"] = 1
		c["active_fx_effects"] = {"Fortitude": {"caster_name": "Vance", "degree": "Good", "rank": 2}})
	gm.session().commit_character(alice, CharacterSnapshot.of_doc(doc))
	gm.refresh()
	await process_frame

	var roster_texts: Array = []
	for lbl in gm._roster_list.find_children("", "Label", true, false):
		roster_texts.append((lbl as Label).text)
	check_true(roster_texts.has("Dying"), "GM roster card surfaces live Dying condition pill")
	check_true(roster_texts.has("Fortitude"), "GM roster card surfaces active FX pill")
	check_true(roster_texts.has("Offline"), "GM roster card shows Offline status pill when not connected")
	check_true(roster_texts.has("Mortal"), "GM roster card renders live durability track labels")

	# Whisper quick action targets Alice in the chat picker.
	gm._on_whisper_pressed(alice)
	check_eq(
		String(gm._chat_target.get_item_metadata(gm._chat_target.get_selected())), alice,
		"Whisper button selects that player in the private chat target picker"
	)

	# Targeted Call check pre-selects Alice in CheckStepRoute.
	var default_recipient_seen := [""]
	var check_responder := func() -> void:
		await process_frame
		var pick_route = _shell.router._host.top_route()
		if pick_route != null:
			pick_route.close(_shell.rules.get_skill_by_id(1))
		await process_frame
		await process_frame
		var step_route = _shell.router._host.top_route()
		if step_route != null and step_route.get("_recipient") != null:
			default_recipient_seen[0] = String(step_route._recipient.get_selected_metadata())
			step_route.close(null)
	check_responder.call_deferred()
	await gm._on_call_check_for_player_pressed(alice)
	check_eq(default_recipient_seen[0], alice, "Call check on a player card pre-selects that player")

	# Reset Vance's damage so later tests start clean.
	doc.apply([CharacterDoc.DAMAGE, CharacterDoc.FX], func(c):
		c["damage"]["mortal"] = 0
		c["active_fx_effects"] = {})
	gm.session().commit_character(alice, CharacterSnapshot.of_doc(doc))
	gm.refresh()
	await process_frame


# --- Achievement points ----------------------------------------------------

func _test_award_ap() -> void:
	var gm = _gm_screen()
	if not check(gm != null, "the GM screen is showing"):
		return
	var alice := _seat_id(gm, "Alice")

	_answer(null)
	await gm._on_award_pressed(alice)
	check_eq(gm.session().get_seat_ap(alice), 0, "cancelling awards nothing")

	# Zero is a no-op rather than an event; a log full of "awarded 0 AP" is noise.
	_answer({"amount": 0, "reason": Session.AP_REASON_COMPLETION})
	await gm._on_award_pressed(alice)
	check_eq(gm.session().get_seat_ap(alice), 0, "awarding zero changes nothing")
	check_eq(_count_events(gm, Session.EVENT_AP_AWARD), 0, "and logs nothing")

	_answer({"amount": 3, "reason": Session.AP_REASON_HEROISM})
	await gm._on_award_pressed(alice)
	await process_frame

	check_eq(gm.session().get_seat_ap(alice), 3, "the award lands on the seat")
	check_eq(_count_events(gm, Session.EVENT_AP_AWARD), 1, "the award is logged")
	var award := _last_event(gm, Session.EVENT_AP_AWARD)
	check_eq(String(award.get("payload", {}).get("reason", "")), Session.AP_REASON_HEROISM,
		"the reason is recorded, which is what makes the ledger readable later")
	check_eq(AlternityNum.as_int(award.get("payload", {}).get("previous_ap", -1)), 0,
		"the award records what the total was before it")

	# The player's device has to learn about this when it next connects.
	check_eq(gm.session().get_pending_ap_awards(alice).size(), 1, "the award is left pending for the player")

	var stored = _shell.campaigns.load_session(gm.session().campaign_id)
	check_eq(stored.get_seat_ap(alice), 3, "the award is persisted")


func _test_table_award() -> void:
	var gm = _gm_screen()
	var alice := _seat_id(gm, "Alice")
	var bob := _seat_id(gm, "Bob")
	var rodri := _seat_id(gm, "Rodri")

	# Only reasons that mean something collectively are offered here; roleplaying
	# and heroism go to one player.
	_answer({"amount": 2, "reason": Session.AP_REASON_COMPLETION})
	await gm._on_table_award_pressed()
	await process_frame

	check_eq(gm.session().get_seat_ap(alice), 5, "the table award adds to Alice's existing total")
	check_eq(gm.session().get_seat_ap(bob), 2, "and reaches a seat with nothing yet")
	# The GM is at the table but is not a player; awarding themselves AP is not
	# what "award the table" means.
	check_eq(gm.session().get_seat_ap(rodri), 0, "the GM's own seat is skipped")


func _test_set_ap() -> void:
	var gm = _gm_screen()
	var bob := _seat_id(gm, "Bob")

	_answer(null)
	await gm._on_set_ap_pressed(bob)
	check_eq(gm.session().get_seat_ap(bob), 2, "cancelling a correction changes nothing")

	_answer({"amount": 7, "reason": "GM Adjustment", "mode": "set"})
	await gm._on_set_ap_pressed(bob)
	await process_frame
	check_eq(gm.session().get_seat_ap(bob), 7, "setting replaces the total rather than adding to it")
	var event := _last_event(gm, Session.EVENT_AP_SET)
	check_eq(AlternityNum.as_int(event.get("payload", {}).get("previous_ap", -1)), 2,
		"the correction records what it replaced")

	# Zero has to be reachable: a correction back to nothing is legitimate.
	_answer({"amount": 0, "reason": "GM Adjustment", "mode": "set"})
	await gm._on_set_ap_pressed(bob)
	check_eq(gm.session().get_seat_ap(bob), 0, "a seat can be corrected back to zero")


func _test_grant_perk_and_flaw() -> void:
	var gm = _gm_screen()
	if not check(gm != null, "the GM screen is showing"):
		return
	var alice := _seat_id(gm, "Alice")

	# Cancelling the catalog grants nothing.
	_answer(null)
	await gm._on_grant_perk_flaw_pressed(alice, "perk")
	check_eq(_count_events(gm, Session.EVENT_PERK_FLAW_GRANT), 0, "cancelling Give Perk logs nothing")

	# Granting a perk through the real catalog route records the event and persists it.
	_answer(["reflexes|4"])
	await gm._on_grant_perk_flaw_pressed(alice, "perk")
	await process_frame
	check_eq(_count_events(gm, Session.EVENT_PERK_FLAW_GRANT), 1, "Give Perk logs a perk_flaw_grant event")
	var perk_evt := _last_event(gm, Session.EVENT_PERK_FLAW_GRANT)
	check_eq(String(perk_evt.get("player_id", "")), alice, "addressed to Alice's seat")
	check_eq(String(perk_evt.get("payload", {}).get("kind", "")), "perk", "recorded as a perk")
	check_eq(String(perk_evt.get("payload", {}).get("option_id", "")), "reflexes", "with the perk id")
	check_eq(AlternityNum.as_int(perk_evt.get("payload", {}).get("value", 0)), 4, "and its tier value")

	# Granting a graded flaw deduplicates multiple tiers of the same flaw (last wins).
	_answer(["powerful_enemy|2", "powerful_enemy|6"])
	await gm._on_grant_perk_flaw_pressed(alice, "flaw")
	await process_frame
	check_eq(_count_events(gm, Session.EVENT_PERK_FLAW_GRANT), 2, "duplicate tiers of one flaw collapse into one grant")
	var flaw_evt := _last_event(gm, Session.EVENT_PERK_FLAW_GRANT)
	check_eq(String(flaw_evt.get("payload", {}).get("kind", "")), "flaw", "recorded as a flaw")
	check_eq(String(flaw_evt.get("payload", {}).get("option_id", "")), "powerful_enemy", "with the flaw id")
	check_eq(AlternityNum.as_int(flaw_evt.get("payload", {}).get("value", 0)), 6, "keeping the final selected severity")
	check_true(String(flaw_evt.get("payload", {}).get("option_name", "")).contains("Severe"), "carrying the severity label")

	# Verify setting gating (Dark*Matter traits are excluded unless Dark*Matter is enabled).
	var dm_entries: Array = []
	var inspect_catalog := func() -> void:
		await process_frame
		var route = _shell.router._host.top_route()
		if route != null:
			dm_entries = route._entries.duplicate(true)
			route.close(null)
	inspect_catalog.call_deferred()
	await gm._on_grant_perk_flaw_pressed(alice, "flaw")
	var has_criminal_record := false
	for e in dm_entries:
		if String(e.get("id", "")).begins_with("criminal_record|"):
			has_criminal_record = true
	check_false(has_criminal_record, "Dark*Matter flaws are gated off when Dark*Matter is not active")

	# Persisted on disk.
	var stored = _shell.campaigns.load_session(gm.session().campaign_id)
	var stored_grants := 0
	for ev in stored.events:
		if String(ev.get("kind", "")) == Session.EVENT_PERK_FLAW_GRANT:
			stored_grants += 1
	check_eq(stored_grants, 2, "GM perk/flaw grants are persisted in the campaign log")


func _count_events(gm, kind: String) -> int:
	var count := 0
	for event in gm.session().events:
		if String(event.get("kind", "")) == kind:
			count += 1
	return count


func _last_event(gm, kind: String) -> Dictionary:
	var found: Dictionary = {}
	for event in gm.session().events:
		if String(event.get("kind", "")) == kind:
			found = event
	return found


# --- The feed --------------------------------------------------------------

func _test_feed() -> void:
	var gm = _gm_screen()
	var alice := _seat_id(gm, "Alice")

	gm.session().append_chat(alice, "table-wide hello")
	gm.session().append_chat(alice, "psst", _seat_id(gm, "Rodri"))
	gm.session().append_roll(alice, {"notation": "d20", "total": 17, "label": "Action check"})
	gm.refresh()
	await process_frame

	var lines: Array = []
	for child in gm._feed_list.get_children():
		if child is Label:
			lines.append(child.text)
		elif child.get_child_count() > 0 and child.get_child(0) is Label:
			lines.append((child.get_child(0) as Label).text)
	check_true(lines.size() > 0, "the feed renders the log")

	# Newest first: mid-session the GM wants the last thing that happened.
	check_true(lines[0].contains("rolled"), "the newest event is at the top")
	check_true(lines[0].contains("17"), "a roll shows its total")
	check_true(lines[0].contains("Action check"), "a roll shows what it was for")

	var joined := "\n".join(lines)
	check_true(joined.contains("table-wide hello"), "chat appears in the feed")
	# A private line must be visibly marked, or a GM reading the log later would
	# think the table saw it.
	check_true(joined.contains("private to"), "a private line is marked as private")
	check_true(joined.contains("awarded 3 AP"), "AP awards appear in the feed")
	check_true(joined.contains(Session.AP_REASON_HEROISM), "with the reason that was given")
	check_false(joined.contains(alice), "raw player ids are never shown")

	# The feed is capped; the log is not.
	for i in (gm.FEED_LENGTH + 20):
		gm.session().append_chat(alice, "filler %d" % i)
	gm.refresh()
	await process_frame
	check_eq(gm._feed_list.get_child_count(), gm.FEED_LENGTH, "the feed shows at most FEED_LENGTH lines")
	check_true(gm.session().events.size() > gm.FEED_LENGTH, "while the log itself keeps everything")


# --- Attacks ---------------------------------------------------------------

## A GM can apply the final step modifier from a creature stat block directly;
## it is netted with the structured range and condition choices.
func _test_manual_attack_steps() -> void:
	var route = ATTACK_ROUTE.instantiate()
	_shell.add_child(route)
	route.configure({
		"palette": ThemePalette.new(),
		"rules": _shell.rules,
		"target_id": "target",
		"target_name": "Target",
	})
	await process_frame

	check_true(route._manual_stepper != null, "the attack form exposes a manual step input")
	route._manual_stepper.set_value_silent(2)
	route._choose_weapon({
		"name": "Club",
		"combat": {"damage": "d4s/d4+1s/d4+2s", "damage_type": "LI/O", "melee": true},
	})
	check_eq(route.net_steps(), 2, "manual attack steps enter the situation total")

	var closed: Array = []
	route.closed.connect(func(result): closed.append(result))
	route._submit()
	await process_frame
	check_eq(closed.size(), 1, "the attack declaration is submitted")
	if not closed.is_empty():
		var declaration: Dictionary = closed[0]
		check_eq(AlternityNum.as_int(declaration.get("steps", 0)), 2, "the throw receives the GM's manual steps")

	route.queue_free()
	await process_frame

## Who the GM can attack, and where the button to do it is.
##
## An attack is aimed at whoever the attacker chose, not at whoever rolled well,
## so everybody still on their feet carries one -- the acting order is an order
## of play, not a list of targets.
func _test_attack_targets() -> void:
	var gm = _gm_screen()
	if not check(gm != null, "the GM screen is showing"):
		return

	# Bob commits too, so there are two people to shoot at.
	var bob_doc = CharacterDoc.new(_shell.rules)
	bob_doc.set_hero_name("Mira Sostrand")
	var bob := _seat_id(gm, "Bob")
	gm.session().commit_character(bob, CharacterSnapshot.of_doc(bob_doc))
	_shell.campaigns.save(gm.session())

	await _start_selected_combat(gm)
	await process_frame
	check_eq(gm._fight.combatants.size(), 2, "both committed players are in the fight")

	# While the round is waiting on action checks there is nobody to attack yet:
	# the phase board is a list of who has not rolled.
	check_eq(_attack_buttons(gm).size(), 0, "nobody is a target until the round starts")

	var alice := _seat_id(gm, "Alice")
	gm._record_action_check(alice, {"degree": "Amazing", "check_score": 14, "roll": 3})
	gm._record_action_check(bob, {"degree": "Marginal", "check_score": 9, "roll": 17})
	gm._on_start_round_pressed()
	await process_frame

	check_eq(gm._fight.phase(), "amazing", "the round opens at the Amazing phase")
	var targets: Dictionary = _attack_buttons(gm)
	check_eq(targets.size(), 2, "both are targets, whether or not they are acting")
	check_true(targets.has(alice), "the one acting this phase")
	check_true(targets.has(bob), "and the one standing there waiting for theirs")
	check_false(bool(targets[bob].disabled), "who can still be shot at")

	# Every row carries the actions dial, because no model can know everything
	# that costs an action and the GM is the one who does.
	var alice_actions: int = gm._fight.actions_of(alice)
	check_true(alice_actions > 0, "a combatant starts with actions to spend")
	gm._on_actions_pressed(alice, -1)
	await process_frame
	check_eq(gm._fight.actions_of(alice), alice_actions - 1, "the GM can take one away")
	check_true(
		ActionRound.from_dict(_shell.campaigns.load_session(gm.session().campaign_id).current_round())
			.actions_of(alice) == alice_actions - 1,
		"and it is published with the round rather than left on the screen"
	)
	gm._on_actions_pressed(alice, 1)
	await process_frame
	check_eq(gm._fight.actions_of(alice), alice_actions, "and give it back")

	# A dodge a player declared shows on their row, because it is what makes the
	# GM's next attack against them harder.
	gm._on_defence_declared(alice, {"kind": "dodge", "degree": "Good"})
	await process_frame
	check_true(gm._fight.is_dodging(alice), "a declared dodge lands on the round")
	check_true(_combat_lines(gm).contains("dodging"), "and is visible on their row")

	# Somebody out of the fight is not a target. Shooting the unconscious is a
	# thing that happens at tables, and it is not an action round action.
	gm._fight.knock_out(bob, "unconscious")
	gm._fight.advance_phase()
	gm._publish_round()
	await process_frame
	var after: Dictionary = _attack_buttons(gm)
	check_false(after.has(bob), "somebody out of the fight is no longer a target")
	check_true(after.has(alice), "and everybody else still is")

	# The button needs a character to aim at: the armor, the toughness and the
	# resistance all come off the target sheet, and the GM has none for a seat
	# that never committed one.
	var before: String = gm._status.text
	await gm._on_attack_pressed("nobody-at-all")
	check_true(
		gm._status.text.contains("committed"),
		"attacking a seat with no character says why it cannot"
	)
	check_false(gm._status.text == before, "rather than silently doing nothing")

	gm._on_end_combat_pressed()
	gm._router.pop()
	await process_frame


func _test_combat_flow_barriers_and_ledger() -> void:
	var gm = _gm_screen()
	if not check(gm != null, "the GM screen is showing"):
		return

	var alice := _seat_id(gm, "Alice")
	var bob := _seat_id(gm, "Bob")

	# Add an NPC to the campaign
	var npc_doc := CharacterDoc.new(_shell.rules)
	npc_doc.set_hero_name("Cyber Guard")
	var npc_id: String = gm.session().add_npc(npc_doc.to_dict())

	# Start combat with Alice, Bob, and Cyber Guard
	gm._fight = ActionRound.new(1)
	gm._fight.add_combatant(alice, "Alice", 2, ActionRound.KIND_PLAYER)
	gm._fight.add_combatant(bob, "Bob", 2, ActionRound.KIND_PLAYER)
	gm._fight.add_combatant(npc_id, "Cyber Guard", 1, ActionRound.KIND_NPC)

	gm._record_action_check(alice, {"degree": "Amazing", "check_score": 14, "roll": 3})
	gm._record_action_check(bob, {"degree": "Good", "check_score": 12, "roll": 8})
	gm._record_action_check(npc_id, {"degree": "Amazing", "check_score": 15, "roll": 2})
	gm._on_start_round_pressed()
	await process_frame

	check_eq(gm._fight.phase(), "amazing", "starts in Amazing phase")
	var stale_attack := CombatAttack.declare(alice, "Cyber Guard", "Laser", "Good", 2, "w", "hi", "O")
	stale_attack.round_id = "previous-round"
	stale_attack.phase = "amazing"
	stale_attack.details["attacker_id"] = npc_id
	await gm._send_attack(stale_attack)
	check_false(gm.session().pending_attacks.has(stale_attack.attack_id), "late dice result cannot dispatch into another round")
	check_eq(gm._fight.actions_remaining(npc_id), 1, "stale attack does not spend a new round action")

	# R3: NPC attacks once in Amazing -> spends action slot
	var attack1 := CombatAttack.declare(alice, "Cyber Guard", "Laser Rifle", "Amazing", 5, "w", "hi", "O")
	attack1.details["attacker_id"] = npc_id
	attack1.round_id = gm._fight.round_id
	attack1.phase = "amazing"
	await gm._send_attack(attack1)
	await process_frame

	check_eq(gm._fight.status_in_phase(npc_id, "amazing"), ActionRound.STATUS_COMPLETED, "NPC completed action in Amazing")
	check_eq(gm._fight.actions_remaining(npc_id), 0, "NPC has 0 actions remaining")
	check_false(gm._fight.can_act_in(npc_id, "amazing"), "NPC cannot act again in Amazing")

	# Attempt second attack by the same NPC in Amazing phase -> rejected
	var attack2 := CombatAttack.declare(bob, "Cyber Guard", "Laser Rifle", "Amazing", 5, "w", "hi", "O")
	attack2.details["attacker_id"] = npc_id
	attack2.round_id = gm._fight.round_id
	attack2.phase = "amazing"
	await gm._send_attack(attack2)
	await process_frame
	check_true(gm._status.text.contains("Action already spent or unavailable"), "second attack by completed NPC is rejected")

	# Test Undo semantics:
	# Attacker Cyber Guard has action_type "attack" -> Undo is forbidden
	check_eq(String(gm._fight.combatant(npc_id).get("action_type_amazing", "")), "attack", "action type is attack")
	gm._on_undo_pressed(npc_id, gm._fight.round_id, "amazing")
	check_eq(gm._fight.status_in_phase(npc_id, "amazing"), ActionRound.STATUS_COMPLETED, "undo has no effect on rolled attack")

	# Manual Done for Alice -> action_type "manual" -> Undo is allowed
	check_true(gm._fight.can_act_in(alice, "amazing"), "Alice can act in Amazing")
	gm._on_act_pressed(alice, gm._fight.round_id, "amazing")
	check_eq(gm._fight.status_in_phase(alice, "amazing"), ActionRound.STATUS_COMPLETED, "Alice marked completed via Done")
	check_eq(gm._fight.actions_remaining(alice), 1, "Alice spent 1 action")
	gm._on_undo_pressed(alice, gm._fight.round_id, "amazing")
	check_eq(gm._fight.status_in_phase(alice, "amazing"), ActionRound.STATUS_WAITING, "Alice status restored to waiting via Undo")
	check_eq(gm._fight.actions_remaining(alice), 2, "Alice actions remaining restored to 2 via Undo")

	# R4: Scoped postpone & command deduplication
	var cmd_id := "cmd-postpone-1"
	gm._on_postpone_declared(alice, gm._fight.round_id, "amazing", cmd_id)
	check_eq(gm._fight.status_in_phase(alice, "amazing"), ActionRound.STATUS_POSTPONED, "Alice postponed via scoped command")

	# Duplicate message with same command_id is ignored
	check_true(gm._fight.is_command_processed(cmd_id), "command_id recorded in processed commands")

	# Stale postpone from another round is rejected
	gm._on_postpone_declared(bob, "stale-round-id", "amazing", "cmd-postpone-stale")
	check_eq(gm._fight.status_in_phase(bob, "amazing"), "", "stale postpone rejected")

	# R2: Phase barrier with pending unresolved attack
	var pending_atk := CombatAttack.declare(alice, "Cyber Guard", "Laser Rifle", "Amazing", 4, "w", "hi", "O")
	pending_atk.round_id = gm._fight.round_id
	pending_atk.phase = "amazing"
	gm.session().queue_attack(pending_atk.to_dict(), alice)
	gm.refresh()
	await process_frame

	check_false(gm.session().unresolved_attacks_for_phase(gm._fight.round_id, "amazing").is_empty(), "unresolved attack is present")

	# Advancing phase is blocked when unresolved attack is present
	gm._on_advance_phase_pressed()
	check_eq(gm._fight.phase(), "amazing", "phase advance is blocked by unresolved defense")

	# Dismissing the pending attacks unblocks the barrier
	check_true(gm.session().dismiss_pending_attack(attack1.attack_id), "dismissing attack1 succeeds")
	check_true(gm.session().dismiss_pending_attack(pending_atk.attack_id), "dismissing pending_atk succeeds")
	check_true(gm.session().unresolved_attacks_for_phase(gm._fight.round_id, "amazing").is_empty(), "no unresolved attacks remain")
	gm._on_advance_phase_pressed()
	check_eq(gm._fight.phase(), "good", "phase advances to Good after resolving/dismissing attacks")

	# Player knockout propagation
	var ko_char = CharacterDoc.new(_shell.rules)
	ko_char.set_hero_name("Alice")
	ko_char.apply([CharacterDoc.DAMAGE], func(c):
		c["damage"] = {"stun": 0, "wound": 0, "mortal": 20, "fatigue": 0}
	)
	var ko_snapshot := CharacterSnapshot.of_doc(ko_char)
	gm._on_character_received(alice, ko_snapshot)
	check_true(gm._fight.is_falling(alice), "knockout in snapshot marks player falling during active phase")
	gm._on_advance_phase_pressed()
	check_true(gm._fight.is_out(alice), "advancing phase completes knockout, marking player out")

	# In-flight closure guard prevents double-press phase skipping
	gm._closing_in_flight = true
	var cur_phase: String = gm._fight.phase()
	gm._on_advance_phase_pressed()
	check_eq(gm._fight.phase(), cur_phase, "advance phase is ignored while _closing_in_flight is true")
	gm._closing_in_flight = false

	# Host closing state persistence & resumption
	var closing_data: Dictionary = gm.session().begin_phase_closing(gm._fight.round_id, gm._fight.phase())
	check_true(gm.session().is_phase_closing(), "session enters phase closing state")
	var saved_dict: Dictionary = gm.session().to_dict()
	var resumed_sess = Session.from_dict(saved_dict)
	check_true(resumed_sess.is_phase_closing(), "resumed session restores closing state")
	check_eq(resumed_sess.closing_operation_id(), String(closing_data.get("operation_id", "")), "resumed session preserves operation_id")
	gm.session().finish_phase_closing()
	# A failed final save cannot open the next phase or discard retry state.
	var real_campaign_store = gm._store
	var round_before_failure_test: Dictionary = gm._fight.to_dict()
	var fail_script := GDScript.new()
	fail_script.source_code = "extends CampaignStore\nvar calls := 0\nfunc save(_session):\n\tcalls += 1\n\treturn {'ok': calls == 1}\n"
	check_eq(fail_script.reload(), OK, "campaign failure fixture compiles")
	gm._store = fail_script.new("user://__gm_commit_failure__/")
	var phase_before_save_failure: String = gm._fight.phase()
	await gm._on_advance_phase_pressed()
	check_eq(gm._fight.phase(), phase_before_save_failure, "failed final save restores old phase")
	check_true(gm.session().is_phase_closing(), "failed final save preserves closing operation")
	gm._store = real_campaign_store
	await gm._on_advance_phase_pressed()
	check_false(gm.session().is_phase_closing(), "retry after storage recovery completes closure")
	gm._fight = ActionRound.from_dict(round_before_failure_test)
	gm._publish_round()

	# Prepare-vs-dismiss race: resolved hit awaiting damage commit cannot be dismissed
	var race_atk := CombatAttack.declare(alice, "Cyber Guard", "Laser", "Good", 4, "w", "hi", "O")
	race_atk.round_id = gm._fight.round_id
	race_atk.phase = gm._fight.phase()
	gm.session().queue_attack(race_atk.to_dict(), alice)
	gm.session().resolve_attack(race_atk.attack_id, alice, true, {"outcome": {"primary_damage": 4}})
	check_eq(String(gm.session().pending_attacks[race_atk.attack_id].get("status", "")), "prepared", "attack status is prepared")
	check_false(gm.session().dismiss_pending_attack(race_atk.attack_id), "prepared attack cannot be dismissed by host")
	check_eq(gm.session().pending_attacks_for(alice, true).size(), 1, "reconnect retains prepared work for repeatable acknowledgments")
	var before_close_phase: String = gm._fight.phase()
	await gm._on_advance_phase_pressed()
	check_eq(gm._fight.phase(), before_close_phase, "unhosted table cannot skip prepared player commits")
	check_true(gm.session().is_phase_closing(), "unhosted closure stays persisted for retry")
	check_false(gm._closing_in_flight, "retry is available after closure cannot send")
	gm._on_end_combat_pressed()
	check_true(gm._fight != null, "end combat cannot discard pending closure")
	gm.session().commit_attack(race_atk.attack_id, alice)
	await gm._on_advance_phase_pressed()
	check_false(gm.session().is_phase_closing(), "completed closure can resume and finish")

	# Amazing hit endurance-check knockout with non-exhausted damage tracks
	gm._fight.revive(alice)
	check_false(gm._fight.is_out(alice), "Alice revived")
	var amazing_hit := CombatAttack.declare(alice, "Cyber Guard", "Heavy Blaster", "Amazing", 1, "s", "li", "O")
	amazing_hit.round_id = gm._fight.round_id
	amazing_hit.phase = gm._fight.phase()
	amazing_hit.action_id = CampaignSession.new_id()
	gm.session().queue_attack(amazing_hit.to_dict(), alice)
	var resolved_endurance_fail := {
		"attack_id": amazing_hit.attack_id,
		"round_id": amazing_hit.round_id,
		"phase": amazing_hit.phase,
		"result": {
			"knocked_out": true,
			"endurance_failed": true,
			"primary_damage": 1,
			"condition": "unconscious (endurance check failed)"
		}
	}
	gm._on_attack_resolved(alice, resolved_endurance_fail)
	check_true(gm._fight.is_falling(alice), "endurance failure on Amazing hit marks player falling in current phase")

	# Command deduplication across ActionRound serialization and narrative Undo
	var test_cmd_id := "cmd-durable-round-test"
	gm._on_postpone_declared(bob, gm._fight.round_id, gm._fight.phase(), test_cmd_id)
	check_true(gm._fight.is_command_processed(test_cmd_id), "command recorded in fight")
	var fight_dict: Dictionary = gm._fight.to_dict()
	var restored_fight := ActionRound.from_dict(fight_dict)
	check_true(restored_fight.is_command_processed(test_cmd_id), "processed command survived serialization")
	gm._on_undo_pressed(bob, gm._fight.round_id, gm._fight.phase())
	check_false(gm._fight.is_command_processed(test_cmd_id), "narrative Undo clears processed command for player")

	# Clean up combat
	gm._on_end_combat_pressed()
	gm.session().remove_npc(npc_id)
	await process_frame


## Everything the combat section is currently saying, as one string.
func _combat_lines(gm) -> String:
	var lines: Array = []
	_gather_labels(gm._router._host.top_route() if gm._router.is_presenting() else gm._combat_body, lines)
	return "
".join(lines)


func _gather_labels(node: Node, into: Array) -> void:
	for child in node.get_children():
		if child is Label:
			into.append(String((child as Label).text))
		_gather_labels(child, into)


## The Attack buttons on the combat section, keyed by the seat each aims at.
func _attack_buttons(gm) -> Dictionary:
	var out: Dictionary = {}
	_gather_attack_buttons(gm._router._host.top_route() if gm._router.is_presenting() else gm._combat_body, out)
	return out


func _gather_attack_buttons(node: Node, into: Dictionary) -> void:
	for child in node.get_children():
		if child is Button and String((child as Button).text) == "Attack":
			# The seat comes off the callable the button was built with, which is
			# what actually gets used when somebody presses it.
			var connections: Array = (child as Button).pressed.get_connections()
			if not connections.is_empty():
				var bound: Array = (connections[0]["callable"] as Callable).get_bound_arguments()
				if not bound.is_empty():
					into[String(bound[0])] = child
		_gather_attack_buttons(child, into)


# --- Blasts ----------------------------------------------------------------

## An explosion is several attacks at once, and none of them is rolled to hit.
##
## Driven through the route rather than the button, because the button opens a
## dice tray and what is being tested is who the blast reaches and what band they
## end up in.
func _test_a_blast() -> void:
	var gm = _gm_screen()
	if not check(gm != null, "the GM screen is showing"):
		return

	var route = BLAST_ROUTE.instantiate()
	_shell.add_child(route)
	route.configure({
		"palette": ThemePalette.new(),
		"rules": _shell.rules,
		"combatants": [
			{"id": "close", "name": "Close", "dodging": false},
			{"id": "middle", "name": "Middle", "dodging": false},
			{"id": "outer", "name": "Outer", "dodging": false},
			{"id": "flat", "name": "Flat", "dodging": true},
			{"id": "away", "name": "Away", "dodging": false},
		],
	})
	await process_frame

	# Nobody is caught until the GM says where they were. A screen that assumed
	# everybody was standing in the blast would be a screen that kills the party.
	check_eq(route.caught().size(), 0, "nobody is in the blast to begin with")

	var zone_row := HBoxContainer.new()
	route.add_child(zone_row)
	route._on_zone_pressed("close", "amazing", zone_row)
	route._on_zone_pressed("middle", "good", zone_row)
	route._on_zone_pressed("outer", "ordinary", zone_row)

	var bands: Dictionary = {}
	for target in route.caught():
		bands[String(target["player_id"])] = String(target["zone"])
	check_eq(bands.size(), 3, "three people are caught")
	check_eq(String(bands.get("close", "")), "amazing", "the close one takes the Amazing damage")
	check_eq(String(bands.get("middle", "")), "good", "the middle one the Good")
	check_eq(String(bands.get("outer", "")), "ordinary", "and the outer one the Ordinary")
	check_false(bands.has("away"), "somebody clear of it takes nothing")

	# Hitting the deck drops a band, and out of the outer band it drops them out
	# of the blast entirely.
	route._on_zone_pressed("flat", "amazing", zone_row)
	var dropped: Dictionary = {}
	for target in route.caught():
		dropped[String(target["player_id"])] = target
	check_eq(String(dropped["flat"]["zone"]), "good", "a dodger in the close band takes the Good damage")
	check_eq(
		String(dropped["flat"]["declared_zone"]), "amazing",
		"while the band they were actually standing in is still on the record"
	)

	route._on_zone_pressed("flat", "ordinary", zone_row)
	var escaped := true
	for target in route.caught():
		if String(target["player_id"]) == "flat":
			escaped = false
	check_true(escaped, "and a dodger in the outer band is out of it altogether")

	# What it closes with is what the screen needs to build the attacks.
	var closed = []
	route.closed.connect(func(result): closed.append(result))
	route._choose_weapon({
		"name": "Grenade, plasma",
		"combat": {"damage": "d4+2w/d6+2w/d4m", "damage_type": "En/G", "thrown": true},
	})
	route._submit()
	await process_frame
	check_eq(closed.size(), 1, "confirming closes with a blast")
	if closed.is_empty():
		return
	var blast: Dictionary = closed[0]
	check_eq(String(blast.get("weapon_name", "")), "Grenade, plasma", "naming what went off")
	check_eq(String(blast.get("impact_type", "")), "en", "with the impact type its armor is read for")
	check_eq(String(blast.get("firepower", "")), "G", "and the firepower grade")
	check_eq((blast.get("targets", []) as Array).size(), 3, "and everyone it reached")

	# The damage entry each band rolls is the weapon's own, picked by the band.
	check_eq(
		_shell.rules.combat.damage_entry_for(String(blast.get("damage_text", "")), "amazing"), "d4m",
		"the close band rolls the Amazing entry"
	)
	check_eq(
		_shell.rules.combat.damage_entry_for(String(blast.get("damage_text", "")), "ordinary"), "d4+2w",
		"and the outer band the Ordinary one"
	)

	route.queue_free()
	await process_frame


# --- Removal and navigation ------------------------------------------------

## Removing a seat now lives behind the settings route, with the rest of the
## disruptive things. The main screen offers no way to do it by mistake.
func _test_remove_seat() -> void:
	var gm = _gm_screen()
	var bob := _seat_id(gm, "Bob")

	check_false(
		gm.has_method("_on_remove_seat_pressed"),
		"the main screen cannot remove a seat"
	)

	# Cancelling out of settings changes nothing.
	_answer(null)
	await gm._on_settings_pressed()
	check_eq(gm.session().seats.size(), 3, "backing out of settings keeps every seat")

	# What the settings route closes with when the GM confirms a removal. The
	# route asks; the screen acts -- so this is the screen's half.
	_answer({"action": "remove_seat", "player_id": bob})
	await gm._on_settings_pressed()
	await process_frame
	check_eq(gm.session().seats.size(), 2, "confirming in settings removes the seat")
	check_false(gm.session().has_seat(bob), "the seat is gone")

	# Their history stays, and must still render without a seat to name them.
	var line: String = gm._describe_event({"kind": Session.EVENT_CHAT, "player_id": bob, "at": 1, "payload": {"text": "hi"}})
	check_true(line.to_lower().contains("departed"), "events from a removed seat still render readably")
	check_false(line.contains(bob), "and never fall back to showing a raw id")


func _test_back_unwinds() -> void:
	var gm = _gm_screen()
	if not check(gm != null, "the GM screen is showing"):
		return

	# Back from the GM screen goes to the campaign list, not out of the app.
	_shell._handle_back()
	await process_frame
	check_true(_campaign_screen() != null, "back from the GM screen returns to the campaign list")
	check_true(_gm_screen() == null, "and the GM screen is gone")

	# Back again reaches the character list rather than quitting.
	_shell._handle_back()
	await process_frame
	check_true(_find("character_select") != null, "back from the campaign list returns to the character list")


func _test_rename_and_delete() -> void:
	var select = _find("character_select")
	select.campaigns_opened.emit()
	await process_frame
	var screen = _campaign_screen()
	if not check(screen != null, "the campaign list is showing again"):
		return

	var listed: Array = _shell.campaigns.list()
	if not check(listed.size() == 1, "one campaign to work with"):
		return
	var campaign_id := String(listed[0]["campaign_id"])
	var events_before: int = _shell.campaigns.stored_event_count(campaign_id)
	check_true(events_before > 0, "the campaign has a log to protect")

	_answer(null)
	await screen._on_rename_pressed(campaign_id, "The Verge")
	check_eq(String(_shell.campaigns.list()[0]["display_name"]), "The Verge", "cancelling keeps the name")

	_answer("The Verge Reborn")
	await screen._on_rename_pressed(campaign_id, "The Verge")
	await process_frame
	check_eq(String(_shell.campaigns.list()[0]["display_name"]), "The Verge Reborn", "renaming takes effect")
	check_eq(
		_shell.campaigns.stored_event_count(campaign_id), events_before,
		"renaming does not disturb the log"
	)
	# The listing count has to keep describing the whole log, not whatever was
	# last held in memory.
	check_eq(
		AlternityNum.as_int(_shell.campaigns.list()[0]["event_count"]), events_before,
		"the listing still reports the full event count after a rename"
	)


# --- The checkpoint --------------------------------------------------------

## Phase M1's checkpoint: reopen the campaign a week later with the log intact.
##
## Done with a second shell against the same directory, because the claim is
## about what is on disk, not about what happens to still be in memory.
func _test_reopen_a_week_later() -> void:
	var before = _shell.campaigns.load_session(_shell.campaigns.list()[0]["campaign_id"])
	var campaign_id: String = before.campaign_id
	var seat_count: int = before.seats.size()
	var event_count: int = before.events.size()
	var alice_ap: int = before.get_seat_ap(_seat_id_of(before, "Alice"))

	_shell.queue_free()
	await process_frame
	await process_frame

	_shell = _new_shell()
	await process_frame
	await process_frame

	# The new shell reopens the last character in use, which is what launching
	# the app normally does -- there is a saved hero from the binding test. Back
	# out of the sheet the way a person would before going to the campaigns.
	if _find("character_sheet") != null:
		_shell._handle_back()
		await process_frame
	var select = _find("character_select")
	if not check(select != null, "a fresh app run reaches the character list"):
		return
	select.campaigns_opened.emit()
	await process_frame
	var screen = _campaign_screen()
	if not check(screen != null, "the new shell reaches the campaign list"):
		return
	check_eq(_shell.campaigns.list().size(), 1, "the campaign is still there in a fresh app run")

	screen._on_open_pressed(campaign_id)
	await process_frame
	var gm = _gm_screen()
	if not check(gm != null, "opening the campaign reaches the GM screen"):
		return

	check_eq(gm.session().campaign_id, campaign_id, "the same campaign reopens")
	check_eq(gm.session().display_name, "The Verge Reborn", "its name survived")
	check_eq(gm.session().seats.size(), seat_count, "its seats survived")
	check_eq(gm.session().events.size(), event_count, "its whole log survived")
	check_eq(gm.session().get_seat_ap(_seat_id(gm, "Alice")), alice_ap, "the AP ledger survived")
	check_eq(
		String(gm.session().gm_seat().get("player_name", "")), "Rodri",
		"and the GM is still the GM"
	)

	# Play carries on from where it stopped rather than restarting the log.
	var next_seq: int = AlternityNum.as_int(gm.session().append_chat(_seat_id(gm, "Alice"), "we are back").get("seq", 0))
	check_eq(next_seq, event_count + 1, "the next event continues the sequence a week later")

	# Deleting takes the log with it -- the last thing the campaign list can do.
	# Opening the campaign replaced the list screen, so go back to it first.
	_shell._handle_back()
	await process_frame
	var list_screen = _campaign_screen()
	if not check(list_screen != null, "back from the GM screen returns to the campaign list"):
		return
	_answer(true)
	await list_screen._on_delete_pressed(campaign_id, "The Verge Reborn")
	var remaining: int = _shell.campaigns.list().size()
	check_eq(remaining, 0, "deleting the campaign removes it")
	check_false(
		FileAccess.file_exists(TEST_CAMPAIGN_DIR + campaign_id + ".events.jsonl"),
		"and takes its event log with it"
	)


func _seat_id_of(session, player_name: String) -> String:
	for seat in session.seats:
		if String(seat.get("player_name", "")) == player_name:
			return String(seat.get("player_id", ""))
	return ""


func _start_selected_combat(gm) -> void:
	gm._on_start_combat_pressed()
	await process_frame
	var picker = gm._router._host.top_route()
	if picker != null and picker.get("_confirm") != null:
		picker._confirm.pressed.emit()
	await process_frame
	await process_frame
