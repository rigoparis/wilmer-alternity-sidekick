extends "res://tools/test_harness.gd"
##
## Regression suite for five table/character-sheet fixes:
##   1. Campaigns menu same-network reminder for players.
##   2. FX Mastery (and skill-bonus perks) target picking, sheet display, and checks.
##   3. Player check requests wait patiently for GM ruling (no auto-timeout bypass).
##   4. GM Call for a Check lists FX skills and resolves them on the player device.
##   5. GM can load NPCs from their local character list.
##

const SHELL := preload("res://scenes/ui/app_shell.tscn")
const CAMPAIGN_SELECT := preload("res://scenes/ui/screens/campaign_select.tscn")
const TAB_PERKS_FLAWS := preload("res://scenes/ui/tabs/tab_perks_flaws.tscn")
const TAB_SUMMARY := preload("res://scenes/ui/tabs/tab_summary.tscn")
const TAB_FX := preload("res://scenes/ui/tabs/tab_fx.tscn")
const SKILL_PICK_ROUTE := preload("res://scenes/ui/routes/skill_pick_route.tscn")
const Session := preload("res://scripts/core/session/campaign_session.gd")
const Check := preload("res://scripts/core/session/skill_check.gd")
const Transport := preload("res://scripts/core/session/enet_transport.gd")

const TEST_DIR := "user://__table_perk_fixes__/"
const GM_DIR := "user://__table_perk_fixes_gm__/"
const GM_CAMPAIGNS := "user://__table_perk_fixes_gm_campaigns__/"
const PLAYER_DIR := "user://__table_perk_fixes_player__/"
const PLAYER_CAMPAIGNS := "user://__table_perk_fixes_player_campaigns__/"


func _init() -> void:
	begin_async("table and perk fixes", 30000)
	_run.call_deferred()


func _run() -> void:
	for dir_path in [TEST_DIR, GM_DIR, GM_CAMPAIGNS, PLAYER_DIR, PLAYER_CAMPAIGNS]:
		_wipe(dir_path)

	var rules := AlternityRules.new()
	rules.load_core_data()

	await _test_campaigns_network_notice(rules)
	await _test_fx_mastery_and_skill_perks(rules)
	await _test_gm_call_check_fx_and_no_timeout_and_load_npcs()

	for dir_path in [TEST_DIR, GM_DIR, GM_CAMPAIGNS, PLAYER_DIR, PLAYER_CAMPAIGNS]:
		_wipe(dir_path)
	finish()


