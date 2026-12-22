extends RouteScene
##
## Setting the difficulty of a check, in steps.
##
## The same dial serves both people who can turn it: the GM ruling on a player's
## request, and a player rolling with no table open. Deliberately one route
## rather than two, because it is one decision -- how much harder or easier than
## ordinary this is -- and two would drift.
##
## For Investigate–track (skill_id = 133) and Athletics–throw (skill_id = 6),
## renders structured GM decision checklists (PHB pp. 57, 93–94; GMG pp. 46–47, 79)
## that compute suggested step adjustments and return context_updates alongside
## {step, reason}.
##
## Closes with {step, reason, check_id, target_player_id, context_updates}, or null.
##

const Check := preload("res://scripts/core/session/skill_check.gd")

var _palette: ThemePalette
var _rules: AlternityRules
var _check: SkillCheck
var _note: String = ""
var _title: String = "How hard is it?"
var _confirm_text: String = "Set"

var _stepper: NumberStepper
var _reason_field: LineEdit
var _preview: Label
var _recipients: Array = []
var _default_recipient: String = ""
var _recipient: OptionButton

# --- Structured GM Decision state (Track / Throw) ---
var _hero_terrains: Array = []
var _auto_step: int = 0
var _auto_reason: String = ""

# Track GM controls
var _track_time_unit_opt: OptionButton
var _track_terrain_opt: OptionButton
var _track_custom_terrain: LineEdit
var _track_terrain_badge: Label
var _track_surface_opt: OptionButton
var _track_age_opt: OptionButton
var _track_size_opt: OptionButton
var _track_clue_toggles: Dictionary = {}
var _track_counter_stepper: NumberStepper

# Throw GM controls
var _throw_class_opt: OptionButton
var _throw_cover_opt: OptionButton
var _throw_illum_opt: OptionButton
var _throw_env_stepper: NumberStepper
var _throw_friendly_cb: CheckBox
var _throw_restrict_cb: CheckBox
var _throw_terrain_override_cb: CheckBox


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_rules = props.get("rules", null)
	_note = String(props.get("note", ""))
	_title = String(props.get("title", _title))
	_confirm_text = String(props.get("confirm_text", _confirm_text))
	_recipients = props.get("recipients", [])
	_default_recipient = String(props.get("default_recipient", ""))

	var data = props.get("check", {})
	_check = Check.from_dict(data) if typeof(data) == TYPE_DICTIONARY else Check.new()

	var passed_terrains = props.get("hero_terrains", null)
	if typeof(passed_terrains) == TYPE_ARRAY:
		_hero_terrains = (passed_terrains as Array).duplicate()
	else:
		var ctx_terrains = _check.check_context.get("hero_terrains", [])
		_hero_terrains = (ctx_terrains as Array).duplicate() if typeof(ctx_terrains) == TYPE_ARRAY else []

	_build()


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func title() -> String:
	return _title


func _is_track_check() -> bool:
	return _check != null and _check.skill_id == AlternityRulesTrack.SKILL_TRACK


