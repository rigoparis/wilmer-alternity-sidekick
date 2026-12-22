class_name Widgets
extends RefCounted
##
## Stateless builders for the pieces every tab draws.
##
## Successor to UIBuilder, with one deliberate difference: everything takes a
## ThemePalette instead of loose colours. UIBuilder.add_section() already
## accepted a theme source as its third argument and *no caller ever passed
## one* -- all 46 sites pass null plus three explicit colours, pulled from
## main.gd members that were themselves copies. Threading a palette removes the
## single largest source of colour coupling in the UI.
##
## Only genuinely shared pieces belong here. Measuring the old "shared widget
## block" found it was roughly 40% shared and 60% single-owner code that had
## drifted in by convention -- the four _add_form_* helpers were Equipment-only,
## and _add_tracker_row, _add_compact_abilities, _add_stat_pair_row,
## _add_labeled_value* and _add_ability_summary_cell were Summary-only. Those
## belong to their tab, not to a library.
##
## Anything with behaviour or internal state is a control instead: see
## SearchField and NumberStepper. These functions only assemble nodes.
##

## Standard spacing, so tabs do not each invent their own.
const GAP_TIGHT := 4
const GAP_ROW := 8
const GAP_SECTION := 10
const PAD_PANEL := 12

const FONT_SECTION_TITLE := 18
const FONT_SUBHEADING := 16
const FONT_BODY := 14
const FONT_DETAIL := 13
const FONT_CAPTION := 12


## A titled panel. The container returned is where content goes.
## Width a catalog row spends before its name gets any: the sheet's margins, the
## card's, and the panel border.
const ROW_CHROME := 50.0

## How much of a catalog has to overrun the name column before every row in it
## is worth a second line.
##
## Below this, truncation is the exception and tapping the row still tells you
## what it is. Above it, truncation is the rule and the list stops working as a
## catalog -- seven consecutive FX powers reading "Call the sk...", "Child of
## th...", "Kinship of ..." name nothing.
const STACK_THRESHOLD := 0.4


## Whether a catalog's rows should give the name a line of its own.
##
## Asked of the catalogue and the window rather than decided per tab, because
## "does this need it" is a different answer for different content on different
## phones, and hardcoding either half gets one of them wrong. Measured at 390px:
## FX powers overrun 43% of the time and stack, ordinary skills 31% and stay on
## one line. The same skills on a 360px phone overrun 60% and do stack; FX on a
## 412px one drops to 22% and does not.
##
## Answered for the whole catalogue, not the visible page of it, so the layout
## does not change under you as you tab between abilities or schools.
##
## `sample` supplies the font actually in use; `controls_width` is what the row
## spends on everything that is not the name.
static func should_stack_names(
	sample: Control,
	names: Array,
	controls_width: float,
	threshold: float = STACK_THRESHOLD
) -> bool:
	if sample == null or not sample.is_inside_tree() or names.is_empty():
		return false
	var budget := sample.get_viewport_rect().size.x - ROW_CHROME - controls_width
	if budget <= 0.0:
		return true
	var font: Font = sample.get_theme_font("font")
	if font == null:
		return false
	var overrunning := 0
	for entry in names:
		var text := String(entry)
		if text.is_empty():
			continue
		if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_BODY).x > budget:
			overrunning += 1
	return float(overrunning) / float(names.size()) >= threshold


static func section(parent: Container, title: String, palette: ThemePalette) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", flat_style(palette.surface, palette.border, 8, true))
	parent.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, PAD_PANEL)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", GAP_ROW)
	margin.add_child(box)

	if not title.is_empty():
		var label := Label.new()
		label.text = title
		# Wraps. A card is as wide as its widest unwrappable child, and the sheet
		# never scrolls sideways, so a long title took the card's right edge off
		# a phone screen -- "Optional Rule: Uncapped Monetary Awards" alone asks
		# for 375px, more than a 390px phone has to give.
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size = Vector2(1, 0)
		label.add_theme_color_override("font_color", palette.text)
		label.add_theme_font_size_override("font_size", FONT_SECTION_TITLE)
		box.add_child(label)
	return box


