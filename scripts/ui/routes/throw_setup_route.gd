extends RouteScene
##
## Interactive Athletics–throw setup flow (PHB pp. 57, 67; GMG pp. 46-47).
##
## Guides the thrower through the 5 decisions in order:
##   1. Choose Object / Weapon (carried thrown weapons or improvised Light / Heavy)
##   2. Choose Aiming Point (Character via Players|NPCs tabs, or Ground / Object)
##   3. Set Distance / Range Band (auto-computed from character STR, blocking Heavy past Short)
##   4. Apply Situational Modifiers (Attacker, Target/Cover, Illumination, Two Actions)
##   5. Confirm & Roll
##
## Closes with a throw plan Dictionary, or null if cancelled.
##

var _palette: ThemePalette
var _rules: AlternityRules
var _character: Dictionary = {}
var _ranges: Dictionary = {}
var _base_score: Dictionary = {}

## Carried thrown weapon profiles + improvised presets.
var _object_choices: Array = []
var _selected_object_idx: int = 0

## Aiming mode: "character" or "ground"
var _aim_mode: String = "character"
var _player_targets: Array = []
var _npc_targets: Array = []
var _allow_unnamed_npc: bool = true
var _target_tab: String = "npcs"
var _target_id: String = ""
var _target_name: String = ""

## Distance & range band
var _distance_m: float = 0.0
var _band: String = "short"
var _distance_valid: bool = true
var _distance_error: String = ""

## Situational modifiers & multi-action
var _chosen_mods: Dictionary = {}
var _two_actions: String = ""

# UI references
var _object_picker: OptionButton
var _object_info: Label
var _aim_char_btn: Button
var _aim_ground_btn: Button
var _aim_note: Label
var _target_box: VBoxContainer
var _target_players_btn: Button
var _target_npcs_btn: Button
var _target_list: VBoxContainer
var _target_selected_lbl: Label
var _range_threshold_lbl: Label
var _distance_spin: SpinBox
var _band_buttons: Dictionary = {}
var _range_status_lbl: Label
var _summary_lbl: Label
var _confirm_btn: Button


func preferred_presentation() -> int:
	return UiRouter.Presentation.PAGE


func title() -> String:
	return "Throw (Athletics–throw)"


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_rules = props.get("rules")
	var raw_char = props.get("character", {})
	_character = raw_char if typeof(raw_char) == TYPE_DICTIONARY else {}
	_ranges = _rules.combat.thrown_ranges(_character) if _rules != null else {"str": 10, "short": 10, "medium": 20, "long": 40, "max_heavy_kg": 5, "text": "10/20/40"}
	if _rules != null:
		var throw_skill := _rules.get_skill_by_id(AlternityRulesCombat.SKILL_THROW)
		if not throw_skill.is_empty():
			_base_score = _rules.skill_score(_character, throw_skill)

	var pt = props.get("player_targets", [])
	_player_targets = pt if typeof(pt) == TYPE_ARRAY else []
	var nt = props.get("npc_targets", [])
	_npc_targets = nt if typeof(nt) == TYPE_ARRAY else []
	_allow_unnamed_npc = bool(props.get("allow_unnamed_npc", true))
	_target_id = String(props.get("target_id", ""))
	_target_name = String(props.get("target_name", ""))
	if not _target_id.is_empty():
		_aim_mode = "character"
		_target_tab = "players" if _in_list(_player_targets, _target_id) else "npcs"
	elif _npc_targets.is_empty() and not _allow_unnamed_npc and not _player_targets.is_empty():
		_target_tab = "players"

	_build_object_choices(String(props.get("weapon_id", "")))
	_distance_m = float(mini(AlternityNum.as_int(_ranges.get("short", 10), 10), 5))
	_build()


func _in_list(list: Array, tid: String) -> bool:
	for entry in list:
		if typeof(entry) == TYPE_DICTIONARY and String(entry.get("id", "")) == tid:
			return true
	return false


