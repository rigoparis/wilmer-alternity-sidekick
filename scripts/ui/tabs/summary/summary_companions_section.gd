class_name SummaryCompanionsSection
extends RefCounted
##
## Builds the Companions & Minions section on the Summary tab.
## Supports manual Add from manual templates, spell-scoped control pool readouts,
## live damage tracking (including Undead stun-clear & no-daze rules), dice-tray
## rolls for companion action checks / attacks / skills, and Remove/Destroy.
##

const COMPANION_ADD_ROUTE := preload("res://scenes/ui/routes/companion_add_route.tscn")
const ICON_ROLL := preload("res://assets/dice-d20.svg")


static func should_show(ctx: SheetContext) -> bool:
	if ctx == null or ctx.doc == null or ctx.rules == null or ctx.rules.companions == null:
		return false
	var raw := ctx.doc.raw()
	if not ctx.rules.companions.companions_for(raw).is_empty():
		return true
	if ctx.rules.fx.is_fx_active(raw):
		return true
	return false


static func build(container: Container, ctx: SheetContext, on_save: Callable = Callable()) -> void:
	if not should_show(ctx):
		return
	var raw := ctx.doc.raw()
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var list: Array = rules.companions.companions_for(raw)

	var add_btn := Button.new()
	add_btn.name = "AddCompanionButton"
	add_btn.text = "+ Add"
	add_btn.custom_minimum_size = Vector2(76, 32)
	add_btn.pressed.connect(func(): _open_add_dialog(ctx, on_save))

	var title := "Companions & Minions (%d)" % list.size() if not list.is_empty() else "Companions & Minions"
	var box := Widgets.section_with_action(container, title, add_btn, palette)

	if rules.fx.is_fx_skill_selected(raw, "Animate dead"):
		var pool: Dictionary = rules.companions.pool_usage(raw, "animate_dead")
		var used := AlternityNum.as_float(pool.get("used", 0.0))
		var limit := AlternityNum.as_int(pool.get("limit", 0))
		var over := bool(pool.get("over_limit", false))
		var dur_bonus: int = rules.fx.zombie_durability_bonus(raw)
		var bonus_note := "  •  +%d durability (More Durable Zombies ⊗)" % dur_bonus if dur_bonus > 0 else ""
		var pool_lbl := Widgets.text(
			box,
			"Animate Dead slots: %.2f / %d%s%s" % [used, limit, " (OVER LIMIT)" if over else "", bonus_note],
			palette,
			Widgets.FONT_CAPTION,
			palette.warning if over else palette.muted
		)
		pool_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		pool_lbl.custom_minimum_size = Vector2(1, 0)

	if list.is_empty():
		var empty_lbl := Widgets.muted_text(
			box,
			"No active companions, minions, or familiars. Cast a summoning/animation power or tap + Add to pick a manual template.",
			palette,
			Widgets.FONT_CAPTION
		)
		empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty_lbl.custom_minimum_size = Vector2(1, 0)
		return

	for comp in list:
		if typeof(comp) != TYPE_DICTIONARY:
			continue
		_build_companion_card(box, comp, ctx, on_save)


static func _open_add_dialog(ctx: SheetContext, on_save: Callable) -> void:
	if ctx == null or ctx.router == null or ctx.doc == null or ctx.rules == null:
		return
	var chosen = await ctx.router.push(COMPANION_ADD_ROUTE, {
		"palette": ctx.palette,
		"rules": ctx.rules,
		"character": ctx.doc.raw(),
		"title": "Add Companion / Minion",
		"subtitle": "Choose a creature template from Beyond Science / Alternity manuals.",
	})
	if typeof(chosen) != TYPE_DICTIONARY or String(chosen.get("template_id", "")).is_empty():
		return
	ctx.doc.apply([CharacterDoc.COMPANIONS], func(c):
		ctx.rules.companions.add_from_template(c, String(chosen["template_id"]), chosen))
	if on_save.is_valid():
		on_save.call()


