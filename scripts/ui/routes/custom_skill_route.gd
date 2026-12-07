extends RouteScene
##
## Create a custom broad or specialty skill for the current character.
##
## Closes with a skill definition Dictionary on confirm, or null on cancel.
##

const ABILITIES := ["STR", "DEX", "CON", "INT", "WIL", "PER"]

var _palette: ThemePalette
var _rules: AlternityRules
var _character: Dictionary = {}

var _skill_type: String = "specialty"
var _cost_touched: bool = false
var _broad_options: Array = []

var _specialty_btn: Button
var _broad_btn: Button
var _name_field: LineEdit
var _parent_box: VBoxContainer
var _parent_picker: OptionButton
var _parent_ability_note: Label
var _ability_box: VBoxContainer
var _ability_picker: OptionButton
var _cost_stepper: NumberStepper
var _description_field: TextEdit
var _error_label: Label


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_rules = props.get("rules", null)
	var character = props.get("character", {})
	_character = character if typeof(character) == TYPE_DICTIONARY else {}
	_build()


func preferred_presentation() -> int:
	return UiRouter.Presentation.SHEET


func title() -> String:
	return "New Custom Skill"


func _build() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8, true))
	add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
	panel.add_child(margin)

	var root_box := VBoxContainer.new()
	root_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root_box.add_theme_constant_override("separation", Widgets.GAP_ROW)
	margin.add_child(root_box)

	var heading := Label.new()
	heading.text = "New Custom Skill"
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)
	heading.add_theme_color_override("font_color", _palette.accent)
	heading.add_theme_font_size_override("font_size", Widgets.FONT_SECTION_TITLE)
	root_box.add_child(heading)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root_box.add_child(scroll)

	var scroll_margin := MarginContainer.new()
	scroll_margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll_margin.add_theme_constant_override("margin_right", Widgets.PAD_PANEL)
	scroll.add_child(scroll_margin)

	var form := VBoxContainer.new()
	form.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	form.add_theme_constant_override("separation", Widgets.GAP_ROW)
	scroll_margin.add_child(form)

	# 1. Skill type
	_add_field_label(form, "Skill type")
	var type_row := HBoxContainer.new()
	type_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	type_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
	form.add_child(type_row)

	_specialty_btn = _make_type_button("Specialty skill", "specialty")
	type_row.add_child(_specialty_btn)
	_broad_btn = _make_type_button("Broad skill", "broad")
	type_row.add_child(_broad_btn)

	# 2. Skill name
	_add_field_label(form, "Name")
	_name_field = LineEdit.new()
	_name_field.name = "CustomSkillName"
	_name_field.placeholder_text = "e.g. Xenobiology"
	_name_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_field.custom_minimum_size = Vector2(1, 42)
	_name_field.text_changed.connect(func(_t: String):
		if _error_label != null:
			_error_label.visible = false)
	form.add_child(_name_field)

	# 3. Parent broad skill (for specialty skills)
	_parent_box = VBoxContainer.new()
	_parent_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_parent_box.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	form.add_child(_parent_box)

	_add_field_label(_parent_box, "Parent broad skill")
	_parent_picker = OptionButton.new()
	_parent_picker.name = "CustomSkillParent"
	_parent_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_parent_picker.custom_minimum_size = Vector2(1, 42)
	_parent_picker.clip_text = true
	_parent_picker.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_populate_broad_options()
	_parent_picker.item_selected.connect(func(_idx: int): _sync_visibility())
	_parent_box.add_child(_parent_picker)

	_parent_ability_note = Widgets.muted_text(_parent_box, "", _palette, Widgets.FONT_CAPTION)

	# 4. Governing ability (for broad skills or standalone specialties)
	_ability_box = VBoxContainer.new()
	_ability_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ability_box.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	form.add_child(_ability_box)

	_add_field_label(_ability_box, "Governing ability")
	_ability_picker = OptionButton.new()
	_ability_picker.name = "CustomSkillAbility"
	_ability_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ability_picker.custom_minimum_size = Vector2(1, 42)
	_ability_picker.clip_text = true
	_ability_picker.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	for i in ABILITIES.size():
		var code := String(ABILITIES[i])
		var full := String(AlternityRules.ABILITY_NAMES.get(code, code))
		_ability_picker.add_item("%s (%s)" % [full, code], i)
	_ability_picker.select(3) # INT
	_ability_box.add_child(_ability_picker)

	# 5. Cost (SP)
	_cost_stepper = NumberStepper.new()
	_cost_stepper.name = "CustomSkillCost"
	form.add_child(_cost_stepper)
	_cost_stepper.setup(_palette, "Cost (SP)", 3, 1, 20)
	_cost_stepper.value_changed.connect(func(_v: int): _cost_touched = true)

	# 6. Description
	_add_field_label(form, "Description")
	_description_field = TextEdit.new()
	_description_field.name = "CustomSkillDescription"
	_description_field.placeholder_text = "What this skill covers and how it is used..."
	_description_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_description_field.custom_minimum_size = Vector2(1, 96)
	_description_field.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	form.add_child(_description_field)

	_error_label = Label.new()
	_error_label.text = ""
	_error_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_error_label.custom_minimum_size = Vector2(1, 0)
	_error_label.add_theme_color_override("font_color", _palette.warning)
	_error_label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	_error_label.visible = false
	form.add_child(_error_label)

	# Actions
	var actions := HBoxContainer.new()
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("separation", Widgets.GAP_ROW)
	root_box.add_child(actions)

	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.custom_minimum_size = Vector2(1, 44)
	cancel.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.border, 6))
	cancel.pressed.connect(func(): close(null))
	actions.add_child(cancel)

	var confirm := Button.new()
	confirm.name = "AddCustomSkillConfirm"
	confirm.text = "Add Skill"
	confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	confirm.custom_minimum_size = Vector2(1, 44)
	confirm.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
	confirm.pressed.connect(_submit)
	actions.add_child(confirm)

	_sync_type_buttons()
	_sync_visibility()
	_name_field.grab_focus.call_deferred()


