extends "res://tools/test_harness.gd"
##
## Regression checks for Round 2 playtest fixes:
##   1. Players have no Open Encounter button and never see initiative order or NPCs.
##   2. Expanded portrait image formats + magic-byte fallback (BMP, WebP, SVG, misnamed files).
##   3. GM active-NPC combat controls (Current Turn banner, Attack with NPC, Open sheet).
##   4. Universal tabbed target picker (Players | NPCs) for GM & Player/NPC weapon attacks.
##   5. Strict NPC privacy (no NPC checks, names, or roster leaks even in combat).
##   6. "Known to players" NPCs with editable GM notes + player Known NPCs log & viewer.
##   7. Mobile auto-reconnect: stalled connect/handshake timeout, app resume recovery, LAN rediscovery.
##   8. Immediate dice commit on settle (broadcast before Done button is pressed, never duplicated).
##

const DIR := "user://__round2_fixes_test__/"
const PORT := 47919
const TAB_TABLE_SCRIPT := preload("res://scripts/ui/tabs/tab_table.gd")

class RecordingRouter extends UiRouter:
	var answers: Array = []
	var pushed: Array = []

	func push(scene: PackedScene, props: Dictionary = {}, _presentation: int = Presentation.AUTO) -> Variant:
		pushed.append({"scene": scene, "props": props})
		return answers.pop_front() if not answers.is_empty() else null


func _init() -> void:
	begin_async("round 2 playtest fixes", 2500)
	_run.call_deferred()


func _run() -> void:
	var rules := AlternityRules.new()
	rules.load_core_data()

	_test_portrait_formats()
	await _test_player_hides_encounter_and_initiative(rules)
	await _test_npc_privacy_and_known_npcs(rules)
	await _test_gm_active_npc_and_tabbed_targeting(rules)
	await _test_player_weapon_target_picker(rules)
	await _test_mobile_autoreconnect(rules)
	await _test_dice_commits_immediately_on_settle(rules)

	finish()


func _test_portrait_formats() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)
	var base := Image.create(64, 48, false, Image.FORMAT_RGBA8)
	base.fill(Color(0.2, 0.5, 0.8, 1.0))

	# PNG
	var png_path := DIR + "p.png"
	base.save_png(png_path)
	check_false(CharacterPortrait.import_file(png_path).has("error"), "portrait imports PNG")

	# WebP
	var webp_path := DIR + "p.webp"
	base.save_webp(webp_path)
	check_false(CharacterPortrait.import_file(webp_path).has("error"), "portrait imports WebP")

	# WebP bytes saved with a .jpg extension (common phone download quirk)
	var misnamed_path := DIR + "whatsapp_photo.jpg"
	var f_mis := FileAccess.open(misnamed_path, FileAccess.WRITE)
	f_mis.store_buffer(base.save_webp_to_buffer())
	f_mis.close()
	check_false(CharacterPortrait.import_file(misnamed_path).has("error"), "portrait detects WebP bytes even with .jpg extension")

	# BMP (24-bit uncompressed minimal BMP header + 2x2 pixels)
	var bmp_path := DIR + "tiny.bmp"
	var bmp := PackedByteArray([
		0x42, 0x4D, 0x46, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x36, 0x00, 0x00, 0x00,
		0x28, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x02, 0x00, 0x00, 0x00, 0x01, 0x00,
		0x18, 0x00, 0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x00, 0x00, 0x13, 0x0B, 0x00, 0x00,
		0x13, 0x0B, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00,
		0xFF, 0x00, 0x00, 0x00, 0xFF, 0x00, 0x00, 0x00,
		0x00, 0x00, 0xFF, 0xFF, 0xFF, 0xFF, 0x00, 0x00,
	])
	var f_bmp := FileAccess.open(bmp_path, FileAccess.WRITE)
	f_bmp.store_buffer(bmp)
	f_bmp.close()
	check_false(CharacterPortrait.import_file(bmp_path).has("error"), "portrait imports BMP")

	# SVG
	var svg_path := DIR + "avatar.svg"
	var f_svg := FileAccess.open(svg_path, FileAccess.WRITE)
	f_svg.store_string("<svg xmlns='http://www.w3.org/2000/svg' width='64' height='64'><rect width='64' height='64' fill='#336699'/></svg>")
	f_svg.close()
	check_false(CharacterPortrait.import_file(svg_path).has("error"), "portrait imports SVG")
	check_true(CharacterPortrait.FILE_DIALOG_FILTERS.size() >= 2, "file dialog offers expanded formats plus All files fallback")


