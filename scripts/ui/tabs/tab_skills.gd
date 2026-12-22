extends SheetTab
##
## Skill points, chosen skills, and the picker to buy more.
##
## Shares SkillPicker with the Psionics tab. The old UI shared a function
## instead -- _render_skill_picker, parameterised by an is_psionics boolean that
## also switched four member variables in pairs. Two instances of a control need
## no pairs.
##

const DETAIL_ROUTE := preload("res://scenes/ui/routes/skill_detail_route.tscn")
const CUSTOM_SKILL_ROUTE := preload("res://scenes/ui/routes/custom_skill_route.tscn")
const TRACK_TERRAINS_ROUTE := preload("res://scenes/ui/routes/track_terrains_route.tscn")
const CONFIRM_ROUTE := preload("res://scenes/ui/routes/confirm_route.tscn")

var _budget_host: Container
var _tracker_host: Container
var _selected_host: Container
var _picker: SkillPicker
var _editing_skills: bool = false


## Declares custom scroll handling only on wide (desktop) layouts so the outer sheet
## can scroll naturally on mobile devices without inner scroll traps.
func has_custom_scroll() -> bool:
	return ctx != null and ctx.is_wide_layout


## Overridden by the Psionics tab.
func picker_mode() -> int:
	return SkillPicker.Mode.NORMAL


func heading() -> String:
	return "Skills"


func watched_sections() -> Array:
	# Skill scores derive from abilities, flaws and perks affect budget,
	# cybertech and FX skills spend SP, and achievements raise rank caps.
	return [
		CharacterDoc.SKILLS, CharacterDoc.ABILITIES,
		CharacterDoc.PERKS_FLAWS, CharacterDoc.ACHIEVEMENTS, CharacterDoc.META,
		CharacterDoc.CYBERTECH, CharacterDoc.FX, CharacterDoc.OPTIONAL_RULES,
	]


func unbind() -> void:
	super.unbind()
	_budget_host = null
	_tracker_host = null
	_selected_host = null
	_picker = null
	_editing_skills = false


## Rebuild in-place when internal hosts are valid to preserve the catalog's
## active ability tab, search filter, and scroll position.
func _rebuild() -> void:
	if _budget_host != null and is_instance_valid(_budget_host) \
			and _selected_host != null and is_instance_valid(_selected_host):
		_render_budget(_budget_host)
		if _tracker_host != null and is_instance_valid(_tracker_host):
			_render_trackers(_tracker_host)
		if _editing_skills:
			if _picker != null and is_instance_valid(_picker):
				_picker.refresh_skills()
			else:
				if ctx.is_wide_layout:
					_render_skills_panel_desktop(_selected_host)
				else:
					_render_skills_panel_mobile(_selected_host)
		else:
			if ctx.is_wide_layout:
				_render_skills_panel_desktop(_selected_host)
			else:
				_render_skills_panel_mobile(_selected_host)
		return
	super._rebuild()


func build(container: Container) -> void:
	_budget_host = null
	_tracker_host = null
	_selected_host = null
	_picker = null

	if ctx.is_wide_layout:
		_build_wide_layout(container)
	else:
		_build_compact_layout(container)


func _build_wide_layout(container: Container) -> void:
	# Top main panel: Budget and Trackers span full width
	_budget_host = VBoxContainer.new()
	_budget_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.add_child(_budget_host)
	_render_budget(_budget_host)

	_tracker_host = VBoxContainer.new()
	_tracker_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.add_child(_tracker_host)
	_render_trackers(_tracker_host)

	# Main panel: Selected Skills (condensed view) or Catalog (on edit)
	_selected_host = VBoxContainer.new()
	_selected_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_selected_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	container.add_child(_selected_host)
	_render_skills_panel_desktop(_selected_host)


func _build_compact_layout(container: Container) -> void:
	# Mobile: panels on a single page scroll without inner scroll containers
	_budget_host = VBoxContainer.new()
	_budget_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.add_child(_budget_host)
	_render_budget(_budget_host)

	_tracker_host = VBoxContainer.new()
	_tracker_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.add_child(_tracker_host)
	_render_trackers(_tracker_host)

	_selected_host = VBoxContainer.new()
	_selected_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.add_child(_selected_host)
	_render_skills_panel_mobile(_selected_host)


