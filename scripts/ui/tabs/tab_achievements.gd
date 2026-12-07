extends SheetTab
##
## Achievement points, level, and purchased achievement benefits.
##
## Reuses the multi-select catalog route from Perks/Flaws. The only wrinkle is
## Remove Flaw, which needs a target: rather than opening a second picker after
## the first, it is flattened into one catalog entry per removable flaw, the
## same way a perk with several cost tiers becomes one entry per tier. The list
## stays flat and one confirm applies everything.
##

const CATALOG_ROUTE := preload("res://scenes/ui/routes/catalog_route.tscn")

## Packs achievement id, target id and target value into one catalog entry id.
const FIELD_SEPARATOR := "|"


func watched_sections() -> Array:
	# Achievements buy ability scores, durability and perks, so a purchase can
	# move almost anything; and Remove Flaw depends on the perks/flaws section.
	return CharacterDoc.ALL


func build(container: Container) -> void:
	var split := columns(container)
	_build_progress(split[0])
	_build_purchased(split[1])


func _build_progress(container: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := doc.raw()

	var box := Widgets.section(container, "Achievement Progress", palette)

	var points := AlternityNum.as_int(raw.get("achievement_points", 0))
	var level: int = rules.achievements.achievement_level_for_points(points)

	Widgets.metric(box, "Achievement level", str(level), palette)
	Widgets.metric(box, "Points earned", str(points), palette)

	# achievement_points_available is progress past the last level threshold, not
	# a wallet. Showing it as "Points available" beside "Points spent" -- which is
	# a count of skill points -- put two unrelated currencies side by side and
	# read as though benefits were bought with achievement points. They are not:
	# skill_points_used includes achievement spending, so benefits come out of
	# the one skill-point pool like everything else.
	var into_level: int = rules.achievements.achievement_points_available(raw)
	var to_next: int = rules.achievements.achievement_points_to_next_level(raw)
	if to_next > 0:
		Widgets.progress_metric(
			box, "Progress to level %d" % (level + 1), into_level, into_level + to_next,
			palette, false
		)
		Widgets.muted_text(
			box, "%d more point%s to the next level." % [to_next, "" if to_next == 1 else "s"],
			palette, Widgets.FONT_CAPTION
		)

	# Every point banked into a level becomes a skill point, which is the actual
	# reward for levelling and the thing worth showing here.
	var from_levels: int = rules.achievements.achievement_points_for_current_level(points) 		+ rules.achievements.achievement_skill_bonus(raw)
	if from_levels != 0:
		Widgets.metric(box, "Skill points earned from levels", "+%d" % from_levels, palette)

	Widgets.separator(box, palette)

	var is_at_table: bool = ctx != null and ctx.table != null and ctx.table.is_connected_to_table()
	if not is_at_table:
		var stepper := NumberStepper.new()
		box.add_child(stepper)
		stepper.setup(palette, "Achievement points earned", points, 0, 999)
		stepper.value_changed.connect(func(value: int):
			doc.apply(CharacterDoc.ALL, func(c): rules.achievements.set_achievement_points(c, value))
			save_requested.emit())
	else:
		Widgets.muted_text(box, "Achievement points are awarded and set by the GM at the table.", palette, Widgets.FONT_CAPTION)


func _build_purchased(container: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette

	var box := Widgets.section(container, "Purchased Benefits", palette)

	# Named in the currency they are actually paid in, against the pool they are
	# actually drawn from.
	var summary := doc.summary()
	var sp_used := AlternityNum.as_int(summary.get("skill_points_used", 0))
	var sp_left := AlternityNum.as_int(summary.get("skill_points_remaining", 0))
	Widgets.progress_metric(box, "Skill points", sp_used, sp_used + sp_left, palette)
	Widgets.metric(
		box, "Spent on benefits",
		"%d SP" % rules.achievements.achievement_points_spent(doc.raw()), palette
	)

	var purchased: Array = rules.achievements.selected_achievements(doc.raw())
	if purchased.is_empty():
		Widgets.muted_text(box, "Nothing purchased yet.", palette)

	for entry in purchased:
		_build_purchased_row(box, entry)

	var add := Button.new()
	add.text = "Add Achievement Benefit"
	add.custom_minimum_size = Vector2(0, 44)
	add.pressed.connect(_open_catalog)
	box.add_child(add)


func _build_purchased_row(parent: Container, entry: Dictionary) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var line_id := String(entry.get("line_id", ""))
	var achievement: Dictionary = rules.get_achievement_by_id(String(entry.get("achievement_id", "")))

	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", Widgets.GAP_ROW)
	parent.add_child(row)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 2)
	row.add_child(col)

	var label := Label.new()
	label.text = String(rules.achievements.achievement_display_name(achievement, entry))
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.add_theme_color_override("font_color", palette.text)
	label.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	col.add_child(label)

	var summary_text := String(achievement.get("summary", "")).strip_edges()
	if not summary_text.is_empty():
		Widgets.muted_text(col, summary_text, palette, Widgets.FONT_CAPTION)

	var sp_cost := AlternityNum.as_int(entry.get("cost", 0))
	var ap_cost := AlternityNum.as_int(entry.get("ap_cost", 0))
	var cost := Label.new()
	if ap_cost > 0:
		cost.text = "%d AP" % ap_cost
	elif bool(entry.get("gm_given", false)) and sp_cost == 0:
		cost.text = "GM"
	else:
		cost.text = "%d SP" % sp_cost
	cost.add_theme_color_override("font_color", palette.accent)
	cost.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	row.add_child(cost)

	var remove := Button.new()
	remove.text = "Remove"
	remove.custom_minimum_size = Vector2(84, 36)
	remove.pressed.connect(func():
		ctx.doc.apply(CharacterDoc.ALL, func(c):
			rules.achievements.remove_achievement_purchase(c, line_id))
		save_requested.emit())
	row.add_child(remove)


func _open_catalog() -> void:
	if ctx.router == null:
		return
	var chosen = await ctx.router.push(CATALOG_ROUTE, {
		"palette": ctx.palette,
		"title": "Achievement Benefits",
		"entries": _catalog_entries(),
		"budget_fn": _budget_text,
	})

	if not is_instance_valid(self) or ctx == null or ctx.doc == null:
		return
	if typeof(chosen) != TYPE_ARRAY or chosen.is_empty():
		return

	var rules: AlternityRules = ctx.rules
	ctx.doc.apply(CharacterDoc.ALL, func(c):
		for entry_id in chosen:
			var parts := String(entry_id).split(FIELD_SEPARATOR)
			var achievement_id := parts[0]
			var target_id := ""
			if parts.size() > 1:
				target_id = parts[1]
			var target_value := 0
			if parts.size() > 2:
				target_value = AlternityNum.as_int(parts[2])
			rules.achievements.add_achievement_purchase(c, achievement_id, target_id, target_value))
	save_requested.emit()


## One entry per purchasable benefit, with Remove Flaw expanded per flaw.
##
## Entries that cannot be bought yet are kept and disabled with the reason, so
## the level or point gate is visible rather than the benefit simply missing.
func _catalog_entries() -> Array:
	var rules: AlternityRules = ctx.rules
	var raw := ctx.doc.raw()
	var entries: Array = []

	for achievement in rules.achievement_catalog:
		if typeof(achievement) != TYPE_DICTIONARY:
			continue
		if not rules.is_entry_available(raw, achievement):
			continue

		var achievement_id := String(achievement.get("id", ""))
		if achievement_id == "remove_flaw":
			entries.append_array(_remove_flaw_entries(achievement))
			continue

		var verdict: Dictionary = rules.achievements.can_purchase_achievement(raw, achievement)
		var cost: int = rules.achievements.achievement_purchase_cost(raw, achievement)

		# One benefit is priced in achievement points rather than skill points.
		# Labelling it "0 SP" would read as free when it is the most expensive
		# thing here: it comes straight off progress to the next level.
		var effect: Dictionary = achievement.get("effect", {})
		var price := "%d SP" % cost
		if String(effect.get("type", "")) == "fx_energy_pool":
			price = "%d AP" % rules.achievements.fx_energy_pool_ap_cost(raw)

		entries.append({
			"id": achievement_id,
			"name": String(achievement.get("name", achievement_id)),
			"summary": String(achievement.get("summary", "")),
			"meta": price,
			"disabled": not bool(verdict.get("allowed", false)),
			"reason": String(verdict.get("reason", "")),
		})

	return entries


## Remove Flaw needs a target, so it becomes one entry per selected flaw rather
## than a second picker opened after the first.
func _remove_flaw_entries(achievement: Dictionary) -> Array:
	var rules: AlternityRules = ctx.rules
	var raw := ctx.doc.raw()
	var achievement_id := String(achievement.get("id", ""))

	var flaws: Array = rules.selected_flaws(raw)
	if flaws.is_empty():
		return [{
			"id": "%s%s%s" % [achievement_id, FIELD_SEPARATOR, "none"],
			"name": String(achievement.get("name", "Remove Flaw")),
			"summary": String(achievement.get("summary", "")),
			"meta": "-",
			"disabled": true,
			"reason": "No selected flaw is available to remove.",
		}]

	var out: Array = []
	for flaw in flaws:
		var flaw_id := String(flaw.get("id", ""))
		var bonus := AlternityNum.as_int(flaw.get("bonus", flaw.get("value", 0)))
		var verdict: Dictionary = rules.achievements.can_purchase_achievement(raw, achievement, flaw_id, bonus)
		out.append({
			"id": "%s%s%s%s%d" % [achievement_id, FIELD_SEPARATOR, flaw_id, FIELD_SEPARATOR, bonus],
			"name": "Remove %s" % String(flaw.get("name", flaw_id)),
			"summary": String(achievement.get("summary", "")),
			# Removing a flaw costs double the points it granted.
			"meta": "%d SP" % rules.achievements.achievement_purchase_cost(raw, achievement, bonus),
			"disabled": not bool(verdict.get("allowed", false)),
			"reason": String(verdict.get("reason", "")),
		})
	return out


func _budget_text(selected_ids: Array) -> String:
	var rules: AlternityRules = ctx.rules
	var raw := ctx.doc.raw()
	# Benefits are paid for in skill points, so this is what is left of the skill
	# budget -- not achievement_points_available, which is progress to the next
	# level and buys nothing.
	var available: int = AlternityNum.as_int(
		ctx.doc.summary().get("skill_points_remaining", 0)
	)

	var pending := 0
	for entry_id in selected_ids:
		var parts := String(entry_id).split(FIELD_SEPARATOR)
		var achievement: Dictionary = rules.get_achievement_by_id(parts[0])
		var target_value := 0
		if parts.size() > 2:
			target_value = AlternityNum.as_int(parts[2])
		pending += rules.achievements.achievement_purchase_cost(raw, achievement, target_value)
		var effect: Dictionary = achievement.get("effect", {})
		if String(effect.get("type", "")) == "remove_flaw":
			pending += max(0, target_value)

	var remaining := available - pending
	return "Available %d SP  -  %d selected  =  %d SP remaining" % [available, pending, remaining]
