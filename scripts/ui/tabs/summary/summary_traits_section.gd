class_name SummaryTraitsSection
extends RefCounted
##
## Builds the Perks & Flaws, Cybertech, Mutations, Achievement Benefits, and
## Species Rules sections of the Summary tab.
##

const ICON_INFO := preload("res://assets/question-square.svg")


static func build_perks_flaws(container: Container, ctx: SheetContext) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()

	var perks: Array = rules.selected_perks(raw)
	var flaws: Array = rules.selected_flaws(raw)
	if perks.is_empty() and flaws.is_empty():
		return

	var box := Widgets.section(container, "Perks and Flaws", palette)
	for perk in perks:
		_build_option_entry(box, perk, "cost", "SP", palette, rules, raw)
	for flaw in flaws:
		_build_option_entry(box, flaw, "bonus", "SP granted", palette)


static func _build_option_entry(
	box: Container,
	entry: Dictionary,
	value_key: String,
	unit: String,
	palette: ThemePalette,
	rules: AlternityRules = null,
	raw: Dictionary = {}
) -> void:
	var label := String(entry.get("name", ""))
	if rules != null and not raw.is_empty():
		var entry_id := String(entry.get("id", ""))
		if entry_id == "heightened_ability":
			var target_stat := rules.heightened_ability_target(raw)
			if not target_stat.is_empty():
				label += " (%s)" % target_stat
		elif entry_id == "fx_mastery":
			var target_fx := rules.fx_mastery_target(raw)
			label += " (%s, -1 step)" % target_fx if not target_fx.is_empty() else " (not chosen)"
		elif entry_id == "fx_awareness":
			var aware_type := rules.fx_awareness_target(raw)
			if not aware_type.is_empty():
				label += " (%s)" % aware_type
		elif entry_id == "fx_resistance":
			var resist_type := rules.fx_resistance_target(raw)
			if not resist_type.is_empty():
				label += " (%s)" % resist_type
	if bool(entry.get("gm_given", false)):
		label += "  (GM)"
	Widgets.metric(
		box, label, "%d %s" % [AlternityNum.as_int(entry.get(value_key, 0)), unit], palette
	)
	var description := String(entry.get("description", entry.get("summary", ""))).strip_edges()
	if not description.is_empty():
		Widgets.muted_text(box, description, palette, Widgets.FONT_CAPTION)


static func build_cybertech(container: Container, ctx: SheetContext) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()
	if not rules.cybertech.cybertech_enabled(raw):
		return

	var installed: Array = rules.cybertech.installed_cybertech(raw)
	if installed.is_empty():
		return

	var box := Widgets.section(container, "Cybertech", palette)
	Widgets.progress_metric(
		box, "Cyber tolerance",
		rules.cybertech.cyber_tolerance_used(raw),
		rules.cybertech.cyber_tolerance_total(raw),
		palette
	)

	for install in installed:
		var item: Dictionary = install.get("item", {})
		Widgets.metric(
			box,
			String(item.get("name", "")),
			String(install.get("quality", "")).capitalize(),
			palette
		)
		var description := String(item.get("description", item.get("summary", ""))).strip_edges()
		if not description.is_empty():
			Widgets.muted_text(box, description, palette, Widgets.FONT_CAPTION)


static func build_mutations(
	container: Container,
	ctx: SheetContext,
	on_mutation_detail: Callable
) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()

	var is_mutant := rules.mutations.mutations_enabled(raw)
	var advantages: Array = rules.mutations.selected_mutation_advantages(raw)
	var drawbacks: Array = rules.mutations.selected_mutation_drawbacks(raw)
	if not is_mutant and advantages.is_empty() and drawbacks.is_empty():
		return

	var box := Widgets.section(container, "Mutations", palette)

	if is_mutant:
		var mut_data: Dictionary = raw.get("mutations", {})
		var origin_id := String(mut_data.get("origin", ""))
		var uniqueness_id := String(mut_data.get("uniqueness", ""))
		var origin_data: Dictionary = rules.mutations.get_mutation_origin_by_id(origin_id)
		var uniqueness_data: Dictionary = rules.mutations.get_mutation_uniqueness_by_id(origin_id, uniqueness_id)

		var origin_name := String(origin_data.get("name", origin_id)).strip_edges()
		var uniq_name := String(uniqueness_data.get("name", uniqueness_id)).strip_edges()
		if not origin_name.is_empty() or not uniq_name.is_empty():
			var origin_desc: String
			if not origin_name.is_empty() and not uniq_name.is_empty():
				origin_desc = "%s — %s" % [origin_name, uniq_name]
			elif not origin_name.is_empty():
				origin_desc = origin_name
			else:
				origin_desc = uniq_name
			Widgets.metric(box, "Origin", origin_desc, palette)

		var adv_used: int = rules.mutations.mutation_advantage_points_used(raw)
		var adv_total: int = AlternityNum.as_int(mut_data.get("advantage_points", 0))
		var adv_dist: String = rules.mutations.mutation_distribution_label(raw, "advantage")
		var adv_text := "%d / %d points" % [adv_used, adv_total]
		if not adv_dist.is_empty():
			adv_text += " (%s)" % adv_dist
		Widgets.metric(box, "Advantage points", adv_text, palette)

		var draw_used: int = rules.mutations.mutation_drawback_points_used(raw)
		var draw_total: int = AlternityNum.as_int(mut_data.get("drawback_points", 0))
		var draw_dist: String = rules.mutations.mutation_distribution_label(raw, "drawback")
		var draw_text := "%d / %d points" % [draw_used, draw_total]
		if not draw_dist.is_empty():
			draw_text += " (%s)" % draw_dist
		Widgets.metric(box, "Drawback points", draw_text, palette)

		Widgets.separator(box, palette)

	Widgets.subheading(box, "Advantages", palette)
	Widgets.muted_text(
		box,
		"Mutation powers requiring a check use the listed skill, or an untrained "
		+ "check at 1/2 the related ability score with a +d4 situation die.",
		palette, Widgets.FONT_CAPTION
	)
	if advantages.is_empty():
		Widgets.muted_text(box, "None selected.", palette, Widgets.FONT_DETAIL)
	else:
		for mutation in advantages:
			_build_mutation_entry(box, mutation, true, palette, on_mutation_detail)

	Widgets.separator(box, palette)
	Widgets.subheading(box, "Drawbacks", palette)
	Widgets.muted_text(
		box,
		"Drawbacks reducing ability scores or causing weakness affect the "
		+ "related ability from Table P51 (STR→INT, DEX→STR, CON→DEX, INT→PER, WIL→CON, PER→WIL).",
		palette, Widgets.FONT_CAPTION
	)
	if drawbacks.is_empty():
		Widgets.muted_text(box, "None selected.", palette, Widgets.FONT_DETAIL)
	else:
		for drawback in drawbacks:
			_build_mutation_entry(box, drawback, false, palette, on_mutation_detail)


