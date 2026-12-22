class_name SummaryCombatSection
extends RefCounted
##
## Builds the Attack Forms, Defense & Special Forms, and Armour sections of the
## Summary tab.
##


const ICON_ROLL := preload("res://assets/dice-d20.svg")


static func build(container: Container, ctx: SheetContext, summary: Dictionary, on_roll: Callable = Callable(), on_attack: Callable = Callable()) -> void:
	var palette := ctx.palette
	var equipment: Dictionary = summary.get("equipment", {})

	var attacks: Array = equipment.get("attack_forms", [])
	if not attacks.is_empty():
		var box := Widgets.section(container, "Attack Forms", palette)
		for form in attacks:
			if typeof(form) != TYPE_DICTIONARY:
				continue
			_build_attack_card(box, form, ctx, on_roll, on_attack)

	var defense_forms: Array = summary.get("fx_defense_forms", [])
	if not defense_forms.is_empty():
		var box := Widgets.section(container, "Defense & Special Forms", palette)
		for form in defense_forms:
			if typeof(form) != TYPE_DICTIONARY:
				continue
			_build_defense_card(box, form, ctx, on_roll)

	var armor: Array = equipment.get("combat_armor", []).duplicate()
	if ctx != null and ctx.rules != null and ctx.rules.cybertech != null and ctx.doc != null:
		armor.append_array(ctx.rules.cybertech.cybertech_armor_rows(ctx.doc.raw()))
	if not armor.is_empty():
		var box := Widgets.section(container, "Armour", palette)
		for row in armor:
			if typeof(row) != TYPE_DICTIONARY:
				continue
			_build_armor_card(box, row, palette)


static func _new_card(parent: Container, palette: ThemePalette) -> VBoxContainer:
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(palette.surface, palette.border, 6, true))
	parent.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	panel.add_child(margin)

	var card := VBoxContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	margin.add_child(card)
	return card


static func _new_stat_row(parent: Container) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", Widgets.GAP_SECTION)
	parent.add_child(row)
	return row


static func _resolve_fx_skill(ctx: SheetContext, form: Dictionary) -> Dictionary:
	if ctx == null or ctx.rules == null or ctx.doc == null:
		return {}
	var candidates := [String(form.get("skill_name", "")), String(form.get("name", ""))]
	for cand in candidates:
		var trimmed := String(cand).strip_edges()
		if trimmed.is_empty():
			continue
		var spec := ctx.rules.fx.get_specialty_skill(trimmed)
		if not spec.is_empty():
			return spec
	return {}


static func _resolve_weapon_skill(ctx: SheetContext, form: Dictionary) -> Dictionary:
	if ctx == null or ctx.rules == null:
		return {}
	var sid := AlternityNum.as_int(form.get("skill_id", -1), -1)
	if sid >= 0:
		var by_id: Dictionary = ctx.rules.get_skill_by_id(sid)
		if not by_id.is_empty():
			return by_id
	return {}


