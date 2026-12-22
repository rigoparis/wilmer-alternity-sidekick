extends SheetTab
##
## Perks and flaws: what is taken, and a catalog to take more from.
##
## Pulled into the vertical slice specifically to exercise the multi-select
## catalog route. Cybertech has no overlay and the character list only opens a
## dialog, so without this the architecture gate would never test the riskiest
## new interaction: picking several things with a live budget, presented
## full-screen on a phone and as a centred panel on a desktop.
##
## Perks with several cost tiers appear as one catalog entry per tier rather
## than opening a second picker, so the flat list stays flat.
##

## The six abilities, in sheet order.
const ABILITIES := ["STR", "DEX", "CON", "INT", "WIL", "PER"]

const CATALOG_ROUTE := preload("res://scenes/ui/routes/catalog_route.tscn")

## Separates the perk id from its chosen cost in a catalog entry id.
const TIER_SEPARATOR := "|"


func watched_sections() -> Array:
	return [
		CharacterDoc.PERKS_FLAWS, CharacterDoc.SKILLS, CharacterDoc.ACHIEVEMENTS,
		CharacterDoc.ABILITIES, CharacterDoc.CYBERTECH, CharacterDoc.FX,
		CharacterDoc.OPTIONAL_RULES, CharacterDoc.META, CharacterDoc.SUPPLEMENTS,
	]


func build(container: Container) -> void:
	# The budget spans both, since it counts against them together.
	_build_budget(container)
	var split := columns(container)
	_build_list(split[0], "perk")
	_build_list(split[1], "flaw")


func _build_budget(container: Container) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()

	var box := Widgets.section(container, "Budget", palette)

	# Perks and flaws share the single Skill Points pool with skills and
	# achievement benefits, so show the shared pool bar first and the perk
	# breakdown beneath it -- matching the Skills, Achievements, and FX tabs.
	var summary := ctx.doc.summary()
	var sp_used := AlternityNum.as_int(summary.get("skill_points_used", 0))
	var sp_left := AlternityNum.as_int(summary.get("skill_points_remaining", 0))
	Widgets.progress_metric(box, "Skill points", sp_used, sp_used + sp_left, palette)
	Widgets.metric(box, "Spent on perks", "%d SP" % rules.perk_points_used(raw), palette)

	# The three-of-each limit applies to chosen perks and flaws; GM-given ones
	# do not count against it, which is why the non_gm_* counts are used here.
	Widgets.progress_metric(box, "Perks chosen", rules.non_gm_perk_count(raw), 3, palette)
	Widgets.progress_metric(box, "Flaws chosen", rules.non_gm_flaw_count(raw), 3, palette)
	Widgets.metric(box, "Skill points from flaws", "+%d" % rules.flaw_skill_points_bonus(raw), palette)


func _build_list(container: Container, kind: String) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()
	var is_perk := kind == "perk"

	var heading := "Perks" if is_perk else "Flaws"
	var box := Widgets.section(container, heading, palette)
	Widgets.muted_text(
		box,
		"Perks cost skill points. A starting hero can choose up to three."
			if is_perk else
			"Flaws add skill points. A starting hero can choose up to three.",
		palette,
		Widgets.FONT_CAPTION
	)

	var selected: Array = rules.selected_perks(raw) if is_perk else rules.selected_flaws(raw)
	if selected.is_empty():
		Widgets.muted_text(box, "None taken yet.", palette)

	for entry in selected:
		_build_selected_row(box, entry, kind)
		# A perk that asks the player a question renders it beneath its row.
		if is_perk:
			var perk_id := String(entry.get("id", ""))
			if perk_id == "heightened_ability":
				_build_heightened_ability_picker(box)
			elif perk_id == "fx_mastery":
				_build_fx_mastery_picker(box)
			elif perk_id == "fx_awareness":
				_build_fx_type_picker(box, "fx_awareness", "FX type detected by FX Awareness")
			elif perk_id == "fx_resistance":
				_build_fx_type_picker(box, "fx_resistance", "FX type resisted by FX Resistance (+2 RM)")

	var add := Button.new()
	add.text = "Add %s" % ("Perk" if is_perk else "Flaw")
	add.custom_minimum_size = Vector2(0, 44)
	add.pressed.connect(_open_catalog.bind(kind))
	box.add_child(add)