func _is_throw_check() -> bool:
	return _check != null and _check.skill_id == AlternityRulesCombat.SKILL_THROW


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

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root_col.add_child(scroll)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", Widgets.GAP_SECTION)
	scroll.add_child(box)

	if not _recipients.is_empty():
		Widgets.muted_text(box, "Ask for a check from", _palette)
		_recipient = OptionButton.new()
		_recipient.name = "CheckRecipient"
		_recipient.fit_to_longest_item = false
		_recipient.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_recipient.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_recipient.custom_minimum_size = Vector2(1, 42)
		_recipient.add_item("Everyone")
		_recipient.set_item_metadata(0, "")
		var selected_idx := 0
		for entry in _recipients:
			var rid := String(entry.get("id", ""))
			_recipient.add_item(String(entry.get("name", "Character")))
			var idx := _recipient.item_count - 1
			_recipient.set_item_metadata(idx, rid)
			if not _default_recipient.is_empty() and rid == _default_recipient:
				selected_idx = idx
		_recipient.select(selected_idx)
		box.add_child(_recipient)

	var heading := Label.new()
	heading.text = _title
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)
	heading.add_theme_color_override("font_color", _palette.accent)
	heading.add_theme_font_size_override("font_size", Widgets.FONT_SECTION_TITLE)
	box.add_child(heading)

	# What is being attempted, and what the hero brings to it. A GM ruling
	# without the score in front of them is guessing.
	var what := Widgets.text(box, _check.skill_label, _palette, Widgets.FONT_SUBHEADING, _palette.accent)
	what.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	what.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	what.custom_minimum_size = Vector2(1, 0)

	var score := Widgets.muted_text(
		box,
		"Score %d / %d / %d   -   their own modifiers %+d" % [
			_check.ordinary, _check.good, _check.amazing, _check.player_step
		],
		_palette,
		Widgets.FONT_CAPTION
	)
	score.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	score.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	score.custom_minimum_size = Vector2(1, 0)

	if not _check.step_breakdown.is_empty():
		var bd_items: Array = []
		for item in _check.step_breakdown:
			var item_step: int = AlternityNum.as_int(item.get("step", 0))
			bd_items.append("%s (%+d)" % [String(item.get("source", "")), item_step])
		var bd_label := Widgets.muted_text(box, "Carried modifiers: " + ", ".join(bd_items), _palette, Widgets.FONT_CAPTION)
		bd_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		bd_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		bd_label.custom_minimum_size = Vector2(1, 0)

	if not _note.is_empty():
		var note := Widgets.muted_text(box, _note, _palette, Widgets.FONT_CAPTION)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size = Vector2(1, 0)

	if _is_track_check():
		_build_gm_track_panel(box)
	elif _is_throw_check():
		_build_gm_throw_panel(box)

	_stepper = NumberStepper.new()
	_stepper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_stepper)
	_stepper.setup(_palette, "Steps", _check.gm_step, Check.MIN_STEP, Check.MAX_STEP, 1, 0, true)
	_stepper.value_changed.connect(func(_v: int): _refresh_preview())

	# The die the step total actually produces. Steps are the input, but the die
	# is what lands on the tray, and showing it stops the dial being abstract.
	_preview = Widgets.text(box, "", _palette, Widgets.FONT_SUBHEADING)
	_preview.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_preview.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview.custom_minimum_size = Vector2(1, 0)
	_refresh_preview()

	_reason_field = LineEdit.new()
	_reason_field.text = _check.reason
	_reason_field.placeholder_text = "Why? (optional)"
	_reason_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reason_field.custom_minimum_size = Vector2(1, 40)
	_reason_field.text_submitted.connect(func(_t: String): _submit())
	box.add_child(_reason_field)

	var actions := HBoxContainer.new()
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("separation", Widgets.GAP_ROW)
	root_col.add_child(actions)

	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.custom_minimum_size = Vector2(1, 42)
	Widgets.apply_button_style(cancel, _palette.surface_soft, _palette.border, 6)
	cancel.pressed.connect(func(): close(null))
	actions.add_child(cancel)

	var confirm := Button.new()
	confirm.name = "ConfirmButton"
	confirm.text = _confirm_text
	confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	confirm.custom_minimum_size = Vector2(1, 42)
	Widgets.apply_button_style(confirm, _palette.surface_soft, _palette.accent, 6)
	confirm.add_theme_color_override("font_color", _palette.accent)
	confirm.pressed.connect(_submit)
	actions.add_child(confirm)

	if _is_track_check():
		_recalc_track_gm()
	elif _is_throw_check():
		_recalc_throw_gm()


# --- GM Track Decisions (PHB pp. 93–94; GMG p. 79) -------------------------