static func _build_card_header(card: Container, title: String, ctx: SheetContext, form: Dictionary, on_roll: Callable, on_attack: Callable = Callable()) -> void:
	var palette := ctx.palette
	var fx_skill := _resolve_fx_skill(ctx, form)
	var can_cast := not fx_skill.is_empty() and on_roll.is_valid()
	var weapon_skill := {} if can_cast else _resolve_weapon_skill(ctx, form)
	var can_attack := not weapon_skill.is_empty() and on_attack.is_valid()
	if not can_cast and not can_attack:
		var title_lbl := Label.new()
		title_lbl.text = title
		title_lbl.add_theme_color_override("font_color", palette.accent)
		title_lbl.add_theme_font_size_override("font_size", Widgets.FONT_BODY)
		card.add_child(title_lbl)
		return

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", Widgets.GAP_ROW)
	card.add_child(header)

	var title_lbl := Label.new()
	title_lbl.text = title
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_lbl.custom_minimum_size = Vector2(1, 0)
	title_lbl.add_theme_color_override("font_color", palette.accent)
	title_lbl.add_theme_font_size_override("font_size", Widgets.FONT_BODY)
	header.add_child(title_lbl)

	if can_cast:
		var fx_name := String(fx_skill.get("name", ""))
		var is_perm := ctx.rules.fx.is_fx_skill_permanent(ctx.doc.raw(), fx_name)
		var score := ctx.rules.fx.fx_skill_score(ctx.doc.raw(), fx_name)
		var usable := bool(score.get("usable", false))
		var roll_btn := Widgets.flat_icon_button(
			ICON_ROLL, palette, Vector2(32, 28),
			"Always active — no roll needed." if is_perm else ("Cast %s" % fx_name),
			true, 4
		)
		roll_btn.disabled = is_perm or not ctx.can_roll() or not usable
		roll_btn.pressed.connect(func(): on_roll.call(fx_skill))
		header.add_child(roll_btn)
	else:
		var score := ctx.rules.skill_score(ctx.doc.raw(), weapon_skill)
		var usable := bool(score.get("usable", false))
		var attack_btn := Widgets.flat_icon_button(
			ICON_ROLL, palette, Vector2(32, 28),
			"Attack with %s (choose target)" % title,
			true, 4
		)
		attack_btn.name = "AttackFormButton_" + title.to_snake_case()
		attack_btn.disabled = not ctx.can_roll() or not usable
		attack_btn.pressed.connect(func(): on_attack.call(form, weapon_skill))
		header.add_child(attack_btn)


static func _build_defense_card(parent: Container, form: Dictionary, ctx: SheetContext, on_roll: Callable) -> void:
	var palette := ctx.palette
	var card := _new_card(parent, palette)
	_build_card_header(card, String(form.get("name", "?")), ctx, form, on_roll)

	var r1 := _new_stat_row(card)
	var score_val: Variant = form.get("score", "-")
	_add_stat_cell(r1, "Score", str(score_val), palette, true)
	_add_stat_cell(r1, "Die", String(form.get("base_die", "+d0")), palette, true)
	_add_stat_cell(r1, "Kind", String(form.get("kind", "-")), palette, true)

	var r2 := _new_stat_row(card)
	_add_stat_cell(r2, "Range", String(form.get("range", "-")), palette, true)
	_add_stat_cell(r2, "Duration", String(form.get("duration", "-")), palette, true)

	var benefit_text: String = String(form.get("benefit", "-"))
	var benefit_lbl := Widgets.text(card, benefit_text, palette, Widgets.FONT_DETAIL, palette.text)
	benefit_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	benefit_lbl.custom_minimum_size = Vector2(1, 0)


static func _build_attack_card(parent: Container, form: Dictionary, ctx: SheetContext, on_roll: Callable, on_attack: Callable = Callable()) -> void:
	var palette := ctx.palette
	var card := _new_card(parent, palette)
	_build_card_header(card, String(form.get("name", "?")), ctx, form, on_roll, on_attack)

	var r1 := _new_stat_row(card)
	var score_val: Variant = form.get("score", form.get("skill_score", "-"))
	_add_stat_cell(r1, "Score", str(score_val), palette, true)
	_add_stat_cell(r1, "Die", String(form.get("base_die", form.get("die", "+d0"))), palette, true)

	var dmg_val: String = String(form.get("damage", "-")).strip_edges()
	_add_stat_cell(card, "Damage O/G/A", dmg_val if not dmg_val.is_empty() else "-", palette, false)

	var r3 := _new_stat_row(card)
	var type_val: String = String(form.get("type", "-")).strip_edges()
	_add_stat_cell(r3, "Type", type_val if not type_val.is_empty() else "-", palette, true)
	var range_val: String = String(form.get("range", "-")).strip_edges()
	_add_stat_cell(r3, "Range", range_val if not range_val.is_empty() else "-", palette, true)

	var r4 := _new_stat_row(card)
	var hide_val: String = String(form.get("hide", "-")).strip_edges()
	_add_stat_cell(r4, "Hide", hide_val if not hide_val.is_empty() else "-", palette, true)
	var clip_val: String = String(form.get("clip_size", form.get("clip", "-"))).strip_edges()
	_add_stat_cell(r4, "Clip", clip_val if not clip_val.is_empty() else "-", palette, true)
	var mass_val: String = String(form.get("mass", "-")).strip_edges()
	_add_stat_cell(r4, "Mass", mass_val if not mass_val.is_empty() else "-", palette, true)


