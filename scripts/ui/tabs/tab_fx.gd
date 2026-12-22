extends SheetTab
##
## FX: the energy pool, chosen schools and faiths, and their powers.
##
## The broad-skill list is setting-gated, so Dark Matter faiths (Incantation)
## only appear while that setting is selected. That filtering happens in the
## rules layer via get_broad_skills_for_character, not here, so every view that
## lists FX broads gets it.
##
## Tapping a power opens its reference text as a bottom sheet, rendered by
## SkillDetailView from the typed section schema -- the same renderer core
## skills use, replacing the two divergent detail panels the old UI had.
##
## Browsing is FxPicker, which is shaped like the Skills tab: a bar of
## categories to tab across, schools under the selected one, and their powers
## nested beneath. It replaces a flat list of what was already chosen plus two
## "Add" buttons that sent you to a catalog route to see what existed at all.
##

const DETAIL_ROUTE := preload("res://scenes/ui/routes/skill_detail_route.tscn")
const LIFE_BATTERY_ROUTE := preload("res://scenes/ui/routes/life_battery_route.tscn")
const BACKFIRE_ROUTE := preload("res://scenes/ui/routes/necromancy_backfire_route.tscn")
const ICON_ROLL := preload("res://assets/dice-d20.svg")

## Narrower than this and the tab stacks instead of splitting into columns.
##
## The two columns have real minimum widths -- roughly 324px for the FX card and
## 347px for the powers table, so about 680px together -- and the sheet gives a
## tab eight tenths of the window. Below ~880px the row is laid out wider than
## the screen and the right column is simply off it, while ctx.is_wide_layout
## turns true at 520px. Splitting on that alone put the catalog past the right
## edge and the FX Energy card past the bottom on every window between the two.
const TWO_COLUMN_WIDTH := 900.0


var _pool_host: Container
var _tracker_host: Container
var _fx_tracker: DamageTrack
var _fx_pending_host: Container
var _selected_host: Container
var _picker: FxPicker
var _editing_powers: bool = false
var _two_column: bool = false


## Whether there is room to put the catalog beside the FX card rather than under it.
func _use_two_columns() -> bool:
	if ctx == null or not ctx.is_valid() or not ctx.is_wide_layout or not is_inside_tree():
		return false
	# Without FX there is only the one short card offering the talent, not two
	# panels that scroll themselves, so the sheet keeps its own scroll.
	if not ctx.rules.fx.is_fx_active(ctx.doc.raw()):
		return false
	return get_viewport_rect().size.x >= TWO_COLUMN_WIDTH


## Declares custom scroll handling only while the tab is actually in two columns,
## because that is the only layout that scrolls its own panels. Stacked, the tab
## is one tall strip and needs the sheet's scroll -- on a phone, and equally in a
## desktop window too narrow to hold the columns.
func has_custom_scroll() -> bool:
	return _use_two_columns()


func _ready() -> void:
	# The shell rebuilds a screen only when the compact breakpoint is crossed, so
	# nothing else would notice the window passing this tab's own threshold.
	get_viewport().size_changed.connect(_on_viewport_resized)


func _on_viewport_resized() -> void:
	if ctx == null or not ctx.is_valid() or _use_two_columns() == _two_column:
		return
	if is_visible_in_tree():
		refresh(true)
	else:
		_needs_rebuild = true


func watched_sections() -> Array:
	# FX draws on Will/Constitution, setting/supplements/optional rules, achievements
	# (energy pool bonus), and overall SP budget (perks/flaws/cybertech/skills).
	return [
		CharacterDoc.FX, CharacterDoc.ABILITIES, CharacterDoc.SKILLS, CharacterDoc.META,
		CharacterDoc.OPTIONAL_RULES, CharacterDoc.ACHIEVEMENTS, CharacterDoc.PERKS_FLAWS,
		CharacterDoc.CYBERTECH, CharacterDoc.SUPPLEMENTS,
	]


func unbind() -> void:
	if ctx != null and ctx.table != null:
		if ctx.table.fx_energy_request_changed.is_connected(_on_fx_energy_request_changed):
			ctx.table.fx_energy_request_changed.disconnect(_on_fx_energy_request_changed)
	super.unbind()
	_pool_host = null
	_tracker_host = null
	_fx_tracker = null
	_fx_pending_host = null
	_selected_host = null
	_picker = null
	_editing_powers = false