func _build_gm_track_panel(parent: Container) -> void:
	var sec := Widgets.section(parent, "GM Track Decisions (PHB pp. 93–94)", _palette)
	sec.name = "GmTrackDecisionsSection"

	var prior_fails := AlternityNum.as_int(_check.check_context.get("prior_failures", 0))
	var mode := String(_check.check_context.get("mode", AlternityRulesTrack.MODE_FOLLOW))
	var equip_note := String(_check.check_context.get("equipment_note", "")).strip_edges()
	if mode == AlternityRulesTrack.MODE_FOLLOW and prior_fails > 0:
		var f_lbl := Widgets.text(
			sec,
			"Cumulative failures this attempt: %d / %d%s" % [
				prior_fails,
				AlternityRulesTrack.MAX_FAILURES,
				" — next Failure is a Critical Failure (trail lost permanently)!" if prior_fails >= AlternityRulesTrack.MAX_FAILURES - 1 else "",
			],
			_palette,
			Widgets.FONT_CAPTION,
			_palette.warning if prior_fails >= AlternityRulesTrack.MAX_FAILURES - 1 else _palette.accent
		)
		f_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		f_lbl.custom_minimum_size = Vector2(1, 0)
	if not equip_note.is_empty():
		var eq_lbl := Widgets.muted_text(sec, "Player gear / sensors: %s" % equip_note, _palette, Widgets.FONT_CAPTION)
		eq_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		eq_lbl.custom_minimum_size = Vector2(1, 0)

	# 1. Time Unit Scale
	Widgets.muted_text(sec, "Time unit scale (1 unit per check)", _palette, Widgets.FONT_CAPTION)
	_track_time_unit_opt = _make_option(sec, "GmTrackTimeUnit")
	var initial_unit := String(_check.check_context.get("time_unit", "minutes")).to_lower()
	var unit_sel := 1
	for i in AlternityRulesTrack.TIME_UNITS.size():
		var u: String = AlternityRulesTrack.TIME_UNITS[i]
		_track_time_unit_opt.add_item(u.capitalize())
		_track_time_unit_opt.set_item_metadata(i, u)
		if u == initial_unit:
			unit_sel = i
	_track_time_unit_opt.select(unit_sel)
	_track_time_unit_opt.item_selected.connect(func(_idx: int): _recalc_track_gm())

	# 2. Scene Terrain + Repertoire comparison
	Widgets.muted_text(sec, "Scene terrain (compared against hero's repertoire)", _palette, Widgets.FONT_CAPTION)
	_track_terrain_opt = _make_option(sec, "GmTrackTerrain")
	_track_terrain_opt.add_item("Unspecified (+0)")
	_track_terrain_opt.set_item_metadata(0, "")
	for t_name in AlternityRulesTrack.STANDARD_TERRAINS:
		_track_terrain_opt.add_item(String(t_name))
		_track_terrain_opt.set_item_metadata(_track_terrain_opt.item_count - 1, String(t_name))
	_track_terrain_opt.add_item("Custom terrain...")
	_track_terrain_opt.set_item_metadata(_track_terrain_opt.item_count - 1, "__custom__")
	_track_terrain_opt.select(0)
	_track_terrain_opt.item_selected.connect(func(_idx: int): _recalc_track_gm())

	_track_custom_terrain = LineEdit.new()
	_track_custom_terrain.name = "GmTrackCustomTerrain"
	_track_custom_terrain.placeholder_text = "Type custom terrain name..."
	_track_custom_terrain.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_track_custom_terrain.custom_minimum_size = Vector2(1, 36)
	_track_custom_terrain.visible = false
	_track_custom_terrain.text_changed.connect(func(_t: String): _recalc_track_gm())
	sec.add_child(_track_custom_terrain)

	_track_terrain_badge = Widgets.muted_text(sec, "", _palette, Widgets.FONT_CAPTION)
	_track_terrain_badge.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_track_terrain_badge.custom_minimum_size = Vector2(1, 0)

	# 3. Surface Type
	Widgets.muted_text(sec, "Surface type", _palette, Widgets.FONT_CAPTION)
	_track_surface_opt = _make_option(sec, "GmTrackSurface")
	for sid: String in ["average", "soft", "hard", "urban"]:
		_track_surface_opt.add_item(String(AlternityRulesTrack.SURFACE_OPTIONS[sid]["label"]))
		_track_surface_opt.set_item_metadata(_track_surface_opt.item_count - 1, sid)
	_track_surface_opt.select(0)
	_track_surface_opt.item_selected.connect(func(_idx: int): _recalc_track_gm())

	# 4. Trail Age
	Widgets.muted_text(sec, "Trail age", _palette, Widgets.FONT_CAPTION)
	_track_age_opt = _make_option(sec, "GmTrackAge")
	for aid: String in ["fresh", "recent", "cold", "old"]:
		_track_age_opt.add_item(String(AlternityRulesTrack.SITE_AGE_OPTIONS[aid]["label"]))
		_track_age_opt.set_item_metadata(_track_age_opt.item_count - 1, aid)
	_track_age_opt.select(1) # Recent (+0)
	_track_age_opt.item_selected.connect(func(_idx: int): _recalc_track_gm())

	# 5. Target Count & Clues
	Widgets.muted_text(sec, "Target count", _palette, Widgets.FONT_CAPTION)
	_track_size_opt = _make_option(sec, "GmTrackTargetSize")
	for zid: String in ["single", "group"]:
		_track_size_opt.add_item(String(AlternityRulesTrack.TARGET_SIZE_OPTIONS[zid]["label"]))
		_track_size_opt.set_item_metadata(_track_size_opt.item_count - 1, zid)
	_track_size_opt.select(0)
	_track_size_opt.item_selected.connect(func(_idx: int): _recalc_track_gm())

	_track_clue_toggles.clear()
	for clue_def in AlternityRulesTrack.CLUE_MODIFIERS:
		var cid := String(clue_def["id"])
		var cstep := AlternityNum.as_int(clue_def["step"])
		var cb := Widgets.toggle_row(sec, "%s (%+d)" % [String(clue_def["label"]), cstep], false, _palette, true, true)
		cb.name = "GmTrackClue_" + cid
		cb.toggled.connect(func(_on: bool): _recalc_track_gm())
		_track_clue_toggles[cid] = cb

	# 6. Opposing Counter-Tracking
	var ct_note := Widgets.muted_text(
		sec,
		"Opposing counter-tracking (quarry's Obscure Trail: Crit Fail -3 · Fail -1 · Ord +1 · Good +2 · Amaz +3):",
		_palette,
		Widgets.FONT_CAPTION
	)
	ct_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ct_note.custom_minimum_size = Vector2(1, 0)

	_track_counter_stepper = NumberStepper.new()
	_track_counter_stepper.name = "GmTrackCounterStepper"
	_track_counter_stepper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec.add_child(_track_counter_stepper)
	_track_counter_stepper.setup(_palette, "Counter-track", 0, -3, 3, 1, 0, true)
	_track_counter_stepper.value_changed.connect(func(_v: int): _recalc_track_gm())


