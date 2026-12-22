extends SheetTab
##
## The table, as a tab on the player's own sheet.
##
## This used to be a screen of its own, which meant a player at a table could
## either look at the table or look at their character, never both. A campaign
## runs for months and a player spends it doing ordinary character things --
## spending skill points, marking damage, reading a perk -- so the table belongs
## beside those, not instead of them.
##
## Everything here is read or sent; nothing about the campaign is owned by this
## device. The one thing that is owned is the character, and the tab shows what
## the table has done to it: achievement points the GM awarded land on the
## committed hero automatically, because a player at a table is playing one
## character and asking which should receive them is a question with a single
## possible answer.
##

const SKILL_PICK_ROUTE := preload("res://scenes/ui/routes/skill_pick_route.tscn")
const KNOWN_NPC_DETAIL_ROUTE := preload("res://scenes/ui/routes/known_npc_detail_route.tscn")

## Acrobatics - Dodge. Usable untrained, so there is always something to roll.
const SKILL_DODGE := AlternityRulesCombat.SKILL_DODGE

signal turn_guide_requested

var _status: Label
var _reconnect_btn: Button
var _checks_body: VBoxContainer
var _combat_section: Control
var _combat_body: VBoxContainer
var _chat_field: LineEdit
var _private_toggle: CheckBox
var _feed_list: VBoxContainer
var _feed_empty: Label
var _last_award: String = ""
var _roster_body: VBoxContainer
var _known_npcs_body: VBoxContainer


func watched_sections() -> Array:
	return [CharacterDoc.ACHIEVEMENTS, CharacterDoc.META, CharacterDoc.DAMAGE, CharacterDoc.EQUIPMENT, CharacterDoc.SKILLS, CharacterDoc.FX]


func unbind() -> void:
	if ctx != null and ctx.table != null:
		var table: TableSession = ctx.table
		for sig_pair in [
			[table.changed, _on_table_changed],
			[table.ap_applied, _on_ap_applied],
			[table.perk_flaw_applied, _on_perk_flaw_applied],
			[table.damage_changed_by_table, _on_damage_changed_by_table],
			[table.durability_request_rejected, _on_durability_request_rejected],
			[table.fx_energy_changed_by_table, _on_fx_energy_changed_by_table],
			[table.fx_energy_request_rejected, _on_fx_energy_request_rejected],
			[table.scene_ended, _on_scene_ended],
			[table.trouble, _on_trouble],
			[table.round_changed, _on_round_changed],
			[table.action_check_wanted, _on_action_check_wanted],
			[table.attack_arrived, _on_attack_arrived],
			[table.check_arrived, _on_check_arrived],
		]:
			if (sig_pair[0] as Signal).is_connected(sig_pair[1]):
				(sig_pair[0] as Signal).disconnect(sig_pair[1])
	super.unbind()


## Absent unless there is a table to show. A tab that renders "not connected" is
## a tab that takes up room in the bar for no reason.
func is_available_for(context: SheetContext) -> bool:
	return context != null and context.table != null


func build(container: Container) -> void:
	var table: TableSession = ctx.table
	if table == null:
		return

	# Connected once, not on every rebuild: build() runs again whenever the
	# character changes, and a fresh connection each time would multiply the
	# handlers until one award applied a dozen times.
	if not table.changed.is_connected(_on_table_changed):
		table.changed.connect(_on_table_changed)
		table.ap_applied.connect(_on_ap_applied)
		table.perk_flaw_applied.connect(_on_perk_flaw_applied)
		table.damage_changed_by_table.connect(_on_damage_changed_by_table)
		table.durability_request_rejected.connect(_on_durability_request_rejected)
		table.fx_energy_changed_by_table.connect(_on_fx_energy_changed_by_table)
		table.fx_energy_request_rejected.connect(_on_fx_energy_request_rejected)
		table.scene_ended.connect(_on_scene_ended)
		table.trouble.connect(_on_trouble)
		table.round_changed.connect(_on_round_changed)
		table.action_check_wanted.connect(_on_action_check_wanted)
		table.attack_arrived.connect(_on_attack_arrived)
		table.check_arrived.connect(_on_check_arrived)

	_build_status(container, table)
	var roster := Widgets.section(container, "Characters at the table", ctx.palette)
	_roster_body = VBoxContainer.new()
	_roster_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	roster.add_child(_roster_body)
	_render_roster()
	var known_section := Widgets.section(container, "Known NPCs", ctx.palette)
	_known_npcs_body = VBoxContainer.new()
	_known_npcs_body.name = "KnownNpcsBody"
	_known_npcs_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_known_npcs_body.add_theme_constant_override("separation", Widgets.GAP_ROW)
	known_section.add_child(_known_npcs_body)
	_render_known_npcs()
	_build_called_checks(container, table)
	_build_combat(container, table)
	_build_chat(container, table)
	_build_feed(container, table)
	_build_leaving(container)


func _build_status(container: Container, table: TableSession) -> void:
	var section := Widgets.section(container, table.campaign_name if not table.campaign_name.is_empty() else "The table", ctx.palette)

	_status = Widgets.text(section, _status_text(table), ctx.palette, Widgets.FONT_BODY)
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.custom_minimum_size = Vector2(1, 0)

	_reconnect_btn = Button.new()
	_reconnect_btn.name = "ReconnectTableButton"
	_reconnect_btn.text = "Reconnect"
	_reconnect_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_reconnect_btn.custom_minimum_size = Vector2(0, 38)
	_reconnect_btn.clip_text = true
	_reconnect_btn.add_theme_stylebox_override("normal", Widgets.flat_style(ctx.palette.surface_soft, ctx.palette.accent, 6))
	_reconnect_btn.pressed.connect(_on_reconnect_pressed)
	section.add_child(_reconnect_btn)
	_update_status_view(table)

	# Which hero is committed. A player who joined with the wrong character
	# should be able to see that at a glance rather than discover it when the GM
	# reads out the wrong durability.
	var hero := ctx.doc.get_hero_name() if ctx.doc != null else ""
	Widgets.muted_text(
		section,
		"Playing %s at this table." % (hero if not hero.is_empty() else "an unnamed hero"),
		ctx.palette,
		Widgets.FONT_CAPTION
	)

	if not _last_award.is_empty():
		var note := Widgets.text(section, _last_award, ctx.palette, Widgets.FONT_DETAIL, ctx.palette.accent)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size = Vector2(1, 0)


func _status_text(table: TableSession) -> String:
	if table.is_connected_to_table():
		return "At the table."
	if table.is_reconnecting():
		return "Reconnecting to the GM... Your character is still yours to edit."
	return "Not connected. Your character is still yours to edit; nothing reaches the GM until you rejoin."


func _update_status_view(table: TableSession) -> void:
	if _status != null and is_instance_valid(_status):
		_status.text = _status_text(table)
		_status.add_theme_color_override(
			"font_color", ctx.palette.accent if table.is_connected_to_table() else ctx.palette.warning
		)
	if _reconnect_btn != null and is_instance_valid(_reconnect_btn):
		_reconnect_btn.visible = not table.is_connected_to_table() and table.can_reconnect()