## A titled panel with an action control aligned to the right side of the header.
static func section_with_action(
	parent: Container,
	title: String,
	action_control: Control,
	palette: ThemePalette
) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", flat_style(palette.surface, palette.border, 8, true))
	parent.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, PAD_PANEL)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", GAP_ROW)
	margin.add_child(box)

	var header_row := HBoxContainer.new()
	header_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_row.add_theme_constant_override("separation", GAP_ROW)
	box.add_child(header_row)

	var label := Label.new()
	label.text = title
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.add_theme_color_override("font_color", palette.text)
	label.add_theme_font_size_override("font_size", FONT_SECTION_TITLE)
	header_row.add_child(label)

	if action_control != null:
		action_control.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		header_row.add_child(action_control)

	return box


## Let a section grow to fill the space its host offers.
##
## A section is Panel > Margin > VBox and the caller only ever holds the VBox,
## so making one stretch means setting the flag on all three. Three tabs were
## each walking up that chain themselves with get_parent().get_parent(), which
## silently stops working the day either builder gains or loses a wrapper --
## the section does not error, it just stops filling. Kept here, beside the
## builders that decide the nesting.
static func expand_section(content: Container) -> void:
	content.size_flags_vertical = Control.SIZE_EXPAND_FILL
	var margin := content.get_parent()
	if margin == null:
		return
	(margin as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	var panel := margin.get_parent()
	if panel != null:
		(panel as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL


## Wrapping body text.
##
## The custom_minimum_size.x of 1 is load-bearing on narrow screens: without a
## non-zero width a Label reports its full unwrapped text as its minimum and
## stretches the container off the side of a 390px viewport instead of wrapping.
static func text(parent: Container, content: String, palette: ThemePalette, font_size: int = FONT_BODY, color: Color = Color.TRANSPARENT) -> Label:
	var label := Label.new()
	label.text = content
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_color_override("font_color", color if color.a > 0.0 else palette.text)
	label.add_theme_font_size_override("font_size", font_size)
	parent.add_child(label)
	return label


static func muted_text(parent: Container, content: String, palette: ThemePalette, font_size: int = FONT_DETAIL) -> Label:
	return text(parent, content, palette, font_size, palette.muted)


## The three degrees of a successful hour of rest, as buttons.
##
## Psionic and FX pools recover on the same table -- an hour, a Resolve - mental
## resolve check, and 1, 2 or 3 points back -- so both tabs draw the same row
## rather than each keeping a copy.
## Source: Player's Handbook Chapter 14 p. 202; Beyond Science: A Guide to FX p. 5.
static func rest_row(
	parent: Container, palette: ThemePalette, is_wide: bool, on_rest: Callable,
	extra_outcomes: Array = []
) -> Container:
	muted_text(
		parent,
		"After a full uninterrupted hour of rest, roll Resolve - mental resolve "
			+ "and take the result.",
		palette, FONT_CAPTION
	)

	# A flow container, not a box.
	#
	# Three buttons fitted a 390px phone; five did not, and an HBoxContainer does
	# not wrap -- it grew past the viewport and dragged the whole sheet into
	# sideways scrolling, cutting off every budget bar on the tab. Flowing wraps
	# to a second line instead.
	var row := HFlowContainer.new()
	row.add_theme_constant_override("h_separation", GAP_ROW)
	row.add_theme_constant_override("v_separation", GAP_TIGHT)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row)

	# Each entry is [label, key, tooltip]. The three degrees of success are
	# common to both pools; anything else -- a Critical Failure that costs a
	# point, or the eight-hour rest that needs no check -- is the caller's.
	var outcomes := [
		["Ordinary +1", "ordinary", "An Ordinary Resolve - mental resolve check recovers 1 point."],
		["Good +2", "good", "A Good Resolve - mental resolve check recovers 2 points."],
		["Amazing +3", "amazing", "An Amazing Resolve - mental resolve check recovers 3 points."],
	]
	outcomes.append_array(extra_outcomes)

	for entry in outcomes:
		var degree := String(entry[1])
		var button := Button.new()
		button.text = String(entry[0])
		button.tooltip_text = String(entry[2])
		# Sized to themselves either way, so the flow can measure them and decide
		# where to break.
		button.custom_minimum_size = Vector2(150 if is_wide else 112, 40)
		button.pressed.connect(func(): on_rest.call(degree))
		row.add_child(button)

	return row


static func subheading(parent: Container, content: String, palette: ThemePalette) -> Label:
	var label := Label.new()
	label.text = content
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.add_theme_color_override("font_color", palette.text)
	label.add_theme_font_size_override("font_size", FONT_SUBHEADING)
	parent.add_child(label)
	return label


static func rich_text(parent: Container, bbcode: String, palette: ThemePalette, font_size: int = FONT_DETAIL) -> RichTextLabel:
	var label := RichTextLabel.new()
	label.bbcode_enabled = true
	label.text = bbcode
	label.fit_content = true
	label.scroll_active = false
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.add_theme_color_override("default_color", palette.text)
	for size_key in ["normal_font_size", "bold_font_size", "italics_font_size"]:
		label.add_theme_font_size_override(size_key, font_size)
	parent.add_child(label)
	return label


## Name on the left, value on the right. The most-used widget in the old UI --
## 23 call sites across seven tabs.
static func metric(parent: Container, name: String, value: String, palette: ThemePalette) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", GAP_ROW)
	parent.add_child(row)

	var name_label := Label.new()
	name_label.text = name
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.custom_minimum_size = Vector2(1, 0)
	name_label.add_theme_color_override("font_color", palette.muted)
	name_label.add_theme_font_size_override("font_size", FONT_DETAIL)
	row.add_child(name_label)

	# The value wraps too. Without this a long one -- an ability range, a list of
	# free skills -- set a minimum width no container could honour, and pushed
	# the entire sheet wider than the viewport: on a phone that clipped the tab
	# bar and the header buttons right off the screen. Short values are
	# unaffected, since they never reach the wrap point.
	var value_label := Label.new()
	value_label.text = value
	value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	value_label.custom_minimum_size = Vector2(1, 0)
	value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label.size_flags_stretch_ratio = 1.4
	value_label.add_theme_color_override("font_color", palette.text)
	value_label.add_theme_font_size_override("font_size", FONT_BODY)
	row.add_child(value_label)
	return row


## One cell of a data table. Header cells are accented and non-wrapping.
static func table_cell(parent: GridContainer, content: String, palette: ThemePalette, header: bool = false, alignment: HorizontalAlignment = HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var label := Label.new()
	label.text = content
	label.horizontal_alignment = alignment
	label.add_theme_color_override("font_color", palette.accent if header else palette.text)
	label.add_theme_font_size_override("font_size", FONT_CAPTION if header else FONT_DETAIL)
	if not header:
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.custom_minimum_size = Vector2(1, 0)
	parent.add_child(label)
	return label


## A labelled on/off checkbox row.
##
## Uses Godot's primitive CheckBox with check-square icons, matching the
## app's soft-cornered icon language.
static func toggle_row(
	parent: Container,
	label_text: String,
	pressed: bool,
	palette: ThemePalette,
	compact: bool = false,
	expand: bool = false
) -> CheckBox:
	var toggle := CheckBox.new()
	toggle.text = label_text
	toggle.button_pressed = pressed
	if expand:
		toggle.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		toggle.clip_text = true
		toggle.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	else:
		toggle.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	toggle.custom_minimum_size = Vector2(0, 36 if compact else 40)
	toggle.alignment = HORIZONTAL_ALIGNMENT_LEFT
	toggle.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	toggle.add_theme_font_size_override("font_size", FONT_CAPTION if compact else FONT_DETAIL)

	toggle.add_theme_icon_override("checked", preload("res://assets/check-square.svg"))
	toggle.add_theme_icon_override("unchecked", preload("res://assets/check-square-empty.svg"))
	toggle.add_theme_color_override("icon_normal_color", Color(palette.muted, 0.7))
	toggle.add_theme_color_override("icon_pressed_color", palette.accent)
	toggle.add_theme_color_override("icon_hover_color", palette.text)
	toggle.add_theme_color_override("icon_hover_pressed_color", palette.accent)

	var base_style := flat_style(palette.surface_soft, palette.border, 6)
	base_style.content_margin_left = PAD_PANEL
	base_style.content_margin_right = PAD_PANEL
	base_style.content_margin_top = GAP_ROW
	base_style.content_margin_bottom = GAP_ROW

	var hover_style := flat_style(palette.surface_soft, palette.accent, 6)
	hover_style.content_margin_left = PAD_PANEL
	hover_style.content_margin_right = PAD_PANEL
	hover_style.content_margin_top = GAP_ROW
	hover_style.content_margin_bottom = GAP_ROW

	for state in ["normal", "pressed", "focus", "disabled"]:
		toggle.add_theme_stylebox_override(state, base_style)
	for state in ["hover", "hover_pressed"]:
		toggle.add_theme_stylebox_override(state, hover_style)
	toggle.add_theme_constant_override("h_separation", GAP_SECTION)
	for state in ["font_color", "font_pressed_color", "font_hover_color", "font_focus_color"]:
		toggle.add_theme_color_override(state, palette.text)

	# Compact toggles sit inline in a row their caller arranges; a full one gets
	# its own row here, with the slack after it rather than inside it.
	if compact:
		parent.add_child(toggle)
		return toggle

	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	parent.add_child(row)
	row.add_child(toggle)

	if not expand:
		var slack := Control.new()
		slack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		slack.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(slack)
	return toggle


## Label and control on one line, with the label close to what it labels.
##
## Stacked label-above-control wastes vertical space and, for short controls like
## a quantity stepper, pushes the label so far from its input that they stop
## reading as a pair.
static func field_row(parent: Container, label_text: String, control: Control, palette: ThemePalette) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", GAP_ROW)
	parent.add_child(row)

	var label := Label.new()
	label.text = label_text
	label.add_theme_color_override("font_color", palette.muted)
	label.add_theme_font_size_override("font_size", FONT_CAPTION)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)

	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(control)
	return row


## A budget as a bar plus its numbers.
##
## Restores what the old UI showed for skill points, broad skills and perk/flaw
## counts. A bare "12 / 30" makes you do the arithmetic; the bar is the thing
## you actually read mid-build to see whether you have room.
static func progress_metric(
	parent: Container,
	label_text: String,
	used: int,
	total: int,
	palette: ThemePalette,
	over_is_bad: bool = true
) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", GAP_TIGHT)
	parent.add_child(box)

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(header)

	var name_label := Label.new()
	name_label.text = label_text
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.add_theme_color_override("font_color", palette.muted)
	name_label.add_theme_font_size_override("font_size", FONT_CAPTION)
	header.add_child(name_label)

	var over := used > total
	var value_label := Label.new()
	value_label.text = "%d / %d" % [used, total]
	value_label.add_theme_color_override(
		"font_color",
		palette.warning if (over and over_is_bad) else palette.text
	)
	value_label.add_theme_font_size_override("font_size", FONT_DETAIL)
	header.add_child(value_label)

	var bar := ProgressBar.new()
	bar.min_value = 0
	# Clamp so an over-spend fills the bar rather than overflowing it; the
	# number beside it is what reports by how much.
	bar.max_value = maxi(1, maxi(total, used))
	bar.value = used
	bar.show_percentage = false
	bar.custom_minimum_size = Vector2(0, 8)
	bar.add_theme_stylebox_override("background", flat_style(palette.surface_soft, Color(0, 0, 0, 0), 4))
	bar.add_theme_stylebox_override(
		"fill",
		flat_style(palette.warning if (over and over_is_bad) else palette.accent, Color(0, 0, 0, 0), 4)
	)
	box.add_child(bar)
	return box



static func separator(parent: Container, palette: ThemePalette) -> HSeparator:
	var line := HSeparator.new()
	var style := StyleBoxLine.new()
	style.color = palette.border
	style.thickness = 1
	line.add_theme_stylebox_override("separator", style)
	parent.add_child(line)
	return line


## Two side-by-side columns, for wide layouts. `left_ratio` splits the width.
static func columns(parent: Container, left_ratio: float = 0.5) -> Array:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", PAD_PANEL)
	parent.add_child(row)

	var built: Array = []
	for ratio in [left_ratio, maxf(0.1, 1.0 - left_ratio)]:
		var column := VBoxContainer.new()
		column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		column.size_flags_stretch_ratio = ratio
		column.add_theme_constant_override("separation", GAP_SECTION)
		row.add_child(column)
		built.append(column)
	return built


## A tinted icon button sized for touch.
##
## 46x46 is deliberate: it clears the ~44px minimum touch target, which matters
## because this app is primarily used on phones.
static func icon_button(icon: Texture2D, palette: ThemePalette, size: Vector2 = Vector2(46, 46)) -> Button:
	var button := Button.new()
	button.icon = icon
	button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	button.expand_icon = true
	button.custom_minimum_size = size
	# Mipmaps plus linear filtering keep the white SVGs crisp when scaled, which
	# is what lets them be tinted per theme rather than shipped per theme.
	button.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	for state in ["icon_normal_color", "icon_pressed_color", "icon_hover_color", "icon_focus_color"]:
		button.add_theme_color_override(state, palette.text)
	return button


## A compact header button that toggles between [pen] Edit and [check] Save.
static func edit_toggle_button(is_editing: bool, palette: ThemePalette) -> Button:
	var btn := Button.new()
	btn.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	btn.custom_minimum_size = Vector2(80, 32)
	btn.expand_icon = true
	btn.focus_mode = Control.FOCUS_NONE
	btn.add_theme_constant_override("h_separation", 6)
	btn.add_theme_font_size_override("font_size", FONT_DETAIL)

	var normal_box := flat_style(palette.surface_soft, palette.accent if is_editing else palette.border, 6)
	normal_box.content_margin_left = 10
	normal_box.content_margin_right = 10
	normal_box.content_margin_top = 4
	normal_box.content_margin_bottom = 4

	var hover_box := flat_style(palette.surface_soft.lightened(0.1), palette.accent, 6)
	hover_box.content_margin_left = 10
	hover_box.content_margin_right = 10
	hover_box.content_margin_top = 4
	hover_box.content_margin_bottom = 4

	var pressed_box := flat_style(palette.surface, palette.accent, 6)
	pressed_box.content_margin_left = 10
	pressed_box.content_margin_right = 10
	pressed_box.content_margin_top = 4
	pressed_box.content_margin_bottom = 4

	for state in ["normal", "hover", "pressed", "focus"]:
		btn.remove_theme_stylebox_override(state)

	btn.add_theme_stylebox_override("normal", normal_box)
	btn.add_theme_stylebox_override("hover", hover_box)
	btn.add_theme_stylebox_override("pressed", pressed_box)
	btn.add_theme_stylebox_override("focus", hover_box)

	if is_editing:
		btn.text = "Save"
		btn.icon = preload("res://assets/check-square.svg")
		for state in ["font_color", "font_hover_color", "font_focus_color", "icon_normal_color", "icon_hover_color", "icon_focus_color"]:
			btn.add_theme_color_override(state, palette.accent)
		btn.add_theme_color_override("font_pressed_color", palette.accent.lightened(0.2))
		btn.add_theme_color_override("icon_pressed_color", palette.accent.lightened(0.2))
	else:
		btn.text = "Edit"
		btn.icon = preload("res://assets/pen.svg")
		for state in ["font_color", "icon_normal_color"]:
			btn.add_theme_color_override(state, palette.text)
		for state in ["font_hover_color", "font_focus_color", "icon_hover_color", "icon_focus_color"]:
			btn.add_theme_color_override(state, palette.accent)
		btn.add_theme_color_override("font_pressed_color", palette.accent)
		btn.add_theme_color_override("icon_pressed_color", palette.accent)

	return btn


static func flat_style(background: Color, border: Color, radius: int, shadow: bool = false) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.set_corner_radius_all(radius)
	if border.a > 0.0:
		style.border_color = border
		style.set_border_width_all(1)
	else:
		style.set_border_width_all(0)
	if shadow:
		style.shadow_color = Color(0, 0, 0, 0.4)
		style.shadow_size = 8
		style.shadow_offset = Vector2(0, 4)
	return style


## Padded flat stylebox for buttons matching ThemeService._pad_button_styles.
## Using flat_style() directly on a Button's "normal" state leaves horizontal
## content margins at 0 while the theme's "hover" stylebox has 12px margins,
## causing shrink-to-fit buttons like "Roll Now" to hug their border and clip
## their text on hover.
static func button_style(background: Color, border: Color, radius: int = 6) -> StyleBoxFlat:
	var style := flat_style(background, border, radius)
	style.content_margin_left = 12
	style.content_margin_right = 12
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	return style


## Apply consistent padded normal/hover/pressed/focus styles to a Button.
static func apply_button_style(button: Button, background: Color, border: Color, radius: int = 6) -> void:
	if button == null:
		return
	for state in ["normal", "hover", "pressed", "focus"]:
		button.remove_theme_stylebox_override(state)
	var normal_box := button_style(background, border, radius)
	var hover_box := button_style(background.lightened(0.08), border, radius)
	var pressed_box := button_style(background.darkened(0.05), border, radius)
	button.add_theme_stylebox_override("normal", normal_box)
	button.add_theme_stylebox_override("hover", hover_box)
	button.add_theme_stylebox_override("pressed", pressed_box)
	button.add_theme_stylebox_override("focus", hover_box)


## Format a float without a trailing ".0" when it is whole.
static func format_number(value: float) -> String:
	if is_equal_approx(value, float(int(value))):
		return str(int(value))
	return "%.2f" % value


## The margin a screen's content sits inside, chosen by width.
##
## A phone wants every pixel; a desktop window wants the content to stop short of
## the frame. Both were previously PAD_PANEL, which is why the desktop layout
## read as a phone screen stretched sideways.
static func page_margin(is_wide: bool) -> int:
	return 24 if is_wide else PAD_PANEL


## The readable width a page's content is capped at on a wide screen.
##
## Not a phone-width strip -- that wastes a desktop window -- but not the full
## 1900px either, because a single column of that width is unreadable. Tabs that
## can use more space should split into columns rather than widen further.
const CONTENT_MAX_WIDTH := 1100.0


## A screen's scrollable content column: margins, a width cap, and centring.
##
## Returns the VBox to fill. Every screen built its own scroll/margin/column
## sandwich by hand, each with slightly different padding.
static func page_column(parent: Container, is_wide: bool) -> VBoxContainer:
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	parent.add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var pad := page_margin(is_wide)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, pad)
	scroll.add_child(margin)

	# On a wide window the column is centred inside spacers rather than pinned
	# left, so a maximised desktop window does not leave content hugging one edge.
	var host: Container = margin
	if is_wide:
		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		margin.add_child(row)
		row.add_child(_spacer())
		var capped := VBoxContainer.new()
		capped.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		capped.custom_minimum_size = Vector2(0, 0)
		capped.size_flags_stretch_ratio = 6.0
		row.add_child(capped)
		row.add_child(_spacer())
		host = capped

	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", GAP_SECTION)
	host.add_child(column)
	return column


