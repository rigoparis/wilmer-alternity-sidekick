class_name SummarySkillsFxSection
extends RefCounted
##
## Builds the Skills, Psionics, and FX sections of the Summary tab.
##

const ICON_INFO := preload("res://assets/question-square.svg")
const ICON_ROLL := preload("res://assets/dice-d20.svg")


static func build_skills(
	container: Container,
	ctx: SheetContext,
	on_roll: Callable,
	on_detail: Callable
) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()

	var rows: Array = []
	for skill in rules.selected_skills(raw):
		if not rules.is_psionic_skill(skill):
			rows.append(skill)
	if rows.is_empty():
		return

	var box := Widgets.section(container, "Skills", palette)
	Widgets.muted_text(
		box,
		"A broad skill rolls its ability score at +d4. A specialty rolls that "
		+ "ability plus its rank at +d0, or the broad score at +d4 if only the "
		+ "broad is trained.",
		palette, Widgets.FONT_CAPTION
	)
	_build_skill_rows(box, ctx, rows, on_roll, on_detail)


static func build_psionics(
	container: Container,
	ctx: SheetContext,
	on_roll: Callable,
	on_detail: Callable
) -> void:
	var rules: AlternityRules = ctx.rules
	var raw := ctx.doc.raw()

	var rows: Array = []
	for skill in rules.selected_skills(raw):
		if rules.is_psionic_skill(skill):
			rows.append(skill)
	if rows.is_empty():
		return

	var box := Widgets.section(container, "Psionics", ctx.palette)
	_build_skill_rows(box, ctx, rows, on_roll, on_detail)


static func _build_skill_rows(
	box: Container,
	ctx: SheetContext,
	rows: Array,
	on_roll: Callable,
	on_detail: Callable
) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()

	var grid := GridContainer.new()
	grid.columns = 5
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", Widgets.GAP_TIGHT)
	grid.add_theme_constant_override("v_separation", Widgets.GAP_SECTION)
	box.add_child(grid)

	for title in ["Rank", "Skill", "O / G / A", "Die", "Roll"]:
		var hdr := Label.new()
		hdr.text = title
		hdr.add_theme_color_override("font_color", palette.muted)
		hdr.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
		if title == "Skill":
			hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		elif title == "Roll":
			hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		elif title == "O / G / A":
			hdr.tooltip_text = "Ordinary / Good / Amazing"
		grid.add_child(hdr)

	var grouped := SkillViewHelpers.group_skills(rows, rules, raw, false)
	for group in grouped.get("groups", []):
		var broad: Dictionary = group.get("broad", {})
		if not broad.is_empty():
			_add_summary_skill_row(grid, ctx, broad, true, 0, on_roll, on_detail)
		for spec in group.get("specialties", []):
			_add_summary_skill_row(grid, ctx, spec, false, 1, on_roll, on_detail)

	for spec in grouped.get("standalone", []):
		_add_summary_skill_row(grid, ctx, spec, false, 0, on_roll, on_detail)


static func _add_summary_skill_row(
	grid: GridContainer,
	ctx: SheetContext,
	skill: Dictionary,
	is_broad: bool,
	indent_level: int,
	on_roll: Callable,
	on_detail: Callable
) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()
	var skill_id: int = AlternityNum.as_int(skill.get("id", -1))
	var rank: int = rules.skill_rank(raw, skill_id)
	var score: Dictionary = rules.skill_score(raw, skill)
	var full_label := String(rules.skill_label(skill))
	var skill_name := String(skill.get("name", full_label)) if indent_level > 0 else full_label

	# 1. Rank
	var rank_lbl := _detail_cell("Broad" if is_broad else str(rank), palette.muted)
	grid.add_child(rank_lbl)

	# 2. Skill Name & Info button
	var skill_cell := HBoxContainer.new()
	skill_cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	skill_cell.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	grid.add_child(skill_cell)

	var name_btn := _name_link_button(
		("    " + skill_name) if indent_level > 0 else skill_name,
		"View details for %s" % full_label,
		is_broad,
		palette
	)
	name_btn.pressed.connect(func(): on_detail.call(skill))
	skill_cell.add_child(name_btn)

	var info_btn := Widgets.flat_icon_button(
		ICON_INFO, palette, Vector2(22, 22), "View details for %s" % full_label, false, 3
	)
	info_btn.pressed.connect(func(): on_detail.call(skill))
	skill_cell.add_child(info_btn)

	# 3. Score (O / G / A)
	var score_text := "%d / %d / %d" % [
		AlternityNum.as_int(score.get("ordinary", 0)),
		AlternityNum.as_int(score.get("good", 0)),
		AlternityNum.as_int(score.get("amazing", 0)),
	]
	grid.add_child(_detail_cell(score_text, palette.text))

	# 4. Die
	grid.add_child(_detail_cell(String(score.get("die", "+d0")), palette.muted))

	# 5. Roll Button
	var roll_btn := Widgets.flat_icon_button(
		ICON_ROLL, palette, Vector2(34, 28), "Roll %s" % full_label, true, 4
	)
	roll_btn.name = "RollButton_" + str(skill_id)
	roll_btn.disabled = not ctx.can_roll()
	roll_btn.pressed.connect(func(): on_roll.call(skill))
	grid.add_child(roll_btn)