## Which ability Heightened Ability raises.
##
## Without this the perk did nothing: the rules looked for the choice and no
## screen could make it, so ten skill points bought a point of nothing.
func _build_heightened_ability_picker(parent: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var current := rules.heightened_ability_target(doc.raw())

	var label := Label.new()
	label.text = "Ability raised by Heightened Ability"
	label.add_theme_color_override("font_color", palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size = Vector2(0, 42)
	picker.add_item("Not chosen yet", 0)
	var selected_index := 0
	for index in ABILITIES.size():
		var ability := String(ABILITIES[index])
		picker.add_item(ability, index + 1)
		if ability == current:
			selected_index = index + 1
	picker.select(selected_index)
	picker.item_selected.connect(func(index: int):
		var chosen := "" if index <= 0 else String(ABILITIES[index - 1])
		doc.apply(CharacterDoc.ALL, func(c): rules.set_heightened_ability_target(c, chosen))
		save_requested.emit())
	parent.add_child(picker)

	if current.is_empty():
		Widgets.muted_text(
			parent,
			"Choose one, or the perk grants nothing.",
			palette, Widgets.FONT_CAPTION
		)


## Which FX specialty skill FX Mastery grants its -1 step bonus to.
func _build_fx_mastery_picker(parent: Container) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()
	var current := rules.fx_mastery_target(raw)

	var label := Label.new()
	label.text = "FX specialty mastered (-1 step bonus)"
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.add_theme_color_override("font_color", palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", Widgets.GAP_ROW)
	parent.add_child(row)

	var chosen_lbl := Label.new()
	chosen_lbl.name = "FxMasteryTargetLabel"
	chosen_lbl.text = current if not current.is_empty() else "Not chosen yet"
	chosen_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	chosen_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	chosen_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	chosen_lbl.custom_minimum_size = Vector2(1, 0)
	chosen_lbl.add_theme_color_override("font_color", palette.accent if not current.is_empty() else palette.muted)
	chosen_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	row.add_child(chosen_lbl)

	var choose_btn := Button.new()
	choose_btn.name = "ChooseFxMasterySkillButton"
	choose_btn.text = "Change..." if not current.is_empty() else "Choose skill..."
	choose_btn.custom_minimum_size = Vector2(116, 38)
	choose_btn.clip_text = true
	choose_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	choose_btn.add_theme_stylebox_override("normal", Widgets.flat_style(palette.surface_soft, palette.accent, 6))
	choose_btn.pressed.connect(_choose_fx_mastery_skill)
	row.add_child(choose_btn)

	if current.is_empty():
		Widgets.muted_text(
			parent,
			"Choose an FX specialty skill, or FX Mastery grants no bonus.",
			palette, Widgets.FONT_CAPTION
		)


func _build_fx_type_picker(parent: Container, perk_id: String, prompt: String) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var current: String = (
		rules.fx_awareness_target(doc.raw())
		if perk_id == "fx_awareness"
		else rules.fx_resistance_target(doc.raw())
	)

	var label := Label.new()
	label.text = prompt
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.add_theme_color_override("font_color", palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var picker := OptionButton.new()
	picker.name = "FxTypePicker_" + perk_id
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size = Vector2(0, 42)
	picker.add_item("Not chosen yet", 0)
	var selected_index := 0
	for index in AlternityRules.FX_TYPES.size():
		var fx_type := String(AlternityRules.FX_TYPES[index])
		picker.add_item(fx_type, index + 1)
		if fx_type == current:
			selected_index = index + 1
	picker.select(selected_index)
	picker.item_selected.connect(func(index: int):
		var chosen := "" if index <= 0 else String(AlternityRules.FX_TYPES[index - 1])
		doc.apply([CharacterDoc.PERKS_FLAWS, CharacterDoc.FX], func(c):
			if perk_id == "fx_awareness":
				rules.set_fx_awareness_target(c, chosen)
			else:
				rules.set_fx_resistance_target(c, chosen))
		save_requested.emit())
	parent.add_child(picker)

	if current.is_empty():
		Widgets.muted_text(
			parent,
			"Choose one, or the perk has no chosen FX type.",
			palette, Widgets.FONT_CAPTION
		)


func _fx_mastery_catalog_entries() -> Array:
	var rules: AlternityRules = ctx.rules
	var raw := ctx.doc.raw()
	var selected_entries: Array = []
	var other_entries: Array = []
	var seen: Dictionary = {}

	# Offer the hero's currently selected FX specialty skills first so choosing
	# one of their own powers takes a single tap.
	for item in rules.fx.selected_fx_skills(raw):
		if String(item.get("type", "")) != "specialty":
			continue
		var skill_name := String(item.get("name", ""))
		if skill_name.is_empty() or seen.has(skill_name):
			continue
		seen[skill_name] = true
		var broad_name := String(item.get("broad_skill", ""))
		var rank := AlternityNum.as_int(item.get("rank", 1), 1)
		selected_entries.append({
			"id": skill_name,
			"name": skill_name,
			"summary": "%s  •  Selected on hero (Rank %d)" % [broad_name, rank],
			"source": String(item.get("source", "")),
			"meta": "Rank %d" % rank,
		})

	for broad in rules.fx.get_broad_skills_for_character(raw):
		var broad_name := String(broad.get("name", ""))
		for spec in rules.fx.get_specialty_skills_for_broad_and_character(broad_name, raw):
			var skill_name := String(spec.get("name", ""))
			if skill_name.is_empty() or seen.has(skill_name):
				continue
			seen[skill_name] = true
			other_entries.append({
				"id": skill_name,
				"name": skill_name,
				"summary": "%s  •  %s" % [broad_name, String(spec.get("category", ""))],
				"source": String(spec.get("source", "")),
				"meta": String(spec.get("ability", "")),
			})

	other_entries.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
	var entries: Array = []
	entries.append_array(selected_entries)
	entries.append_array(other_entries)
	return entries


func _choose_fx_mastery_skill() -> void:
	if ctx == null or ctx.router == null or ctx.doc == null or ctx.rules == null:
		return
	var chosen = await ctx.router.push(CATALOG_ROUTE, {
		"palette": ctx.palette,
		"title": "FX Mastery: Choose FX Specialty",
		"entries": _fx_mastery_catalog_entries(),
		"single_select": true,
		"budget_fn": func(_ids: Array) -> String:
			return "Pick one FX specialty skill to receive a -1 step bonus.",
	})
	if not is_instance_valid(self) or ctx == null or ctx.doc == null:
		return
	if typeof(chosen) != TYPE_ARRAY or chosen.is_empty():
		return
	var picked_name := String(chosen[0])
	var rules: AlternityRules = ctx.rules
	ctx.doc.apply([CharacterDoc.PERKS_FLAWS, CharacterDoc.FX], func(c):
		rules.set_fx_mastery_target(c, picked_name))
	save_requested.emit()


func _build_selected_row(parent: Container, entry: Dictionary, kind: String) -> void:
	var palette := ctx.palette
	var is_perk := kind == "perk"
	var definition: Dictionary = entry.get("definition", entry)
	var entry_id := String(definition.get("id", entry.get("id", "")))
	# Perk rows carry "cost", flaw rows carry "bonus" -- reading only "cost" made
	# every taken flaw render "+0 SP" while the budget above it totalled them
	# correctly.
	var value := AlternityNum.as_int(entry.get("value", entry.get("cost" if is_perk else "bonus", 0)))

	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", Widgets.GAP_ROW)
	parent.add_child(row)

	var label := Label.new()
	label.text = String(definition.get("name", entry_id))
	label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)
	label.add_theme_color_override("font_color", palette.text)
	label.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	row.add_child(label)

	var via_achievement := is_perk and bool(entry.get("granted_by_achievement", false))
	var via_gm := bool(entry.get("gm_given", false))
	var cost := Label.new()
	if via_achievement:
		cost.text = "Achievement"
	elif via_gm:
		cost.text = "GM-given"
	else:
		cost.text = ("%d SP" % value) if is_perk else ("+%d SP" % value)
	cost.add_theme_color_override("font_color", palette.accent)
	cost.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	row.add_child(cost)

	var remove := Button.new()
	remove.text = "Remove"
	remove.custom_minimum_size = Vector2(84, 36)
	if via_achievement:
		remove.disabled = true
		remove.tooltip_text = "Remove this perk from the Achievements tab."
	else:
		remove.pressed.connect(func(): _remove(kind, entry_id))
	row.add_child(remove)

	# Under the row rather than in it, so the name/cost/remove columns keep their
	# widths on a phone.
	var source := String(definition.get("source", ""))
	if not source.is_empty():
		Widgets.muted_text(parent, source, palette, Widgets.FONT_CAPTION)


func _remove(kind: String, entry_id: String) -> void:
	var rules: AlternityRules = ctx.rules
	# Selecting with a value of 0 is how the rules layer clears a choice.
	ctx.doc.apply([CharacterDoc.PERKS_FLAWS], func(c):
		if kind == "perk":
			rules.set_perk_selected(c, entry_id, 0)
		else:
			rules.set_flaw_selected(c, entry_id, 0))
	save_requested.emit()


func _open_catalog(kind: String) -> void:
	if ctx.router == null:
		return
	var is_perk := kind == "perk"
	var chosen = await ctx.router.push(CATALOG_ROUTE, {
		"palette": ctx.palette,
		"title": "Choose Perks" if is_perk else "Choose Flaws",
		"entries": _catalog_entries(kind),
		"budget_fn": _budget_text.bind(kind),
	})

	# The tab can be rebuilt or the sheet closed while the catalog is open.
	if not is_instance_valid(self) or ctx == null or ctx.doc == null:
		return
	if typeof(chosen) != TYPE_ARRAY or chosen.is_empty():
		return

	var rules: AlternityRules = ctx.rules
	var added_fx_mastery := false
	ctx.doc.apply([CharacterDoc.PERKS_FLAWS, CharacterDoc.FX], func(c):
		for entry_id in chosen:
			var parts := String(entry_id).split(TIER_SEPARATOR)
			var id := parts[0]
			var value := 0
			if parts.size() > 1:
				value = AlternityNum.as_int(parts[1])
			if is_perk:
				rules.set_perk_selected(c, id, value)
				if id == "fx_mastery":
					added_fx_mastery = true
			else:
				rules.set_flaw_selected(c, id, value))
	save_requested.emit()
	if added_fx_mastery and is_instance_valid(self) and rules.fx_mastery_target(ctx.doc.raw()).is_empty():
		await _choose_fx_mastery_skill()


## One entry per cost tier, so a perk offering 4 or 8 points appears twice with
## its price rather than needing a second picker to choose between them.
func _catalog_entries(kind: String) -> Array:
	return build_catalog_entries(ctx.rules, ctx.doc.raw(), kind)


## Shared catalog builder for both the player's Perks/Flaws tab and the GM's
## Give Perk / Give Flaw picker so both filter through `rules.is_entry_available`
## and label graded severities identically.
static func build_catalog_entries(rules: AlternityRules, raw: Dictionary, kind: String) -> Array:
	var is_perk := kind == "perk"
	var source: Dictionary = rules.perks_by_id if is_perk else rules.flaws_by_id

	var ids: Array = source.keys()
	ids.sort()

	var entries: Array = []
	for id in ids:
		var definition: Dictionary = source[id]
		if not rules.is_entry_available(raw, definition):
			continue
		var taken: bool = rules.is_perk_selected(raw, id) if is_perk else rules.is_flaw_selected(raw, id)
		var options: Array = definition.get("cost_options" if is_perk else "bonus_options", [])
		if options.is_empty():
			options = [0]

		# Graded flaws and perks come in several severities. Each row indicates its grade/severity.
		var graded := options.size() > 1
		var severities := severity_names(options, id)
		for index in options.size():
			var value := AlternityNum.as_int(options[index])
			var display := String(definition.get("name", id))
			var summary_text := String(definition.get("summary", ""))
			if graded:
				# Named where the manuals name them, priced where they do not.
				var severity := String(severities[index]) if index < severities.size() else ""
				display = "%s (%s)" % [display, severity] if not severity.is_empty() \
					else "%s (%s%d SP)" % [display, "" if is_perk else "+", value]
				summary_text = "Grade %d of %d. %s" % [index + 1, options.size(), summary_text]
			entries.append({
				"id": "%s%s%d" % [id, TIER_SEPARATOR, value],
				"name": display,
				"summary": summary_text,
				"source": String(definition.get("source", "")),
				"meta": ("%d SP" % value) if is_perk else ("+%d SP" % value),
				"taken": taken,
			})
	return entries


## Severity labels for a graded flaw or perk, or an empty array if priced by default.
static func severity_names(options: Array, option_id: String = "") -> Array:
	var vals := []
	for o in options:
		vals.append(AlternityNum.as_int(o))

	if vals == [2, 4, 6]:
		return ["Minor", "Moderate", "Severe"]
	elif vals == [1, 3, 5]:
		return ["Rare Material", "Uncommon Material", "Common Material"]
	elif vals == [3, 6, 9]:
		return ["1 FX Type", "2 FX Types", "3 FX Types"]
	elif vals == [4, 8]:
		return ["Neutral Spirit", "Hostile Spirit"]
	elif vals == [2, 4]:
		return ["Delayed/Looping", "Erroneous Action"]
	elif vals == [3, 6] and option_id == "hidden_identity":
		return ["No Records (Cash Only)", "Complete False Identity"]
	elif vals == [4, 6] and option_id == "superior_talent":
		return ["2 Broads (2 Specs each)", "1 Broad (Up to 4 Specs)"]
	return []


## Live header text while choosing. Shows what the selection would cost on top
## of what is already spent, which is the thing you previously had to close the
## catalog to find out.
func _budget_text(selected_ids: Array, kind: String) -> String:
	var rules: AlternityRules = ctx.rules
	var raw := ctx.doc.raw()
	var is_perk := kind == "perk"

	var pending := 0
	for entry_id in selected_ids:
		var parts := String(entry_id).split(TIER_SEPARATOR)
		if parts.size() > 1:
			pending += AlternityNum.as_int(parts[1])

	var available: int = AlternityNum.as_int(
		ctx.doc.summary().get("skill_points_remaining", 0)
	)
	if is_perk:
		var remaining := available - pending
		return "Available %d SP  -  %d selected  =  %d SP remaining  (%d / 3 perks)" % [
			available, pending, remaining, rules.non_gm_perk_count(raw) + selected_ids.size(),
		]

	var remaining := available + pending
	return "Available %d SP  +  %d selected  =  %d SP remaining  (%d / 3 flaws)" % [
		available, pending, remaining, rules.non_gm_flaw_count(raw) + selected_ids.size(),
	]
