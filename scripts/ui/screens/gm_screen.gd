class_name GmScreen
extends Control
##
## What the GM looks at while running a session.
##
## Four things, in the order a GM needs them mid-session:
##
##   1. Checks -- anyone waiting on a ruling, and the button that calls for one.
##      First because somebody is holding dice until the GM answers.
##   2. The roster -- one row per player: who they are, who they are playing, the
##      numbers a GM asks for out loud, and their achievement points. Tapping a
##      row opens that character's sheet.
##   3. Chat, including private lines to one player.
##   4. The log.
##
## What is deliberately not here is everything about *running the table* as
## opposed to running the game: opening and closing it, removing a seat, leaving
## the campaign. Those live behind TableSettingsRoute, because each is rare,
## disruptive, and was previously one mis-tap from ending a session four people
## were in the middle of.
##
## Three things this screen used to be able to do and no longer can, all for the
## same reason -- the GM runs the game, the players own their characters:
##
##   * choose which hero a player is using. A player commits their own.
##   * add a seat. Joining makes one; there is nothing to add.
##   * hand the GM role to somebody else. There is one GM: the device hosting.
##
## Every number shown about a character is derived from the committed character
## through the rules engine, never recomputed here, so this screen and the sheet
## the player is looking at cannot drift apart.
##

## Leave the campaign and return to the campaign list.
signal closed
signal encounter_changed

## How much of the log the feed shows. The log itself is unbounded; this is not.
const FEED_LENGTH := 60

## How often the connected-player line is redrawn, in seconds. The transport
## answers packets as they arrive; this only paces the presence display.
const PRESENCE_INTERVAL := 1.0

## How many skill shortcuts to offer. Enough to cover what a table actually
## reaches for, short enough to read at a glance.
const SHORTCUT_COUNT := 6

const AP_AWARD_ROUTE := preload("res://scenes/ui/routes/ap_award_route.tscn")
const CATALOG_ROUTE := preload("res://scenes/ui/routes/catalog_route.tscn")
const CHECK_STEP_ROUTE := preload("res://scenes/ui/routes/check_step_route.tscn")
const CHARACTER_VIEW_ROUTE := preload("res://scenes/ui/routes/character_view_route.tscn")
const COMBAT_ATTACK_ROUTE := preload("res://scenes/ui/routes/combat_attack_route.tscn")
const COMBAT_BLAST_ROUTE := preload("res://scenes/ui/routes/combat_blast_route.tscn")
const DICE_TRAY_ROUTE := preload("res://scenes/ui/routes/dice_tray_route.tscn")
const KNOWN_NPC_NOTE_ROUTE := preload("res://scenes/ui/routes/known_npc_note_route.tscn")
const SKILL_PICK_ROUTE := preload("res://scenes/ui/routes/skill_pick_route.tscn")
const TABLE_SETTINGS_ROUTE := preload("res://scenes/ui/routes/table_settings_route.tscn")
const PERKS_FLAWS_TAB_SCRIPT := preload("res://scripts/ui/tabs/tab_perks_flaws.gd")

var _session: CampaignSession
var _store: CampaignStore
var _characters: CharacterStore
var _rules
var _router: UiRouter
var _palette: ThemePalette

## The host session owning ENet transport, LAN advertisement, and incoming host
## event persistence. Created in setup(); stays closed until the GM opens it.
var _host: GmHostSession
var _presence_clock: float = 0.0

## Checks players are waiting on a ruling for, oldest first.
##
## A queue rather than a single pending check: at a table two players ask at
## once, and the second must not silently replace the first.
var _pending_checks: Array = []

## Player manual durability change requests awaiting GM Accept/Reject.
var _pending_durability: Array = []

## The fight in progress, or null. Held here for convenience; the campaign is
## where it actually lives, so a screen rebuild picks it back up.
var _fight: ActionRound
var _closing_in_flight: bool = false
var _advance_error: String = ""

var _combat_body: VBoxContainer

var _title: Label
var _status: Label
var _durability_alerts_section: Control
var _durability_alerts_list: VBoxContainer
var _checks_list: VBoxContainer
var _checks_note: Label
var _shortcut_row: GridContainer
var _npc_list: VBoxContainer
var _last_hit: Dictionary = {}
var _last_blast_roll: Dictionary = {}
var _roster_list: GridContainer
var _roster_note: Label
var _chat_field: LineEdit
var _chat_target: OptionButton
var _feed_list: VBoxContainer
var _feed_empty: Label

## Derived summaries for this render, so six rows do not each re-summarize the
## same character.
var _summary_cache: Dictionary = {}


func setup(
	campaign_session: CampaignSession,
	store: CampaignStore,
	characters: CharacterStore,
	rules,
	router: UiRouter,
	palette: ThemePalette
) -> void:
	_session = campaign_session
	_store = store
	_characters = characters
	_rules = rules
	_router = router
	_palette = palette
	if _host != null:
		_host.dispose()
	_host = GmHostSession.new(_session, _store, _rules)
	_host.player_connected.connect(_on_player_connected)
	_host.player_disconnected.connect(_on_player_disconnected)
	_host.event_processed.connect(_on_host_event_processed)
	_host.character_received.connect(_on_character_received)
	_host.check_requested.connect(_on_check_requested)
	_host.durability_change_requested.connect(_on_durability_change_requested)
	_host.action_check_received.connect(_on_action_check_received)
	_host.attack_resolved.connect(_on_attack_resolved)
	_host.defence_declared.connect(_on_defence_declared)
	_host.postpone_declared.connect(_on_postpone_declared)
	_host.phase_committed_received.connect(_on_phase_committed_received)
	_host.transport_error.connect(_on_transport_error)
	_pending_checks.clear()
	for stored_check in _session.check_requests():
		if typeof(stored_check) == TYPE_DICTIONARY:
			_pending_checks.append(SkillCheck.from_dict(stored_check))
	_pending_durability = _session.durability_requests()
	# The fight lives on the campaign, so a screen rebuilt for a theme change or
	# reopened next week picks it back up rather than losing whose turn it is.
	_adopt_stored_round()
	_build()
	refresh()


func session() -> CampaignSession:
	return _session


func host_session() -> GmHostSession:
	return _host


# --- Building --------------------------------------------------------------

func _build() -> void:
	var root_box := VBoxContainer.new()
	root_box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	root_box.add_theme_constant_override("separation", Widgets.GAP_SECTION)
	add_child(root_box)

	_build_header(root_box)

	var column := Widgets.page_column(root_box, _is_wide())
	column.add_theme_constant_override("separation", 20)

	_build_durability_alerts(column)
	_build_combat(column)
	_build_checks(column)
	_build_roster(column)
	_build_npcs(column)
	_build_chat(column)

	var feed := Widgets.section(column, "Session log", _palette)
	_feed_empty = Widgets.muted_text(feed, "Nothing has happened yet.", _palette)
	_feed_list = VBoxContainer.new()
	_feed_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_feed_list.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	feed.add_child(_feed_list)


