extends RouteScene
##
## Guided action picker for a player's active turn in combat.
##
## Opened from the "Play Turn" banner (when already on the Table tab) or from the
## Combat card so the player is guided straight into taking their action instead
## of staring at a no-op button.
##

var _palette: ThemePalette
var _round_number: int = 1
var _phase_name: String = ""
var _actions_remaining: int = 0
var _opportunities_remaining: int = 0
var _has_weapons: bool = true
var _has_fx: bool = false
var _can_dodge: bool = false
var _is_dodging: bool = false
var _can_postpone: bool = false


func title() -> String:
	return "Your Turn"


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	_round_number = AlternityNum.as_int(props.get("round_number", 1), 1)
	_phase_name = String(props.get("phase_name", ""))
	_actions_remaining = AlternityNum.as_int(props.get("actions_remaining", 0), 0)
	_opportunities_remaining = AlternityNum.as_int(props.get("opportunities_remaining", 0), 0)
	_has_weapons = bool(props.get("has_weapons", true))
	_has_fx = bool(props.get("has_fx", false))
	_can_dodge = bool(props.get("can_dodge", false))
	_is_dodging = bool(props.get("is_dodging", false))
	_can_postpone = bool(props.get("can_postpone", false))
	_build()


func _build() -> void:
	for child in get_children():
		child.queue_free()

	var frame := PanelContainer.new()
	frame.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	frame.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.border, 10, true))
	add_child(frame)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
	frame.add_child(margin)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", Widgets.GAP_SECTION)
	margin.add_child(root)

	var heading := Widgets.text(root, "Play Your Turn", _palette, Widgets.FONT_SECTION_TITLE, _palette.accent)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	root.add_child(scroll)

	var body := VBoxContainer.new()
	body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override("separation", Widgets.GAP_ROW)
	scroll.add_child(body)

	# Active round / phase summary card
	var phase_card := PanelContainer.new()
	phase_card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	phase_card.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6, true))
	body.add_child(phase_card)

	var phase_margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		phase_margin.add_theme_constant_override("margin_" + side, Widgets.PAD_PANEL)
	phase_card.add_child(phase_margin)

	var phase_col := VBoxContainer.new()
	phase_col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	phase_col.add_theme_constant_override("separation", Widgets.GAP_TIGHT)
	phase_margin.add_child(phase_col)

	var phase_line := "Round %d · %s Phase" % [_round_number, _phase_name if not _phase_name.is_empty() else "Active"]
	var phase_lbl := Widgets.text(phase_col, phase_line, _palette, Widgets.FONT_SUBHEADING, _palette.accent)
	phase_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	phase_lbl.custom_minimum_size = Vector2(1, 0)

	var budget_line := "%d action%s left this round · %d phase opportunit%s remaining" % [
		_actions_remaining, "" if _actions_remaining == 1 else "s",
		_opportunities_remaining, "y" if _opportunities_remaining == 1 else "ies",
	]
	var budget_lbl := Widgets.muted_text(phase_col, budget_line, _palette, Widgets.FONT_CAPTION)
	budget_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	budget_lbl.custom_minimum_size = Vector2(1, 0)

	var prompt := Widgets.text(body, "Choose an action for this phase:", _palette, Widgets.FONT_DETAIL)
	prompt.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	prompt.custom_minimum_size = Vector2(1, 0)

	if _has_weapons:
		_add_action_button(
			body,
			"TurnActionAttack",
			"Attack with a weapon",
			"Jump to your Attack Forms on Summary to roll a weapon attack.",
			"attack",
			true
		)

	_add_action_button(
		body,
		"TurnActionThrow",
		"Throw weapon or object (Athletics - Throw)",
		"Select a thrown weapon, grenade, or improvised object and resolve STR range.",
		"throw",
		not _has_weapons
	)

	if _has_fx:
		_add_action_button(
			body,
			"TurnActionFx",
			"Use an FX power",
			"Open your FX tab to cast or activate a power.",
			"fx",
			false
		)

	_add_action_button(
		body,
		"TurnActionCheck",
		"Roll a Skill or Ability check",
		"Pick any skill, ability feat, or FX skill to roll with the GM.",
		"skill_check",
		false
	)

	if _can_dodge:
		_add_action_button(
			body,
			"TurnActionDodge",
			"Dodge",
			"Costs this phase's action; protects against every attack this round (+1 step to later actions).",
			"dodge",
			false
		)
	elif _is_dodging:
		var dodging_note := Widgets.muted_text(
			body,
			"You are already dodging for the rest of this round.",
			_palette,
			Widgets.FONT_CAPTION
		)
		dodging_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		dodging_note.custom_minimum_size = Vector2(1, 0)

	if _can_postpone:
		_add_action_button(
			body,
			"TurnActionPostpone",
			"Postpone action",
			"Hold your action for a later phase this round without spending your budget.",
			"postpone",
			false
		)

	var close_btn := Button.new()
	close_btn.name = "TurnGuideCloseButton"
	close_btn.text = "Keep browsing sheet"
	close_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	close_btn.custom_minimum_size = Vector2(0, 40)
	Widgets.apply_button_style(close_btn, _palette.surface_soft, _palette.border, 6)
	close_btn.pressed.connect(func(): close(null))
	root.add_child(close_btn)


func _add_action_button(
	parent: Container,
	node_name: String,
	label: String,
	caption: String,
	action_id: String,
	accented: bool
) -> void:
	var col := VBoxContainer.new()
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	col.add_theme_constant_override("separation", 3)
	parent.add_child(col)

	var btn := Button.new()
	btn.name = node_name
	btn.text = label
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.custom_minimum_size = Vector2(0, 40)
	btn.clip_text = true
	btn.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	Widgets.apply_button_style(
		btn,
		_palette.surface_soft if accented else _palette.surface,
		_palette.accent if accented else _palette.border,
		6
	)
	if accented:
		btn.add_theme_color_override("font_color", _palette.accent)
	btn.pressed.connect(func(): close({"action": action_id}))
	col.add_child(btn)

	if not caption.is_empty():
		var note := Widgets.muted_text(col, caption, _palette, Widgets.FONT_CAPTION)
		note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		note.custom_minimum_size = Vector2(1, 0)
