extends RouteScene
## Compact dialog showing strictly which dice were rolled and what faces came up.
## Renders only the recorded facts from the event; never consults today's character.

var _palette: ThemePalette
var _body: VBoxContainer


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func title() -> String:
	return "Dice rolled"


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())

	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8, true))
	add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.size_flags_vertical = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", Widgets.GAP_ROW)
	margin.add_child(column)

	var heading := Label.new()
	heading.text = title()
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)
	heading.add_theme_color_override("font_color", _palette.accent)
	heading.add_theme_font_size_override("font_size", Widgets.FONT_SECTION_TITLE)
	column.add_child(heading)

	var summary_text := String(props.get("summary", "")).strip_edges()
	if not summary_text.is_empty():
		var summary_lbl := Widgets.muted_text(column, summary_text, _palette, Widgets.FONT_CAPTION)
		summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		summary_lbl.custom_minimum_size = Vector2(1, 0)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)

	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	scroll.add_child(_body)

	var event: Dictionary = props.get("event", {})
	var payload: Variant = event.get("payload", {})
	var lines_added := 0
	if typeof(payload) == TYPE_DICTIONARY and not (payload as Dictionary).is_empty():
		lines_added = _render_payload(_body, payload as Dictionary)
	if lines_added == 0:
		Widgets.muted_text(_body, "No individual dice were recorded for this action.", _palette, Widgets.FONT_DETAIL)

	var done := Button.new()
	done.name = "DoneButton"
	done.text = "Done"
	done.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	done.custom_minimum_size = Vector2(0, 40)
	done.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
	done.pressed.connect(func(): close(null))
	column.add_child(done)


func _ready() -> void:
	_fit_dialog_height.call_deferred()


func _fit_dialog_height() -> void:
	if not is_instance_valid(self) or not is_instance_valid(_body):
		return
	var desired := _body.get_combined_minimum_size().y + 160.0
	custom_minimum_size.y = clampf(desired, 180.0, 480.0)
	size_hint_changed.emit()


func _section_heading(parent: Container, text: String) -> void:
	var lbl := Widgets.text(parent, text, _palette, Widgets.FONT_CAPTION, _palette.accent)
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.custom_minimum_size = Vector2(1, 0)


func _line(parent: Container, text: String) -> void:
	var label := Widgets.text(parent, text, _palette, Widgets.FONT_DETAIL)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)


func _render_payload(parent: Container, data: Dictionary) -> int:
	# CombatAttack payload: carries to_hit, damage_roll, armor_rolls, knockout_check inside `details`.
	var details_val: Variant = data.get("details", {})
	if typeof(details_val) == TYPE_DICTIONARY and not (details_val as Dictionary).is_empty():
		var details: Dictionary = details_val
		var count := 0
		var to_hit: Variant = details.get("to_hit", {})
		if typeof(to_hit) == TYPE_DICTIONARY and not (to_hit as Dictionary).is_empty():
			_section_heading(parent, "Attack roll")
			count += _render_check_bundle(parent, to_hit as Dictionary)
		var dmg_roll: Variant = details.get("damage_roll", {})
		if typeof(dmg_roll) == TYPE_DICTIONARY and not (dmg_roll as Dictionary).is_empty():
			_section_heading(parent, "Damage roll")
			count += _render_plain_roll(parent, dmg_roll as Dictionary)
		var armor_rolls: Variant = details.get("armor_rolls", [])
		if typeof(armor_rolls) == TYPE_ARRAY and not (armor_rolls as Array).is_empty():
			_section_heading(parent, "Armor soak")
			for roll in armor_rolls:
				if typeof(roll) == TYPE_DICTIONARY:
					count += _render_plain_roll(parent, roll as Dictionary)
		var ko_check: Variant = details.get("knockout_check", {})
		if typeof(ko_check) == TYPE_DICTIONARY and not (ko_check as Dictionary).is_empty():
			_section_heading(parent, "Knockout check")
			count += _render_check_bundle(parent, ko_check as Dictionary)
		var failure_roll: Variant = details.get("weapon_failure_roll", {})
		if typeof(failure_roll) == TYPE_DICTIONARY and not (failure_roll as Dictionary).is_empty():
			_section_heading(parent, "Weapon failure")
			count += _render_plain_roll(parent, failure_roll as Dictionary)
			var failure_info: Variant = details.get("weapon_failure", {})
			if typeof(failure_info) == TYPE_DICTIONARY and not (failure_info as Dictionary).is_empty():
				var result_label := String((failure_info as Dictionary).get("result", "")).replace("_", " ").strip_edges()
				var detail_text := String((failure_info as Dictionary).get("detail", "")).strip_edges()
				var summary := "%s: %s" % [result_label.capitalize(), detail_text] if not result_label.is_empty() and not detail_text.is_empty() else (detail_text if not detail_text.is_empty() else result_label.capitalize())
				if not summary.is_empty():
					Widgets.muted_text(parent, summary, _palette, Widgets.FONT_CAPTION)
		if count > 0:
			return count

	# Standard skill/FX/action check roll (CheckRunner._broadcast or NpcChecks._broadcast).
	if data.get("check") is Dictionary or data.get("control") is Dictionary or data.get("situation") is Dictionary:
		return _render_check_bundle(parent, data)

	# Standalone plain dice roll ({results: [...]} or {notation, dice, total}).
	return _render_plain_roll(parent, data)


