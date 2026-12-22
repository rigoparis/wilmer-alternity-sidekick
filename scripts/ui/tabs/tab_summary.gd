extends SheetTab
##
## The whole sheet at a glance, plus the damage trackers.
##
## Migrated last, because in the old file its code was scattered across five
## separate regions and the boundaries actively misled: main.gd lines 3201-3357
## sat in the middle of the Equipment block but were Summary-only.
##
## Almost everything here is a read of doc.summary(). The exceptions are the
## damage trackers and Last Resorts, which are the two things a player actually
## changes mid-session -- so this is the tab that stays open during play.
##

const DETAIL_ROUTE := preload("res://scenes/ui/routes/skill_detail_route.tscn")
const TARGET_PICK_ROUTE := preload("res://scenes/ui/routes/target_pick_route.tscn")
const SummaryCompanionsSection := preload("res://scripts/ui/tabs/summary/summary_companions_section.gd")
const ICON_ROLL := preload("res://assets/dice-d20.svg")
const ABILITIES := ["STR", "DEX", "CON", "INT", "WIL", "PER"]

## Damage tracks, in the order they are marked off.
const TRACKS := ["stun", "wound", "mortal", "fatigue"]

var _damage_trackers: Dictionary = {}
var _pending_damage_host: Container
var _fx_energy_tracker: DamageTrack
var _fx_pending_host: Container
var _combat_section: Control
var _shield_host: Container
var _recovery_host: Container
var _last_resorts_tracker: DamageTrack
var _last_resorts_actions_host: Container
var _rendered_recovery_damage: Array = [-1, -1, -1]
var _rendered_last_resorts_state: Array = [-1, -1, -1]
var _rendered_action_check_step: int = -999


func watched_sections() -> Array:
	# Genuinely everything: this aggregates the entire character.
	return CharacterDoc.ALL


func unbind() -> void:
	if ctx != null and ctx.table != null:
		if ctx.table.durability_request_changed.is_connected(_on_durability_request_changed):
			ctx.table.durability_request_changed.disconnect(_on_durability_request_changed)
		if ctx.table.fx_energy_request_changed.is_connected(_on_fx_energy_request_changed):
			ctx.table.fx_energy_request_changed.disconnect(_on_fx_energy_request_changed)
	super.unbind()
	_damage_trackers.clear()
	_pending_damage_host = null
	_fx_energy_tracker = null
	_fx_pending_host = null
	_shield_host = null
	_recovery_host = null
	_last_resorts_tracker = null
	_last_resorts_actions_host = null
	_rendered_recovery_damage = [-1, -1, -1]
	_rendered_last_resorts_state = [-1, -1, -1]


func _rebuild() -> void:
	_damage_trackers.clear()
	_pending_damage_host = null
	_fx_energy_tracker = null
	_fx_pending_host = null
	_shield_host = null
	_recovery_host = null
	_last_resorts_tracker = null
	_last_resorts_actions_host = null
	_rendered_recovery_damage = [-1, -1, -1]
	_rendered_last_resorts_state = [-1, -1, -1]
	super._rebuild()


func _on_document_changed(sections: PackedStringArray) -> void:
	if not _touches_watched(sections):
		return

	if _can_update_damage_in_place(sections):
		_update_damage_in_place()
		return

	super._on_document_changed(sections)


func _can_update_damage_in_place(sections: PackedStringArray) -> bool:
	if not is_visible_in_tree() or _needs_rebuild:
		return false
	if _damage_trackers.is_empty():
		return false
	for s in sections:
		if s != String(CharacterDoc.DAMAGE):
			return false
	# Crossing the Dazed threshold (>50% damage) changes action_check.step and die,
	# which live outside the damage widget; fall back to full rebuild when that flips.
	if ctx != null and ctx.doc != null:
		var current_step := AlternityNum.as_int(ctx.doc.summary().get("action_check", {}).get("step", -999), -999)
		if current_step != _rendered_action_check_step:
			return false
	return true


func _effective_damage_state() -> Dictionary:
	var raw := ctx.doc.raw() if (ctx != null and ctx.doc != null) else {}
	var damage: Dictionary = raw.get("damage", {}) if typeof(raw.get("damage")) == TYPE_DICTIONARY else {}
	var temp_dur: Dictionary = raw.get("temporary_durability", {}) if typeof(raw.get("temporary_durability")) == TYPE_DICTIONARY else {}
	if ctx != null and ctx.table != null and ctx.table.has_pending_durability_request():
		var req: Dictionary = ctx.table.pending_durability_request
		var req_dmg = req.get("after_damage", {})
		var req_temp = req.get("after_temp", {})
		return {
			"damage": (req_dmg as Dictionary).duplicate(true) if typeof(req_dmg) == TYPE_DICTIONARY else damage.duplicate(true),
			"temp": (req_temp as Dictionary).duplicate(true) if typeof(req_temp) == TYPE_DICTIONARY else temp_dur.duplicate(true),
		}
	return {
		"damage": damage.duplicate(true),
		"temp": temp_dur.duplicate(true),
	}


func _on_durability_request_changed() -> void:
	if not is_visible_in_tree() or _damage_trackers.is_empty():
		return
	_update_damage_in_place()


func _on_fx_energy_request_changed() -> void:
	if not is_visible_in_tree():
		return
	SummarySkillsFxSection.sync_fx_tracker(_fx_energy_tracker, _fx_pending_host, ctx)
	layout_changed.emit()