func _selected_track_terrain() -> String:
	if _track_terrain_opt == null:
		return ""
	var meta := String(_track_terrain_opt.get_selected_metadata())
	if meta == "__custom__":
		return _track_custom_terrain.text.strip_edges() if _track_custom_terrain != null else ""
	return meta


func _recalc_track_gm() -> void:
	if _track_terrain_opt != null and _track_custom_terrain != null:
		_track_custom_terrain.visible = String(_track_terrain_opt.get_selected_metadata()) == "__custom__"
	var terrain := _selected_track_terrain()
	if _track_terrain_badge != null:
		if terrain.is_empty():
			if _hero_terrains.is_empty():
				_track_terrain_badge.text = "Hero repertoire: none."
			else:
				var names: PackedStringArray = []
				for t in _hero_terrains:
					names.append(String(t))
				_track_terrain_badge.text = "Hero repertoire: %s." % ", ".join(names)
			_track_terrain_badge.add_theme_color_override("font_color", _palette.muted)
		else:
			var t_res := _rules.track.terrain_step_for_list(_hero_terrains, terrain) if _rules != null else {"in_repertoire": false, "step": 1}
			if bool(t_res.get("in_repertoire", false)):
				_track_terrain_badge.text = "%s is IN hero's repertoire (-1 step bonus)." % terrain
				_track_terrain_badge.add_theme_color_override("font_color", _palette.accent)
			else:
				_track_terrain_badge.text = "%s is NOT in hero's repertoire (+1 step penalty)." % terrain
				_track_terrain_badge.add_theme_color_override("font_color", _palette.warning)

	var clues: Array = []
	for cid in _track_clue_toggles:
		var cb: CheckBox = _track_clue_toggles[cid]
		if cb != null and cb.button_pressed:
			clues.append(cid)

	var opts := {
		"terrain": terrain,
		"hero_terrains": _hero_terrains,
		"surface": String(_track_surface_opt.get_selected_metadata()) if _track_surface_opt != null else "average",
		"site_age": String(_track_age_opt.get_selected_metadata()) if _track_age_opt != null else "recent",
		"target_size": String(_track_size_opt.get_selected_metadata()) if _track_size_opt != null else "single",
		"clues": clues,
		"counter_step": _track_counter_stepper.value() if _track_counter_stepper != null else 0,
		"time_unit": String(_track_time_unit_opt.get_selected_metadata()) if _track_time_unit_opt != null else "minutes",
	}
	var calc: Dictionary = _rules.track.gm_scene_modifiers(opts) if _rules != null else {"step": 0, "summary": ""}
	_apply_auto_adjustment(AlternityNum.as_int(calc.get("step", 0)), String(calc.get("summary", "")))


