class_name SkillPicker
extends CatalogPickerBase
##
## Browse broad skills and their specialties, and buy ranks.
##
## One control shared by the Skills and Psionics tabs.
##

enum Mode {
	## Ordinary skills: everything that is not psionic.
	NORMAL,
	## Psionic broads and their powers.
	PSIONIC,
}

const ABILITIES := ["STR", "DEX", "CON", "INT", "WIL", "PER"]

var _mode: int = Mode.NORMAL
var _ability := "STR"


func setup(context: SheetContext, mode: int) -> void:
	_ctx = context
	_mode = mode
	if _mode == Mode.PSIONIC:
		_ability = "WIL"
	elif _ability.is_empty():
		_ability = "STR"
	# Ability tabs are hidden in psionic mode: every psionic broad is Will-based,
	# so the row would be six buttons with one useful option.
	var tabs: Array = ABILITIES if _mode == Mode.NORMAL else []
	_build_chrome("Search skills", tabs, _ability, _select_ability)
	_refresh_list()


func _select_ability(ability: String) -> void:
	if ability == _ability:
		return
	_ability = ability
	_update_tab_buttons(ability)
	_refresh_list()


## Whether this catalogue needs its names on their own line.
##
## Every skill this mode can show is weighed, not just the ability on screen, so
## switching ability does not restack the list.
func _should_stack() -> bool:
	if _ctx == null or _ctx.is_wide_layout or _ctx.rules == null:
		return false
	var rules: AlternityRules = _ctx.rules
	var names: Array = []
	for broad in rules.skills:
		if rules.is_psionic_skill(broad) != (_mode == Mode.PSIONIC):
			continue
		names.append(String(broad.get("name", "")))
		for spec in broad.get("specialties", []):
			if typeof(spec) == TYPE_DICTIONARY:
				names.append(String(spec.get("name", "")))
	if _mode == Mode.NORMAL and _ctx.doc != null:
		for custom in rules.custom_skills(_ctx.doc.raw()):
			names.append(String(custom.get("name", "")))
	return Widgets.should_stack_names(self, names, ROW_CONTROLS_WIDTH)


func _refresh_list() -> void:
	if _list == null:
		return
	_begin_list_refresh(_should_stack())

	var shown := 0
	for broad in _visible_broads():
		_build_broad(broad, _list)
		shown += 1

	if _mode == Mode.NORMAL:
		var standalone := _visible_standalone_custom()
		if not standalone.is_empty():
			if shown > 0:
				var sep := Control.new()
				sep.custom_minimum_size = Vector2(0, 6)
				_list.add_child(sep)
			Widgets.muted_text(_list, "Custom Standalone Skills", _ctx.palette, Widgets.FONT_CAPTION)
			for specialty in standalone:
				_build_row(_list, specialty, false)
				shown += 1

	if shown == 0:
		Widgets.muted_text(_list, "No skills match.", _ctx.palette)


func _visible_broads() -> Array:
	var rules: AlternityRules = _ctx.rules
	var raw := _ctx.doc.raw()
	var out: Array = []

	for broad in rules.broad_skills_for_character(raw):
		if typeof(broad) != TYPE_DICTIONARY:
			continue
		var is_psionic: bool = rules.is_psionic_skill(broad)
		if is_psionic != (_mode == Mode.PSIONIC):
			continue
		if not rules.is_entry_available(raw, broad):
			continue
		if _mode == Mode.NORMAL and String(broad.get("stat", "")) != _ability:
			continue
		if not _matches(broad):
			continue
		out.append(broad)

	out.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
	return out


func _visible_standalone_custom() -> Array:
	var rules: AlternityRules = _ctx.rules
	var raw := _ctx.doc.raw()
	var needle := _query.strip_edges().to_lower()
	var out: Array = []
	for spec in rules.standalone_custom_specialties(raw):
		if String(spec.get("stat", "")) != _ability:
			continue
		if not needle.is_empty() and not String(spec.get("name", "")).to_lower().contains(needle):
			continue
		out.append(spec)
	return out