func _on_reconnect_pressed() -> void:
	if ctx == null or ctx.table == null:
		return
	ctx.table.reconnect_now()
	_update_status_view(ctx.table)


## Checks requested by the GM.
func _build_called_checks(container: Container, table: TableSession) -> void:
	var section := Widgets.section(container, "Checks from GM", ctx.palette)
	_checks_body = VBoxContainer.new()
	_checks_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_checks_body.add_theme_constant_override("separation", Widgets.GAP_ROW)
	section.add_child(_checks_body)
	_render_called_checks(table)

	var init_btn := Button.new()
	init_btn.name = "InitiateCheckButton"
	init_btn.text = "Initiate a check..."
	init_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	init_btn.custom_minimum_size = Vector2(0, 38)
	init_btn.tooltip_text = "Ask the GM to set steps for a skill or ability feat check"
	init_btn.disabled = not ctx.can_roll()
	init_btn.pressed.connect(_on_initiate_check_pressed)
	section.add_child(init_btn)


func _render_called_checks(table: TableSession) -> void:
	if _checks_body == null or not is_instance_valid(_checks_body):
		return
	for child in _checks_body.get_children():
		child.hide()
		child.queue_free()

	if table == null or table.incoming_checks.is_empty():
		Widgets.muted_text(_checks_body, "No checks requested right now.", ctx.palette, Widgets.FONT_CAPTION)
		return

	for item in table.incoming_checks:
		var check: SkillCheck = item as SkillCheck
		if check == null:
			continue
		var card := PanelContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_stylebox_override("panel", Widgets.flat_style(ctx.palette.surface_soft, ctx.palette.accent, 6))
		_checks_body.add_child(card)

		var margin := MarginContainer.new()
		for side in ["left", "right", "top", "bottom"]:
			margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
		card.add_child(margin)

		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
		margin.add_child(col)

		var skill: Dictionary = (
			ctx.rules.resolve_check_skill(check.skill_id, check.fx_skill_name, check.skill_label, ctx.doc.raw())
			if (ctx.rules != null and ctx.doc != null)
			else {}
		)
		var score: Dictionary = ctx.rules.skill_score(ctx.doc.raw(), skill) if (ctx.doc != null and not skill.is_empty()) else {}
		var header_row := HBoxContainer.new()
		header_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		header_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
		col.add_child(header_row)

		var icon := TextureRect.new()
		icon.texture = preload("res://assets/dice-d20.svg")
		icon.custom_minimum_size = Vector2(20, 20)
		icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		icon.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		icon.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		icon.modulate = ctx.palette.accent
		header_row.add_child(icon)

		var title_text := check.skill_label if not check.skill_label.is_empty() else "Skill Check"
		var heading := Widgets.text(header_row, title_text, ctx.palette, Widgets.FONT_SUBHEADING, ctx.palette.accent)
		heading.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		heading.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		heading.custom_minimum_size = Vector2(1, 0)

		var step_desc := "Difficulty: %+d step" % check.gm_step
		if not check.reason.is_empty():
			step_desc += " (%s)" % check.reason
		var detail := Widgets.text(col, step_desc, ctx.palette, Widgets.FONT_DETAIL)
		detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		detail.custom_minimum_size = Vector2(1, 0)

		if not score.is_empty():
			var ordinary: int = AlternityNum.as_int(score.get("ordinary", 0))
			var gd: int = AlternityNum.as_int(score.get("good", 0))
			var am: int = AlternityNum.as_int(score.get("amazing", 0))
			var mod: int = AlternityNum.as_int(score.get("step", 0))
			var score_text := "Score: %d / %d / %d   (Your modifiers: %+d step)" % [ordinary, gd, am, mod]
			var score_label := Widgets.muted_text(col, score_text, ctx.palette, Widgets.FONT_CAPTION)
			score_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			score_label.custom_minimum_size = Vector2(1, 0)

		var actions := HBoxContainer.new()
		actions.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		actions.add_theme_constant_override("separation", Widgets.GAP_ROW)
		col.add_child(actions)

		var roll_btn := Button.new()
		roll_btn.text = "Roll Now"
		roll_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		roll_btn.custom_minimum_size = Vector2(0, 38)
		Widgets.apply_button_style(roll_btn, ctx.palette.surface, ctx.palette.accent, 6)
		roll_btn.pressed.connect(func(): _on_roll_called_check(check))
		actions.add_child(roll_btn)

		var dismiss_btn := Button.new()
		dismiss_btn.text = "Dismiss"
		dismiss_btn.custom_minimum_size = Vector2(80, 38)
		dismiss_btn.pressed.connect(func():
			table.dismiss_called_check(check)
			_render_called_checks(table))
		actions.add_child(dismiss_btn)


func _on_roll_called_check(check: SkillCheck) -> void:
	if ctx == null or ctx.checks == null or ctx.doc == null:
		return
	var skill: Dictionary = (
		ctx.rules.resolve_check_skill(check.skill_id, check.fx_skill_name, check.skill_label, ctx.doc.raw())
		if (ctx.rules != null and ctx.doc != null)
		else {}
	)
	var settled_flag := [false]
	var on_settled := func(_resolved: SkillCheck):
		if settled_flag[0]:
			return
		settled_flag[0] = true
		if is_instance_valid(self) and ctx != null and ctx.table != null:
			ctx.table.resolve_called_check(check)
			_render_called_checks(ctx.table)
	var rolled = await ctx.checks.run_called(check, ctx.doc, skill, on_settled)
	if not settled_flag[0] and rolled != null and is_instance_valid(self) and ctx != null and ctx.table != null:
		ctx.table.resolve_called_check(check)
	if is_instance_valid(self) and ctx != null and ctx.table != null:
		_render_called_checks(ctx.table)


func _on_initiate_check_pressed() -> void:
	if ctx == null or ctx.router == null or ctx.checks == null or ctx.doc == null:
		return
	var skill = await ctx.router.push(SKILL_PICK_ROUTE, {
		"palette": ctx.palette,
		"rules": ctx.rules,
		"character": ctx.doc.raw(),
		"include_fx": true,
		"title": "What do you want to roll?",
	})
	if not is_instance_valid(self) or typeof(skill) != TYPE_DICTIONARY or skill.is_empty():
		return
	await ctx.checks.run(ctx.doc, skill)
	if is_instance_valid(self):
		save_requested.emit()


## The fight, from this player's side.
##
## Read-only: the GM's device owns the round. What this adds beyond mirroring the
## board is the one thing only this player cares about -- which phases their roll
## bought them, and whether it is their turn now.
func _build_combat(container: Container, table: TableSession) -> void:
	var section := Widgets.section(container, "Combat", ctx.palette)
	_combat_section = section.get_parent().get_parent() as Control
	if _combat_section == null:
		_combat_section = section
	_combat_body = VBoxContainer.new()
	_combat_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_combat_body.add_theme_constant_override("separation", Widgets.GAP_ROW)
	section.add_child(_combat_body)
	_render_combat(table)


