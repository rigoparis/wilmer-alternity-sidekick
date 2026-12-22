extends RouteScene
## Encounter presentation owns no campaign state. The roster can sit alongside
## a future map without changing who owns rounds, rolls or character documents.
var _controller: Node
var _palette: ThemePalette
var _body: VBoxContainer
var _queued := false

func title() -> String:
	return "Encounter"

func preferred_presentation() -> int:
	return UiRouter.Presentation.PAGE

func configure(props: Dictionary) -> void:
	_controller = props.get("controller")
	_palette = props.get("palette", ThemePalette.new())
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8, true))
	add_child(panel)
	var page_margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		page_margin.add_theme_constant_override("margin_" + side, 16)
	panel.add_child(page_margin)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 16)
	page_margin.add_child(column)
	var back := Button.new()
	back.text = "Back to table"
	back.custom_minimum_size.y = 42
	back.pressed.connect(func(): close())
	column.add_child(back)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	var content_margin := MarginContainer.new()
	content_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	content_margin.add_theme_constant_override("margin_right", 8)
	content_margin.add_theme_constant_override("margin_bottom", 8)
	scroll.add_child(content_margin)
	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 20)
	content_margin.add_child(_body)
	if is_instance_valid(_controller):
		_controller.connect("encounter_changed", _request_render)
	_render()

func _ready() -> void:
	get_viewport().size_changed.connect(_request_render)
	_request_render()

func _request_render() -> void:
	if not _queued:
		_queued = true
		_render.call_deferred()

func _render() -> void:
	_queued = false
	if is_closed() or not is_instance_valid(_controller):
		return
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	var fight: ActionRound = _controller.encounter_round()
	if fight == null:
		_label(_body, "The encounter has ended.", Widgets.FONT_SECTION_TITLE)
		return
	var heading := VBoxContainer.new()
	heading.add_theme_constant_override("separation", 8)
	_body.add_child(heading)
	_label(heading, fight.describe(), Widgets.FONT_SECTION_TITLE, true)
	if fight.state == ActionRound.STATE_ROLLING:
		_label(heading, "%d of %d ready" % [fight.combatants.size() - fight.awaiting_checks().size(), fight.combatants.size()])
	elif fight.state == ActionRound.STATE_ACTIVE:
		_build_phase_strip(heading, fight)
	else:
		_label(heading, "Round %d complete" % fight.number, Widgets.FONT_CAPTION)
	if fight.state == ActionRound.STATE_ACTIVE and _controller.has_method("encounter_turn_controls"):
		var current := fight.current_actor()
		if not current.is_empty():
			var turn_box := Widgets.section(_body, "Current turn", _palette)
			turn_box.add_theme_constant_override("separation", 10)
			_controller.encounter_turn_controls(turn_box)
	if _controller.has_method("encounter_checks_controls"):
		var checks_box := Widgets.section(_body, "Checks", _palette)
		checks_box.name = "EncounterChecksSection"
		checks_box.add_theme_constant_override("separation", 10)
		_controller.encounter_checks_controls(checks_box)
	var roster := Widgets.section(_body, "Participants" if fight.state == ActionRound.STATE_ROLLING else "Acting this phase", _palette)
	roster.add_theme_constant_override("separation", 12)
	if fight.state == ActionRound.STATE_ROLLING:
		for entry in fight.combatants:
			_card(roster, fight, entry)
	else:
		var actors := fight.acting_now()
		if actors.is_empty():
			_label(roster, "Round complete" if fight.is_finished() else "No actions in this phase")
		var shown: Array = []
		for entry in actors:
			_card(roster, fight, entry)
			shown.append(entry["id"])
		var others := Widgets.section(_body, "On the field", _palette)
		others.add_theme_constant_override("separation", 12)
		for entry in fight.combatants:
			if not shown.has(entry["id"]):
				_card(others, fight, entry)
		var phases := Widgets.section(_body, "Phase order", _palette)
		phases.add_theme_constant_override("separation", 12)
		for phase in ActionRound.PHASES:
			var names: PackedStringArray = []
			for entry in fight.acting_in(phase):
				names.append(String(entry.get("name", "Character")))
			_label(phases, "%s: %s" % [ActionRound.PHASE_NAMES[phase], " → ".join(names) if not names.is_empty() else "No actions"], Widgets.FONT_CAPTION, phase == fight.phase())
	var controls := VBoxContainer.new()
	controls.add_theme_constant_override("separation", 16)
	var controls_section := Widgets.section(_body, "", _palette)
	controls_section.add_child(controls)
	_controller.encounter_controls(controls)
	size_hint_changed.emit()