# --- GM Throw Decisions Addendum (PHB pp. 44, 57; GMG pp. 10, 46–47) -------

func _build_gm_throw_panel(parent: Container) -> void:
	var sec := Widgets.section(parent, "GM Throw Decisions (PHB p. 57; GMG pp. 46–47)", _palette)
	sec.name = "GmThrowDecisionsSection"

	# 1. Roll required reminder
	var req_lbl := Widgets.muted_text(
		sec,
		"1. Roll Required? (PHB p. 44 / GMG p. 10): Only roll if the outcome is in doubt. Tossing gear to an ally out of combat needs no roll — Cancel or Refuse if automatic.",
		_palette,
		Widgets.FONT_CAPTION
	)
	req_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	req_lbl.custom_minimum_size = Vector2(1, 0)

	# 2. Improvised object classification
	var obj_name := String(_check.check_context.get("object_name", ""))
	var cat := String(_check.check_context.get("category", ""))
	var max_heavy := AlternityNum.as_int(_check.check_context.get("max_heavy_kg", 0))
	var class_desc := "2. Object Classification (Table P14): "
	if not obj_name.is_empty():
		class_desc += "Player picked %s (%s" % [obj_name, cat.capitalize() if not cat.is_empty() else "Designed"]
		if max_heavy > 0:
			class_desc += "; Heavy cap %d kg" % max_heavy
		class_desc += ")."
	else:
		class_desc += "Confirm whether an improvised object is Designed, Light (≤3 kg), Heavy (>3 kg up to floor(STR/2) kg), or too bulky."
	var class_lbl := Widgets.muted_text(sec, class_desc, _palette, Widgets.FONT_CAPTION)
	class_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	class_lbl.custom_minimum_size = Vector2(1, 0)

	_throw_class_opt = _make_option(sec, "GmThrowClassOverride")
	_throw_class_opt.add_item("Accept player's object classification (+0)")
	_throw_class_opt.set_item_metadata(0, 0)
	_throw_class_opt.add_item("Reclassify: awkward / improvised penalty (+1)")
	_throw_class_opt.set_item_metadata(1, 1)
	_throw_class_opt.add_item("Reclassify: very awkward / unbalanced (+2)")
	_throw_class_opt.set_item_metadata(2, 2)
	_throw_class_opt.add_item("Reclassify: heavy / bulky penalty (+3)")
	_throw_class_opt.set_item_metadata(3, 3)
	_throw_class_opt.select(0)
	_throw_class_opt.item_selected.connect(func(_idx: int): _recalc_throw_gm())

	# 3. Environmental & Cover modifiers
	Widgets.muted_text(
		sec,
		"3. Cover (PHB p. 57 — applies to grenades only if cover blocks the blast)",
		_palette,
		Widgets.FONT_CAPTION
	)
	_throw_cover_opt = _make_option(sec, "GmThrowCover")
	for pair in [["No cover (+0)", 0], ["Light cover (+1)", 1], ["Medium cover (+2)", 2], ["Heavy cover (+3)", 3]]:
		_throw_cover_opt.add_item(String(pair[0]))
		_throw_cover_opt.set_item_metadata(_throw_cover_opt.item_count - 1, int(pair[1]))
	_throw_cover_opt.select(0)
	_throw_cover_opt.item_selected.connect(func(_idx: int): _recalc_throw_gm())

	Widgets.muted_text(sec, "Illumination (GMG p. 46)", _palette, Widgets.FONT_CAPTION)
	_throw_illum_opt = _make_option(sec, "GmThrowIllumination")
	for pair in [["Normal light (+0)", 0], ["Dim light (+1)", 1], ["Darkness (+2)", 2], ["Pitch black (+3)", 3]]:
		_throw_illum_opt.add_item(String(pair[0]))
		_throw_illum_opt.set_item_metadata(_throw_illum_opt.item_count - 1, int(pair[1]))
	_throw_illum_opt.select(0)
	_throw_illum_opt.item_selected.connect(func(_idx: int): _recalc_throw_gm())

	_throw_env_stepper = NumberStepper.new()
	_throw_env_stepper.name = "GmThrowEnvStepper"
	_throw_env_stepper.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sec.add_child(_throw_env_stepper)
	_throw_env_stepper.setup(_palette, "Wind / gravity", 0, 0, 3, 1, 0, true)
	_throw_env_stepper.value_changed.connect(func(_v: int): _recalc_throw_gm())

	# 4. Friendly Fire (GMG p. 46)
	_throw_restrict_cb = Widgets.toggle_row(
		sec,
		"4. Restrict throw into melee (+2)",
		false,
		_palette,
		true,
		true
	)
	_throw_restrict_cb.name = "GmThrowRestrictMelee"
	_throw_restrict_cb.toggled.connect(func(_on: bool): _recalc_throw_gm())

	_throw_friendly_cb = Widgets.toggle_row(
		sec,
		"Ally adjacent in melee (friendly fire risk)",
		false,
		_palette,
		true,
		true
	)
	_throw_friendly_cb.name = "GmThrowFriendlyFireRisk"
	_throw_friendly_cb.toggled.connect(func(_on: bool): _recalc_throw_gm())

	var ff_hint := Widgets.muted_text(
		sec,
		"GMG p. 46: Restricting a throw into melee applies +2 steps; unrestricted misses risk hitting an adjacent ally.",
		_palette,
		Widgets.FONT_CAPTION
	)
	ff_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ff_hint.custom_minimum_size = Vector2(1, 0)

	# 5. Tight Terrain Scatter Override (GMG p. 47)
	_throw_terrain_override_cb = Widgets.toggle_row(
		sec,
		"5. Tight terrain overrides scatter",
		false,
		_palette,
		true,
		true
	)
	_throw_terrain_override_cb.name = "GmThrowTerrainOverride"
	_throw_terrain_override_cb.toggled.connect(func(_on: bool): _recalc_throw_gm())

	var ov_hint := Widgets.muted_text(
		sec,
		"GMG p. 47: Tight openings (e.g. bunker slit) bounce a missed throw off the wall instead of rolling random scatter.",
		_palette,
		Widgets.FONT_CAPTION
	)
	ov_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	ov_hint.custom_minimum_size = Vector2(1, 0)