func combat_section_control() -> Control:
	return _combat_section if (_combat_section != null and is_instance_valid(_combat_section)) else null


func can_postpone_now() -> bool:
	if ctx == null or ctx.table == null or ctx.table.active_round == null:
		return false
	var fight: ActionRound = ctx.table.active_round
	if fight.state != ActionRound.STATE_ACTIVE:
		return false
	var mine: Dictionary = ctx.table.my_combatant()
	if mine.is_empty():
		return false
	return fight.status_in_phase(String(mine.get("id", "")), fight.phase()) == ActionRound.STATUS_WAITING


func can_dodge_now() -> bool:
	if ctx == null or ctx.table == null or ctx.table.active_round == null:
		return false
	if ctx.table.is_dodging():
		return false
	var mine: Dictionary = ctx.table.my_combatant()
	if mine.is_empty() or bool(mine.get("out", false)):
		return false
	return ctx.table.active_round.actions_remaining(String(mine.get("id", ""))) > 0


func trigger_postpone() -> bool:
	if not can_postpone_now():
		return false
	ctx.table.send_postpone(ctx.table.active_round.phase())
	_on_round_changed()
	return true


func trigger_dodge() -> void:
	await _on_dodge_pressed()


func trigger_initiate_check() -> void:
	await _on_initiate_check_pressed()