static func build_fx(
	container: Container,
	ctx: SheetContext,
	on_roll: Callable,
	on_detail: Callable
) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()
	if not rules.fx.is_fx_active(raw):
		return

	var selected: Array = rules.fx.selected_fx_skills(raw)
	if selected.is_empty():
		return

	var box := Widgets.section(container, "FX", palette)

	var pool: int = rules.fx.total_energy_pool(raw)
	var pool_bonus: int = rules.fx.energy_pool_bonus(raw)
	var pool_text := str(pool)
	if pool_bonus > 0:
		pool_text = "%d (+%d from achievement)" % [pool, pool_bonus]
	var drain: int = rules.fx.permanent_fx_energy_drain(raw)
	Widgets.metric(box, "Energy pool", pool_text, palette)
	if drain > 0:
		Widgets.metric(box, "Reserved by permanent powers", "-%d" % drain, palette)
		Widgets.metric(box, "Usable", str(maxi(0, pool - drain)), palette)

	var grid := GridContainer.new()
	grid.columns = 6
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", Widgets.GAP_TIGHT)
	grid.add_theme_constant_override("v_separation", Widgets.GAP_SECTION)
	box.add_child(grid)

	for title in ["Rank", "Power", "O / G / A", "Die", "FX Cost", "Roll"]:
		var hdr := Label.new()
		hdr.text = title
		hdr.add_theme_color_override("font_color", palette.muted)
		hdr.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
		if title == "Power":
			hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		elif title == "O / G / A":
			hdr.tooltip_text = "Ordinary / Good / Amazing"
		elif title == "Roll":
			hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		grid.add_child(hdr)

	var groups := SkillViewHelpers.group_fx_powers(selected, rules)
	for group in groups:
		var broad: Dictionary = group.get("broad", {})
		if not broad.is_empty():
			_add_summary_fx_row(grid, ctx, broad, true, 0, on_roll, on_detail)
		for spec in group.get("specialties", []):
			_add_summary_fx_row(grid, ctx, spec, false, 1 if not broad.is_empty() else 0, on_roll, on_detail)

	if rules.fx.is_fx_skill_selected(raw, "Necromancy"):
		_build_necromancy_callout(box, ctx, raw, palette)

	var perms := rules.fx.permanent_fx_effects_summary(raw)
	if not perms.is_empty():
		Widgets.separator(box, palette)
		Widgets.subheading(box, "Always Active Effects", palette)
		for effect in perms:
			_build_permanent_effect(box, effect, palette)


static func _build_necromancy_callout(
	parent: Container,
	ctx: SheetContext,
	raw: Dictionary,
	palette: ThemePalette
) -> void:
	Widgets.separator(parent, palette)
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(palette.surface_soft, palette.accent, 4, true))
	parent.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "School of Necromancy Rules"
	title.add_theme_color_override("font_color", palette.accent)
	title.add_theme_font_size_override("font_size", Widgets.FONT_BODY)
	vbox.add_child(title)

	var z_limit := ctx.rules.fx.zombie_control_limit(raw)
	var z_bonus := ctx.rules.fx.zombie_durability_bonus(raw)
	var bonus_text := " (+%d to minion durability tracks)" % z_bonus if z_bonus > 0 else ""
	var info1 := Widgets.muted_text(
		vbox,
		"• Zombie Control Limit (Animate Dead): %d minions max%s." % [z_limit, bonus_text],
		palette,
		Widgets.FONT_CAPTION
	)
	info1.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info1.custom_minimum_size = Vector2(1, 0)

	var info2 := Widgets.muted_text(
		vbox,
		"• Life Force Substitution: If FX energy is exhausted, you may substitute 2 Fatigue points per 1 missing FX point to cast Necromancy spells.",
		palette,
		Widgets.FONT_CAPTION
	)
	info2.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	info2.custom_minimum_size = Vector2(1, 0)


