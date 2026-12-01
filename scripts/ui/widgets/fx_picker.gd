class_name FxPicker
extends CatalogPickerBase
##
## Browse FX schools, faiths and categories, and buy their powers.
##
## Shaped like SkillPicker on purpose: FX is a skill tree with the same three
## levels core skills have -- an axis to tab across (Arcane Magic / Faith /
## Super Hero), broads under it, and specialties under those.
##
## The broad list is setting-gated in the rules layer via
## get_broad_skills_for_character, so Dark Matter faiths (Incantation) appear
## only while that setting is selected.
##

var _category := ""


func setup(context: SheetContext) -> void:
	_ctx = context
	var categories := _categories()
	_category = "" if categories.is_empty() else String(categories[0])
	_build_chrome("Search powers", categories, _category, _select_category)
	_refresh_list()


## The categories this character can actually reach, in catalog order.
func _categories() -> Array:
	var rules: AlternityRules = _ctx.rules
	var seen: Array = []
	for broad in rules.fx.get_broad_skills_for_character(_ctx.doc.raw()):
		var category := String(broad.get("category", "")).strip_edges()
		if category.is_empty() or seen.has(category):
			continue
		seen.append(category)
	return seen


func _select_category(category: String) -> void:
	if category == _category:
		return
	_category = category
	_update_tab_buttons(category)
	_refresh_list()


## Whether this catalogue needs its names on their own line.
##
## Every power the hero could browse is weighed, not just the school on screen,
## so switching category does not restack the list.
func _should_stack() -> bool:
	if _ctx == null or _ctx.is_wide_layout:
		return false
	var names: Array = []
	for broad in _ctx.rules.fx.get_broad_skills_for_character(_ctx.doc.raw()):
		var broad_name := String(broad.get("name", ""))
		for power in _ctx.rules.fx.get_specialty_skills_for_broad_and_character(broad_name, _ctx.doc.raw()):
			names.append(String(power.get("name", "")))
	return Widgets.should_stack_names(self, names, ROW_CONTROLS_WIDTH)


func _refresh_list() -> void:
	if _list == null:
		return
	_begin_list_refresh(_should_stack())

	var shown := 0
	for broad in _visible_broads():
		_build_broad(broad, _list)
		shown += 1

	if shown == 0:
		Widgets.muted_text(_list, "No powers match.", _ctx.palette)


func _visible_broads() -> Array:
	var rules: AlternityRules = _ctx.rules
	var out: Array = []
	for broad in rules.fx.get_broad_skills_for_character(_ctx.doc.raw()):
		if String(broad.get("category", "")) != _category:
			continue
		if not _matches(broad):
			continue
		out.append(broad)
	out.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
	return out


## A broad matches if it or any of its powers matches, so searching for a power
## still shows the school it lives under.
func _matches(broad: Dictionary) -> bool:
	if _query.strip_edges().is_empty():
		return true
	var needle := _query.to_lower()
	if String(broad.get("name", "")).to_lower().contains(needle):
		return true
	for specialty in _specialties(String(broad.get("name", ""))):
		if String(specialty.get("name", "")).to_lower().contains(needle):
			return true
	return false


func _specialties(broad_name: String) -> Array:
	var rules: AlternityRules = _ctx.rules
	return rules.fx.get_specialty_skills_for_broad_and_character(broad_name, _ctx.doc.raw())


func _build_broad(broad: Dictionary, host: Container) -> void:
	var rules: AlternityRules = _ctx.rules
	var raw := _ctx.doc.raw()
	var broad_name := String(broad.get("name", ""))
	var owned: bool = rules.fx.is_fx_skill_selected(raw, broad_name)

	_build_row(host, broad, true)

	if not owned:
		return

	for specialty in _specialties(broad_name):
		_build_row(host, specialty, false)


func _build_row(parent: Container, skill: Dictionary, is_broad: bool) -> void:
	var rules: AlternityRules = _ctx.rules
	var doc := _ctx.doc
	var palette := _ctx.palette
	var raw := doc.raw()
	var skill_name := String(skill.get("name", ""))
	var rank: int = rules.fx.fx_skill_rank(raw, skill_name)
	var owned: bool = rules.fx.is_fx_skill_selected(raw, skill_name)
	var max_rank: int = rules.fx.max_rank_for_fx_skill(raw, skill_name)

	if is_broad:
		var cost: int = rules.fx.fx_skill_cost_for_rank(raw, skill_name, 1)
		_build_broad_row_ui(parent, {
			"owned": owned,
			"title": skill_name,
			"toggle_tooltip": "Drop school" if owned else "Take school",
			"detail_tooltip": "View details for %s" % skill_name,
			"cost_text": ("Spent %d" % cost) if owned else ("Cost %d" % cost),
			"score": rules.fx.fx_skill_score(raw, skill_name) if owned else {},
			"on_toggle": func():
				if not owned:
					doc.apply([CharacterDoc.FX], func(c): rules.fx.add_fx_skill(c, skill_name))
				else:
					doc.apply([CharacterDoc.FX], func(c): rules.fx.remove_fx_skill(c, skill_name))
				change_requested.emit(),
			"on_detail": func(): detail_requested.emit(skill),
		})
		return

	var next_cost: int = rules.fx.fx_skill_cost(raw, skill_name)
	var sub_text := "At maximum rank" if rank >= max_rank else (
		"Buy %d SP" % next_cost if rank <= 0 else "Next rank %d SP" % next_cost
	)
	var item_container := _build_specialty_row_ui(parent, {
		"rank": rank,
		"max_rank": max_rank,
		"title": skill_name,
		"sub_text": sub_text,
		"toggle_tooltip": "Sell power" if rank > 0 else "Buy power",
		"detail_tooltip": "View details for %s" % skill_name,
		"score": rules.fx.fx_skill_score(raw, skill_name) if rank > 0 else {},
		"always_wrap": true,
		"on_toggle": func():
			if rank <= 0:
				doc.apply([CharacterDoc.FX], func(c): rules.fx.add_fx_skill(c, skill_name))
			else:
				doc.apply([CharacterDoc.FX], func(c): rules.fx.remove_fx_skill(c, skill_name))
			change_requested.emit(),
		"on_minus": func():
			doc.apply([CharacterDoc.FX], func(c): rules.fx.remove_fx_skill(c, skill_name))
			change_requested.emit(),
		"on_plus": func():
			doc.apply([CharacterDoc.FX], func(c): rules.fx.add_fx_skill(c, skill_name))
			change_requested.emit(),
		"on_detail": func(): detail_requested.emit(skill),
	})

	if owned and rules.fx.can_fx_skill_be_permanent(skill_name):
		var perm_row := HBoxContainer.new()
		perm_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		item_container.add_child(perm_row)

		var perm_indent := Control.new()
		perm_indent.custom_minimum_size = Vector2(50, 0)
		perm_row.add_child(perm_indent)

		var permanent: bool = rules.fx.is_fx_skill_permanent(raw, skill_name)
		var toggle := Widgets.toggle_row(perm_row, "Always active (reserves pool)", permanent, palette, true)
		toggle.toggled.connect(func(pressed: bool):
			doc.apply([CharacterDoc.FX], func(c):
				rules.fx.set_fx_skill_permanent(c, skill_name, pressed))
			change_requested.emit()
		)