func _update_damage_in_place() -> void:
	if ctx == null or ctx.doc == null:
		return
	var raw := ctx.doc.raw()
	var effective := _effective_damage_state()
	var damage: Dictionary = effective.get("damage", {})
	var temp_dur: Dictionary = effective.get("temp", {})
	var temp_source := String(temp_dur.get("source", ""))

	if _pending_damage_host != null and is_instance_valid(_pending_damage_host):
		_render_pending_damage(_pending_damage_host)

	for track in TRACKS:
		var tracker: DamageTrack = _damage_trackers.get(track)
		if tracker != null and is_instance_valid(tracker):
			var track_val := AlternityNum.as_int(damage.get(track, 0))
			if tracker.value() != track_val:
				tracker.set_value(track_val)
			var temp_max := AlternityNum.as_int(temp_dur.get("max_" + track, 0))
			var temp_used := AlternityNum.as_int(temp_dur.get(track, 0))
			tracker.set_temp(temp_used, temp_max, temp_source)

	var committed_damage: Dictionary = raw.get("damage", {})
	var recovery_state := [
		AlternityNum.as_int(committed_damage.get("fatigue", 0)),
		AlternityNum.as_int(committed_damage.get("wound", 0)),
		AlternityNum.as_int(committed_damage.get("mortal", 0))
	]
	if _recovery_host != null and is_instance_valid(_recovery_host):
		if _rendered_recovery_damage != recovery_state:
			_rendered_recovery_damage = recovery_state
			_render_recovery(_recovery_host, committed_damage)

	var used_resorts := AlternityNum.as_int(raw.get("last_resorts_used", 0))
	if _last_resorts_tracker != null and is_instance_valid(_last_resorts_tracker):
		if _last_resorts_tracker.value() != used_resorts:
			_last_resorts_tracker.set_value(used_resorts)

	if _shield_host != null and is_instance_valid(_shield_host):
		_render_shield(_shield_host, temp_dur)
		layout_changed.emit()

	var rebought := AlternityNum.as_int(raw.get("last_resorts_rebought", 0))
	var summary := ctx.doc.summary()
	var sp_left := AlternityNum.as_int(summary.get("skill_points_remaining", 0))
	var lr_state := [used_resorts, rebought, sp_left]
	if _last_resorts_actions_host != null and is_instance_valid(_last_resorts_actions_host):
		if _rendered_last_resorts_state != lr_state:
			_rendered_last_resorts_state = lr_state
			_render_last_resorts_actions(_last_resorts_actions_host, summary)


func build(container: Container) -> void:
	if ctx != null and ctx.table != null:
		if not ctx.table.durability_request_changed.is_connected(_on_durability_request_changed):
			ctx.table.durability_request_changed.connect(_on_durability_request_changed)
		if not ctx.table.fx_energy_request_changed.is_connected(_on_fx_energy_request_changed):
			ctx.table.fx_energy_request_changed.connect(_on_fx_energy_request_changed)
	var summary := ctx.doc.summary()
	_rendered_action_check_step = AlternityNum.as_int(summary.get("action_check", {}).get("step", -999), -999)

	if ctx.is_wide_layout:
		var split := columns(container)
		var left: Container = split[0]
		var right: Container = split[1]

		_build_core_panel(left, summary)
		SummarySkillsFxSection.build_skills(left, ctx, _roll_skill, _open_detail)
		SummarySkillsFxSection.build_psionics(left, ctx, _roll_skill, _open_detail)
		var fx_refs := SummarySkillsFxSection.build_fx(left, ctx, _roll_skill, _open_detail, func(): save_requested.emit())
		_fx_energy_tracker = fx_refs.get("tracker") as DamageTrack
		_fx_pending_host = fx_refs.get("pending_host") as Container

		_build_damage(right, summary)
		SummaryCombatSection.build(right, ctx, summary, _roll_skill, _attack_with_weapon)
		_combat_section = right.get_child(right.get_child_count() - 1) as Control if right.get_child_count() > 0 else null
		SummaryCompanionsSection.build(right, ctx, func(): save_requested.emit())
		SummaryTraitsSection.build_perks_flaws(right, ctx)
		SummaryTraitsSection.build_cybertech(right, ctx)
		SummaryTraitsSection.build_mutations(right, ctx, _open_mutation_detail)
		SummaryTraitsSection.build_achievements(right, ctx)
		SummaryTraitsSection.build_species_notes(right, ctx)
	else:
		_build_core_panel(container, summary)
		_build_damage(container, summary)
		SummaryCombatSection.build(container, ctx, summary, _roll_skill, _attack_with_weapon)
		_combat_section = container.get_child(container.get_child_count() - 1) as Control if container.get_child_count() > 0 else null
		SummaryCompanionsSection.build(container, ctx, func(): save_requested.emit())
		SummarySkillsFxSection.build_skills(container, ctx, _roll_skill, _open_detail)
		SummarySkillsFxSection.build_psionics(container, ctx, _roll_skill, _open_detail)
		var fx_refs := SummarySkillsFxSection.build_fx(container, ctx, _roll_skill, _open_detail, func(): save_requested.emit())
		_fx_energy_tracker = fx_refs.get("tracker") as DamageTrack
		_fx_pending_host = fx_refs.get("pending_host") as Container
		SummaryTraitsSection.build_perks_flaws(container, ctx)
		SummaryTraitsSection.build_cybertech(container, ctx)
		SummaryTraitsSection.build_mutations(container, ctx, _open_mutation_detail)
		SummaryTraitsSection.build_achievements(container, ctx)
		SummaryTraitsSection.build_species_notes(container, ctx)

	_build_active_fx(container)
	_build_notes(container)


func combat_section_control() -> Control:
	return _combat_section if (_combat_section != null and is_instance_valid(_combat_section)) else null