## Campaign name, table status, and the way to the settings.
##
## One button, because everything disruptive is behind it. A header full of
## actions is how "Close" ends up next to "Award AP".
func _build_header(parent: Container) -> void:
	var margin := MarginContainer.new()
	for side in ["left", "right", "top"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
	parent.add_child(margin)

	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", Widgets.GAP_SECTION)
	margin.add_child(row)

	var names := VBoxContainer.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.add_theme_constant_override("separation", 0)
	row.add_child(names)

	_title = Label.new()
	_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_title.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_title.custom_minimum_size = Vector2(1, 0)
	_title.add_theme_color_override("font_color", _palette.text)
	_title.add_theme_font_size_override("font_size", 22 if _is_wide() else 18)
	names.add_child(_title)

	_status = Label.new()
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_status.custom_minimum_size = Vector2(1, 0)
	_status.add_theme_color_override("font_color", _palette.muted)
	_status.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	names.add_child(_status)

	var settings := Button.new()
	settings.name = "TableSettingsButton"
	settings.text = "Table"
	settings.custom_minimum_size = Vector2(84, 40)
	settings.tooltip_text = "Open or close the table, manage seats, leave the campaign"
	_allow_narrow(settings)
	settings.pressed.connect(_on_settings_pressed)
	row.add_child(settings)


func _build_durability_alerts(parent: Container) -> void:
	var host := VBoxContainer.new()
	host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host.visible = false
	parent.add_child(host)
	_durability_alerts_section = host
	var section := Widgets.section(host, "Sheet approvals", _palette)
	_durability_alerts_list = VBoxContainer.new()
	_durability_alerts_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_durability_alerts_list.add_theme_constant_override("separation", Widgets.GAP_ROW)
	section.add_child(_durability_alerts_list)


## The fight, when there is one.
##
## Above Checks because during a fight this is the thing with people waiting on
## it -- a player is holding dice until the phase moves.
func _build_combat(parent: Container) -> void:
	var section := Widgets.section(parent, "Combat", _palette)
	_combat_body = VBoxContainer.new()
	_combat_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_combat_body.add_theme_constant_override("separation", Widgets.GAP_ROW)
	section.add_child(_combat_body)


func _render_combat() -> void:
	if _combat_body == null:
		return
	if _fight == null:
		_render_combat_controls()
	else:
		for child in _combat_body.get_children():
			child.hide()
			child.queue_free()
		var heading := Widgets.text(_combat_body, _fight.describe(), _palette)
		heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		heading.custom_minimum_size.x = 1
		_build_current_turn_card(_combat_body)
		_combat_body.add_child(_small_button("Open encounter", _open_encounter))
	encounter_changed.emit()


func _render_combat_controls() -> void:
	if _combat_body == null:
		return
	for child in _combat_body.get_children():
		child.hide()
		child.queue_free()

	if _fight == null:
		var note := Widgets.muted_text(
			_combat_body,
			"Choose participants to start an encounter.",
			_palette,
			Widgets.FONT_CAPTION
		)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size = Vector2(1, 0)
		var start := _small_button("Start combat", _on_start_combat_pressed)
		start.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
		_combat_body.add_child(start)
		_combat_body.add_child(_end_scene_button())
		return

	var heading := Widgets.text(_combat_body, _fight.describe(), _palette, Widgets.FONT_SUBHEADING, _palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	if _fight.state == ActionRound.STATE_ROLLING:
		_render_waiting_for_checks()
	else:
		_render_acting_order()

	var unresolved: Array = []
	var prepared: Array = []
	var has_offline_prepared := false
	if _fight.state == ActionRound.STATE_ACTIVE:
		unresolved = _session.unresolved_attacks_for_phase(_fight.round_id, _fight.phase())
		prepared = _session.prepared_attacks_for_phase(_fight.round_id, _fight.phase())
		if not unresolved.is_empty():
			var warn_box := VBoxContainer.new()
			warn_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			warn_box.add_theme_constant_override("separation", Widgets.GAP_ROW)
			var warn_title := Widgets.text(warn_box, "Phase resolution pending:", _palette, Widgets.FONT_CAPTION, _palette.warning)
			warn_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			warn_title.custom_minimum_size = Vector2(1, 0)
			for entry in unresolved:
				var target_id := String(entry.get("target_player_id", ""))
				var target_name := _player_name(target_id)
				var atk_dict: Dictionary = entry.get("attack", {})
				var aid := String(atk_dict.get("attack_id", ""))
				var is_conn := _host != null and _host.is_player_connected(target_id)
				if is_conn:
					var l := Widgets.muted_text(warn_box, "  * %s -- rolling defense / armor" % target_name, _palette, Widgets.FONT_DETAIL)
					l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					l.custom_minimum_size = Vector2(1, 0)
				else:
					var row := HBoxContainer.new()
					row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					var l := Label.new()
					l.text = "  * %s (offline) -- defense pending" % target_name
					l.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					l.custom_minimum_size = Vector2(1, 0)
					l.add_theme_color_override("font_color", _palette.warning)
					l.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
					row.add_child(l)
					var dismiss_btn := _small_button("Dismiss", _on_dismiss_attack_pressed.bind(aid, target_id))
					dismiss_btn.clip_text = false
					dismiss_btn.custom_minimum_size = Vector2(88, 32)
					dismiss_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
					dismiss_btn.tooltip_text = "Dismiss pending attack"
					row.add_child(dismiss_btn)
					warn_box.add_child(row)
			_combat_body.add_child(warn_box)
		elif not prepared.is_empty():
			for entry in prepared:
				var target_id := String(entry.get("target_player_id", ""))
				if _host != null and _host.transport() != null and not _host.is_player_connected(target_id):
					has_offline_prepared = true
					var l := Widgets.muted_text(
						_combat_body,
						"  * %s (offline) -- damage staged, awaiting reconnect to commit." % _player_name(target_id),
						_palette,
						Widgets.FONT_DETAIL
					)
					l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					l.custom_minimum_size = Vector2(1, 0)

	if _fight.state == ActionRound.STATE_ACTIVE:
		if _closing_in_flight or (_session != null and _session.is_phase_closing()):
			var closing_box := VBoxContainer.new()
			closing_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var closing_label := Widgets.text(closing_box, "Awaiting phase commit acknowledgment from players...", _palette, Widgets.FONT_CAPTION, _palette.warning)
			closing_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			closing_label.custom_minimum_size = Vector2(1, 0)
			_combat_body.add_child(closing_box)

		if not _advance_error.is_empty():
			var err_box := VBoxContainer.new()
			err_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			var err_label := Widgets.text(err_box, _advance_error, _palette, Widgets.FONT_CAPTION, _palette.warning)
			err_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			err_label.custom_minimum_size = Vector2(1, 0)
			_combat_body.add_child(err_box)

	var actions := GridContainer.new()
	actions.columns = 2 if _is_wide() else 1
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("h_separation", 12)
	actions.add_theme_constant_override("v_separation", 12)
	_combat_body.add_child(actions)

	if _fight.state == ActionRound.STATE_ROLLING:
		var begin := _small_button("Start the round", _on_start_round_pressed)
		begin.disabled = not _fight.has_all_checks()
		if not begin.disabled:
			begin.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
		actions.add_child(begin)
	elif _fight.is_finished():
		var again := _small_button("Next round", _on_next_round_pressed)
		again.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
		actions.add_child(again)
	else:
		var advance_btn_text := "End %s phase" % _fight.phase_name()
		if _session != null and _session.is_phase_closing():
			advance_btn_text = "Retry closing phase"
		if _closing_in_flight:
			advance_btn_text = "Closing %s phase..." % _fight.phase_name()
		var advance := _small_button(advance_btn_text, _on_advance_phase_pressed)
		if _closing_in_flight:
			advance.disabled = true
			advance.tooltip_text = "Phase commit is in flight..."
		elif not unresolved.is_empty():
			advance.disabled = true
			advance.tooltip_text = "Cannot advance phase while defenses are pending."
		elif has_offline_prepared:
			advance.disabled = true
			advance.tooltip_text = "Cannot advance phase until offline participants reconnect to commit damage."
		else:
			advance.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
		actions.add_child(advance)

	var blast := _small_button("Something goes off", _on_blast_pressed)
	actions.add_child(blast)

	var stop := _small_button("End combat", _on_end_combat_pressed)
	stop.add_theme_color_override("font_color", _palette.warning)
	actions.add_child(stop)
	for button in actions.get_children():
		button.custom_minimum_size.y = 44

	var end_scene := _end_scene_button()
	end_scene.custom_minimum_size.y = 44
	_combat_body.add_child(end_scene)


func _render_waiting_for_checks() -> void:
	var owed: Array = _fight.awaiting_checks()
	if owed.is_empty():
		Widgets.muted_text(_combat_body, "Everyone has rolled.", _palette, Widgets.FONT_CAPTION)
		return

	for player_id in owed:
		var row := VBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", Widgets.GAP_ROW)
		_combat_body.add_child(row)

		var name_label := Label.new()
		name_label.text = "%s has not rolled" % String(_fight.combatant(String(player_id)).get("name", "Character"))
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_label.custom_minimum_size = Vector2(1, 0)
		name_label.add_theme_color_override("font_color", _palette.muted)
		name_label.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
		row.add_child(name_label)

		# An escape hatch for a player who has gone to make tea, rather than the
		# whole table waiting on one device.
		var roll_for = _small_button("Roll for them", _on_roll_for_pressed.bind(String(player_id)))
		roll_for.custom_minimum_size = Vector2(112, 32)
		roll_for.size_flags_horizontal = Control.SIZE_SHRINK_END
		row.add_child(roll_for)
		if _fight.combatant(String(player_id)).get("kind") == ActionRound.KIND_NPC:
			var placement := OptionButton.new()
			placement.fit_to_longest_item = false
			placement.add_item("Place manually in phase...")
			for phase in ActionRound.PHASES:
				placement.add_item(String(ActionRound.PHASE_NAMES[phase]))
			placement.item_selected.connect(func(index: int):
				if index > 0 and _fight != null:
					var score: Dictionary = _summary_of(_combat_snapshot(String(player_id))).get("action_check", {})
					_fight.place_npc(String(player_id), ActionRound.PHASES[index - 1], AlternityNum.as_int(score.get("ordinary", 0)))
					_publish_round())
			row.add_child(placement)


## Who acts in this phase, in the order they act.
func _render_acting_order() -> void:
	_build_current_turn_card(_combat_body)
	var acting: Array = _fight.acting_now()
	if acting.is_empty():
		Widgets.muted_text(
			_combat_body,
			"Nobody rolled well enough to act in this phase.",
			_palette,
			Widgets.FONT_CAPTION
		)
	var acting_ids: Dictionary = {}
	var order_position := 0
	for entry in acting:
		order_position += 1
		acting_ids[String(entry.get("id", ""))] = true
		var line := "%d. %s   (score %d)" % [
			order_position,
			String(entry.get("name", "Character")),
			AlternityNum.as_int(entry.get("check_score", 0)),
		]
		var entry_id := String(entry.get("id", ""))
		var phase_st := _fight.status_in_phase(entry_id, _fight.phase())
		if _fight.current_actor().get("id", "") == entry_id:
			line += "   [Acting now]"
		elif phase_st == ActionRound.STATUS_WAITING:
			line += "   [Up next]"
		elif phase_st == ActionRound.STATUS_COMPLETED:
			line += "   [Acted]"
		elif phase_st == ActionRound.STATUS_POSTPONED:
			line += "   [Postponed]"

		# Somebody dropped this phase is still finishing what they declared, and
		# saying so is the difference between a bug and the rule.
		if bool(entry.get("pending_out", false)):
			line += "   -- going down"
		if not String(entry.get("dodge", "")).is_empty():
			line += "   dodging (%s)" % String(entry.get("dodge", ""))
		_combat_row(line, String(entry.get("id", "")))
		if order_position > 1:
			var previous: Dictionary = acting[order_position - 2]
			if _fight.tied(entry, previous):
				var resolve := _small_button("Resolve tie: move up", _on_resolve_tie_pressed.bind(
					String(entry["id"]), String(previous["id"]), _fight.round_id, _fight.phase()))
				resolve.custom_minimum_size.y = 44
				_combat_body.add_child(resolve)

	# Everyone else still on their feet. They are not acting this phase, and they
	# are still standing there to be shot at -- an attack is aimed at whoever the
	# attacker chose, not at whoever rolled well.
	var bystanders: Array = []
	for entry in _fight.combatants:
		var player_id := String(entry.get("id", ""))
		if bool(entry.get("out", false)) or acting_ids.has(player_id):
			continue
		bystanders.append(entry)
	if not bystanders.is_empty():
		Widgets.muted_text(_combat_body, "Also on the field", _palette, Widgets.FONT_CAPTION)
		for entry in bystanders:
			var waiting := "   %s" % String(entry.get("name", "Character"))
			if not String(entry.get("dodge", "")).is_empty():
				waiting += "   dodging (%s)" % String(entry.get("dodge", ""))
			_combat_row(waiting, String(entry.get("id", "")))

	var sidelined: Array = []
	for entry in _fight.combatants:
		if bool(entry.get("out", false)):
			sidelined.append("%s (%s)" % [
				String(entry.get("name", "character")),
				String(entry.get("out_reason", "out")),
			])
	if not sidelined.is_empty():
		var note := Widgets.muted_text(
			_combat_body, "Out: " + ", ".join(sidelined), _palette, Widgets.FONT_CAPTION
		)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size = Vector2(1, 0)


## One combatant: what they are doing, how many actions they have left, and the
## button that shoots at them.
##
## Two rows on a phone rather than one. The controls are fixed-width and the name
## is not, so on one line the name is what gets trimmed -- and the name is the
## part a GM is reading.
func _combat_row(line: String, player_id: String) -> void:
	var wide := _is_wide()

	var outer := BoxContainer.new()
	outer.vertical = not wide
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	_combat_body.add_child(outer)

	var label := Label.new()
	label.text = line
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.custom_minimum_size = Vector2(1, 0)
	label.add_theme_color_override("font_color", _palette.text)
	label.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	if wide:
		label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	else:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	outer.add_child(label)

	var controls := HFlowContainer.new()
	controls.size_flags_horizontal = Control.SIZE_EXPAND_FILL if not wide else Control.SIZE_SHRINK_END
	controls.add_theme_constant_override("h_separation", Widgets.GAP_TIGHT)
	controls.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	outer.add_child(controls)

	var stepper := HBoxContainer.new()
	stepper.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	stepper.add_child(_dial_button(preload("res://assets/minus-square.svg"), player_id, -1, _fight.actions_of(player_id) <= 0))

	var count := Label.new()
	count.text = "%d" % _fight.actions_remaining(player_id)
	count.custom_minimum_size = Vector2(24, 0)
	count.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	count.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	count.add_theme_color_override("font_color", _palette.muted)
	count.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	stepper.add_child(count)

	stepper.add_child(_dial_button(preload("res://assets/add-square.svg"), player_id, 1))

	var actions_label := Label.new()
	actions_label.text = "left"
	actions_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	actions_label.add_theme_color_override("font_color", _palette.muted)
	actions_label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	stepper.add_child(actions_label)
	controls.add_child(stepper)


	if _fight != null and _fight.state == ActionRound.STATE_ACTIVE:
		var st := _fight.status_in_phase(player_id, _fight.phase())
		var cur_round_id := _fight.round_id
		var cur_phase := _fight.phase()
		if st == ActionRound.STATUS_WAITING:
			var act_btn := _small_button("Done", _on_act_pressed.bind(player_id, cur_round_id, cur_phase))
			act_btn.clip_text = false
			act_btn.custom_minimum_size = Vector2(72, 32)
			act_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
			controls.add_child(act_btn)

			var post_btn := _small_button("Pass", _on_pass_pressed.bind(player_id, cur_round_id, cur_phase))
			post_btn.clip_text = false
			post_btn.custom_minimum_size = Vector2(72, 32)
			post_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
			controls.add_child(post_btn)
		elif st == ActionRound.STATUS_COMPLETED or st == ActionRound.STATUS_POSTPONED:
			var action_type: String = String(_fight.combatant(player_id).get("action_type_" + cur_phase, ""))
			if action_type != "attack":
				var undo_btn := _small_button("Undo", _on_undo_pressed.bind(player_id, cur_round_id, cur_phase))
				undo_btn.clip_text = false
				undo_btn.custom_minimum_size = Vector2(72, 32)
				undo_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
				undo_btn.tooltip_text = "Undo manual %s" % ("Done" if st == ActionRound.STATUS_COMPLETED else "Pass")
				controls.add_child(undo_btn)

	if _session.npcs.has(player_id):
		var act_as_btn := _small_button("Attack with", _on_attack_with_pressed.bind(player_id))
		act_as_btn.name = "AttackWithNpcButton_" + player_id
		act_as_btn.custom_minimum_size = Vector2(96, 32)
		act_as_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
		act_as_btn.tooltip_text = "Make this NPC attack a player or another NPC"
		act_as_btn.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
		act_as_btn.add_theme_color_override("font_color", _palette.accent)
		controls.add_child(act_as_btn)

		var sheet_btn := _small_button("Sheet", _open_npc.bind(player_id))
		sheet_btn.name = "NpcSheetCombatButton_" + player_id
		sheet_btn.custom_minimum_size = Vector2(68, 32)
		sheet_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
		sheet_btn.tooltip_text = "Open this NPC's sheet, skills, and FX"
		controls.add_child(sheet_btn)

	var attack := _small_button("Attack", _on_attack_pressed.bind(player_id))
	attack.custom_minimum_size = Vector2(80, 32)
	attack.size_flags_horizontal = Control.SIZE_SHRINK_END
	attack.tooltip_text = "Resolve an attack targeting this combatant"
	# Nothing to attack with until the target's device has sent a character: the
	# armor, the toughness and the resistance all come off their sheet.
	attack.disabled = not CharacterSnapshot.is_usable(_combat_snapshot(player_id))
	controls.add_child(attack)


## Prominent spotlight card for whichever combatant is currently up to act,
## giving the GM one-tap access to Attack with NPC, Open sheet, Done, and Pass.
func _build_current_turn_card(parent: Container) -> void:
	if _fight == null or _fight.state != ActionRound.STATE_ACTIVE:
		return
	var current: Dictionary = _fight.current_actor()
	if current.is_empty():
		return
	var cid := String(current.get("id", ""))
	var cname := String(current.get("name", "Character"))
	var is_npc := _session.npcs.has(cid) or String(current.get("kind", "")) == ActionRound.KIND_NPC
	var portrait_b64 := String(current.get("portrait", ""))
	if portrait_b64.is_empty() and _session.npcs.has(cid):
		portrait_b64 = String(_session.npcs[cid].get("portrait", ""))

	var panel := PanelContainer.new()
	panel.name = "CurrentTurnCard"
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface_soft, _palette.accent, 8, true))
	parent.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	panel.add_child(margin)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	margin.add_child(col)

	var top := HBoxContainer.new()
	top.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_theme_constant_override("separation", Widgets.GAP_ROW)
	col.add_child(top)

	PortraitView.add_to(top, portrait_b64, cname, _palette, 48)

	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	info.add_theme_constant_override("separation", 2)
	top.add_child(info)

	var title_lbl := Widgets.text(
		info,
		"Acting now: %s%s" % [cname, " (NPC)" if is_npc else ""],
		_palette,
		Widgets.FONT_SUBHEADING,
		_palette.accent
	)
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_lbl.custom_minimum_size = Vector2(1, 0)

	var rem := _fight.actions_remaining(cid)
	var sub_lbl := Widgets.muted_text(
		info,
		"%s phase · %d action%s remaining" % [_fight.phase_name(), rem, "" if rem == 1 else "s"],
		_palette,
		Widgets.FONT_CAPTION
	)
	sub_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub_lbl.custom_minimum_size = Vector2(1, 0)

	var actions := HFlowContainer.new()
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("h_separation", Widgets.GAP_TIGHT)
	actions.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	col.add_child(actions)

	var attack_label := "Attack with NPC" if is_npc else "Attack as hero"
	var attack_as := _small_button(attack_label, _on_attack_with_pressed.bind(cid))
	attack_as.name = "CurrentTurnAttackWithButton"
	attack_as.clip_text = false
	attack_as.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	attack_as.custom_minimum_size = Vector2(0, 36)
	Widgets.apply_button_style(attack_as, _palette.surface, _palette.accent, 6)
	attack_as.add_theme_color_override("font_color", _palette.accent)
	actions.add_child(attack_as)

	if is_npc and _session.npcs.has(cid):
		var open_sheet := _small_button("Open sheet", _open_npc.bind(cid))
		open_sheet.name = "CurrentTurnNpcSheetButton"
		open_sheet.clip_text = false
		open_sheet.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
		open_sheet.custom_minimum_size = Vector2(0, 36)
		Widgets.apply_button_style(open_sheet, _palette.surface, _palette.border, 6)
		actions.add_child(open_sheet)

	var cur_round_id := _fight.round_id
	var cur_phase := _fight.phase()
	var done_btn := _small_button("Done", _on_act_pressed.bind(cid, cur_round_id, cur_phase))
	done_btn.clip_text = false
	done_btn.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	done_btn.custom_minimum_size = Vector2(72, 36)
	actions.add_child(done_btn)

	var pass_btn := _small_button("Pass", _on_pass_pressed.bind(cid, cur_round_id, cur_phase))
	pass_btn.clip_text = false
	pass_btn.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	pass_btn.custom_minimum_size = Vector2(72, 36)
	actions.add_child(pass_btn)



## One end of the actions dial.
func _dial_button(icon: Texture2D, player_id: String, delta: int, is_disabled: bool = false) -> Button:
	var button := Button.new()
	button.flat = true
	button.icon = icon
	button.expand_icon = true
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	button.custom_minimum_size = Vector2(34, 34)
	button.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	button.disabled = is_disabled
	button.add_theme_color_override("icon_normal_color", _palette.text)
	button.add_theme_color_override("icon_hover_color", _palette.accent)
	button.add_theme_color_override("icon_pressed_color", _palette.accent)
	button.add_theme_color_override("icon_disabled_color", Color(_palette.muted, 0.3))
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		button.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	button.pressed.connect(_on_actions_pressed.bind(player_id, delta))
	return button


## The GM giving somebody an action or taking one away.
func _on_actions_pressed(player_id: String, delta: int) -> void:
	if _fight == null:
		return
	_fight.adjust_actions(player_id, delta)
	_publish_round()


# --- Running the fight -----------------------------------------------------

## Everyone at the table who is playing a character, as combatants.
##
## The GM's own seat is not in it, and neither is anyone who has not committed a
## character -- there is nothing to roll an action check with.
func _on_start_combat_pressed() -> void:
	if _router == null:
		return
	var candidates: Array = []
	for seat in _session.seats:
		if bool(seat.get("is_gm", false)):
			continue
		var id := String(seat.get("player_id", ""))
		var snapshot := _combat_snapshot(id)
		if CharacterSnapshot.is_usable(snapshot):
			var summary := _summary_of(snapshot)
			var hero_char: Dictionary = CharacterSnapshot.character_of(snapshot)
			var hero_label := _session.character_name_for(id)
			candidates.append({"id": id, "name": hero_label,
				"kind": ActionRound.KIND_PLAYER,
				"actions": AlternityNum.as_int(summary.get("action_check", {}).get("actions", 1), 1),
				"portrait": String(hero_char.get("portrait", ""))})
			for comp in _rules.companions.companions_for(hero_char, true):
				if _rules.companions.companion_is_down(comp):
					continue
				var cid := String(comp.get("id", ""))
				if cid.is_empty():
					continue
				var comp_name := String(comp.get("name", "Companion"))
				var comp_actions := maxi(1, AlternityNum.as_int(comp.get("actions", 1), 1))
				candidates.append({
					"id": "%s::%s" % [id, cid],
					"name": "%s (%s)" % [comp_name, hero_label],
					"kind": ActionRound.KIND_COMPANION,
					"owner_player_id": id,
					"companion_id": cid,
					"actions": comp_actions,
					"portrait": "",
				})
	for id in _session.npcs:
		var doc := CharacterDoc.from_dict(_rules, _session.npcs[id])
		var score: Dictionary = _rules.action_check(doc.raw())
		candidates.append({"id": id, "name": doc.get_hero_name(), "kind": ActionRound.KIND_NPC,
			"actions": AlternityNum.as_int(score.get("actions", 1), 1),
			"portrait": String(doc.raw().get("portrait", ""))})
	if candidates.is_empty():
		_status.text = "Add an NPC or have a player commit a character first."
		return
	var selected = await _router.push(preload("res://scenes/ui/routes/encounter_participants_route.tscn"), {
		"palette": _palette, "participants": candidates})
	if not is_instance_valid(self) or typeof(selected) != TYPE_ARRAY or selected.is_empty():
		return
	var fight := ActionRound.new(1)
	for entry in selected:
		fight.add_combatant(
			entry["id"],
			entry["name"],
			entry["actions"],
			entry["kind"],
			String(entry.get("owner_player_id", "")),
			String(entry.get("companion_id", ""))
		)
		fight.combatant(entry["id"])["portrait"] = entry["portrait"]
	_fight = fight
	_publish_round()
	_open_encounter()


func _open_encounter() -> void:
	if _router != null:
		await _router.push(preload("res://scenes/ui/routes/encounter_route.tscn"), {"palette": _palette, "controller": self})


func encounter_round() -> ActionRound:
	return _fight


func encounter_controls(container: VBoxContainer) -> void:
	var original := _combat_body
	_combat_body = container
	_render_combat_controls()
	_combat_body = original


func encounter_turn_controls(container: VBoxContainer) -> void:
	_build_current_turn_card(container)


func encounter_card_controls(container: Container, entry: Dictionary) -> void:
	var cid := String(entry.get("id", ""))
	if cid.is_empty():
		return
	var is_npc := _session.npcs.has(cid) or String(entry.get("kind", "")) == ActionRound.KIND_NPC
	if is_npc and _session.npcs.has(cid):
		var atk_btn := _encounter_chip_button("Attack with NPC", _on_attack_with_pressed.bind(cid), true)
		container.add_child(atk_btn)

		var sheet_btn := _encounter_chip_button("Open sheet", _open_npc.bind(cid))
		container.add_child(sheet_btn)
	if CharacterSnapshot.is_usable(_combat_snapshot(cid)):
		var target_btn := _encounter_chip_button("Attack this target", _on_attack_pressed.bind(cid))
		container.add_child(target_btn)


