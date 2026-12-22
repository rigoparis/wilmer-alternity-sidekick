extends RouteScene
##
## Necromancy Critical Failure backfire flaw selection (Beyond Science p. 31).
## Shown after a caster fails the forced Personality feat check on a Critical
## Failure (or attempts to overfill an already-full Life Battery).
##

const FLAW_OPTIONS := [
	{"id": "poor_looks", "label": "Poor Looks", "desc": "+1 step penalty to Personality checks when appearance hurts an encounter (stacks)."},
	{"id": "obsessed", "label": "Obsessed", "desc": "Distracted by an obsession (+1/+2/+3 step penalty to unrelated actions; stacks)."},
	{"id": "phobia", "label": "Phobia", "desc": "Broad irrational fear (+1/+2 step penalty or freeze/flee while triggered; stacks)."},
]

var _palette: ThemePalette


func preferred_presentation() -> int:
	return UiRouter.Presentation.DIALOG


func title() -> String:
	return "Necromancy Backfire"


func configure(props: Dictionary) -> void:
	_palette = props.get("palette", ThemePalette.new())
	var stacks: Dictionary = props.get("stacks", {}) if typeof(props.get("stacks")) == TYPE_DICTIONARY else {}
	var reason := String(props.get("reason", "Personality feat check failed after a Necromancy Critical Failure. Choose or randomly roll one flaw (Beyond Science, p. 31):")).strip_edges()

	var panel := PanelContainer.new()
	panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	panel.add_theme_stylebox_override("panel", Widgets.flat_style(_palette.surface, _palette.warning, 8, true))
	add_child(panel)

	var margin := MarginContainer.new()
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 16)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", Widgets.GAP_ROW)
	margin.add_child(box)

	var heading := Widgets.text(box, title(), _palette, Widgets.FONT_SECTION_TITLE, _palette.warning)
	heading.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	heading.custom_minimum_size = Vector2(1, 0)

	var msg := Widgets.muted_text(box, reason, _palette, Widgets.FONT_CAPTION)
	msg.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	msg.custom_minimum_size = Vector2(1, 0)

	for opt in FLAW_OPTIONS:
		var fid := String(opt["id"])
		var cur_stacks := AlternityNum.as_int(stacks.get(fid, 0))
		var stack_note := " (currently ×%d)" % cur_stacks if cur_stacks > 0 else ""
		var btn := Button.new()
		btn.text = "%s%s" % [String(opt["label"]), stack_note]
		btn.tooltip_text = String(opt["desc"])
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.custom_minimum_size = Vector2(1, 42)
		btn.clip_text = true
		btn.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.border, 6))
		btn.pressed.connect(func(): close({"flaw_id": fid, "random": false}))
		box.add_child(btn)

		var desc_lbl := Widgets.muted_text(box, String(opt["desc"]), _palette, Widgets.FONT_CAPTION)
		desc_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc_lbl.custom_minimum_size = Vector2(1, 0)

	var rand_btn := Button.new()
	rand_btn.name = "RandomBackfireButton"
	rand_btn.text = "Roll randomly (1d3)"
	rand_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	rand_btn.custom_minimum_size = Vector2(1, 44)
	rand_btn.add_theme_stylebox_override("normal", Widgets.flat_style(_palette.surface_soft, _palette.accent, 6))
	rand_btn.pressed.connect(func():
		var pick: Dictionary = FLAW_OPTIONS[randi() % FLAW_OPTIONS.size()]
		close({"flaw_id": String(pick["id"]), "random": true}))
	box.add_child(rand_btn)

	var skip := Button.new()
	skip.text = "GM will handle manually"
	skip.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	skip.custom_minimum_size = Vector2(1, 38)
	skip.pressed.connect(func(): close(null))
	box.add_child(skip)