## Rebuild in-place when internal hosts are valid to preserve the catalog's
## active category tab, search filter, and scroll position.
func _rebuild() -> void:
	var is_active := ctx.rules.fx.is_fx_active(ctx.doc.raw())
	# Hosts built for the other layout cannot be re-rendered in place: they hang
	# off a column that is about to stop existing.
	if _use_two_columns() != _two_column:
		super._rebuild()
		return
	if _pool_host != null and is_instance_valid(_pool_host) \
			and _selected_host != null and is_instance_valid(_selected_host) and is_active:
		_render_pool(_pool_host)
		if _tracker_host != null and is_instance_valid(_tracker_host):
			_render_tracker(_tracker_host)
		if _editing_powers:
			if _picker != null and is_instance_valid(_picker):
				_picker.refresh_skills()
			else:
				if _two_column:
					_render_powers_panel_desktop(_selected_host)
				else:
					_render_powers_panel_mobile(_selected_host)
		else:
			if _two_column:
				_render_powers_panel_desktop(_selected_host)
			else:
				_render_powers_panel_mobile(_selected_host)
		return
	super._rebuild()


func build(container: Container) -> void:
	if ctx != null and ctx.table != null:
		if not ctx.table.fx_energy_request_changed.is_connected(_on_fx_energy_request_changed):
			ctx.table.fx_energy_request_changed.connect(_on_fx_energy_request_changed)
	_pool_host = null
	_tracker_host = null
	_fx_tracker = null
	_fx_pending_host = null
	_selected_host = null
	_picker = null

	var two_column := _use_two_columns()
	var split_changed := two_column != _two_column
	_two_column = two_column
	# Deferred so the sheet reads the finished layout rather than this half-built
	# one when it re-applies its own scroll mode.
	if split_changed:
		layout_changed.emit.call_deferred()

	if not ctx.rules.fx.is_fx_active(ctx.doc.raw()):
		_build_pool(container)
		return

	if two_column:
		_build_wide_layout(container)
	else:
		_build_compact_layout(container)


func _build_wide_layout(container: Container) -> void:
	# 2-column layout: Left column = FX + FX Energy; Right column = Selected Powers / Catalog
	var columns_row := HBoxContainer.new()
	columns_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns_row.size_flags_vertical = Control.SIZE_EXPAND_FILL
	columns_row.add_theme_constant_override("separation", Widgets.GAP_SECTION)
	container.add_child(columns_row)

	# Left column: FX Pool card on top, FX Energy tracker card below it.
	#
	# In its own scroll, because this column is the tall one -- pool, practitioner
	# type, campaign scale, primary school, the drain metrics and then the whole
	# energy tracker -- and a tab in two columns switches the sheet's scroll off.
	# Without this the card simply ran past the bottom of the window with nothing
	# left to scroll it: the rest buttons were on screen but below the edge.
	var left_scroll := ScrollContainer.new()
	left_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left_scroll.size_flags_stretch_ratio = 1.0
	left_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	columns_row.add_child(left_scroll)

	# Fills the width but not the height: a child stretched to the scroll's own
	# height never overflows it, and so never scrolls.
	var left := VBoxContainer.new()
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_theme_constant_override("separation", Widgets.GAP_SECTION)
	left_scroll.add_child(left)

	_pool_host = VBoxContainer.new()
	_pool_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_child(_pool_host)
	_render_pool(_pool_host)

	_tracker_host = VBoxContainer.new()
	_tracker_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.add_child(_tracker_host)
	_render_tracker(_tracker_host)

	# Right column: Selected Powers (or Catalog on Edit)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.size_flags_stretch_ratio = 1.0
	columns_row.add_child(right)

	_selected_host = VBoxContainer.new()
	_selected_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_selected_host.size_flags_vertical = Control.SIZE_EXPAND_FILL
	right.add_child(_selected_host)
	_render_powers_panel_desktop(_selected_host)


func _build_compact_layout(container: Container) -> void:
	# Mobile: panels on a single page scroll without inner scroll containers
	_pool_host = VBoxContainer.new()
	_pool_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.add_child(_pool_host)
	_render_pool(_pool_host)

	_tracker_host = VBoxContainer.new()
	_tracker_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.add_child(_tracker_host)
	_render_tracker(_tracker_host)

	_selected_host = VBoxContainer.new()
	_selected_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	container.add_child(_selected_host)
	_render_powers_panel_mobile(_selected_host)


func _render_pool(host: Container) -> void:
	for child in host.get_children():
		child.hide()
		child.queue_free()
	_build_pool(host)


func _render_tracker(host: Container) -> void:
	for child in host.get_children():
		child.hide()
		child.queue_free()
	_build_energy_tracker(host)