func _render_combat(table: TableSession) -> void:
	if _combat_body == null or not is_instance_valid(_combat_body):
		return
	for child in _combat_body.get_children():
		child.hide()
		child.queue_free()

	# First, because somebody is waiting on it and because an attack can arrive
	# when there is no round running at all -- an ambush is not a phase.
	_render_incoming(table)

	var fight: ActionRound = table.active_round
	if fight == null:
		if table.incoming_attacks.is_empty():
			Widgets.muted_text(_combat_body, "No fight running.", ctx.palette, Widgets.FONT_CAPTION)
		return

	var heading := Widgets.text(_combat_body, fight.describe(), ctx.palette, Widgets.FONT_SUBHEADING, ctx.palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	var mine: Dictionary = table.my_combatant()
	var controlled: Array = table.my_combatants()
	if controlled.is_empty():
		Widgets.muted_text(_combat_body, "You are not in this fight.", ctx.palette, Widgets.FONT_CAPTION)
		return

	var awaiting_mine: Array = table.controlled_awaiting_checks()
	if not awaiting_mine.is_empty():
		var prompt := Widgets.text(
			_combat_body,
			"The GM called for initiative. Roll action checks:",
			ctx.palette,
			Widgets.FONT_BODY
		)
		prompt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		prompt.custom_minimum_size = Vector2(1, 0)

		for entry in awaiting_mine:
			var cid := String(entry.get("id", ""))
			var is_comp := String(entry.get("kind", "")) == ActionRound.KIND_COMPANION
			var comp_id := String(entry.get("companion_id", ""))
			var roll := Button.new()
			if not is_comp:
				roll.name = "RollActionCheckButton"
				roll.text = "Roll action check"
			else:
				roll.text = "Roll action check — %s" % String(entry.get("name", "Companion"))
			roll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			roll.custom_minimum_size = Vector2(0, 40)
			roll.clip_text = true
			roll.add_theme_stylebox_override("normal", Widgets.flat_style(ctx.palette.surface_soft, ctx.palette.accent, 6))
			if not is_comp:
				roll.pressed.connect(_on_roll_action_check_pressed)
			else:
				roll.pressed.connect(func(): _on_roll_companion_action_check_pressed(cid, comp_id))
			_combat_body.add_child(roll)
		return

	if not mine.is_empty():
		if bool(mine.get("out", false)):
			var down := Widgets.text(
				_combat_body,
				"You are out of the fight: %s" % String(mine.get("out_reason", "down")),
				ctx.palette,
				Widgets.FONT_DETAIL,
				ctx.palette.warning
			)
			down.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			down.custom_minimum_size = Vector2(1, 0)
		else:
			# What the roll actually bought them. A player who cannot see which phases
			# they reached cannot tell a good action check from a bad one.
			_render_my_phases(fight, mine)

			var my_id := String(mine.get("id", ""))
			if fight.state == ActionRound.STATE_ACTIVE:
				var my_status := fight.status_in_phase(my_id, fight.phase())
				if fight.current_actor().get("id", "") == my_id:
					var turn := Widgets.text(_combat_body, "It is your turn to act now.", ctx.palette, Widgets.FONT_BODY, ctx.palette.accent)
					turn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					turn.custom_minimum_size = Vector2(1, 0)
					var guide_btn := Button.new()
					guide_btn.name = "CombatPlayTurnButton"
					guide_btn.text = "Play Turn — Choose Action"
					guide_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					guide_btn.custom_minimum_size = Vector2(0, 40)
					guide_btn.clip_text = true
					Widgets.apply_button_style(guide_btn, ctx.palette.surface_soft, ctx.palette.accent, 6)
					guide_btn.add_theme_color_override("font_color", ctx.palette.accent)
					guide_btn.pressed.connect(func(): turn_guide_requested.emit())
					_combat_body.add_child(guide_btn)
				elif my_status == ActionRound.STATUS_WAITING:
					var waiting := Widgets.text(_combat_body, "Waiting to act in %s phase." % fight.phase_name(), ctx.palette, Widgets.FONT_DETAIL)
					waiting.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					waiting.custom_minimum_size = Vector2(1, 0)
				elif my_status == ActionRound.STATUS_COMPLETED:
					var done := Widgets.muted_text(_combat_body, "Action completed in %s phase." % fight.phase_name(), ctx.palette, Widgets.FONT_CAPTION)
					done.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					done.custom_minimum_size = Vector2(1, 0)
				elif my_status == ActionRound.STATUS_POSTPONED:
					var post := Widgets.muted_text(_combat_body, "Action postponed in %s phase." % fight.phase_name(), ctx.palette, Widgets.FONT_CAPTION)
					post.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
					post.custom_minimum_size = Vector2(1, 0)

				if my_status == ActionRound.STATUS_WAITING:
					var postpone_btn := Button.new()
					postpone_btn.name = "PostponeActionButton"
					postpone_btn.text = "Postpone action"
					postpone_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
					postpone_btn.custom_minimum_size = Vector2(0, 38)
					postpone_btn.pressed.connect(func():
						table.send_postpone(fight.phase())
						_on_round_changed()
					)
					_combat_body.add_child(postpone_btn)
			elif table.acting_now():
				var turn := Widgets.text(_combat_body, "It is your turn now.", ctx.palette, Widgets.FONT_BODY, ctx.palette.accent)
				turn.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
				turn.custom_minimum_size = Vector2(1, 0)

			_render_dodge(table, fight, mine)

	# Companion combat controls for any player-owned companions in this fight
	for entry in controlled:
		if String(entry.get("kind", "")) != ActionRound.KIND_COMPANION:
			continue
		_render_companion_turn_card(fight, entry)


## Attacks waiting on this device, and the button that resolves one.
##
## The card says everything the GM already decided -- who, with what, how well it
## landed -- and nothing about what it will cost, because that is not known until
## this device rolls its own armor.
func _render_incoming(table: TableSession) -> void:
	for attack in table.incoming_attacks:
		var card := VBoxContainer.new()
		card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		card.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
		_combat_body.add_child(card)

		var line := Widgets.text(
			card, (attack as CombatAttack).describe(), ctx.palette, Widgets.FONT_BODY,
			ctx.palette.warning if (attack as CombatAttack).hits() else ctx.palette.muted
		)
		line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		line.custom_minimum_size = Vector2(1, 0)

		if not (attack as CombatAttack).hits():
			var shrug := _small_button("Dismiss", _on_dismiss_attack_pressed.bind(attack))
			card.add_child(shrug)
			continue

		# What they will be rolling, said before they roll it. Armor that absorbs
		# nothing is worth knowing about in advance.
		var layers: Array = ctx.rules.combat.armor_layers(ctx.doc.raw(), (attack as CombatAttack).impact_type)
		var names: Array = []
		for layer in layers:
			names.append("%s %s" % [String(layer.get("name", "Armor")), String(layer.get("notation", ""))])
		var armor := Widgets.muted_text(
			card,
			("Your armor: " + ", ".join(names)) if not names.is_empty() else "You have nothing to soak it with.",
			ctx.palette,
			Widgets.FONT_CAPTION
		)
		armor.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		armor.custom_minimum_size = Vector2(1, 0)

		var resolve := Button.new()
		resolve.name = "ResolveAttackButton"
		resolve.text = "Resolve it"
		resolve.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		resolve.custom_minimum_size = Vector2(0, 40)
		resolve.clip_text = true
		resolve.add_theme_stylebox_override("normal", Widgets.flat_style(ctx.palette.surface_soft, ctx.palette.accent, 6))
		resolve.pressed.connect(_on_resolve_attack_pressed.bind(attack))
		card.add_child(resolve)

		# A parry answers one attack rather than the round, so it is offered here
		# rather than on the phase board -- and only against something close
		# enough to turn aside.
		var parry_skill: Dictionary = _parry_skill()
		if (attack as CombatAttack).is_melee and _can_defend(attack) and not parry_skill.is_empty():
			var parry := Button.new()
			parry.name = "ParryButton"
			parry.text = "Parry with %s" % ctx.rules.skill_label(parry_skill)
			parry.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			parry.custom_minimum_size = Vector2(0, 36)
			parry.clip_text = true
			parry.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
			parry.pressed.connect(_on_parry_pressed.bind(attack))
			card.add_child(parry)

			var note := Widgets.muted_text(
				card,
				"A parry as good as the attack stops it outright. A worse one does nothing, and it costs an action either way.",
				ctx.palette,
				Widgets.FONT_CAPTION
			)
			note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
			note.custom_minimum_size = Vector2(1, 0)


func _small_button(label: String, handler: Callable) -> Button:
	var button := Button.new()
	button.text = label
	button.custom_minimum_size = Vector2(0, 34)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.clip_text = true
	button.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	button.pressed.connect(handler)
	return button


## An attack arrived while the player was looking at something else.
func _on_attack_arrived(_attack: CombatAttack) -> void:
	_on_round_changed()


## A miss still travelled here, so it still has to be cleared away.
func _on_dismiss_attack_pressed(attack: CombatAttack) -> void:
	if ctx == null or ctx.table == null:
		return
	ctx.table.apply_attack(attack, 0)
	ctx.table.report_attack(attack, 0, {})
	_on_round_changed()


## Whether this attack can be defended against at all.
##
## The GM decided it when they declared: somebody who never saw it coming, or who
## is pinned, or who is being hit from behind, is not turning anything aside.
func _can_defend(attack: CombatAttack) -> bool:
	if ctx == null or ctx.doc == null:
		return false
	var defence: Dictionary = ctx.rules.combat.target_defence(
		ctx.doc.raw(), attack.is_melee, attack.sees_attacker, attack.from_rear, attack.pinned
	)
	return bool(defence.get("can_parry", false))


## What this character parries with: the better of what they hold and their hands.
func _parry_skill() -> Dictionary:
	if ctx == null or ctx.doc == null or ctx.rules == null:
		return {}
	return ctx.rules.combat.parry_skill_for(ctx.doc.raw())


## Turn one attack aside, or fail to.
##
## The comparison is of degrees, not of numbers: a parry as good as the attack
## stops it completely, and a worse one does nothing at all. Either way the
## attack is answered here and then resolved normally -- a failed parry does not
## excuse the character from taking the hit.
func _on_parry_pressed(attack: CombatAttack) -> void:
	if ctx == null or ctx.table == null or ctx.checks == null or ctx.doc == null:
		return
	var skill: Dictionary = _parry_skill()
	if skill.is_empty():
		return

	var check := SkillCheck.call_for(ctx.rules.skill_label(skill), 0, "Parrying", AlternityNum.as_int(skill.get("id", -1), -1))
	var rolled = await ctx.checks.run_called(check, ctx.doc, skill)
	if not is_instance_valid(self) or rolled == null:
		return

	if not ctx.rules.combat.parry_blocks(attack.degree, (rolled as SkillCheck).degree()):
		# It got through. The attack still has to be resolved, so hand them
		# straight on to doing that rather than leaving the card looking answered.
		_on_trouble("The parry was not good enough -- the attack still lands.")
		await _on_resolve_attack_pressed(attack)
		return

	var outcome: Dictionary = ctx.table.apply_attack(attack, 0, true)
	ctx.table.report_attack(attack, 0, outcome, false, true)
	_on_round_changed()


## Resolve one attack, in the order the rules put it.
##
## Armor first, because absorption comes off the damage before anything else.
## Then the damage lands on this device's own sheet. Then, if it was an Amazing
## hit, the endurance check to stay standing -- rolled after the damage, because
## being hurt is part of what makes it hard to stay conscious.
func _on_resolve_attack_pressed(attack: CombatAttack) -> void:
	if ctx == null or ctx.table == null or ctx.checks == null or ctx.doc == null:
		return
	var res: Dictionary = await AttackResolutionRunner.resolve(
		attack, ctx.doc, ctx.table, ctx.rules, ctx.checks
	)
	if not is_instance_valid(self) or not bool(res.get("completed", false)):
		return
	_on_round_changed()
	save_requested.emit()


## The dodge, and what it costs.
##
## Offered only while they have an action to spend it on, and said out loud in
## the button's own caption: one dodge covers every attack for the rest of the
## round, it takes the action for this phase, and everything they do afterwards
## is one step worse. That is a real decision, and a button that only said
## "Dodge" would hide both halves of it.
func _render_dodge(table: TableSession, fight: ActionRound, mine: Dictionary) -> void:
	if table.is_dodging():
		var deg := fight.dodge_of(String(mine.get("id", "")))
		var step: int = 0
		if ctx.rules != null:
			step = ctx.rules.combat.dodge_step(deg)
		var msg := ""
		var col: Color = ctx.palette.accent
		match deg.to_lower():
			"amazing", "good", "ordinary":
				msg = "You are dodging (%s: +%d step to attacks against you). It covers every attack until the round ends." % [deg, step]
				col = ctx.palette.accent
			"critical failure":
				var later_penalty := 1
				if ctx.rules != null:
					later_penalty = ctx.rules.combat.DODGE_LATER_PENALTY
				msg = "Your dodge critically failed (%s: -2 steps bonus to attackers!). Later actions this round have +%d step." % [
					deg, later_penalty
				]
				col = ctx.palette.warning
			_:
				# Failure / Marginal
				var later_penalty := 1
				if ctx.rules != null:
					later_penalty = ctx.rules.combat.DODGE_LATER_PENALTY
				msg = "Your dodge failed (%s: +0 step defense). It provides no protection against attacks. Later actions this round have +%d step." % [
					deg, later_penalty
				]
				col = ctx.palette.muted
		var already := Widgets.text(_combat_body, msg, ctx.palette, Widgets.FONT_DETAIL, col)
		already.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		already.custom_minimum_size = Vector2(1, 0)
		return

	if AlternityNum.as_int(mine.get("actions", 0)) <= 0:
		Widgets.muted_text(
			_combat_body, "You have no actions left this round.", ctx.palette, Widgets.FONT_CAPTION
		)
		return

	var dodge := Button.new()
	dodge.name = "DodgeButton"
	dodge.text = "Dodge"
	dodge.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	dodge.custom_minimum_size = Vector2(0, 40)
	dodge.clip_text = true
	dodge.pressed.connect(_on_dodge_pressed)
	_combat_body.add_child(dodge)

	var cost := Widgets.muted_text(
		_combat_body,
		"Costs your action this phase and puts +%d step on everything after it. One dodge covers every attack for the rest of the round."
			% ctx.rules.combat.DODGE_LATER_PENALTY,
		ctx.palette,
		Widgets.FONT_CAPTION
	)
	cost.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	cost.custom_minimum_size = Vector2(1, 0)


func _on_dodge_pressed() -> void:
	if ctx == null or ctx.table == null or ctx.checks == null or ctx.doc == null:
		return
	var skill: Dictionary = ctx.rules.get_skill_by_id(SKILL_DODGE)
	if skill.is_empty():
		return
	var check := SkillCheck.call_for(ctx.rules.skill_label(skill), 0, "Dodging", SKILL_DODGE)
	var sent := [false]
	var commit := func(resolved: SkillCheck):
		if sent[0] or not is_instance_valid(self) or ctx == null or ctx.table == null:
			return
		sent[0] = true
		ctx.table.send_dodge(resolved)
		_on_round_changed()
	var rolled = await ctx.checks.run_called(check, ctx.doc, skill, commit)
	if not sent[0] and is_instance_valid(self) and rolled != null:
		commit.call(rolled)


## Which phases this player acts in.
##
## Their earned phase and every one after it, limited by how many actions they
## have -- the same rule the round enforces, said out loud so the number on the
## sheet means something.
func _render_my_phases(fight: ActionRound, mine: Dictionary) -> void:
	var earned := String(mine.get("degree", ""))
	if earned.is_empty():
		return
	var reached: Array = []
	for phase_id in ActionRound.PHASES:
		for entry in fight.acting_in(String(phase_id)):
			if String(entry.get("id", "")) == String(mine.get("id", "")):
				reached.append(String(ActionRound.PHASE_NAMES.get(phase_id, phase_id)))
				break

	var my_id := String(mine.get("id", ""))
	var rem := fight.actions_remaining(my_id)
	var opps := fight.opportunities_remaining(my_id)
	var text := "You rolled %s, so you act in: %s (%d action%s left · %d phase opportunit%s)" % [
		String(ActionRound.PHASE_NAMES.get(earned, earned)),
		", ".join(reached) if not reached.is_empty() else "nothing this round",
		rem, "" if rem == 1 else "s",
		opps, "y" if opps == 1 else "ies"
	]
	var line := Widgets.text(_combat_body, text, ctx.palette, Widgets.FONT_DETAIL)
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.custom_minimum_size = Vector2(1, 0)



func _on_round_changed() -> void:
	if ctx != null and ctx.table != null:
		_render_combat(ctx.table)


## The GM started a round and this device owes a check.
##
## Rolled from a button rather than thrown at the player: a tray opening by
## itself while they are reading their sheet is an ambush, not a prompt.
func _on_action_check_wanted() -> void:
	_on_round_changed()


func _on_roll_action_check_pressed() -> void:
	if ctx == null or ctx.table == null or ctx.checks == null:
		return
	var round_id := ctx.table.active_round.round_id if ctx.table.active_round != null else ""
	var sent := [false]
	var commit := func(resolved: SkillCheck):
		if sent[0] or not is_instance_valid(self) or ctx == null or ctx.table == null:
			return
		sent[0] = true
		ctx.table.send_action_check(resolved, round_id)
		_on_round_changed()
	var rolled = await ctx.checks.run_action_check(ctx.doc, commit)
	if not sent[0] and is_instance_valid(self) and rolled != null:
		commit.call(rolled)


func _on_roll_companion_action_check_pressed(combatant_id: String, companion_id: String) -> void:
	if ctx == null or ctx.table == null or ctx.checks == null or ctx.doc == null or ctx.rules == null:
		return
	var comp: Dictionary = ctx.rules.companions.find_companion(ctx.doc.raw(), companion_id)
	if comp.is_empty():
		return
	var round_id := ctx.table.active_round.round_id if ctx.table.active_round != null else ""
	var sent := [false]
	var commit := func(resolved: SkillCheck):
		if sent[0] or not is_instance_valid(self) or ctx == null or ctx.table == null:
			return
		sent[0] = true
		ctx.table.send_action_check(resolved, round_id, combatant_id)
		_on_round_changed()
	var rolled = await ctx.checks.run_companion_action_check(ctx.doc, comp.duplicate(true), commit)
	if not sent[0] and is_instance_valid(self) and rolled != null:
		commit.call(rolled)


func _render_companion_turn_card(fight: ActionRound, entry: Dictionary) -> void:
	if ctx == null or ctx.doc == null or ctx.rules == null:
		return
	var cid := String(entry.get("id", ""))
	var comp_id := String(entry.get("companion_id", ""))
	var cname := String(entry.get("name", "Companion"))
	var comp: Dictionary = ctx.rules.companions.find_companion(ctx.doc.raw(), comp_id)
	var is_active_turn: bool = fight.state == ActionRound.STATE_ACTIVE and String(fight.current_actor().get("id", "")) == cid

	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", Widgets.flat_style(ctx.palette.surface_soft, ctx.palette.accent if is_active_turn else ctx.palette.border, 6, true))
	_combat_body.add_child(card)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 8)
	card.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	vbox.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	margin.add_child(vbox)

	var status_str := "%s — %s" % [cname, "ACTING NOW!" if is_active_turn else ("Out" if bool(entry.get("out", false)) else ("Degree: %s" % String(entry.get("degree", "Waiting"))))]
	var lbl := Widgets.text(vbox, status_str, ctx.palette, Widgets.FONT_DETAIL, ctx.palette.accent if is_active_turn else ctx.palette.text)
	lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	lbl.custom_minimum_size = Vector2(1, 0)

	if not comp.is_empty() and not bool(entry.get("out", false)) and ctx.checks != null:
		var attacks: Array = comp.get("attacks", [])
		for i in attacks.size():
			var atk: Dictionary = attacks[i]
			var idx := i
			var btn := Button.new()
			btn.text = "Roll %s (%d/%d/%d • %s)" % [
				String(atk.get("name", "Attack")),
				AlternityNum.as_int(atk.get("ordinary", 0)),
				AlternityNum.as_int(atk.get("good", 0)),
				AlternityNum.as_int(atk.get("amazing", 0)),
				String(atk.get("damage", "")),
			]
			btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			btn.custom_minimum_size = Vector2(1, 36)
			btn.clip_text = true
			btn.pressed.connect(func(): ctx.checks.run_companion_attack(ctx.doc, comp.duplicate(true), idx))
			vbox.add_child(btn)


