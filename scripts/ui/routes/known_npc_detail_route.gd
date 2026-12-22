extends RouteScene
##
## Read-only player view of a Known NPC: portrait, name, and the GM's shared
## notes. Never displays stats, rolls, or GM-private sheet data.
##

var _palette: ThemePalette
var _npc_name: String = "NPC"
var _portrait: String = ""
var _notes: String = ""


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_npc_name = String(props.get("name", "NPC"))
	_portrait = String(props.get("portrait", ""))
	_notes = String(props.get("notes", "")).strip_edges()
	_build()


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func title() -> String:
	return _npc_name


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
	box.add_theme_constant_override("separation", Widgets.GAP_SECTION)
	margin.add_child(box)

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", Widgets.GAP_ROW)
	box.add_child(header)

	PortraitView.add_to(header, _portrait, _npc_name, _palette, 80)

	var name_col := VBoxContainer.new()
	name_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	name_col.add_theme_constant_override("separation", 4)
	header.add_child(name_col)

	var heading := Label.new()
	heading.text = _npc_name
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)
	heading.add_theme_color_override("font_color", _palette.accent)
	heading.add_theme_font_size_override("font_size", Widgets.FONT_SECTION_TITLE)
	name_col.add_child(heading)

	var sub := Widgets.muted_text(name_col, "Known NPC", _palette, Widgets.FONT_CAPTION)
	sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	sub.custom_minimum_size = Vector2(1, 0)

	Widgets.separator(box, _palette)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0, 140)
	box.add_child(scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", Widgets.GAP_ROW)
	scroll.add_child(body)

	var info_text := _notes if not _notes.is_empty() else "No additional notes shared by the GM yet."
	var info := Widgets.text(
		body,
		info_text,
		_palette,
		Widgets.FONT_BODY,
		_palette.text if not _notes.is_empty() else _palette.muted
	)
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info.custom_minimum_size = Vector2(1, 0)

	var close_btn := Button.new()
	close_btn.name = "CloseButton"
	close_btn.text = "Close"
	close_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close_btn.custom_minimum_size = Vector2(0, 42)
	close_btn.clip_text = true
	close_btn.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
	close_btn.pressed.connect(func(): close(null))
	box.add_child(close_btn)