static func _spacer() -> Control:
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	spacer.size_flags_stretch_ratio = 1.0
	spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return spacer


## A collapsible titled section.
##
## FoldableContainer is built in as of Godot 4.5, so this is the engine's
## accordion rather than a Button wired to a VBox's visibility. Returns the box
## to fill.
static func accordion(
	parent: Container,
	title: String,
	palette: ThemePalette,
	folded: bool = true
) -> VBoxContainer:
	var fold := FoldableContainer.new()
	fold.title = title
	fold.folded = folded
	fold.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	fold.add_theme_color_override("title_font_color", palette.text)
	fold.add_theme_font_size_override("title_font_size", FONT_SUBHEADING)
	fold.add_theme_stylebox_override("panel", flat_style(palette.surface, palette.border, 8))
	for state in ["title_panel", "title_hover_panel", "title_collapsed_panel"]:
		fold.add_theme_stylebox_override(state, flat_style(palette.surface_soft, palette.border, 8))
	parent.add_child(fold)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, PAD_PANEL)
	fold.add_child(margin)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", GAP_ROW)
	margin.add_child(box)
	return box


## A button whose label says what it does and what it costs.
##
## "+1  2" was the old label for "raise this rank by one, for two skill points",
## which reads as two unrelated numbers. Price goes after an en dash with its
## unit attached, so the button is legible without knowing the convention.
static func cost_button(action: String, cost: int, unit: String = "SP") -> Button:
	var button := Button.new()
	button.text = "%s - %d %s" % [action, cost, unit] if cost > 0 else action
	button.custom_minimum_size = Vector2(0, 36)
	button.clip_text = true
	return button


