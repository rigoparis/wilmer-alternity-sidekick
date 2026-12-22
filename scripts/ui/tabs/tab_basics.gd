extends SheetTab
##
## Identity, setting, species, profession and ability scores.
##
## Owns the Setting selector, which is what gates Dark Matter content
## everywhere else -- changing it here changes which FX faiths, mutations and
## catalog entries the rest of the sheet will offer. That is why setting is a
## global-blast-radius change: it invalidates every other tab.
##
## The four profession-specific choices (Free Agent resistance bonus, Combat
## Spec bonus specialty, Mindwalker psionic focus, Diplomat bonus) appear only
## for the profession that has them, rather than being drawn greyed-out for
## everyone.
##

## Ability order is fixed by the rules, not alphabetical.
const ABILITIES := ["STR", "DEX", "CON", "INT", "WIL", "PER"]

const ABILITY_NAMES := {
	"STR": "Strength",
	"DEX": "Dexterity",
	"CON": "Constitution",
	"INT": "Intelligence",
	"WIL": "Will",
	"PER": "Personality",
}

## Value stored on the character, and the label shown for it.
##
## A disabled entry is still listed rather than hidden, and still selectable if a
## saved character already holds it: a setting that vanishes from the picker
## takes the hero's answer with it, and the next save writes back whatever
## happened to be at index 0.
const SETTINGS := [
	{"value": "Core", "label": "Core", "enabled": true},
	{"value": "Dark*Matter", "label": "Dark*Matter", "enabled": true},
	{"value": "Star*Drive", "label": "Star*Drive (Planned)", "enabled": false},
]


## Width reserved for an ability's name, so the six steppers line up.
const ABILITY_LABEL_WIDTH := 168


## The age rows, in the order they run. Mirrors AlternityRules.AGE_MODIFIERS.
const AGE_CATEGORIES := [
	"adolescent", "young_adult", "mature", "middle_aged", "old", "ancient",
]

var _selected_pkg_idx: int = -1
var _selected_faith_choice_idx: int = 0


func watched_sections() -> Array:
	# Everything: species, profession and abilities all cascade, and the setting
	# selector changes what the whole sheet may show.
	return CharacterDoc.ALL


func build(container: Container) -> void:
	# Who the hero is on the left, what they are made of on the right. The old
	# UI split this tab the same way when wide.
	var split := columns(container)
	_build_identity(split[0])
	_build_advancement(split[0])
	_build_origin(split[0])
	_build_abilities(split[1])
	_build_profession_options(split[1])


# --- Identity --------------------------------------------------------------

func _build_identity(container: Container) -> void:
	var doc := ctx.doc
	var palette := ctx.palette
	var rules: AlternityRules = ctx.rules
	var box := Widgets.section(container, "Hero", palette)
	PortraitView.add_to(box, String(doc.raw().get("portrait", "")), doc.get_hero_name(), palette, 112)
	var picture := Button.new()
	picture.text = "Choose portrait"
	picture.custom_minimum_size.y = 42
	picture.pressed.connect(_choose_portrait)
	box.add_child(picture)
	if not String(doc.raw().get("portrait", "")).is_empty():
		var remove := Button.new()
		remove.text = "Remove portrait"
		remove.pressed.connect(func():
			doc.apply([CharacterDoc.META], func(c): c.erase("portrait"))
			save_requested.emit())
		box.add_child(remove)

	_text_field(box, "Hero name", doc.get_hero_name(), func(value: String):
		doc.set_hero_name(value)
		save_requested.emit())
	_text_field(box, "Player", doc.get_player_name(), func(value: String):
		doc.set_player_name(value)
		save_requested.emit())
	_text_field(box, "Career", doc.get_career(), func(value: String):
		doc.set_career(value)
		save_requested.emit())

	if rules.is_dark_matter(doc.raw()):
		_build_career_packages(box)

	_build_setting_picker(box)

	_build_age_picker(box)