static func _build_companion_card(parent: Container, comp: Dictionary, ctx: SheetContext, on_save: Callable) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var comp_id := String(comp.get("id", ""))
	var comp_name := String(comp.get("name", "Companion"))
	var qty := maxi(1, AlternityNum.as_int(comp.get("count", 1), 1))
	var display_name := "%s (×%d)" % [comp_name, qty] if qty > 1 else comp_name
	var condition: String = rules.companions.companion_condition(comp)
	var is_down: bool = rules.companions.companion_is_down(comp)

	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(palette.surface, palette.warning if is_down else palette.border, 6, true))
	parent.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	panel.add_child(margin)

	var card := VBoxContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	margin.add_child(card)

	# Header: Name + Condition + Action Check Roll
	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", Widgets.GAP_ROW)
	card.add_child(header)

	var title_lbl := Label.new()
	title_lbl.text = display_name
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_lbl.custom_minimum_size = Vector2(1, 0)
	title_lbl.add_theme_color_override("font_color", palette.accent)
	title_lbl.add_theme_font_size_override("font_size", Widgets.FONT_BODY)
	header.add_child(title_lbl)

	var cond_lbl := Label.new()
	cond_lbl.text = condition
	cond_lbl.add_theme_color_override("font_color", palette.warning if is_down else palette.muted)
	cond_lbl.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	header.add_child(cond_lbl)

	if ctx.can_roll() and ctx.checks != null:
		var ac_btn := Widgets.flat_icon_button(ICON_ROLL, palette, Vector2(30, 26), "Roll Action Check for %s" % comp_name, true, 4)
		ac_btn.pressed.connect(func(): ctx.checks.run_companion_action_check(ctx.doc, comp.duplicate(true)))
		header.add_child(ac_btn)

	# Metadata line (source, duration, commands, slot cost)
	var meta_parts: Array = []
	var src_skill := String(comp.get("source_skill", "")).strip_edges()
	if not src_skill.is_empty():
		meta_parts.append(src_skill)
	var dur_str := String(comp.get("duration", "")).strip_edges()
	if not dur_str.is_empty():
		meta_parts.append("Duration: %s" % dur_str)
	var slot_cost := AlternityNum.as_float(comp.get("slot_cost", 0.0), 0.0)
	if slot_cost > 0.0:
		meta_parts.append("Slots: %.2f" % (slot_cost * float(qty)))
	if not meta_parts.is_empty():
		var meta_lbl := Widgets.muted_text(card, "  •  ".join(meta_parts), palette, Widgets.FONT_CAPTION)
		meta_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		meta_lbl.custom_minimum_size = Vector2(1, 0)

	var cmds := String(comp.get("commands", "")).strip_edges()
	if not cmds.is_empty():
		var cmd_lbl := Widgets.text(card, "Commands: %s" % cmds, palette, Widgets.FONT_CAPTION, palette.text)
		cmd_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		cmd_lbl.custom_minimum_size = Vector2(1, 0)

	# Core Combat Stat Line
	var ac: Dictionary = rules.companions.companion_action_check(comp)
	var def: Dictionary = comp.get("defenses", {})
	var stat_line := Widgets.muted_text(
		card,
		"AC %d+/%d/%d/%d (%s, %d act)  •  Move: %s  •  Armor: LI %s / HI %s / En %s  •  RM %+d melee / %+d ranged" % [
			AlternityNum.as_int(ac.get("marginal", 9)),
			AlternityNum.as_int(ac.get("ordinary", 8)),
			AlternityNum.as_int(ac.get("good", 4)),
			AlternityNum.as_int(ac.get("amazing", 2)),
			String(ac.get("die", "+d0")),
			AlternityNum.as_int(ac.get("actions", 1)),
			String(comp.get("move", "-")),
			String(def.get("armor_li", "0")),
			String(def.get("armor_hi", "0")),
			String(def.get("armor_en", "0")),
			AlternityNum.as_int(def.get("melee_rm", 0)),
			AlternityNum.as_int(def.get("ranged_rm", 0)),
		],
		palette,
		Widgets.FONT_CAPTION
	)
	stat_line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stat_line.custom_minimum_size = Vector2(1, 0)

	# Damage Tracks
	var dur: Dictionary = comp.get("durability", {})
	var dmg: Dictionary = comp.get("damage", {})
	var traits: Dictionary = comp.get("traits", {})
	for track in ["stun", "wound", "mortal", "fatigue"]:
		var max_val := AlternityNum.as_int(dur.get(track, 0))
		if max_val <= 0:
			continue
		if track == "fatigue" and bool(traits.get("immune_fatigue", false)):
			continue
		var cur_val := AlternityNum.as_int(dmg.get(track, 0))
		var tracker := DamageTrack.new()
		card.add_child(tracker)
		tracker.setup(palette, track.capitalize(), cur_val, max_val)
		var track_key := String(track)
		tracker.value_changed.connect(func(v: int):
			ctx.doc.apply([CharacterDoc.COMPANIONS], func(c):
				rules.companions.set_companion_damage(c, comp_id, track_key, v))
			if on_save.is_valid():
				on_save.call())

	if bool(traits.get("undead_stun_clear", false)) and AlternityNum.as_int(dmg.get("stun", 0)) > 0:
		var clear_btn := Button.new()
		clear_btn.text = "Clear Stun (New Round)"
		clear_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		clear_btn.custom_minimum_size = Vector2(1, 34)
		clear_btn.pressed.connect(func():
			ctx.doc.apply([CharacterDoc.COMPANIONS], func(c):
				rules.companions.set_companion_damage(c, comp_id, "stun", 0))
			if on_save.is_valid():
				on_save.call())
		card.add_child(clear_btn)

	# Attacks
	var attacks: Array = comp.get("attacks", [])
	for i in attacks.size():
		var atk: Dictionary = attacks[i]
		var atk_row := HBoxContainer.new()
		atk_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		atk_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
		card.add_child(atk_row)

		var atk_lbl := Widgets.text(
			atk_row,
			"%s: %d/%d/%d  •  %s (%s, %s)" % [
				String(atk.get("name", "Attack")),
				AlternityNum.as_int(atk.get("ordinary", 0)),
				AlternityNum.as_int(atk.get("good", 0)),
				AlternityNum.as_int(atk.get("amazing", 0)),
				String(atk.get("damage", "")),
				String(atk.get("type", "LI/O")),
				String(atk.get("range", "Melee")),
			],
			palette,
			Widgets.FONT_CAPTION,
			palette.text
		)
		atk_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		atk_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		atk_lbl.custom_minimum_size = Vector2(1, 0)

		if ctx.can_roll() and ctx.checks != null:
			var idx := i
			var r_btn := Widgets.flat_icon_button(ICON_ROLL, palette, Vector2(28, 26), "Roll %s" % String(atk.get("name", "Attack")), true, 3)
			r_btn.pressed.connect(func(): ctx.checks.run_companion_attack(ctx.doc, comp.duplicate(true), idx))
			atk_row.add_child(r_btn)

	# Skills (compact flow / rows)
	var skills_list: Array = comp.get("skills", [])
	if not skills_list.is_empty():
		var sk_flow := HFlowContainer.new()
		sk_flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		sk_flow.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
		sk_flow.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
		card.add_child(sk_flow)
		for i in skills_list.size():
			var sk: Dictionary = skills_list[i]
			var idx := i
			var sk_btn := Button.new()
			sk_btn.text = "%s (%d/%d/%d)" % [
				String(sk.get("name", "Skill")),
				AlternityNum.as_int(sk.get("ordinary", 0)),
				AlternityNum.as_int(sk.get("good", 0)),
				AlternityNum.as_int(sk.get("amazing", 0)),
			]
			sk_btn.custom_minimum_size = Vector2(0, 30)
			sk_btn.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
			sk_btn.disabled = not (ctx.can_roll() and ctx.checks != null)
			sk_btn.pressed.connect(func(): ctx.checks.run_companion_skill(ctx.doc, comp.duplicate(true), idx))
			sk_flow.add_child(sk_btn)

	# Trait notes
	var notes: Array = traits.get("notes", []) if typeof(traits.get("notes")) == TYPE_ARRAY else []
	if not notes.is_empty():
		var trait_lbl := Widgets.muted_text(card, " ".join(notes), palette, Widgets.FONT_CAPTION)
		trait_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		trait_lbl.custom_minimum_size = Vector2(1, 0)

	# Footer action: Remove / Destroy (explicitly not "Dismiss" for Zombies!)
	var rm_btn := Button.new()
	rm_btn.text = String(comp.get("dismiss_label", "Remove / Destroy"))
	rm_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rm_btn.custom_minimum_size = Vector2(1, 34)
	rm_btn.pressed.connect(func():
		ctx.doc.apply([CharacterDoc.COMPANIONS], func(c):
			rules.companions.remove_companion(c, comp_id))
		if on_save.is_valid():
			on_save.call())
	card.add_child(rm_btn)