static func _build_mutation_entry(
	box: Container,
	entry: Dictionary,
	is_advantage: bool,
	palette: ThemePalette,
	on_mutation_detail: Callable
) -> void:
	var item_box := VBoxContainer.new()
	item_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	item_box.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	box.add_child(item_box)

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", Widgets.GAP_ROW)
	item_box.add_child(header)

	var label_text := String(entry.get("name", "Unknown"))
	if bool(entry.get("gm_given", false)):
		label_text += " (GM)"

	var name_label := Label.new()
	name_label.text = label_text
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.custom_minimum_size = Vector2(1, 0)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.add_theme_color_override("font_color", palette.accent if is_advantage else palette.text)
	name_label.add_theme_font_size_override("font_size", Widgets.FONT_BODY)
	header.add_child(name_label)

	var right_cell := HBoxContainer.new()
	right_cell.size_flags_horizontal = Control.SIZE_SHRINK_END
	right_cell.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	header.add_child(right_cell)

	var info_btn := Widgets.flat_icon_button(
		ICON_INFO, palette, Vector2(22, 22), "View details for %s" % label_text, false, 3
	)
	info_btn.pressed.connect(func(): on_mutation_detail.call(entry))
	right_cell.add_child(info_btn)

	var tier := String(entry.get("tier", "")).capitalize()
	var points := AlternityNum.as_int(entry.get("points", 0))
	var related := String(entry.get("related_ability", "")).strip_edges()

	var meta_parts: Array = []
	if not tier.is_empty():
		meta_parts.append(tier)
	if points > 0:
		meta_parts.append("%d %s" % [points, "pt" if points == 1 else "pts"])
	if not related.is_empty():
		meta_parts.append(related)

	var meta_label := Label.new()
	meta_label.text = " • ".join(meta_parts)
	meta_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	meta_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	meta_label.size_flags_horizontal = Control.SIZE_SHRINK_END
	meta_label.add_theme_color_override("font_color", palette.muted)
	meta_label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	right_cell.add_child(meta_label)

	var description := String(entry.get("description", entry.get("summary", ""))).strip_edges()
	if not description.is_empty():
		Widgets.muted_text(item_box, description, palette, Widgets.FONT_CAPTION)


static func build_achievements(container: Container, ctx: SheetContext) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()

	var purchased: Array = rules.achievements.selected_achievements(raw)
	if purchased.is_empty():
		return

	var box := Widgets.section(container, "Achievement Benefits", palette)
	for entry in purchased:
		var achievement: Dictionary = rules.get_achievement_by_id(
			String(entry.get("achievement_id", ""))
		)
		Widgets.metric(
			box,
			String(rules.achievements.achievement_display_name(achievement, entry)),
			"%d SP" % AlternityNum.as_int(entry.get("cost", 0)),
			palette
		)
		var summary_text := String(achievement.get("summary", "")).strip_edges()
		if not summary_text.is_empty():
			Widgets.muted_text(box, summary_text, palette, Widgets.FONT_CAPTION)


## Species rules and the rolls they modify.
##
## These are the lines that decide a check at the table, and were previously
## reachable only by remembering which species you picked and looking it up.
static func build_species_notes(container: Container, ctx: SheetContext) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()

	var rule_notes: Array = rules.species_rule_notes(raw)
	var roll_notes: Array = rules.species_roll_notes_for_character(raw)
	if rule_notes.is_empty() and roll_notes.is_empty():
		return

	var box := Widgets.section(container, "Species Rules", palette)
	for note in rule_notes:
		Widgets.text(box, "- %s" % String(note), palette, Widgets.FONT_CAPTION)
	if not roll_notes.is_empty():
		Widgets.subheading(box, "Roll notes", palette)
		for note in roll_notes:
			Widgets.text(box, "- %s" % String(note), palette, Widgets.FONT_CAPTION)