func _encounter_chip_button(label: String, handler: Callable, accented: bool = false) -> Button:
	var btn := Button.new()
	btn.text = label
	btn.custom_minimum_size = Vector2(0, 34)
	btn.clip_text = false
	btn.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	Widgets.apply_button_style(btn, _palette.surface, _palette.accent if accented else _palette.border, 6)
	if accented:
		btn.add_theme_color_override("font_color", _palette.accent)
	btn.pressed.connect(handler)
	return btn


func encounter_checks_controls(container: VBoxContainer) -> void:
	if _session == null:
		return
	var call_btn := Button.new()
	call_btn.name = "EncounterCallCheckButton"
	call_btn.text = "Call for a check..."
	call_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	call_btn.custom_minimum_size = Vector2(0, 38)
	call_btn.clip_text = true
	Widgets.apply_button_style(call_btn, _palette.surface_soft, _palette.accent, 6)
	call_btn.add_theme_color_override("font_color", _palette.text)
	call_btn.pressed.connect(_on_call_check_pressed)
	container.add_child(call_btn)

	# --- Pending checks (player requests waiting on GM + GM calls waiting on players) ---
	var pending_called: Array = _pending_called_check_summaries()
	var has_pending := not _pending_checks.is_empty() or not pending_called.is_empty()
	var pending_heading := Widgets.text(
		container,
		"Pending (%d)" % (_pending_checks.size() + pending_called.size()) if has_pending else "Pending",
		_palette,
		Widgets.FONT_SUBHEADING,
		_palette.warning if not _pending_checks.is_empty() else _palette.text
	)
	pending_heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pending_heading.custom_minimum_size = Vector2(1, 0)

	if not has_pending:
		Widgets.muted_text(container, "No pending checks.", _palette, Widgets.FONT_CAPTION)
	else:
		for check in _pending_checks:
			_build_pending_check_card(container, check)
		for entry in pending_called:
			var card := PanelContainer.new()
			card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			card.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
			container.add_child(card)

			var margin := MarginContainer.new()
			for side in ["left", "right", "top", "bottom"]:
				margin.add_theme_constant_override("margin_" + side, Widgets.GAP_ROW)
			card.add_child(margin)

			var box := VBoxContainer.new()
			box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			box.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
			margin.add_child(box)

			var title_lbl := Widgets.text(
				box,
				"Waiting on %s: %s (%+d step)" % [
					String(entry.get("targets", "player")),
					String(entry.get("skill_label", "Skill check")),
					AlternityNum.as_int(entry.get("gm_step", 0)),
				],
				_palette,
				Widgets.FONT_DETAIL,
				_palette.accent
			)
			title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			title_lbl.custom_minimum_size = Vector2(1, 0)
			var reason := String(entry.get("reason", "")).strip_edges()
			if not reason.is_empty():
				var reason_lbl := Widgets.muted_text(box, reason, _palette, Widgets.FONT_CAPTION)
				reason_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				reason_lbl.custom_minimum_size = Vector2(1, 0)

	# --- Completed checks (most recent settled rolls) ---
	var completed: Array = []
	var recent: Array = _session.recent_events(FEED_LENGTH)
	recent.reverse()
	for event in recent:
		if String(event.get("kind", "")) == CampaignSession.EVENT_ROLL:
			completed.append(event)
			if completed.size() >= 8:
				break

	var comp_heading := Widgets.text(
		container,
		"Completed (%d)" % completed.size() if not completed.is_empty() else "Completed",
		_palette,
		Widgets.FONT_SUBHEADING,
		_palette.text
	)
	comp_heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	comp_heading.custom_minimum_size = Vector2(1, 0)

	if completed.is_empty():
		Widgets.muted_text(container, "No completed checks yet.", _palette, Widgets.FONT_CAPTION)
	else:
		for event in completed:
			var entry_row := HBoxContainer.new()
			entry_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			entry_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
			container.add_child(entry_row)

			var row := Label.new()
			row.text = _describe_event(event)
			row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
			row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			row.custom_minimum_size = Vector2(1, 0)
			row.add_theme_color_override("font_color", _palette.text)
			row.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
			entry_row.add_child(row)

			var details := Widgets.flat_icon_button(
				preload("res://assets/dice-d20.svg"),
				_palette,
				Vector2(30, 30),
				"View dice rolled",
				true,
				5
			)
			details.pressed.connect(_open_roll_detail.bind(event))
			entry_row.add_child(details)


func _pending_called_check_summaries() -> Array:
	var out: Array = []
	if _session == null:
		return out
	for check_id in _session.pending_called_checks:
		var entry = _session.pending_called_checks[check_id]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var check_dict: Dictionary = entry.get("check", {}) if typeof(entry.get("check")) == TYPE_DICTIONARY else {}
		var waiting: Array = entry.get("waiting_for", []) if typeof(entry.get("waiting_for")) == TYPE_ARRAY else []
		if waiting.is_empty():
			continue
		var names: PackedStringArray = []
		for pid in waiting:
			names.append(_player_name(String(pid)))
		out.append({
			"check_id": String(check_id),
			"targets": ", ".join(names),
			"skill_label": String(check_dict.get("skill_label", "Skill check")),
			"gm_step": AlternityNum.as_int(check_dict.get("gm_step", 0)),
			"reason": String(check_dict.get("reason", "")),
		})
	return out


func _on_resolve_tie_pressed(id: String, other_id: String, expected_round: String, expected_phase: String) -> void:
	if _fight == null or _fight.round_id != expected_round or _fight.phase() != expected_phase:
		return
	if _fight.resolve_tie_before(id, other_id):
		_publish_round()


func _on_act_pressed(player_id: String, expected_round_id: String, expected_phase: String) -> void:
	if _fight == null or _fight.round_id != expected_round_id or _fight.phase() != expected_phase:
		return
	if _closing_in_flight or (_session != null and _session.is_phase_closing()):
		return
	if not _fight.can_act_in(player_id, expected_phase):
		return
	if _fight.act(player_id, expected_phase):
		var combatant := _fight.combatant(player_id)
		if not combatant.is_empty():
			combatant["action_type_" + expected_phase] = "manual"
		_session.append_event(CampaignSession.EVENT_NOTE, player_id, {
			"text": "%s took an action in %s phase" % [_player_name(player_id), _fight.phase_name()],
		})
		_store.save(_session)
		_publish_round()
		refresh()


func _on_pass_pressed(player_id: String, expected_round_id: String, expected_phase: String) -> void:
	if _fight == null or _fight.round_id != expected_round_id or _fight.phase() != expected_phase:
		return
	if _closing_in_flight or (_session != null and _session.is_phase_closing()):
		return
	if _fight.postpone(player_id, expected_phase):
		var combatant := _fight.combatant(player_id)
		if not combatant.is_empty():
			combatant["action_type_" + expected_phase] = "manual"
		_session.append_event(CampaignSession.EVENT_NOTE, player_id, {
			"text": "%s passed in %s phase" % [_player_name(player_id), _fight.phase_name()],
		})
		_store.save(_session)
		_publish_round()
		refresh()


func _on_undo_pressed(player_id: String, expected_round_id: String, expected_phase: String) -> void:
	if _fight == null or _fight.round_id != expected_round_id or _fight.phase() != expected_phase:
		return
	if _closing_in_flight or (_session != null and _session.is_phase_closing()):
		return
	var combatant := _fight.combatant(player_id)
	if combatant.is_empty():
		return
	var action_type := String(combatant.get("action_type_" + expected_phase, ""))
	if action_type == "attack":
		return
	if _fight.undo_action(player_id, expected_phase):
		combatant.erase("action_type_" + expected_phase)
		for cmd in _fight.processed_commands.keys():
			var cmd_info = _fight.processed_commands[cmd]
			if cmd_info is Dictionary and String(cmd_info.get("player_id", "")) == player_id and String(cmd_info.get("phase", "")) == expected_phase:
				_fight.erase_command(cmd)
		_session.append_event(CampaignSession.EVENT_NOTE, player_id, {
			"text": "Undo action decision for %s in %s phase" % [_player_name(player_id), _fight.phase_name()],
		})
		_store.save(_session)
		_publish_round()
		refresh()


func _on_dismiss_attack_pressed(attack_id: String, target_player_id: String) -> void:
	var target_name := _player_name(target_player_id)
	var answer = await _router.push(preload("res://scenes/ui/routes/confirm_route.tscn"), {
		"palette": _palette,
		"title": "Dismiss pending attack?",
		"message": "Dismiss unresolved attack on offline participant %s? The attacker's action remains spent, and this will be logged as GM-dismissed (not a miss)." % target_name,
		"confirm_text": "Dismiss attack",
	})
	if not is_instance_valid(self) or answer != true:
		return
	if _session == null:
		return
	if _host != null and _host.is_player_connected(target_player_id):
		_status.text = "%s reconnected while confirmation was pending; cannot dismiss." % target_name
		_status.add_theme_color_override("font_color", _palette.warning)
		refresh()
		return
	var current_entry: Dictionary = _session.pending_attacks.get(attack_id, {})
	if current_entry.is_empty() or String(current_entry.get("status", "pending")) != "pending":
		_status.text = "Attack was resolved while confirmation was pending; cannot dismiss."
		_status.add_theme_color_override("font_color", _palette.warning)
		refresh()
		return
	if _session.dismiss_pending_attack(attack_id):
		_advance_error = ""
		if _host != null:
			_host.send_cancel_attack(attack_id, target_player_id)
		_session.append_event(CampaignSession.EVENT_NOTE, target_player_id, {
			"text": "GM dismissed unresolved attack against %s (offline). Attacker action remains spent." % target_name,
		})
		_store.save(_session)
		_broadcast_recent()
		refresh()


func _on_start_round_pressed() -> void:
	if _fight == null or not _fight.start():
		return
	_publish_round()


func _on_advance_phase_pressed() -> void:
	if _fight == null or _closing_in_flight:
		return
	var target_round := _fight.round_id
	var target_phase := _fight.phase()
	if _session.is_phase_closing():
		target_round = String(_session.closing_state.get("round_id", target_round))
		target_phase = String(_session.closing_state.get("phase", target_phase))

	var unresolved := _session.unresolved_attacks_for_phase(target_round, target_phase)
	if not unresolved.is_empty():
		_advance_error = "Cannot advance phase: unresolved attacks remain."
		_status.text = _advance_error
		_status.add_theme_color_override("font_color", _palette.warning)
		refresh()
		return

	_advance_error = ""
	_closing_in_flight = true
	var closing_info: Dictionary = {}
	if _session.is_phase_closing():
		closing_info = _session.closing_state
	else:
		closing_info = _session.begin_phase_closing(target_round, target_phase)
	if not bool(_store.save(_session).get("ok", false)):
		_closing_in_flight = false
		_status.text = "Cannot save phase closure. Retry after resolving the storage error."
		refresh()
		return

	var op_id := String(closing_info.get("operation_id", ""))
	var expected_ids: Array = closing_info.get("pending_attack_ids", []).duplicate()
	if not expected_ids.is_empty() and (_host == null or not _host.is_hosting()):
		_closing_in_flight = false
		_status.text = "Host the table and reconnect participants before retrying phase closure."
		refresh()
		return
	if not expected_ids.is_empty() and _host != null and _host.is_hosting():
		_host.send_phase_commit(target_round, target_phase, op_id, expected_ids)
		var wait_count := 0
		while is_instance_valid(self) and not _session.is_closing_complete(op_id) and wait_count < 30:
			await get_tree().create_timer(0.1).timeout
			wait_count += 1
		if not is_instance_valid(self) or _fight == null:
			_closing_in_flight = false
			return
		if not _session.is_closing_complete(op_id):
			_closing_in_flight = false
			_status.text = "Awaiting phase commit acknowledgment from players..."
			_status.add_theme_color_override("font_color", _palette.warning)
			refresh()
			return

	var remaining_unresolved := _session.unresolved_attacks_for_phase(target_round, target_phase)
	if not remaining_unresolved.is_empty():
		_closing_in_flight = false
		_advance_error = "Cannot advance phase: unresolved attacks remain."
		_status.text = _advance_error
		_status.add_theme_color_override("font_color", _palette.warning)
		refresh()
		return

	var previous_round := _fight.to_dict()
	var previous_closing := _session.closing_state.duplicate(true)
	var previous_npcs := _session.npcs.duplicate(true)
	var previous_staged := _session.staged_npc_attacks.duplicate(true)
	_commit_staged_npc_attacks(false)
	_session.finish_phase_closing()
	_fight.advance_phase()
	if not _publish_round():
		_fight = ActionRound.from_dict(previous_round)
		_session.set_round(previous_round)
		_session.closing_state = previous_closing
		_session.npcs = previous_npcs
		_session.staged_npc_attacks = previous_staged
	_closing_in_flight = false
	refresh()


func _on_next_round_pressed() -> void:
	if _fight == null or not _fight.is_finished() or _closing_in_flight or _session.is_phase_closing():
		return
	_advance_error = ""
	_commit_staged_npc_attacks()
	_fight = _fight.next_round()
	_publish_round()


func _on_end_combat_pressed() -> void:
	if _session != null and (_session.is_phase_closing() or not _session.pending_attacks.is_empty()):
		_status.text = "Resolve pending attacks and finish phase closure before ending combat."
		refresh()
		return
	_advance_error = ""
	_commit_staged_npc_attacks()
	_fight = null
	_session.clear_round()
	_store.save(_session)
	if _host != null:
		_host.send_round({})
	refresh()


## The button that says the shooting has stopped.
##
## Separate from ending combat, because they are different things: a fight can
## end with the scene still running, and the next wave coming through the door
## does not hand anybody their stun back.
func _end_scene_button() -> Button:
	var button := _small_button("End the scene (clears stun)", _on_end_scene_pressed)
	button.tooltip_text = "Stun clears for everyone and anybody it knocked out wakes up. Wounds are untouched."
	return button


## Tell the table the scene is over.
##
## An event rather than a message, because that is what it is -- something that
## happened at the table, which the log should carry and a player who reconnects
## should be replayed. Each device applies it to its own character; nothing here
## writes to a sheet.
func _on_end_scene_pressed() -> void:
	if _host != null:
		_host.end_scene()
	refresh()


## An action check the GM rolled on somebody's behalf.
##
## Uses their own character, so a player who stepped away is not penalised for
## it -- the GM is standing in, not substituting a different hero.
func _on_roll_for_pressed(player_id: String) -> void:
	if _fight == null or _router == null:
		return
	var round_id := _fight.round_id
	var snapshot := _combat_snapshot(player_id)
	var summary := _summary_of(snapshot)
	if summary.is_empty():
		return
	var score: Dictionary = summary.get("action_check", {})

	var stand_in := SkillCheck.new(player_id, SkillCheck.ORIGIN_GM)
	stand_in.skill_label = "Action check"
	stand_in.ordinary = AlternityNum.as_int(score.get("ordinary", 0))
	stand_in.good = AlternityNum.as_int(score.get("good", 0))
	stand_in.amazing = AlternityNum.as_int(score.get("amazing", 0))
	stand_in.player_step = AlternityNum.as_int(score.get("step", 0))
	stand_in.step_breakdown = score.get("step_breakdown", []).duplicate(true)

	var outcome = await _router.push(DICE_TRAY_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"check": stand_in.to_dict(),
		"allow_reroll": true,
	})
	if not is_instance_valid(self) or typeof(outcome) != TYPE_DICTIONARY or not outcome.has("check"):
		return
	var rolled := SkillCheck.from_dict(outcome["check"])
	var payload: Dictionary = outcome.duplicate(true)
	payload["character_name"] = CharacterSnapshot.hero_name_of(snapshot)
	_session.append_roll(player_id, payload)
	_broadcast_recent()
	_record_action_check(player_id, {
		"round_id": round_id,
		"degree": rolled.degree(),
		"check_score": rolled.ordinary,
		"roll": AlternityNum.as_int(rolled.result.get("total", 0)),
		"critical": bool(rolled.result.get("is_critical_failure", false)),
	})


# --- Attacks ---------------------------------------------------------------

## Declare an attack against one seat, roll it, and send it to them.
##
## Everything the attacker does happens here: the declaration, the to-hit roll
## and the damage roll. Nothing about the target's sheet is touched -- that half
## happens on their device and comes back through _on_attack_resolved.
##
## The target's own body is in the to-hit roll all the same, because resisting is
## something a body does whether or not its owner is paying attention, and the
## GM holds their committed character.
func _on_attack_with_pressed(attacker_id: String) -> void:
	await _on_attack_pressed("", attacker_id)