## A broad matches if it or any of its specialties matches, so searching for a
## specialty still shows the broad it lives under.
func _matches(broad: Dictionary) -> bool:
	if _query.strip_edges().is_empty():
		return true
	var needle := _query.to_lower()
	if String(broad.get("name", "")).to_lower().contains(needle):
		return true
	for specialty in _specialties(broad):
		if String(specialty.get("name", "")).to_lower().contains(needle):
			return true
	return false


## The specialties under a broad that this character may actually take.
##
## Filtered, not just listed: a setting can gate a single specialty under an
## ungated broad (e.g. Dark*Matter Cryptography under Investigate).
func _specialties(broad: Dictionary) -> Array:
	var rules: AlternityRules = _ctx.rules
	var raw := _ctx.doc.raw()
	var broad_id := AlternityNum.as_int(broad.get("id", -1), -1)
	var out: Array = []
	for specialty in rules.specialty_skills_for_broad(raw, broad_id):
		if rules.is_entry_available(raw, specialty):
			out.append(specialty)
	return out


func _build_broad(broad: Dictionary, host: Container) -> void:
	var rules: AlternityRules = _ctx.rules
	var raw := _ctx.doc.raw()
	var broad_id := AlternityNum.as_int(broad.get("id", -1), -1)
	var owned: bool = rules.is_skill_selected(raw, broad_id)

	_build_row(host, broad, true)

	if not owned:
		return

	for specialty in _specialties(broad):
		if not rules.is_entry_available(raw, specialty):
			continue
		_build_row(host, specialty, false)


func _build_row(parent: Container, skill: Dictionary, is_broad: bool) -> void:
	var rules: AlternityRules = _ctx.rules
	var doc := _ctx.doc
	var raw := doc.raw()
	var skill_id := AlternityNum.as_int(skill.get("id", -1), -1)
	var rank: int = rules.skill_rank(raw, skill_id)
	var max_rank: int = 1 if is_broad else rules.max_rank_for_skill(raw, skill_id)

	if is_broad:
		var full_label := String(rules.skill_label(skill))
		var cost_text := ""
		if rules.is_free_species_skill(raw, skill_id):
			cost_text = "Free"
		elif rank > 0:
			cost_text = "Spent %d" % rules.skill_cost(raw, skill)
		else:
			cost_text = "Cost %d" % rules.skill_cost(raw, skill)
		_build_broad_row_ui(parent, {
			"owned": rank > 0,
			"title": full_label,
			"toggle_tooltip": "Sell broad skill" if rank > 0 else "Buy broad skill",
			"detail_tooltip": "View details for %s" % full_label,
			"cost_text": cost_text,
			"score": rules.skill_score(raw, skill) if rank > 0 else {},
			"on_toggle": func():
				doc.apply(CharacterDoc.ALL, func(c): rules.set_skill_rank(c, skill_id, 1 if rank <= 0 else 0))
				change_requested.emit(),
			"on_detail": func(): detail_requested.emit(skill),
		})
		return

	var name_str := String(skill.get("name", ""))
	var next_cost: int = rules.next_skill_rank_cost(raw, skill)
	var sub_text := "At maximum rank" if rank >= max_rank else (
		"Buy %d SP" % next_cost if rank <= 0 else "Next rank %d SP" % next_cost
	)
	_build_specialty_row_ui(parent, {
		"rank": rank,
		"max_rank": max_rank,
		"title": name_str,
		"sub_text": sub_text,
		"toggle_tooltip": "Sell specialty" if rank > 0 else "Buy specialty",
		"detail_tooltip": "View details for %s" % name_str,
		"score": rules.skill_score(raw, skill) if rank > 0 else {},
		"always_wrap": false,
		"on_toggle": func():
			doc.apply(CharacterDoc.ALL, func(c): rules.set_skill_rank(c, skill_id, 1 if rank <= 0 else 0))
			change_requested.emit(),
		"on_minus": func():
			doc.apply(CharacterDoc.ALL, func(c): rules.set_skill_rank(c, skill_id, rank - 1))
			change_requested.emit(),
		"on_plus": func():
			doc.apply(CharacterDoc.ALL, func(c): rules.set_skill_rank(c, skill_id, rank + 1))
			change_requested.emit(),
		"on_detail": func(): detail_requested.emit(skill),
	})