func _choose_portrait() -> void:
	var dialog := FileDialog.new()
	dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	dialog.access = FileDialog.ACCESS_FILESYSTEM
	dialog.use_native_dialog = true
	dialog.filters = PackedStringArray(CharacterPortrait.FILE_DIALOG_FILTERS)
	add_child(dialog)
	dialog.canceled.connect(dialog.queue_free)
	dialog.file_selected.connect(func(path: String):
		var result := CharacterPortrait.import_file(path)
		dialog.queue_free()
		if result.has("error"):
			var notice := AcceptDialog.new()
			notice.dialog_text = String(result["error"])
			add_child(notice)
			notice.confirmed.connect(notice.queue_free)
			notice.canceled.connect(notice.queue_free)
			notice.popup_centered()
			return
		ctx.doc.apply([CharacterDoc.META], func(c): c["portrait"] = result["portrait"])
		save_requested.emit())
	dialog.popup_centered_ratio(0.8)


func _build_career_packages(parent: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := doc.raw()

	var pkgs: Array = rules.available_career_packages(raw)
	if pkgs.is_empty():
		return

	Widgets.separator(parent, palette)

	var label := Label.new()
	label.text = "Career Package"
	label.add_theme_color_override("font_color", palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size = Vector2(0, 42)
	parent.add_child(picker)

	picker.add_item("— Select a career package to apply —", 0)

	var current_career := doc.get_career()
	var preselected := 0

	for i in pkgs.size():
		var pkg: Dictionary = pkgs[i]
		var pkg_name := String(pkg.get("name", ""))
		var cost := rules.career_package_cost(raw, pkg, _selected_faith_choice_idx)
		picker.add_item("%s (%d SP)" % [pkg_name, cost], i + 1)
		if _selected_pkg_idx == i:
			preselected = i + 1
		elif _selected_pkg_idx < 0 and pkg_name == current_career:
			preselected = i + 1

	picker.select(preselected)

	var selected_idx := preselected - 1
	if selected_idx >= 0 and selected_idx < pkgs.size():
		var pkg: Dictionary = pkgs[selected_idx]
		_build_package_details(parent, pkg, selected_idx)

	picker.item_selected.connect(func(index: int):
		_selected_pkg_idx = index - 1
		_selected_faith_choice_idx = 0
		_rebuild())


func _build_package_details(parent: Container, pkg: Dictionary, _pkg_idx: int) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := doc.raw()

	var desc := String(pkg.get("description", "")).strip_edges()
	if not desc.is_empty():
		var desc_label := Label.new()
		desc_label.text = desc
		desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc_label.custom_minimum_size = Vector2(1, 0)
		desc_label.add_theme_color_override("font_color", palette.text)
		desc_label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
		parent.add_child(desc_label)

	var source := String(pkg.get("source", "")).strip_edges()
	if not source.is_empty():
		Widgets.muted_text(parent, "Source: %s" % source, palette, Widgets.FONT_CAPTION)

	var faith_choices: Array = pkg.get("faith_choices", [])
	if not faith_choices.is_empty():
		var faith_label := Label.new()
		faith_label.text = "Tradition Choice"
		faith_label.add_theme_color_override("font_color", palette.muted)
		faith_label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
		parent.add_child(faith_label)

		var faith_picker := OptionButton.new()
		faith_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		faith_picker.custom_minimum_size = Vector2(0, 42)
		for f_i in faith_choices.size():
			var fc: Dictionary = faith_choices[f_i]
			var f_name := String(fc.get("name", ""))
			var f_cost := rules.career_package_cost(raw, pkg, f_i)
			faith_picker.add_item("%s (%d SP)" % [f_name, f_cost], f_i)
		faith_picker.select(clampi(_selected_faith_choice_idx, 0, faith_choices.size() - 1))
		faith_picker.item_selected.connect(func(f_idx: int):
			_selected_faith_choice_idx = f_idx
			_rebuild())
		parent.add_child(faith_picker)

	# Summary of skills included
	var skill_summaries: Array = []
	for item in pkg.get("skills", []):
		var s_name := String(item.get("name", ""))
		var s_type := String(item.get("type", "specialty"))
		var rank := AlternityNum.as_int(item.get("rank", 1))
		if s_type == "broad":
			skill_summaries.append(s_name)
		else:
			skill_summaries.append("%s %d" % [s_name, rank])
	if not faith_choices.is_empty():
		var chosen_fc: Dictionary = faith_choices[clampi(_selected_faith_choice_idx, 0, faith_choices.size() - 1)]
		for item in chosen_fc.get("skills", []):
			var f_name := String(item.get("name", ""))
			var rank := AlternityNum.as_int(item.get("rank", 1))
			skill_summaries.append("%s %d" % [f_name, rank])

	Widgets.muted_text(
		parent,
		"Includes: %s" % (", ".join(skill_summaries)),
		palette,
		Widgets.FONT_CAPTION
	)

	var apply_btn := Button.new()
	var total_cost := rules.career_package_cost(raw, pkg, _selected_faith_choice_idx)
	apply_btn.text = "Apply %s (%d SP)" % [String(pkg.get("name", "")), total_cost]
	apply_btn.custom_minimum_size = Vector2(0, 44)
	apply_btn.pressed.connect(func():
		var pkg_id := String(pkg.get("id", ""))
		doc.apply(CharacterDoc.ALL, func(c):
			rules.apply_career_package(c, pkg_id, _selected_faith_choice_idx)
		)
		save_requested.emit()
	)
	parent.add_child(apply_btn)



## Level and the achievement points that drive it.
##
## Lives here as well as on the Achievements tab because this is where the
## hero's level is read, and levelling up was unreachable from it -- the only
## input for earned points was a tab away.
func _build_advancement(container: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := doc.raw()

	var box := Widgets.section(container, "Advancement", palette)

	var points := AlternityNum.as_int(raw.get("achievement_points", 0))
	var level: int = rules.achievements.achievement_level_for_points(points)
	Widgets.metric(box, "Achievement level", str(level), palette)

	var into_level: int = rules.achievements.achievement_points_available(raw)
	var to_next: int = rules.achievements.achievement_points_to_next_level(raw)
	if to_next > 0:
		Widgets.progress_metric(
			box, "Progress to level %d" % (level + 1), into_level, into_level + to_next,
			palette, false
		)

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


## Age category, and what it is currently doing to the hero.
##
## A selector rather than a read-only line: age was derived and displayed with
## no way to change it. Whether it moves any ability score depends on the
## age_effects optional rule, so the row says which of the two it is instead of
## leaving a control that silently does nothing.
func _build_age_picker(parent: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var current := String(rules.age_category(doc.raw()))

	var label := Label.new()
	label.text = "Age category"
	label.add_theme_color_override("font_color", palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size = Vector2(0, 42)
	var selected := 0
	for i in AGE_CATEGORIES.size():
		var id := String(AGE_CATEGORIES[i])
		picker.add_item(id.capitalize().replace("_", " "), i)
		if id == current:
			selected = i
	picker.select(selected)
	picker.item_selected.connect(func(index: int):
		var chosen := String(AGE_CATEGORIES[index])
		doc.apply(CharacterDoc.ALL, func(c): c["age_category"] = chosen)
		save_requested.emit())
	parent.add_child(picker)

	if rules.optional_rule_enabled(doc.raw(), "age_effects"):
		var mods: Array = []
		for ability in ["STR", "DEX", "CON", "INT", "WIL", "PER"]:
			var delta: int = rules.age_modifier(doc.raw(), ability)
			if delta != 0:
				mods.append("%s %+d" % [ability, delta])
		Widgets.muted_text(
			parent,
			"Applies: %s" % (", ".join(mods) if not mods.is_empty() else "no ability change"),
			palette, Widgets.FONT_CAPTION
		)
	else:
		Widgets.muted_text(
			parent,
			"Age categories are off for this campaign, so every hero counts as a "
			+ "Young Adult for rules purposes. Recorded here for reference only.",
			palette, Widgets.FONT_CAPTION
		)


## The control that decides which optional-setting content the rest of the sheet
## may offer.
func _build_setting_picker(parent: Container) -> void:
	var doc := ctx.doc
	var palette := ctx.palette
	var current := String(doc.raw().get("setting", "Core"))

	var label := Label.new()
	label.text = "Setting"
	label.add_theme_color_override("font_color", palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size = Vector2(0, 42)
	var selected := 0
	for i in SETTINGS.size():
		picker.add_item(String(SETTINGS[i]["label"]), i)
		var is_enabled: bool = bool(SETTINGS[i].get("enabled", true))
		# Stored values have varied ("Dark*Matter" and "Dark Matter" both
		# appear), so match loosely rather than on an exact string.
		if _same_setting(current, String(SETTINGS[i]["value"])):
			selected = i
		elif not is_enabled:
			picker.set_item_disabled(i, true)
	picker.select(selected)
	parent.add_child(picker)

	picker.item_selected.connect(func(index: int):
		var chosen := String(SETTINGS[index]["value"])
		if _same_setting(current, chosen):
			return
		# ALL, not META: the setting determines which FX faiths, mutations and
		# catalog entries every other tab may show.
		doc.apply(CharacterDoc.ALL, func(c): c["setting"] = chosen)
		save_requested.emit())

	Widgets.muted_text(
		parent,
		"Setting and books determine which rules and catalogs apply, but never hide a species or profession. The GM reviews whether each hero fits the campaign. Star*Drive is planned for a future update.",
		palette,
		Widgets.FONT_CAPTION
	)


## Compare two setting names tolerantly.
##
## Saved characters contain both "Dark*Matter" and "Dark Matter", and the rules
## matcher is likewise fuzzy; an exact comparison here would silently fail to
## preselect the stored value and look like the setting had reset to Core.
func _same_setting(a: String, b: String) -> bool:
	var left := a.strip_edges().to_lower().replace("*", " ").replace("-", " ")
	var right := b.strip_edges().to_lower().replace("*", " ").replace("-", " ")
	return left == right


# --- Species and profession ------------------------------------------------

func _build_origin(container: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var box := Widgets.section(container, "Origin", palette)

	# Through the rules layer, not off rules.species: a species can be gated by
	# setting and by optional rule, and a picker that listed the catalog raw
	# offered Dark*Matter's Greys to a Core hero without erroring.
	var species_entries: Array = rules.available_species(doc.raw())
	_id_picker(
		box, "Species", species_entries, doc.get_species_id(),
		func(id: int):
			doc.set_species_id(id)
			save_requested.emit()
	)

	var professions: Array = rules.available_professions(doc.raw())
	_id_picker(
		box, "Profession", professions, doc.get_profession_id(),
		func(id: int):
			doc.set_profession_id(id)
			save_requested.emit()
	)

	_build_species_detail(box)
	_build_profession_detail(box)


## What the chosen species is, and what taking it actually gives you.
##
## The tab showed a species picker and nothing else -- it read species["summary"],
## a key the data does not have, so the line never rendered and the mechanical
## notes that do exist were never surfaced anywhere. Choosing a race meant
## knowing the manual already, which is the opposite of the point.
func _build_species_detail(parent: Container) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()
	var species := rules.get_species_by_id(ctx.doc.get_species_id())
	if species.is_empty():
		return

	Widgets.separator(parent, palette)
	Widgets.subheading(parent, String(species.get("name", "Species")), palette)

	var description := String(species.get("description", "")).strip_edges()
	if not description.is_empty():
		Widgets.text(parent, description, palette, Widgets.FONT_CAPTION)

	# Derived from the same fields the rules read, so this cannot drift from what
	# the species actually does.
	var limits: Dictionary = species.get("ability_limits", {})
	var bands: Array = []
	for ability in ABILITIES:
		var band: Array = limits.get(ability, [])
		if band.size() >= 2:
			bands.append("%s %d-%d" % [
				ability, AlternityNum.as_int(band[0]), AlternityNum.as_int(band[1])
			])
	if not bands.is_empty():
		Widgets.metric(parent, "Ability range", "  ".join(bands), palette)

	var free_names: Array = []
	for skill_id in rules.get_free_skill_ids(raw):
		var skill_name := rules.skill_name_for_id(AlternityNum.as_int(skill_id))
		if not skill_name.is_empty():
			free_names.append(skill_name)
	if not free_names.is_empty():
		Widgets.metric(parent, "Free broad skills", ", ".join(free_names), palette)

	var skill_bonus := AlternityNum.as_int(species.get("skill_points", 0))
	if skill_bonus != 0:
		Widgets.metric(parent, "Bonus skill points", "%+d" % skill_bonus, palette)
	var broad_bonus := AlternityNum.as_int(species.get("broad_skills", 0))
	if broad_bonus != 0:
		Widgets.metric(parent, "Bonus broad skills", "%+d" % broad_bonus, palette)

	# A step modifier, not a die string: 0 for most species, -1 for T'sa. A
	# negative step is an improvement, so it is worth saying so rather than
	# printing a bare "-1".
	var action_step := AlternityNum.as_int(species.get("action_step", 0))
	if action_step != 0:
		Widgets.metric(
			parent, "Action check",
			"%+d step%s" % [action_step, "" if abs(action_step) == 1 else "s"]
				+ ("  (better)" if action_step < 0 else "  (worse)"),
			palette
		)

	var durability := AlternityNum.as_float(species.get("durability_multiplier", 1.0), 1.0)
	if not is_equal_approx(durability, 1.0):
		Widgets.metric(parent, "Durability", "CON x %s" % Widgets.format_number(durability), palette)

	if bool(species.get("psionic", false)):
		var psi := AlternityNum.as_float(species.get("psi_multiplier", 1.0), 1.0)
		Widgets.metric(parent, "Psionic", "yes, energy pool WIL x %s" % Widgets.format_number(psi), palette)
	if bool(species.get("can_fly", false)):
		Widgets.metric(parent, "Flight", "can fly", palette)
	elif bool(species.get("can_glide", false)):
		Widgets.metric(parent, "Flight", "can glide", palette)

	for note in species.get("notes", []):
		Widgets.muted_text(parent, "- %s" % String(note), palette, Widgets.FONT_CAPTION)


## What the chosen profession is and what it grants.
##
## The notes were already written, with sources, and nothing displayed them.
## The first is the description; the rest are the mechanical grants.
func _build_profession_detail(parent: Container) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var profession := rules.get_profession_by_id(ctx.doc.get_profession_id())
	if profession.is_empty():
		return

	Widgets.separator(parent, palette)
	Widgets.subheading(parent, String(profession.get("name", "Profession")), palette)

	var minimums: Dictionary = profession.get("ability_minimums", {})
	var required: Array = []
	for ability in ABILITIES:
		if minimums.has(ability):
			required.append("%s %d" % [ability, AlternityNum.as_int(minimums[ability])])
	if not required.is_empty():
		Widgets.metric(parent, "Requires", "  ".join(required), palette)

	var notes: Array = profession.get("notes", [])
	for i in notes.size():
		var note := String(notes[i])
		if i == 0:
			Widgets.text(parent, note, palette, Widgets.FONT_CAPTION)
		else:
			Widgets.muted_text(parent, "- %s" % note, palette, Widgets.FONT_CAPTION)


# --- Abilities -------------------------------------------------------------

func _build_abilities(container: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var box := Widgets.section(container, "Abilities", palette)

	var spent: int = rules.ability_total(doc.raw())
	var target: int = rules.ability_point_total(doc.raw())
	var is_at_table: bool = ctx != null and ctx.table != null and ctx.table.is_connected_to_table()

	var header_row := HBoxContainer.new()
	header_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header_row.add_theme_constant_override("separation", 6)
	header_row.alignment = BoxContainer.ALIGNMENT_BEGIN
	box.add_child(header_row)

	var cost_label := Label.new()
	cost_label.text = "Cost %d /" % spent if not is_at_table else "Cost %d / %d" % [spent, target]
	cost_label.add_theme_font_size_override("font_size", 18)
	cost_label.add_theme_color_override(
		"font_color",
		palette.warning if spent != target else palette.accent
	)
	cost_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	header_row.add_child(cost_label)

	if not is_at_table:
		var target_spin := SpinBox.new()
		target_spin.min_value = 1
		target_spin.max_value = 999
		target_spin.value = target
		target_spin.custom_minimum_size = Vector2(80, 0)
		target_spin.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		target_spin.value_changed.connect(func(val: float):
			var new_target := int(val)
			if new_target != rules.ability_point_total(doc.raw()):
				doc.apply(CharacterDoc.ALL, func(c: Dictionary):
					c["custom_ability_target"] = new_target
				)
				save_requested.emit()
		)
		header_row.add_child(target_spin)
	else:
		var gm_note := Widgets.muted_text(header_row, "(set by GM)", palette, Widgets.FONT_CAPTION)
		gm_note.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		gm_note.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		gm_note.vertical_alignment = VERTICAL_ALIGNMENT_CENTER

	for ability in ABILITIES:
		_build_ability_row(box, ability)

	Widgets.separator(box, palette)
	_build_generation(box)


## The three ways the rules let you generate a starting spread.
##
## Method I rolls against the profession, Method II against the species; the
## third is the profession-weighted random spread. All three go through
## _apply_rolled, which clamps each score into the legal range rather than
## trusting the roll -- a species or profession minimum can be higher than what
## the dice produced.
func _build_generation(parent: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules

	Widgets.muted_text(
		parent,
		"Generating replaces all six scores and resets the point target. "
		+ "Rolled scores are clamped into the legal band for your species and "
		+ "profession, so a low roll still meets a requirement.",
		ctx.palette,
		Widgets.FONT_CAPTION
	)

	# There used to be a third button, "Random spread for profession", wired to
	# roll_random_abilities_by_profession. That returns the *formula table*
	# ({"STR": "10+d4", ...}), not rolled scores, so every ability was coerced
	# from an unparseable string to 0 and then clamped up to its minimum: the
	# button reliably produced a floor-value hero. It also duplicated Method I,
	# which rolls the same table properly, so it is gone rather than repaired.
	var methods := [
		{
			"label": "Method I - roll for your profession",
			"note": "Each ability is rolled on the spread for your profession, so "
				+ "the scores it cares about start high. Table G2.",
			"roll": func(): return rules.roll_abilities_method_1(doc.get_profession_id()),
		},
		{
			"label": "Method II - roll for your species",
			"note": "Each ability is rolled on the spread for your species, giving "
				+ "a hero typical of that race rather than of a job. Table G3.",
			"roll": func(): return rules.roll_abilities_method_2(doc.get_species_id()),
		},
	]

	for method in methods:
		var button := Button.new()
		button.text = String(method["label"])
		button.custom_minimum_size = Vector2(0, 44)
		var roll: Callable = method["roll"]
		button.pressed.connect(func(): _apply_rolled(roll.call()))
		parent.add_child(button)
		Widgets.muted_text(parent, String(method["note"]), ctx.palette, Widgets.FONT_CAPTION)


## Clamp each rolled score into its legal band and reset the point target.
##
## custom_ability_target is recorded so the budget reflects what the roll cost,
## rather than continuing to compare against a purchased spread that no longer
## exists.
func _apply_rolled(rolled: Variant) -> void:
	if typeof(rolled) != TYPE_DICTIONARY or rolled.is_empty():
		return

	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	doc.apply(CharacterDoc.ALL, func(c):
		var abilities: Dictionary = c.get("abilities", {})
		for ability in ABILITIES:
			if not rolled.has(ability):
				continue
			var limits: Array = rules.ability_limits(c, ability)
			abilities[ability] = clampi(
				AlternityNum.as_int(rolled[ability]),
				AlternityNum.as_int(limits[0], 4),
				AlternityNum.as_int(limits[1], 14)
			)
		c["abilities"] = abilities
		c["custom_ability_target"] = rules.ability_total(c)
		rules.clamp_trackers(c))
	save_requested.emit()


func _build_ability_row(parent: Container, ability: String) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules

	var limits: Array = rules.ability_limits(doc.raw(), ability)
	var minimum: int = AlternityNum.as_int(limits[0], 4) if limits.size() > 0 else 4
	var maximum: int = AlternityNum.as_int(limits[1], 14) if limits.size() > 1 else 14

	var stepper := NumberStepper.new()
	parent.add_child(stepper)
	stepper.setup(
		ctx.palette,
		"%s (%s)  %d-%d" % [ABILITY_NAMES.get(ability, ability), ability, minimum, maximum],
		doc.get_ability(StringName(ability)),
		minimum,
		maximum,
		1,
		ABILITY_LABEL_WIDTH
	)
	# set_ability clamps and cascades; the stepper is only the input.
	stepper.value_changed.connect(func(value: int):
		doc.set_ability(StringName(ability), value)
		save_requested.emit())

	# Show the effective score when species, mutations or cybertech move it away
	# from the purchased one, so the difference is visible rather than confusing.
	var effective := AlternityNum.as_int(rules.effective_abilities(doc.raw()).get(ability, 0))
	if effective != doc.get_ability(StringName(ability)):
		Widgets.muted_text(
			parent,
			"Effective %s: %d" % [ability, effective],
			ctx.palette,
			Widgets.FONT_CAPTION
		)


# --- Profession-specific choices -------------------------------------------

## Only the current profession's choice is drawn.
##
## The old renderer built all four unconditionally and hid the irrelevant ones,
## which meant every profession paid for the others being constructed.
func _build_profession_options(container: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var profession := rules.get_profession_by_id(doc.get_profession_id())
	var primary_code := String(profession.get("code", ""))

	var rows: Array = []
	if primary_code == "F":
		rows.append(_free_agent_row)
	if primary_code == "C":
		rows.append(_combat_spec_row)
	if primary_code == "M":
		rows.append(_mindwalker_row)
	if primary_code == "D":
		rows.append(_diplomat_row)
	if rows.is_empty():
		return

	var box := Widgets.section(container, "Profession Options", ctx.palette)
	for row in rows:
		row.call(box)


func _free_agent_row(parent: Container) -> void:
	var doc := ctx.doc
	var current := String(doc.raw().get("free_agent_rm_bonus", ""))
	# Only abilities that have a resistance modifier to raise. Constitution and
	# Personality have none -- both are rolled actively rather than resisted
	# against -- so offering them would let a player spend the pick on nothing.
	var choices: Array = []
	for ability in ABILITIES:
		if ability != "CON" and ability != "PER":
			choices.append({"id": ability, "name": ABILITY_NAMES.get(ability, ability)})

	_string_picker(parent, "Resistance bonus ability", choices, current, func(value: String):
		doc.apply(CharacterDoc.ALL, func(c): c["free_agent_rm_bonus"] = value)
		save_requested.emit())


func _combat_spec_row(parent: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var specialties: Array = rules.combat_spec_bonus_specialties(doc.raw())
	if specialties.is_empty():
		Widgets.muted_text(parent, "No eligible combat specialties yet.", ctx.palette, Widgets.FONT_CAPTION)
		return

	_id_picker(
		parent, "Combat Spec bonus specialty", specialties,
		AlternityNum.as_int(doc.raw().get("combat_spec_bonus_specialty", -1), -1),
		func(id: int):
			doc.apply(CharacterDoc.ALL, func(c): c["combat_spec_bonus_specialty"] = id)
			save_requested.emit()
	)


func _mindwalker_row(parent: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var broads: Array = []
	for skill in rules.skills:
		if typeof(skill) == TYPE_DICTIONARY and String(skill.get("type", "")) == "broad":
			if rules.is_psionic_skill(skill) and rules.is_entry_available(doc.raw(), skill):
				broads.append(skill)
	if broads.is_empty():
		return

	_id_picker(
		parent, "Psionic focus", broads,
		AlternityNum.as_int(doc.raw().get("mindwalker_psionic_focus", -1), -1),
		func(id: int):
			doc.apply(CharacterDoc.ALL, func(c): c["mindwalker_psionic_focus"] = id)
			save_requested.emit()
	)


func _diplomat_row(parent: Container) -> void:
	var doc := ctx.doc
	var current := String(doc.raw().get("diplomat_bonus", ""))
	var choices := [
		{"id": "contact", "name": "Additional contact"},
		{"id": "culture", "name": "Culture specialty"},
	]
	_string_picker(parent, "Diplomat bonus", choices, current, func(value: String):
		doc.apply(CharacterDoc.ALL, func(c): c["diplomat_bonus"] = value)
		save_requested.emit())


# --- Small builders --------------------------------------------------------

func _text_field(parent: Container, label_text: String, value: String, changed: Callable) -> void:
	var label := Label.new()
	label.text = label_text
	label.add_theme_color_override("font_color", ctx.palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var edit := LineEdit.new()
	edit.text = value
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.custom_minimum_size = Vector2(0, 42)
	parent.add_child(edit)

	# On focus-exit and submit rather than per keystroke: a text_changed handler
	# would rebuild the tab on every character typed and take the field with it.
	edit.text_submitted.connect(func(text: String): changed.call(text))
	edit.focus_exited.connect(func(): changed.call(edit.text))


## Dropdown over entries carrying an integer "id" and a "name".
func _id_picker(parent: Container, label_text: String, entries: Array, current_id: int, changed: Callable) -> void:
	var label := Label.new()
	label.text = label_text
	label.add_theme_color_override("font_color", ctx.palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size = Vector2(0, 42)
	parent.add_child(picker)

	var selected_index := -1
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var id := AlternityNum.as_int(entry.get("id", i))
		picker.add_item(String(entry.get("name", "?")), id)
		if id == current_id:
			selected_index = i
	if selected_index >= 0:
		picker.select(selected_index)

	picker.item_selected.connect(func(index: int): changed.call(picker.get_item_id(index)))


## Dropdown over entries carrying a string "id" and a "name".
func _string_picker(parent: Container, label_text: String, entries: Array, current_id: String, changed: Callable) -> void:
	var label := Label.new()
	label.text = label_text
	label.add_theme_color_override("font_color", ctx.palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size = Vector2(0, 42)
	parent.add_child(picker)

	var ids: Array = []
	var selected_index := -1
	for i in entries.size():
		var entry: Dictionary = entries[i]
		var id := String(entry.get("id", ""))
		ids.append(id)
		picker.add_item(String(entry.get("name", id)), i)
		if id == current_id:
			selected_index = i
	if selected_index >= 0:
		picker.select(selected_index)

	picker.item_selected.connect(func(index: int): changed.call(String(ids[index])))
