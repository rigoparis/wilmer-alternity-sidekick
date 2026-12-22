extends RouteScene
##
## Universal two-tab target picker (Players | NPCs) for any character attack.
##
## Players see seated heroes on the Players tab and only Known NPCs (plus an
## optional "Unnamed / unknown target" entry) on the NPCs tab so hidden NPCs
## never leak. The GM sees all seated heroes and all campaign NPCs.
##
## Closes with {id, name, kind} or null if cancelled.
##

var _palette: ThemePalette
var _title: String = "Choose target"
var _subtitle: String = ""
var _player_targets: Array = []
var _npc_targets: Array = []
var _allow_unnamed_npc: bool = false
var _allow_no_target: bool = true
var _active_tab: String = "npcs"

var _players_tab_btn: Button
var _npcs_tab_btn: Button
var _list_body: VBoxContainer


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_title = String(props.get("title", _title))
	_subtitle = String(props.get("subtitle", ""))
	var pt = props.get("player_targets", [])
	_player_targets = pt if typeof(pt) == TYPE_ARRAY else []
	var nt = props.get("npc_targets", [])
	_npc_targets = nt if typeof(nt) == TYPE_ARRAY else []
	_allow_unnamed_npc = bool(props.get("allow_unnamed_npc", false))
	_allow_no_target = bool(props.get("allow_no_target", true))
	var default_tab := String(props.get("default_tab", ""))
	if default_tab in ["players", "npcs"]:
		_active_tab = default_tab
	elif _npc_targets.is_empty() and not _allow_unnamed_npc and not _player_targets.is_empty():
		_active_tab = "players"
	else:
		_active_tab = "npcs"
	_build()


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func title() -> String:
	return _title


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

	var heading := Widgets.text(box, _title, _palette, Widgets.FONT_SECTION_TITLE, _palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	if not _subtitle.is_empty():
		var sub := Widgets.muted_text(box, _subtitle, _palette, Widgets.FONT_CAPTION)
		sub.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub.custom_minimum_size = Vector2(1, 0)

	var tabs := HBoxContainer.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	box.add_child(tabs)

	_players_tab_btn = Button.new()
	_players_tab_btn.name = "PlayersTabButton"
	_players_tab_btn.text = "Players (%d)" % _player_targets.size()
	_players_tab_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_players_tab_btn.custom_minimum_size = Vector2(1, 38)
	_players_tab_btn.clip_text = true
	_players_tab_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_players_tab_btn.pressed.connect(func(): _select_tab("players"))
	tabs.add_child(_players_tab_btn)

	_npcs_tab_btn = Button.new()
	_npcs_tab_btn.name = "NpcsTabButton"
	var npc_count := _npc_targets.size()
	_npcs_tab_btn.text = "NPCs (%d)" % npc_count if npc_count > 0 else "NPCs"
	_npcs_tab_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_npcs_tab_btn.custom_minimum_size = Vector2(1, 38)
	_npcs_tab_btn.clip_text = true
	_npcs_tab_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_npcs_tab_btn.pressed.connect(func(): _select_tab("npcs"))
	tabs.add_child(_npcs_tab_btn)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.custom_minimum_size = Vector2(0, 180)
	box.add_child(scroll)

	_list_body = VBoxContainer.new()
	_list_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_body.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	scroll.add_child(_list_body)

	var footer := HBoxContainer.new()
	footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_theme_constant_override("separation", Widgets.GAP_ROW)
	box.add_child(footer)

	var cancel := Button.new()
	cancel.name = "CancelButton"
	cancel.text = "Cancel"
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.custom_minimum_size = Vector2(1, 40)
	cancel.clip_text = true
	cancel.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.border, 6))
	cancel.pressed.connect(func(): close(null))
	footer.add_child(cancel)

	if _allow_no_target:
		var skip := Button.new()
		skip.name = "NoTargetButton"
		skip.text = "Roll without target"
		skip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		skip.custom_minimum_size = Vector2(1, 40)
		skip.clip_text = true
		skip.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		skip.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.border, 6))
		skip.pressed.connect(func(): close({"id": "", "name": "", "kind": ""}))
		footer.add_child(skip)

	_render_tab()


func _select_tab(tab: String) -> void:
	_active_tab = tab
	_render_tab()


func _render_tab() -> void:
	if _list_body == null:
		return
	for child in _list_body.get_children():
		child.hide()
		child.queue_free()

	for pair in [[_players_tab_btn, "players"], [_npcs_tab_btn, "npcs"]]:
		var btn: Button = pair[0]
		var is_cur := _active_tab == String(pair[1])
		Widgets.apply_button_style(btn, _palette.surface_soft, _palette.accent if is_cur else _palette.border, 6)
		btn.add_theme_color_override("font_color", _palette.accent if is_cur else _palette.text)

	var items: Array = _player_targets if _active_tab == "players" else _npc_targets
	var kind := "player" if _active_tab == "players" else "npc"

	for entry in items:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var tid := String(entry.get("id", ""))
		var tname := String(entry.get("name", "Character"))
		var subtitle := String(entry.get("subtitle", "")).strip_edges()
		var btn := Button.new()
		btn.name = "TargetOption_" + tid
		btn.text = "%s  ·  %s" % [tname, subtitle] if not subtitle.is_empty() else tname
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(1, 40)
		btn.clip_text = true
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		Widgets.apply_button_style(btn, _palette.surface_soft, _palette.border, 6)
		btn.pressed.connect(func(): close({"id": tid, "name": tname, "kind": kind}))
		_list_body.add_child(btn)

	if _active_tab == "npcs" and _allow_unnamed_npc:
		var unknown := Button.new()
		unknown.name = "TargetOption_unnamed_npc"
		unknown.text = "Unnamed / unknown enemy"
		unknown.alignment = HORIZONTAL_ALIGNMENT_LEFT
		unknown.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		unknown.custom_minimum_size = Vector2(1, 40)
		unknown.clip_text = true
		unknown.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		Widgets.apply_button_style(unknown, _palette.surface_soft, _palette.border, 6)
		unknown.pressed.connect(func(): close({"id": "", "name": "Unknown enemy", "kind": "npc"}))
		_list_body.add_child(unknown)

	if _list_body.get_child_count() == 0:
		var empty := Widgets.muted_text(
			_list_body,
			"No players at the table." if _active_tab == "players" else "No NPCs available.",
			_palette,
			Widgets.FONT_CAPTION
		)
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.custom_minimum_size = Vector2(1, 0)