func _build_chat(container: Container, table: TableSession) -> void:
	var section := Widgets.section(container, "Say something", ctx.palette)

	_chat_field = LineEdit.new()
	_chat_field.name = "TableChatField"
	_chat_field.placeholder_text = "Message the table"
	_chat_field.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_chat_field.custom_minimum_size = Vector2(0, 40)
	_chat_field.text_submitted.connect(func(_text: String): _send(table))
	section.add_child(_chat_field)

	_private_toggle = Widgets.toggle_row(section, "Only the GM sees this", false, ctx.palette)

	var send := Button.new()
	send.name = "SendChatButton"
	send.text = "Send"
	send.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	send.custom_minimum_size = Vector2(0, 40)
	send.clip_text = true
	send.pressed.connect(func(): _send(table))
	section.add_child(send)


func _build_feed(container: Container, table: TableSession) -> void:
	var section := Widgets.section(container, "Table log", ctx.palette)
	_feed_empty = Widgets.muted_text(section, "Nothing has happened yet.", ctx.palette)

	_feed_list = VBoxContainer.new()
	_feed_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_feed_list.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	section.add_child(_feed_list)
	_render_feed(table)


func _build_leaving(container: Container) -> void:
	var leave := Button.new()
	leave.name = "LeaveTableButton"
	leave.text = "Leave the table"
	leave.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	leave.custom_minimum_size = Vector2(0, 40)
	leave.clip_text = true
	leave.pressed.connect(_on_leave_pressed)
	container.add_child(leave)


