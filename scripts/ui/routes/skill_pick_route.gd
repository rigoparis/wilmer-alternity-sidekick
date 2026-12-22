extends RouteScene
##
## Choose one skill from the catalogue.
##
## Exists because a GM calling for a check used to type the skill's name into a
## text box. That reads fine on the GM's screen and is useless on the player's:
## a typed string is not a skill, so the player's device cannot look up its score
## or work out the steps the character already carries. Every modifier the hero
## had -- broad-skill bonus, species, mutations, encumbrance, being dazed -- was
## silently dropped, and the check resolved against nothing.
##
## Picking from the catalogue means an id crosses the wire, and the player's
## device computes its own half of the roll from its own character. Which is the
## ownership rule again: the GM says what to roll and how hard, the player's
## device knows what their hero brings to it.
##
## Closes with the chosen skill Dictionary, or null if cancelled.
##

const NO_ABILITY := "All"
const FX_FILTER := "FX"

var _palette: ThemePalette
var _rules: AlternityRules
var _character: Dictionary = {}
var _filter_character: Dictionary = {}
var _include_fx: bool = false
var _fx_catalog: bool = false
var _heading: String = "What should they roll?"

## Skills the GM reaches for most, offered above the search.
var _shortcuts: Array = []

var _query: String = ""
var _ability: String = NO_ABILITY
var _list: VBoxContainer
var _empty_note: Label
var _shortcuts_grid: GridContainer
var _feat_grid: GridContainer
var _ability_bar: GridContainer


## props:
##   palette          ThemePalette
##   rules            AlternityRules
##   title            String
##   shortcuts        Array of {skill_id, count}, commonest first
##   character        Optional hero character Dictionary
##   filter_character Optional campaign-rules Dictionary for setting/supplement filtering
##   include_fx       Whether to show FX powers
##   fx_catalog       Whether to show the full available FX catalog (e.g. GM Call for a Check)
func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_rules = props.get("rules")
	var given_char = props.get("character", {})
	_character = given_char if typeof(given_char) == TYPE_DICTIONARY else {}
	var given_filter = props.get("filter_character", {})
	_filter_character = given_filter if typeof(given_filter) == TYPE_DICTIONARY else {}
	_include_fx = bool(props.get("include_fx", false))
	_fx_catalog = bool(props.get("fx_catalog", false))
	_heading = String(props.get("title", _heading))
	var given = props.get("shortcuts", [])
	_shortcuts = given if typeof(given) == TYPE_ARRAY else []
	_build()


func preferred_presentation() -> int:
	return UiRouter.Presentation.PAGE


func title() -> String:
	return _heading


func _build() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8, true))
	add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	column.add_theme_constant_override("separation", Widgets.GAP_SECTION)
	margin.add_child(column)

	var heading := Widgets.text(column, _heading, _palette, Widgets.FONT_SECTION_TITLE, _palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	_build_shortcuts(column)

	var search := SearchField.new()
	search.name = "SkillSearch"
	column.add_child(search)
	search.setup(_palette, "Search skills or abilities")
	search.query_changed.connect(func(text: String):
		_query = text.strip_edges().to_lower()
		_refresh())

	_build_ability_filter(column)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	column.add_child(scroll)

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	scroll.add_child(_list)

	_empty_note = Widgets.muted_text(column, "Nothing matches that.", _palette, Widgets.FONT_CAPTION)

	var cancel := Button.new()
	cancel.name = "CancelButton"
	cancel.text = "Cancel"
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.custom_minimum_size = Vector2(0, 42)
	cancel.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.border, 6))
	cancel.pressed.connect(func(): close(null))
	column.add_child(cancel)

	_refresh()


## The skills this table checks most.
##
## The whole reason the counter exists: a GM asking for Awareness for the
## fortieth time should not have to walk the catalogue to find it.
func _build_shortcuts(parent: Container) -> void:
	if _shortcuts.is_empty() or _rules == null:
		return

	Widgets.muted_text(parent, "Checked most at this table", _palette, Widgets.FONT_CAPTION)
	_shortcuts_grid = GridContainer.new()
	_shortcuts_grid.columns = 3 if _is_wide() else 2
	_shortcuts_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_shortcuts_grid.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	_shortcuts_grid.add_theme_constant_override("v_separation", Widgets.GAP_ROW)
	parent.add_child(_shortcuts_grid)

	for entry in _shortcuts:
		var skill: Dictionary = _rules.get_skill_by_id(AlternityNum.as_int(entry.get("skill_id", -1), -1))
		if skill.is_empty():
			continue
		var button := Button.new()
		button.text = "%s  (%d)" % [_rules.skill_label(skill), AlternityNum.as_int(entry.get("count", 0))]
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 38)
		button.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
		button.pressed.connect(func(): close(skill))
		_shortcuts_grid.add_child(button)

	Widgets.separator(parent, _palette)