func _render_budget(host: Container) -> void:
	for child in host.get_children():
		child.hide()
		child.queue_free()
	_build_budget(host)


func _render_trackers(host: Container) -> void:
	for child in host.get_children():
		child.hide()
		child.queue_free()
	_build_trackers(host)


func _set_editing_skills(editing: bool) -> void:
	_editing_skills = editing
	if _selected_host != null and is_instance_valid(_selected_host):
		if ctx.is_wide_layout:
			_render_skills_panel_desktop(_selected_host)
		else:
			_render_skills_panel_mobile(_selected_host)
		layout_changed.emit()


func _build_panel_header_actions() -> Control:
	var toggle_btn := Widgets.edit_toggle_button(_editing_skills, ctx.palette)
	toggle_btn.pressed.connect(func(): _set_editing_skills(not _editing_skills))
	if picker_mode() != SkillPicker.Mode.NORMAL:
		return toggle_btn

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)

	var custom_btn := Button.new()
	custom_btn.name = "AddCustomSkillButton"
	custom_btn.text = "+ Custom"
	custom_btn.tooltip_text = "Add a custom broad or specialty skill"
	custom_btn.custom_minimum_size = Vector2(0, 34)
	custom_btn.add_theme_stylebox_override("normal", Widgets.flat_style(ctx.palette.surface_soft, ctx.palette.accent, 6))
	custom_btn.add_theme_color_override("font_color", ctx.palette.accent)
	custom_btn.pressed.connect(_open_custom_skill_dialog)
	row.add_child(custom_btn)

	row.add_child(toggle_btn)
	return row


func _render_skills_panel_desktop(host: Container) -> void:
	for child in host.get_children():
		child.hide()
		child.queue_free()

	_picker = null
	var rows := _selected_skills_rows()
	var term := "Powers" if picker_mode() == SkillPicker.Mode.PSIONIC else "Skills"

	var title := "%s Catalog" % term if _editing_skills else "Selected %s (%d)" % [term, rows.size()]
	var box := Widgets.section_with_action(host, title, _build_panel_header_actions(), ctx.palette)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Widgets.expand_section(box)

	if _editing_skills:
		_picker = SkillPicker.new()
		_picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
		box.add_child(_picker)
		_picker.setup(ctx, picker_mode())
		_picker.change_requested.connect(func(): save_requested.emit())
		_picker.detail_requested.connect(_open_detail)
		return

	# View Mode: Selected Skills / Powers table
	if rows.is_empty():
		Widgets.muted_text(box, "No %s selected yet." % term.to_lower(), ctx.palette, Widgets.FONT_CAPTION)
		Widgets.muted_text(box, "Click 'Edit' above to open the %s catalog." % term.to_lower(), ctx.palette, Widgets.FONT_CAPTION)
		return

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(0, 200)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)

	var margin := MarginContainer.new()
	margin.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	margin.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_theme_constant_override("margin_right", 14)
	scroll.add_child(margin)

	_populate_selected_skills_table(margin, rows)


func _render_skills_panel_mobile(host: Container) -> void:
	for child in host.get_children():
		child.hide()
		child.queue_free()

	_picker = null
	var rows := _selected_skills_rows()
	var term := "Powers" if picker_mode() == SkillPicker.Mode.PSIONIC else "Skills"

	var title := "%s Catalog" % term if _editing_skills else "Selected %s (%d)" % [term, rows.size()]
	var box := Widgets.section_with_action(host, title, _build_panel_header_actions(), ctx.palette)

	if _editing_skills:
		_picker = SkillPicker.new()
		box.add_child(_picker)
		_picker.setup(ctx, picker_mode())
		_picker.change_requested.connect(func(): save_requested.emit())
		_picker.detail_requested.connect(_open_detail)
		return

	if rows.is_empty():
		Widgets.muted_text(box, "No %s selected yet." % term.to_lower(), ctx.palette, Widgets.FONT_CAPTION)
	else:
		_populate_selected_skills_table(box, rows)