func _render_feed(table: TableSession) -> void:
	if _feed_list == null:
		return
	for child in _feed_list.get_children():
		child.hide()
		child.queue_free()

	var recent := table.recent()
	_feed_empty.visible = recent.is_empty()
	for event in recent:
		var has_dice: bool = String(event.get("kind", "")) in [CampaignSession.EVENT_ROLL, CampaignSession.EVENT_ATTACK]
		var line_host: Container = _feed_list
		if has_dice:
			var entry_row := HBoxContainer.new()
			entry_row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
			entry_row.add_theme_constant_override("separation", Widgets.GAP_ROW)
			_feed_list.add_child(entry_row)
			line_host = entry_row
		var row := Label.new()
		row.text = table.describe(event)
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		row.custom_minimum_size = Vector2(1, 0)
		row.add_theme_color_override("font_color", ctx.palette.text)
		row.add_theme_font_size_override("font_size", Widgets.FONT_DETAIL)
		line_host.add_child(row)
		if has_dice:
			var details := Widgets.flat_icon_button(
				preload("res://assets/dice-d20.svg"),
				ctx.palette,
				Vector2(30, 30),
				"View dice rolled",
				true,
				5
			)
			details.pressed.connect(func():
				ctx.router.push(preload("res://scenes/ui/routes/roll_detail_route.tscn"), {
					"palette": ctx.palette, "event": event, "summary": table.describe(event)}))
			line_host.add_child(details)


# --- Reacting --------------------------------------------------------------

func _on_table_changed() -> void:
	if ctx == null or ctx.table == null or _feed_list == null or not is_instance_valid(_feed_list):
		return
	# Only the parts that move. A full rebuild would take the cursor out of the
	# message box every time anybody at the table said anything.
	_render_feed(ctx.table)
	_render_roster()
	_render_known_npcs()
	_render_called_checks(ctx.table)
	_update_status_view(ctx.table)


func _render_known_npcs() -> void:
	if _known_npcs_body == null or not is_instance_valid(_known_npcs_body):
		return
	for child in _known_npcs_body.get_children():
		_known_npcs_body.remove_child(child)
		child.queue_free()
	if ctx == null or ctx.table == null or ctx.table.transport == null:
		return
	var known: Array = ctx.table.transport.known_npcs()
	if known.is_empty():
		var empty_lbl := Widgets.muted_text(
			_known_npcs_body,
			"No known NPCs shared by the GM yet.",
			ctx.palette,
			Widgets.FONT_CAPTION
		)
		empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		empty_lbl.custom_minimum_size = Vector2(1, 0)
		layout_changed.emit()
		return

	var grid := GridContainer.new()
	grid.columns = 2 if ctx.is_wide_layout else 1
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	grid.add_theme_constant_override("v_separation", Widgets.GAP_ROW)
	_known_npcs_body.add_child(grid)

	for entry in known:
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var npc_id := String(entry.get("npc_id", ""))
		var npc_name := String(entry.get("name", "NPC")).strip_edges()
		var portrait_b64 := String(entry.get("portrait", ""))
		var notes_text := String(entry.get("notes", "")).strip_edges()

		var panel := PanelContainer.new()
		panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		panel.add_theme_stylebox_override("panel", Widgets.flat_style(ctx.palette.surface_soft, ctx.palette.border, 8))
		grid.add_child(panel)

		var margin := MarginContainer.new()
		for side in ["left", "right", "top", "bottom"]:
			margin.add_theme_constant_override("margin_" + side, Widgets.GAP_ROW)
		panel.add_child(margin)

		var row := HBoxContainer.new()
		row.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_theme_constant_override("separation", Widgets.GAP_ROW)
		margin.add_child(row)

		PortraitView.add_to(row, portrait_b64, npc_name, ctx.palette, 44)

		var info_col := VBoxContainer.new()
		info_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info_col.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		info_col.add_theme_constant_override("separation", 2)
		row.add_child(info_col)

		var open_btn := Button.new()
		open_btn.name = "KnownNpcButton_" + npc_id
		open_btn.text = npc_name
		open_btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		open_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		open_btn.custom_minimum_size = Vector2(1, 36)
		open_btn.clip_text = true
		open_btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		open_btn.add_theme_color_override("font_color", ctx.palette.accent)
		Widgets.apply_button_style(open_btn, ctx.palette.surface, ctx.palette.border, 6)
		open_btn.pressed.connect(_open_known_npc.bind(entry.duplicate(true)))
		info_col.add_child(open_btn)

		var preview_text := notes_text.replace("\n", " ") if not notes_text.is_empty() else "Tap to view details"
		var preview := Label.new()
		preview.text = preview_text
		preview.autowrap_mode = TextServer.AUTOWRAP_OFF
		preview.clip_text = true
		preview.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		preview.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		preview.custom_minimum_size = Vector2(1, 0)
		preview.add_theme_color_override("font_color", ctx.palette.muted)
		preview.add_theme_font_size_override("font_size", Widgets.FONT_CAPTION)
		info_col.add_child(preview)
	layout_changed.emit()