func _build_ability_filter(parent: Container) -> void:
	var options: Array = [NO_ABILITY, "STR", "DEX", "CON", "INT", "WIL", "PER"]
	if _include_fx:
		options.append(FX_FILTER)

	_ability_bar = GridContainer.new()
	_ability_bar.columns = options.size() if _is_wide() else 4
	_ability_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ability_bar.add_theme_constant_override("h_separation", 4)
	_ability_bar.add_theme_constant_override("v_separation", 4)
	parent.add_child(_ability_bar)

	var update_filter_styles := func():
		for child in _ability_bar.get_children():
			var btn := child as Button
			if btn == null:
				continue
			var is_active: bool = btn.text == _ability
			btn.button_pressed = is_active
			btn.remove_theme_stylebox_override("normal")
			if is_active:
				btn.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.accent, _palette.accent, 6))
				btn.add_theme_color_override("font_color", _palette.surface)
			else:
				btn.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.border, 6))
				btn.add_theme_color_override("font_color", _palette.text)

	for ability in options:
		var button := Button.new()
		button.name = "FilterButton_" + String(ability)
		button.text = String(ability)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 36)
		button.clip_text = true
		button.toggle_mode = true
		button.button_pressed = String(ability) == _ability
		button.pressed.connect(func():
			_ability = String(ability)
			update_filter_styles.call()
			_refresh())
		_ability_bar.add_child(button)

	update_filter_styles.call()


## Whether there is room for three columns of shortcuts.
##
## configure() runs before the router presents the route, so during the first
## build there is no viewport to measure and asking for one is an error. The
## columns are rebuilt in _ready, which is the first moment the answer is real.
func _is_wide() -> bool:
	if not is_inside_tree():
		return false
	return get_viewport_rect().size.x >= ModalHost.COMPACT_WIDTH


func _ready() -> void:
	if _ability_bar != null:
		_ability_bar.columns = _ability_bar.get_child_count() if _is_wide() else 4
	if _shortcuts_grid != null:
		_shortcuts_grid.columns = 3 if _is_wide() else 2
	if _feat_grid != null and _feat_grid.get_child_count() > 1:
		_feat_grid.columns = 3 if _is_wide() else 2


func _availability_character() -> Dictionary:
	return _character if not _character.is_empty() else _filter_character


