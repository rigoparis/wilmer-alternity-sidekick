extends RouteScene
##
## Pick a manual-backed companion template (after a successful summon/animation
## cast or from the Summary Companions card). Enforces spell-scoped control pool
## limits with a clear warning + GM/player override rather than a hard block.
##

var _palette: ThemePalette
var _rules: AlternityRules
var _character: Dictionary = {}
var _templates: Array = []
var _selected_template_id: String = ""
var _default_duration: String = ""
var _source_filter: String = ""

var _template_picker: OptionButton
var _name_field: LineEdit
var _count_spin: SpinBox
var _duration_field: LineEdit
var _commands_field: LineEdit
var _preview_label: Label
var _warning_label: Label
var _confirm_btn: Button


func preferred_presentation() -> int:
	return UiRouter.Presentation.PAGE


func title() -> String:
	return "Add Companion"


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_rules = props.get("rules")
	_character = props.get("character", {})
	_source_filter = String(props.get("source_skill", "")).strip_edges()
	_default_duration = String(props.get("duration", "")).strip_edges()
	var custom_title := String(props.get("title", "")).strip_edges()

	if _rules != null and _rules.companions != null:
		_templates = _rules.companions.get_templates(_source_filter)
		if _templates.is_empty():
			_templates = _rules.companions.get_templates()

	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8, true))
	add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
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

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", Widgets.GAP_ROW)
	scroll.add_child(body)

	var heading := Widgets.text(body, custom_title if not custom_title.is_empty() else title(), _palette, Widgets.FONT_SECTION_TITLE, _palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	var subtitle := String(props.get("subtitle", "")).strip_edges()
	if not subtitle.is_empty():
		var sub_lbl := Widgets.muted_text(body, subtitle, _palette, Widgets.FONT_CAPTION)
		sub_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub_lbl.custom_minimum_size = Vector2(1, 0)

	Widgets.text(body, "Creature Template", _palette, Widgets.FONT_DETAIL)
	_template_picker = OptionButton.new()
	_template_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_template_picker.custom_minimum_size = Vector2(1, 42)
	_template_picker.fit_to_longest_item = false
	_template_picker.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	for i in _templates.size():
		var t: Dictionary = _templates[i]
		_template_picker.add_item(String(t.get("name", "Creature")), i)
	if not _templates.is_empty():
		_template_picker.select(0)
		_selected_template_id = String(_templates[0].get("id", ""))
	_template_picker.item_selected.connect(func(idx: int):
		if idx >= 0 and idx < _templates.size():
			_selected_template_id = String(_templates[idx].get("id", ""))
			if _name_field != null:
				_name_field.placeholder_text = String(_templates[idx].get("name", "Companion"))
			_refresh_preview())
	body.add_child(_template_picker)

	_preview_label = Widgets.muted_text(body, "", _palette, Widgets.FONT_CAPTION)
	_preview_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview_label.custom_minimum_size = Vector2(1, 0)

	Widgets.text(body, "Name (optional)", _palette, Widgets.FONT_DETAIL)
	_name_field = LineEdit.new()
	_name_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_name_field.custom_minimum_size = Vector2(1, 40)
	if not _templates.is_empty():
		_name_field.placeholder_text = String(_templates[0].get("name", "Companion"))
	body.add_child(_name_field)

	Widgets.text(body, "Count", _palette, Widgets.FONT_DETAIL)
	_count_spin = SpinBox.new()
	_count_spin.min_value = 1
	_count_spin.max_value = 20
	_count_spin.value = maxi(1, AlternityNum.as_int(props.get("count", 1), 1))
	_count_spin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_count_spin.custom_minimum_size = Vector2(1, 40)
	_count_spin.value_changed.connect(func(_v: float): _refresh_preview())
	body.add_child(_count_spin)

	Widgets.text(body, "Duration", _palette, Widgets.FONT_DETAIL)
	_duration_field = LineEdit.new()
	_duration_field.text = _default_duration
	_duration_field.placeholder_text = "e.g. 1 day, 1 week, 20 minutes"
	_duration_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_duration_field.custom_minimum_size = Vector2(1, 40)
	body.add_child(_duration_field)

	Widgets.text(body, "Commands / Notes", _palette, Widgets.FONT_DETAIL)
	_commands_field = LineEdit.new()
	_commands_field.placeholder_text = "e.g. Guard, Attack, Walk"
	_commands_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_commands_field.custom_minimum_size = Vector2(1, 40)
	body.add_child(_commands_field)

	_warning_label = Widgets.text(body, "", _palette, Widgets.FONT_CAPTION, _palette.warning)
	_warning_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_warning_label.custom_minimum_size = Vector2(1, 0)
	_warning_label.hide()

	_confirm_btn = Button.new()
	_confirm_btn.name = "AddCompanionConfirmButton"
	_confirm_btn.text = "Add companion"
	_confirm_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_confirm_btn.custom_minimum_size = Vector2(1, 44)
	_confirm_btn.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
	_confirm_btn.pressed.connect(_on_confirm)
	outer.add_child(_confirm_btn)

	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.custom_minimum_size = Vector2(1, 40)
	cancel.pressed.connect(func(): close(null))
	outer.add_child(cancel)

	_refresh_preview()


func _refresh_preview() -> void:
	if _rules == null or _rules.companions == null or _selected_template_id.is_empty():
		return
	var preview: Dictionary = _rules.companions.create_from_template(_character, _selected_template_id, {
		"count": int(_count_spin.value) if _count_spin != null else 1,
	})
	if preview.is_empty():
		return
	var dur: Dictionary = preview.get("durability", {})
	var ac: Dictionary = preview.get("action_check", {})
	var bonus := AlternityNum.as_int(preview.get("durability_bonus_applied", 0))
	var bonus_str := " (includes +%d More Durable Zombies ⊗)" % bonus if bonus > 0 else ""
	var atk_parts: Array = []
	for atk in preview.get("attacks", []):
		atk_parts.append("%s %d/%d/%d (%s %s)" % [
			String(atk.get("name", "Attack")),
			AlternityNum.as_int(atk.get("ordinary", 0)),
			AlternityNum.as_int(atk.get("good", 0)),
			AlternityNum.as_int(atk.get("amazing", 0)),
			String(atk.get("damage", "")),
			String(atk.get("type", "")),
		])
	var def: Dictionary = preview.get("defenses", {})
	var lines: Array = [
		"Durability: %ds / %dw / %dm / %df%s" % [
			AlternityNum.as_int(dur.get("stun", 0)),
			AlternityNum.as_int(dur.get("wound", 0)),
			AlternityNum.as_int(dur.get("mortal", 0)),
			AlternityNum.as_int(dur.get("fatigue", 0)),
			bonus_str,
		],
		"Action Check: %d+ / %d / %d / %d  •  #Actions: %d  •  Move: %s" % [
			AlternityNum.as_int(ac.get("marginal", 0)),
			AlternityNum.as_int(ac.get("ordinary", 0)),
			AlternityNum.as_int(ac.get("good", 0)),
			AlternityNum.as_int(ac.get("amazing", 0)),
			AlternityNum.as_int(preview.get("actions", 1)),
			String(preview.get("move", "-")),
		],
		"Attacks: %s" % (", ".join(atk_parts) if not atk_parts.is_empty() else "None"),
		"Armor: LI %s / HI %s / En %s  •  RM: %+d melee / %+d ranged" % [
			String(def.get("armor_li", "0")),
			String(def.get("armor_hi", "0")),
			String(def.get("armor_en", "0")),
			AlternityNum.as_int(def.get("melee_rm", 0)),
			AlternityNum.as_int(def.get("ranged_rm", 0)),
		],
		"Source: %s" % String(preview.get("source", "")),
	]
	_preview_label.text = "\n".join(lines)

	var qty := int(_count_spin.value) if _count_spin != null else 1
	var cap: Dictionary = _rules.companions.check_pool_capacity(_character, _selected_template_id, qty)
	if not bool(cap.get("within_limit", true)):
		_warning_label.text = String(cap.get("warning", "Exceeds control limit."))
		_warning_label.show()
		_confirm_btn.text = "Override limit & add"
	else:
		_warning_label.hide()
		_confirm_btn.text = "Add companion"


func _on_confirm() -> void:
	if _selected_template_id.is_empty():
		close(null)
		return
	close({
		"template_id": _selected_template_id,
		"name": _name_field.text.strip_edges() if _name_field != null else "",
		"count": int(_count_spin.value) if _count_spin != null else 1,
		"duration": _duration_field.text.strip_edges() if _duration_field != null else "",
		"commands": _commands_field.text.strip_edges() if _commands_field != null else "",
	})
