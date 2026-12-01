class_name CatalogPickerBase
extends VBoxContainer
##
## Shared layout and row chrome for SkillPicker and FxPicker.
##
## Both browse a two-level catalog (broad skills/schools and their specialties/
## powers) with a live search field, an optional horizontal tab bar, responsive
## single-line vs stacked rows on narrow phones, rank steppers, and detail links.
##

## The tab should persist the character.
signal change_requested

## Emitted with the entry record when someone asks to read one.
signal detail_requested(skill: Dictionary)

const ICON_CHECK := preload("res://assets/check-square.svg")
const ICON_UNCHECK := preload("res://assets/check-square-empty.svg")
const ICON_MINUS := preload("res://assets/minus-square.svg")
const ICON_PLUS := preload("res://assets/add-square.svg")
const ICON_QUESTION := preload("res://assets/question-square.svg")

## What a specialty row spends on everything that is not the entry name: an 18px
## indent, the 32px buy box, two 34px steppers, a 48px rank readout, a 34px
## detail button, and six gaps between them.
const ROW_CONTROLS_WIDTH := 248.0

var _ctx: SheetContext
var _query := ""
var _list: VBoxContainer
var _tab_buttons: Dictionary = {}

## Whether rows put the entry name on a line of its own. Decided once per
## refresh from the whole catalog, so switching tabs cannot restack the list.
var _stacked: bool = false


func _init() -> void:
	add_theme_constant_override("separation", Widgets.GAP_ROW)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL


## Rebuild only the list rows without tearing down search or category tabs.
func refresh_skills() -> void:
	_refresh_list()


func _refresh_list() -> void:
	pass


## How far apart two entries sit in the list.
##
## Wider on a phone, where an entry is two rows -- its name and, under that, its
## rank controls -- so relative distance visually groups a name with its own
## steppers.
func _row_separation() -> int:
	return 18 if _stacked else Widgets.GAP_ROW


func _make_flat_icon_btn(icon: Texture2D, min_size: Vector2, tooltip: String = "") -> Button:
	var btn := Button.new()
	btn.flat = true
	btn.custom_minimum_size = min_size
	btn.icon = icon
	btn.expand_icon = true
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	btn.tooltip_text = tooltip
	btn.add_theme_color_override("icon_normal_color", _ctx.palette.text)
	btn.add_theme_color_override("icon_hover_color", _ctx.palette.accent)
	btn.add_theme_color_override("icon_pressed_color", _ctx.palette.accent)
	btn.add_theme_color_override("icon_disabled_color", Color(_ctx.palette.muted, 0.25))
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		btn.add_theme_stylebox_override(state, StyleBoxEmpty.new())
	return btn


func _build_chrome(
	search_placeholder: String,
	tabs: Array,
	active_tab: String,
	on_tab_selected: Callable
) -> void:
	for child in get_children():
		child.hide()
		child.queue_free()
	_tab_buttons.clear()

	var search := SearchField.new()
	add_child(search)
	search.setup(_ctx.palette, search_placeholder)
	search.set_query(_query)
	search.query_changed.connect(func(query: String):
		_query = query
		_refresh_list())

	if tabs.size() >= 2:
		var bar_scroll := ScrollContainer.new()
		bar_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar_scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		bar_scroll.custom_minimum_size = Vector2(0, 44)
		add_child(bar_scroll)

		var bar := HBoxContainer.new()
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.add_theme_constant_override("separation", 4)
		bar_scroll.add_child(bar)

		for tab_val in tabs:
			var tab_name := String(tab_val)
			var button := Button.new()
			button.text = tab_name
			button.toggle_mode = true
			button.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
			button.button_pressed = tab_name == active_tab
			button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			button.custom_minimum_size = Vector2(0, 38)
			button.pressed.connect(func(): on_tab_selected.call(tab_name))
			bar.add_child(button)
			_tab_buttons[tab_name] = button

	if _ctx.is_wide_layout:
		size_flags_vertical = Control.SIZE_EXPAND_FILL
		var scroll := ScrollContainer.new()
		scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
		scroll.custom_minimum_size = Vector2(0, 200)
		scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
		add_child(scroll)

		var margin := MarginContainer.new()
		margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
		margin.add_theme_constant_override("margin_right", 14)
		scroll.add_child(margin)

		_list = VBoxContainer.new()
		_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_list.add_theme_constant_override("separation", _row_separation())
		margin.add_child(_list)
	else:
		_list = VBoxContainer.new()
		_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_list.add_theme_constant_override("separation", _row_separation())
		add_child(_list)


