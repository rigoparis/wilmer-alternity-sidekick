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

## The player changed the track. Carries the new used count.
signal value_changed(value: int)

## Beyond this, boxes stop being readable on a phone and become a bar instead.
const MAX_BOXES := 40

const BOX_SIZE := Vector2(24, 24)

var _palette: ThemePalette
var _label: Label
var _boxes: HFlowContainer
var _used: int = 0
var _total: int = 0
var _marker_index: int = -1
var _rendered_marker_index: int = -2
var _marker_tooltip: String = ""
var _marker_node: Control = null
var _filled_style: StyleBoxFlat
var _empty_style: StyleBoxFlat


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


## Redraw without rebuilding, so tapping a box does not cost a tab rebuild.
## How many points are currently marked off.
##
## Exists so a tab syncing a tracker to the document can tell whether anything
## actually moved without reading into the widget's own state.
func value() -> int:
	return _used


func set_value(used: int) -> void:
	_used = clampi(used, 0, maxi(_total, used))
	_render()


func _render() -> void:
	_label.text = "%d / %d" % [_used, _total]
	# Full is the state you need to notice, so it is the one that changes colour.
	_label.add_theme_color_override(
		"font_color",
		_palette.warning if (_used >= _total and _total > 0) else _palette.muted
	)

	# A track long enough to stop fitting stops being boxes. Better a readable
	# bar than four rows of squares nobody can count.
	if _total > MAX_BOXES:
		if _boxes.get_child_count() == 1 and _boxes.get_child(0) is ProgressBar:
			var existing_bar := _boxes.get_child(0) as ProgressBar
			existing_bar.max_value = maxi(1, _total)
			existing_bar.value = _used
			return

		for child in _boxes.get_children():
			_boxes.remove_child(child)
			child.queue_free()

		var bar := ProgressBar.new()
		bar.min_value = 0
		bar.max_value = maxi(1, _total)
		bar.value = _used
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
	var expected_count := _total + (1 if has_marker else 0)
	var effective_marker := _marker_index if has_marker else -1

	# Fast path: update existing box buttons in place without destroying and re-instantiating.
	if _boxes.get_child_count() == expected_count and _rendered_marker_index == effective_marker:
		var can_reuse := true
		for child in _boxes.get_children():
			if not (child is Button or child == _marker_node):
				can_reuse = false
				break
		if can_reuse:
			var box_index := 0
			for child in _boxes.get_children():
				if child is Button:
					_apply_box_style(child, box_index < _used)
					box_index += 1
			_update_marker()
			return

	_marker_node = null
	_rendered_marker_index = effective_marker
	for child in _boxes.get_children():
		_boxes.remove_child(child)
		child.queue_free()

	for index in range(_total):
		if has_marker and index == _marker_index:
			_marker_node = _make_marker()
			_boxes.add_child(_marker_node)
		_boxes.add_child(_make_box(index))
	_update_marker()


func _apply_box_style(box: Button, filled: bool) -> void:
	var style := _filled_style if filled else _empty_style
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
	_apply_box_style(box, index < _used)

	box.pressed.connect(func():
		# Tapping the box that is currently the last filled one clears it, so
		# undoing a hit is one tap rather than a trip to a stepper.
		var target := index if (index == _used - 1) else index + 1
		set_value(target)
		value_changed.emit(_used))
	return box
