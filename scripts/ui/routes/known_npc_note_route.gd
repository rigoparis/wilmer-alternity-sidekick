extends RouteScene
##
## Multi-line prompt for the GM to write or edit the player-visible description
## of a "Known to players" NPC (role, location, backstory, clues, etc.).
##
## Closes with the trimmed String when saved, or null when cancelled.
##

var _palette: ThemePalette
var _title: String = "Known NPC info"
var _npc_name: String = "NPC"
var _portrait: String = ""
var _initial: String = ""
var _confirm_text: String = "Save"
var _cancel_text: String = "Cancel"

var _editor: TextEdit


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_npc_name = String(props.get("npc_name", "NPC"))
	_portrait = String(props.get("portrait", ""))
	_title = String(props.get("title", "How players know %s" % _npc_name))
	_initial = String(props.get("text", ""))
	_confirm_text = String(props.get("confirm_text", _confirm_text))
	_cancel_text = String(props.get("cancel_text", _cancel_text))
	_build()


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func title() -> String:
	return _title


func current_text() -> String:
	return "" if _editor == null else _editor.text.strip_edges()


func _build() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8, true))
	add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", Widgets.GAP_ROW)
	margin.add_child(box)

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", Widgets.GAP_ROW)
	box.add_child(header)

	PortraitView.add_to(header, _portrait, _npc_name, _palette, 52)

	var heading_col := VBoxContainer.new()
	heading_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	heading_col.add_theme_constant_override("separation", 2)
	header.add_child(heading_col)

	var heading := Label.new()
	heading.text = _title
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)
	heading.add_theme_color_override("font_color", _palette.accent)
	heading.add_theme_font_size_override("font_size", Widgets.FONT_SECTION_TITLE)
	heading_col.add_child(heading)

	var hint := Widgets.muted_text(
		box,
		"Write how the players know this NPC (e.g. \"Party's lawyer\", \"Guard at Plutarco 7\", backstory, or clues). Players can read this from their Known NPCs log, and you can edit it anytime.",
		_palette,
		Widgets.FONT_CAPTION
	)
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.custom_minimum_size = Vector2(1, 0)

	_editor = TextEdit.new()
	_editor.name = "KnownNpcNoteField"
	_editor.text = _initial
	_editor.placeholder_text = "Role, location, backstory, or notes to share with players..."
	_editor.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_editor.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_editor.custom_minimum_size = Vector2(1, 140)
	_editor.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	var norm_box := Widgets.button_style(_palette.surface_soft, _palette.border, 6)
	norm_box.content_margin_top = 8
	norm_box.content_margin_bottom = 8
	var focus_box := Widgets.button_style(_palette.surface_soft, _palette.accent, 6)
	focus_box.content_margin_top = 8
	focus_box.content_margin_bottom = 8
	_editor.add_theme_stylebox_override("normal", norm_box)
	_editor.add_theme_stylebox_override("focus", focus_box)
	_editor.add_theme_color_override("font_color", _palette.text)
	_editor.add_theme_color_override("font_placeholder_color", _palette.muted)
	box.add_child(_editor)
	_editor.grab_focus.call_deferred()

	var actions := HBoxContainer.new()
	actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	actions.add_theme_constant_override("separation", Widgets.GAP_ROW)
	box.add_child(actions)

	var cancel := Button.new()
	cancel.name = "CancelButton"
	cancel.text = _cancel_text
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.custom_minimum_size = Vector2(0, 42)
	cancel.clip_text = true
	cancel.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.border, 6))
	cancel.pressed.connect(func(): close(null))
	actions.add_child(cancel)

	var confirm := Button.new()
	confirm.name = "SaveButton"
	confirm.text = _confirm_text
	confirm.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	confirm.custom_minimum_size = Vector2(0, 42)
	confirm.clip_text = true
	confirm.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
	confirm.pressed.connect(func(): close(current_text()))
	actions.add_child(confirm)