func _test_player_hides_encounter_and_initiative(rules: AlternityRules) -> void:
	var doc := CharacterDoc.new(rules)
	doc.set_hero_name("Kira")
	var transport := EnetTransport.new()
	var table := TableSession.new(transport, null, null, rules)
	table.doc = doc
	transport._local_player_id = "p1"

	var full_round := ActionRound.new(1)
	full_round.add_combatant("p1", "Kira", 2, ActionRound.KIND_PLAYER)
	full_round.add_combatant("p2", "Vance", 2, ActionRound.KIND_PLAYER)
	full_round.add_combatant("npc_secret", "Shadow Assassin", 2, ActionRound.KIND_NPC)
	full_round.record_check("p1", "Good", 12, 5)
	full_round.record_check("p2", "Amazing", 15, 2)
	full_round.record_check("npc_secret", "Amazing", 14, 3)
	full_round.start()
	# In Amazing phase, Vance acts first, then Shadow Assassin. Kira is not acting yet.
	var p1_round := ActionRound.from_dict(full_round.to_player_dict("p1"))
	check_eq(p1_round.combatants.size(), 1, "player round contains only own combatant")
	check_true(p1_round.current_actor().is_empty(), "player round does not claim turn while another acts")
	table.active_round = p1_round

	var tab = TAB_TABLE_SCRIPT.new()
	var ctx := SheetContext.new(doc, rules, RecordingRouter.new(), ThemePalette.new())
	ctx.table = table
	root.add_child(tab)
	tab.bind(ctx)
	await process_frame

	var texts := _collect_all_text(tab)
	check_false(texts.contains("Open encounter"), "player Table tab has no Open encounter button")
	check_false(texts.contains("This phase:"), "player Table tab never prints phase initiative order")
	check_false(texts.contains("Shadow Assassin"), "hidden NPC name never appears on player Table tab")
	check_false(texts.contains("Vance"), "other player initiative never appears in combat section")

	tab.unbind()
	tab.queue_free()
	table.leave()
	await process_frame