func _populate_selected_skills_table(container: Container, rows: Array) -> void:
	if not ctx.is_wide_layout:
		_populate_selected_skills_cards(container, rows)
		return

	var palette := ctx.palette

	var grid := GridContainer.new()
	grid.columns = 5
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	grid.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	container.add_child(grid)

	for title in ["Cost", "Rank", "Skill", "Score", "Die"]:
		var hdr := Label.new()
		hdr.text = title
		hdr.add_theme_color_override("font_color", palette.muted)
		hdr.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
		if title == "Skill":
			hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		grid.add_child(hdr)

	var grouped: Dictionary = _group_selected_skills(rows)
	var sorted_groups: Array = grouped.get("groups", [])
	var standalone: Array = grouped.get("standalone", [])

	for group in sorted_groups:
		var broad: Dictionary = group.get("broad", {})
		if not broad.is_empty():
			_add_skill_grid_row(grid, broad, true, 0)
		for specialty in group.get("specialties", []):
			_add_skill_grid_row(grid, specialty, false, 1)

	for specialty in standalone:
		_add_skill_grid_row(grid, specialty, false, 0)


## The desktop table has five useful columns, but their intrinsic widths cannot
## fit inside a phone card. Compact rows put identity above the numeric details,
## preserving all five values without horizontal scrolling or clipped content.
func _populate_selected_skills_cards(container: Container, rows: Array) -> void:
	var grouped: Dictionary = _group_selected_skills(rows)
	var sorted_groups: Array = grouped.get("groups", [])
	var standalone: Array = grouped.get("standalone", [])

	for group in sorted_groups:
		var broad: Dictionary = group.get("broad", {})
		if not broad.is_empty():
			_add_skill_card_row(container, broad, true, 0)
		for specialty in group.get("specialties", []):
			_add_skill_card_row(container, specialty, false, 1)

	for specialty in standalone:
		_add_skill_card_row(container, specialty, false, 0)


func _add_skill_card_row(container: Container, skill: Dictionary, is_broad: bool, indent_level: int) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()
	var skill_id: int = AlternityNum.as_int(skill.get("id", -1))
	var rank: int = rules.skill_rank(raw, skill_id)
	var score: Dictionary = rules.skill_score(raw, skill)

	var card := VBoxContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_constant_override("separation", 0)
	container.add_child(card)

	var heading_row := HBoxContainer.new()
	heading_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	heading_row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	card.add_child(heading_row)

	if indent_level > 0:
		var indent := Control.new()
		indent.custom_minimum_size = Vector2(12, 0)
		heading_row.add_child(indent)

	var name_button := Button.new()
	name_button.flat = true
	name_button.text = String(skill.get("name", rules.skill_label(skill)))
	name_button.tooltip_text = "View details for %s" % rules.skill_label(skill)
	name_button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_button.clip_text = true
	name_button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_button.custom_minimum_size = Vector2(1, 36)
	name_button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_button.add_theme_color_override("font_color", palette.accent if is_broad else palette.text)
	name_button.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	name_button.pressed.connect(func(): _open_detail(skill))
	heading_row.add_child(name_button)

	var rank_label := Label.new()
	rank_label.text = "Broad" if is_broad else "Rank %d" % rank
	rank_label.add_theme_color_override("font_color", palette.muted)
	rank_label.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	heading_row.add_child(rank_label)

	var die_label := Label.new()
	die_label.text = String(score.get("die", "+d0"))
	die_label.add_theme_color_override("font_color", palette.muted)
	die_label.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	heading_row.add_child(die_label)

	var detail_row := HBoxContainer.new()
	detail_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	card.add_child(detail_row)

	var is_free: bool = is_broad and rules.is_free_species_skill(raw, skill_id)
	var total_cost: int = rules.skill_rank_total_cost(raw, skill)
	var cost_label := Label.new()
	cost_label.text = "Free" if (is_free or total_cost <= 0) else "%d SP" % total_cost
	cost_label.add_theme_color_override("font_color", palette.muted)
	cost_label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	detail_row.add_child(cost_label)

	var detail_spacer := Control.new()
	detail_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	detail_row.add_child(detail_spacer)

	var ordinary: int = AlternityNum.as_int(score.get("ordinary", 0))
	var good: int = AlternityNum.as_int(score.get("good", 0))
	var amazing: int = AlternityNum.as_int(score.get("amazing", 0))
	var score_label := Label.new()
	score_label.text = "O %d / G %d / A %d" % [ordinary, good, amazing]
	score_label.add_theme_color_override("font_color", palette.text)
	score_label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	detail_row.add_child(score_label)