func _build_attack_target_lists() -> Dictionary:
	var player_targets: Array = []
	var player_chars: Dictionary = {}
	for seat in _session.seats:
		if bool(seat.get("is_gm", false)):
			continue
		var pid := String(seat.get("player_id", ""))
		var snap := _combat_snapshot(pid)
		if not CharacterSnapshot.is_usable(snap):
			continue
		var hero_name := CharacterSnapshot.hero_name_of(snap)
		var sub_parts: Array = []
		if _fight != null and _fight.has_combatant(pid):
			sub_parts.append("In combat")
		var pname := String(seat.get("player_name", "")).strip_edges()
		if not pname.is_empty():
			sub_parts.append(pname)
		player_targets.append({
			"id": pid,
			"name": hero_name,
			"subtitle": " · ".join(sub_parts),
		})
		player_chars[pid] = CharacterSnapshot.character_of(snap)

	var in_combat_npcs: Array = []
	var other_npcs: Array = []
	for id in _session.npcs:
		var nid := String(id)
		var nname := String(_session.npcs[nid].get("hero_name", "NPC"))
		var in_fight := _fight != null and _fight.has_combatant(nid)
		var entry := {
			"id": nid,
			"name": nname,
			"subtitle": "In combat" if in_fight else "Campaign NPC",
		}
		if in_fight:
			in_combat_npcs.append(entry)
		else:
			other_npcs.append(entry)

	return {
		"player_targets": player_targets,
		"npc_targets": in_combat_npcs + other_npcs,
		"players": player_chars,
	}


func _on_attack_pressed(player_id: String, preset_attacker_id: String = "") -> void:
	var declared_round := _fight.round_id if _fight != null and _fight.state == ActionRound.STATE_ACTIVE else ""
	var declared_phase := _fight.phase() if not declared_round.is_empty() else ""
	if _closing_in_flight or (_session != null and _session.is_phase_closing()):
		_status.text = "Cannot launch attack while phase is closing."
		_status.add_theme_color_override("font_color", _palette.warning)
		return
	if _router == null:
		return
	var initial_target_name := ""
	if not player_id.is_empty():
		var initial_snapshot := _combat_snapshot(player_id)
		if not CharacterSnapshot.is_usable(initial_snapshot):
			_status.text = "%s has not committed a character yet." % _player_name(player_id)
			_status.add_theme_color_override("font_color", _palette.warning)
			return
		initial_target_name = CharacterSnapshot.hero_name_of(initial_snapshot)

	var attackers: Dictionary = {}
	for id in _session.npcs:
		var nid := String(id)
		if nid == preset_attacker_id:
			attackers[nid] = _session.npcs[nid]
		elif _fight != null and _fight.state == ActionRound.STATE_ACTIVE and _fight.has_combatant(nid):
			if _fight.can_act_in(nid, _fight.phase()):
				attackers[nid] = _session.npcs[nid]
		else:
			attackers[nid] = _session.npcs[nid]

	var target_lists := _build_attack_target_lists()
	var active_actor_id := String(_fight.current_actor().get("id", "")) if (_fight != null and _fight.state == ActionRound.STATE_ACTIVE) else ""

	var declaration = await _router.push(COMBAT_ATTACK_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"target_id": player_id,
		"target_name": initial_target_name,
		"npcs": attackers,
		"players": target_lists["players"],
		"player_targets": target_lists["player_targets"],
		"npc_targets": target_lists["npc_targets"],
		"default_attacker_id": preset_attacker_id,
		"active_actor_id": active_actor_id,
	})
	if not is_instance_valid(self) or typeof(declaration) != TYPE_DICTIONARY:
		return

	var target_id := String(declaration.get("target_id", player_id)).strip_edges()
	if target_id.is_empty():
		target_id = player_id
	var snapshot := _combat_snapshot(target_id)
	if not CharacterSnapshot.is_usable(snapshot):
		_status.text = "%s has not committed a character yet." % _player_name(target_id)
		_status.add_theme_color_override("font_color", _palette.warning)
		return
	var target: Dictionary = CharacterSnapshot.character_of(snapshot)

	var attacker_id := String(declaration.get("attacker_id", ""))
	if _fight != null and _fight.state == ActionRound.STATE_ACTIVE and not attacker_id.is_empty() and _fight.has_combatant(attacker_id):
		if not _fight.can_act_in(attacker_id, _fight.phase()):
			_status.text = "Action already spent or unavailable in %s phase." % _fight.phase_name()
			_status.add_theme_color_override("font_color", _palette.warning)
			return

	var defence: Dictionary = _rules.combat.target_defence(
		target,
		bool(declaration.get("is_melee", false)),
		bool(declaration.get("sees_attacker", true)),
		bool(declaration.get("from_rear", false)),
		bool(declaration.get("pinned", false))
	)
	var steps: int = (
		AlternityNum.as_int(declaration.get("steps", 0))
		+ AlternityNum.as_int(defence.get("resistance_step", 0))
	)

	# A dodge declared this round is a step penalty on everyone shooting at them
	# until the round ends, and it is applied here because the GM rolls the
	# attacks. It only counts if they could defend at all: somebody who never saw
	# this one coming is not dodging it, however well they rolled.
	var dodge_step := 0
	if _fight != null and bool(defence.get("can_dodge", false)):
		dodge_step = _rules.combat.dodge_step(_fight.dodge_of(target_id))
		steps += dodge_step

	declaration["target_defence"] = defence.duplicate(true)
	declaration["dodge_step"] = dodge_step
	var degree := await _roll_to_hit(declaration, steps)
	if not is_instance_valid(self) or degree.is_empty():
		return

	# A natural 20 is not merely a miss: something happened to the weapon. Rolled
	# here rather than left to the GM to remember, because the one time it comes
	# up is the one time everybody is looking at the dice.
	if degree.to_lower() == "critical failure":
		await _roll_weapon_failure(declaration)
		if not is_instance_valid(self):
			return

	var split: Dictionary = _rules.combat.split_weapon_type("%s/%s" % [
		String(declaration.get("impact_type", "hi")),
		String(declaration.get("firepower", "O")),
	])
	var attack := CombatAttack.declare(
		target_id,
		String(declaration.get("attacker_name", "Character")),
		String(declaration.get("weapon_name", "an attack")),
		degree,
		0,
		"s",
		String(split.get("impact", "hi")),
		String(split.get("firepower", "O"))
	)
	attack.details = declaration.duplicate(true)
	attack.round_id = declared_round
	attack.phase = declared_phase
	attack.details["to_hit"] = _last_hit.duplicate(true)
	attack.details["target_toughness"] = _rules.combat.toughness_of(target)
	attack.details["rolled_degree"] = degree
	attack.is_melee = bool(declaration.get("is_melee", false))
	attack.sees_attacker = bool(declaration.get("sees_attacker", true))
	attack.from_rear = bool(declaration.get("from_rear", false))
	attack.pinned = bool(declaration.get("pinned", false))

	if attack.hits():
		# A called shot that lands is promoted, and so is a weapon that outclasses
		# what the target is wearing. Both change which of the weapon's three
		# damage entries gets rolled, so both are settled before the dice.
		var effective := degree
		if bool(declaration.get("called_shot", false)):
			effective = _rules.promote_degree(effective)
		effective = _rules.character_upgraded_damage_degree(
			target, effective, attack.firepower, _rules.combat.toughness_of(target)
		)
		attack.degree = effective.capitalize()

		var entry: String = _rules.combat.damage_entry_for(String(declaration.get("damage_text", "")), effective)
		attack.damage_type = _rules.combat.damage_track_of(entry)
		attack.damage = await _roll_damage(entry, attack)
		if not is_instance_valid(self) or attack.damage < 0:
			return

	await _send_attack(attack)


## The attack roll itself. Returns the degree, or "" if the GM walked away.
##
## The score comes from the selected NPC or the manual attacker declaration.
func _roll_to_hit(declaration: Dictionary, steps: int) -> String:
	_last_hit = {}
	var score: int = AlternityNum.as_int(declaration.get("attack_score", 0))
	var to_hit := SkillCheck.new(String(declaration.get("attacker_id", "")), SkillCheck.ORIGIN_GM)
	to_hit.skill_label = "%s attacks with %s" % [
		String(declaration.get("attacker_name", "Character")),
		String(declaration.get("weapon_name", "an attack")),
	]
	var thresholds := AlternityRules.check_thresholds(score)
	to_hit.ordinary = AlternityNum.as_int(thresholds.get("ordinary", score))
	to_hit.good = AlternityNum.as_int(thresholds.get("good", 0))
	to_hit.amazing = AlternityNum.as_int(thresholds.get("amazing", 0))
	to_hit.player_step = steps
	to_hit.reason = String(declaration.get("reason", ""))
	to_hit.step_breakdown = declaration.get("step_breakdown", []).duplicate(true)
	to_hit.step_breakdown.append({"label": "Target resistance", "steps": declaration.get("target_defence", {}).get("resistance_step", 0)})
	to_hit.step_breakdown.append({"label": "Target dodge", "steps": declaration.get("dodge_step", 0)})

	var outcome = await _router.push(DICE_TRAY_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"check": to_hit.to_dict(),
		"allow_reroll": true,
	})
	if not is_instance_valid(self) or typeof(outcome) != TYPE_DICTIONARY or not outcome.has("check"):
		return ""
	_last_hit = outcome.duplicate(true)
	return SkillCheck.from_dict(outcome["check"]).degree()


## An explosion, which is several attacks at once.
##
## Nothing is rolled to hit: an explosive does not miss, it goes off, and what a
## person takes is decided by where they were standing. So this skips straight to
## the damage -- one roll per band rather than one per person, because the blast
## is a single event and everybody in the same band was hit by the same thing.
func _on_blast_pressed() -> void:
	if _fight == null or _router == null:
		return
	var declared_round := _fight.round_id
	var declared_phase := _fight.phase()

	var standing: Array = []
	for entry in _fight.standing():
		var dodge_deg := String(entry.get("dodge", ""))
		var is_dodging_success: bool = false
		if _rules != null and not dodge_deg.is_empty():
			is_dodging_success = _rules.combat.dodge_step(dodge_deg) > 0
		standing.append({
			"id": String(entry.get("id", "")),
			"name": String(entry.get("name", "Character")),
			"dodging": is_dodging_success,
			"dodge_degree": dodge_deg,
		})

	var blast = await _router.push(COMBAT_BLAST_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"combatants": standing,
	})
	if not is_instance_valid(self) or typeof(blast) != TYPE_DICTIONARY:
		return

	var damage_text := String(blast.get("damage_text", ""))
	var rolled_by_zone: Dictionary = {}
	for target in blast.get("targets", []):
		var zone := String(target.get("zone", ""))
		if rolled_by_zone.has(zone):
			continue
		var entry: String = _rules.combat.damage_entry_for(damage_text, zone)
		var total := await _roll_blast_band(entry, String(blast.get("weapon_name", "")), zone)
		if not is_instance_valid(self):
			return
		if total < 0:
			return
		rolled_by_zone[zone] = {"total": total, "entry": entry, "dice": _last_blast_roll.duplicate(true)}

	for target in blast.get("targets", []):
		var zone := String(target.get("zone", ""))
		var band: Dictionary = rolled_by_zone.get(zone, {})
		var attack := CombatAttack.declare(
			String(target.get("player_id", "")),
			String(blast.get("weapon_name", "An explosion")),
			String(blast.get("weapon_name", "an explosion")),
			zone.capitalize(),
			AlternityNum.as_int(band.get("total", 0)),
			_rules.combat.damage_track_of(String(band.get("entry", ""))),
			String(blast.get("impact_type", "en")),
			String(blast.get("firepower", "O"))
		)
		# There is no attacker to see coming and nothing to turn aside: a blast
		# is resisted by armor and by where you were standing, and by nothing
		# else. Saying so on the attack keeps the target from being offered a
		# parry against an explosion.
		attack.round_id = declared_round
		attack.phase = declared_phase
		attack.details = {"blast": blast.duplicate(true), "damage_roll": band.get("dice", {}), "target_name": _player_name(attack.target_player_id)}
		attack.sees_attacker = true
		attack.from_rear = false
		attack.is_melee = false
		await _send_attack(attack)


## One band's worth of damage. Everybody in it takes the same roll.
func _roll_blast_band(entry: String, weapon_name: String, zone: String) -> int:
	var term := DiceNotation.parse(entry)
	if not bool(term.get("ok", false)):
		return 0
	var rolled = await _router.push(DICE_TRAY_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"terms": [term],
		"label": "%s -- %s band (%s)" % [weapon_name, zone.capitalize(), entry],
		"allow_reroll": true,
	})
	if not is_instance_valid(self) or typeof(rolled) != TYPE_DICTIONARY:
		return -1
	_last_blast_roll = rolled.duplicate(true)
	return maxi(0, AlternityNum.as_int(rolled.get("total", 0)))


## What went wrong with the weapon on a natural 20.
##
## Table G8: a d8, read down a different column for a firearm than for a club.
## The result is logged rather than applied: jamming a weapon and dropping it are
## things that happen to an attacker the app is not tracking, and the GM is the
## one holding that fiction.
func _roll_weapon_failure(declaration: Dictionary) -> void:
	var is_firearm: bool = not bool(declaration.get("is_melee", false))
	var rolled = await _router.push(DICE_TRAY_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"terms": [DiceNotation.parse("d8")],
		"label": "What went wrong with the %s" % String(declaration.get("weapon_name", "weapon")),
		"allow_reroll": true,
	})
	if not is_instance_valid(self) or typeof(rolled) != TYPE_DICTIONARY:
		return

	declaration["weapon_failure_roll"] = rolled.duplicate(true)
	var failure: Dictionary = _rules.combat.weapon_failure(
		AlternityNum.as_int(rolled.get("total", 1), 1), is_firearm
	)
	declaration["weapon_failure"] = failure.duplicate(true)
	var text := "%s rolled a natural 20 with the %s: %s. %s" % [
		String(declaration.get("attacker_name", "Character")),
		String(declaration.get("weapon_name", "weapon")),
		String(failure.get("result", "")).replace("_", " "),
		String(failure.get("detail", "")),
	]
	_session.append_event(CampaignSession.EVENT_NOTE, "", {"text": text})
	_store.save(_session)
	_status.text = text
	_status.add_theme_color_override("font_color", _palette.warning)


## Roll one damage entry on the tray. Nothing is subtracted here: the armor is
## the target's to roll.
func _roll_damage(entry: String, attack: CombatAttack) -> int:
	var term := DiceNotation.parse(entry)
	if not bool(term.get("ok", false)):
		# "As Load" and "Special" are prose rather than notation; the GM says what
		# it did rather than the app inventing a number.
		return 0
	var rolled = await _router.push(DICE_TRAY_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"terms": [term],
		"label": "%s damage (%s)" % [attack.weapon_name, entry],
		"allow_reroll": true,
	})
	if not is_instance_valid(self) or typeof(rolled) != TYPE_DICTIONARY:
		return -1
	attack.details["damage_roll"] = rolled.duplicate(true)
	return maxi(0, AlternityNum.as_int(rolled.get("total", 0)))


## Off to the target, whose device works out what it cost them.
##
## A miss travels too. The log gets its line when the answer comes back, so it
## can say both halves at once -- except for a miss, which has no second half.
func _send_attack(attack: CombatAttack) -> void:
	if not attack.round_id.is_empty():
		if _fight == null or _fight.state != ActionRound.STATE_ACTIVE or _fight.round_id != attack.round_id or _fight.phase() != attack.phase:
			_status.text = "The attack's phase has changed. Resolve it with the GM before continuing."
			return
	if _closing_in_flight or (_session != null and _session.is_phase_closing()):
		_status.text = "Cannot send attack while phase is closing."
		_status.add_theme_color_override("font_color", _palette.warning)
		return
	if _fight != null and _fight.state == ActionRound.STATE_ACTIVE:
		attack.round_id = _fight.round_id
		attack.phase = _fight.phase()
		attack.action_id = CampaignSession.new_id()
		var attacker_id := String(attack.details.get("attacker_id", ""))
		if not attacker_id.is_empty() and _fight.has_combatant(attacker_id):
			if not _fight.can_act_in(attacker_id, _fight.phase()):
				_status.text = "Action already spent or unavailable in %s phase." % _fight.phase_name()
				_status.add_theme_color_override("font_color", _palette.warning)
				return
			_fight.act(attacker_id, _fight.phase())
			var combatant := _fight.combatant(attacker_id)
			if not combatant.is_empty():
				combatant["action_type_" + _fight.phase()] = "attack"
			_publish_round()
	if _session.npcs.has(attack.target_player_id):
		await _resolve_npc_attack(attack)
		return
	if _host != null and _host.is_hosting():
		_host.send_attack(attack.to_dict(), attack.target_player_id)
		_store.save(_session)
	else:
		_session.queue_attack(attack.to_dict(), attack.target_player_id)
		_session.append_attack(attack.target_player_id, attack.to_dict())
		_store.save(_session)
	refresh()


