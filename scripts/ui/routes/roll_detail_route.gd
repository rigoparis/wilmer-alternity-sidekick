extends RouteScene
## Render the recorded facts only. Never consult today's character or re-roll.

var _palette: ThemePalette

func preferred_presentation() -> int:
	return UiRouter.Presentation.PAGE

func title() -> String:
	return "Roll breakdown"

func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8, true))
	add_child(panel)
	var column := VBoxContainer.new()
	column.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
	panel.add_child(margin)
	margin.add_child(column)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)
	_line(body, String(props.get("summary", "Recorded action")))
	var event: Dictionary = props.get("event", {})
	_render(body, event.get("payload", {}))
	var done := Button.new()
	done.text = "Done"
	done.custom_minimum_size.y = 42
	done.pressed.connect(func(): close(null))
	column.add_child(done)

func _line(parent: Container, text: String) -> void:
	var label := Widgets.text(parent, text, _palette, Widgets.FONT_DETAIL)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)

func _render(parent: Container, data: Dictionary) -> void:
	if data.get("check") is Dictionary:
		_render(parent, data["check"])
		for key in ["armor_rolls", "damage_roll", "damage_rolls", "knockout_check"]:
			if data.get(key) is Dictionary:
				_render(parent, data[key])
			elif data.get(key) is Array:
				for roll in data[key]:
					if roll is Dictionary: _render(parent, roll)
		return
	if data.has("notation") and data.has("dice"):
		if not String(data.get("character_name", "")).is_empty():
			_line(parent, "Character: " + String(data["character_name"]))
		if not String(data.get("label", "")).is_empty():
			_line(parent, String(data["label"]))
		var faces: Array = []
		for face in data.get("dice", []):
			faces.append(str(face))
		_line(parent, "%s: [%s] → %d" % [
			String(data.get("notation", "")), ", ".join(faces),
			AlternityNum.as_int(data.get("total", 0))])
		# A roll payload can also carry its complete check.
		if data.get("check") is Dictionary:
			_render(parent, {"check": data["check"]})
		elif data.get("situation") is Dictionary:
			_render(parent, data["situation"])
		return
	for key in data:
		if String(key) in ["step_breakdown", "character", "character_snapshot", "target_defence", "graded"]:
			continue
		if String(key) in ["format_version", "seed", "seed_used", "check_id", "attack_id", "player_id", "target_id", "target_player_id", "attacker_id", "character_id", "skill_id", "at", "created_at", "timestamp"]:
			continue
		if data.has("check") and String(key) in ["control", "situation", "graded"]:
			continue
		var value = data[key]
		var label := String(key).replace("_", " ").capitalize()
		if value is Dictionary:
			if not value.is_empty():
				_render(parent, value)
		elif value is Array:
			if value.is_empty():
				continue
			if value[0] is Dictionary:
				for entry in value:
					if entry is Dictionary:
						_render(parent, entry)
		elif String(key) in ["degree", "total"]:
			_line(parent, "%s: %s" % [label, str(value)])