func _add_skill_grid_row(grid: GridContainer, skill: Dictionary, is_broad: bool, indent_level: int) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()
	var skill_id: int = AlternityNum.as_int(skill.get("id", -1))
	var rank: int = rules.skill_rank(raw, skill_id)
	var score: Dictionary = rules.skill_score(raw, skill)

	# 1. Cost
	var is_free: bool = is_broad and rules.is_free_species_skill(raw, skill_id)
	var total_cost: int = rules.skill_rank_total_cost(raw, skill)
	var cost_str := "Free" if (is_free or total_cost <= 0) else "%d SP" % total_cost

	var cost_lbl := Label.new()
	cost_lbl.text = cost_str
	cost_lbl.add_theme_color_override("font_color", palette.muted)
	cost_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	cost_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	grid.add_child(cost_lbl)

	# 2. Rank
	var rank_str := "Broad" if is_broad else str(rank)
	var rank_lbl := Label.new()
	rank_lbl.text = rank_str
	rank_lbl.add_theme_color_override("font_color", palette.muted)
	rank_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	rank_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	grid.add_child(rank_lbl)

	# 3. Skill Name
	var name_btn := Button.new()
	name_btn.flat = true
	var skill_name := String(skill.get("name", rules.skill_label(skill)))
	name_btn.text = ("    " + skill_name) if indent_level > 0 else skill_name
	name_btn.tooltip_text = "View details for %s" % rules.skill_label(skill)
	name_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_btn.clip_text = true
	name_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_btn.add_theme_color_override("font_color", palette.accent if is_broad else palette.text)
	name_btn.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	name_btn.pressed.connect(func(): _open_detail(skill))
	grid.add_child(name_btn)

	# 4. Score
	var ord_val: int = AlternityNum.as_int(score.get("ordinary", 0))
	var good_val: int = AlternityNum.as_int(score.get("good", 0))
	var amaz_val: int = AlternityNum.as_int(score.get("amazing", 0))
	var score_lbl := Label.new()
	score_lbl.text = "O %d / G %d / A %d" % [ord_val, good_val, amaz_val]
	score_lbl.add_theme_color_override("font_color", palette.text)
	score_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	score_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	grid.add_child(score_lbl)

	# 5. Die
	var die_str: String = String(score.get("die", "+d0"))
	var die_lbl := Label.new()
	die_lbl.text = die_str
	die_lbl.add_theme_color_override("font_color", palette.muted)
	die_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	die_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	grid.add_child(die_lbl)


func _selected_skills_rows() -> Array:
	var rules: AlternityRules = ctx.rules
	var raw := ctx.doc.raw()
	var rows: Array = []
	var is_psi := picker_mode() == SkillPicker.Mode.PSIONIC
	for skill in rules.selected_skills(raw):
		if rules.is_psionic_skill(skill) == is_psi:
			rows.append(skill)
	return rows


func _group_selected_skills(rows: Array) -> Dictionary:
	return SkillViewHelpers.group_skills(rows, ctx.rules, ctx.doc.raw(), true)