func _test_npc_privacy_and_known_npcs(rules: AlternityRules) -> void:
	var session := CampaignSession.new("Privacy Test")
	var p1 := session.add_seat("Alice")
	var hero := CharacterDoc.new(rules)
	hero.set_hero_name("Kira")
	session.commit_character(p1, CharacterSnapshot.of_doc(hero))

	var secret_doc := CharacterDoc.new(rules)
	secret_doc.set_hero_name("Secret Mole")
	var secret_id := session.add_npc(secret_doc.to_dict())

	var lawyer_doc := CharacterDoc.new(rules)
	lawyer_doc.set_hero_name("Attorney Vale")
	var lawyer_id := session.add_npc(lawyer_doc.to_dict())

	# Even in active combat, neither NPC appears in public_seats() and NPC rolls are gm_only
	var fight := ActionRound.new(1)
	fight.add_combatant(p1, "Kira", 2)
	fight.add_combatant(secret_id, "Secret Mole", 2, ActionRound.KIND_NPC)
	session.set_round(fight.to_dict())
	var seats := session.public_seats()
	check_eq(seats.size(), 1, "active combat NPCs never leak into public_seats()")

	var npc_roll := session.append_roll(secret_id, {"check": {"ordinary": 15, "result": {"degree": "Good", "total": 4}}})
	check_true(bool(npc_roll.payload.get("gm_only", false)), "combat NPC roll is strictly gm_only")
	check_eq(session.visible_events_since(p1, 0).size(), 0, "player replay receives zero NPC rolls")

	# Attack from an NPC targeting a player redacts attacker_name & to_hit on player copy
	var raw_attack := CombatAttack.declare(p1, "Secret Mole", "Laser Pistol", "Good", 5, "w", "en", "G").to_dict()
	raw_attack["details"] = {
		"attacker_id": secret_id,
		"attacker_name": "Secret Mole",
		"to_hit": {"check": {"ordinary": 16, "result": {"total": 4}}},
	}
	var safe_attack := session.sanitize_attack_for_player(raw_attack)
	check_eq(String(safe_attack.get("attacker_name", "")), "An attacker", "NPC attacker name is hidden on player attack payload")
	check_false(safe_attack["details"].has("to_hit"), "NPC to-hit check is stripped from player attack payload")
	check_false(safe_attack["details"].has("attacker_id"), "NPC id is stripped from player attack payload")

	# Known to players: mark Attorney Vale known with custom note
	check_true(session.known_npcs_public().is_empty(), "no NPCs are known to players by default")
	session.set_npc_known(lawyer_id, true)
	session.set_npc_public_notes(lawyer_id, "Party's lawyer on Plutarco 7.")
	var known := session.known_npcs_public()
	check_eq(known.size(), 1, "only explicitly marked NPC appears in known_npcs_public()")
	check_eq(String(known[0]["name"]), "Attorney Vale", "known NPC carries name")
	check_eq(String(known[0]["notes"]), "Party's lawyer on Plutarco 7.", "known NPC carries GM's public note")
	check_false(known[0].has("abilities"), "known NPC never exposes sheet stats")

	# Round-trip persistence
	var reloaded := CampaignSession.from_dict(JSON.parse_string(JSON.stringify(session.to_dict())))
	check_true(reloaded.is_npc_known(lawyer_id), "known flag persists across campaign save/load")
	check_eq(reloaded.npc_public_notes(lawyer_id), "Party's lawyer on Plutarco 7.", "public note persists across campaign save/load")

	# Wire sync through MSG_ROSTER + player Table tab Known NPCs UI
	var client := EnetTransport.new()
	client._local_player_id = p1
	client._handle_as_client({
		"kind": EnetTransport.MSG_ROSTER,
		"seats": session.public_seats(),
		"known_npcs": session.known_npcs_public(),
	})
	check_eq(client.known_npcs().size(), 1, "client receives Known NPCs over MSG_ROSTER")

	var table := TableSession.new(client, null, null, rules)
	table.doc = hero
	var router := RecordingRouter.new()
	var tab = TAB_TABLE_SCRIPT.new()
	var ctx := SheetContext.new(hero, rules, router, ThemePalette.new())
	ctx.table = table
	root.add_child(tab)
	tab.bind(ctx)
	await process_frame

	var btn := tab.find_child("KnownNpcButton_" + lawyer_id, true, false) as Button
	check_true(btn != null, "player Table tab renders Known NPC card button")
	if btn != null:
		btn.pressed.emit()
		await process_frame
		check_eq(router.pushed.size(), 1, "clicking Known NPC opens detail modal")
		check_eq(String(router.pushed[0]["props"].get("notes", "")), "Party's lawyer on Plutarco 7.", "detail modal displays GM's shared note")

	# Update GM note and verify live roster update
	session.set_npc_public_notes(lawyer_id, "Party's lawyer. Also knows the harbor master.")
	client._handle_as_client({
		"kind": EnetTransport.MSG_ROSTER,
		"seats": session.public_seats(),
		"known_npcs": session.known_npcs_public(),
	})
	check_eq(String(client.known_npcs()[0]["notes"]), "Party's lawyer. Also knows the harbor master.", "GM note edits propagate live to players")

	tab.unbind()
	tab.queue_free()
	table.leave()
	await process_frame