func _recalc_throw_gm() -> void:
	var step := 0
	var parts: PackedStringArray = []
	if _throw_class_opt != null:
		var cs := AlternityNum.as_int(_throw_class_opt.get_selected_metadata())
		if cs != 0:
			step += cs
			parts.append("Object class (%+d)" % cs)
	if _throw_cover_opt != null:
		var cov := AlternityNum.as_int(_throw_cover_opt.get_selected_metadata())
		if cov != 0:
			step += cov
			parts.append("Cover (%+d)" % cov)
	if _throw_illum_opt != null:
		var ill := AlternityNum.as_int(_throw_illum_opt.get_selected_metadata())
		if ill != 0:
			step += ill
			parts.append("Illumination (%+d)" % ill)
	if _throw_env_stepper != null:
		var env := _throw_env_stepper.value()
		if env != 0:
			step += env
			parts.append("Wind/gravity (%+d)" % env)
	if _throw_restrict_cb != null and _throw_restrict_cb.button_pressed:
		step += 2
		parts.append("Restricted throw into melee (+2)")
	if _throw_friendly_cb != null and _throw_friendly_cb.button_pressed:
		parts.append("Friendly fire risk on miss")
	if _throw_terrain_override_cb != null and _throw_terrain_override_cb.button_pressed:
		parts.append("Tight terrain overrides scatter")
	_apply_auto_adjustment(step, ", ".join(parts))