func _card(parent: Container, fight: ActionRound, entry: Dictionary) -> void:
	var pid := String(entry.get("id", ""))
	var is_current := fight.state == ActionRound.STATE_ACTIVE and String(fight.current_actor().get("id", "")) == pid
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override(
		"panel",
		Widgets.flat_style(_palette.surface_soft, _palette.accent if is_current else _palette.border, 8, true)
	)
	parent.add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 10)
	panel.add_child(margin)
	var card_col := VBoxContainer.new()
	card_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card_col.add_theme_constant_override("separation", 8)
	margin.add_child(card_col)
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", 12)
	card_col.add_child(row)
	var name_text := String(entry.get("name", "Character"))
	var is_npc := String(entry.get("kind", "")) == ActionRound.KIND_NPC
	var display_name := "%s (NPC)" % name_text if is_npc else name_text
	PortraitView.add_to(row, String(entry.get("portrait", "")), name_text, _palette, 64)
	var info := VBoxContainer.new()
	info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	info.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	info.add_theme_constant_override("separation", 6)
	row.add_child(info)
	_label(info, display_name, Widgets.FONT_SUBHEADING, is_current)
	var degree := String(entry.get("degree", ""))
	var status := "Waiting for initiative" if degree.is_empty() else "Ready · " + String(ActionRound.PHASE_NAMES.get(degree, degree))
	if bool(entry.get("manual", false)):
		status += " · GM placed"
	if bool(entry.get("out", false)):
		status = "Out of combat (%s)" % String(entry.get("out_reason", "down"))
	elif bool(entry.get("pending_out", false)):
		status = "Out after this phase"
	elif fight.state == ActionRound.STATE_ACTIVE:
		var phase_st := fight.status_in_phase(pid, fight.phase())
		var phase_desc := ""
		if is_current:
			phase_desc = "Acting now (%s phase)" % fight.phase_name()
		elif phase_st == ActionRound.STATUS_WAITING:
			phase_desc = "Waiting to act in %s phase" % fight.phase_name()
		elif phase_st == ActionRound.STATUS_COMPLETED:
			phase_desc = "Acted in %s phase" % fight.phase_name()
		elif phase_st == ActionRound.STATUS_POSTPONED:
			phase_desc = "Postponed in %s phase" % fight.phase_name()
		else:
			var next_p := fight.next_phase_for(pid)
			if not next_p.is_empty():
				phase_desc = "Table in %s phase · Next acts in %s" % [fight.phase_name(), next_p]
			elif fight.actions_remaining(pid) <= 0:
				phase_desc = "Table in %s phase · No actions left" % fight.phase_name()
			else:
				phase_desc = "Table in %s phase · Waiting" % fight.phase_name()

		var rem := fight.actions_remaining(pid)
		var opps := fight.opportunities_remaining(pid)
		status = "%s · %d action%s left (%d phase opportunit%s)" % [
			phase_desc,
			rem, "" if rem == 1 else "s",
			opps, "y" if opps == 1 else "ies"
		]
	elif fight.is_finished():
		status = "Round complete"
	_label(info, status)
	if _controller.has_method("encounter_card_controls"):
		var card_actions := HFlowContainer.new()
		card_actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card_actions.add_theme_constant_override("h_separation", Widgets.GAP_TIGHT)
		card_actions.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
		_controller.encounter_card_controls(card_actions, entry)
		if card_actions.get_child_count() > 0:
			card_col.add_child(card_actions)


func _build_phase_strip(parent: Container, fight: ActionRound) -> void:
	_label(parent, "Current table phase: %s" % fight.phase_name(), Widgets.FONT_SUBHEADING, true)
	var strip := HFlowContainer.new()
	strip.name = "EncounterPhaseStrip"
	strip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	strip.add_theme_constant_override("h_separation", Widgets.GAP_TIGHT)
	strip.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	parent.add_child(strip)
	for idx in ActionRound.PHASES.size():
		var phase_id: String = ActionRound.PHASES[idx]
		var is_active := idx == fight.phase_index
		var is_past := idx < fight.phase_index
		var pill := PanelContainer.new()
		pill.add_theme_stylebox_override(
			"panel",
			Widgets.flat_style(
				_palette.surface_soft if is_active else _palette.surface,
				_palette.accent if is_active else _palette.border,
				6,
				is_active
			)
		)
		strip.add_child(pill)
		var pad := MarginContainer.new()
		pad.add_theme_constant_override("margin_left", 10)
		pad.add_theme_constant_override("margin_right", 10)
		pad.add_theme_constant_override("margin_top", 4)
		pad.add_theme_constant_override("margin_bottom", 4)
		pill.add_child(pad)
		var lbl := Label.new()
		lbl.text = String(ActionRound.PHASE_NAMES.get(phase_id, phase_id))
		lbl.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
		lbl.add_theme_color_override(
			"font_color",
			_palette.accent if is_active else (_palette.muted if is_past else _palette.text)
		)
		pad.add_child(lbl)


func _label(parent: Container, text: String, font_size: int = Widgets.FONT_CAPTION, accent: bool = false) -> void:
	var lbl := Widgets.text(parent, text, _palette, font_size, _palette.accent if accent else _palette.text)
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.custom_minimum_size = Vector2(1, 0)