func _test_gm_active_npc_and_tabbed_targeting(rules: AlternityRules) -> void:
	var campaigns := CampaignStore.new(DIR + "gm_npc/")
	var session := CampaignSession.new("GM Combat UX")
	var p1 := session.add_seat("Alice")
	var hero := CharacterDoc.new(rules)
	hero.set_hero_name("Kira")
	session.commit_character(p1, CharacterSnapshot.of_doc(hero))

	var guard := CharacterDoc.new(rules)
	guard.set_hero_name("Station Guard")
	var guard_id := session.add_npc(guard.to_dict())
	var drone := CharacterDoc.new(rules)
	drone.set_hero_name("Security Drone")
	var drone_id := session.add_npc(drone.to_dict())

	var fight := ActionRound.new(1)
	fight.add_combatant(p1, "Kira", 2)
	fight.add_combatant(guard_id, "Station Guard", 2, ActionRound.KIND_NPC)
	fight.add_combatant(drone_id, "Security Drone", 2, ActionRound.KIND_NPC)
	fight.record_check(p1, "Good", 11, 6)
	fight.record_check(guard_id, "Amazing", 14, 3)
	fight.record_check(drone_id, "Ordinary", 10, 8)
	fight.start()
	session.set_round(fight.to_dict())

	var router := RecordingRouter.new()
	var gm := GmScreen.new()
	root.add_child(gm)
	gm.setup(session, campaigns, CharacterStore.new(rules, DIR + "heroes/"), rules, router, ThemePalette.new())
	await process_frame

	# Current Turn spotlight card shows acting NPC with one-tap Attack with + Open sheet
	var turn_card := gm.find_child("CurrentTurnCard", true, false)
	check_true(turn_card != null, "GM screen renders Current Turn card for active NPC")
	var turn_attack := gm.find_child("CurrentTurnAttackWithButton", true, false) as Button
	check_true(turn_attack != null and turn_attack.text == "Attack with NPC", "Current Turn card has Attack with NPC button")
	var turn_sheet := gm.find_child("CurrentTurnNpcSheetButton", true, false) as Button
	check_true(turn_sheet != null, "Current Turn card has Open sheet / checks button for active NPC")

	# CombatAttackRoute has Players & NPCs target tabs and preselects active NPC attacker
	var attack_route = preload("res://scenes/ui/routes/combat_attack_route.tscn").instantiate()
	var lists := gm._build_attack_target_lists()
	attack_route.configure({
		"palette": ThemePalette.new(),
		"rules": rules,
		"npcs": session.npcs,
		"players": lists["players"],
		"player_targets": lists["player_targets"],
		"npc_targets": lists["npc_targets"],
		"default_attacker_id": guard_id,
		"active_actor_id": guard_id,
	})
	root.add_child(attack_route)
	await process_frame

	check_eq(attack_route._attacker_id, guard_id, "Attack with NPC preselects the NPC as attacker")
	check_true(attack_route._confirm.disabled, "cannot submit attack until target and weapon are chosen")
	var npcs_tab := attack_route.find_child("TargetNpcsTabButton", true, false) as Button
	var players_tab := attack_route.find_child("TargetPlayersTabButton", true, false) as Button
	check_true(players_tab != null and npcs_tab != null, "CombatAttackRoute provides Players and NPCs target tabs")

	# NPC can target another NPC via the NPCs tab
	npcs_tab.pressed.emit()
	await process_frame
	var drone_btn := attack_route.find_child("TargetChoice_" + drone_id, true, false) as Button
	check_true(drone_btn != null, "NPCs tab lists campaign NPCs as targets")
	drone_btn.pressed.emit()
	check_eq(attack_route._target_id, drone_id, "NPC attacker can select another NPC as target")

	# Or switch to Players tab and select a player
	players_tab.pressed.emit()
	await process_frame
	var player_btn := attack_route.find_child("TargetChoice_" + p1, true, false) as Button
	check_true(player_btn != null, "Players tab lists seated players as targets")
	player_btn.pressed.emit()
	check_eq(attack_route._target_id, p1, "NPC attacker can select a Player as target")

	attack_route.queue_free()
	gm.queue_free()
	campaigns.delete(session.campaign_id)
	await process_frame


func _test_player_weapon_target_picker(rules: AlternityRules) -> void:
	# TargetPickRoute shows Players tab and NPCs tab (with Known NPCs + Unnamed enemy for players)
	var picker = preload("res://scenes/ui/routes/target_pick_route.tscn").instantiate()
	var results: Array = []
	picker.closed.connect(func(res): results.append(res))
	picker.configure({
		"palette": ThemePalette.new(),
		"title": "Attack with 9mm Pistol",
		"player_targets": [{"id": "p1", "name": "Kira"}, {"id": "p2", "name": "Vance"}],
		"npc_targets": [{"id": "npc_1", "name": "Attorney Vale", "subtitle": "Known NPC"}],
		"allow_unnamed_npc": true,
	})
	root.add_child(picker)
	await process_frame

	var players_tab := picker.find_child("PlayersTabButton", true, false) as Button
	var npcs_tab := picker.find_child("NpcsTabButton", true, false) as Button
	check_true(players_tab != null and npcs_tab != null, "TargetPickRoute has Players and NPCs tabs")
	check_true(picker.find_child("TargetOption_npc_1", true, false) != null, "NPCs tab lists Known NPCs")
	check_true(picker.find_child("TargetOption_unnamed_npc", true, false) != null, "NPCs tab lets player target an unnamed enemy without leaking hidden NPCs")

	# Switch to Players tab and pick a fellow player (everyone can attack everyone)
	players_tab.pressed.emit()
	await process_frame
	var vance_btn := picker.find_child("TargetOption_p2", true, false) as Button
	check_true(vance_btn != null, "Players tab lists other players")
	vance_btn.pressed.emit()
	check_eq(results.size(), 1, "picking target closes route with selection")
	check_eq(String(results[0]["id"]), "p2", "target selection returns chosen player id")
	picker.queue_free()
	await process_frame