static func _add_stat_cell(
	parent: Container,
	label_text: String,
	value_text: String,
	palette: ThemePalette,
	expand: bool
) -> Container:
	var cell := VBoxContainer.new()
	if expand:
		cell.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cell.add_theme_constant_override("separation", 2)
	parent.add_child(cell)

	var lbl := Label.new()
	lbl.text = label_text
	lbl.add_theme_color_override("font_color", palette.muted)
	lbl.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	cell.add_child(lbl)

	var val := Label.new()
	val.text = value_text
	# The cell that takes the leftover width is also the one that gets the long
	# readings -- "Ord 1d4 hrs, Good 1d6 hrs, Amazing 24 hrs" is 267px on one line,
	# and on a 360px phone that alone laid the card out past the right edge of a
	# sheet that does not scroll sideways. Wrapping is the house rule for mobile
	# labels (AGENTS.md section 5) and this cell had missed it.
	if expand:
		val.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		val.custom_minimum_size = Vector2(1, 0)
	val.add_theme_color_override("font_color", palette.text)
	val.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	cell.add_child(val)
	return cell


static func _build_armor_card(parent: Container, row: Dictionary, palette: ThemePalette) -> void:
	var card := _new_card(parent, palette)

	var item: Dictionary = row.get("item", {})
	var combat: Dictionary = item.get("combat", {})
	var armor_name: String = String(item.get("name", row.get("name", "Unknown Armor")))
	var quantity := AlternityNum.as_int(row.get("quantity", 1), 1)
	if quantity > 1:
		armor_name = "%s (x%d)" % [armor_name, quantity]

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", Widgets.GAP_ROW)
	card.add_child(header)

	var title_lbl := Label.new()
	title_lbl.text = armor_name
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_lbl.custom_minimum_size = Vector2(1, 0)
	title_lbl.add_theme_color_override("font_color", palette.accent)
	title_lbl.add_theme_font_size_override("font_size", Widgets.FONT_BODY)
	header.add_child(title_lbl)

	var slot := String(row.get("slot", "")).strip_edges()
	var is_equipped: bool = bool(row.get("equipped", false))
	var status_text := ""
	if not slot.is_empty() and slot != "Armor":
		status_text = slot
	elif is_equipped:
		status_text = "Equipped"
	else:
		status_text = "Carried"

	var status_lbl := Label.new()
	status_lbl.text = status_text
	status_lbl.add_theme_color_override("font_color", palette.accent if is_equipped else palette.muted)
	status_lbl.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	header.add_child(status_lbl)

	var r1 := _new_stat_row(card)
	var li_val: String = String(combat.get("li", item.get("armor_li", row.get("li", "-")))).strip_edges()
	var hi_val: String = String(combat.get("hi", item.get("armor_hi", row.get("hi", "-")))).strip_edges()
	var en_val: String = String(combat.get("en", item.get("armor_en", row.get("en", "-")))).strip_edges()
	_add_stat_cell(r1, "LI Armor", li_val if not li_val.is_empty() else "-", palette, true)
	_add_stat_cell(r1, "HI Armor", hi_val if not hi_val.is_empty() else "-", palette, true)
	_add_stat_cell(r1, "EN Armor", en_val if not en_val.is_empty() else "-", palette, true)

	var r2 := _new_stat_row(card)
	var toughness_val: String = String(combat.get("toughness", item.get("toughness", row.get("toughness", "O")))).strip_edges()
	var penalty_num: int = AlternityNum.as_int(combat.get("action_penalty", item.get("action_penalty", row.get("action_penalty", 0))))
	var penalty_str: String = ("%+d steps" % penalty_num) if penalty_num != 0 else "0"
	var hide_raw: Variant = combat.get("hide", item.get("hide", row.get("hide", null)))
	var hide_str: String = str(hide_raw) if hide_raw != null else "-"
	_add_stat_cell(r2, "Toughness", toughness_val if not toughness_val.is_empty() else "O", palette, true)
	_add_stat_cell(r2, "Action Penalty", penalty_str, palette, true)
	_add_stat_cell(r2, "Hide", hide_str, palette, true)