## A small flat icon button styled from the active palette (AGENTS.md section 5).
static func flat_icon_button(
	icon_tex: Texture2D,
	palette: ThemePalette,
	min_size: Vector2 = Vector2(22, 22),
	tooltip: String = "",
	border_accent: bool = false,
	radius: int = 3
) -> Button:
	var btn := Button.new()
	btn.icon = icon_tex
	btn.expand_icon = true
	btn.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	btn.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.vertical_icon_alignment = VERTICAL_ALIGNMENT_CENTER
	btn.custom_minimum_size = min_size
	btn.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	if not tooltip.is_empty():
		btn.tooltip_text = tooltip
	var border_col := palette.accent if border_accent else Color(0, 0, 0, 0)
	btn.add_theme_stylebox_override("normal", flat_style(palette.surface_soft, border_col, radius))
	btn.add_theme_stylebox_override("hover", flat_style(palette.surface_soft.lightened(0.1), palette.accent, radius))
	btn.add_theme_stylebox_override("pressed", flat_style(palette.accent, Color(0, 0, 0, 0), radius))
	btn.add_theme_stylebox_override("disabled", flat_style(palette.surface, Color(palette.muted, 0.25), radius))
	btn.add_theme_color_override("icon_normal_color", palette.text)
	btn.add_theme_color_override("icon_hover_color", palette.text if border_accent else palette.accent)
	btn.add_theme_color_override("icon_pressed_color", palette.text if border_accent else palette.accent)
	btn.add_theme_color_override("icon_disabled_color", Color(palette.muted, 0.35))
	return btn