func _add_field_label(parent: Container, text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.add_theme_color_override("font_color", _palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)
	return label


func _make_type_button(label_text: String, type_id: String) -> Button:
	var btn := Button.new()
	btn.name = "SkillType_" + type_id
	btn.text = label_text
	btn.toggle_mode = true
	btn.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.custom_minimum_size = Vector2(1, 40)
	btn.pressed.connect(func(): _set_skill_type(type_id))
	return btn


func _set_skill_type(type_id: String) -> void:
	_skill_type = type_id
	if not _cost_touched and _cost_stepper != null:
		_cost_stepper.set_value_silent(5 if type_id == "broad" else 3)
	_sync_type_buttons()
	_sync_visibility()


func _sync_type_buttons() -> void:
	if _specialty_btn != null:
		_specialty_btn.button_pressed = _skill_type == "specialty"
	if _broad_btn != null:
		_broad_btn.button_pressed = _skill_type == "broad"


func _populate_broad_options() -> void:
	_broad_options.clear()
	_parent_picker.clear()
	_broad_options.append({"id": -1, "name": "None (standalone)", "stat": ""})
	_parent_picker.add_item("None (standalone)", 0)

	if _rules == null:
		_parent_picker.select(0)
		return

	var broads: Array = _rules.broad_skills_for_character(_character)
	for broad in broads:
		if typeof(broad) != TYPE_DICTIONARY:
			continue
		if _rules.is_psionic_skill(broad):
			continue
		if not _rules.is_entry_available(_character, broad):
			continue
		var idx := _broad_options.size()
		_broad_options.append(broad)
		var b_name := String(broad.get("name", ""))
		var b_stat := String(broad.get("stat", ""))
		_parent_picker.add_item("%s (%s)" % [b_name, b_stat], idx)

	_parent_picker.select(0)


func _selected_parent_broad() -> Dictionary:
	if _parent_picker == null:
		return {}
	var idx := _parent_picker.selected
	if idx < 0 or idx >= _broad_options.size():
		return {}
	return _broad_options[idx]


func _sync_visibility() -> void:
	var is_specialty := _skill_type == "specialty"
	if _parent_box != null:
		_parent_box.visible = is_specialty
	var parent := _selected_parent_broad()
	var has_parent := is_specialty and AlternityNum.as_int(parent.get("id", -1), -1) >= 0
	if _ability_box != null:
		_ability_box.visible = not has_parent
	if _parent_ability_note != null:
		_parent_ability_note.visible = has_parent
		if has_parent:
			var stat := String(parent.get("stat", "INT"))
			var full := String(AlternityRules.ABILITY_NAMES.get(stat, stat))
			_parent_ability_note.text = "Uses %s (%s) from %s." % [full, stat, String(parent.get("name", ""))]


func _submit() -> void:
	var skill_name := _name_field.text.strip_edges() if _name_field != null else ""
	if skill_name.is_empty():
		if _error_label != null:
			_error_label.text = "Enter a skill name."
			_error_label.visible = true
		return

	var broad_id := -1
	var ability := String(ABILITIES[clampi(_ability_picker.selected, 0, ABILITIES.size() - 1)])
	if _skill_type == "specialty":
		var parent := _selected_parent_broad()
		var p_id := AlternityNum.as_int(parent.get("id", -1), -1)
		if p_id >= 0:
			broad_id = p_id
			var p_stat := String(parent.get("stat", ability)).strip_edges().to_upper()
			if ABILITIES.has(p_stat):
				ability = p_stat

	var cost := _cost_stepper.value() if _cost_stepper != null else (5 if _skill_type == "broad" else 3)
	var description := _description_field.text.strip_edges() if _description_field != null else ""

	close({
		"name": skill_name,
		"type": _skill_type,
		"stat": ability,
		"broad_id": broad_id,
		"base_price": cost,
		"description": description,
		"untrained": true,
	})
