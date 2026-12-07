class_name DamageTrack
extends VBoxContainer
##
## A damage track as a row of boxes you tap, the way it is marked on paper.
##
## Replaces the NumberStepper this tab briefly used. A stepper is the wrong
## control for damage: it shows one number and hides the shape of the track, so
## you cannot see at a glance how much room is left before the next threshold --
## which is the entire reason the tracker is on screen during play. Boxes show
## capacity and consumption in the same glance, and reach any value in one tap
## instead of "- - - -".
##
## Tapping box N fills through N. Tapping the last filled box clears it, so
## stepping down by one stays a single tap.
##
## Optional temporary durability boxes (e.g. from Fortitude) append visually
## onto the end of the track in the palette's accent colour, emitting
## `temp_value_changed` when tapped.
##

## The player changed the track. Carries the new used count.
signal value_changed(value: int)

## The player changed the temporary durability boxes appended to this track.
signal temp_value_changed(value: int)

## Beyond this, boxes stop being readable on a phone and become a bar instead.
const MAX_BOXES := 40

const BOX_SIZE := Vector2(24, 24)

var _palette: ThemePalette
var _label: Label
var _boxes: HFlowContainer
var _used: int = 0
var _total: int = 0
var _temp_used: int = 0
var _temp_total: int = 0
var _temp_source: String = ""
var _rendered_temp_total: int = -1
var _marker_index: int = -1
var _rendered_marker_index: int = -2
var _marker_tooltip: String = ""
var _marker_node: Control = null
var _temp_divider: Control = null
var _filled_style: StyleBoxFlat
var _empty_style: StyleBoxFlat
var _temp_filled_style: StyleBoxFlat
var _temp_empty_style: StyleBoxFlat


func setup(
	palette: ThemePalette,
	title: String,
	used: int,
	total: int,
	marker_index: int = -1,
	marker_tooltip: String = ""
) -> void:
	_palette = palette
	_used = used
	_total = total
	_marker_index = marker_index
	_marker_tooltip = marker_tooltip
	_filled_style = Widgets.flat_style(_palette.warning, _palette.warning, 4)
	_empty_style = Widgets.flat_style(_palette.surface_soft, _palette.border, 4)
	_temp_filled_style = Widgets.flat_style(_palette.accent, _palette.accent, 4)
	_temp_empty_style = Widgets.flat_style(_palette.surface_soft, _palette.accent, 4)
	_temp_empty_style.set_border_width_all(2)
	add_theme_constant_override("separation", Widgets.GAP_TIGHT)

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	add_child(header)

	var name_label := Label.new()
	name_label.text = title
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.custom_minimum_size = Vector2(1, 0)
	name_label.add_theme_color_override("font_color", palette.text)
	name_label.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	header.add_child(name_label)

	_label = Label.new()
	_label.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	header.add_child(_label)

	_boxes = HFlowContainer.new()
	_boxes.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_boxes.add_theme_constant_override("h_separation", Widgets.GAP_TIGHT)
	_boxes.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	add_child(_boxes)

	_render()


func set_marker(marker_index: int, marker_tooltip: String = "") -> void:
	_marker_index = marker_index
	_marker_tooltip = marker_tooltip
	_render()


## How many points are currently marked off.
func value() -> int:
	return _used


func set_value(used: int) -> void:
	_used = clampi(used, 0, maxi(_total, used))
	_render()


func temp_value() -> int:
	return _temp_used


func temp_total() -> int:
	return _temp_total


## Append temporary durability boxes (e.g. from Fortitude) onto the end of this track.
func set_temp(used: int, total: int, source: String = "") -> void:
	var new_total := maxi(0, total)
	var new_used := clampi(used, 0, new_total)
	if _temp_used == new_used and _temp_total == new_total and _temp_source == source:
		return
	_temp_total = new_total
	_temp_used = new_used
	_temp_source = source
	_render()