func _build_active_fx(container: Container) -> void:
	var effects: Dictionary = ctx.doc.raw().get("active_fx_effects", {})
	if effects.is_empty():
		return
	var box := Widgets.section(container, "Active FX", ctx.palette)
	for effect_name in effects:
		var effect: Dictionary = effects[effect_name]
		var card := Widgets.section(box, String(effect_name), ctx.palette)
		Widgets.muted_text(card, "%s · %s · rank %d" % [String(effect.get("caster_name", "Caster")), String(effect.get("degree", "")), int(effect.get("rank", 0))], ctx.palette)
		var power := ctx.rules.fx.get_specialty_skill(String(effect_name))
		Widgets.muted_text(card, String(power.get("description", "")), ctx.palette, Widgets.FONT_DETAIL)
		Widgets.muted_text(card, "End this effect when its in-game duration or conditions expire.", ctx.palette, Widgets.FONT_CAPTION)
		var dismiss := Button.new()
		dismiss.text = "End " + String(effect_name)
		dismiss.clip_text = true
		dismiss.custom_minimum_size.y = 36
		dismiss.pressed.connect(func():
			ctx.doc.apply([CharacterDoc.FX, CharacterDoc.DAMAGE], func(character):
				character.get("active_fx_effects", {}).erase(effect_name))
			save_requested.emit())
		card.add_child(dismiss)


## Abilities as a table, and the three numbers you actually roll against.
##
## Six cells in a 3-wide grid stretched to the window width put STR at one edge
## of a maximised screen and PER at the other -- by the time you read the last
## you have forgotten the first. A fixed table keeps the six together in a block
## you take in at once, and has room for the untrained score and resistance
## modifier the old compact summary showed and this one had dropped.
## Concentrated core attributes panel: Abilities, Action Check, Movement, and Last Resorts.
func _build_core_panel(container: Container, summary: Dictionary) -> void:
	var palette := ctx.palette
	var box := Widgets.section(container, "Core Attributes", palette)
	if not String(ctx.doc.raw().get("portrait", "")).is_empty():
		PortraitView.add_to(box, String(ctx.doc.raw().get("portrait", "")), ctx.doc.get_hero_name(), palette, 96)

	_build_abilities_content(box, summary)
	Widgets.separator(box, palette)
	_build_action_content(box, summary)
	Widgets.separator(box, palette)
	_build_movement_content(box, summary)
	Widgets.separator(box, palette)
	_build_last_resorts_content(box, summary)


func _build_abilities_content(box: Container, summary: Dictionary) -> void:
	var palette := ctx.palette
	var rules: AlternityRules = ctx.rules
	var raw := ctx.doc.raw()

	Widgets.subheading(box, "Abilities", palette)

	var effective: Dictionary = summary.get("effective_abilities", {})
	var base: Dictionary = raw.get("abilities", {})

	var grid := GridContainer.new()
	grid.columns = 5
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", Widgets.GAP_SECTION if ctx.is_wide_layout else Widgets.GAP_TIGHT)
	grid.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	box.add_child(grid)

	var res_heading := "Resistance" if ctx.is_wide_layout else "RM"
	for heading in ["Ability", "Score", "Untrained", res_heading, "Feat"]:
		var align := HORIZONTAL_ALIGNMENT_RIGHT
		if heading == "Ability":
			align = HORIZONTAL_ALIGNMENT_LEFT
		elif heading == "Feat":
			align = HORIZONTAL_ALIGNMENT_CENTER
		var hdr := Widgets.table_cell(grid, heading, palette, true, align)
		if heading == "Ability":
			hdr.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		elif heading == "RM":
			hdr.tooltip_text = "Resistance Modifier"
		elif heading == "Feat":
			hdr.tooltip_text = "Roll Ability Feat Check (+d4)"

	for ability in ABILITIES:
		var base_score := AlternityNum.as_int(base.get(ability, 0))
		var score := AlternityNum.as_int(effective.get(ability, base_score))
		var score_text := str(score)
		if score != base_score:
			score_text = "%d (%+d)" % [score, score - base_score]

		var cells := [
			Widgets.table_cell(grid, ability, palette, false),
			Widgets.table_cell(grid, score_text, palette, false, HORIZONTAL_ALIGNMENT_RIGHT),
			Widgets.table_cell(
				grid, str(rules.untrained_score(score)), palette, false, HORIZONTAL_ALIGNMENT_RIGHT
			),
			Widgets.table_cell(
				grid, "%+d" % rules.character_resistance_modifier(raw, ability),
				palette, false, HORIZONTAL_ALIGNMENT_RIGHT
			),
		]
		for cell in cells:
			var lbl := cell as Label
			lbl.autowrap_mode = TextServer.AUTOWRAP_OFF
			lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		(cells[0] as Label).size_flags_horizontal = Control.SIZE_EXPAND_FILL

		var feat_skill: Dictionary = rules.feat_check_skill(ability)
		var feat_score: Dictionary = rules.feat_check_score(raw, ability)
		var roll_btn := Widgets.flat_icon_button(
			ICON_ROLL, palette, Vector2(34, 28),
			"Roll %s (%d / %d / %d, %s)" % [
				rules.skill_label(feat_skill),
				AlternityNum.as_int(feat_score.get("ordinary", score)),
				AlternityNum.as_int(feat_score.get("good", int(floor(score / 2.0)))),
				AlternityNum.as_int(feat_score.get("amazing", int(floor(score / 4.0)))),
				String(feat_score.get("die", "+d4")),
			],
			true, 4
		)
		roll_btn.name = "RollFeatButton_" + ability
		roll_btn.disabled = not ctx.can_roll()
		roll_btn.pressed.connect(func(): _roll_skill(feat_skill))
		grid.add_child(roll_btn)

	Widgets.muted_text(
		box,
		"Ability feat checks roll the full effective ability score at +d4.",
		palette,
		Widgets.FONT_CAPTION
	)

	var ability_spent := AlternityNum.as_int(summary.get("ability_total", 0))
	var ability_target := AlternityNum.as_int(summary.get("ability_target", 60))
	var ability_text := "%d / %d" % [ability_spent, ability_target] if ability_spent != ability_target else str(ability_spent)
	Widgets.metric(box, "Ability points spent", ability_text, palette)