## What the target's device made of it.
func _on_attack_resolved(player_id: String, data: Dictionary) -> void:
	var attack := CombatAttack.from_dict(data)
	# The seat the answer came from wins over the one written on the attack: a
	# device can only answer for itself.
	attack.target_player_id = player_id
	var is_combat_phase := _fight != null and _fight.state == ActionRound.STATE_ACTIVE
	_session.resolve_attack(attack.attack_id, player_id, is_combat_phase, data)
	_advance_error = ""
	_session.append_attack(player_id, attack.to_dict())
	_store.save(_session)
	_broadcast_recent()
	if _fight != null:
		var res: Dictionary = attack.result
		if bool(res.get("knocked_out", false)) or bool(res.get("endurance_failed", false)):
			var reason: String = String(res.get("condition", ""))
			if reason.is_empty():
				reason = "unconscious (endurance check failed)" if bool(res.get("endurance_failed", false)) else "knocked out"
			_fight.knock_out(player_id, reason)
			_publish_round()
	refresh()


## A player declared a dodge. It goes on the round, which is what makes the
## attacks that follow it harder.
func _on_defence_declared(player_id: String, defence: Dictionary) -> void:
	if _fight == null:
		return
	if String(defence.get("kind", "dodge")) != "dodge":
		return
	var target_id := String(defence.get("combatant_id", "")).strip_edges()
	if target_id.is_empty():
		target_id = player_id
	elif not _fight.is_controlled_by(target_id, player_id):
		return
	if not _fight.declare_dodge(target_id, String(defence.get("degree", ""))):
		return
	_session.append_event(CampaignSession.EVENT_NOTE, player_id, {
		"text": "%s is dodging (%s)" % [_player_name(target_id), String(defence.get("degree", "no better"))],
	})
	_store.save(_session)
	_publish_round()


func _on_postpone_declared(player_id: String, round_id: String, phase_id: String, command_id: String) -> void:
	if _fight == null or _fight.round_id != round_id or _fight.phase() != phase_id:
		return
	if _closing_in_flight or (_session != null and _session.is_phase_closing()):
		return
	if not command_id.is_empty():
		if _fight.is_command_processed(command_id):
			return
		_fight.record_command(command_id, {"player_id": player_id, "phase": phase_id, "action": "postpone"})
	if _fight.postpone(player_id, phase_id):
		var combatant := _fight.combatant(player_id)
		if not combatant.is_empty():
			combatant["action_type_" + phase_id] = "postpone"
		_session.append_event(CampaignSession.EVENT_NOTE, player_id, {
			"text": "%s postponed their action in %s phase" % [_player_name(player_id), _fight.phase_name()],
		})
		_store.save(_session)
		_publish_round()
		refresh()


func _on_phase_committed_received(player_id: String, data: Dictionary) -> void:
	if _session == null or not _session.is_phase_closing():
		return
	var op_id := String(data.get("operation_id", ""))
	var closing_op := _session.closing_operation_id()
	if op_id != closing_op:
		return
	var exp_round := String(_session.closing_state.get("round_id", ""))
	var exp_phase := String(_session.closing_state.get("phase", ""))
	if not exp_round.is_empty() and String(data.get("round_id", "")) != exp_round:
		return
	if not exp_phase.is_empty() and String(data.get("phase", "")) != exp_phase:
		return

	var attack_ids: Array = data.get("attack_ids", [])
	var expected_player_attacks: Dictionary = _session.closing_state.get("expected_player_attacks", {})
	var expected_for_player: Array = expected_player_attacks.get(player_id, [])
	var pending_before := _session.pending_attacks.duplicate(true)
	var closing_before := _session.closing_state.duplicate(true)
	var round_before := _fight.to_dict() if _fight != null else {}

	var accepted_count := 0
	for aid in attack_ids:
		var aid_str := String(aid)
		if not expected_for_player.has(aid_str):
			continue
		if _session.commit_attack(aid_str, player_id):
			accepted_count += 1
		elif expected_for_player.has(aid_str):
			accepted_count += 1
			_session.acknowledge_closing_attack(closing_op, aid_str)

	if accepted_count > 0:
		if bool(data.get("knocked_out", false)):
			if _fight != null:
				_fight.knock_out(player_id, String(data.get("condition", "knocked out")))

	if _fight != null:
		_session.set_round(_fight.to_dict())
	if not bool(_store.save(_session).get("ok", false)):
		_session.pending_attacks = pending_before
		_session.closing_state = closing_before
		if not round_before.is_empty():
			_fight = ActionRound.from_dict(round_before)
			_session.set_round(round_before)
		_status.text = "Cannot save phase acknowledgment. Retry after resolving the storage error."
		return
	if _fight != null and _host != null:
		_host.send_round(_fight.to_dict())
	refresh()



func _on_action_check_received(player_id: String, result: Dictionary) -> void:
	_record_action_check(player_id, result)


func _record_action_check(player_id: String, result: Dictionary) -> void:
	if _fight == null or _fight.state != ActionRound.STATE_ROLLING:
		return
	if result.has("round_id") and String(result["round_id"]) != _fight.round_id:
		return
	var target_id := String(result.get("combatant_id", "")).strip_edges()
	if target_id.is_empty():
		target_id = player_id
	elif not _fight.is_controlled_by(target_id, player_id):
		return
	_fight.record_check(
		target_id,
		String(result.get("degree", "Failure")),
		AlternityNum.as_int(result.get("check_score", 0)),
		AlternityNum.as_int(result.get("roll", 0)),
		bool(result.get("critical", false))
	)
	_publish_round()


## Save the round and push it to the table.
##
## One place, because the campaign's copy and the players' copies must never
## disagree about whose turn it is.
func _publish_round() -> bool:
	if _fight == null:
		return false
	_session.set_round(_fight.to_dict())
	if not bool(_store.save(_session).get("ok", false)):
		_status.text = "Cannot save combat state. Resolve the storage error and retry."
		return false
	if _host != null:
		_host.send_round(_fight.to_dict())
	refresh()
	return true


## Checks waiting on the GM, the call button, and the shortcuts.
func _build_checks(parent: Container) -> void:
	var section := Widgets.section(parent, "Checks", _palette)

	_checks_note = Widgets.muted_text(section, "Nobody is waiting on a ruling.", _palette, Widgets.FONT_CAPTION)
	_checks_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_checks_note.custom_minimum_size = Vector2(1, 0)

	_checks_list = VBoxContainer.new()
	_checks_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_checks_list.add_theme_constant_override("separation", Widgets.GAP_ROW)
	section.add_child(_checks_list)

	# The skills this table reaches for, straight on the main screen. A GM asking
	# for Awareness for the fortieth time should not have to open a catalogue.
	_shortcut_row = GridContainer.new()
	_shortcut_row.columns = 3 if _is_wide() else 2
	_shortcut_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_shortcut_row.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	_shortcut_row.add_theme_constant_override("v_separation", Widgets.GAP_ROW)
	section.add_child(_shortcut_row)

	var call_button := Button.new()
	call_button.name = "CallCheckButton"
	call_button.text = "Call for a check"
	call_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	call_button.custom_minimum_size = Vector2(0, 40)
	call_button.tooltip_text = "Ask a player, or the whole table, to roll something"
	_allow_narrow(call_button)
	call_button.pressed.connect(_on_call_check_pressed)
	section.add_child(call_button)


func _build_roster(parent: Container) -> void:
	var section := Widgets.section(parent, "The table", _palette)

	_roster_note = Widgets.muted_text(
		section,
		"Nobody has joined yet. Open the table from Table settings, and players on the same Wi-Fi can find it.",
		_palette,
		Widgets.FONT_CAPTION
	)
	_roster_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_roster_note.custom_minimum_size = Vector2(1, 0)

	_roster_list = GridContainer.new()
	_roster_list.columns = 2 if _is_wide() else 1
	_roster_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_roster_list.add_theme_constant_override("h_separation", Widgets.GAP_SECTION)
	_roster_list.add_theme_constant_override("v_separation", Widgets.GAP_SECTION)
	section.add_child(_roster_list)

	var table_award := Button.new()
	table_award.name = "TableAwardButton"
	table_award.text = "Award the whole party"
	table_award.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	table_award.custom_minimum_size = Vector2(0, 38)
	table_award.tooltip_text = "For finishing an adventure. Roleplaying and heroism are awarded to one player."
	_allow_narrow(table_award)
	table_award.pressed.connect(_on_table_award_pressed)
	section.add_child(table_award)


func _build_chat(parent: Container) -> void:
	var section := Widgets.section(parent, "Say something", _palette)

	_chat_target = OptionButton.new()
	_chat_target.name = "ChatTargetPicker"
	_chat_target.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chat_target.custom_minimum_size = Vector2(0, 36)
	Widgets.field_row(section, "Say to", _chat_target, _palette)

	_chat_field = LineEdit.new()
	_chat_field.name = "ChatField"
	_chat_field.placeholder_text = "Message the table"
	_chat_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chat_field.custom_minimum_size = Vector2(0, 40)
	_chat_field.text_submitted.connect(func(_text: String): _send_chat())
	section.add_child(_chat_field)

	var send := Button.new()
	send.name = "SendChatButton"
	send.text = "Send"
	send.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	send.custom_minimum_size = Vector2(0, 36)
	_allow_narrow(send)
	send.pressed.connect(_send_chat)
	section.add_child(send)


func _is_wide() -> bool:
	return get_viewport_rect().size.x >= ModalHost.COMPACT_WIDTH


# --- Rendering -------------------------------------------------------------

func refresh() -> void:
	if _session == null or _roster_list == null:
		return
	_summary_cache.clear()
	_title.text = _session.display_name
	_render_status()
	_render_durability_alerts()
	_render_checks()
	_render_shortcuts()
	_render_combat()
	_render_roster()
	_render_npcs()
	_render_chat_targets()
	_render_feed()


## Put the campaign's copy of the fight back after a rebuild.
func _adopt_stored_round() -> void:
	if _session != null and _session.has_round():
		_fight = ActionRound.from_dict(_session.current_round())


func _render_status() -> void:
	if _status == null:
		return
	if _host == null or not _host.is_hosting():
		_status.text = "Table closed"
		_status.add_theme_color_override("font_color", _palette.muted)
		return

	var connected: Array = _host.connected_players()
	var base_text := "nobody connected yet" if connected.is_empty() else "%d %s connected" % [
		connected.size(), "player" if connected.size() == 1 else "players"
	]
	var alerts: Array = []
	if not _pending_durability.is_empty():
		alerts.append("%d APPROVAL %s" % [
			_pending_durability.size(),
			"ALERT" if _pending_durability.size() == 1 else "ALERTS",
		])
	if not _pending_checks.is_empty():
		alerts.append("%d WAITING FOR RULING" % _pending_checks.size())
	if not alerts.is_empty():
		_status.text = "Table open  -  %s  -  %s" % [base_text, "  -  ".join(alerts)]
		_status.add_theme_color_override("font_color", _palette.warning)
	else:
		_status.text = "Table open  -  %s" % base_text
		_status.add_theme_color_override("font_color", _palette.accent)


func _render_durability_alerts() -> void:
	if _durability_alerts_list == null:
		return
	for child in _durability_alerts_list.get_children():
		child.hide()
		child.queue_free()
	if _durability_alerts_section != null:
		_durability_alerts_section.visible = not _pending_durability.is_empty()
	for req in _pending_durability:
		if typeof(req) == TYPE_DICTIONARY:
			_build_pending_durability_card(req)


func _build_pending_durability_card(request: Dictionary) -> void:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface_soft, _palette.warning, 6))
	_durability_alerts_list.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.GAP_ROW)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	margin.add_child(box)

	var player_id := String(request.get("player_id", ""))
	var who := _session.character_name_for(player_id)
	var is_fx := String(request.get("category", "durability")) == "fx_energy"
	var heading := Widgets.text(
		box,
		("%s wants to change FX Energy" if is_fx else "%s wants to change durability") % who,
		_palette,
		Widgets.FONT_BODY,
		_palette.warning
	)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	var detail := Widgets.text(
		box,
		String(request.get("summary", "FX energy update" if is_fx else "Durability update")),
		_palette,
		Widgets.FONT_DETAIL
	)
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail.custom_minimum_size = Vector2(1, 0)

	var actions := GridContainer.new()
	actions.columns = 2
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	actions.add_theme_constant_override("v_separation", Widgets.GAP_ROW)
	box.add_child(actions)

	var accept_btn := _small_button("Accept", _on_accept_durability_pressed.bind(request))
	accept_btn.name = "AcceptDurabilityButton"
	Widgets.apply_button_style(accept_btn, _palette.surface, _palette.accent, 6)
	actions.add_child(accept_btn)

	var reject_btn := _small_button("Reject", _on_reject_durability_pressed.bind(request))
	reject_btn.name = "RejectDurabilityButton"
	reject_btn.add_theme_color_override("font_color", _palette.warning)
	actions.add_child(reject_btn)


func _on_durability_change_requested(player_id: String, data: Dictionary) -> void:
	if _session == null:
		return
	if bool(data.get("cancelled", false)):
		_session.resolve_durability_request(
			String(data.get("request_id", "")),
			player_id,
			String(data.get("category", ""))
		)
	else:
		var req := data.duplicate(true)
		req["player_id"] = player_id
		_session.queue_durability_request(req)
	_pending_durability = _session.durability_requests()
	_store.save(_session)
	_render_durability_alerts()
	_render_status()


func _on_accept_durability_pressed(request: Dictionary) -> void:
	if _session == null:
		return
	var player_id := String(request.get("player_id", ""))
	var req_id := String(request.get("request_id", ""))
	var category := String(request.get("category", "durability"))
	_session.resolve_durability_request(req_id, player_id, category)
	_pending_durability = _session.durability_requests()
	if category == "fx_energy":
		var after_used := AlternityNum.as_int(request.get("after_energy_used", 0))
		var before_used := AlternityNum.as_int(request.get("before_energy_used", -1), -1)
		_apply_fx_energy_change(player_id, after_used, "player_approved", before_used)
		return
	var after_dmg: Dictionary = request.get("after_damage", {}) if typeof(request.get("after_damage")) == TYPE_DICTIONARY else {}
	var after_temp: Dictionary = request.get("after_temp", {}) if typeof(request.get("after_temp")) == TYPE_DICTIONARY else {}
	var before_dmg: Dictionary = request.get("before_damage", {}) if typeof(request.get("before_damage")) == TYPE_DICTIONARY else {}
	var before_temp: Dictionary = request.get("before_temp", {}) if typeof(request.get("before_temp")) == TYPE_DICTIONARY else {}
	_apply_damage_change(player_id, after_dmg, after_temp, "player_approved", before_dmg, before_temp)


func _on_reject_durability_pressed(request: Dictionary) -> void:
	if _session == null:
		return
	var player_id := String(request.get("player_id", ""))
	var req_id := String(request.get("request_id", ""))
	var category := String(request.get("category", "durability"))
	var summary := String(request.get("summary", ""))
	_session.resolve_durability_request(req_id, player_id, category)
	_pending_durability = _session.durability_requests()
	_store.save(_session)
	if _host != null:
		_host.send_durability_ruling({
			"category": category,
			"request_id": req_id,
			"approved": false,
			"summary": summary,
		}, player_id)
	_render_durability_alerts()
	_render_status()


func _apply_damage_change(
	player_id: String,
	after_damage: Dictionary,
	after_temp: Dictionary,
	source: String,
	before_damage: Dictionary = {},
	before_temp: Dictionary = {}
) -> void:
	if _session == null or player_id.is_empty():
		return
	_session.resolve_durability_request("", player_id, "durability")
	_pending_durability = _session.durability_requests()
	_session.record_damage_change(
		player_id,
		after_damage,
		after_temp,
		source,
		before_damage,
		before_temp,
		_rules
	)
	_summary_cache.clear()
	if _fight != null and _fight.has_combatant(player_id):
		var raw_char: Dictionary = CharacterSnapshot.character_of(_combat_snapshot(player_id))
		if _rules != null and not raw_char.is_empty() and (_rules.combat.is_dead(raw_char) or _rules.combat.is_dying(raw_char) or _rules.combat.is_knocked_out(raw_char)):
			_fight.knock_out(player_id, _rules.combat.condition_of(raw_char))
			_publish_round()
	_store.save(_session)
	_broadcast_recent()
	if _host != null:
		_host.send_roster()
	refresh()


func _apply_fx_energy_change(
	player_id: String,
	after_used: int,
	source: String,
	before_used: int = -1
) -> void:
	if _session == null or player_id.is_empty():
		return
	_session.resolve_durability_request("", player_id, "fx_energy")
	_pending_durability = _session.durability_requests()
	_session.record_fx_energy_change(
		player_id,
		after_used,
		source,
		before_used,
		_rules
	)
	_summary_cache.clear()
	_store.save(_session)
	_broadcast_recent()
	if _host != null:
		_host.send_roster()
	refresh()