func _update_tab_buttons(active_tab: String) -> void:
	for tab_name in _tab_buttons:
		_tab_buttons[tab_name].button_pressed = tab_name == active_tab


func _begin_list_refresh(should_stack: bool) -> void:
	_stacked = should_stack
	_list.add_theme_constant_override("separation", _row_separation())
	for child in _list.get_children():
		child.hide()
		child.queue_free()


func _score_label(score: Dictionary, palette: ThemePalette) -> Label:
	var label := Label.new()
	label.name = "CheckScore"
	label.text = "O%d / G%d / A%d" % [
		AlternityNum.as_int(score.get("ordinary", 0)),
		AlternityNum.as_int(score.get("good", 0)),
		AlternityNum.as_int(score.get("amazing", 0)),
	]
	label.tooltip_text = "Current check score: Ordinary / Good / Amazing"
	label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	label.custom_minimum_size = Vector2(1, 0)
	label.add_theme_color_override("font_color", palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	return label


## Render a broad skill/school row.
## `opts`: owned, title, toggle_tooltip, detail_tooltip, cost_text, score (optional),
## on_toggle (Callable), on_detail (Callable).
func _build_broad_row_ui(parent: Container, opts: Dictionary) -> void:
	var palette := _ctx.palette
	var owned: bool = bool(opts.get("owned", false))

	if parent.get_child_count() > 0:
		var sep := Control.new()
		sep.custom_minimum_size = Vector2(0, 4)
		parent.add_child(sep)

	var broad_row := HBoxContainer.new()
	broad_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	broad_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
	parent.add_child(broad_row)

	var check_btn := _make_flat_icon_btn(
		ICON_CHECK if owned else ICON_UNCHECK,
		Vector2(32, 32),
		String(opts.get("toggle_tooltip", ""))
	)
	check_btn.add_theme_color_override("icon_normal_color", palette.accent if owned else Color(palette.muted, 0.4))
	var on_toggle: Callable = opts.get("on_toggle", Callable())
	if on_toggle.is_valid():
		check_btn.pressed.connect(on_toggle)
	broad_row.add_child(check_btn)

	var name_lbl := Label.new()
	name_lbl.text = String(opts.get("title", ""))
	name_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_lbl.custom_minimum_size = Vector2(1, 0)
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.add_theme_color_override("font_color", palette.text)
	name_lbl.add_theme_font_size_override("font_size", Widgets.FONT_BODY)
	broad_row.add_child(name_lbl)

	var detail_btn := _make_flat_icon_btn(
		ICON_QUESTION,
		Vector2(34, 34),
		String(opts.get("detail_tooltip", ""))
	)
	detail_btn.add_theme_color_override("icon_normal_color", Color(palette.muted, 0.8))
	var on_detail: Callable = opts.get("on_detail", Callable())
	if on_detail.is_valid():
		detail_btn.pressed.connect(on_detail)
	broad_row.add_child(detail_btn)

	var cost_lbl := Label.new()
	cost_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cost_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cost_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	cost_lbl.text = String(opts.get("cost_text", ""))
	cost_lbl.add_theme_color_override("font_color", palette.accent if owned else palette.muted)

	var cost_box := VBoxContainer.new()
	cost_box.add_theme_constant_override("separation", 0)
	cost_box.add_child(cost_lbl)
	var score = opts.get("score", {})
	if owned and typeof(score) == TYPE_DICTIONARY and not score.is_empty():
		cost_box.add_child(_score_label(score, palette))
	broad_row.add_child(cost_box)


## Render a specialty/power row and return its enclosing VBoxContainer so callers
## can append optional footer rows (such as FX permanent-power toggles).
## `opts`: rank, max_rank, title, sub_text, toggle_tooltip, detail_tooltip,
## score (optional), always_wrap (bool), on_toggle, on_minus, on_plus, on_detail.
func _build_specialty_row_ui(parent: Container, opts: Dictionary) -> VBoxContainer:
	var palette := _ctx.palette
	var rank: int = AlternityNum.as_int(opts.get("rank", 0))
	var max_rank: int = AlternityNum.as_int(opts.get("max_rank", 1))
	var stacked := _stacked

	var item_container: VBoxContainer = null
	var row_parent: Container = parent
	if stacked or bool(opts.get("always_wrap", false)):
		item_container = VBoxContainer.new()
		item_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		item_container.add_theme_constant_override("separation", 2)
		parent.add_child(item_container)
		row_parent = item_container

	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", Widgets.GAP_ROW)
	row_parent.add_child(row)

	var control_row := row
	if stacked:
		control_row = HBoxContainer.new()
		control_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		control_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
		row_parent.add_child(control_row)

		# Indented to start directly under the name (18px indent + 32px buy box)
		# and left-aligned so controls visually belong to the name above them.
		var control_indent := Control.new()
		control_indent.custom_minimum_size = Vector2(50, 0)
		control_row.add_child(control_indent)

	var indent := Control.new()
	indent.custom_minimum_size = Vector2(18, 0)
	row.add_child(indent)

	var check_btn := _make_flat_icon_btn(
		ICON_CHECK if rank > 0 else ICON_UNCHECK,
		Vector2(32, 32),
		String(opts.get("toggle_tooltip", ""))
	)
	check_btn.add_theme_color_override("icon_normal_color", palette.accent if rank > 0 else Color(palette.muted, 0.4))
	var on_toggle: Callable = opts.get("on_toggle", Callable())
	if on_toggle.is_valid():
		check_btn.pressed.connect(on_toggle)
	row.add_child(check_btn)

	var name_box := VBoxContainer.new()
	name_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_box.custom_minimum_size = Vector2(1, 0)
	name_box.add_theme_constant_override("separation", 0)
	row.add_child(name_box)

	var name_lbl := Label.new()
	name_lbl.text = String(opts.get("title", ""))
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_lbl.add_theme_color_override("font_color", palette.text)
	name_lbl.add_theme_font_size_override("font_size", Widgets.FONT_BODY)
	name_box.add_child(name_lbl)

	var sub_lbl := Label.new()
	sub_lbl.text = String(opts.get("sub_text", ""))
	sub_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	sub_lbl.custom_minimum_size = Vector2(1, 0)
	sub_lbl.add_theme_color_override("font_color", palette.muted)
	sub_lbl.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	name_box.add_child(sub_lbl)

	var score = opts.get("score", {})
	if rank > 0 and typeof(score) == TYPE_DICTIONARY and not score.is_empty():
		name_box.add_child(_score_label(score, palette))

	var minus_btn := _make_flat_icon_btn(ICON_MINUS, Vector2(34, 34), "Reduce rank")
	minus_btn.disabled = (rank <= 0)
	var on_minus: Callable = opts.get("on_minus", Callable())
	if on_minus.is_valid():
		minus_btn.pressed.connect(on_minus)
	control_row.add_child(minus_btn)

	var rank_lbl := Label.new()
	rank_lbl.name = "RankLabel"
	rank_lbl.text = "Rank %d" % rank
	rank_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	rank_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	rank_lbl.custom_minimum_size = Vector2(48, 0)
	rank_lbl.add_theme_color_override("font_color", palette.text if rank > 0 else palette.muted)
	rank_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	control_row.add_child(rank_lbl)

	var plus_btn := _make_flat_icon_btn(ICON_PLUS, Vector2(34, 34), "Increase rank")
	plus_btn.disabled = (rank >= max_rank)
	var on_plus: Callable = opts.get("on_plus", Callable())
	if on_plus.is_valid():
		plus_btn.pressed.connect(on_plus)
	control_row.add_child(plus_btn)

	var detail_btn := _make_flat_icon_btn(
		ICON_QUESTION,
		Vector2(34, 34),
		String(opts.get("detail_tooltip", ""))
	)
	detail_btn.add_theme_color_override("icon_normal_color", Color(palette.muted, 0.8))
	var on_detail: Callable = opts.get("on_detail", Callable())
	if on_detail.is_valid():
		detail_btn.pressed.connect(on_detail)
	control_row.add_child(detail_btn)

	return item_container