## A tab whose skills draw on a live resource puts its tracker here, between the
## budget and the catalog: the budget is a creation-time question, the catalog a
## shopping one, and the tracker the only part of the tab used mid-session. The
## Skills tab itself has no such resource.
func _build_trackers(container: Container) -> void:
	if picker_mode() != SkillPicker.Mode.NORMAL or ctx == null or ctx.rules == null or ctx.doc == null:
		return
	var raw := ctx.doc.raw()
	var slots: int = ctx.rules.track.terrain_slots(raw)
	if slots <= 0:
		return
	var terrains: Array = ctx.rules.track.terrains_of(raw)
	var edit_btn := Button.new()
	edit_btn.name = "EditTrackTerrainsButton"
	edit_btn.text = "Edit Terrains"
	edit_btn.custom_minimum_size = Vector2(0, 34)
	edit_btn.clip_text = false
	edit_btn.text_overrun_behavior = TextServer.OVERRUN_NO_TRIMMING
	Widgets.apply_button_style(edit_btn, ctx.palette.surface_soft, ctx.palette.accent, 6)
	edit_btn.add_theme_color_override("font_color", ctx.palette.accent)
	edit_btn.pressed.connect(_open_track_terrains_dialog)

	var box := Widgets.section_with_action(
		container,
		"Track Terrains (%d / %d)" % [terrains.size(), slots],
		edit_btn,
		ctx.palette
	)
	if terrains.is_empty():
		var empty_lbl := Widgets.text(
			box,
			"Choose %d terrain type%s for your Investigate–track repertoire (-1 step in repertoire, +1 outside; PHB p. 94)." % [
				slots, "" if slots == 1 else "s"
			],
			ctx.palette,
			Widgets.FONT_CAPTION,
			ctx.palette.accent
		)
		empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty_lbl.custom_minimum_size = Vector2(1, 0)
	else:
		var names: PackedStringArray = []
		for t in terrains:
			names.append(String(t))
		var list_lbl := Widgets.text(box, ", ".join(names), ctx.palette, Widgets.FONT_DETAIL)
		list_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		list_lbl.custom_minimum_size = Vector2(1, 0)
		if terrains.size() < slots:
			var rem := slots - terrains.size()
			var more_lbl := Widgets.text(
				box,
				"%d more terrain slot%s available from your Track rank." % [rem, "" if rem == 1 else "s"],
				ctx.palette,
				Widgets.FONT_CAPTION,
				ctx.palette.accent
			)
			more_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			more_lbl.custom_minimum_size = Vector2(1, 0)


func _open_track_terrains_dialog() -> void:
	if ctx == null or ctx.router == null or ctx.doc == null or ctx.rules == null:
		return
	var raw := ctx.doc.raw()
	var slots: int = ctx.rules.track.terrain_slots(raw)
	if slots <= 0:
		return
	var chosen = await ctx.router.push(TRACK_TERRAINS_ROUTE, {
		"palette": ctx.palette,
		"slots": slots,
		"terrains": ctx.rules.track.terrains_of(raw),
	})
	if not is_instance_valid(self) or typeof(chosen) != TYPE_ARRAY:
		return
	ctx.doc.apply([CharacterDoc.SKILLS], func(c):
		ctx.rules.track.set_terrains(c, chosen))
	save_requested.emit()


