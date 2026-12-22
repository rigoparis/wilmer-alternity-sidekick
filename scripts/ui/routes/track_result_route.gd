extends RouteScene
##
## Post-roll Investigate–track outcome resolver (PHB pp. 93–94; GMG p. 79).
##
## Displays:
##   * Follow mode: next-check interval (Ordinary 2, Good 3, Amazing 4 time
##     units), cumulative failure tracking (3 Failures -> Critical Failure),
##     half-movement reminder, and Stealth–shadow transition note.
##   * Obscure mode: counter-tracking step modifier (-3 to +3) for pursuers.
##

var _palette: ThemePalette
var _rules: AlternityRules
var _track_plan: Dictionary = {}
var _degree: String = ""
var _outcome: Dictionary = {}


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func title() -> String:
	return "Track Result"


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_rules = props.get("rules")
	_track_plan = props.get("track_plan", {}) if typeof(props.get("track_plan")) == TYPE_DICTIONARY else {}
	_degree = String(props.get("degree", "Failure"))
	var mode := String(_track_plan.get("mode", AlternityRulesTrack.MODE_FOLLOW))
	if _rules != null:
		if mode == AlternityRulesTrack.MODE_OBSCURE:
			_outcome = _rules.track.resolve_obscure_outcome(_degree)
		else:
			_outcome = _rules.track.resolve_follow_outcome(
				_degree,
				AlternityNum.as_int(_track_plan.get("prior_failures", 0)),
				String(_track_plan.get("time_unit", "minutes"))
			)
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

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root_col.add_child(scroll)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", Widgets.GAP_ROW)
	scroll.add_child(box)

	var mode := String(_track_plan.get("mode", AlternityRulesTrack.MODE_FOLLOW))
	var is_obscure := mode == AlternityRulesTrack.MODE_OBSCURE
	var heading := Widgets.text(
		box,
		"Obscure Trail (Counter-Tracking)" if is_obscure else "Follow Trail (Investigate–track)",
		_palette,
		Widgets.FONT_SECTION_TITLE,
		_palette.accent
	)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	var meta_parts: PackedStringArray = ["Result: %s" % _degree.capitalize()]
	var terrain := String(_track_plan.get("terrain", "")).strip_edges()
	if not terrain.is_empty():
		meta_parts.append("Terrain: %s" % terrain)
	if not is_obscure:
		var pace := String(_track_plan.get("pace", "")).strip_edges()
		if not pace.is_empty():
			meta_parts.append("Pace: %s" % pace.capitalize())
		var unit := String(_track_plan.get("time_unit", "minutes")).strip_edges()
		if not unit.is_empty():
			meta_parts.append("Scale: %s" % unit)
	var meta_lbl := Widgets.muted_text(box, "  ·  ".join(meta_parts), _palette, Widgets.FONT_CAPTION)
	meta_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	meta_lbl.custom_minimum_size = Vector2(1, 0)

	Widgets.separator(box, _palette)

	if is_obscure:
		var p_step := AlternityNum.as_int(_outcome.get("pursuer_step", 0))
		var headline := ("PURSUERS SUFFER %+d STEP" % p_step) if p_step > 0 else ("PURSUERS GAIN %d STEP BONUS" % p_step)
		var out_lbl := Widgets.text(
			box,
			headline,
			_palette,
			Widgets.FONT_SUBHEADING,
			_palette.accent if p_step > 0 else _palette.warning
		)
		out_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		out_lbl.custom_minimum_size = Vector2(1, 0)

		var detail := Widgets.text(box, String(_outcome.get("summary", "")), _palette, Widgets.FONT_DETAIL)
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.custom_minimum_size = Vector2(1, 0)
	else:
		var lost := bool(_outcome.get("lost", false))
		var permanent := bool(_outcome.get("permanent", false))
		var units := AlternityNum.as_int(_outcome.get("next_check_units", 0))
		var unit_name := String(_outcome.get("time_unit", "time units"))
		var failures := AlternityNum.as_int(_outcome.get("failures", 0))

		var headline := ""
		if permanent:
			headline = "TRAIL PERMANENTLY LOST"
		elif lost:
			headline = "TRAIL LOST (%d/%d FAILURES)" % [failures, AlternityRulesTrack.MAX_FAILURES]
		else:
			headline = "TRAIL LOCATED — FOLLOW FOR %d %s" % [units, unit_name.to_upper()]

		var out_lbl := Widgets.text(
			box,
			headline,
			_palette,
			Widgets.FONT_SUBHEADING,
			_palette.warning if lost else _palette.accent
		)
		out_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		out_lbl.custom_minimum_size = Vector2(1, 0)

		var detail := Widgets.text(box, String(_outcome.get("summary", "")), _palette, Widgets.FONT_DETAIL)
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.custom_minimum_size = Vector2(1, 0)

		if bool(_track_plan.get("physical_movement", false)) and not permanent:
			var move_note := Widgets.muted_text(
				box,
				"Movement penalty: While physically tracking, your speed is halved (50% of normal walking, driving, or riding rate; PHB p. 94).",
				_palette,
				Widgets.FONT_CAPTION
			)
			move_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			move_note.custom_minimum_size = Vector2(1, 0)

		if not lost:
			var shadow_note := Widgets.muted_text(
				box,
				"Tip (PHB p. 94): Once you spot the quarry, you may switch to Stealth–shadow to tail them unseen.",
				_palette,
				Widgets.FONT_CAPTION
			)
			shadow_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			shadow_note.custom_minimum_size = Vector2(1, 0)

	var done := Button.new()
	done.name = "CloseTrackResultButton"
	done.text = "Done"
	done.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	done.custom_minimum_size = Vector2(1, 42)
	done.clip_text = true
	Widgets.apply_button_style(done, _palette.surface_soft, _palette.accent, 6)
	done.add_theme_color_override("font_color", _palette.accent)
	done.pressed.connect(func(): close(_outcome))
	root_col.add_child(done)