func _render_checks() -> void:
	if _checks_list == null:
		return
	for child in _checks_list.get_children():
		child.hide()
		child.queue_free()

	_checks_note.visible = _pending_checks.is_empty()
	for check in _pending_checks:
		_build_pending_check_card(_checks_list, check)
	encounter_changed.emit()


func _build_pending_check(check: SkillCheck) -> void:
	_build_pending_check_card(_checks_list, check)


func _build_pending_check_card(parent: Container, check: SkillCheck) -> void:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface_soft, _palette.warning, 6))
	parent.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.GAP_ROW)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	margin.add_child(box)

	var who := _session.character_name_for(check.player_id)
	var heading := Widgets.text(box, "%s is waiting to roll %s" % [who, check.skill_label], _palette, Widgets.FONT_BODY, _palette.warning)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	# The score, which is what a GM rules against. Read-only: the GM sets the
	# difficulty, never the character.
	var score_lbl := Widgets.muted_text(
		box,
		"Score %d / %d / %d   -   their own modifiers %+d" % [
			check.ordinary, check.good, check.amazing, check.player_step
		],
		_palette,
		Widgets.FONT_CAPTION
	)
	score_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	score_lbl.custom_minimum_size = Vector2(1, 0)

	if not check.reason.is_empty():
		var reason_lbl := Widgets.muted_text(box, check.reason, _palette, Widgets.FONT_CAPTION)
		reason_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		reason_lbl.custom_minimum_size = Vector2(1, 0)

	var actions := GridContainer.new()
	actions.columns = 3 if _is_wide() else 2
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	actions.add_theme_constant_override("v_separation", Widgets.GAP_ROW)
	box.add_child(actions)

	# The common answer is "just roll it", so it is one tap and not a dialog.
	var straight := _small_button("Ordinary", _on_rule_pressed.bind(check, 0))
	Widgets.apply_button_style(straight, _palette.surface, _palette.accent, 6)
	actions.add_child(straight)
	var set_steps := _small_button("Set steps...", _on_rule_with_steps_pressed.bind(check))
	Widgets.apply_button_style(set_steps, _palette.surface, _palette.border, 6)
	actions.add_child(set_steps)
	var refuse := _small_button("Refuse", _on_refuse_check_pressed.bind(check))
	Widgets.apply_button_style(refuse, _palette.surface, _palette.border, 6)
	refuse.add_theme_color_override("font_color", _palette.warning)
	actions.add_child(refuse)


func _render_shortcuts() -> void:
	if _shortcut_row == null:
		return
	_shortcut_row.columns = 3 if _is_wide() else 2
	for child in _shortcut_row.get_children():
		child.hide()
		child.queue_free()

	for entry in _session.most_checked(SHORTCUT_COUNT):
		var skill: Dictionary = _rules.get_skill_by_id(AlternityNum.as_int(entry.get("skill_id", -1), -1))
		if skill.is_empty():
			continue
		var button := _small_button(_rules.skill_label(skill), _on_shortcut_pressed.bind(skill))
		button.tooltip_text = "Called %d times at this table" % AlternityNum.as_int(entry.get("count", 0))
		_shortcut_row.add_child(button)


## One row per player: who they are, who they are playing, and their numbers.
##
## The GM's own seat is not listed. It carries no character and cannot be awarded
## points, so a row for it is a row of blanks.
func _render_roster() -> void:
	if _roster_list == null:
		return
	_roster_list.columns = 2 if _is_wide() else 1
	for child in _roster_list.get_children():
		child.hide()
		child.queue_free()

	var players := 0
	for seat in _session.seats:
		if bool(seat.get("is_gm", false)):
			continue
		_build_roster_card(seat)
		players += 1
	_roster_note.visible = players == 0


func _build_roster_card(seat: Dictionary) -> void:
	var player_id := String(seat.get("player_id", ""))
	var snapshot := _combat_snapshot(player_id)
	var has_character := CharacterSnapshot.is_usable(snapshot)
	var connected: bool = _host != null and _host.is_hosting() and _host.is_player_connected(player_id)
	var raw_char: Dictionary = CharacterSnapshot.character_of(snapshot) if has_character else {}
	var condition: String = String(_rules.combat.condition_of(raw_char)) if (has_character and _rules != null) else ""
	var is_critical: bool = condition in ["Dead", "Unconscious", "Dying"]
	var is_hurt: bool = is_critical or condition.begins_with("Hurt")

	var border_color: Color = _palette.warning if is_critical else (_palette.accent if connected else _palette.border)
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override(
		"panel",
		Widgets.flat_style(_palette.surface, border_color, 8)
	)
	_roster_list.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", Widgets.GAP_ROW)
	margin.add_child(box)

	var top := HBoxContainer.new()
	top.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_theme_constant_override("separation", Widgets.GAP_ROW)
	box.add_child(top)

	if has_character:
		var portrait := PortraitView.add_to(
			top,
			String(raw_char.get("portrait", "")),
			CharacterSnapshot.hero_name_of(snapshot),
			_palette,
			48
		)
		portrait.name = "RosterPortrait"

	# The hero's name is the button, so the affordance and the label are the same
	# thing. A card that is silently clickable is a card nobody clicks.
	var open_sheet := Button.new()
	open_sheet.text = CharacterSnapshot.hero_name_of(snapshot) if has_character else "No character yet"
	open_sheet.alignment = HORIZONTAL_ALIGNMENT_LEFT
	open_sheet.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	open_sheet.custom_minimum_size = Vector2(0, 38)
	open_sheet.disabled = not has_character
	open_sheet.tooltip_text = "Open this character's sheet"
	open_sheet.add_theme_font_size_override("font_size", Widgets.FONT_SECTION_TITLE)
	_allow_narrow(open_sheet)
	if has_character:
		open_sheet.pressed.connect(_on_open_sheet_pressed.bind(player_id))
	top.add_child(open_sheet)

	var ap := Label.new()
	ap.text = "%d AP" % _session.get_seat_ap(player_id)
	ap.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	ap.add_theme_color_override("font_color", _palette.accent)
	ap.add_theme_font_size_override("font_size", Widgets.FONT_SUBHEADING)
	ap.size_flags_horizontal = Control.SIZE_SHRINK_END
	top.add_child(ap)

	var sub_parts: Array = [String(seat.get("player_name", "Player"))]
	if has_character:
		var summary := _summary_of(snapshot)
		var lvl := AlternityNum.as_int(summary.get("achievement_level", snapshot.get("level", 1)), 1)
		var sp_name := String(_rules.get_species_by_id(AlternityNum.as_int(raw_char.get("species_id", 0))).get("name", "")) if _rules != null else ""
		var prof_name := String(_rules.get_profession_by_id(AlternityNum.as_int(raw_char.get("profession_id", 0))).get("name", "")) if _rules != null else ""
		var identity_bits: Array = ["Lv %d" % lvl]
		if not sp_name.is_empty():
			identity_bits.append(sp_name)
		if not prof_name.is_empty():
			identity_bits.append(prof_name)
		sub_parts.append(" ".join(identity_bits))
		sub_parts.append("updated %s" % CharacterSnapshot.freshness(snapshot))
	Widgets.muted_text(box, " · ".join(sub_parts), _palette, Widgets.FONT_CAPTION)

	var pills := HFlowContainer.new()
	pills.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pills.add_theme_constant_override("h_separation", 6)
	pills.add_theme_constant_override("v_separation", 4)
	box.add_child(pills)

	Widgets.pill(pills, "Online" if connected else "Offline", _palette, _palette.accent if connected else Color.TRANSPARENT)
	if has_character and not condition.is_empty():
		var dmg: Dictionary = raw_char.get("damage", {})
		var injured := (
			AlternityNum.as_int(dmg.get("stun", 0)) > 0
			or AlternityNum.as_int(dmg.get("wound", 0)) > 0
			or AlternityNum.as_int(dmg.get("mortal", 0)) > 0
			or AlternityNum.as_int(dmg.get("fatigue", 0)) > 0
		)
		var cond_label: String = "Injured" if (condition == "Unhurt" and injured) else condition
		var cond_tone: Color = _palette.warning if is_hurt else (_palette.text if injured else _palette.accent)
		Widgets.pill(pills, cond_label, _palette, cond_tone)
		for fx_name in CharacterSnapshot.active_fx_names(raw_char):
			Widgets.pill(pills, String(fx_name), _palette, _palette.accent)

	if has_character:
		_build_key_numbers(box, snapshot)
	else:
		Widgets.muted_text(
			box, "Waiting for them to choose a hero.", _palette, Widgets.FONT_CAPTION
		)

	var actions := GridContainer.new()
	actions.columns = 2
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	actions.add_theme_constant_override("v_separation", Widgets.GAP_ROW)
	box.add_child(actions)

	var award := _small_button("Award AP", _on_award_pressed.bind(player_id))
	award.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
	actions.add_child(award)
	var adjust := _small_button("Set AP", _on_set_ap_pressed.bind(player_id))
	adjust.tooltip_text = "Correct this seat's achievement point total"
	actions.add_child(adjust)
	var give_perk := _small_button("Give Perk", _on_grant_perk_flaw_pressed.bind(player_id, "perk"))
	give_perk.tooltip_text = "Grant a GM-given perk to this player's character (0 SP, ignores the 3-perk limit)"
	actions.add_child(give_perk)
	var give_flaw := _small_button("Give Flaw", _on_grant_perk_flaw_pressed.bind(player_id, "flaw"))
	give_flaw.tooltip_text = "Give a GM-given flaw to this player's character (0 bonus SP, ignores the 3-flaw limit)"
	actions.add_child(give_flaw)

	var quick_row := GridContainer.new()
	quick_row.columns = 3 if _is_wide() else 2
	quick_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	quick_row.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	quick_row.add_theme_constant_override("v_separation", Widgets.GAP_ROW)
	box.add_child(quick_row)

	var call_chk := _small_button("Call check", _on_call_check_for_player_pressed.bind(player_id))
	call_chk.tooltip_text = "Ask this player to roll a skill check"
	quick_row.add_child(call_chk)

	var attack_btn := _small_button("Attack", _on_attack_pressed.bind(player_id))
	attack_btn.disabled = not has_character
	attack_btn.tooltip_text = "Declare an attack against this character"
	quick_row.add_child(attack_btn)

	var whisper_btn := _small_button("Whisper", _on_whisper_pressed.bind(player_id))
	whisper_btn.tooltip_text = "Send a private message to this player"
	quick_row.add_child(whisper_btn)


## Durability, action check and last resorts -- what a GM asks a player for.
##
## Derived from the committed character through the rules engine, so this screen
## and the player's own sheet cannot disagree about a number.
func _build_key_numbers(parent: Container, snapshot: Dictionary) -> void:
	var summary := _summary_of(snapshot)
	if summary.is_empty():
		Widgets.muted_text(
			parent,
			"Sent by a version of the app this one cannot read.",
			_palette,
			Widgets.FONT_CAPTION
		)
		return

	var raw_char: Dictionary = CharacterSnapshot.character_of(snapshot)
	var damage: Dictionary = raw_char.get("damage", {})
	var temp_dur: Dictionary = raw_char.get("temporary_durability", {})
	var durability: Dictionary = summary.get("durability", {})
	var action: Dictionary = summary.get("action_check", {})
	var resorts: Dictionary = summary.get("last_resorts", {})

	var tracks := GridContainer.new()
	tracks.columns = 2
	tracks.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tracks.add_theme_constant_override("h_separation", Widgets.GAP_SECTION)
	tracks.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	parent.add_child(tracks)

	for spec in [
		["Stun", "stun", false],
		["Wound", "wound", false],
		["Mortal", "mortal", true],
		["Fatigue", "fatigue", false],
	]:
		var label_text := String(spec[0])
		var key := String(spec[1])
		var always_warn_nonzero := bool(spec[2])
		var marked := AlternityNum.as_int(damage.get(key, 0))
		var maximum := AlternityNum.as_int(durability.get(key, 0))
		var temp_max := AlternityNum.as_int(temp_dur.get("max_" + key, 0))
		var temp_used := AlternityNum.as_int(temp_dur.get(key, 0))
		var temp_left := maxi(0, temp_max - temp_used)
		var suffix := " (+%d)" % temp_left if temp_left > 0 else ""
		var warn := (marked > 0) if always_warn_nonzero else (maximum > 0 and marked * 2 >= maximum)
		Widgets.mini_bar(tracks, label_text, marked, maximum, _palette, warn, suffix)

	var fx_info := CharacterSnapshot.fx_energy_summary_of(raw_char, _rules)
	var fx_spendable := AlternityNum.as_int(fx_info.get("spendable", 0))
	if fx_spendable > 0:
		var fx_used := AlternityNum.as_int(fx_info.get("used", 0))
		Widgets.mini_bar(parent, "FX Energy", fx_used, fx_spendable, _palette, fx_used >= fx_spendable)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", Widgets.GAP_SECTION)
	grid.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	parent.add_child(grid)

	_metric(grid, "Action check", "%d/%d/%d %s" % [
		AlternityNum.as_int(action.get("ordinary", 0)),
		AlternityNum.as_int(action.get("good", 0)),
		AlternityNum.as_int(action.get("amazing", 0)),
		String(action.get("die", "")),
	])
	_metric(grid, "Last resorts", "%d of %d" % [
		AlternityNum.as_int(resorts.get("available", 0)),
		AlternityNum.as_int(resorts.get("max", 0)),
	])


func _metric(parent: Container, metric_name: String, value: String) -> void:
	var box := VBoxContainer.new()
	# Expanding is load-bearing. A GridContainer sizes a column to the widest
	# minimum among its children and only stretches it for a child that expands;
	# the wrapping labels inside report a 1px minimum, so without this the column
	# collapses and "Durability" comes out one letter per line.
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 0)
	parent.add_child(box)
	Widgets.muted_text(box, metric_name, _palette, Widgets.FONT_CAPTION)
	Widgets.text(box, value, _palette, Widgets.FONT_SUBHEADING)


## The rules-derived summary of a committed character, cached for this render.
func _summary_of(snapshot: Dictionary) -> Dictionary:
	var character := CharacterSnapshot.character_of(snapshot)
	# Different NPCs may deliberately share a name and a snapshot timestamp.
	var key := str(character.hash())
	if _summary_cache.has(key):
		return _summary_cache[key]
	var summary: Dictionary = _rules.summary(character) if not character.is_empty() else {}
	_summary_cache[key] = summary
	return summary


## Rebuild the chat recipient list from the current seats.
##
## Selection is preserved by player_id rather than by index: a seat removed above
## the chosen one would otherwise silently retarget a private line at somebody
## else.
func _render_chat_targets() -> void:
	if _chat_target == null:
		return
	var previous := ""
	if _chat_target.get_selected() >= 0:
		previous = String(_chat_target.get_item_metadata(_chat_target.get_selected()))

	_chat_target.clear()
	_chat_target.add_item("Everyone")
	_chat_target.set_item_metadata(0, "")
	var restore := 0
	var index := 1
	for seat in _session.seats:
		if bool(seat.get("is_gm", false)):
			continue
		var player_id := String(seat.get("player_id", ""))
		_chat_target.add_item("Only %s" % String(seat.get("player_name", "this seat")))
		_chat_target.set_item_metadata(index, player_id)
		if player_id == previous:
			restore = index
		index += 1
	_chat_target.select(restore)


func _render_feed() -> void:
	if _feed_list == null:
		return
	for child in _feed_list.get_children():
		child.hide()
		child.queue_free()

	var recent: Array = _session.recent_events(FEED_LENGTH)
	_feed_empty.visible = recent.is_empty()

	# Newest first: mid-session the GM cares about the last thing that happened,
	# and scrolling to the bottom of a year of play to find it is absurd.
	recent.reverse()
	for event in recent:
		var has_dice: bool = String(event.get("kind", "")) in [CampaignSession.EVENT_ROLL, CampaignSession.EVENT_ATTACK]
		var line_host: Container = _feed_list
		if has_dice:
			var entry_row := HBoxContainer.new()
			entry_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			entry_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
			_feed_list.add_child(entry_row)
			line_host = entry_row
		var row := Label.new()
		row.text = _describe_event(event)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.custom_minimum_size = Vector2(1, 0)
		row.add_theme_color_override("font_color", _palette.text)
		row.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
		line_host.add_child(row)
		if has_dice:
			var details := Widgets.flat_icon_button(
				preload("res://assets/dice-d20.svg"),
				_palette,
				Vector2(30, 30),
				"View dice rolled",
				true,
				5
			)
			details.pressed.connect(_open_roll_detail.bind(event))
			line_host.add_child(details)
	encounter_changed.emit()