func _wipe(dir_path: String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	for file_name in dir.get_files():
		DirAccess.remove_absolute(dir_path + file_name)


func _collect_texts(node: Node, out: Array = []) -> Array:
	if node is Label:
		out.append((node as Label).text)
	elif node is Button:
		out.append((node as Button).text)
	for child in node.get_children():
		_collect_texts(child, out)
	return out


func _wait_for(condition: Callable, max_frames: int = 900) -> bool:
	for _i in max_frames:
		if condition.call():
			return true
		await process_frame
	return condition.call()


func _screen(shell, fragment: String) -> Node:
	var host: Node = shell.get_node_or_null("Screens")
	if host == null:
		return null
	for child in host.get_children():
		var script = child.get_script()
		if script != null and String(script.resource_path).contains(fragment):
			return child
	return null


func _top(shell):
	return shell.router._host.top_route()


func _await_route(shell, fragment: String, max_frames: int = 900):
	var found = await _wait_for(func():
		var route = _top(shell)
		return route != null and String(route.get_script().resource_path).contains(fragment), max_frames)
	return _top(shell) if found else null


# --- 1. Campaigns network notice -------------------------------------------

func _test_campaigns_network_notice(_rules: AlternityRules) -> void:
	var store := CampaignStore.new(TEST_DIR)
	var host := ModalHost.new()
	root.add_child(host)
	var router := UiRouter.new(host)
	var screen = CAMPAIGN_SELECT.instantiate()
	root.add_child(screen)
	screen.setup(store, router, ThemePalette.new())
	await process_frame

	var notice := screen.find_child("SameNetworkNotice", true, false) as Label
	check_true(notice != null, "CampaignSelectScreen displays SameNetworkNotice label")
	if notice != null:
		var lower := notice.text.to_lower()
		check_true(
			lower.contains("same") and (lower.contains("network") or lower.contains("wi-fi")),
			"CampaignSelectScreen notice reminds player to be on the same network as the GM"
		)

	screen.queue_free()
	host.queue_free()
	await process_frame


# --- 2. FX Mastery & skill-bonus perks -------------------------------------

func _test_fx_mastery_and_skill_perks(rules: AlternityRules) -> void:
	var doc := CharacterDoc.new(rules)
	doc.apply(CharacterDoc.ALL, func(c):
		rules.set_supplement(c, "beyond_science", true)
		rules.fx.set_fx_talent(c, true)
		rules.fx.set_energy_pool(c, 10)
		rules.fx.add_fx_skill(c, "Necromancy")
		rules.fx.add_fx_skill(c, "Fortitude")
		rules.fx.add_fx_skill(c, "Animate dead")
		rules.set_perk_selected(c, "fx_mastery", 4))

	# Without a chosen skill, validation warns and no bonus is applied.
	var warnings_before: Array = rules.validate(doc.raw())
	var warned_mastery := false
	for msg in warnings_before:
		if String(msg).contains("FX Mastery"):
			warned_mastery = true
	check_true(warned_mastery, "validation warns when FX Mastery has no chosen FX specialty")

	var base_score: Dictionary = rules.fx.fx_skill_score(doc.raw(), "Fortitude")
	check_eq(AlternityNum.as_int(base_score.get("step", 0)), 0, "Fortitude starts at step 0 without FX Mastery target")

	# Choosing Fortitude applies -1 step to Fortitude only, not Animate dead.
	doc.apply([CharacterDoc.PERKS_FLAWS, CharacterDoc.FX], func(c):
		rules.set_fx_mastery_target(c, "Fortitude"))
	check_eq(rules.fx_mastery_target(doc.raw()), "Fortitude", "fx_mastery_target stores canonical FX specialty name")

	var mastered_score: Dictionary = rules.fx.fx_skill_score(doc.raw(), "Fortitude")
	check_eq(AlternityNum.as_int(mastered_score.get("step", 0)), -1, "FX Mastery grants -1 step bonus to chosen FX specialty")
	check_eq(String(mastered_score.get("die", "")), "-d4", "FX Mastery updates die notation to -d4")
	var has_mastery_bd := false
	for item in mastered_score.get("step_breakdown", []):
		if String(item.get("source", "")) == "FX Mastery" and AlternityNum.as_int(item.get("step", 0)) == -1:
			has_mastery_bd = true
	check_true(has_mastery_bd, "FX Mastery appears in FX skill step_breakdown")

	var other_score: Dictionary = rules.fx.fx_skill_score(doc.raw(), "Animate dead")
	check_eq(AlternityNum.as_int(other_score.get("step", 0)), 0, "FX Mastery does not affect unchosen FX specialties")

	# Check object picks up the -1 step bonus automatically.
	var fort_skill: Dictionary = rules.fx.get_specialty_skill("Fortitude")
	var fort_check := Check.request("p1", fort_skill, rules.skill_score(doc.raw(), fort_skill), rules.skill_label(fort_skill))
	check_eq(fort_check.player_step, -1, "SkillCheck carries FX Mastery -1 step bonus")
	check_eq(fort_check.fx_skill_name, "Fortitude", "SkillCheck preserves fx_skill_name")

	# Sheet tabs reflect the chosen FX Mastery target and -d4 die.
	var host := ModalHost.new()
	root.add_child(host)
	var router := UiRouter.new(host)
	var ctx := SheetContext.new(doc, rules, router, ThemePalette.new(), true)

	var perks_tab = TAB_PERKS_FLAWS.instantiate()
	root.add_child(perks_tab)
	perks_tab.bind(ctx)
	await process_frame
	var mastery_lbl := perks_tab.find_child("FxMasteryTargetLabel", true, false) as Label
	var choose_btn := perks_tab.find_child("ChooseFxMasterySkillButton", true, false) as Button
	check_true(mastery_lbl != null and mastery_lbl.text == "Fortitude", "Perks tab displays chosen FX Mastery skill")
	check_true(choose_btn != null, "Perks tab exposes Choose/Change FX Mastery skill button")

	# Switching FX Mastery target via the catalog picker updates the doc.
	var pick_driver := func() -> void:
		var cat = await _wait_for(func(): return router._host.top_route() != null)
		if cat:
			router._host.top_route().close(["Animate dead"])
	pick_driver.call_deferred()
	await perks_tab._choose_fx_mastery_skill()
	await process_frame
	check_eq(rules.fx_mastery_target(doc.raw()), "Animate dead", "Perks tab picker updates FX Mastery target")

	# Summary tab reflects the mastered skill and -d4 die.
	var summary_tab = TAB_SUMMARY.instantiate()
	root.add_child(summary_tab)
	summary_tab.bind(ctx)
	await process_frame
	var sum_texts := _collect_texts(summary_tab)
	var found_mastery_summary := false
	var found_minus_d4 := false
	for t in sum_texts:
		if String(t).contains("FX Mastery (Animate dead"):
			found_mastery_summary = true
		if String(t) == "-d4":
			found_minus_d4 = true
	check_true(found_mastery_summary, "Summary tab displays FX Mastery target skill")
	check_true(found_minus_d4, "Summary tab FX section reflects -d4 from FX Mastery")

	# Core & Dark*Matter skill-bonus perks also reflect in skill_score.
	doc.apply(CharacterDoc.ALL, func(c):
		rules.set_skill_rank(c, 126, 1) # Awareness - Intuition
		rules.set_skill_rank(c, 127, 1) # Awareness - Perception
		rules.set_skill_rank(c, 53, 1)  # Stamina - Endurance
		rules.set_skill_rank(c, 122, 1) # Animal Handling
		rules.set_skill_rank(c, 117, 1) # Technical Science - Repair
		rules.set_perk_selected(c, "danger_sense", 4)
		rules.set_perk_selected(c, "observant", 3)
		rules.set_perk_selected(c, "fortitude", 4)
		rules.set_perk_selected(c, "animal_friend", 4)
		c["setting"] = "Dark Matter"
		rules.set_perk_selected(c, "gearhead", 4))

	check_eq(AlternityNum.as_int(rules.skill_score(doc.raw(), rules.get_skill_by_id(126)).get("step", 0)), -2, "Danger Sense grants -2 step to Awareness-intuition")
	check_eq(AlternityNum.as_int(rules.skill_score(doc.raw(), rules.get_skill_by_id(127)).get("step", 0)), -1, "Observant grants -1 step to Awareness-perception")
	check_eq(AlternityNum.as_int(rules.skill_score(doc.raw(), rules.get_skill_by_id(53)).get("step", 0)), -1, "Fortitude perk grants -1 step to Stamina-endurance")
	check_eq(AlternityNum.as_int(rules.skill_score(doc.raw(), rules.get_skill_by_id(122)).get("step", 0)), 0, "Animal Friend offsets +1 broad penalty on Animal Handling to 0")
	check_eq(AlternityNum.as_int(rules.skill_score(doc.raw(), rules.get_skill_by_id(117)).get("step", 0)), -1, "Gearhead grants -1 step to Technical Science-repair")

	summary_tab.queue_free()
	perks_tab.queue_free()
	host.queue_free()
	await process_frame


# --- 3, 4, 5. No timeout, GM Call for FX check, GM Load NPCs ---------------

func _test_gm_call_check_fx_and_no_timeout_and_load_npcs() -> void:
	var gm_shell = SHELL.instantiate()
	gm_shell.store_directory = GM_DIR
	gm_shell.campaign_directory = GM_CAMPAIGNS
	root.add_child(gm_shell)

	var player_shell = SHELL.instantiate()
	player_shell.store_directory = PLAYER_DIR
	player_shell.campaign_directory = PLAYER_CAMPAIGNS
	root.add_child(player_shell)
	await process_frame
	await process_frame

	# Save a local character on the GM's device to test loading it as an NPC.
	var local_npc := CharacterDoc.new(gm_shell.rules)
	local_npc.set_hero_name("Captain Voss")
	local_npc.apply([CharacterDoc.ABILITIES], func(c): c["abilities"]["STR"] = 14)
	var saved_res: Dictionary = gm_shell.store.save(local_npc)
	check_true(bool(saved_res.get("ok", false)), "GM saved a local character for NPC import test")
	var saved_file := String(saved_res.get("file_name", ""))

	# Open GM campaign and host table.
	_screen(gm_shell, "character_select").campaigns_opened.emit()
	await process_frame
	var session := Session.new("FX Test Campaign")
	gm_shell.campaigns.save(session)
	_screen(gm_shell, "campaign_select")._on_open_pressed(session.campaign_id)
	await process_frame
	var gm = _screen(gm_shell, "gm_screen")
	if not check_true(gm != null, "GM opened campaign screen"):
		gm_shell.queue_free()
		player_shell.queue_free()
		return
	gm._toggle_hosting()
	await process_frame

	# 5. GM loads Captain Voss from local characters into campaign NPCs.
	var load_btn := gm.find_child("LoadNpcFromCharactersButton", true, false) as Button
	check_true(load_btn != null, "GM screen has Load from characters NPC button")
	var load_driver := func() -> void:
		var cat = await _await_route(gm_shell, "catalog_route")
		if cat != null:
			var cat_texts := _collect_texts(cat)
			check_true(cat_texts.has("Captain Voss"), "NPC import catalog lists local character Captain Voss")
			cat.close([saved_file])
	load_driver.call_deferred()
	await gm._load_npc_from_characters()
	await process_frame

	check_eq(gm.session().npcs.size(), 1, "campaign now holds 1 loaded NPC")
	var loaded_npc_id := String(gm.session().npcs.keys()[0]) if not gm.session().npcs.is_empty() else ""
	var loaded_npc_data: Dictionary = gm.session().npcs.get(loaded_npc_id, {})
	check_eq(String(loaded_npc_data.get("hero_name", "")), "Captain Voss", "loaded NPC preserves hero name")
	check_eq(AlternityNum.as_int(loaded_npc_data.get("abilities", {}).get("STR", 0)), 14, "loaded NPC preserves stats")
	# Mutating the campaign NPC does not overwrite the local character file on disk.
	loaded_npc_data["hero_name"] = "Captain Voss (Wounded)"
	var reloaded_local: CharacterDoc = gm_shell.store.load_doc(saved_file)
	check_eq(reloaded_local.get_hero_name(), "Captain Voss", "local character file remains untouched after NPC copy")

	# Player joins with an FX-capable hero.
	var hero := CharacterDoc.new(player_shell.rules)
	hero.set_hero_name("Lyra")
	hero.apply(CharacterDoc.ALL, func(c):
		player_shell.rules.set_supplement(c, "beyond_science", true)
		player_shell.rules.fx.set_fx_talent(c, true)
		player_shell.rules.fx.set_energy_pool(c, 10)
		player_shell.rules.fx.add_fx_skill(c, "Necromancy")
		player_shell.rules.fx.add_fx_skill(c, "Fortitude")
		player_shell.rules.set_perk_selected(c, "fx_mastery", 4)
		player_shell.rules.set_fx_mastery_target(c, "Fortitude"))
	var hero_save: Dictionary = player_shell.store.save(hero)
	var hero_file := String(hero_save.get("file_name", ""))

	_screen(player_shell, "character_select").campaigns_opened.emit()
	await process_frame
	_screen(player_shell, "campaign_select").join_requested.emit()
	await process_frame
	var join = _screen(player_shell, "table_join")
	join._name_field.text = "Bob"
	var commit_driver := func() -> void:
		var route = await _await_route(player_shell, "commit_character_route")
		if route != null:
			route.close({"file_name": hero_file})
	commit_driver.call_deferred()
	join._join("127.0.0.1", Transport.DEFAULT_PORT, "", "")
	var joined := await _wait_for(func(): return _screen(player_shell, "character_sheet") != null)
	check_true(joined, "player joined table with FX hero")

	# 4. GM calls for an FX check; SkillPickRoute shows FX filter and FX skills,
	#    and the player device resolves the called FX skill by name.
	var called: Array = []
	player_shell.checks.check_arrived.connect(func(c: SkillCheck): called.append(c))

	var fx_call_driver := func() -> void:
		var picker = await _await_route(gm_shell, "skill_pick_route")
		if picker == null:
			return
		var fx_filter_btn := picker.find_child("FilterButton_FX", true, false) as Button
		check_true(fx_filter_btn != null, "GM Call for a Check picker offers FX filter button")
		picker._ability = picker.FX_FILTER
		picker._query = "fortitude"
		picker._refresh()
		await process_frame
		var texts := _collect_texts(picker)
		var saw_fortitude := false
		for t in texts:
			if String(t).contains("Fortitude"):
				saw_fortitude = true
		check_true(saw_fortitude, "GM Call for a Check lists FX specialty Fortitude")
		var fort_fx: Dictionary = gm_shell.rules.fx.get_specialty_skill("Fortitude")
		fort_fx["type"] = "specialty"
		picker.close(fort_fx)

		var dial = await _await_route(gm_shell, "check_step_route")
		if dial != null:
			dial.close({"step": 1, "reason": "under fire"})
	fx_call_driver.call_deferred()

	await gm._on_call_check_pressed()
	var fx_arrived := await _wait_for(func(): return not called.is_empty())
	check_true(fx_arrived, "GM-called FX check reaches player device")
	if fx_arrived:
		var incoming: SkillCheck = called[0]
		check_eq(incoming.fx_skill_name, "Fortitude", "GM-called FX check carries fx_skill_name")
		var resolved_skill: Dictionary = player_shell.rules.resolve_check_skill(
			incoming.skill_id, incoming.fx_skill_name, incoming.skill_label, hero.raw()
		)
		check_true(player_shell.rules.is_fx_skill(resolved_skill), "player resolves called FX skill from check payload")
		var score: Dictionary = player_shell.rules.skill_score(hero.raw(), resolved_skill)
		check_true(bool(score.get("usable", false)), "called FX skill is usable on player hero")
		check_eq(AlternityNum.as_int(score.get("step", 0)), -1, "called FX skill includes hero's FX Mastery -1 step")

	# 3. CheckRunner waits for GM without auto-timeout, and closing the waiting
	#    dialog cancels cleanly instead of opening CheckStepRoute.
	var skill: Dictionary = player_shell.rules.get_skill_by_id(1)
	var cancel_driver := func() -> void:
		var waiting = await _await_route(player_shell, "check_waiting_route")
		if not check_true(waiting != null, "player sees CheckWaitingRoute while waiting for GM"):
			return
		# Let several frames pass without GM answering -- must still be waiting, never CheckStepRoute.
		for _i in range(15):
			await process_frame
		var still_waiting = _top(player_shell)
		check_true(
			still_waiting != null and String(still_waiting.get_script().resource_path).contains("check_waiting_route"),
			"CheckRunner keeps waiting on GM instead of switching to self-set steps"
		)
		waiting.close(null)
	cancel_driver.call_deferred()

	var cancelled_res = await player_shell.checks.run(hero, skill)
	check_true(cancelled_res == null, "cancelling CheckWaitingRoute returns null without rolling")
	check_eq(player_shell.router.depth(), 0, "cancelling CheckWaitingRoute leaves no modal behind")

	player_shell.queue_free()
	gm_shell.queue_free()
	await process_frame