func _build_action_content(box: Container, summary: Dictionary) -> void:
	var palette := ctx.palette
	var rules: AlternityRules = ctx.rules
	var raw := ctx.doc.raw()
	var action: Dictionary = summary.get("action_check", {})
	if action.is_empty():
		return

	Widgets.subheading(box, "Action Check", palette)

	var ordinary_score := AlternityNum.as_int(action.get("ordinary", 0))
	var base_score := rules.action_check_base_score(raw)
	var score_bonus := ordinary_score - base_score
	var score_text := str(ordinary_score)
	if score_bonus != 0:
		score_text = "%d (%+d)" % [ordinary_score, score_bonus]
	Widgets.metric(box, "Action check score", score_text, palette)

	var score_bd := rules.action_check_score_breakdown(raw)
	if score_bd.size() > 1:
		var bd_parts: Array[String] = []
		for item in score_bd:
			var amt: int = AlternityNum.as_int(item.get("amount", 0))
			var src: String = String(item.get("source", ""))
			if item == score_bd[0]:
				bd_parts.append("%s: %d" % [src, amt])
			else:
				bd_parts.append("%s: %+d" % [src, amt])
		Widgets.muted_text(box, " • ".join(bd_parts), palette, Widgets.FONT_CAPTION)

	var actions_count := AlternityNum.as_int(action.get("actions", 1), 1)
	var extra_actions: int = rules.achievements.achievement_effect_total(raw, "extra_action")
	var actions_text := str(actions_count)
	if extra_actions > 0:
		actions_text = "%d (+%d from achievement)" % [actions_count, extra_actions]
	Widgets.metric(box, "Actions per round", actions_text, palette)

	var die_str := String(action.get("die", ""))
	var step_num := AlternityNum.as_int(action.get("step", 0))
	var die_text := die_str
	if step_num != 0:
		die_text = "%s (%+d steps)" % [die_str, step_num]
	Widgets.metric(box, "Situation die", die_text, palette)

	var step_bd: Array = action.get("step_breakdown", [])
	if not step_bd.is_empty():
		var step_parts: Array[String] = []
		for item in step_bd:
			var s_num: int = AlternityNum.as_int(item.get("step", 0))
			var s_src: String = String(item.get("source", ""))
			step_parts.append("%s: %+d" % [s_src, s_num])
		Widgets.muted_text(box, " • ".join(step_parts), palette, Widgets.FONT_CAPTION)

	var grid := GridContainer.new()
	grid.columns = 4
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", Widgets.GAP_SECTION)
	grid.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
	box.add_child(grid)

	for degree in ["amazing", "good", "ordinary", "marginal"]:
		Widgets.table_cell(grid, degree.capitalize(), palette, true, HORIZONTAL_ALIGNMENT_RIGHT)
	for degree in ["amazing", "good", "ordinary", "marginal"]:
		var val := AlternityNum.as_int(action.get(degree, 0))
		var val_text := str(val)
		if degree == "ordinary" and score_bonus != 0:
			val_text = "%d (%+d)" % [val, score_bonus]
		Widgets.table_cell(
			grid, val_text,
			palette, false, HORIZONTAL_ALIGNMENT_RIGHT
		)