## One line of log, readable without knowing the payload shape.
func _describe_event(event: Dictionary) -> String:
	var who := _player_name(String(event.get("player_id", "")))
	var payload: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
	var hero := String(payload.get("character_name", ""))
	if not hero.is_empty():
		who = hero
	return TableEventFormatter.format_gm(event, who, _player_name)


func _time_of(unix: int) -> String:
	return TableEventFormatter.format_time(unix)


func _player_name(player_id: String) -> String:
	if _fight != null and _fight.has_combatant(player_id):
		var c := _fight.combatant(player_id)
		if String(c.get("kind", "")) == ActionRound.KIND_COMPANION:
			return String(c.get("name", player_id))
	return _session.character_name_for(player_id)


func _small_button(label: String, handler: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0, 36)
	_allow_narrow(button)
	button.pressed.connect(handler)
	return button


## Let a button be narrower than its own text.
##
## A Button reports its full text width as its minimum, so a row of them pushes
## its container past the screen and the last one is simply unreachable -- the
## page column has horizontal scrolling disabled. Skill names are the worst of
## it: "Armor Operation - Combat armor" is wider than a phone on its own, and
## the shortcut row holds six of them.
func _allow_narrow(button: Button) -> void:
	button.clip_text = true
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS


# --- Checks ----------------------------------------------------------------

func _on_check_requested(_player_id: String, data: Dictionary) -> void:
	var check := SkillCheck.from_dict(data)
	_session.queue_check_request(check.to_dict())
	var exists := false
	for pending in _pending_checks:
		if (pending as SkillCheck).check_id == check.check_id:
			exists = true
			break
	if not exists:
		_pending_checks.append(check)
	_store.save(_session)
	_render_checks()
	_render_status()


func _drop_pending(check: SkillCheck) -> void:
	for i in _pending_checks.size():
		if (_pending_checks[i] as SkillCheck).check_id == check.check_id:
			_pending_checks.remove_at(i)
			return


func _on_rule_pressed(check: SkillCheck, step: int, reason: String = "", context_updates: Dictionary = {}) -> void:
	check.rule(step, reason, context_updates)
	_drop_pending(check)
	_session.resolve_check_request(check.check_id)
	_session.queue_called_check(check.to_dict(), check.player_id)
	# Ruling on a skill is the GM deciding it matters right now, which is what
	# the shortcuts are trying to predict.
	_note_check_skill(check.skill_id)
	if _host != null:
		_host.send_ruling(check.to_dict(), check.player_id)
	_store.save(_session)
	_render_checks()
	_render_status()
	_render_shortcuts()


func _on_rule_with_steps_pressed(check: SkillCheck) -> void:
	if _router == null:
		return
	var props := {
		"palette": _palette,
		"rules": _rules,
		"check": check.to_dict(),
		"title": "How hard is it?",
		"confirm_text": "Send",
	}
	if check.skill_id == AlternityRulesTrack.SKILL_TRACK and _session != null and _rules != null:
		var snap := _session.committed_character(check.player_id)
		var hero_char := CharacterSnapshot.character_of(snap)
		if not hero_char.is_empty():
			props["hero_terrains"] = _rules.track.terrains_of(hero_char)
	var chosen = await _router.push(CHECK_STEP_ROUTE, props)
	if not is_instance_valid(self) or typeof(chosen) != TYPE_DICTIONARY:
		return
	var updates = chosen.get("context_updates", {})
	_on_rule_pressed(
		check,
		AlternityNum.as_int(chosen.get("step", 0)),
		String(chosen.get("reason", "")),
		updates if typeof(updates) == TYPE_DICTIONARY else {}
	)


func _on_refuse_check_pressed(check: SkillCheck) -> void:
	check.cancel("The GM says no.")
	_drop_pending(check)
	_session.resolve_check_request(check.check_id)
	if _host != null:
		_host.send_ruling(check.to_dict(), check.player_id)
	_store.save(_session)
	_render_checks()
	_render_status()


## Call for a check on a skill from the shortcut row.
func _on_shortcut_pressed(skill: Dictionary) -> void:
	await _call_check_for(skill)


## Call for a check, choosing the skill from the catalogue.
##
## A skill rather than a typed name, because the player's device has to look the
## skill up to know what their hero brings to it. A string cannot be looked up,
## and every modifier the character carried was silently dropped when this was a
## text box.
func _campaign_filter_character() -> Dictionary:
	return {
		"optional_rules": _session.get_campaign_optional_rules(),
		"supplements": _session.get_campaign_supplements(),
	}


func _on_call_check_pressed() -> void:
	if _router == null:
		return
	var skill = await _router.push(SKILL_PICK_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"filter_character": _campaign_filter_character(),
		"include_fx": true,
		"fx_catalog": true,
		"title": "What should they roll?",
		"shortcuts": _session.most_checked(SHORTCUT_COUNT),
	})
	if not is_instance_valid(self) or typeof(skill) != TYPE_DICTIONARY or skill.is_empty():
		return
	await _call_check_for(skill)


func _on_call_check_for_player_pressed(player_id: String) -> void:
	if _router == null:
		return
	var hero_char: Dictionary = CharacterSnapshot.character_of(_combat_snapshot(player_id))
	var skill = await _router.push(SKILL_PICK_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"character": hero_char,
		"filter_character": _campaign_filter_character(),
		"include_fx": true,
		"fx_catalog": true,
		"title": "What should %s roll?" % _player_name(player_id),
		"shortcuts": _session.most_checked(SHORTCUT_COUNT),
	})
	if not is_instance_valid(self) or typeof(skill) != TYPE_DICTIONARY or skill.is_empty():
		return
	await _call_check_for(skill, player_id)


func _on_whisper_pressed(player_id: String) -> void:
	if _chat_target == null:
		return
	for i in _chat_target.item_count:
		if String(_chat_target.get_item_metadata(i)) == player_id:
			_chat_target.select(i)
			break
	focus_chat()


func _call_check_for(skill: Dictionary, default_recipient: String = "") -> void:
	var skill_id := AlternityNum.as_int(skill.get("id", -1), -1)
	var recipients: Array = []
	for seat in _session.seats:
		if not bool(seat.get("is_gm", false)):
			var id := String(seat.get("player_id", ""))
			recipients.append({"id": id, "name": _session.character_name_for(id)})
	# Avoid Object.call's inherited name so the check stays strongly inferred.
	var fx_name := String(skill.get("name", "")) if _rules.is_fx_skill(skill) else ""
	var check_call := SkillCheck.call_for(_rules.skill_label(skill), 0, "", skill_id, fx_name)

	var call_props := {
		"palette": _palette,
		"rules": _rules,
		"check": check_call.to_dict(),
		"title": "How hard is it?",
		"confirm_text": "Request check",
		"recipients": recipients,
		"default_recipient": default_recipient,
	}
	if skill_id == AlternityRulesTrack.SKILL_TRACK and not default_recipient.is_empty() and _session != null and _rules != null:
		var snap := _session.committed_character(default_recipient)
		var hero_char := CharacterSnapshot.character_of(snap)
		if not hero_char.is_empty():
			call_props["hero_terrains"] = _rules.track.terrains_of(hero_char)
	var chosen = await _router.push(CHECK_STEP_ROUTE, call_props)
	if not is_instance_valid(self) or typeof(chosen) != TYPE_DICTIONARY:
		return

	check_call.gm_step = clampi(AlternityNum.as_int(chosen.get("step", 0)), SkillCheck.MIN_STEP, SkillCheck.MAX_STEP)
	check_call.reason = String(chosen.get("reason", ""))
	var call_updates = chosen.get("context_updates", {})
	if typeof(call_updates) == TYPE_DICTIONARY:
		for k in call_updates:
			check_call.check_context[k] = call_updates[k]
	var recipient := String(chosen.get("target_player_id", ""))
	if _host != null:
		# Empty recipient means the whole table.
		_host.send_ruling(check_call.to_dict(), recipient, true)
	_session.queue_called_check(check_call.to_dict(), recipient)

	_note_check_skill(skill_id)
	# Logged because it is something the GM did, and it stands whether or not
	# anybody answers it. A player's own request is not logged: if they roll, the
	# roll carries the check, and if they change their mind nothing happened.
	var call_payload := check_call.to_dict()
	call_payload["target_name"] = "Everyone" if recipient.is_empty() else _session.character_name_for(recipient)
	_session.append_event(CampaignSession.EVENT_CHECK, "", call_payload)
	_broadcast_recent()
	_store.save(_session)
	_render_feed()
	_render_shortcuts()


func _note_check_skill(skill_id: int) -> void:
	if skill_id < 0 or _session == null:
		return
	_session.note_check(skill_id)


# --- The roster ------------------------------------------------------------

func _on_open_sheet_pressed(player_id: String) -> void:
	if _router == null:
		return
	var seat := _session.seat_for(player_id)
	var result = await _router.push(CHARACTER_VIEW_ROUTE, {
		"palette": _palette,
		"rules": _rules,
		"snapshot": _combat_snapshot(player_id),
		"player": String(seat.get("player_name", "")),
	})
	if not is_instance_valid(self) or typeof(result) != TYPE_DICTIONARY:
		return
	if bool(result.get("damage_changed", false)):
		_apply_damage_change(
			player_id,
			result.get("damage", {}) if typeof(result.get("damage")) == TYPE_DICTIONARY else {},
			result.get("temporary_durability", {}) if typeof(result.get("temporary_durability")) == TYPE_DICTIONARY else {},
			"gm",
			result.get("before_damage", {}) if typeof(result.get("before_damage")) == TYPE_DICTIONARY else {},
			result.get("before_temp", {}) if typeof(result.get("before_temp")) == TYPE_DICTIONARY else {}
		)
	if bool(result.get("fx_energy_changed", false)):
		_apply_fx_energy_change(
			player_id,
			AlternityNum.as_int(result.get("fx_energy_used", 0)),
			"gm",
			AlternityNum.as_int(result.get("before_fx_energy_used", -1), -1)
		)


func _on_award_pressed(player_id: String) -> void:
	if _router == null:
		return
	var seat := _session.seat_for(player_id)
	var result = await _router.push(AP_AWARD_ROUTE, {
		"palette": _palette,
		"title": "Award %s" % String(seat.get("player_name", "this seat")),
		"amount": 1,
	})
	if not is_instance_valid(self) or typeof(result) != TYPE_DICTIONARY:
		return

	var amount := AlternityNum.as_int(result.get("amount", 0))
	if amount <= 0:
		return
	_session.award_ap(player_id, amount, String(result.get("reason", CampaignSession.AP_REASON_COMPLETION)))
	_store.save(_session)
	_broadcast_recent()
	refresh()


## Award the whole party at once.
##
## Only the reasons that mean something collectively are offered. Roleplaying and
## heroism are things one person did, and awarding them table-wide says the
## opposite of what they mean.
func _on_table_award_pressed() -> void:
	if _router == null:
		return
	var result = await _router.push(AP_AWARD_ROUTE, {
		"palette": _palette,
		"title": "Award the whole party",
		"message": "For finishing an adventure. Roleplaying and heroism go to one player.",
		"amount": 1,
		"reasons": CampaignSession.AP_TABLE_REASONS,
	})
	if not is_instance_valid(self) or typeof(result) != TYPE_DICTIONARY:
		return

	var amount := AlternityNum.as_int(result.get("amount", 0))
	if amount <= 0:
		return
	var awarded := _session.award_table_ap(amount, String(result.get("reason", CampaignSession.AP_REASON_COMPLETION)))
	_store.save(_session)
	if _host != null:
		_host.broadcast_events(awarded)
	refresh()


func _on_set_ap_pressed(player_id: String) -> void:
	if _router == null:
		return
	var seat := _session.seat_for(player_id)
	var result = await _router.push(AP_AWARD_ROUTE, {
		"palette": _palette,
		"mode": "set",
		"title": "Set %s's total" % String(seat.get("player_name", "seat")),
		"message": "Replaces the running total rather than adding to it.",
		"amount": _session.get_seat_ap(player_id),
		"maximum": 999,
	})
	if not is_instance_valid(self) or typeof(result) != TYPE_DICTIONARY:
		return

	_session.set_seat_ap(player_id, AlternityNum.as_int(result.get("amount", 0)))
	_store.save(_session)
	_broadcast_recent()
	refresh()


func _on_grant_perk_flaw_pressed(player_id: String, kind: String) -> void:
	if _router == null or _rules == null or _session == null:
		return
	var is_perk := kind == "perk"
	var seat := _session.seat_for(player_id)
	if seat.is_empty():
		return

	var snapshot := _combat_snapshot(player_id)
	var filter_char: Dictionary = CharacterSnapshot.character_of(snapshot)
	if filter_char.is_empty():
		filter_char = {
			"optional_rules": _session.get_campaign_optional_rules(),
			"supplements": _session.get_campaign_supplements(),
		}
	var entries: Array = PERKS_FLAWS_TAB_SCRIPT.build_catalog_entries(_rules, filter_char, kind)
	var entries_by_id: Dictionary = {}
	for entry in entries:
		entries_by_id[String(entry.get("id", ""))] = entry

	var target_name := _player_name(player_id)
	var chosen = await _router.push(CATALOG_ROUTE, {
		"palette": _palette,
		"title": ("Give Perk to %s" if is_perk else "Give Flaw to %s") % target_name,
		"entries": entries,
		"budget_fn": func(selected_ids: Array) -> String:
			if is_perk:
				return "GM-given perk (0 SP, ignores the 3-perk limit)  -  %d selected" % selected_ids.size()
			return "GM-given flaw (0 bonus SP, ignores the 3-flaw limit)  -  %d selected" % selected_ids.size(),
	})
	if not is_instance_valid(self) or typeof(chosen) != TYPE_ARRAY or chosen.is_empty():
		return

	# Deduplicate by option_id if multiple tiers of one graded perk/flaw were picked.
	var ordered_ids: Array = []
	var picked_by_option: Dictionary = {}
	for entry_id in chosen:
		var raw_id := String(entry_id)
		var parts := raw_id.split(PERKS_FLAWS_TAB_SCRIPT.TIER_SEPARATOR)
		var option_id := parts[0]
		var value := AlternityNum.as_int(parts[1]) if parts.size() > 1 else 0
		if option_id.is_empty() or value <= 0:
			continue
		var catalog_entry: Dictionary = entries_by_id.get(raw_id, {})
		var display_name := String(catalog_entry.get("name", option_id))
		if not picked_by_option.has(option_id):
			ordered_ids.append(option_id)
		picked_by_option[option_id] = {
			"option_id": option_id,
			"option_name": display_name,
			"value": value,
		}

	if ordered_ids.is_empty():
		return

	var granted_events: Array = []
	for option_id in ordered_ids:
		var item: Dictionary = picked_by_option[option_id]
		granted_events.append(_session.grant_perk_or_flaw(
			player_id,
			kind,
			String(item["option_id"]),
			String(item["option_name"]),
			AlternityNum.as_int(item["value"])
		))
	_store.save(_session)
	if _host != null:
		_host.broadcast_events(granted_events)
	refresh()


## Push whatever the GM just appended out to the table.
##
## An award is an event like any other, and the player's device applies it to
## their committed character. Without this the ledger and the player's sheet
## would only agree the next time they reconnected.
func _broadcast_recent() -> void:
	if _host != null:
		_host.broadcast_recent()


# --- Chat ------------------------------------------------------------------

func _send_chat() -> void:
	var text := _chat_field.text.strip_edges()
	if text.is_empty() or _session == null:
		return

	var to := ""
	if _chat_target.get_selected() >= 0:
		to = String(_chat_target.get_item_metadata(_chat_target.get_selected()))

	if _host != null:
		_host.send_chat(text, to)
	_chat_field.text = ""
	_render_feed()


## Put the cursor in the message box.
##
## Bound to an input action rather than to a raw key: the project has an Input
## Map, and reaching past it for a keycode is how a shortcut becomes unrebindable.
func focus_chat() -> void:
	if _chat_field != null:
		_chat_field.grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"table_chat"):
		focus_chat()
		get_viewport().set_input_as_handled()


# --- Settings --------------------------------------------------------------

