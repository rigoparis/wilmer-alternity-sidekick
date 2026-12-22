extends RouteScene
##
## Terrain Repertoire picker for Investigate–track (PHB p. 94).
##
## Rank 1 grants 1 terrain type; each additional rank grants 1 more.
## Closes with Array[String] of selected terrains, or null if cancelled.
##

var _palette: ThemePalette
var _slots: int = 1
var _selected: Array = []
var _checks: Dictionary = {}
var _custom_chips: HFlowContainer
var _custom_input: LineEdit
var _add_btn: Button
var _counter_lbl: Label


func title() -> String:
	return "Track Terrains"


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_slots = maxi(1, AlternityNum.as_int(props.get("slots", 1), 1))
	_selected.clear()
	var initial = props.get("terrains", [])
	if typeof(initial) == TYPE_ARRAY:
		for item in initial:
			var t := String(item).strip_edges()
			if not t.is_empty() and not _has_selected(t) and _selected.size() < _slots:
				_selected.append(t)
	_build()


func _has_selected(terrain_name: String) -> bool:
	var needle := terrain_name.strip_edges().to_lower()
	for s in _selected:
		if String(s).to_lower() == needle:
			return true
	return false


func _remove_selected(terrain_name: String) -> void:
	var needle := terrain_name.strip_edges().to_lower()
	for i in range(_selected.size() - 1, -1, -1):
		if String(_selected[i]).to_lower() == needle:
			_selected.remove_at(i)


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

	var heading := Widgets.text(root_col, "Track Terrain Repertoire", _palette, Widgets.FONT_SECTION_TITLE, _palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	_counter_lbl = Widgets.muted_text(root_col, "", _palette, Widgets.FONT_CAPTION)
	_counter_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_counter_lbl.custom_minimum_size = Vector2(1, 0)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root_col.add_child(scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", Widgets.GAP_ROW)
	scroll.add_child(body)

	var std_sec := Widgets.section(body, "Standard Terrains", _palette)
	_checks.clear()
	for t_name in AlternityRulesTrack.STANDARD_TERRAINS:
		var cb := Widgets.toggle_row(std_sec, String(t_name), _has_selected(String(t_name)), _palette, true, true)
		cb.name = "TerrainToggle_" + String(t_name).to_lower().replace(" ", "_").replace("/", "_")
		cb.toggled.connect(func(on: bool): _on_standard_toggled(String(t_name), on))
		_checks[String(t_name)] = cb

	var custom_sec := Widgets.section(body, "Custom / GM-Approved Terrain", _palette)
	var add_row := HBoxContainer.new()
	add_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	custom_sec.add_child(add_row)

	_custom_input = LineEdit.new()
	_custom_input.name = "CustomTerrainInput"
	_custom_input.placeholder_text = "e.g. Zero-G Hull, Volcanic Caves"
	_custom_input.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_custom_input.custom_minimum_size = Vector2(1, 38)
	_custom_input.text_submitted.connect(func(_t: String): _on_add_custom())
	add_row.add_child(_custom_input)

	_add_btn = Button.new()
	_add_btn.name = "AddCustomTerrainButton"
	_add_btn.text = "Add"
	_add_btn.custom_minimum_size = Vector2(72, 38)
	_add_btn.clip_text = false
	_add_btn.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	Widgets.apply_button_style(_add_btn, _palette.surface_soft, _palette.accent, 6)
	_add_btn.add_theme_color_override("font_color", _palette.accent)
	_add_btn.pressed.connect(_on_add_custom)
	add_row.add_child(_add_btn)

	_custom_chips = HFlowContainer.new()
	_custom_chips.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_custom_chips.add_theme_constant_override("h_separation", Widgets.GAP_TIGHT)
	_custom_chips.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	custom_sec.add_child(_custom_chips)

	var actions := HBoxContainer.new()
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("separation", Widgets.GAP_ROW)
	root_col.add_child(actions)

	var cancel := Button.new()
	cancel.name = "CancelTerrainsButton"
	cancel.text = "Cancel"
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.custom_minimum_size = Vector2(1, 42)
	Widgets.apply_button_style(cancel, _palette.surface_soft, _palette.border, 6)
	cancel.pressed.connect(func(): close(null))
	actions.add_child(cancel)

	var save := Button.new()
	save.name = "SaveTerrainsButton"
	save.text = "Save Terrains"
	save.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	save.custom_minimum_size = Vector2(1, 42)
	Widgets.apply_button_style(save, _palette.surface_soft, _palette.accent, 6)
	save.add_theme_color_override("font_color", _palette.accent)
	save.pressed.connect(func(): close(_selected.duplicate()))
	actions.add_child(save)

	_refresh()


func _on_standard_toggled(terrain_name: String, on: bool) -> void:
	if on:
		if not _has_selected(terrain_name) and _selected.size() < _slots:
			_selected.append(terrain_name)
	else:
		_remove_selected(terrain_name)
	_refresh()


func _on_add_custom() -> void:
	if _custom_input == null:
		return
	var text := _custom_input.text.strip_edges()
	if text.is_empty() or _has_selected(text) or _selected.size() >= _slots:
		return
	_selected.append(text)
	_custom_input.text = ""
	_refresh()


func _refresh() -> void:
	var full := _selected.size() >= _slots
	if _counter_lbl != null:
		_counter_lbl.text = "%d of %d terrain slot%s selected (-1 step in repertoire, +1 step outside; PHB p. 94)." % [
			_selected.size(), _slots, "" if _slots == 1 else "s"
		]
	for t_name in _checks:
		var cb: CheckBox = _checks[t_name]
		if cb == null:
			continue
		var owned := _has_selected(String(t_name))
		cb.set_pressed_no_signal(owned)
		cb.disabled = full and not owned
	if _add_btn != null:
		_add_btn.disabled = full
	if _custom_chips != null:
		for child in _custom_chips.get_children():
			child.hide()
			child.queue_free()
		var std_lower: Array = []
		for s in AlternityRulesTrack.STANDARD_TERRAINS:
			std_lower.append(String(s).to_lower())
		for item in _selected:
			if std_lower.has(String(item).to_lower()):
				continue
			var chip := Button.new()
			chip.text = "%s ×" % String(item)
			chip.custom_minimum_size = Vector2(0, 32)
			chip.clip_text = false
			chip.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
			Widgets.apply_button_style(chip, _palette.surface_soft, _palette.accent, 6)
			chip.add_theme_color_override("font_color", _palette.accent)
			var t_copy := String(item)
			chip.pressed.connect(func():
				_remove_selected(t_copy)
				_refresh())
			_custom_chips.add_child(chip)