func _render() -> void:
	if _temp_total > 0:
		var remaining := maxi(0, _temp_total - _temp_used)
		_label.text = "%d / %d  (+%d temp)" % [_used, _total, remaining]
	else:
		_label.text = "%d / %d" % [_used, _total]
	# Full is the state you need to notice, so it is the one that changes colour.
	_label.add_theme_color_override(
		"font_color",
		_palette.warning if (_used >= _total and _total > 0) else (_palette.accent if _temp_total > 0 else _palette.muted)
	)

	var combined_total := _total + _temp_total
	# A track long enough to stop fitting stops being boxes. Better a readable
	# bar than four rows of squares nobody can count.
	if combined_total > MAX_BOXES:
		if _boxes.get_child_count() == 1 and _boxes.get_child(0) is ProgressBar:
			var existing_bar := _boxes.get_child(0) as ProgressBar
			existing_bar.max_value = maxi(1, combined_total)
			existing_bar.value = _used + _temp_used
			return

		for child in _boxes.get_children():
			_boxes.remove_child(child)
			child.queue_free()
		_marker_node = null
		_temp_divider = null
		_rendered_temp_total = _temp_total

		var bar := ProgressBar.new()
		bar.min_value = 0
		bar.max_value = maxi(1, combined_total)
		bar.value = _used + _temp_used
		bar.show_percentage = false
		bar.custom_minimum_size = Vector2(0, 14)
		bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bar.add_theme_stylebox_override(
			"background", Widgets.flat_style(_palette.surface_soft, _palette.border, 4)
		)
		bar.add_theme_stylebox_override(
			"fill", Widgets.flat_style(_palette.warning, Color(0, 0, 0, 0), 4)
		)
		_boxes.add_child(bar)
		return

	var has_marker := _total <= MAX_BOXES and _marker_index > 0 and _marker_index < _total
	var has_temp := _temp_total > 0
	var expected_count := _total + (1 if has_marker else 0) + (_temp_total + 1 if has_temp else 0)
	var effective_marker := _marker_index if has_marker else -1

	# Fast path: update existing box buttons in place without destroying and re-instantiating.
	if _boxes.get_child_count() == expected_count and _rendered_marker_index == effective_marker and _rendered_temp_total == _temp_total:
		var can_reuse := true
		for child in _boxes.get_children():
			if not (child is Button or child == _marker_node or child == _temp_divider):
				can_reuse = false
				break
		if can_reuse:
			var box_index := 0
			for child in _boxes.get_children():
				if child is Button:
					if box_index < _total:
						_apply_box_style(child, box_index < _used, false)
					else:
						var temp_index := box_index - _total
						_apply_box_style(child, temp_index < _temp_used, true)
					box_index += 1
			_update_marker()
			return

	_marker_node = null
	_temp_divider = null
	_rendered_marker_index = effective_marker
	_rendered_temp_total = _temp_total
	for child in _boxes.get_children():
		_boxes.remove_child(child)
		child.queue_free()

	for index in range(_total):
		if has_marker and index == _marker_index:
			_marker_node = _make_marker()
			_boxes.add_child(_marker_node)
		_boxes.add_child(_make_box(index))

	if has_temp:
		_temp_divider = _make_temp_divider()
		_boxes.add_child(_temp_divider)
		for t_idx in range(_temp_total):
			_boxes.add_child(_make_temp_box(t_idx))

	_update_marker()


func _apply_box_style(box: Button, filled: bool, is_temp: bool = false) -> void:
	var style: StyleBoxFlat
	if is_temp:
		style = _temp_filled_style if filled else _temp_empty_style
	else:
		style = _filled_style if filled else _empty_style
	for state in ["normal", "hover", "pressed", "focus", "disabled"]:
		box.add_theme_stylebox_override(state, style)


func _make_marker() -> Control:
	var marker := Panel.new()
	marker.name = "DazedMarker"
	marker.custom_minimum_size = Vector2(4, BOX_SIZE.y)
	marker.mouse_filter = Control.MOUSE_FILTER_PASS
	var style := Widgets.flat_style(_palette.accent, Color(0, 0, 0, 0), 2)
	marker.add_theme_stylebox_override("panel", style)
	return marker


func _make_temp_divider() -> Control:
	var divider := Panel.new()
	divider.name = "TempDivider"
	divider.custom_minimum_size = Vector2(2, BOX_SIZE.y)
	divider.mouse_filter = Control.MOUSE_FILTER_IGNORE
	divider.add_theme_stylebox_override("panel", Widgets.flat_style(Color(_palette.accent, 0.55), Color(0, 0, 0, 0), 1))
	return divider


func _update_marker() -> void:
	if _marker_node == null or not is_instance_valid(_marker_node):
		return
	if not _marker_tooltip.is_empty():
		_marker_node.tooltip_text = _marker_tooltip
	else:
		_marker_node.tooltip_text = "Dazed threshold: > 50% damage causes Dazed (+1 step penalty)."


func _make_box(index: int) -> Button:
	var box := Button.new()
	box.custom_minimum_size = BOX_SIZE
	box.focus_mode = Control.FOCUS_NONE
	var tooltip := "%d" % (index + 1)
	if _marker_index > 0 and index >= _marker_index:
		tooltip += " (Dazed)"
	box.tooltip_text = tooltip
	_apply_box_style(box, index < _used, false)

	box.pressed.connect(func():
		# Tapping the box that is currently the last filled one clears it, so
		# undoing a hit is one tap rather than a trip to a stepper.
		var target := index if (index == _used - 1) else index + 1
		set_value(target)
		value_changed.emit(_used))
	return box


func _make_temp_box(temp_index: int) -> Button:
	var box := Button.new()
	box.name = "TempBox_%d" % temp_index
	box.custom_minimum_size = BOX_SIZE
	box.focus_mode = Control.FOCUS_NONE
	var src := " (%s)" % _temp_source if not _temp_source.is_empty() else ""
	box.tooltip_text = "Temp %d%s" % [temp_index + 1, src]
	_apply_box_style(box, temp_index < _temp_used, true)

	box.pressed.connect(func():
		var target := temp_index if (temp_index == _temp_used - 1) else temp_index + 1
		set_temp(target, _temp_total, _temp_source)
		temp_value_changed.emit(_temp_used))
	return box