## The trackers, and the main reason this tab is the one open during play.
func _build_damage(container: Container, summary: Dictionary) -> void:
	var doc := ctx.doc
	var rules: AlternityRules = ctx.rules
	var palette := ctx.palette
	var durability: Dictionary = summary.get("durability", {})
	var committed_damage: Dictionary = doc.raw().get("damage", {})
	var effective := _effective_damage_state()
	var damage: Dictionary = effective.get("damage", committed_damage)
	var temp_dur: Dictionary = effective.get("temp", {})

	var box := Widgets.section(container, "Damage", palette)

	_pending_damage_host = VBoxContainer.new()
	_pending_damage_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_pending_damage_host)
	_render_pending_damage(_pending_damage_host)

	_shield_host = VBoxContainer.new()
	_shield_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_shield_host)
	_render_shield(_shield_host, temp_dur)

	_damage_trackers.clear()
	var temp_source := String(temp_dur.get("source", ""))
	var dazed_enabled := rules.optional_rule_enabled(doc.raw(), "dazed")
	for track in TRACKS:
		var total := AlternityNum.as_int(durability.get(track, 0))
		var used := AlternityNum.as_int(damage.get(track, 0))

		var marker_index := -1
		var marker_tooltip := ""
		if rules.is_dazed_track(track):
			marker_index = rules.dazed_threshold(total)
			if dazed_enabled:
				marker_tooltip = "Dazed threshold: > 50%% damage (%d points) causes Dazed (+1 step penalty)." % marker_index
			else:
				marker_tooltip = "Dazed threshold (> 50%). Note: Optional Rule 'Dazed' is disabled."

		# Boxes, the way it is marked on paper. A stepper showed the number but
		# hid the track, and during play what you need is how much room is left.
		var tracker := DamageTrack.new()
		box.add_child(tracker)
		tracker.setup(palette, track.capitalize(), used, total, marker_index, marker_tooltip)
		tracker.set_temp(
			AlternityNum.as_int(temp_dur.get(track, 0)),
			AlternityNum.as_int(temp_dur.get("max_" + track, 0)),
			temp_source
		)
		tracker.value_changed.connect(func(value: int):
			if ctx != null and ctx.table != null and ctx.table.is_connected_to_table():
				var cur_eff := _effective_damage_state()
				var proposed_dmg: Dictionary = cur_eff.get("damage", {}).duplicate(true)
				var proposed_temp: Dictionary = cur_eff.get("temp", {}).duplicate(true)
				proposed_dmg[track] = value
				ctx.table.request_durability_change(proposed_dmg, proposed_temp)
				return
			doc.apply([CharacterDoc.DAMAGE], func(c):
				var tracks: Dictionary = c.get("damage", {})
				tracks[track] = value
				c["damage"] = tracks
				rules.clamp_trackers(c))
			save_requested.emit())
		tracker.temp_value_changed.connect(func(value: int):
			if ctx != null and ctx.table != null and ctx.table.is_connected_to_table():
				var cur_eff := _effective_damage_state()
				var proposed_dmg: Dictionary = cur_eff.get("damage", {}).duplicate(true)
				var proposed_temp: Dictionary = cur_eff.get("temp", {}).duplicate(true)
				if proposed_temp.is_empty():
					return
				proposed_temp[track] = value
				ctx.table.request_durability_change(proposed_dmg, proposed_temp)
				return
			doc.apply([CharacterDoc.DAMAGE], func(c: Dictionary):
				var t_dur: Dictionary = c.get("temporary_durability", {})
				if t_dur.is_empty():
					return
				t_dur[track] = value
				var s: int = AlternityNum.as_int(t_dur.get("stun", 0))
				var w: int = AlternityNum.as_int(t_dur.get("wound", 0))
				var m: int = AlternityNum.as_int(t_dur.get("mortal", 0))
				var f: int = AlternityNum.as_int(t_dur.get("fatigue", 0))
				var ms: int = AlternityNum.as_int(t_dur.get("max_stun", 0))
				var mw: int = AlternityNum.as_int(t_dur.get("max_wound", 0))
				var mm: int = AlternityNum.as_int(t_dur.get("max_mortal", 0))
				var mf: int = AlternityNum.as_int(t_dur.get("max_fatigue", 0))
				if s >= ms and w >= mw and m >= mm and f >= mf:
					c.erase("temporary_durability")
				else:
					c["temporary_durability"] = t_dur
			)
			save_requested.emit())
		_damage_trackers[track] = tracker

	_recovery_host = VBoxContainer.new()
	_recovery_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_recovery_host)
	_render_recovery(_recovery_host, committed_damage)


func _render_pending_damage(container: Container) -> void:
	for child in container.get_children():
		child.hide()
		child.queue_free()
	if ctx == null or ctx.table == null or not ctx.table.has_pending_durability_request():
		return
	var req: Dictionary = ctx.table.pending_durability_request
	var summary_text := String(req.get("summary", "Durability change")).strip_edges()
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", Widgets.flat_style(ctx.palette.surface_soft, ctx.palette.warning, 6))
	container.add_child(card)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.GAP_ROW)
	card.add_child(margin)

	var row := HBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", Widgets.GAP_ROW)
	margin.add_child(row)

	var lbl := Widgets.text(
		row,
		"Waiting for GM approval: %s" % summary_text,
		ctx.palette,
		Widgets.FONT_CAPTION,
		ctx.palette.warning
	)
	lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.custom_minimum_size = Vector2(1, 0)

	var cancel_btn := Button.new()
	cancel_btn.name = "CancelDurabilityRequestButton"
	cancel_btn.text = "Cancel"
	cancel_btn.custom_minimum_size = Vector2(72, 30)
	cancel_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
	cancel_btn.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	cancel_btn.pressed.connect(func():
		if ctx != null and ctx.table != null:
			ctx.table.cancel_durability_request())
	row.add_child(cancel_btn)


## Compact header banner for active temporary durability (boxes are appended inline onto each DamageTrack).
func _render_shield(container: Container, temp: Dictionary) -> void:
	for child in container.get_children():
		child.hide()
		child.queue_free()

	if temp.is_empty():
		return

	var max_s: int = AlternityNum.as_int(temp.get("max_stun", 0))
	var max_w: int = AlternityNum.as_int(temp.get("max_wound", 0))
	var max_m: int = AlternityNum.as_int(temp.get("max_mortal", 0))
	var max_f: int = AlternityNum.as_int(temp.get("max_fatigue", 0))
	if max_s <= 0 and max_w <= 0 and max_m <= 0 and max_f <= 0:
		return

	var palette := ctx.palette
	var doc := ctx.doc

	var header := HBoxContainer.new()
	header.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_theme_constant_override("separation", Widgets.GAP_ROW)
	container.add_child(header)

	var source_name := String(temp.get("source", "Fortitude"))
	var degree_str := String(temp.get("degree", ""))
	var caster_str := String(temp.get("caster_name", "")).strip_edges()
	var title_text := "%s (%s)" % [source_name, degree_str] if not degree_str.is_empty() else source_name
	if not caster_str.is_empty():
		title_text += " from %s" % caster_str
	title_text += " — bonus boxes added below"

	var title_lbl := Label.new()
	title_lbl.text = title_text
	title_lbl.add_theme_color_override("font_color", palette.accent)
	title_lbl.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
	title_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	title_lbl.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	title_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	title_lbl.custom_minimum_size = Vector2(1, 0)
	header.add_child(title_lbl)

	var dismiss_btn := Button.new()
	dismiss_btn.text = "Dismiss"
	dismiss_btn.tooltip_text = "Dismiss temporary durability (e.g. at end of scene)."
	dismiss_btn.custom_minimum_size = Vector2(70, 28)
	dismiss_btn.pressed.connect(func():
		if ctx != null and ctx.table != null and ctx.table.is_connected_to_table():
			var cur_eff := _effective_damage_state()
			ctx.table.request_durability_change(cur_eff.get("damage", {}), {})
			return
		doc.apply([CharacterDoc.DAMAGE], func(c: Dictionary):
			ctx.rules.fx.clear_temporary_durability(c)
		)
		save_requested.emit()
	)
	header.add_child(dismiss_btn)