func _apply_auto_adjustment(new_auto_step: int, new_auto_reason: String) -> void:
	if _stepper != null:
		var delta := new_auto_step - _auto_step
		_auto_step = new_auto_step
		if delta != 0:
			var clamped := clampi(_stepper.value() + delta, Check.MIN_STEP, Check.MAX_STEP)
			_stepper.set_value_silent(clamped)
	else:
		_auto_step = new_auto_step
	if _reason_field != null:
		var current := _reason_field.text.strip_edges()
		if current.is_empty() or current == _auto_reason:
			_reason_field.text = new_auto_reason
	_auto_reason = new_auto_reason
	_refresh_preview()


func _make_option(parent: Container, node_name: String) -> OptionButton:
	var opt := OptionButton.new()
	opt.name = node_name
	opt.fit_to_longest_item = false
	opt.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	opt.custom_minimum_size = Vector2(1, 38)
	parent.add_child(opt)
	return opt


func _collect_context_updates() -> Dictionary:
	var out: Dictionary = {}
	if _is_track_check():
		out["time_unit"] = String(_track_time_unit_opt.get_selected_metadata()) if _track_time_unit_opt != null else "minutes"
		out["terrain"] = _selected_track_terrain()
		out["surface"] = String(_track_surface_opt.get_selected_metadata()) if _track_surface_opt != null else "average"
		out["site_age"] = String(_track_age_opt.get_selected_metadata()) if _track_age_opt != null else "recent"
		out["target_size"] = String(_track_size_opt.get_selected_metadata()) if _track_size_opt != null else "single"
		out["counter_step"] = _track_counter_stepper.value() if _track_counter_stepper != null else 0
	elif _is_throw_check():
		out["terrain_scatter_override"] = _throw_terrain_override_cb != null and _throw_terrain_override_cb.button_pressed
		out["friendly_fire_risk"] = _throw_friendly_cb != null and _throw_friendly_cb.button_pressed
		out["restricted_melee_throw"] = _throw_restrict_cb != null and _throw_restrict_cb.button_pressed
	return out


func _refresh_preview() -> void:
	if _preview == null:
		return
	var total := _check.player_step + _stepper.value()
	var die := _rules.action_step_die(total) if _rules != null else "+d0"
	var wording := "ordinary"
	if _stepper.value() > 0:
		wording = "harder"
	elif _stepper.value() < 0:
		wording = "easier"
	_preview.text = "d20 %s   (%s, %d steps in total)" % [die, wording, total]


## The step the GM chose, for a caller that wants it without waiting.
func chosen_step() -> int:
	return 0 if _stepper == null else _stepper.value()


func _submit() -> void:
	close({
		"step": _stepper.value(),
		"reason": _reason_field.text.strip_edges(),
		"check_id": _check.check_id,
		"target_player_id": String(_recipient.get_selected_metadata()) if _recipient != null else "",
		"context_updates": _collect_context_updates(),
	})