func _build_object_choices(preselect_weapon_id: String) -> void:
	_object_choices.clear()
	_selected_object_idx = 0
	if _rules != null:
		for row in _rules.equipment.carried_equipment(_character):
			var item: Dictionary = row.get("item", {})
			var combat: Dictionary = item.get("combat", {}) if typeof(item.get("combat")) == TYPE_DICTIONARY else {}
			var is_thrown := bool(combat.get("thrown", false)) or AlternityNum.as_int(combat.get("skill_id", -1)) == AlternityRulesCombat.SKILL_THROW
			if not is_thrown:
				continue
			var prof: Dictionary = _rules.combat.thrown_weapon_profile(_character, item)
			_object_choices.append(prof)
			if not preselect_weapon_id.is_empty() and String(prof.get("item_id", "")) == preselect_weapon_id:
				_selected_object_idx = _object_choices.size() - 1

	var max_heavy := AlternityNum.as_int(_ranges.get("max_heavy_kg", 5), 5)
	_object_choices.append({
		"item_id": "__designed__",
		"name": "Designed for throwing (knife, spear, grenade)",
		"category": AlternityRulesCombat.THROW_CATEGORY_DESIGNED,
		"is_area": false,
		"accuracy_step": 0,
		"raw_accuracy": 0,
		"strength_damage_applies": true,
		"strength_damage_bonus": _rules.equipment.strength_damage_bonus(AlternityNum.as_int(_ranges.get("str", 10), 10)) if _rules != null else 0,
		"damage": "",
		"damage_type": "LI/O",
		"actions": 1,
		"mass": 0.5,
	})
	_object_choices.append({
		"item_id": "__light__",
		"name": "Improvised light object (≤ 3 kg: rock, brick)",
		"category": AlternityRulesCombat.THROW_CATEGORY_LIGHT,
		"is_area": false,
		"accuracy_step": 0,
		"raw_accuracy": 0,
		"strength_damage_applies": true,
		"strength_damage_bonus": _rules.equipment.strength_damage_bonus(AlternityNum.as_int(_ranges.get("str", 10), 10)) if _rules != null else 0,
		"damage": "d4s/d4+1s/d4w",
		"damage_type": "LI/O",
		"actions": 1,
		"mass": 1.0,
	})
	_object_choices.append({
		"item_id": "__heavy__",
		"name": "Heavy object (> 3 kg up to %d kg, Short only)" % max_heavy,
		"category": AlternityRulesCombat.THROW_CATEGORY_HEAVY,
		"is_area": false,
		"accuracy_step": 0,
		"raw_accuracy": 0,
		"strength_damage_applies": true,
		"strength_damage_bonus": _rules.equipment.strength_damage_bonus(AlternityNum.as_int(_ranges.get("str", 10), 10)) if _rules != null else 0,
		"damage": "d4+1s/d4w/d4+2w",
		"damage_type": "LI/O",
		"actions": 1,
		"mass": maxf(3.5, float(max_heavy)),
	})


func _current_object() -> Dictionary:
	if _selected_object_idx < 0 or _selected_object_idx >= _object_choices.size():
		return _object_choices[0] if not _object_choices.is_empty() else {}
	return _object_choices[_selected_object_idx]