func _on_settings_pressed() -> void:
	if _router == null:
		return
	var connected: Array = _host.connected_players() if _host != null else []
	var answer = await _router.push(TABLE_SETTINGS_ROUTE, {
		"palette": _palette,
		"session": _session,
		"hosting": is_hosting(),
		"connected": connected,
		"addresses": GmHostSession.local_addresses(),
		"router": _router,
	})
	if not is_instance_valid(self) or typeof(answer) != TYPE_DICTIONARY:
		return

	match String(answer.get("action", "")):
		"optional_rules":
			var edits = await _router.push(preload("res://scenes/ui/routes/optional_rules_route.tscn"), {
				"palette": _palette, "rules": _rules, "table_settings": true,
				"character": {
					"optional_rules": _session.get_campaign_optional_rules(),
					"supplements": _session.get_campaign_supplements(),
				}})
			if not is_instance_valid(self) or not edits is Dictionary:
				return
			for rule_id in edits.get("rules", {}):
				_session.set_campaign_optional_rule(String(rule_id), bool(edits["rules"][rule_id]))
			for supp_id in edits.get("supplements", {}):
				_session.set_campaign_supplement(String(supp_id), bool(edits["supplements"][supp_id]))
			if _host != null:
				_host.sync_npc_campaign_rules()
			_store.save(_session)
			if _host != null:
				_host.send_roster()
		"toggle_hosting":
			_toggle_hosting()
		"remove_seat":
			_session.remove_seat(String(answer.get("player_id", "")))
			_store.save(_session)
			refresh()
		"leave":
			_stop_hosting()
			_store.save(_session)
			closed.emit()


# --- Hosting ---------------------------------------------------------------

func _toggle_hosting() -> void:
	if _host == null:
		return
	if _host.is_hosting():
		_stop_hosting()
		refresh()
		return

	var initial_round: Dictionary = _fight.to_dict() if _fight != null else {}
	if _host.start_hosting(EnetTransport.DEFAULT_PORT, initial_round) != OK:
		# The reason is already on screen, put there by _on_transport_error.
		refresh()
		return

	set_process(true)
	refresh()


func _stop_hosting() -> void:
	if _host != null:
		_host.stop_hosting()
	set_process(false)


## Whether the table is open, for the shell and for tests.
func is_hosting() -> bool:
	return _host != null and _host.is_hosting()


func transport() -> EnetTransport:
	return _host.transport() if _host != null else null


## Poll the table.
##
## Both sockets take their packets here rather than off a frame signal, so
## tearing this screen down stops the network with it and cannot leave a socket
## pumping into a freed screen.
func _process(delta: float) -> void:
	if not is_hosting():
		return
	_host.poll()

	_presence_clock += delta
	if _presence_clock >= PRESENCE_INTERVAL:
		_presence_clock = 0.0
		_render_status()


func _on_player_connected(_player_id: String, is_reconnect: bool) -> void:
	if not is_reconnect:
		_summary_cache.clear()
	refresh()


func _on_player_disconnected(_player_id: String) -> void:
	refresh()


func _on_host_event_processed(_event: Dictionary, roster_dirty: bool) -> void:
	if roster_dirty:
		_render_roster()
	_render_feed()
	_render_status()


func _on_character_received(player_id: String, snapshot: Dictionary) -> void:
	_summary_cache.clear()
	if _fight != null and _fight.has_combatant(player_id):
		var raw_char: Dictionary = CharacterSnapshot.character_of(snapshot)
		if _rules != null and (_rules.combat.is_dead(raw_char) or _rules.combat.is_dying(raw_char) or _rules.combat.is_knocked_out(raw_char)):
			_fight.knock_out(player_id, _rules.combat.condition_of(raw_char))
			_publish_round()
	_render_roster()
	_render_npcs()


func _on_transport_error(message: String) -> void:
	if _status == null:
		return
	_status.text = message
	_status.add_theme_color_override("font_color", _palette.warning)


func _exit_tree() -> void:
	# Leaving the screen closes the table and severs transport signals so
	# nothing outlives this screen or leaks a RefCounted cycle.
	if _host != null:
		_host.dispose()
	set_process(false)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED and _roster_list != null and _session != null:
		var want_roster_cols := 2 if _is_wide() else 1
		if _roster_list.columns != want_roster_cols:
			_render_roster()
			_render_shortcuts()


# --- Campaign-owned NPCs ---------------------------------------------------

func _combat_snapshot(id: String) -> Dictionary:
	if _session.npcs.has(id):
		return CharacterSnapshot.of_doc(CharacterDoc.from_dict(_rules, _session.npcs[id]))
	return _session.committed_character(id)


func _build_npcs(parent: Container) -> void:
	var section := Widgets.section(parent, "GM characters / NPCs", _palette)
	var actions := GridContainer.new()
	actions.columns = 2 if _is_wide() else 1
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	actions.add_theme_constant_override("v_separation", Widgets.GAP_ROW)
	section.add_child(actions)

	var add_btn := _small_button("Add NPC", _add_npc)
	add_btn.name = "AddNpcButton"
	actions.add_child(add_btn)

	var load_btn := _small_button("Load from characters", _load_npc_from_characters)
	load_btn.name = "LoadNpcFromCharactersButton"
	load_btn.tooltip_text = "Copy one or more characters from your local character list into this campaign as NPCs"
	actions.add_child(load_btn)

	_npc_list = VBoxContainer.new()
	_npc_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_npc_list.add_theme_constant_override("separation", Widgets.GAP_ROW)
	section.add_child(_npc_list)


func _render_npcs() -> void:
	if _npc_list == null:
		return
	for child in _npc_list.get_children():
		child.hide()
		child.queue_free()
	for id in _session.npcs:
		var npc_id := String(id)
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface_soft, _palette.border, 8, true))
		_npc_list.add_child(card)

		var margin := MarginContainer.new()
		for side in ["left", "right", "top", "bottom"]:
			margin.add_theme_constant_override("margin_" + side, 8)
		card.add_child(margin)

		var row := VBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
		margin.add_child(row)

		var npc_name := String(_session.npcs[npc_id].get("hero_name", "NPC"))
		var head := HBoxContainer.new()
		head.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		head.add_theme_constant_override("separation", Widgets.GAP_ROW)
		row.add_child(head)
		PortraitView.add_to(head, String(_session.npcs[npc_id].get("portrait", "")), npc_name, _palette, 48)
		var open := _small_button(npc_name + " - sheet / checks", _open_npc.bind(npc_id))
		open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		open.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		head.add_child(open)

		var btn_row := HFlowContainer.new()
		btn_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn_row.add_theme_constant_override("h_separation", Widgets.GAP_TIGHT)
		btn_row.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
		row.add_child(btn_row)

		var attack_with := _small_button("Attack with NPC", _on_attack_with_pressed.bind(npc_id))
		attack_with.name = "NpcListAttackWith_" + npc_id
		attack_with.custom_minimum_size = Vector2(120, 34)
		attack_with.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface, _palette.accent, 6))
		attack_with.add_theme_color_override("font_color", _palette.accent)
		btn_row.add_child(attack_with)

		var attack_target := _small_button("Attack this NPC", _on_attack_pressed.bind(npc_id))
		attack_target.custom_minimum_size = Vector2(120, 34)
		btn_row.add_child(attack_target)

		if _fight != null and _fight.combatant(npc_id).is_empty():
			var join_btn := _small_button("Join combat", _join_npc.bind(npc_id))
			join_btn.custom_minimum_size = Vector2(100, 34)
			btn_row.add_child(join_btn)

		var remove := _small_button("Remove", _remove_npc.bind(npc_id))
		remove.custom_minimum_size = Vector2(80, 34)
		remove.disabled = _fight != null and not _fight.combatant(npc_id).is_empty()
		btn_row.add_child(remove)

		# Known to players toggle + editable player-facing info
		var is_known := _session.is_npc_known(npc_id)
		var known_row := HBoxContainer.new()
		known_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		known_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
		row.add_child(known_row)

		var known_toggle := Widgets.toggle_row(known_row, "Known to players", is_known, _palette, false, true)
		known_toggle.name = "KnownNpcToggle_" + npc_id
		known_toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		known_toggle.toggled.connect(func(pressed: bool): _on_toggle_npc_known(npc_id, pressed, known_toggle))

		if is_known:
			var edit_note := _small_button("Edit info", _edit_npc_public_notes.bind(npc_id))
			edit_note.name = "EditKnownNpcButton_" + npc_id
			edit_note.clip_text = false
			edit_note.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
			edit_note.custom_minimum_size = Vector2(0, 34)
			edit_note.size_flags_horizontal = Control.SIZE_SHRINK_END
			Widgets.apply_button_style(edit_note, _palette.surface, _palette.border, 6)
			known_row.add_child(edit_note)

			var notes := _session.npc_public_notes(npc_id)
			var note_preview := Widgets.muted_text(
				row,
				"Player info: %s" % (notes if not notes.is_empty() else "(No notes yet — tap Edit player info to add)"),
				_palette,
				Widgets.FONT_CAPTION
			)
			note_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			note_preview.custom_minimum_size = Vector2(1, 0)


func _on_toggle_npc_known(npc_id: String, known: bool, toggle: CheckBox = null) -> void:
	if _session == null or not _session.npcs.has(npc_id):
		return
	if known:
		if _router != null:
			var npc_char: Dictionary = _session.npcs[npc_id]
			var note = await _router.push(KNOWN_NPC_NOTE_ROUTE, {
				"palette": _palette,
				"npc_name": String(npc_char.get("hero_name", "NPC")),
				"portrait": String(npc_char.get("portrait", "")),
				"text": _session.npc_public_notes(npc_id),
				"confirm_text": "Share with players",
			})
			if not is_instance_valid(self):
				return
			if note == null:
				if toggle != null and is_instance_valid(toggle):
					toggle.set_pressed_no_signal(false)
				return
			_session.set_npc_public_notes(npc_id, String(note))
		_session.set_npc_known(npc_id, true)
	else:
		_session.set_npc_known(npc_id, false)
	_store.save(_session)
	if _host != null and _host.is_hosting():
		_host.send_roster()
	refresh()


func _edit_npc_public_notes(npc_id: String) -> void:
	if _router == null or _session == null or not _session.npcs.has(npc_id):
		return
	var npc_char: Dictionary = _session.npcs[npc_id]
	var note = await _router.push(KNOWN_NPC_NOTE_ROUTE, {
		"palette": _palette,
		"npc_name": String(npc_char.get("hero_name", "NPC")),
		"portrait": String(npc_char.get("portrait", "")),
		"text": _session.npc_public_notes(npc_id),
		"confirm_text": "Save info",
	})
	if not is_instance_valid(self) or note == null:
		return
	_session.set_npc_public_notes(npc_id, String(note))
	_store.save(_session)
	if _host != null and _host.is_hosting():
		_host.send_roster()
	refresh()


func _add_npc() -> void:
	var doc := CharacterDoc.new(_rules)
	doc.apply([CharacterDoc.META, CharacterDoc.OPTIONAL_RULES, CharacterDoc.SUPPLEMENTS], func(c):
		c["hero_name"] = "New NPC"
		c["optional_rules"].merge(_session.get_campaign_optional_rules(), true)
		var table_supps := _session.get_campaign_supplements()
		for supp_id in table_supps:
			_rules.set_supplement(c, String(supp_id), bool(table_supps[supp_id])))
	var id := _session.add_npc(doc.to_dict())
	_store.save(_session)
	await _open_npc(id)


func _load_npc_from_characters() -> void:
	if _router == null or _characters == null or _session == null:
		return
	var saved: Array = _characters.list()
	if saved.is_empty():
		await _router.push(preload("res://scenes/ui/routes/confirm_route.tscn"), {
			"palette": _palette,
			"title": "No saved characters",
			"message": "There are no characters in your local character list yet. Create one from Heroes first, or use Add NPC to build a blank NPC here.",
			"confirm_text": "OK",
			"cancel_text": "Close",
		})
		return

	var entries: Array = []
	for record in saved:
		var file_name := String(record.get("file_name", ""))
		if file_name.is_empty():
			continue
		var hero_name := String(record.get("hero_name", "Unnamed"))
		var level := AlternityNum.as_int(record.get("level", 1), 1)
		var details: Array = []
		if _rules != null:
			var sp_name := String(_rules.get_species_by_id(AlternityNum.as_int(record.get("species_id", 0))).get("name", ""))
			var prof_name := String(_rules.get_profession_by_id(AlternityNum.as_int(record.get("profession_id", 0))).get("name", ""))
			if not sp_name.is_empty():
				details.append(sp_name)
			if not prof_name.is_empty():
				details.append(prof_name)
		entries.append({
			"id": file_name,
			"name": hero_name,
			"summary": " · ".join(details),
			"meta": "Lv %d" % level,
		})

	var chosen = await _router.push(CATALOG_ROUTE, {
		"palette": _palette,
		"title": "Load NPC from characters",
		"entries": entries,
		"budget_fn": func(selected_ids: Array) -> String:
			return "Copy local characters into this campaign as NPCs  -  %d selected" % selected_ids.size(),
	})
	if not is_instance_valid(self) or typeof(chosen) != TYPE_ARRAY or chosen.is_empty():
		return

	var table_rules := _session.get_campaign_optional_rules()
	var table_supps := _session.get_campaign_supplements()
	var added_count := 0
	for item in chosen:
		var file_name := String(item)
		var loaded: CharacterDoc = _characters.load_doc(file_name)
		if loaded == null:
			continue
		loaded.apply([CharacterDoc.OPTIONAL_RULES, CharacterDoc.SUPPLEMENTS], func(c):
			c["optional_rules"].merge(table_rules, true)
			for supp_id in table_supps:
				_rules.set_supplement(c, String(supp_id), bool(table_supps[supp_id]))
			c.erase("combat_character_key"))
		_session.add_npc(loaded.to_dict())
		added_count += 1

	if added_count > 0:
		_store.save(_session)
		refresh()


func _open_npc(id: String) -> void:
	await _router.push(preload("res://scenes/ui/routes/npc_sheet_route.tscn"), {
		"session": _session, "store": _store, "npc_id": id, "host": _host,
		"rules": _rules, "router": _router, "palette": _palette, "transport": transport(),
	})
	if is_instance_valid(self):
		if _session != null and _session.is_npc_known(id) and _host != null and _host.is_hosting():
			_host.send_roster()
		refresh()


func _join_npc(id: String) -> void:
	if _fight == null or not _session.npcs.has(id):
		return
	var doc := CharacterDoc.from_dict(_rules, _session.npcs[id])
	var score: Dictionary = _rules.action_check(doc.raw())
	_fight.add_combatant(id, doc.get_hero_name(), AlternityNum.as_int(score.get("actions", 1), 1), ActionRound.KIND_NPC)
	_fight.combatant(id)["portrait"] = String(doc.raw().get("portrait", ""))
	_publish_round()


func _remove_npc(id: String) -> void:
	var answer = await _router.push(preload("res://scenes/ui/routes/confirm_route.tscn"), {
		"palette": _palette, "title": "Remove NPC", "message": "Remove this NPC from the campaign? Recorded rolls remain in the log.",
		"confirm_text": "Remove",
	})
	if not is_instance_valid(self) or answer != true:
		return
	if _fight != null and not _fight.combatant(id).is_empty():
		return
	_session.remove_npc(id)
	_store.save(_session)
	if _host != null and _host.is_hosting():
		_host.send_roster()
	refresh()


func _open_roll_detail(event: Dictionary) -> void:
	await _router.push(preload("res://scenes/ui/routes/roll_detail_route.tscn"), {
		"palette": _palette, "event": event, "summary": _describe_event(event),
	})


func _resolve_npc_attack(attack: CombatAttack) -> void:
	var id := attack.target_player_id
	var doc := CharacterDoc.from_dict(_rules, _session.npcs[id])
	var local := TableSession.new(null, null, null, _rules)
	local.doc = doc
	var runner := CheckRunner.new(_rules, _router, _palette)
	var res := await AttackResolutionRunner.resolve(attack, doc, local, _rules, runner)
	local.leave()
	if not is_instance_valid(self) or not bool(res.get("completed", false)):
		return
	var absorbed := AlternityNum.as_int(res.get("absorbed", 0))
	var down := bool(res.get("down", false))
	var outcome: Dictionary = res.get("outcome", {})
	if _fight != null and _fight.state == ActionRound.STATE_ACTIVE:
		_session.stage_npc_attack({
			"npc_id": id,
			"attack": attack.to_dict(),
			"absorbed": absorbed,
			"down": down,
			"outcome": outcome,
		})
		_session.append_attack(id, attack.to_dict())
		_store.save(_session)
		_broadcast_recent()
		refresh()
		return

	_session.npcs[id] = doc.to_dict()
	_session.append_attack(id, attack.to_dict())
	_store.save(_session)
	_broadcast_recent()
	if _fight != null and bool(attack.result.get("knocked_out", false)):
		_fight.knock_out(id, String(attack.result.get("condition", "knocked out")))
		_publish_round()
	refresh()


func _commit_staged_npc_attacks(persist: bool = true) -> void:
	if _session == null:
		return
	var knockouts := _session.commit_staged_npc_attacks(_rules)
	for ko in knockouts:
		if _fight != null:
			_fight.knock_out(String(ko.get("npc_id", "")), String(ko.get("condition", "knocked out")))
	if persist:
		_store.save(_session)
		_broadcast_recent()