func _open_known_npc(entry: Dictionary) -> void:
	if ctx == null or ctx.router == null:
		return
	await ctx.router.push(KNOWN_NPC_DETAIL_ROUTE, {
		"palette": ctx.palette,
		"name": String(entry.get("name", "NPC")),
		"portrait": String(entry.get("portrait", "")),
		"notes": String(entry.get("notes", "")),
	})


func _render_roster() -> void:
	if not is_instance_valid(_roster_body):
		return
	for child in _roster_body.get_children():
		_roster_body.remove_child(child)
		child.queue_free()
	if ctx == null or ctx.table == null or ctx.table.transport == null:
		return

	var my_id: String = ctx.table.transport.local_player_id()
	var can_cast_fx := not _ally_fx_entries().is_empty()
	var party: Array = []
	for seat in ctx.table.transport.table_seats():
		if typeof(seat) != TYPE_DICTIONARY or bool(seat.get("is_gm", false)) or bool(seat.get("is_npc", false)):
			continue
		var hero := String(seat.get("character_name", "")).strip_edges()
		if hero.is_empty():
			continue
		party.append(seat)

	if party.is_empty():
		Widgets.muted_text(_roster_body, "No characters at the table yet.", ctx.palette, Widgets.FONT_CAPTION)
		layout_changed.emit()
		return

	var party_grid := GridContainer.new()
	party_grid.columns = 2 if ctx.is_wide_layout else 1
	party_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	party_grid.add_theme_constant_override("h_separation", Widgets.GAP_ROW)
	party_grid.add_theme_constant_override("v_separation", Widgets.GAP_ROW)
	_roster_body.add_child(party_grid)
	for seat in party:
		_build_roster_member_card(party_grid, seat, can_cast_fx, my_id)

	layout_changed.emit()


func _build_roster_member_card(
	parent: Container,
	seat: Dictionary,
	can_cast_fx: bool,
	my_id: String
) -> void:
	var id := String(seat.get("player_id", ""))
	var hero := String(seat.get("character_name", "Character")).strip_edges()
	var player_name := String(seat.get("player_name", "")).strip_edges()
	var is_npc := bool(seat.get("is_npc", false))
	var is_me := not is_npc and id == my_id
	var connected := (ctx.table.is_connected_to_table() if (ctx != null and ctx.table != null) else false) if is_me else bool(seat.get("connected", true))
	var condition := String(seat.get("condition", ""))
	var injured := bool(seat.get("injured", false))
	var is_critical := condition in ["Dead", "Unconscious", "Dying"]
	var is_hurt := is_critical or condition.begins_with("Hurt")
	var active_fx = seat.get("active_fx", [])
	if typeof(active_fx) != TYPE_ARRAY:
		active_fx = []

	var border_color := ctx.palette.warning if is_critical else (ctx.palette.accent if (is_me or connected) else ctx.palette.border)
	var panel := PanelContainer.new()
	panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(ctx.palette.surface_soft, border_color, 8))
	parent.add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	margin.add_child(box)

	var top := HBoxContainer.new()
	top.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top.add_theme_constant_override("separation", Widgets.GAP_ROW)
	box.add_child(top)

	var portrait := PortraitView.add_to(
		top,
		String(seat.get("portrait", "")),
		hero,
		ctx.palette,
		40
	)
	portrait.name = "TableRosterPortrait"

	var names := VBoxContainer.new()
	names.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	names.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	names.add_theme_constant_override("separation", 0)
	top.add_child(names)

	var name_lbl := Label.new()
	name_lbl.text = "%s (You)" % hero if is_me else hero
	name_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	name_lbl.custom_minimum_size = Vector2(1, 0)
	name_lbl.add_theme_color_override("font_color", ctx.palette.accent if is_me else ctx.palette.text)
	name_lbl.add_theme_font_size_override("font_size", Widgets.FONT_SUBHEADING)
	names.add_child(name_lbl)

	var sub_parts: Array = []
	if is_npc:
		sub_parts.append("GM · Combatant")
	else:
		if not player_name.is_empty():
			sub_parts.append(player_name)
		var lvl := AlternityNum.as_int(seat.get("level", 0))
		var sp := String(seat.get("species_name", "")).strip_edges()
		var prof := String(seat.get("profession_name", "")).strip_edges()
		var detail_bits: Array = []
		if lvl > 0:
			detail_bits.append("Lv %d" % lvl)
		if not sp.is_empty():
			detail_bits.append(sp)
		if not prof.is_empty():
			detail_bits.append(prof)
		if not detail_bits.is_empty():
			sub_parts.append(" ".join(detail_bits))
	if not sub_parts.is_empty():
		Widgets.muted_text(names, " · ".join(sub_parts), ctx.palette, Widgets.FONT_CAPTION)

	var pills := HFlowContainer.new()
	pills.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pills.add_theme_constant_override("h_separation", 6)
	pills.add_theme_constant_override("v_separation", 4)
	if not is_npc:
		Widgets.pill(pills, "Online" if connected else "Offline", ctx.palette, ctx.palette.accent if connected else Color.TRANSPARENT)
		if not condition.is_empty():
			var cond_label := "Injured" if (condition == "Unhurt" and injured) else condition
			var cond_tone := ctx.palette.warning if is_hurt else (ctx.palette.text if injured else ctx.palette.accent)
			Widgets.pill(pills, cond_label, ctx.palette, cond_tone)
	for fx_name in active_fx:
		Widgets.pill(pills, String(fx_name), ctx.palette, ctx.palette.accent)
	if pills.get_child_count() > 0:
		box.add_child(pills)

	if not is_npc:
		var dur_val: Variant = seat.get("durability", {})
		if typeof(dur_val) == TYPE_DICTIONARY and not (dur_val as Dictionary).is_empty():
			var dur: Dictionary = dur_val
			var has_any_max := (
				AlternityNum.as_int(dur.get("max_stun", 0)) > 0
				or AlternityNum.as_int(dur.get("max_wound", 0)) > 0
				or AlternityNum.as_int(dur.get("max_mortal", 0)) > 0
				or AlternityNum.as_int(dur.get("max_fatigue", 0)) > 0
			)
			if has_any_max:
				var tracks := GridContainer.new()
				tracks.columns = 2
				tracks.size_flags_horizontal = Control.SIZE_EXPAND_FILL
				tracks.add_theme_constant_override("h_separation", Widgets.GAP_SECTION)
				tracks.add_theme_constant_override("v_separation", Widgets.GAP_TIGHT)
				box.add_child(tracks)
				for spec in [
					["Stun", "stun", false],
					["Wound", "wound", false],
					["Mortal", "mortal", true],
					["Fatigue", "fatigue", false],
				]:
					var label_text := String(spec[0])
					var key := String(spec[1])
					var always_warn_nonzero := bool(spec[2])
					var marked := AlternityNum.as_int(dur.get(key, 0))
					var maximum := AlternityNum.as_int(dur.get("max_" + key, 0))
					var temp_left := AlternityNum.as_int(dur.get("temp_" + key, 0))
					var suffix := " (+%d)" % temp_left if temp_left > 0 else ""
					var warn := (marked > 0) if always_warn_nonzero else (maximum > 0 and marked * 2 >= maximum)
					Widgets.mini_bar(tracks, label_text, marked, maximum, ctx.palette, warn, suffix)
		var fx_val: Variant = seat.get("fx_energy", {})
		if typeof(fx_val) == TYPE_DICTIONARY and not (fx_val as Dictionary).is_empty():
			var fx_info: Dictionary = fx_val
			var fx_spendable := AlternityNum.as_int(fx_info.get("spendable", 0))
			if fx_spendable > 0:
				var fx_used := AlternityNum.as_int(fx_info.get("used", 0))
				Widgets.mini_bar(box, "FX Energy", fx_used, fx_spendable, ctx.palette, fx_used >= fx_spendable)

	if can_cast_fx:
		var cast := _small_button("Cast on " + hero, _cast_on.bind(id))
		cast.name = "CastOn_" + id
		cast.disabled = not ctx.can_roll() or not ctx.table.is_connected_to_table()
		box.add_child(cast)