## Downtime recovery checks, between sessions or during rest.
##
## Source: Gamemaster Guide p. 54. The cadences are deliberately unlike each
## other and that is the whole point: fatigue comes back hourly, wounds take
## weeks, and mortal damage never heals on its own -- so it is offered as a note
## rather than a button that cannot work.
func _render_recovery(container: Container, damage: Dictionary) -> void:
	for child in container.get_children():
		child.hide()
		child.queue_free()
	var fatigue_used := AlternityNum.as_int(damage.get("fatigue", 0))
	var wound_used := AlternityNum.as_int(damage.get("wound", 0))
	var mortal_used := AlternityNum.as_int(damage.get("mortal", 0))

	if fatigue_used <= 0 and wound_used <= 0 and mortal_used <= 0:
		return

	Widgets.separator(container, ctx.palette)
	Widgets.muted_text(container, "Recovery", ctx.palette, Widgets.FONT_CAPTION)

	var recovery: Dictionary = ctx.rules.combat.RECOVERY

	if fatigue_used > 0:
		_build_recovery_action(
			container,
			"fatigue",
			"Rest 1 hour (Recover Fatigue)",
			String(recovery.get("fatigue", {}).get("note", "Requires complete rest. One check per hour."))
		)

	if wound_used > 0:
		_build_recovery_action(
			container,
			"wound",
			"Rest 1 week (Recover Wound)",
			String(recovery.get("wound", {}).get("note", "Requires rest. One check per week, or treatment with Medical Science."))
		)

	if mortal_used > 0:
		var note := Widgets.muted_text(
			container,
			"Mortal damage: %s" % String(recovery.get("mortal", {}).get("note", "Does not heal naturally. Only surgery repairs it.")),
			ctx.palette,
			Widgets.FONT_CAPTION
		)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size = Vector2(1, 0)


func _build_recovery_action(
	container: Container,
	track: String,
	button_text: String,
	caption_text: String
) -> void:
	var row := VBoxContainer.new()
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	container.add_child(row)

	if ctx.can_roll():
		var button := Button.new()
		button.name = "Recover" + track.capitalize() + "Button"
		button.text = button_text
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.custom_minimum_size = Vector2(0, 36)
		button.clip_text = true
		button.pressed.connect(func(): _on_recovery_check(track))
		row.add_child(button)

	var label := Widgets.muted_text(row, caption_text, ctx.palette, Widgets.FONT_CAPTION)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(1, 0)


func _on_recovery_check(track: String) -> void:
	if ctx == null or ctx.doc == null or ctx.rules == null or not ctx.can_roll():
		return
	var row: Dictionary = ctx.rules.combat.RECOVERY.get(track, {})
	if row.is_empty():
		return
	var skill_id: int = AlternityNum.as_int(row.get("skill_id", AlternityRules.PHYSICAL_RESOLVE_SKILL_ID), AlternityRules.PHYSICAL_RESOLVE_SKILL_ID)
	var skill: Dictionary = ctx.rules.get_skill_by_id(skill_id)
	if skill.is_empty():
		return

	var cadence: String = String(row.get("cadence", ""))
	var reason := "Recovery (%s, 1 %s rest)" % [track.capitalize(), cadence]
	var check := SkillCheck.call_for(
		ctx.rules.skill_label(skill),
		0,
		reason,
		skill_id
	)
	var rolled = await ctx.checks.run_called(check, ctx.doc, skill)
	if not is_instance_valid(self) or rolled == null:
		return
	var degree: String = (rolled as SkillCheck).degree()
	var amount: int = ctx.rules.combat.recovery_amount(track, degree)
	if amount <= 0:
		return

	var restored: int = AlternityNum.as_int(ctx.doc.apply([CharacterDoc.DAMAGE], func(c: Dictionary) -> int:
		var tracks: Dictionary = c.get("damage", {})
		var current: int = AlternityNum.as_int(tracks.get(track, 0))
		var to_restore: int = mini(current, amount)
		tracks[track] = maxi(0, current - to_restore)
		c["damage"] = tracks
		ctx.rules.clamp_trackers(c)
		return to_restore
	), 0)

	if restored > 0:
		save_requested.emit()


func _build_movement_content(box: Container, summary: Dictionary) -> void:
	var palette := ctx.palette
	var movement: Dictionary = summary.get("movement", {})
	if movement.is_empty():
		return

	Widgets.subheading(box, "Movement", palette)
	for key in ["sprint", "run", "walk", "easy_swim", "fly"]:
		if not movement.has(key):
			continue
		var value: Variant = movement[key]
		if typeof(value) == TYPE_STRING and String(value).is_empty():
			continue
		Widgets.metric(box, key.capitalize().replace("_", " "), "%s m" % str(value), palette)

	var encumbrance: Dictionary = summary.get("encumbrance", {})
	if not encumbrance.is_empty():
		var penalty := AlternityNum.as_int(encumbrance.get("penalty", 0))
		if penalty != 0:
			Widgets.metric(box, "Encumbrance penalty", "%+d steps" % penalty, palette)


