extends RouteScene
##
## Player decision flow for Investigate–track (PHB pp. 93–94; GMG p. 79).
##
## Prompts the player through:
##   1. Mode: Follow a Trail vs. Obscure a Trail (Counter-Tracking)
##   2. Pace / Investigation Framework (Fast +3 / Moderate +1 / Careful -2) + half movement notice
##   3. Related / Synergy Skill (Rank 1-4: -1, 5-8: -2, 9-12: -3) & Equipment
##   4. Terrain Repertoire & Cumulative Failure Counter (3 Failures = Critical Failure)
##
## Closes with a track_plan Dictionary, or null if cancelled.
##

var _palette: ThemePalette
var _rules: AlternityRules
var _character: Dictionary = {}

var _mode: String = AlternityRulesTrack.MODE_FOLLOW
var _pace: String = "moderate"
var _physical_movement: bool = true
var _synergy_choices: Array = []
var _synergy_index: int = 0
var _prior_failures: int = 0
var _reset_failures: bool = false
var _hero_terrains: Array = []

var _mode_follow_btn: Button
var _mode_obscure_btn: Button
var _pace_section_panel: Control
var _pace_buttons: Dictionary = {}
var _pace_scope_lbl: Label
var _physical_cb: CheckBox
var _synergy_picker: OptionButton
var _equip_field: LineEdit
var _failures_section_panel: Control
var _failures_lbl: Label
var _reset_btn: Button
var _summary_lbl: Label
var _confirm_btn: Button


func title() -> String:
	return "Track (Investigate–track)"


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_rules = props.get("rules")
	_character = props.get("character", {}) if typeof(props.get("character")) == TYPE_DICTIONARY else {}
	_prior_failures = clampi(
		AlternityNum.as_int(_character.get("track_attempt_failures", 0)),
		0,
		AlternityRulesTrack.MAX_FAILURES
	)
	_hero_terrains = _rules.track.terrains_of(_character) if _rules != null else []
	_synergy_choices = [{"id": -1, "label": "None (+0)", "rank": 0, "step": 0}]
	if _rules != null:
		for entry in _rules.track.related_skills_for_character(_character):
			_synergy_choices.append(entry)
	_build()


