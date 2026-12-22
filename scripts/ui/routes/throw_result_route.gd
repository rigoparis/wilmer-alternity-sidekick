extends RouteScene
##
## Post-throw Table P20 Accuracy & Scatter resolver (PHB pp. 57, 67; GMG p. 47).
##
## Displays whether the throw landed On Target (within the 2 m hex) or missed
## by X metres, and lets the thrower roll physical Scatter (1d12 clock-face or
## 1d4 simple) on the dice tray when miss distance > 0.
##

var _palette: ThemePalette
var _rules: AlternityRules
var _checks: CheckRunner
var _throw_plan: Dictionary = {}
var _accuracy: Dictionary = {}
var _degree: String = ""

var _scatter_lbl: Label
var _d12_btn: Button
var _d4_btn: Button


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func title() -> String:
	return "Throw Result"


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_rules = props.get("rules")
	_checks = props.get("checks")
	_throw_plan = props.get("throw_plan", {}) if typeof(props.get("throw_plan")) == TYPE_DICTIONARY else {}
	_degree = String(props.get("degree", "Failure"))
	var band := String(_throw_plan.get("band", "short"))
	_accuracy = _rules.combat.thrown_accuracy(_degree, band) if _rules != null else {"miss_m": 0, "on_target": true, "summary": "On target."}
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

	var obj_name := String(_throw_plan.get("object_name", "Thrown object"))
	var heading := Widgets.text(box, obj_name, _palette, Widgets.FONT_SECTION_TITLE, _palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	var meta := "%s range (%d m)  ·  Result: %s" % [
		String(_throw_plan.get("band", "short")).capitalize(),
		AlternityNum.as_int(_throw_plan.get("distance_m", 0)),
		_degree.capitalize(),
	]
	var target_name := String(_throw_plan.get("target_name", "")).strip_edges()
	if not target_name.is_empty():
		meta += "  ·  Aim: %s" % target_name
	var meta_lbl := Widgets.muted_text(box, meta, _palette, Widgets.FONT_CAPTION)
	meta_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	meta_lbl.custom_minimum_size = Vector2(1, 0)

	Widgets.separator(box, _palette)

	var on_target := bool(_accuracy.get("on_target", false))
	var miss_m := AlternityNum.as_int(_accuracy.get("miss_m", 0))
	var outcome_title := "ON TARGET!" if on_target else "MISSED BY %d METRES" % miss_m
	var outcome_lbl := Widgets.text(
		box,
		outcome_title,
		_palette,
		Widgets.FONT_SUBHEADING,
		_palette.accent if on_target else _palette.warning
	)
	outcome_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	outcome_lbl.custom_minimum_size = Vector2(1, 0)

	var detail_text := String(_accuracy.get("summary", ""))
	var is_area := bool(_throw_plan.get("is_area", false))
	if on_target:
		var dmg := String(_throw_plan.get("damage", "")).strip_edges()
		if not dmg.is_empty():
			detail_text += "\nDamage O/G/A: %s (%s)." % [dmg, String(_throw_plan.get("damage_type", "LI/O"))]
		if is_area:
			detail_text += "\nTargets in the blast radius may spend an action to Hit the Deck (Acrobatics–dodge) to reduce damage by one grade."
	elif not is_area:
		detail_text += "\nFor a direct thrown weapon, any miss distance > 0 misses the target. Roll scatter below only if where it lands matters."
	else:
		detail_text += "\nRoll scatter below to determine where the area-effect / grenade lands (%d m off-target)." % miss_m

	var detail_lbl := Widgets.text(box, detail_text, _palette, Widgets.FONT_DETAIL)
	detail_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail_lbl.custom_minimum_size = Vector2(1, 0)

	if not on_target and bool(_throw_plan.get("friendly_fire_risk", false)):
		var ff_lbl := Widgets.text(
			box,
			"GM Friendly Fire Note (GMG p. 46): An ally is adjacent in melee — GM adjudicates whether the missed throw hits the ally.",
			_palette,
			Widgets.FONT_CAPTION,
			_palette.warning
		)
		ff_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ff_lbl.custom_minimum_size = Vector2(1, 0)

	if not on_target and bool(_throw_plan.get("terrain_scatter_override", false)):
		var ov_panel := PanelContainer.new()
		ov_panel.name = "ThrowTerrainOverrideCard"
		ov_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		ov_panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface_soft, _palette.warning, 6, true))
		box.add_child(ov_panel)
		var ov_margin := MarginContainer.new()
		for side in ["left", "right", "top", "bottom"]:
			ov_margin.add_theme_constant_override("margin_" + side, 10)
		ov_panel.add_child(ov_margin)
		var ov_lbl := Widgets.text(
			ov_margin,
			"GM Terrain Override (GMG p. 47): Tight opening / wall geometry overrides random scatter — the object bounces off the surface and lands/detonates just outside.",
			_palette,
			Widgets.FONT_DETAIL,
			_palette.warning
		)
		ov_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		ov_lbl.custom_minimum_size = Vector2(1, 0)

	if not on_target and miss_m > 0:
		Widgets.separator(box, _palette)
		var sc_title := Widgets.text(box, "Scatter Direction", _palette, Widgets.FONT_DETAIL, _palette.accent)
		sc_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sc_title.custom_minimum_size = Vector2(1, 0)

		var sc_row := HBoxContainer.new()
		sc_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sc_row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
		box.add_child(sc_row)

		_d12_btn = Button.new()
		_d12_btn.name = "RollScatterD12Button"
		_d12_btn.text = "Roll 1d12 (Clock)"
		_d12_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_d12_btn.custom_minimum_size = Vector2(1, 38)
		_d12_btn.clip_text = true
		_d12_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		Widgets.apply_button_style(_d12_btn, _palette.surface_soft, _palette.accent, 6)
		_d12_btn.add_theme_color_override("font_color", _palette.accent)
		_d12_btn.pressed.connect(func(): _roll_scatter("d12"))
		sc_row.add_child(_d12_btn)

		_d4_btn = Button.new()
		_d4_btn.name = "RollScatterD4Button"
		_d4_btn.text = "Roll 1d4 (Simple)"
		_d4_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_d4_btn.custom_minimum_size = Vector2(1, 38)
		_d4_btn.clip_text = true
		_d4_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		Widgets.apply_button_style(_d4_btn, _palette.surface_soft, _palette.border, 6)
		_d4_btn.pressed.connect(func(): _roll_scatter("d4"))
		sc_row.add_child(_d4_btn)

		_scatter_lbl = Widgets.muted_text(
			box,
			"GMG p. 47: 1d12 clock face (12 = directly past target, 6 = short) or PHB p. 57: 1d4 (1=Ahead, 2=Behind, 3=Left, 4=Right).",
			_palette,
			Widgets.FONT_CAPTION
		)
		_scatter_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		_scatter_lbl.custom_minimum_size = Vector2(1, 0)

	var done := Button.new()
	done.name = "CloseThrowResultButton"
	done.text = "Done"
	done.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	done.custom_minimum_size = Vector2(1, 42)
	done.clip_text = true
	Widgets.apply_button_style(done, _palette.surface_soft, _palette.accent, 6)
	done.add_theme_color_override("font_color", _palette.accent)
	done.pressed.connect(func(): close(_accuracy))
	root_col.add_child(done)


func _roll_scatter(method: String) -> void:
	if _rules == null:
		return
	var roll_val := 0
	if _checks != null:
		roll_val = await _checks.roll_notation("1" + method, "Scatter (%s)" % method)
		if not is_instance_valid(self) or roll_val <= 0:
			return
	else:
		roll_val = randi_range(1, 12 if method == "d12" else 4)
	var sc: Dictionary = _rules.combat.thrown_scatter_direction(roll_val, method)
	var miss_m := AlternityNum.as_int(_accuracy.get("miss_m", 0))
	_accuracy["scatter"] = sc
	if _scatter_lbl != null:
		_scatter_lbl.text = "Rolled %d (%s): Lands %d m off-target — %s." % [
			AlternityNum.as_int(sc.get("roll", roll_val)),
			method,
			miss_m,
			String(sc.get("direction", "")),
		]
		_scatter_lbl.add_theme_color_override("font_color", _palette.accent)
	if _d12_btn != null:
		_d12_btn.disabled = true
	if _d4_btn != null:
		_d4_btn.disabled = true