func _refresh() -> void:
	if _list == null or _rules == null:
		return
	for child in _list.get_children():
		child.hide()
		child.queue_free()
	_feat_grid = null

	var shown := 0
	var fx_only := _ability == FX_FILTER
	var avail_char := _availability_character()

	if not fx_only:
		var feat_rows: Array = []
		for feat in _rules.feat_check_skills():
			if _matches(feat):
				feat_rows.append(feat)
		if not feat_rows.is_empty():
			Widgets.muted_text(_list, "Ability Feat Checks (+d4)", _palette, Widgets.FONT_CAPTION)
			_feat_grid = GridContainer.new()
			_feat_grid.columns = 1 if feat_rows.size() == 1 else (3 if _is_wide() else 2)
			_feat_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			_feat_grid.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
			_feat_grid.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
			_list.add_child(_feat_grid)
			var eff_abilities: Dictionary = _rules.effective_abilities(_character) if not _character.is_empty() else {}
			for feat in feat_rows:
				var stat := String(feat.get("stat", ""))
				var full_name := String(AlternityRules.ABILITY_NAMES.get(stat, stat))
				var btn := Button.new()
				btn.name = "FeatCheckButton_" + stat
				if not eff_abilities.is_empty():
					btn.text = "%s (%d)" % [full_name, AlternityNum.as_int(eff_abilities.get(stat, 10))]
				else:
					btn.text = "%s (%s)" % [full_name, stat]
				btn.tooltip_text = "Roll %s (+d4)" % _rules.skill_label(feat)
				btn.clip_text = true
				btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
				btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
				btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				btn.custom_minimum_size = Vector2(0, 36)
				btn.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
				btn.add_theme_stylebox_override("hover", Widgets.flat_style(_palette.surface_soft.lightened(0.1), _palette.accent, 6))
				btn.pressed.connect(func(): close(feat))
				_feat_grid.add_child(btn)
				shown += 1

		var broad_list: Array = _rules.broad_skills_for_character(_character) if not _character.is_empty() else _rules.broad_skills
		for broad in broad_list:
			if typeof(broad) != TYPE_DICTIONARY:
				continue
			var rows: Array = []
			if _matches(broad):
				rows.append(broad)
			var broad_id := AlternityNum.as_int(broad.get("id", -1), -1)
			var spec_list: Array = _rules.specialty_skills_for_broad(_character, broad_id) if not _character.is_empty() else _rules.specialty_skills_by_broad_id.get(broad_id, [])
			for specialty in spec_list:
				if _matches(specialty):
					rows.append(specialty)
			if rows.is_empty():
				continue

			Widgets.muted_text(_list, String(broad.get("name", "")), _palette, Widgets.FONT_CAPTION)
			for skill in rows:
				_build_row(skill)
				shown += 1

		if not _character.is_empty():
			var standalone_rows: Array = []
			for custom_spec in _rules.standalone_custom_specialties(_character):
				if _matches(custom_spec):
					standalone_rows.append(custom_spec)
			if not standalone_rows.is_empty():
				Widgets.muted_text(_list, "Custom Skills", _palette, Widgets.FONT_CAPTION)
				for custom_skill in standalone_rows:
					_build_row(custom_skill)
					shown += 1

	if _include_fx and _rules.fx != null:
		var shown_fx_names: Dictionary = {}
		if not _character.is_empty() and _rules.fx.is_fx_active(_character):
			var fx_rows: Array = []
			for fx_item in _rules.fx.selected_fx_skills(_character):
				if String(fx_item.get("type", "")) != "specialty":
					continue
				var fx_name := String(fx_item.get("name", ""))
				if _rules.fx.is_fx_skill_permanent(_character, fx_name):
					continue
				if not _rules.is_entry_available(_character, fx_item):
					continue
				if not _matches_fx(fx_item):
					continue
				fx_rows.append(fx_item)
				shown_fx_names[fx_name] = true
			if not fx_rows.is_empty():
				Widgets.muted_text(_list, "FX Powers", _palette, Widgets.FONT_CAPTION)
				for fx_skill in fx_rows:
					_build_row(fx_skill)
					shown += 1

		if _fx_catalog:
			var fx_broads: Array = (
				_rules.fx.get_broad_skills_for_character(avail_char)
				if not avail_char.is_empty()
				else _rules.fx.get_broad_skills()
			)
			var sorted_broads: Array = fx_broads.duplicate()
			sorted_broads.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
			for broad in sorted_broads:
				if typeof(broad) != TYPE_DICTIONARY:
					continue
				var broad_name := String(broad.get("name", ""))
				var broad_rows: Array = []
				var broad_copy: Dictionary = broad.duplicate(true)
				broad_copy["type"] = "broad"
				if _matches_fx(broad_copy):
					broad_rows.append(broad_copy)
				var specs: Array = (
					_rules.fx.get_specialty_skills_for_broad_and_character(broad_name, avail_char)
					if not avail_char.is_empty()
					else _rules.fx.get_specialty_skills_for_broad(broad_name)
				)
				var sorted_specs: Array = specs.duplicate()
				sorted_specs.sort_custom(func(a, b): return String(a.get("name", "")) < String(b.get("name", "")))
				for spec in sorted_specs:
					if typeof(spec) != TYPE_DICTIONARY:
						continue
					var spec_name := String(spec.get("name", ""))
					if shown_fx_names.has(spec_name):
						continue
					var spec_copy: Dictionary = spec.duplicate(true)
					spec_copy["type"] = "specialty"
					if _matches_fx(spec_copy):
						broad_rows.append(spec_copy)
				if broad_rows.is_empty():
					continue
				Widgets.muted_text(_list, "FX: %s" % broad_name, _palette, Widgets.FONT_CAPTION)
				for fx_entry in broad_rows:
					_build_row(fx_entry)
					shown += 1

	_empty_note.visible = shown == 0


func _matches_fx(fx_item: Dictionary) -> bool:
	if _ability != NO_ABILITY and _ability != FX_FILTER:
		var fx_ability := String(fx_item.get("ability", ""))
		if not fx_ability.contains(_ability):
			return false
	if _query.is_empty():
		return true
	if "fx".contains(_query):
		return true
	var fx_name := String(fx_item.get("name", "")).to_lower()
	var broad_name := String(fx_item.get("broad_skill", "")).to_lower()
	var category := String(fx_item.get("category", "")).to_lower()
	return fx_name.contains(_query) or broad_name.contains(_query) or category.contains(_query)


func _matches(skill: Dictionary) -> bool:
	var avail_char := _availability_character()
	if not avail_char.is_empty() and _rules != null and not _rules.is_entry_available(avail_char, skill):
		return false
	if _ability == FX_FILTER:
		return false
	if _ability != NO_ABILITY and String(skill.get("stat", "")) != _ability:
		return false
	if _query.is_empty():
		return true
	if _rules.skill_label(skill).to_lower().contains(_query):
		return true
	if _rules.is_feat_check_skill(skill):
		return String(skill.get("stat", "")).to_lower().contains(_query) or "ability".contains(_query)
	return false


func _build_row(skill: Dictionary) -> void:
	var button := Button.new()
	button.text = _rules.skill_label(skill)
	# Trimmed rather than allowed to set the page width: a full specialty name
	# ("Acrobatics - Defensive Martial Arts") wants 269px, and the route is 390px
	# wide on a phone before its own margins. Safe to clip here only because the
	# button expands to fill the row below -- clip_text takes the text out of the
	# minimum size, so a button left to hug its own text would vanish.
	button.clip_text = true
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.custom_minimum_size = Vector2(0, 36)
	button.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.border, 6))
	button.add_theme_stylebox_override("hover", Widgets.flat_style(_palette.surface_soft.lightened(0.1), _palette.accent, 6))
	button.pressed.connect(func(): close(skill))
	_list.add_child(button)
