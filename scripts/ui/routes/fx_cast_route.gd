extends RouteScene
## Pick recipients before spending energy or throwing dice.
var _palette: ThemePalette
var _skill: Dictionary = {}
var _targets: Array = []
var _track := "wound"
var _extra := 0
var _corpse_age := "fresh"
var _steal_the_soul := false
var _alien_chemistry := false
var _stone_material := "natural"
var _alien_animal_penalty := 0
var _life_battery_id := ""

func preferred_presentation() -> int:
	return UiRouter.Presentation.PAGE

func title() -> String:
	return "Cast FX"

func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_skill = props.get("skill", {})
	var rules: AlternityRules = props.get("rules")
	var character: Dictionary = props.get("character", {})
	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 8))
	add_child(panel)
	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
	panel.add_child(margin)
	var box := VBoxContainer.new()
	margin.add_child(box)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(scroll)
	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(body)
	var skill_name := String(_skill.get("name", "FX"))
	var skill_lower := skill_name.strip_edges().to_lower()
	var is_necro := rules != null and rules.fx.is_necromancy_skill(skill_name)
	var heading_lbl := Widgets.text(body, skill_name, _palette, Widgets.FONT_SECTION_TITLE)
	heading_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading_lbl.custom_minimum_size = Vector2(1, 0)
	var desc_lbl := Widgets.muted_text(body, String(_skill.get("description", "")), _palette, Widgets.FONT_DETAIL)
	desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc_lbl.custom_minimum_size = Vector2(1, 0)

	# --- Spell-specific situational modifiers ---
	if skill_lower == "animate dead" and rules != null:
		Widgets.separator(body, _palette)
		var pool_info: Dictionary = rules.companions.pool_usage(character, "animate_dead") if rules.companions != null else {}
		var used_slots := AlternityNum.as_float(pool_info.get("used", 0.0))
		var max_slots := rules.fx.zombie_control_limit(character)
		var slot_note := Widgets.muted_text(
			body,
			"Animate Dead control slots: %.2f / %d used (skill rank cap; scaled by brain mass)." % [used_slots, max_slots],
			_palette,
			Widgets.FONT_CAPTION
		)
		slot_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		slot_note.custom_minimum_size = Vector2(1, 0)

		Widgets.text(body, "Corpse Age (Decay Penalty)", _palette, Widgets.FONT_DETAIL)
		var decay_choice := OptionButton.new()
		decay_choice.name = "CorpseAgePicker"
		decay_choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		decay_choice.custom_minimum_size = Vector2(1, 40)
		decay_choice.fit_to_longest_item = false
		decay_choice.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var age_options := [
			["Less than 1 week (+0 steps)", "fresh"],
			["1–6 weeks (+1 step)", "1_6_weeks"],
			["6–12 weeks (+2 steps)", "6_12_weeks"],
			["12–24 weeks (+3 steps)", "12_24_weeks"],
			["More than 24 weeks (Unsuitable)", "over_24_weeks"],
		]
		for i in age_options.size():
			decay_choice.add_item(String(age_options[i][0]), i)
			decay_choice.set_item_metadata(i, String(age_options[i][1]))
		decay_choice.select(0)
		decay_choice.item_selected.connect(func(idx: int): _corpse_age = String(decay_choice.get_item_metadata(idx)))
		body.add_child(decay_choice)

		var soul_toggle := Widgets.toggle_row(body, "Corpse drained via Steal the Soul (-2 steps)", false, _palette, false, true)
		soul_toggle.toggled.connect(func(on: bool): _steal_the_soul = on)

	if is_necro and rules != null:
		var alien_info: Dictionary = rules.fx.necromancy_alien_chemistry_penalty(character)
		var alien_step := AlternityNum.as_int(alien_info.get("step", 5))
		var xeno_rank := AlternityNum.as_int(alien_info.get("xenomedicine_rank", 0))
		var alien_label := (
			"Different basic chemistry / alien (+%d steps, Xenomedicine rank %d)" % [alien_step, xeno_rank]
			if xeno_rank > 0
			else "Different basic chemistry / alien (+%d steps)" % alien_step
		)
		var alien_toggle := Widgets.toggle_row(body, alien_label, false, _palette, false, true)
		alien_toggle.toggled.connect(func(on: bool): _alien_chemistry = on)

	if skill_lower == "child of the earth mother":
		Widgets.separator(body, _palette)
		Widgets.text(body, "Stone Material", _palette, Widgets.FONT_DETAIL)
		var stone_choice := OptionButton.new()
		stone_choice.name = "StoneMaterialPicker"
		stone_choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		stone_choice.custom_minimum_size = Vector2(1, 40)
		stone_choice.fit_to_longest_item = false
		stone_choice.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		var stone_opts := [
			["Natural stone (+0 steps)", "natural"],
			["Worked stone / statue (+1 step)", "worked"],
			["Manufactured / bricks / concrete (+2 steps)", "manufactured"],
		]
		for i in stone_opts.size():
			stone_choice.add_item(String(stone_opts[i][0]), i)
			stone_choice.set_item_metadata(i, String(stone_opts[i][1]))
		stone_choice.select(0)
		stone_choice.item_selected.connect(func(idx: int): _stone_material = String(stone_choice.get_item_metadata(idx)))
		body.add_child(stone_choice)

	if skill_lower == "kinship of beasts" and rules != null:
		Widgets.separator(body, _palette)
		var limits: Dictionary = rules.fx.kinship_of_beasts_limits(character)
		var lim_lbl := Widgets.muted_text(
			body,
			"Duration: %d min  •  Max single: %s (or %d× 45–175kg / %d× 25–45kg / %d× <10kg)." % [
				AlternityNum.as_int(limits.get("duration_minutes", 10)),
				String(limits.get("max_single", "")),
				AlternityNum.as_int(limits.get("medium_count", 1)),
				AlternityNum.as_int(limits.get("small_count", 3)),
				AlternityNum.as_int(limits.get("tiny_count", 10)),
			],
			_palette,
			Widgets.FONT_CAPTION
		)
		lim_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		lim_lbl.custom_minimum_size = Vector2(1, 0)

		Widgets.text(body, "Target Origin (Alien Penalty)", _palette, Widgets.FONT_DETAIL)
		var animal_choice := OptionButton.new()
		animal_choice.name = "AlienAnimalPicker"
		animal_choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		animal_choice.custom_minimum_size = Vector2(1, 40)
		animal_choice.fit_to_longest_item = false
		animal_choice.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		for step_val in [0, 1, 2, 3]:
			var lbl_str := "Terrestrial animal (+0 steps)" if step_val == 0 else "Nonterrestrial / alien animal (+%d step%s)" % [step_val, "" if step_val == 1 else "s"]
			animal_choice.add_item(lbl_str, step_val)
		animal_choice.select(0)
		animal_choice.item_selected.connect(func(idx: int): _alien_animal_penalty = idx)
		body.add_child(animal_choice)
	var rank := rules.fx.fx_skill_rank(character, skill_name)
	var support := FxEffects.can_target_ally(skill_name) and FxEffects.target_limit(skill_name, rank) > 0
	var self_heal := FxEffects.can_self_heal(skill_name)
	var recipients: Array = props.get("targets", []) if support else []
	var selected := String(props.get("target_id", ""))
	var limit := FxEffects.target_limit(skill_name, rank)
	var multi := limit > 1
	var toggles: Array[CheckBox] = []
	if support:
		Widgets.text(body, "Recipients", _palette)
		Widgets.muted_text(body, "Choose only characters in range. Use the power's description for touch, duration, and other requirements.", _palette, Widgets.FONT_CAPTION)
		var seen_ids: Dictionary = {}
		for target in recipients:
			if typeof(target) != TYPE_DICTIONARY:
				continue
			var id := String(target.get("id", ""))
			if not id.is_empty():
				if seen_ids.has(id):
					continue
				seen_ids[id] = true
			var toggle := Widgets.toggle_row(body, String(target.get("name", "Character")), false, _palette, false, true)
			toggles.append(toggle)
			if id == selected and _targets.size() < limit:
				toggle.set_pressed_no_signal(true)
				_targets.append(target)
			toggle.toggled.connect(func(pressed: bool):
				if pressed:
					if multi and _targets.size() >= limit:
						toggle.set_pressed_no_signal(false)
						return
					if not multi:
						_targets.clear()
						for other in toggles:
							if other != toggle: other.set_pressed_no_signal(false)
					_targets.append(target)
				else:
					_targets.erase(target))
	if support or self_heal:
		var tracks := FxEffects.healing_tracks(skill_name, rank)
		if not tracks.is_empty():
			Widgets.text(body, "Damage to heal", _palette)
			var choice := OptionButton.new()
			choice.custom_minimum_size = Vector2(1, 40)
			choice.fit_to_longest_item = false
			for track in tracks: choice.add_item(String(track).capitalize())
			_track = String(tracks[0])
			choice.item_selected.connect(func(index: int): _track = String(tracks[index]))
			body.add_child(choice)
	var self_cost := FxEffects.caster_self_damage(skill_name, maxi(1, _targets.size()))
	if not self_cost.is_empty():
		var cost_track := String(self_cost.get("track", "")).capitalize()
		var cost_pts := AlternityNum.as_int(self_cost.get("points", 0))
		var cost_note: String
		if bool(self_cost.get("on_use", false)):
			cost_note = "Caster cost: %d %s per use (even if the check fails)." % [cost_pts, cost_track]
		elif skill_name.to_lower() == "battle spirits":
			cost_note = "Caster cost: %d %s per recipient on success." % [cost_pts, cost_track]
		else:
			cost_note = "Caster cost: %d %s on success." % [cost_pts, cost_track]
		Widgets.muted_text(body, cost_note, _palette, Widgets.FONT_CAPTION)
	var cost := rules.fx.fx_activation_cost(character, skill_name)
	var base_cost := AlternityNum.as_int(cost.get("total", 0))
	var act_lbl := Widgets.text(body, "Activation: %d FX energy (spent even if the check fails)." % base_cost, _palette)
	act_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	act_lbl.custom_minimum_size = Vector2(1, 0)
	var available := AlternityNum.as_int(rules.fx.fx_energy(character).get("available", 0))
	if available < base_cost and rules.fx.can_substitute_fatigue(character, skill_name):
		var sub_lbl := Widgets.muted_text(body, "Life Force Substitution: %d fatigue will cover the missing FX." % ((base_cost - available) * 2), _palette)
		sub_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		sub_lbl.custom_minimum_size = Vector2(1, 0)

	# Necromancy Life Battery payment source (Beyond Science pp. 31, 33)
	if is_necro and rules != null:
		var usable_batteries: Array = []
		for b in rules.fx.life_batteries(character):
			if not bool(b.get("known_empty", false)) and AlternityNum.as_int(b.get("max_fx", 0)) > 0:
				usable_batteries.append(b)
		if not usable_batteries.is_empty():
			Widgets.text(body, "FX Payment Source", _palette, Widgets.FONT_DETAIL)
			var pay_choice := OptionButton.new()
			pay_choice.name = "FxPaymentSourcePicker"
			pay_choice.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			pay_choice.custom_minimum_size = Vector2(1, 40)
			pay_choice.fit_to_longest_item = false
			pay_choice.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			pay_choice.add_item("FX Pool / Life Force Substitution", 0)
			pay_choice.set_item_metadata(0, "")
			for i in usable_batteries.size():
				var b: Dictionary = usable_batteries[i]
				var b_victim := String(b.get("victim_name", "Spirit"))
				var b_end := AlternityNum.as_int(b.get("endurance_score", 10))
				pay_choice.add_item("Life Battery: %s (%s, End %d)" % [String(b.get("label", "Battery")), b_victim, b_end], i + 1)
				pay_choice.set_item_metadata(i + 1, String(b.get("id", "")))
			pay_choice.select(0)
			pay_choice.item_selected.connect(func(idx: int): _life_battery_id = String(pay_choice.get_item_metadata(idx)))
			body.add_child(pay_choice)

	if AlternityNum.as_int(cost.get("points_max", 0)) > AlternityNum.as_int(cost.get("points", 0)):
		Widgets.text(body, "Additional FX for this activation", _palette)
		var extra := SpinBox.new()
		extra.max_value = AlternityNum.as_int(cost.get("points_max", 0)) - AlternityNum.as_int(cost.get("points", 0))
		extra.value_changed.connect(func(value: float): _extra = int(value))
		body.add_child(extra)
	var cast := Button.new()
	var error_note := Widgets.muted_text(body, "", _palette)
	error_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	error_note.custom_minimum_size = Vector2(1, 0)
	cast.text = "Continue to check"
	cast.custom_minimum_size.y = 44
	cast.pressed.connect(func():
		if support and _targets.is_empty():
			error_note.text = "Choose a recipient first."
			return
		var cast_step := 0
		var cast_breakdown: Array = []
		if skill_lower == "animate dead" and rules != null:
			var ad_mods: Dictionary = rules.fx.animate_dead_cast_modifiers(character, {
				"corpse_age": _corpse_age,
				"steal_the_soul": _steal_the_soul,
				"alien_chemistry": _alien_chemistry,
			})
			if not bool(ad_mods.get("allowed", true)):
				error_note.text = String(ad_mods.get("reason", "Corpse is unsuitable."))
				return
			cast_step += AlternityNum.as_int(ad_mods.get("step", 0))
			cast_breakdown.append_array(ad_mods.get("step_breakdown", []))
		elif is_necro and _alien_chemistry and rules != null:
			var alien := rules.fx.necromancy_alien_chemistry_penalty(character)
			var a_step := AlternityNum.as_int(alien.get("step", 5))
			cast_step += a_step
			cast_breakdown.append({
				"source": "Alien Chemistry",
				"step": a_step,
				"detail": String(alien.get("detail", "")),
			})
		elif skill_lower == "child of the earth mother" and rules != null:
			var stone_mods: Dictionary = rules.fx.child_of_earth_cast_modifiers({"stone_material": _stone_material})
			cast_step += AlternityNum.as_int(stone_mods.get("step", 0))
			cast_breakdown.append_array(stone_mods.get("step_breakdown", []))
		elif skill_lower == "kinship of beasts" and rules != null:
			var animal_mods: Dictionary = rules.fx.kinship_of_beasts_cast_modifiers({"alien_animal_penalty": _alien_animal_penalty})
			cast_step += AlternityNum.as_int(animal_mods.get("step", 0))
			cast_breakdown.append_array(animal_mods.get("step_breakdown", []))

		var check := rules.fx.can_pay_activation(character, skill_name, _extra, not _life_battery_id.is_empty())
		if not bool(check.get("ok", false)):
			error_note.text = String(check.get("reason", "Not enough energy"))
			return
		close({
			"targets": _targets,
			"track": _track,
			"extra": _extra,
			"cast_step": cast_step,
			"cast_step_breakdown": cast_breakdown,
			"life_battery_id": _life_battery_id,
			"cast_options": {
				"corpse_age": _corpse_age,
				"steal_the_soul": _steal_the_soul,
				"alien_chemistry": _alien_chemistry,
				"stone_material": _stone_material,
				"alien_animal_penalty": _alien_animal_penalty,
			},
		}))
	box.add_child(cast)
	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.custom_minimum_size.y = 40
	cancel.pressed.connect(func(): close(null))
	box.add_child(cancel)