func _build_last_resorts_content(box: Container, summary: Dictionary) -> void:
	var doc := ctx.doc
	var palette := ctx.palette
	var resorts: Dictionary = summary.get("last_resorts", {})
	if resorts.is_empty():
		return

	var maximum := AlternityNum.as_int(resorts.get("max", 0))
	if maximum <= 0:
		return

	Widgets.subheading(box, "Last Resorts", palette)
	var used := AlternityNum.as_int(doc.raw().get("last_resorts_used", 0))
	var cost := AlternityNum.as_int(resorts.get("cost", 0))

	var tracker := DamageTrack.new()
	box.add_child(tracker)
	tracker.setup(palette, "Spent", used, maximum)
	tracker.value_changed.connect(func(value: int):
		doc.apply([CharacterDoc.DAMAGE], func(c): c["last_resorts_used"] = value)
		save_requested.emit())
	_last_resorts_tracker = tracker

	Widgets.metric(box, "Recovery cost", "%d SP each" % cost, palette)

	_last_resorts_actions_host = VBoxContainer.new()
	_last_resorts_actions_host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(_last_resorts_actions_host)
	_render_last_resorts_actions(_last_resorts_actions_host, summary)


func _render_last_resorts_actions(host: Container, summary: Dictionary) -> void:
	for child in host.get_children():
		child.hide()
		child.queue_free()

	var doc := ctx.doc
	var palette := ctx.palette
	var resorts: Dictionary = summary.get("last_resorts", {})
	var maximum := AlternityNum.as_int(resorts.get("max", 0))
	var used := AlternityNum.as_int(doc.raw().get("last_resorts_used", 0))
	var cost := AlternityNum.as_int(resorts.get("cost", 0))
	var rebought := AlternityNum.as_int(doc.raw().get("last_resorts_rebought", 0))
	var sp_left := AlternityNum.as_int(summary.get("skill_points_remaining", 0))

	# Interactive Re-buy action row (SP deduction)
	var action_row := HBoxContainer.new()
	action_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	action_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
	host.add_child(action_row)

	var buy_btn := Button.new()
	buy_btn.text = "Re-buy Last Resort (%d SP)" % cost
	buy_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buy_btn.custom_minimum_size = Vector2(0, 36)
	var can_rebuy := used > 0 and sp_left >= cost
	buy_btn.disabled = not can_rebuy
	if used <= 0:
		buy_btn.tooltip_text = "No last resort points are currently spent."
	elif sp_left < cost:
		buy_btn.tooltip_text = "Not enough skill points remaining (costs %d SP, have %d SP)." % [cost, sp_left]
	else:
		buy_btn.tooltip_text = "Spend %d SP to recover 1 spent Last Resort point." % cost
	buy_btn.pressed.connect(func():
		doc.apply([CharacterDoc.DAMAGE, CharacterDoc.SKILLS], func(c: Dictionary):
			var current_used := AlternityNum.as_int(c.get("last_resorts_used", 0))
			var current_rebought := AlternityNum.as_int(c.get("last_resorts_rebought", 0))
			c["last_resorts_used"] = maxi(0, current_used - 1)
			c["last_resorts_rebought"] = current_rebought + 1
		)
		save_requested.emit())
	action_row.add_child(buy_btn)

	if rebought > 0:
		var refund_btn := Button.new()
		refund_btn.text = "Refund (+%d SP)" % cost
		refund_btn.tooltip_text = "Undo 1 rebought Last Resort and refund %d SP." % cost
		refund_btn.custom_minimum_size = Vector2(100, 36)
		refund_btn.pressed.connect(func():
			doc.apply([CharacterDoc.DAMAGE, CharacterDoc.SKILLS], func(c: Dictionary):
				var current_used := AlternityNum.as_int(c.get("last_resorts_used", 0))
				var current_rebought := AlternityNum.as_int(c.get("last_resorts_rebought", 0))
				c["last_resorts_used"] = mini(maximum, current_used + 1)
				c["last_resorts_rebought"] = maxi(0, current_rebought - 1)
			)
			save_requested.emit())
		action_row.add_child(refund_btn)

		Widgets.muted_text(host, "Rebought in play: %d (%d SP spent total)" % [rebought, rebought * cost], palette, Widgets.FONT_CAPTION)


func _roll_skill(skill: Dictionary) -> void:
	if ctx == null or ctx.checks == null or ctx.doc == null:
		return
	await ctx.checks.run(ctx.doc, skill)
	if is_instance_valid(self):
		save_requested.emit()


