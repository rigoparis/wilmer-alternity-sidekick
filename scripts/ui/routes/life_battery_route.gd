extends RouteScene
##
## Add or fill a Necromancy Life Battery (Beyond Science pp. 31, 33).
## Each mortal point of the trapped victim provides 1 FX energy point; each
## draw forces the trapped spirit to make a Stamina-endurance check or dissipate.
##

var _palette: ThemePalette
var _mode: String = "add"
var _batteries: Array = []

var _battery_picker: OptionButton
var _label_field: LineEdit
var _victim_field: LineEdit
var _mortal_spin: SpinBox
var _endurance_spin: SpinBox
var _warning_lbl: Label


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func title() -> String:
	return "Fill Life Battery" if _mode == "fill" else "Add Life Battery"


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_mode = String(props.get("mode", "add"))
	_batteries = props.get("batteries", []) if typeof(props.get("batteries")) == TYPE_ARRAY else []
	var target_battery_id := String(props.get("battery_id", "")).strip_edges()

	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8, true))
	add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	panel.add_child(margin)

	var outer := VBoxContainer.new()
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_theme_constant_override("separation", Widgets.GAP_ROW)
	margin.add_child(outer)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", Widgets.GAP_ROW)
	scroll.add_child(box)

	var heading := Widgets.text(box, title(), _palette, Widgets.FONT_SECTION_TITLE, _palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	var note := Widgets.muted_text(
		box,
		"Each mortal point of the trapped victim grants 1 FX energy point. Each draw forces the spirit to pass a Stamina–endurance check (+d0) or dissipate (Beyond Science, pp. 31, 33).",
		_palette,
		Widgets.FONT_CAPTION
	)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.custom_minimum_size = Vector2(1, 0)

	if _mode == "fill" and not _batteries.is_empty():
		Widgets.text(box, "Target Life Battery", _palette, Widgets.FONT_DETAIL)
		_battery_picker = OptionButton.new()
		_battery_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_battery_picker.custom_minimum_size = Vector2(1, 40)
		_battery_picker.fit_to_longest_item = false
		_battery_picker.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_battery_picker.add_item("Create a new life battery", 0)
		_battery_picker.set_item_metadata(0, "")
		var sel := 0
		for i in _batteries.size():
			var b: Dictionary = _batteries[i]
			var bid := String(b.get("id", ""))
			var full := not bool(b.get("dissipated", true)) and AlternityNum.as_int(b.get("remaining_fx", 0)) > 0
			var status := "FILLED — backfire risk!" if full else "Empty"
			_battery_picker.add_item("%s (%s)" % [String(b.get("label", "Battery")), status], i + 1)
			_battery_picker.set_item_metadata(i + 1, bid)
			if not target_battery_id.is_empty() and bid == target_battery_id:
				sel = i + 1
		_battery_picker.select(sel)
		_battery_picker.item_selected.connect(func(_i: int): _refresh_warning())
		box.add_child(_battery_picker)

	Widgets.text(box, "Container Label", _palette, Widgets.FONT_DETAIL)
	_label_field = LineEdit.new()
	_label_field.placeholder_text = "e.g. Obsidian Vial, Soul Gem"
	_label_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_label_field.custom_minimum_size = Vector2(1, 40)
	box.add_child(_label_field)

	Widgets.text(box, "Trapped Victim Name (leave blank for empty container)", _palette, Widgets.FONT_DETAIL)
	_victim_field = LineEdit.new()
	_victim_field.placeholder_text = "e.g. Guard, Raider"
	_victim_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_victim_field.custom_minimum_size = Vector2(1, 40)
	box.add_child(_victim_field)

	Widgets.text(box, "Victim Mortal Points (= FX Capacity)", _palette, Widgets.FONT_DETAIL)
	_mortal_spin = SpinBox.new()
	_mortal_spin.min_value = 0 if _mode == "add" else 1
	_mortal_spin.max_value = 30
	_mortal_spin.value = 6 if _mode == "fill" else 0
	_mortal_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mortal_spin.custom_minimum_size = Vector2(1, 40)
	box.add_child(_mortal_spin)

	Widgets.text(box, "Trapped Spirit Stamina–Endurance Score (Ordinary)", _palette, Widgets.FONT_DETAIL)
	_endurance_spin = SpinBox.new()
	_endurance_spin.min_value = 1
	_endurance_spin.max_value = 30
	_endurance_spin.value = 10
	_endurance_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_endurance_spin.custom_minimum_size = Vector2(1, 40)
	box.add_child(_endurance_spin)

	_warning_lbl = Widgets.text(box, "", _palette, Widgets.FONT_CAPTION, _palette.warning)
	_warning_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_warning_lbl.custom_minimum_size = Vector2(1, 0)
	_warning_lbl.hide()
	_refresh_warning()

	var confirm := Button.new()
	confirm.name = "ConfirmLifeBatteryButton"
	confirm.text = "Trap spirit in battery" if _mode == "fill" else "Save life battery"
	confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	confirm.custom_minimum_size = Vector2(1, 44)
	confirm.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
	confirm.pressed.connect(func():
		var chosen_id := ""
		if _battery_picker != null:
			chosen_id = String(_battery_picker.get_selected_metadata())
		close({
			"battery_id": chosen_id,
			"label": _label_field.text.strip_edges(),
			"victim_name": _victim_field.text.strip_edges(),
			"mortal_points": int(_mortal_spin.value),
			"endurance_score": int(_endurance_spin.value),
		}))
	outer.add_child(confirm)

	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.custom_minimum_size = Vector2(1, 40)
	cancel.pressed.connect(func(): close(null))
	outer.add_child(cancel)


func _refresh_warning() -> void:
	if _warning_lbl == null or _battery_picker == null:
		return
	var bid := String(_battery_picker.get_selected_metadata())
	var is_full := false
	for b in _batteries:
		if String(b.get("id", "")) == bid:
			is_full = not bool(b.get("dissipated", true)) and AlternityNum.as_int(b.get("remaining_fx", 0)) > 0
			break
	if is_full:
		_warning_lbl.text = "Warning: This life battery already holds a spirit! Inserting another spirit inflicts a Necromancy Critical Failure backfire on the caster and has no effect on the target (Beyond Science, p. 33)."
		_warning_lbl.show()
	else:
		_warning_lbl.hide()