func _build_budget(container: Container) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var summary := ctx.doc.summary()

	var box := Widgets.section(container, "%s Budget" % heading(), palette)

	# Bars, not bare numbers. Mid-build the question is always "have I got room",
	# and "18" and "30" on separate rows makes you do the subtraction yourself.
	var sp_used := AlternityNum.as_int(summary.get("skill_points_used", 0))
	var sp_left := AlternityNum.as_int(summary.get("skill_points_remaining", 0))
	Widgets.progress_metric(box, "Skill points", sp_used, sp_used + sp_left, palette)

	var skill_sp := AlternityNum.as_int(summary.get("skill_purchase_points_used", 0))
	if sp_used != skill_sp:
		var parts: Array = []
		if skill_sp > 0:
			parts.append("%d skills" % skill_sp)
		var perk_sp := AlternityNum.as_int(summary.get("perk_points_used", 0))
		if perk_sp > 0:
			parts.append("%d perks" % perk_sp)
		var ach_sp := AlternityNum.as_int(summary.get("achievement_benefit_points_used", 0))
		if ach_sp > 0:
			parts.append("%d achievements" % ach_sp)
		var other_sp := sp_used - skill_sp - perk_sp - ach_sp
		if other_sp > 0:
			parts.append("%d other" % other_sp)
		if not parts.is_empty():
			Widgets.muted_text(box, "Shared pool: " + ", ".join(parts) + ".", palette, Widgets.FONT_CAPTION)

	var broad_used := AlternityNum.as_int(summary.get("broad_skills_used", 0))
	var broad_left := AlternityNum.as_int(summary.get("broad_skills_remaining", 0))
	Widgets.progress_metric(box, "Broad skills", broad_used, broad_used + broad_left, palette)

	# Two different limits, and conflating them is what let a skill jump several
	# ranks at once, so both are stated.
	var raw := ctx.doc.raw()
	var level := AlternityNum.as_int(raw.get("achievement_level", 1), 1)
	Widgets.metric(
		box, "Specialty rank ceiling",
		str(rules.max_skill_rank_for_character(raw)), palette
	)
	Widgets.muted_text(
		box,
		"Specialties may be bought up to rank 3 while creating the hero."
			if level <= 1 else
		"After creation a specialty gains at most one rank at a time.",
		palette, Widgets.FONT_CAPTION
	)



func _open_custom_skill_dialog() -> void:
	if ctx == null or ctx.router == null or ctx.doc == null or ctx.rules == null:
		return
	var created = await ctx.router.push(CUSTOM_SKILL_ROUTE, {
		"palette": ctx.palette,
		"rules": ctx.rules,
		"character": ctx.doc.raw(),
	})
	if not is_instance_valid(self) or ctx == null or ctx.doc == null or ctx.rules == null:
		return
	if typeof(created) != TYPE_DICTIONARY or created.is_empty():
		return
	var rules: AlternityRules = ctx.rules
	ctx.doc.apply(CharacterDoc.ALL, func(c):
		rules.add_custom_skill(c, created, true))
	save_requested.emit()


func _open_detail(skill: Dictionary) -> void:
	if ctx.router == null:
		return
	var rules: AlternityRules = ctx.rules
	# skill_detail resolves rank, cost and rule notes for this character, which
	# is richer than the bare catalog record.
	var detail: Dictionary = rules.skill_detail(skill, ctx.doc.raw())
	var is_custom: bool = rules.is_custom_skill(skill)
	var answer = await ctx.router.push(DETAIL_ROUTE, {
		"palette": ctx.palette,
		"data": detail,
		"title": String(detail.get("name", rules.skill_label(skill, ctx.doc.raw()))),
		"skill": skill,
		"can_roll": ctx.can_roll(),
		"can_delete": is_custom,
	})
	if not is_instance_valid(self):
		return
	if typeof(answer) != TYPE_DICTIONARY:
		return
	if bool(answer.get("delete", false)):
		var target_skill: Dictionary = answer.get("skill", skill)
		var target_id: int = AlternityNum.as_int(target_skill.get("id", -1), -1)
		if target_id >= AlternityRules.CUSTOM_SKILL_ID_BASE:
			var confirm_msg := "Remove custom skill \"%s\" from this hero?" % String(target_skill.get("name", "Custom Skill"))
			if String(target_skill.get("type", "")) == "broad":
				confirm_msg += " Any custom specialties under this broad skill will also be removed."
			var confirmed = await ctx.router.push(CONFIRM_ROUTE, {
				"palette": ctx.palette,
				"title": "Delete custom skill?",
				"message": confirm_msg,
				"confirm_text": "Delete",
				"cancel_text": "Keep",
				"destructive": true,
			})
			if not is_instance_valid(self) or confirmed != true:
				return
			ctx.doc.apply(CharacterDoc.ALL, func(c):
				rules.remove_custom_skill(c, target_id))
			save_requested.emit()
		return
	# The detail view closes asking to roll rather than rolling itself: it is a
	# reference page, and a page that reached for the tray would need the runner,
	# the transport and the character it deliberately does not have.
	if bool(answer.get("roll", false)):
		await ctx.checks.run(ctx.doc, answer.get("skill", skill))