func _attack_with_weapon(form: Dictionary, skill: Dictionary) -> void:
	if ctx == null or ctx.checks == null or ctx.doc == null:
		return
	# Thrown weapons use the dedicated STR-based ThrowSetupRoute (which already
	# includes Object/Weapon, Aiming Point with Players|NPCs tabs, STR Distance,
	# Situational Modifiers, and post-roll Table P20 Accuracy / Scatter).
	if bool(form.get("thrown", false)) or AlternityNum.as_int(skill.get("id", -1), -1) == AlternityRulesCombat.SKILL_THROW:
		await ctx.checks.run(ctx.doc, skill, "", "", String(form.get("item_id", "")))
		if is_instance_valid(self):
			save_requested.emit()
		return
	var weapon_name := String(form.get("name", "Attack"))
	var target_id := ""
	var target_name := ""

	var player_targets: Array = []
	var npc_targets: Array = []
	var allow_unnamed := false

	# NpcChecks carries the GM's CampaignSession; player sheets read from TableSession.
	var gm_session = ctx.checks.get("session")
	if gm_session is CampaignSession:
		var sess: CampaignSession = gm_session
		for seat in sess.public_seats():
			if bool(seat.get("is_gm", false)) or bool(seat.get("is_npc", false)):
				continue
			var hero := String(seat.get("character_name", "")).strip_edges()
			if not hero.is_empty():
				player_targets.append({
					"id": String(seat.get("player_id", "")),
					"name": hero,
					"subtitle": String(seat.get("player_name", "")),
				})
		for nid in sess.npcs:
			npc_targets.append({
				"id": String(nid),
				"name": String(sess.npcs[nid].get("hero_name", "NPC")),
				"subtitle": "Campaign NPC",
			})
	elif ctx.table != null and ctx.table.transport != null:
		allow_unnamed = true
		for seat in ctx.table.transport.table_seats():
			if bool(seat.get("is_gm", false)) or bool(seat.get("is_npc", false)):
				continue
			var hero := String(seat.get("character_name", "")).strip_edges()
			if not hero.is_empty():
				player_targets.append({
					"id": String(seat.get("player_id", "")),
					"name": hero,
					"subtitle": String(seat.get("player_name", "")),
				})
		for kn in ctx.table.transport.known_npcs():
			if typeof(kn) != TYPE_DICTIONARY:
				continue
			npc_targets.append({
				"id": String(kn.get("npc_id", "")),
				"name": String(kn.get("name", "NPC")),
				"subtitle": "Known NPC",
			})

	if ctx.router != null and (not player_targets.is_empty() or not npc_targets.is_empty() or allow_unnamed):
		var chosen = await ctx.router.push(TARGET_PICK_ROUTE, {
			"palette": ctx.palette,
			"title": "Attack with %s" % weapon_name,
			"subtitle": "Choose target (Players or NPCs)  ·  Damage %s" % String(form.get("damage", "-")),
			"player_targets": player_targets,
			"npc_targets": npc_targets,
			"allow_unnamed_npc": allow_unnamed,
			"allow_no_target": true,
		})
		if not is_instance_valid(self) or typeof(chosen) != TYPE_DICTIONARY:
			return
		target_id = String(chosen.get("id", ""))
		target_name = String(chosen.get("name", ""))

	var label_override := weapon_name
	if not target_name.is_empty():
		label_override = "%s → %s" % [weapon_name, target_name]
	await ctx.checks.run(ctx.doc, skill, target_id, label_override)
	if is_instance_valid(self):
		save_requested.emit()


func _open_detail(skill: Dictionary) -> void:
	if ctx == null or ctx.router == null:
		return
	var rules: AlternityRules = ctx.rules
	var raw := ctx.doc.raw() if ctx.doc != null else {}
	var detail: Dictionary
	var title_text: String
	var is_core_skill: bool = skill.has("broad_id") or String(skill.get("type", "")) == "broad"
	var is_fx: bool = rules != null and rules.is_fx_skill(skill)
	# A rollable FX skill is a specialty (not a broad-school banner) that is not
	# permanently active. Broad FX rows open for reference only.
	var is_fx_broad: bool = is_fx and String(skill.get("type", "")) == "broad"
	var is_fx_perm: bool = is_fx and not is_fx_broad and rules.fx.is_fx_skill_permanent(raw, String(skill.get("name", "")))
	var is_rollable_skill: bool = is_core_skill or (is_fx and not is_fx_broad and not is_fx_perm)

	if rules != null and is_core_skill:
		detail = rules.skill_detail(skill, raw)
		title_text = String(detail.get("name", rules.skill_label(skill)))
	else:
		detail = skill
		title_text = String(skill.get("name", rules.skill_label(skill) if rules != null else ""))

	var answer = await ctx.router.push(DETAIL_ROUTE, {
		"palette": ctx.palette,
		"data": detail,
		"title": title_text,
		"skill": skill,
		"can_roll": ctx.can_roll() and is_rollable_skill,
	})
	if not is_instance_valid(self):
		return
	if typeof(answer) == TYPE_DICTIONARY and bool(answer.get("roll", false)):
		await _roll_skill(answer.get("skill", skill))




func _open_mutation_detail(mutation: Dictionary) -> void:
	if ctx == null or ctx.router == null:
		return
	var name_str := String(mutation.get("name", "Mutation"))
	var tier := String(mutation.get("tier", "")).capitalize()
	var points := AlternityNum.as_int(mutation.get("points", 0))
	var related := String(mutation.get("related_ability", "")).strip_edges()
	var roll_num := AlternityNum.as_int(mutation.get("table_roll", 0))

	var meta_parts: Array = []
	if not tier.is_empty():
		meta_parts.append("Tier: %s" % tier)
	if points > 0:
		meta_parts.append("%d %s" % [points, "point" if points == 1 else "points"])
	if not related.is_empty():
		meta_parts.append("Related Ability: %s" % related)
	if roll_num > 0:
		meta_parts.append("Table Roll: #%d" % roll_num)

	var ref_str := String(mutation.get("reference", "")).strip_edges()
	var detail_data := {
		"name": name_str,
		"meta": " • ".join(meta_parts),
		"summary": String(mutation.get("summary", mutation.get("description", ""))),
		"sources": [ref_str] if not ref_str.is_empty() else [],
	}

	await ctx.router.push(DETAIL_ROUTE, {
		"palette": ctx.palette,
		"data": detail_data,
		"title": name_str,
		"can_roll": false,
	})




## Notes live here because this is the tab that stays open during a session.
##
## Committed on focus-exit rather than per keystroke: a text_changed handler
## would rebuild the whole Summary tab on every character typed, and take the
## text field with it.
func _build_notes(container: Container) -> void:
	var doc := ctx.doc
	var palette := ctx.palette
	var box := Widgets.section(container, "Notes", palette)

	var edit := TextEdit.new()
	edit.text = doc.get_notes()
	edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	edit.custom_minimum_size = Vector2(0, 160)
	edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	box.add_child(edit)

	edit.focus_exited.connect(func():
		if edit.text == doc.get_notes():
			return
		doc.set_notes(edit.text)
		save_requested.emit())