func _test_mobile_autoreconnect(rules: AlternityRules) -> void:
	# 1. Stalled CONNECTION_CONNECTING / un-handshaken socket expires after CONNECT_TIMEOUT_MS
	var client := EnetTransport.new()
	client._role = EnetTransport.Role.PLAYER
	client._remote_address = "127.0.0.1"
	client._remote_port = PORT
	var fake_peer := ENetMultiplayerPeer.new()
	fake_peer.create_client("127.0.0.1", PORT)
	client._peer = fake_peer
	client._handshaken = false
	client._socket_lost = false
	client.connect_timeout_ms = 50
	client._connect_started_msec = maxi(0, Time.get_ticks_msec() - 100)
	client.poll()
	check_true(client.needs_reconnect(), "stalled un-handshaken mobile socket expires and enters reconnect state")

	# 2. Live host/client reconnect after app resume
	var host_session := CampaignSession.new("Mobile Resume")
	var host := EnetTransport.new()
	check_eq(host.host(host_session, PORT), OK, "test host starts for reconnect verification")

	var player_id_store := PlayerIdentity.new(DIR + "identity.json")
	var player_net := EnetTransport.new()
	var table := TableSession.new(player_net, player_id_store, null, rules)
	var connected_count := [0]
	player_net.player_connected.connect(func(_pid, _rec): connected_count[0] += 1)
	player_net.join("127.0.0.1", PORT, "", "Phone Player", 0, {}, host_session.campaign_id)

	var deadline := Time.get_ticks_msec() + 3000
	while connected_count[0] == 0 and Time.get_ticks_msec() < deadline:
		host.poll()
		table.poll()
		await process_frame
	check_true(table.is_connected_to_table(), "phone client connects initially")

	# Simulate Android killing the socket while app was backgrounded, then resuming
	player_net._close_peer()
	player_net._socket_lost = true
	check_false(table.is_connected_to_table(), "client is disconnected after background socket kill")
	table.on_app_resumed()

	deadline = Time.get_ticks_msec() + 3000
	while connected_count[0] < 2 and Time.get_ticks_msec() < deadline:
		host.poll()
		table.poll()
		await process_frame
	check_true(table.is_connected_to_table(), "on_app_resumed() automatically reconnects to the table")

	# 3. update_remote_address updates target cleanly for LAN rediscovery
	player_net.update_remote_address("192.168.1.99", 47811)
	check_eq(player_net.remote_address(), "192.168.1.99", "update_remote_address updates host IP for LAN rediscovery")

	table.leave()
	host.leave()
	await process_frame


func _test_dice_commits_immediately_on_settle(rules: AlternityRules) -> void:
	var doc := CharacterDoc.new(rules)
	doc.set_hero_name("Kira")
	var check := SkillCheck.call_for("Athletics", 0, "Immediate commit test", 5)
	check.ordinary = 12
	check.good = 6
	check.amazing = 3

	var settled_payloads: Array = []
	var closed_payloads: Array = []
	var tray_route = preload("res://scenes/ui/routes/dice_tray_route.tscn").instantiate()
	tray_route.closed.connect(func(res): closed_payloads.append(res))
	tray_route.configure({
		"palette": ThemePalette.new(),
		"rules": rules,
		"check": check.to_dict(),
		"allow_reroll": false,
		"on_settled": func(outcome: Dictionary): settled_payloads.append(outcome),
	})
	root.add_child(tray_route)
	await process_frame

	# Trigger roll and wait for settle WITHOUT pressing Done
	tray_route._on_roll_pressed()
	var deadline := Time.get_ticks_msec() + 6000
	while settled_payloads.is_empty() and Time.get_ticks_msec() < deadline:
		await process_frame

	check_eq(settled_payloads.size(), 1, "on_settled fires immediately when dice finish settling")
	check_true(closed_payloads.is_empty(), "tray stays open for player to read result before pressing Done")
	check_true(settled_payloads[0].has("check"), "settled payload contains resolved check immediately")

	# Pressing Done afterwards closes tray without firing on_settled a second time
	tray_route._done_button.pressed.emit()
	await process_frame
	check_eq(settled_payloads.size(), 1, "pressing Done does not double-commit settled result")
	check_eq(closed_payloads.size(), 1, "pressing Done closes the tray normally")
	tray_route.queue_free()
	await process_frame


func _collect_all_text(node: Node) -> String:
	var parts: Array[String] = []
	if node is Label:
		parts.append((node as Label).text)
	elif node is Button:
		parts.append((node as Button).text)
	for child in node.get_children():
		parts.append(_collect_all_text(child))
	return "\n".join(parts)