func _render_check_bundle(parent: Container, data: Dictionary) -> int:
	var count := 0

	# Final graded total & degree from graded, check.result, or top-level result.
	# Older saved checks (e.g. knockout_check) store `control` and `situation` inside `result`.
	var graded: Dictionary = {}
	if data.get("graded") is Dictionary and not (data["graded"] as Dictionary).is_empty():
		graded = data["graded"]
	elif data.get("check") is Dictionary and (data["check"] as Dictionary).get("result") is Dictionary:
		graded = (data["check"] as Dictionary)["result"]
	elif data.get("result") is Dictionary and not (data["result"] as Dictionary).is_empty():
		graded = data["result"]

	# Control die can live at top-level (CheckRunner._broadcast), under `control`
	# (NpcChecks / to_hit), or nested inside `result.control` (older saved checks).
	var control: Dictionary = {}
	if data.get("control") is Dictionary and (data["control"] as Dictionary).has("dice"):
		control = data["control"]
	elif data.has("notation") and data.has("dice"):
		control = data
	elif graded.get("control") is Dictionary and (graded["control"] as Dictionary).has("dice"):
		control = graded["control"]

	if not control.is_empty():
		_line(parent, "Control %s" % _format_die_roll(control))
		count += 1

	var situation_val: Variant = data.get("situation", {})
	if not (typeof(situation_val) == TYPE_DICTIONARY and not (situation_val as Dictionary).is_empty()):
		situation_val = graded.get("situation", {})
	if typeof(situation_val) == TYPE_DICTIONARY and not (situation_val as Dictionary).is_empty():
		var situation: Dictionary = situation_val
		var sit_dice: Array = situation.get("dice", [])
		if not sit_dice.is_empty():
			_line(parent, "Situation %s" % _format_die_roll(situation))
			count += 1
		else:
			var sit_notation := String(situation.get("notation", "+d0")).strip_edges()
			if not sit_notation.is_empty():
				_line(parent, "Situation %s → 0" % sit_notation)
				count += 1

	if not graded.is_empty():
		var total_val: int = AlternityNum.as_int(graded.get("total", 0))
		var degree_str := String(graded.get("degree", "")).strip_edges()
		if not degree_str.is_empty():
			_line(parent, "Total: %d (%s)" % [total_val, degree_str])
		else:
			_line(parent, "Total: %d" % total_val)
		count += 1

	return count


func _render_plain_roll(parent: Container, data: Dictionary) -> int:
	var count := 0
	var outer_label := String(data.get("label", "")).strip_edges()
	var results_val: Variant = data.get("results", [])
	if typeof(results_val) == TYPE_ARRAY and not (results_val as Array).is_empty():
		for item in results_val:
			if typeof(item) == TYPE_DICTIONARY and (item as Dictionary).has("dice"):
				var entry: Dictionary = item
				var item_label := String(entry.get("label", outer_label)).strip_edges()
				var formatted := _format_die_roll(entry)
				_line(parent, "%s: %s" % [item_label, formatted] if not item_label.is_empty() else formatted)
				count += 1
		return count

	if data.has("dice") and data.has("notation"):
		var formatted := _format_die_roll(data)
		_line(parent, "%s: %s" % [outer_label, formatted] if not outer_label.is_empty() else formatted)
		count += 1
	return count


func _format_die_roll(roll: Dictionary) -> String:
	var notation := String(roll.get("notation", "")).strip_edges()
	var faces: Array[String] = []
	for face in roll.get("dice", []):
		faces.append(str(face))
	var total := AlternityNum.as_int(roll.get("total", 0))
	if notation.is_empty():
		return "[%s] → %d" % [", ".join(faces), total]
	return "%s: [%s] → %d" % [notation, ", ".join(faces), total]