func _build() -> void:
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8, true))
	add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
	panel.add_child(margin)

	var outer := VBoxContainer.new()
	outer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	outer.size_flags_vertical = Control.SIZE_EXPAND_FILL
	outer.add_theme_constant_override("separation", Widgets.GAP_ROW)
	margin.add_child(outer)

	var heading := Widgets.text(outer, "Throw (Athletics–throw)", _palette, Widgets.FONT_SECTION_TITLE, _palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	outer.add_child(scroll)

	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", Widgets.GAP_SECTION)
	scroll.add_child(col)

	_build_object_section(col)
	_build_aim_section(col)
	_build_distance_section(col)
	_build_modifiers_section(col)

	_summary_lbl = Widgets.text(outer, "", _palette, Widgets.FONT_DETAIL, _palette.accent)
	_summary_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_summary_lbl.custom_minimum_size = Vector2(1, 0)

	var footer := HBoxContainer.new()
	footer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	footer.add_theme_constant_override("separation", Widgets.GAP_ROW)
	outer.add_child(footer)

	var cancel := Button.new()
	cancel.name = "CancelThrowButton"
	cancel.text = "Cancel"
	cancel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cancel.custom_minimum_size = Vector2(1, 42)
	cancel.clip_text = true
	Widgets.apply_button_style(cancel, _palette.surface_soft, _palette.border, 6)
	cancel.pressed.connect(func(): close(null))
	footer.add_child(cancel)

	_confirm_btn = Button.new()
	_confirm_btn.name = "ConfirmThrowButton"
	_confirm_btn.text = "Continue to Throw"
	_confirm_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_confirm_btn.custom_minimum_size = Vector2(1, 42)
	_confirm_btn.clip_text = true
	_confirm_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	Widgets.apply_button_style(_confirm_btn, _palette.surface_soft, _palette.accent, 6)
	_confirm_btn.add_theme_color_override("font_color", _palette.accent)
	_confirm_btn.pressed.connect(_submit)
	footer.add_child(_confirm_btn)

	_refresh()


func _build_object_section(parent: Container) -> void:
	var sec := Widgets.section(parent, "1. Object / Weapon", _palette)

	_object_picker = OptionButton.new()
	_object_picker.name = "ThrowObjectPicker"
	_object_picker.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_object_picker.custom_minimum_size = Vector2(1, 40)
	_object_picker.fit_to_longest_item = false
	_object_picker.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	for i in _object_choices.size():
		var obj: Dictionary = _object_choices[i]
		var label := String(obj.get("name", "Object"))
		if bool(obj.get("is_area", false)):
			label += " [Area / Scatter]"
		_object_picker.add_item(label, i)
	_object_picker.select(_selected_object_idx)
	_object_picker.item_selected.connect(func(idx: int):
		_selected_object_idx = idx
		var obj := _current_object()
		if String(obj.get("category", "")) == AlternityRulesCombat.THROW_CATEGORY_HEAVY and _band != "short":
			_band = "short"
			if _distance_spin != null and _distance_spin.value > float(_ranges.get("short", 10)):
				_distance_spin.set_value_no_signal(float(_ranges.get("short", 10)))
				_distance_m = _distance_spin.value
		_refresh())
	sec.add_child(_object_picker)

	_object_info = Widgets.muted_text(sec, "", _palette, Widgets.FONT_CAPTION)
	_object_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_object_info.custom_minimum_size = Vector2(1, 0)


func _build_aim_section(parent: Container) -> void:
	var sec := Widgets.section(parent, "2. Aiming Point", _palette)

	var mode_row := HBoxContainer.new()
	mode_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mode_row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	sec.add_child(mode_row)

	_aim_char_btn = Button.new()
	_aim_char_btn.name = "AimCharacterButton"
	_aim_char_btn.text = "Aim at Character"
	_aim_char_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_aim_char_btn.custom_minimum_size = Vector2(1, 38)
	_aim_char_btn.clip_text = true
	_aim_char_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_aim_char_btn.pressed.connect(func():
		_aim_mode = "character"
		_refresh())
	mode_row.add_child(_aim_char_btn)

	_aim_ground_btn = Button.new()
	_aim_ground_btn.name = "AimGroundButton"
	_aim_ground_btn.text = "Point on Ground / Object"
	_aim_ground_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_aim_ground_btn.custom_minimum_size = Vector2(1, 38)
	_aim_ground_btn.clip_text = true
	_aim_ground_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_aim_ground_btn.pressed.connect(func():
		_aim_mode = "ground"
		_refresh())
	mode_row.add_child(_aim_ground_btn)

	_aim_note = Widgets.muted_text(sec, "", _palette, Widgets.FONT_CAPTION)
	_aim_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_aim_note.custom_minimum_size = Vector2(1, 0)

	_target_box = VBoxContainer.new()
	_target_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_target_box.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	sec.add_child(_target_box)

	_target_selected_lbl = Widgets.text(_target_box, "", _palette, Widgets.FONT_CAPTION, _palette.accent)
	_target_selected_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_target_selected_lbl.custom_minimum_size = Vector2(1, 0)

	var tabs := HBoxContainer.new()
	tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tabs.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	_target_box.add_child(tabs)

	_target_players_btn = Button.new()
	_target_players_btn.name = "ThrowPlayersTabButton"
	_target_players_btn.text = "Players (%d)" % _player_targets.size()
	_target_players_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_target_players_btn.custom_minimum_size = Vector2(1, 34)
	_target_players_btn.clip_text = true
	_target_players_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_target_players_btn.pressed.connect(func():
		_target_tab = "players"
		_render_target_list())
	tabs.add_child(_target_players_btn)

	_target_npcs_btn = Button.new()
	_target_npcs_btn.name = "ThrowNpcsTabButton"
	_target_npcs_btn.text = "NPCs (%d)" % _npc_targets.size() if not _npc_targets.is_empty() else "NPCs"
	_target_npcs_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_target_npcs_btn.custom_minimum_size = Vector2(1, 34)
	_target_npcs_btn.clip_text = true
	_target_npcs_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_target_npcs_btn.pressed.connect(func():
		_target_tab = "npcs"
		_render_target_list())
	tabs.add_child(_target_npcs_btn)

	_target_list = VBoxContainer.new()
	_target_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_target_list.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	_target_box.add_child(_target_list)


func _render_target_list() -> void:
	if _target_list == null:
		return
	for child in _target_list.get_children():
		child.hide()
		child.queue_free()

	for pair in [[_target_players_btn, "players"], [_target_npcs_btn, "npcs"]]:
		var btn: Button = pair[0]
		var active := _target_tab == String(pair[1])
		Widgets.apply_button_style(btn, _palette.surface_soft, _palette.accent if active else _palette.border, 6)
		btn.add_theme_color_override("font_color", _palette.accent if active else _palette.text)

	var entries: Array = _player_targets if _target_tab == "players" else _npc_targets
	for entry in entries:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var tid := String(entry.get("id", ""))
		var tname := String(entry.get("name", "Character"))
		var sub := String(entry.get("subtitle", "")).strip_edges()
		var selected := not tid.is_empty() and tid == _target_id
		var btn := Button.new()
		btn.name = "ThrowTarget_" + tid
		var lbl := "%s · %s" % [tname, sub] if not sub.is_empty() else tname
		btn.text = ("✓ " + lbl) if selected else lbl
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(1, 36)
		btn.clip_text = true
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		Widgets.apply_button_style(btn, _palette.surface_soft, _palette.accent if selected else _palette.border, 6)
		btn.add_theme_color_override("font_color", _palette.accent if selected else _palette.text)
		btn.pressed.connect(func():
			_target_id = tid
			_target_name = tname
			_render_target_list()
			_refresh())
		_target_list.add_child(btn)

	if _target_tab == "npcs" and _allow_unnamed_npc:
		var unk_selected := _target_id.is_empty() and _target_name == "Unknown enemy"
		var unk := Button.new()
		unk.name = "ThrowTarget_unnamed_npc"
		unk.text = "✓ Unnamed / unknown enemy" if unk_selected else "Unnamed / unknown enemy"
		unk.alignment = HORIZONTAL_ALIGNMENT_LEFT
		unk.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		unk.custom_minimum_size = Vector2(1, 36)
		unk.clip_text = true
		unk.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		Widgets.apply_button_style(unk, _palette.surface_soft, _palette.accent if unk_selected else _palette.border, 6)
		unk.add_theme_color_override("font_color", _palette.accent if unk_selected else _palette.text)
		unk.pressed.connect(func():
			_target_id = ""
			_target_name = "Unknown enemy"
			_render_target_list()
			_refresh())
		_target_list.add_child(unk)

	if _target_list.get_child_count() == 0:
		var empty := Widgets.muted_text(
			_target_list,
			"No players at the table." if _target_tab == "players" else "No NPCs available.",
			_palette,
			Widgets.FONT_CAPTION
		)
		empty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty.custom_minimum_size = Vector2(1, 0)


func _build_distance_section(parent: Container) -> void:
	var sec := Widgets.section(parent, "3. Distance & Range Band (STR %d)" % AlternityNum.as_int(_ranges.get("str", 10), 10), _palette)

	var s_max := AlternityNum.as_int(_ranges.get("short", 10), 10)
	var m_max := AlternityNum.as_int(_ranges.get("medium", 20), 20)
	var l_max := AlternityNum.as_int(_ranges.get("long", 40), 40)
	_range_threshold_lbl = Widgets.muted_text(
		sec,
		"Short: 1–%d m   ·   Medium: %d–%d m   ·   Long: %d–%d m" % [s_max, s_max + 1, m_max, m_max + 1, l_max],
		_palette,
		Widgets.FONT_CAPTION
	)
	_range_threshold_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_range_threshold_lbl.custom_minimum_size = Vector2(1, 0)

	var dist_row := HBoxContainer.new()
	dist_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dist_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
	sec.add_child(dist_row)

	var dist_lbl := Widgets.text(dist_row, "Distance (metres)", _palette, Widgets.FONT_DETAIL)
	dist_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dist_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	dist_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dist_lbl.custom_minimum_size = Vector2(1, 0)

	_distance_spin = SpinBox.new()
	_distance_spin.name = "ThrowDistanceSpin"
	_distance_spin.min_value = 1
	_distance_spin.max_value = maxf(200.0, float(l_max * 2))
	_distance_spin.step = 1
	_distance_spin.suffix = " m"
	_distance_spin.value = _distance_m
	_distance_spin.custom_minimum_size = Vector2(120, 38)
	_distance_spin.value_changed.connect(func(v: float):
		_distance_m = v
		_sync_band_from_distance()
		_refresh())
	dist_row.add_child(_distance_spin)

	var band_row := HBoxContainer.new()
	band_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	band_row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	sec.add_child(band_row)

	for band in ["short", "medium", "long"]:
		var btn := Button.new()
		btn.name = "ThrowBand_" + band
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(1, 38)
		btn.clip_text = true
		btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		btn.pressed.connect(func():
			_band = band
			var snap_dist := float(s_max)
			if band == "medium":
				snap_dist = float(m_max)
			elif band == "long":
				snap_dist = float(l_max)
			_distance_m = snap_dist
			_distance_spin.set_value_no_signal(snap_dist)
			_refresh())
		band_row.add_child(btn)
		_band_buttons[band] = btn

	_range_status_lbl = Widgets.text(sec, "", _palette, Widgets.FONT_CAPTION)
	_range_status_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_range_status_lbl.custom_minimum_size = Vector2(1, 0)


func _build_modifiers_section(parent: Container) -> void:
	var sec := Widgets.section(parent, "4. Situational Modifiers", _palette)

	var grid := GridContainer.new()
	grid.columns = 2 if _is_wide() else 1
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	grid.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	sec.add_child(grid)

	for mod in AlternityRulesCombat.THROW_SITUATIONAL_MODIFIERS:
		var mid := String(mod["id"])
		var label := "%s (%+d)" % [String(mod["name"]), AlternityNum.as_int(mod["step"])]
		var toggle := Widgets.toggle_row(grid, label, _chosen_mods.has(mid), _palette, true, true)
		toggle.name = "ThrowMod_" + mid
		toggle.toggled.connect(func(on: bool):
			if on:
				_chosen_mods[mid] = true
			else:
				_chosen_mods.erase(mid)
			_refresh())

	Widgets.separator(sec, _palette)
	Widgets.text(sec, "Two Actions at Once (optional, PHB p. 51)", _palette, Widgets.FONT_CAPTION, _palette.muted)
	var multi := OptionButton.new()
	multi.name = "ThrowTwoActionsPicker"
	multi.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	multi.custom_minimum_size = Vector2(1, 38)
	multi.fit_to_longest_item = false
	multi.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	multi.add_item("Single action (+0)", 0)
	multi.set_item_metadata(0, "")
	multi.add_item("Primary activity (+2 steps)", 1)
	multi.set_item_metadata(1, "primary")
	multi.add_item("Secondary activity (+4 steps)", 2)
	multi.set_item_metadata(2, "secondary")
	multi.select(0)
	multi.item_selected.connect(func(idx: int):
		_two_actions = String(multi.get_item_metadata(idx))
		_refresh())
	sec.add_child(multi)


func _is_wide() -> bool:
	if not is_inside_tree():
		return false
	return get_viewport_rect().size.x >= ModalHost.COMPACT_WIDTH


func _sync_band_from_distance() -> void:
	var s_max := float(_ranges.get("short", 10))
	var m_max := float(_ranges.get("medium", 20))
	var l_max := float(_ranges.get("long", 40))
	if _distance_m <= s_max:
		_band = "short"
	elif _distance_m <= m_max:
		_band = "medium"
	elif _distance_m <= l_max:
		_band = "long"
	else:
		_band = "out_of_range"


func _compute_step_details() -> Dictionary:
	var obj := _current_object()
	var cat := String(obj.get("category", AlternityRulesCombat.THROW_CATEGORY_DESIGNED))
	var range_res: Dictionary = _rules.combat.thrown_range_band(_character, _distance_m, cat) if _rules != null else {"ok": true, "band": _band, "step": 0, "reason": ""}
	var total := 0
	var breakdown: Array = []

	if bool(range_res.get("ok", false)):
		var r_step := AlternityNum.as_int(range_res.get("step", 0))
		total += r_step
		breakdown.append({
			"source": "Throw %s (%s)" % [cat.capitalize(), String(range_res.get("band", _band)).capitalize()],
			"step": r_step,
		})

	var acc_step := AlternityNum.as_int(obj.get("accuracy_step", 0))
	if acc_step != 0:
		total += acc_step
		breakdown.append({"source": "Weapon Accuracy", "step": acc_step})

	for mod in AlternityRulesCombat.THROW_SITUATIONAL_MODIFIERS:
		var mid := String(mod["id"])
		if _chosen_mods.has(mid):
			var s := AlternityNum.as_int(mod["step"])
			total += s
			breakdown.append({"source": String(mod["name"]), "step": s})

	if not _two_actions.is_empty():
		var m_step := AlternityNum.as_int(AlternityRulesCombat.TWO_ACTIONS_STEPS.get(_two_actions, 0))
		total += m_step
		breakdown.append({"source": "Two Actions (%s)" % _two_actions.capitalize(), "step": m_step})

	return {
		"range_ok": bool(range_res.get("ok", false)),
		"range_reason": String(range_res.get("reason", "")),
		"band": String(range_res.get("band", _band)),
		"step_delta": total,
		"breakdown": breakdown,
	}


func _refresh() -> void:
	var obj := _current_object()
	var cat := String(obj.get("category", AlternityRulesCombat.THROW_CATEGORY_DESIGNED))

	# 1. Object info
	if _object_info != null:
		var parts: Array = []
		if bool(obj.get("is_area", false)):
			parts.append("Area effect (STR damage bonus does NOT apply; scatters on miss)")
		elif bool(obj.get("strength_damage_applies", false)):
			var sb := AlternityNum.as_int(obj.get("strength_damage_bonus", 0))
			parts.append("STR damage bonus applies (%+d)" % sb)
		var dmg := String(obj.get("damage", "")).strip_edges()
		if not dmg.is_empty():
			parts.append("Damage: %s (%s)" % [dmg, String(obj.get("damage_type", "LI/O"))])
		var acc_step := AlternityNum.as_int(obj.get("accuracy_step", 0))
		if acc_step != 0:
			parts.append("Weapon Acc: %+d step" % acc_step)
		var acts := AlternityNum.as_int(obj.get("actions", 1), 1)
		if acts > 1:
			parts.append("Max %d throws/round" % acts)
		_object_info.text = " · ".join(parts)

	# 2. Aiming mode
	if _aim_char_btn != null and _aim_ground_btn != null:
		var char_on := _aim_mode == "character"
		Widgets.apply_button_style(_aim_char_btn, _palette.surface_soft, _palette.accent if char_on else _palette.border, 6)
		_aim_char_btn.add_theme_color_override("font_color", _palette.accent if char_on else _palette.text)
		Widgets.apply_button_style(_aim_ground_btn, _palette.surface_soft, _palette.accent if not char_on else _palette.border, 6)
		_aim_ground_btn.add_theme_color_override("font_color", _palette.accent if not char_on else _palette.text)
		if char_on:
			_aim_note.text = "Target's DEX Resistance Modifier (and Dodge/Cover) apply to the check."
		else:
			_aim_note.text = "No character Resistance Modifier applies. Useful for grenades (targets acting later may still move)."
		_target_box.visible = char_on
		if char_on:
			_target_selected_lbl.text = (
				"Target: %s" % _target_name
				if not _target_name.is_empty()
				else "Pick a target below (optional — or leave general)."
			)
			_render_target_list()

	# 3. Range buttons (disable Medium/Long for Heavy)
	var s_max := AlternityNum.as_int(_ranges.get("short", 10), 10)
	var m_max := AlternityNum.as_int(_ranges.get("medium", 20), 20)
	var l_max := AlternityNum.as_int(_ranges.get("long", 40), 40)
	var band_max := {"short": s_max, "medium": m_max, "long": l_max}
	for band: String in ["short", "medium", "long"]:
		var btn: Button = _band_buttons.get(band)
		if btn == null:
			continue
		var cat_res: Dictionary = _rules.combat.thrown_category_step(cat, band) if _rules != null else {"allowed": true, "step": 0}
		var allowed := bool(cat_res.get("allowed", false))
		btn.disabled = not allowed
		if allowed:
			btn.text = "%s ≤%dm (%+d)" % [band.capitalize(), band_max[band], AlternityNum.as_int(cat_res.get("step", 0))]
		else:
			btn.text = "%s (Blocked)" % band.capitalize()
		var active: bool = allowed and _band == band
		Widgets.apply_button_style(btn, _palette.surface_soft, _palette.accent if active else _palette.border, 6)
		btn.add_theme_color_override("font_color", _palette.accent if active else (_palette.muted if not allowed else _palette.text))

	# 4. Live summary & validation
	var details := _compute_step_details()
	_distance_valid = bool(details.get("range_ok", false))
	_distance_error = String(details.get("range_reason", ""))

	if _range_status_lbl != null:
		if _distance_valid:
			_range_status_lbl.text = "Valid throw: %d m (%s range)" % [int(round(_distance_m)), String(details.get("band", _band)).capitalize()]
			_range_status_lbl.add_theme_color_override("font_color", _palette.accent)
		else:
			_range_status_lbl.text = _distance_error
			_range_status_lbl.add_theme_color_override("font_color", _palette.warning)

	if _summary_lbl != null:
		var base_step := AlternityNum.as_int(_base_score.get("step", 0))
		var net_step := base_step + AlternityNum.as_int(details.get("step_delta", 0))
		var die_str := _rules.action_step_die(net_step) if _rules != null else "+d0"
		var ord := AlternityNum.as_int(_base_score.get("ordinary", 10))
		var gd := AlternityNum.as_int(_base_score.get("good", 5))
		var am := AlternityNum.as_int(_base_score.get("amazing", 2))
		_summary_lbl.text = "Throw score %d/%d/%d  ·  Modifiers %+d (total %+d → %s)" % [
			ord, gd, am, AlternityNum.as_int(details.get("step_delta", 0)), net_step, die_str
		]

	if _confirm_btn != null:
		_confirm_btn.disabled = not _distance_valid


func _submit() -> void:
	var details := _compute_step_details()
	if not bool(details.get("range_ok", false)):
		return
	var obj := _current_object()
	close({
		"object_name": String(obj.get("name", "Thrown object")),
		"item_id": String(obj.get("item_id", "")),
		"category": String(obj.get("category", AlternityRulesCombat.THROW_CATEGORY_DESIGNED)),
		"is_area": bool(obj.get("is_area", false)),
		"damage": String(obj.get("damage", "")),
		"damage_type": String(obj.get("damage_type", "LI/O")),
		"strength_damage_applies": bool(obj.get("strength_damage_applies", false)),
		"strength_damage_bonus": AlternityNum.as_int(obj.get("strength_damage_bonus", 0)),
		"aim_mode": _aim_mode,
		"target_id": _target_id if _aim_mode == "character" else "",
		"target_name": _target_name if _aim_mode == "character" else "Ground / Point",
		"distance_m": int(round(_distance_m)),
		"band": String(details.get("band", _band)),
		"step_delta": AlternityNum.as_int(details.get("step_delta", 0)),
		"step_breakdown": details.get("breakdown", []),
	})
