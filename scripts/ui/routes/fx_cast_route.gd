extends RouteScene
## Pick recipients before spending energy or throwing dice.
var _palette: ThemePalette
var _skill: Dictionary = {}
var _targets: Array = []
var _track := "wound"
var _extra := 0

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
	Widgets.text(body, skill_name, _palette, Widgets.FONT_SECTION_TITLE)
	Widgets.muted_text(body, String(_skill.get("description", "")), _palette, Widgets.FONT_DETAIL)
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
	Widgets.text(body, "Activation: %d FX energy (spent even if the check fails)." % base_cost, _palette)
	var available := AlternityNum.as_int(rules.fx.fx_energy(character).get("available", 0))
	if available < base_cost and rules.fx.can_substitute_fatigue(character, skill_name):
		Widgets.muted_text(body, "Life Force Substitution: %d fatigue will cover the missing FX." % ((base_cost - available) * 2), _palette)
	if AlternityNum.as_int(cost.get("points_max", 0)) > AlternityNum.as_int(cost.get("points", 0)):
		Widgets.text(body, "Additional FX for this activation", _palette)
		var extra := SpinBox.new()
		extra.max_value = AlternityNum.as_int(cost.get("points_max", 0)) - AlternityNum.as_int(cost.get("points", 0))
		extra.value_changed.connect(func(value: float): _extra = int(value))
		body.add_child(extra)
	var cast := Button.new()
	var error_note := Widgets.muted_text(body, "", _palette)
	cast.text = "Continue to check"
	cast.custom_minimum_size.y = 44
	cast.pressed.connect(func():
		if support and _targets.is_empty():
			error_note.text = "Choose a recipient first."
			return
		var check := rules.fx.can_pay_activation(character, skill_name, _extra)
		if not bool(check.get("ok", false)):
			error_note.text = String(check.get("reason", "Not enough energy"))
			return
		close({"targets": _targets, "track": _track, "extra": _extra}))
	box.add_child(cast)
	var cancel := Button.new()
	cancel.text = "Cancel"
	cancel.custom_minimum_size.y = 40
	cancel.pressed.connect(func(): close(null))
	box.add_child(cancel)