func _ally_fx_entries() -> Array:
	var entries: Array = []
	if ctx == null or ctx.rules == null or ctx.doc == null:
		return entries
	for power_name in ctx.rules.fx_specialty_skills_by_name:
		var power: Dictionary = ctx.rules.fx.get_specialty_skill(String(power_name))
		if String(power.get("name", "")) != String(power_name) or not FxEffects.can_target_ally(String(power_name)):
			continue
		if not ctx.rules.is_entry_available(ctx.doc.raw(), power):
			continue
		if FxEffects.target_limit(String(power_name), ctx.rules.fx.fx_skill_rank(ctx.doc.raw(), String(power_name))) <= 0:
			continue
		var score := ctx.rules.fx.fx_skill_score(ctx.doc.raw(), String(power_name))
		if not bool(score.get("usable", false)):
			continue
		entries.append({"id": power_name, "name": power_name, "summary": power.get("description", "")})
	return entries


func _cast_on(target_id: String) -> void:
	var entries := _ally_fx_entries()
	if entries.is_empty():
		return
	var choice = await ctx.router.push(preload("res://scenes/ui/routes/catalog_route.tscn"), {
		"palette": ctx.palette, "title": "Choose one power to cast", "entries": entries, "single_select": true,
		"budget_fn": func(_ids: Array): return "Choose one power. Its casting screen lets you select recipients."})
	if not is_instance_valid(self) or not choice is Array or choice.size() != 1:
		return
	await ctx.checks.run(ctx.doc, ctx.rules.fx.get_specialty_skill(String(choice[0])), target_id)
	if is_instance_valid(self):
		save_requested.emit()


func _on_check_arrived(_check: SkillCheck) -> void:
	if ctx != null and ctx.table != null:
		_render_called_checks(ctx.table)


func _on_ap_applied(amount: int, reason: String) -> void:
	_last_award = "The GM awarded you %d achievement point%s -- %s. Added to your hero." % [
		amount, "" if amount == 1 else "s", reason
	]
	# The character changed, so the sheet is rebuilding anyway; this only needs
	# to make sure the note is on screen when it does.
	refresh(true)


func _on_perk_flaw_applied(kind: String, option_name: String, reason: String) -> void:
	var kind_label := "perk" if kind == "perk" else "flaw"
	if reason.is_empty():
		_last_award = "The GM gave you the %s %s (GM-given). Added to your hero." % [kind_label, option_name]
	else:
		_last_award = "The GM gave you the %s %s -- %s (GM-given). Added to your hero." % [kind_label, option_name, reason]
	refresh(true)


func _on_damage_changed_by_table(source: String, summary: String) -> void:
	var detail := summary if not summary.is_empty() else "Durability updated"
	if source == "gm":
		_last_award = "The GM updated your durability: %s." % detail
	else:
		_last_award = "The GM approved your durability change: %s." % detail
	refresh(true)


func _on_durability_request_rejected(summary: String) -> void:
	_last_award = "The GM rejected your durability change." if summary.is_empty() else "The GM rejected your durability change (%s)." % summary
	refresh(true)


func _on_fx_energy_changed_by_table(source: String, summary: String) -> void:
	var detail := summary if not summary.is_empty() else "FX energy updated"
	if source == "gm":
		_last_award = "The GM updated your FX energy: %s." % detail
	else:
		_last_award = "The GM approved your FX energy change: %s." % detail
	refresh(true)


func _on_fx_energy_request_rejected(summary: String) -> void:
	_last_award = "The GM rejected your FX energy change." if summary.is_empty() else "The GM rejected your FX energy change (%s)." % summary
	refresh(true)


## The GM ended the scene and this hero's stun cleared.
##
## Worth saying out loud: a damage track emptying itself while somebody is
## looking at another tab is otherwise indistinguishable from a bug.
func _on_scene_ended(stun_cleared: int) -> void:
	_last_award = "The scene ended -- %d stun cleared. Anybody it knocked out is awake." % stun_cleared
	refresh(true)


func _on_trouble(message: String) -> void:
	if _status == null or not is_instance_valid(_status):
		return
	_status.text = message
	_status.add_theme_color_override("font_color", ctx.palette.warning)
	if _reconnect_btn != null and is_instance_valid(_reconnect_btn) and ctx != null and ctx.table != null:
		_reconnect_btn.visible = not ctx.table.is_connected_to_table() and ctx.table.can_reconnect()


func _send(table: TableSession) -> void:
	if _chat_field == null:
		return
	table.send_chat(_chat_field.text, _private_toggle.button_pressed)
	_chat_field.text = ""


func _on_leave_pressed() -> void:
	if ctx != null and ctx.table != null:
		# The shell owns what happens next -- it has to take the sheet down and
		# put the character list back -- so this only says the player asked.
		ctx.table.leave_requested.emit()


func _unhandled_input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if event.is_action_pressed(&"table_chat") and _chat_field != null:
		_chat_field.grab_focus()
		get_viewport().set_input_as_handled()