func _build() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8, true))
	add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	panel.add_child(margin)

	var root_col := VBoxContainer.new()
	root_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_col.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_col.add_theme_constant_override("separation", Widgets.GAP_ROW)
	margin.add_child(root_col)

	var heading := Widgets.text(root_col, "Track (Investigate–track)", _palette, Widgets.FONT_SECTION_TITLE, _palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root_col.add_child(scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", Widgets.GAP_ROW)
	scroll.add_child(body)

	_build_mode_section(body)
	_build_pace_section(body)
	_build_synergy_section(body)
	_build_repertoire_section(body)

	# Footer preview & actions
	_summary_lbl = Widgets.text(root_col, "", _palette, Widgets.FONT_DETAIL, _palette.accent)
	_summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary_lbl.custom_minimum_size = Vector2(1, 0)

	var actions := HBoxContainer.new()
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("separation", Widgets.GAP_ROW)
	root_col.add_child(actions)

	var cancel := Button.new()
	cancel.name = "CancelTrackButton"
	cancel.text = "Cancel"
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.custom_minimum_size = Vector2(1, 42)
	Widgets.apply_button_style(cancel, _palette.surface_soft, _palette.border, 6)
	cancel.pressed.connect(func(): close(null))
	actions.add_child(cancel)

	_confirm_btn = Button.new()
	_confirm_btn.name = "ConfirmTrackButton"
	_confirm_btn.text = "Continue to Track"
	_confirm_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_confirm_btn.custom_minimum_size = Vector2(1, 42)
	Widgets.apply_button_style(_confirm_btn, _palette.surface_soft, _palette.accent, 6)
	_confirm_btn.add_theme_color_override("font_color", _palette.accent)
	_confirm_btn.pressed.connect(_submit)
	actions.add_child(_confirm_btn)

	_refresh()


func _build_mode_section(parent: Container) -> void:
	var sec := Widgets.section(parent, "1. Tracking Mode", _palette)
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	sec.add_child(row)

	_mode_follow_btn = Button.new()
	_mode_follow_btn.name = "TrackModeFollowButton"
	_mode_follow_btn.text = "Follow a Trail"
	_mode_follow_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mode_follow_btn.custom_minimum_size = Vector2(1, 38)
	_mode_follow_btn.clip_text = true
	_mode_follow_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_mode_follow_btn.pressed.connect(func():
		_mode = AlternityRulesTrack.MODE_FOLLOW
		_refresh())
	row.add_child(_mode_follow_btn)

	_mode_obscure_btn = Button.new()
	_mode_obscure_btn.name = "TrackModeObscureButton"
	_mode_obscure_btn.text = "Obscure Trail (Counter-Track)"
	_mode_obscure_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mode_obscure_btn.custom_minimum_size = Vector2(1, 38)
	_mode_obscure_btn.clip_text = true
	_mode_obscure_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_mode_obscure_btn.pressed.connect(func():
		_mode = AlternityRulesTrack.MODE_OBSCURE
		_refresh())
	row.add_child(_mode_obscure_btn)

	var note := Widgets.muted_text(
		sec,
		"Follow locates and tracks a physical or information trail. Obscure covers your tracks, applying -3 to +3 steps to pursuers (PHB p. 94).",
		_palette,
		Widgets.FONT_CAPTION
	)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(1, 0)


func _build_pace_section(parent: Container) -> void:
	var sec := Widgets.section(parent, "2. Pace / Investigation Framework", _palette)
	_pace_section_panel = sec.get_parent().get_parent() as Control
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	sec.add_child(row)

	_pace_buttons.clear()
	for pace_id: String in ["fast", "moderate", "careful"]:
		var opt: Dictionary = AlternityRulesTrack.PACE_OPTIONS[pace_id]
		var step := AlternityNum.as_int(opt.get("step", 0))
		var btn := Button.new()
		btn.name = "TrackPace_" + pace_id
		btn.text = "%s (%+d)" % [pace_id.capitalize(), step]
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(1, 38)
		btn.clip_text = true
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		btn.pressed.connect(func():
			_pace = pace_id
			_refresh())
		row.add_child(btn)
		_pace_buttons[pace_id] = btn

	_pace_scope_lbl = Widgets.muted_text(sec, "", _palette, Widgets.FONT_CAPTION)
	_pace_scope_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_pace_scope_lbl.custom_minimum_size = Vector2(1, 0)

	_physical_cb = Widgets.toggle_row(
		sec,
		"Physical tracking (half movement rate)",
		_physical_movement,
		_palette,
		true,
		true
	)
	_physical_cb.name = "TrackPhysicalToggle"
	_physical_cb.toggled.connect(func(on: bool):
		_physical_movement = on
		_refresh())
	var move_hint := Widgets.muted_text(
		sec,
		"During physical tracking, speed is halved (50% of normal walking, driving, or riding rate; PHB p. 94).",
		_palette,
		Widgets.FONT_CAPTION
	)
	move_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	move_hint.custom_minimum_size = Vector2(1, 0)


func _build_synergy_section(parent: Container) -> void:
	var sec := Widgets.section(parent, "3. Related Skill Synergy & Equipment", _palette)
	_synergy_picker = OptionButton.new()
	_synergy_picker.name = "TrackSynergyPicker"
	_synergy_picker.fit_to_longest_item = false
	_synergy_picker.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_synergy_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_synergy_picker.custom_minimum_size = Vector2(1, 40)
	for entry in _synergy_choices:
		var step := AlternityNum.as_int(entry.get("step", 0))
		var rank := AlternityNum.as_int(entry.get("rank", 0))
		var label := String(entry.get("label", "None"))
		if rank > 0:
			_synergy_picker.add_item("%s (Rank %d · %+d step)" % [label, rank, step])
		else:
			_synergy_picker.add_item(label)
	_synergy_picker.select(0)
	_synergy_picker.item_selected.connect(func(idx: int):
		_synergy_index = idx
		_refresh())
	sec.add_child(_synergy_picker)

	var note := Widgets.muted_text(
		sec,
		"Qualifying related skill (e.g. Street Smart, Deduce, sensors): Rank 1–4 (-1), Rank 5–8 (-2), Rank 9–12 (-3) (PHB p. 93).",
		_palette,
		Widgets.FONT_CAPTION
	)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(1, 0)

	_equip_field = LineEdit.new()
	_equip_field.name = "TrackEquipmentField"
	_equip_field.placeholder_text = "Sensors / tracking gear (optional note for GM)"
	_equip_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_equip_field.custom_minimum_size = Vector2(1, 38)
	sec.add_child(_equip_field)


func _build_repertoire_section(parent: Container) -> void:
	var sec := Widgets.section(parent, "4. Terrain Repertoire & Attempt Status", _palette)
	_failures_section_panel = sec.get_parent().get_parent() as Control
	var slots := _rules.track.terrain_slots(_character) if _rules != null else 0
	var terrain_text := ""
	if slots <= 0:
		terrain_text = "No Track terrain repertoire (untrained / broad skill only). GM terrain choice applies +1 step."
	elif _hero_terrains.is_empty():
		terrain_text = "No terrains chosen yet (%d slot%s open — set in Skills tab)." % [slots, "" if slots == 1 else "s"]
	else:
		var names: PackedStringArray = []
		for t in _hero_terrains:
			names.append(String(t))
		terrain_text = "Familiar terrains (%d/%d): %s (-1 step in repertoire, +1 outside)." % [
			_hero_terrains.size(), slots, ", ".join(names)
		]
	var rep_lbl := Widgets.muted_text(sec, terrain_text, _palette, Widgets.FONT_CAPTION)
	rep_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rep_lbl.custom_minimum_size = Vector2(1, 0)

	var fail_row := HBoxContainer.new()
	fail_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fail_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
	sec.add_child(fail_row)

	_failures_lbl = Widgets.text(fail_row, "", _palette, Widgets.FONT_CAPTION)
	_failures_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_failures_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_failures_lbl.custom_minimum_size = Vector2(1, 0)

	_reset_btn = Button.new()
	_reset_btn.name = "ResetTrackFailuresButton"
	_reset_btn.text = "New trail (reset)"
	_reset_btn.custom_minimum_size = Vector2(0, 32)
	_reset_btn.clip_text = false
	_reset_btn.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	Widgets.apply_button_style(_reset_btn, _palette.surface_soft, _palette.border, 6)
	_reset_btn.pressed.connect(func():
		_prior_failures = 0
		_reset_failures = true
		_refresh())
	fail_row.add_child(_reset_btn)


func _compute_plan_steps() -> Dictionary:
	var step_delta := 0
	var breakdown: Array = []

	if _rules != null:
		var tr_adj: Dictionary = _rules.track.training_adjustment(_character)
		var tr_delta := AlternityNum.as_int(tr_adj.get("step_delta", 0))
		if tr_delta != 0:
			step_delta += tr_delta
			breakdown.append({
				"source": String(tr_adj.get("source", "Track Base")),
				"step": tr_delta,
				"detail": String(tr_adj.get("detail", "")),
			})

	if _mode == AlternityRulesTrack.MODE_FOLLOW:
		var p_step := _rules.track.pace_step(_pace) if _rules != null else 0
		if p_step != 0:
			step_delta += p_step
			var opt: Dictionary = AlternityRulesTrack.PACE_OPTIONS.get(_pace, {})
			breakdown.append({
				"source": "Track Pace: %s" % String(opt.get("label", _pace.capitalize())),
				"step": p_step,
			})

	var syn: Dictionary = _synergy_choices[_synergy_index] if _synergy_index >= 0 and _synergy_index < _synergy_choices.size() else {}
	var syn_step := AlternityNum.as_int(syn.get("step", 0))
	if syn_step != 0:
		step_delta += syn_step
		breakdown.append({
			"source": "Synergy: %s" % String(syn.get("label", "")),
			"step": syn_step,
		})

	return {
		"step_delta": step_delta,
		"step_breakdown": breakdown,
		"synergy_skill": String(syn.get("label", "")) if syn_step != 0 else "",
		"synergy_step": syn_step,
	}


func _refresh() -> void:
	var is_follow := _mode == AlternityRulesTrack.MODE_FOLLOW
	if _mode_follow_btn != null:
		Widgets.apply_button_style(_mode_follow_btn, _palette.surface_soft, _palette.accent if is_follow else _palette.border, 6)
		_mode_follow_btn.add_theme_color_override("font_color", _palette.accent if is_follow else _palette.text)
	if _mode_obscure_btn != null:
		Widgets.apply_button_style(_mode_obscure_btn, _palette.surface_soft, _palette.accent if not is_follow else _palette.border, 6)
		_mode_obscure_btn.add_theme_color_override("font_color", _palette.accent if not is_follow else _palette.text)
	if _pace_section_panel != null:
		_pace_section_panel.visible = is_follow
	for pace_id: String in _pace_buttons:
		var btn: Button = _pace_buttons[pace_id]
		var active: bool = pace_id == _pace
		Widgets.apply_button_style(btn, _palette.surface_soft, _palette.accent if active else _palette.border, 6)
		btn.add_theme_color_override("font_color", _palette.accent if active else _palette.text)
	if _pace_scope_lbl != null:
		var opt: Dictionary = AlternityRulesTrack.PACE_OPTIONS.get(_pace, {})
		_pace_scope_lbl.text = "%s — %s" % [String(opt.get("label", "")), String(opt.get("scope", ""))]

	if _failures_lbl != null:
		if not is_follow:
			_failures_lbl.text = "Obscuring a trail sets a counter-tracking modifier (-3 to +3) on pursuers."
			_failures_lbl.add_theme_color_override("font_color", _palette.muted)
		elif _prior_failures >= AlternityRulesTrack.MAX_FAILURES - 1:
			_failures_lbl.text = "Current attempt failures: %d / %d — next Failure escalates to Critical Failure (trail lost permanently)!" % [
				_prior_failures, AlternityRulesTrack.MAX_FAILURES
			]
			_failures_lbl.add_theme_color_override("font_color", _palette.warning)
		else:
			_failures_lbl.text = "Current attempt failures: %d / %d (3 Failures = Critical Failure)." % [
				_prior_failures, AlternityRulesTrack.MAX_FAILURES
			]
			_failures_lbl.add_theme_color_override("font_color", _palette.muted)
	if _reset_btn != null:
		_reset_btn.visible = is_follow and _prior_failures > 0

	if _summary_lbl != null and _rules != null:
		var track_skill: Dictionary = _rules.get_skill_by_id(AlternityRulesTrack.SKILL_TRACK, _character)
		var base_score: Dictionary = _rules.skill_score(_character, track_skill) if not track_skill.is_empty() else {}
		var plan := _compute_plan_steps()
		var base_step := AlternityNum.as_int(base_score.get("step", 0))
		var total_step := base_step + AlternityNum.as_int(plan.get("step_delta", 0))
		var die: String = _rules.action_step_die(total_step)
		_summary_lbl.text = "Track score %d/%d/%d  ·  Player modifiers %+d (base %+d -> %s)  ·  GM sets terrain & scene steps next" % [
			AlternityNum.as_int(base_score.get("ordinary", 0)),
			AlternityNum.as_int(base_score.get("good", 0)),
			AlternityNum.as_int(base_score.get("amazing", 0)),
			AlternityNum.as_int(plan.get("step_delta", 0)),
			total_step,
			die,
		]


func _submit() -> void:
	var plan := _compute_plan_steps()
	close({
		"kind": "track",
		"mode": _mode,
		"pace": _pace if _mode == AlternityRulesTrack.MODE_FOLLOW else "",
		"pace_step": _rules.track.pace_step(_pace) if (_rules != null and _mode == AlternityRulesTrack.MODE_FOLLOW) else 0,
		"physical_movement": _physical_movement if _mode == AlternityRulesTrack.MODE_FOLLOW else false,
		"synergy_skill": String(plan.get("synergy_skill", "")),
		"synergy_step": AlternityNum.as_int(plan.get("synergy_step", 0)),
		"equipment_note": _equip_field.text.strip_edges() if _equip_field != null else "",
		"prior_failures": _prior_failures,
		"reset_failures": _reset_failures,
		"hero_terrains": _hero_terrains.duplicate(),
		"time_unit": "minutes",
		"step_delta": AlternityNum.as_int(plan.get("step_delta", 0)),
		"step_breakdown": plan.get("step_breakdown", []),
	})