func _build_pool(container: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette

	var box := Widgets.section(container, "FX", palette)
	Widgets.muted_text(
		box,
		"FX covers Arcane Magic, Faith and Super Powers. Powers are fuelled by an "
		+ "energy pool that recovers with rest.",
		palette,
		Widgets.FONT_CAPTION
	)

	var enabled: bool = rules.fx.is_fx_active(doc.raw())
	if rules.is_adept_profession(doc.raw()):
		Widgets.metric(box, "FX access", "Granted by profession", palette)
	else:
		var toggle := Widgets.toggle_row(box, "Hero is an FX Talent", enabled, palette)
		toggle.toggled.connect(func(pressed: bool):
			doc.apply([CharacterDoc.FX], func(c): rules.fx.set_fx_talent(c, pressed))
			save_requested.emit())

	if not enabled:
		return

	var pool: int = rules.fx.energy_pool(doc.raw())
	if rules.is_dark_matter(doc.raw()):
		Widgets.metric(box, "Starting FX energy pool", str(pool), palette)
	else:
		var stepper := NumberStepper.new()
		box.add_child(stepper)
		stepper.setup(palette, "Starting FX energy pool", pool, 0, 99, 1, 0, true)
		stepper.value_changed.connect(func(value: int):
			doc.apply([CharacterDoc.FX], func(c): rules.fx.set_energy_pool(c, value))
			save_requested.emit())

	# Points bought with achievement points, which is the only way the pool
	# grows after creation, and which the Achievements tab sells.
	var bought: int = rules.fx.energy_pool_bonus(doc.raw())
	if bought > 0:
		Widgets.metric(box, "Bought with achievement points", "+%d" % bought, palette)
		Widgets.metric(box, "Total pool", str(rules.fx.total_energy_pool(doc.raw())), palette)

	_build_practitioner_type_picker(box)
	_build_scale_picker(box)
	_build_primary_group_picker(box)

	# Always-active powers permanently reserve part of the pool, so the usable
	# figure is the one that matters in play.
	var drain: int = rules.fx.permanent_fx_energy_drain(doc.raw())
	if drain > 0:
		Widgets.metric(box, "Reserved by permanent powers", "-%d" % drain, palette)
		Widgets.metric(
			box, "Usable pool",
			str(maxi(0, rules.fx.total_energy_pool(doc.raw()) - drain)), palette
		)

	# The same budget bar the Skills and Achievements tabs carry. Powers are bought
	# out of the one skill-point pool, and the question standing over this whole
	# tab is "have I got room for another power" -- which a bare total spent on FX
	# cannot answer without knowing what the budget was.
	var summary := doc.summary()
	var sp_used := AlternityNum.as_int(summary.get("skill_points_used", 0))
	var sp_left := AlternityNum.as_int(summary.get("skill_points_remaining", 0))
	Widgets.progress_metric(box, "Skill points", sp_used, sp_used + sp_left, palette)
	Widgets.metric(
		box, "Spent on FX",
		"%d SP" % rules.fx.fx_skill_purchase_points_used(doc.raw()), palette
	)

	# Each entry is a {name, description} dictionary. Passing one to String()
	# has no valid constructor and took the whole tab down for any hero with a
	# permanent power -- which is why this only ever failed on a real character.
	for effect in rules.fx.permanent_fx_effects_summary(doc.raw()):
		if typeof(effect) != TYPE_DICTIONARY:
			Widgets.muted_text(box, str(effect), palette, Widgets.FONT_CAPTION)
			continue
		var entry: Dictionary = effect
		var effect_name := String(entry.get("name", "")).strip_edges()
		var description := String(entry.get("description", "")).strip_edges()
		if effect_name.is_empty() and description.is_empty():
			continue
		Widgets.muted_text(
			box,
			"%s: %s" % [effect_name, description] if not description.is_empty() else effect_name,
			palette, Widgets.FONT_CAPTION
		)


## Which school the hero's FX is centred on.
##
## Powers outside it cost double, so this is not decoration -- and until now it
## could be neither seen nor set, which left one real character paying twice for
## powers in schools they owned.
## The spendable half of the pool, tracked the way psionic energy and damage
## are. FX rests on the same table: an hour, a Resolve -- mental resolve check,
## and 1, 2 or 3 points back.
## Source: Beyond Science: A Guide to FX p. 5.
func _on_fx_energy_request_changed() -> void:
	if not is_visible_in_tree():
		return
	SummarySkillsFxSection.sync_fx_tracker(_fx_tracker, _fx_pending_host, ctx)
	layout_changed.emit()


func _build_energy_tracker(container: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var pool: Dictionary = rules.fx.fx_energy(doc.raw())
	var spendable := AlternityNum.as_int(pool.get("spendable", 0))
	_fx_tracker = null
	_fx_pending_host = null
	if spendable > 0:
		var parent := Widgets.section(container, "FX Energy", palette)

		var reserved := AlternityNum.as_int(pool.get("reserved", 0))
		if reserved > 0:
			Widgets.metric(
				parent, "Held by permanent powers",
				"%d of %d" % [reserved, AlternityNum.as_int(pool.get("max", 0))], palette
			)

		_fx_pending_host = VBoxContainer.new()
		_fx_pending_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		parent.add_child(_fx_pending_host)
		SummarySkillsFxSection.render_pending_fx(_fx_pending_host, ctx)

		var display_used := SummarySkillsFxSection.effective_fx_energy_used(ctx, AlternityNum.as_int(pool.get("used", 0)))
		var tracker := DamageTrack.new()
		parent.add_child(tracker)
		tracker.setup(palette, "Energy spent", display_used, spendable)
		tracker.value_changed.connect(func(value: int):
			if ctx != null and ctx.table != null and ctx.table.is_connected_to_table():
				ctx.table.request_fx_energy_change(value)
				return
			doc.apply([CharacterDoc.FX], func(c): rules.fx.set_energy_used(c, value))
			save_requested.emit())
		_fx_tracker = tracker

		Widgets.rest_row(
			parent, palette, ctx.is_wide_layout,
			func(degree: String):
				if ctx != null and ctx.table != null and ctx.table.is_connected_to_table():
					var live_pool: Dictionary = rules.fx.fx_energy(doc.raw().duplicate(true))
					var current_used := SummarySkillsFxSection.effective_fx_energy_used(ctx, AlternityNum.as_int(live_pool.get("used", 0)))
					var target_used := 0 if degree == "full" else maxi(0, current_used - rules.energy_recovered_for_result(degree))
					ctx.table.request_fx_energy_change(target_used)
					return
				doc.apply([CharacterDoc.FX], func(c):
					if degree == "full":
						rules.fx.full_rest_energy(c)
					else:
						rules.fx.rest_energy(c, degree))
				save_requested.emit(),
			[
				["8 hours: full", "full",
					"Eight unbroken hours without using FX recover the whole pool, with no check. "
						+ "Beyond Science: A Guide to FX p. 5."],
			]
		)

	if rules.fx.is_fx_skill_selected(doc.raw(), "Necromancy"):
		_build_life_batteries(container)


func _build_life_batteries(container: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var batteries: Array = rules.fx.life_batteries(doc.raw())

	var add_btn := Button.new()
	add_btn.name = "AddLifeBatteryButton"
	add_btn.text = "+ Add"
	add_btn.custom_minimum_size = Vector2(76, 32)
	add_btn.pressed.connect(_on_add_life_battery)

	var box := Widgets.section_with_action(container, "Life Batteries (%d)" % batteries.size(), add_btn, palette)
	var intro := Widgets.muted_text(
		box,
		"Each mortal point of a trapped spirit provides 1 FX energy point for Necromancy spells. Drawing forces a Stamina–endurance check or the spirit dissipates (Beyond Science, pp. 31, 33).",
		palette,
		Widgets.FONT_CAPTION
	)
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.custom_minimum_size = Vector2(1, 0)

	if batteries.is_empty():
		Widgets.muted_text(box, "No life batteries carried.", palette, Widgets.FONT_CAPTION)
		return

	for b in batteries:
		if typeof(b) != TYPE_DICTIONARY:
			continue
		var bid := String(b.get("id", ""))
		var label_str := String(b.get("label", "Life Battery"))
		var victim := String(b.get("victim_name", "")).strip_edges()
		var rem := AlternityNum.as_int(b.get("remaining_fx", 0))
		var max_fx := AlternityNum.as_int(b.get("max_fx", 0))
		var end_score := AlternityNum.as_int(b.get("endurance_score", 10))
		var dissipated := bool(b.get("dissipated", false)) or max_fx <= 0

		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_stylebox_override("panel", Widgets.flat_style(palette.surface_soft, palette.border, 6, true))
		box.add_child(card)

		var margin := MarginContainer.new()
		for side in ["left", "right", "top", "bottom"]:
			margin.add_theme_constant_override("margin_" + side, 8)
		card.add_child(margin)

		var row := VBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
		margin.add_child(row)

		var status_str := (
			"Empty / Dissipated"
			if dissipated
			else "%s — %d / %d FX  •  Spirit Endurance %d" % [
				victim if not victim.is_empty() else "Trapped Spirit",
				rem, max_fx, end_score,
			]
		)
		var name_lbl := Widgets.text(row, label_str, palette, Widgets.FONT_DETAIL, palette.accent)
		name_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		name_lbl.custom_minimum_size = Vector2(1, 0)

		var stat_lbl := Widgets.muted_text(row, status_str, palette, Widgets.FONT_CAPTION)
		stat_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		stat_lbl.custom_minimum_size = Vector2(1, 0)

		var actions := HBoxContainer.new()
		actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		actions.add_theme_constant_override("separation", Widgets.GAP_ROW)
		row.add_child(actions)

		var fill_btn := Button.new()
		fill_btn.text = "Fill"
		fill_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		fill_btn.custom_minimum_size = Vector2(1, 34)
		fill_btn.pressed.connect(func(): _on_fill_life_battery(bid))
		actions.add_child(fill_btn)

		var rm_btn := Button.new()
		rm_btn.text = "Remove"
		rm_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		rm_btn.custom_minimum_size = Vector2(1, 34)
		rm_btn.pressed.connect(func():
			doc.apply([CharacterDoc.FX], func(c): rules.fx.remove_life_battery(c, bid))
			save_requested.emit())
		actions.add_child(rm_btn)


func _on_add_life_battery() -> void:
	if ctx == null or ctx.router == null:
		return
	var res = await ctx.router.push(LIFE_BATTERY_ROUTE, {
		"palette": ctx.palette,
		"mode": "add",
		"batteries": ctx.rules.fx.life_batteries(ctx.doc.raw()),
	})
	if not is_instance_valid(self) or typeof(res) != TYPE_DICTIONARY:
		return
	ctx.doc.apply([CharacterDoc.FX], func(c):
		ctx.rules.fx.add_life_battery(
			c,
			String(res.get("label", "")),
			String(res.get("victim_name", "")),
			AlternityNum.as_int(res.get("mortal_points", 0)),
			AlternityNum.as_int(res.get("endurance_score", 10))
		))
	save_requested.emit()


func _on_fill_life_battery(battery_id: String) -> void:
	if ctx == null or ctx.router == null:
		return
	var res = await ctx.router.push(LIFE_BATTERY_ROUTE, {
		"palette": ctx.palette,
		"mode": "fill",
		"battery_id": battery_id,
		"batteries": ctx.rules.fx.life_batteries(ctx.doc.raw()),
	})
	if not is_instance_valid(self) or typeof(res) != TYPE_DICTIONARY:
		return
	var target_id := String(res.get("battery_id", battery_id))
	if target_id.is_empty():
		ctx.doc.apply([CharacterDoc.FX], func(c):
			ctx.rules.fx.add_life_battery(
				c,
				String(res.get("label", "")),
				String(res.get("victim_name", "")),
				AlternityNum.as_int(res.get("mortal_points", 1)),
				AlternityNum.as_int(res.get("endurance_score", 10))
			))
		save_requested.emit()
		return
	var outcome: Dictionary = ctx.doc.apply([CharacterDoc.FX], func(c):
		return ctx.rules.fx.fill_life_battery(
			c,
			target_id,
			String(res.get("victim_name", "")),
			AlternityNum.as_int(res.get("mortal_points", 1)),
			AlternityNum.as_int(res.get("endurance_score", 10))
		))
	save_requested.emit()
	if bool(outcome.get("backfire", false)):
		if ctx.checks != null:
			await ctx.checks.run_necromancy_backfire(ctx.doc, String(outcome.get("reason", "")))
			save_requested.emit()
		else:
			var picked = await ctx.router.push(BACKFIRE_ROUTE, {
				"palette": ctx.palette,
				"stacks": ctx.rules.fx.necromancy_flaw_stacks(ctx.doc.raw()),
				"reason": String(outcome.get("reason", "")),
			})
			if is_instance_valid(self) and typeof(picked) == TYPE_DICTIONARY:
				ctx.doc.apply([CharacterDoc.PERKS_FLAWS, CharacterDoc.FX], func(c):
					ctx.rules.fx.apply_necromancy_backfire_flaw(c, String(picked.get("flaw_id", ""))))
				save_requested.emit()


func _build_primary_group_picker(parent: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := doc.raw()
	if not rules.fx.is_fx_adept(raw):
		return

	# Only schools the hero actually has: a primary school you do not practise
	# is what caused the problem.
	var owned: Array = []
	for broad in rules.fx.get_broad_skills_for_character(raw):
		var broad_name := String(broad.get("name", ""))
		if rules.fx.is_fx_skill_selected(raw, broad_name):
			owned.append(broad_name)
	if owned.is_empty():
		return

	var current := rules.fx.primary_broad_group(raw)

	# Once named, it is fixed: it is the hero's tradition, not a purchase to
	# re-optimise. So the control disappears rather than offering a change it
	# would refuse.
	if not current.is_empty():
		Widgets.metric(parent, "Primary school", current, palette)
		Widgets.muted_text(
			parent,
			"Chosen when you took up FX and fixed from then on. Powers from any "
			+ "other school cost double.",
			palette, Widgets.FONT_CAPTION
		)
		return

	var label := Label.new()
	label.text = "Primary school"
	label.add_theme_color_override("font_color", palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size = Vector2(0, 42)
	picker.add_item("Not chosen yet", 0)
	for index in owned.size():
		picker.add_item(String(owned[index]), index + 1)
	picker.select(0)
	picker.item_selected.connect(func(index: int):
		if index <= 0:
			return
		doc.apply([CharacterDoc.FX], func(c):
			rules.fx.set_primary_broad_group(c, String(owned[index - 1])))
		save_requested.emit())
	parent.add_child(picker)

	Widgets.muted_text(
		parent,
		"Every FX user names one primary school, and the choice cannot be changed later. "
		+ "An Adept receives the profession's 1-point discount on that broad skill and "
		+ "its specialties; Talents pay the printed price.",
		palette, Widgets.FONT_CAPTION
	)


func _build_practitioner_type_picker(parent: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := doc.raw()

	if rules.fx.is_fx_adept(raw):
		var profession := rules.get_profession_by_id(AlternityNum.as_int(raw.get("profession_id", 0)))
		Widgets.metric(parent, "Practitioner type", String(profession.get("name", "FX Adept")), palette)
		var pool_note := (
			"This secondary Adept profession uses a Talent-sized starting pool. "
			if String(profession.get("adept_role", "")) == "secondary"
			else "A primary Adept uses the campaign's full starting pool. "
		)
		var rank_note := "Specialties may advance to Rank 12, subject to level."
		if rules.is_dark_matter(raw) and not rules.optional_rule_enabled(raw, "dm_adept_unrestricted_ranks"):
			rank_note = "Chosen-school specialties cap at Rank 6; other schools cap at Rank 3."
		Widgets.muted_text(
			parent,
			pool_note + "The chosen broad skill and its specialties receive the 1-point Adept discount. " + rank_note,
			palette,
			Widgets.FONT_CAPTION
		)
		return

	if rules.is_dark_matter(raw):
		Widgets.muted_text(
			parent,
			"In Dark*Matter, all FX users are FX Talents (+1 SP surcharge on FX skills; 1 specialty to Rank 6, others to Rank 3).",
			palette,
			Widgets.FONT_CAPTION
		)
		return

	Widgets.metric(parent, "Practitioner type", "FX Talent", palette)
	Widgets.muted_text(
		parent,
		"FX Talents pay printed list price for every FX skill. Up to two specialties may reach Rank 6; all others cap at Rank 3.",
		palette,
		Widgets.FONT_CAPTION
	)


## What the campaign charges in achievement points for a point of FX pool.
##
## A campaign-wide decision rather than a character one, but it is recorded per
## character because that is where this app keeps everything a table agrees on.
func _build_scale_picker(parent: Container) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette

	var label := Label.new()
	label.text = "Campaign FX scale"
	label.add_theme_color_override("font_color", palette.muted)
	label.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	parent.add_child(label)

	var current := rules.fx_campaign_scale(doc.raw())
	var scales: Array = AlternityRules.FX_CAMPAIGN_SCALES

	var picker := OptionButton.new()
	picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	picker.custom_minimum_size = Vector2(0, 42)
	var selected := 0
	for index in scales.size():
		var entry: Dictionary = scales[index]
		picker.add_item(
			"%s  -  %d AP per point" % [
				String(entry.get("name", "")),
				AlternityNum.as_int(entry.get("ap_per_point", 0)),
			],
			index
		)
		if String(entry.get("id", "")) == current:
			selected = index
	picker.select(selected)
	picker.item_selected.connect(func(index: int):
		var entry: Dictionary = scales[index]
		doc.apply(CharacterDoc.ALL, func(c):
			rules.set_fx_campaign_scale(c, String(entry.get("id", ""))))
		save_requested.emit())
	parent.add_child(picker)

	Widgets.muted_text(
		parent,
		"Enlarging the pool is bought with achievement points, not skill points, "
		+ "so it costs progress toward your next level. The pool can never pass "
		+ "twice its starting value.",
		palette, Widgets.FONT_CAPTION
	)


func _set_editing_powers(editing: bool) -> void:
	_editing_powers = editing
	if _selected_host != null and is_instance_valid(_selected_host):
		if _two_column:
			_render_powers_panel_desktop(_selected_host)
		else:
			_render_powers_panel_mobile(_selected_host)
		layout_changed.emit()


func _render_powers_panel_desktop(host: Container) -> void:
	for child in host.get_children():
		child.hide()
		child.queue_free()

	_picker = null
	var rows := ctx.rules.fx.selected_fx_skills(ctx.doc.raw())
	var fx_enabled: bool = ctx.rules.fx.is_fx_active(ctx.doc.raw())

	var toggle_btn := Widgets.edit_toggle_button(_editing_powers, ctx.palette)
	toggle_btn.disabled = not fx_enabled
	toggle_btn.pressed.connect(func(): _set_editing_powers(not _editing_powers))

	var title := "Powers Catalog" if _editing_powers else "Selected Powers (%d)" % rows.size()
	var box := Widgets.section_with_action(host, title, toggle_btn, ctx.palette)
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	Widgets.expand_section(box)

	if _editing_powers:
		_picker = FxPicker.new()
		_picker.size_flags_vertical = Control.SIZE_EXPAND_FILL
		box.add_child(_picker)
		_picker.setup(ctx)
		_picker.change_requested.connect(func(): save_requested.emit())
		_picker.detail_requested.connect(_open_detail)
		return

	# View Mode: Selected Powers table
	if rows.is_empty():
		Widgets.muted_text(box, "No powers selected yet.", ctx.palette, Widgets.FONT_CAPTION)
		Widgets.muted_text(box, "Click 'Edit' above to open the powers catalog.", ctx.palette, Widgets.FONT_CAPTION)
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

	_populate_selected_powers_table(margin, rows)


func _render_powers_panel_mobile(host: Container) -> void:
	for child in host.get_children():
		child.hide()
		child.queue_free()

	_picker = null
	var rows := ctx.rules.fx.selected_fx_skills(ctx.doc.raw())
	var fx_enabled: bool = ctx.rules.fx.is_fx_active(ctx.doc.raw())

	var toggle_btn := Widgets.edit_toggle_button(_editing_powers, ctx.palette)
	toggle_btn.disabled = not fx_enabled
	toggle_btn.pressed.connect(func(): _set_editing_powers(not _editing_powers))

	var title := "Powers Catalog" if _editing_powers else "Selected Powers (%d)" % rows.size()
	var box := Widgets.section_with_action(host, title, toggle_btn, ctx.palette)

	if _editing_powers:
		_picker = FxPicker.new()
		box.add_child(_picker)
		_picker.setup(ctx)
		_picker.change_requested.connect(func(): save_requested.emit())
		_picker.detail_requested.connect(_open_detail)
		return

	if rows.is_empty():
		Widgets.muted_text(box, "No powers selected yet.", ctx.palette, Widgets.FONT_CAPTION)
	else:
		_populate_selected_powers_table(box, rows)


func _populate_selected_powers_table(container: Container, rows: Array) -> void:
	var palette := ctx.palette

	var grid := GridContainer.new()
	grid.columns = 7
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", Widgets.GAP_TIGHT)
	grid.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	container.add_child(grid)

	for title in ["Cost", "Rank", "Power", "O/G/A", "Die", "FX Cost", "Roll"]:
		var hdr := Label.new()
		hdr.text = title
		hdr.add_theme_color_override("font_color", palette.muted)
		hdr.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
		if title == "Power":
			hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		elif title == "Roll":
			hdr.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		elif title == "O/G/A":
			hdr.tooltip_text = "Ordinary / Good / Amazing"
		grid.add_child(hdr)

	var groups := SkillViewHelpers.group_fx_powers(rows, ctx.rules)
	for group in groups:
		var broad: Dictionary = group.get("broad", {})
		if not broad.is_empty():
			_add_power_grid_row(grid, broad, true, 0)
		for spec in group.get("specialties", []):
			_add_power_grid_row(grid, spec, false, 1 if not broad.is_empty() else 0)


func _add_power_grid_row(grid: GridContainer, item: Dictionary, is_broad: bool, indent_level: int) -> void:
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var raw := ctx.doc.raw()
	var item_name: String = String(item.get("name", ""))

	# 1. Cost
	var total_cost := 0
	if is_broad:
		total_cost = rules.fx.fx_skill_cost_for_rank(raw, item_name, 1)
		if total_cost <= 0:
			total_cost = AlternityNum.as_int(item.get("cost", 0))
	else:
		total_cost = rules.fx.fx_skill_total_cost(raw, item_name)
	var cost_str := "Free" if total_cost <= 0 else "%d SP" % total_cost

	var cost_lbl := Label.new()
	cost_lbl.text = cost_str
	cost_lbl.add_theme_color_override("font_color", palette.muted)
	cost_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	cost_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	grid.add_child(cost_lbl)

	# 2. Rank
	var rank_str := "Broad" if is_broad else str(AlternityNum.as_int(item.get("rank", 0)))
	var rank_lbl := Label.new()
	rank_lbl.text = rank_str
	rank_lbl.add_theme_color_override("font_color", palette.muted)
	rank_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	rank_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	grid.add_child(rank_lbl)

	# 3. Power Name
	var name_btn := Button.new()
	name_btn.flat = true
	name_btn.text = ("    " + item_name) if indent_level > 0 else item_name
	name_btn.tooltip_text = "View details for %s" % item_name
	name_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	name_btn.clip_text = true
	name_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_btn.add_theme_color_override("font_color", palette.accent if is_broad else palette.text)
	name_btn.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	name_btn.pressed.connect(func(): _open_detail(item))
	grid.add_child(name_btn)

	# 4. Score
	var score: Dictionary = rules.fx.fx_skill_score(raw, item_name)
	var usable: bool = bool(score.get("usable", true))
	var score_lbl := Label.new()
	if usable:
		var ord_val: int = AlternityNum.as_int(score.get("ordinary", 0))
		var good_val: int = AlternityNum.as_int(score.get("good", 0))
		var amaz_val: int = AlternityNum.as_int(score.get("amazing", 0))
		score_lbl.text = "%d/%d/%d" % [ord_val, good_val, amaz_val]
		score_lbl.add_theme_color_override("font_color", palette.text)
	else:
		score_lbl.text = "-"
		score_lbl.add_theme_color_override("font_color", palette.muted)
	score_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	score_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	grid.add_child(score_lbl)

	# 5. Die
	var die_lbl := Label.new()
	die_lbl.text = String(score.get("die", "+d0")) if usable else "-"
	die_lbl.add_theme_color_override("font_color", palette.muted)
	die_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	die_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	grid.add_child(die_lbl)

	# 6. FX Cost
	var fx_cost_lbl := Label.new()
	fx_cost_lbl.text = SkillViewHelpers.format_fx_cost(rules, raw, item, is_broad)
	fx_cost_lbl.add_theme_color_override("font_color", palette.muted)
	fx_cost_lbl.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
	fx_cost_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	grid.add_child(fx_cost_lbl)

	# 7. Roll / Cast button
	var is_perm_for_roll: bool = (not is_broad) and rules.fx.is_fx_skill_permanent(raw, item_name)
	var roll_tip := "Always active — no roll needed." if is_perm_for_roll else ("Cast %s" % item_name)
	var roll_btn := Widgets.flat_icon_button(ICON_ROLL, palette, Vector2(30, 26), roll_tip, true, 4)
	roll_btn.name = "FxTabRollButton_" + item_name.replace(" ", "_")
	roll_btn.disabled = is_broad or is_perm_for_roll or not ctx.can_roll() or not usable
	roll_btn.pressed.connect(func(): _roll_power(item))
	grid.add_child(roll_btn)


func _roll_power(skill: Dictionary) -> void:
	if ctx == null or ctx.checks == null or ctx.doc == null:
		return
	await ctx.checks.run(ctx.doc, skill)
	if is_instance_valid(self):
		save_requested.emit()


func _open_detail(skill: Dictionary) -> void:
	if ctx.router == null:
		return
	var name_text := String(skill.get("name", ""))
	var answer = await ctx.router.push(DETAIL_ROUTE, {
		"palette": ctx.palette,
		"data": skill,
		"title": String(skill.get("name", "")),
		"skill": skill,
		"can_roll": ctx.can_roll() and not ctx.rules.fx.get_specialty_skill(name_text).is_empty() and not ctx.rules.fx.is_fx_skill_permanent(ctx.doc.raw(), name_text),
	})
	if is_instance_valid(self) and answer is Dictionary and bool(answer.get("roll", false)):
		await ctx.checks.run(ctx.doc, skill)
		if is_instance_valid(self): save_requested.emit()