## A compact status pill (online/offline, condition, active FX).
##
## Placed inside an HFlowContainer so rows of pills wrap cleanly on narrow
## phones without ever stretching a card past the viewport edge.
static func pill(
	parent: Container,
	content: String,
	palette: ThemePalette,
	tone: Color = Color.TRANSPARENT
) -> PanelContainer:
	var has_tone := tone.a > 0.0
	var border_col := tone if has_tone else palette.border
	var bg_col := Color(tone, 0.14) if has_tone else palette.surface_soft

	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	panel.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	var style := flat_style(bg_col, border_col, 10)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 2
	style.content_margin_bottom = 2
	panel.add_theme_stylebox_override("panel", style)
	parent.add_child(panel)

	var label := Label.new()
	label.text = content
	label.add_theme_color_override("font_color", tone if has_tone else palette.muted)
	label.add_theme_font_size_override("font_size", FONT_CAPTION)
	panel.add_child(label)
	return panel


## Compact labelled progress bar for live track readouts (e.g. Stun 3/12).
static func mini_bar(
	parent: Container,
	label_text: String,
	current: int,
	maximum: int,
	palette: ThemePalette,
	warn: bool = false,
	extra_suffix: String = ""
) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 2)
	parent.add_child(box)

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", GAP_TIGHT)
	box.add_child(header)

	var name_lbl := Label.new()
	name_lbl.text = label_text
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_lbl.custom_minimum_size = Vector2(1, 0)
	name_lbl.add_theme_color_override("font_color", palette.muted)
	name_lbl.add_theme_font_size_override("font_size", FONT_CAPTION)
	header.add_child(name_lbl)

	var value_lbl := Label.new()
	value_lbl.text = "%d/%d%s" % [current, maximum, extra_suffix]
	value_lbl.size_flags_horizontal = Control.SIZE_SHRINK_END
	value_lbl.add_theme_color_override("font_color", palette.warning if warn else (palette.text if current > 0 else palette.muted))
	value_lbl.add_theme_font_size_override("font_size", FONT_CAPTION)
	header.add_child(value_lbl)

	var bar := ProgressBar.new()
	bar.show_percentage = false
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.custom_minimum_size = Vector2(0, 6)
	bar.max_value = maxi(1, maximum)
	bar.value = clampi(current, 0, maxi(1, maximum))
	bar.add_theme_stylebox_override("background", flat_style(palette.surface_soft, palette.border, 3))
	bar.add_theme_stylebox_override("fill", flat_style(palette.warning if warn else palette.accent, Color(0, 0, 0, 0), 3))
	box.add_child(bar)
	return box