static func _add_summary_fx_row(
	grid: GridContainer,
	ctx: SheetContext,
	item: Dictionary,
	is_broad: bool,
	indent_level: int,
	on_roll: Callable,
	on_detail: Callable
) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()
	var item_name: String = String(item.get("name", ""))

	# 1. Rank
	var rank_str := "Broad" if is_broad else str(AlternityNum.as_int(item.get("rank", 0)))
	grid.add_child(_detail_cell(rank_str, palette.muted))

	# 2. Power Name & Info button
	var power_cell := HBoxContainer.new()
	power_cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	power_cell.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	grid.add_child(power_cell)

	var name_btn := _name_link_button(
		("    " + item_name) if indent_level > 0 else item_name,
		"View details for %s" % item_name,
		is_broad,
		palette
	)
	name_btn.pressed.connect(func(): on_detail.call(item))
	power_cell.add_child(name_btn)

	var info_btn := Widgets.flat_icon_button(
		ICON_INFO, palette, Vector2(22, 22), "View details for %s" % item_name, false, 3
	)
	info_btn.pressed.connect(func(): on_detail.call(item))
	power_cell.add_child(info_btn)

	# 3. Score (O / G / A)
	var score: Dictionary = rules.fx.fx_skill_score(raw, item_name)
	var usable: bool = bool(score.get("usable", true))
	if usable:
		var score_text := "%d / %d / %d" % [
			AlternityNum.as_int(score.get("ordinary", 0)),
			AlternityNum.as_int(score.get("good", 0)),
			AlternityNum.as_int(score.get("amazing", 0)),
		]
		grid.add_child(_detail_cell(score_text, palette.text))
	else:
		grid.add_child(_detail_cell("-", palette.muted))

	# 4. Die
	grid.add_child(_detail_cell(String(score.get("die", "+d0")) if usable else "-", palette.muted))

	# 5. FX Cost
	var cost_text := SkillViewHelpers.format_fx_cost(rules, raw, item, is_broad)
	grid.add_child(_detail_cell(cost_text, palette.muted))

	# 6. Roll Button
	# Broad-skill rows have no standalone roll — the player rolls the specialty.
	# Permanent powers are always active and never need a check.
	var is_perm_for_roll: bool = (not is_broad) and rules.fx.is_fx_skill_permanent(raw, item_name)
	var roll_tip := "Always active — no roll needed." if is_perm_for_roll else ("Roll %s" % item_name)
	var roll_btn := Widgets.flat_icon_button(ICON_ROLL, palette, Vector2(34, 28), roll_tip, true, 4)
	roll_btn.name = "RollButton_FX_" + item_name.replace(" ", "_")
	roll_btn.disabled = is_broad or is_perm_for_roll or not ctx.can_roll() or not usable
	roll_btn.pressed.connect(func(): on_roll.call(item))
	grid.add_child(roll_btn)


## One always-active power, named and described.
##
## permanent_fx_effects_summary returns {name, description} dictionaries, not
## strings. Both this tab and the FX tab passed each entry straight to String(),
## which has no Dictionary constructor -- so the section crashed for any hero who
## actually had a permanent power, and only for those heroes.
static func _build_permanent_effect(box: Container, effect: Variant, palette: ThemePalette) -> void:
	if typeof(effect) != TYPE_DICTIONARY:
		Widgets.muted_text(box, str(effect), palette, Widgets.FONT_CAPTION)
		return
	var entry: Dictionary = effect
	var effect_name := String(entry.get("name", "")).strip_edges()
	var description := String(entry.get("description", "")).strip_edges()
	if effect_name.is_empty() and description.is_empty():
		return
	Widgets.muted_text(
		box,
		"%s: %s" % [effect_name, description] if not description.is_empty() else effect_name,
		palette, Widgets.FONT_CAPTION
	)


static func _detail_cell(text: String, color: Color) -> Label:
	var lbl := Label.new()
	lbl.text = text
	lbl.add_theme_color_override("font_color", color)
	lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return lbl


static func _name_link_button(
	text: String,
	tooltip: String,
	accented: bool,
	palette: ThemePalette
) -> Button:
	var btn := Button.new()
	btn.flat = true
	btn.text = text
	btn.tooltip_text = tooltip
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.custom_minimum_size = Vector2(1, 0)
	btn.add_theme_color_override("font_color", palette.accent if accented else palette.text)
	btn.add_theme_color_override("font_hover_color", palette.accent)
	btn.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	return btn
