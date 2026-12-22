class_name TableEventFormatter
extends RefCounted
##
## Single source of truth for turning a CampaignSession event Dictionary into a
## readable log line, for both the player feed and the GM feed.
##
## Keeping both views here prevents the two feeds from drifting when a new event
## kind is added (e.g. EVENT_ATTACK or EVENT_BUFF).
##


static func format_player(event: Dictionary, actor_name: String, target_name: String, is_mine: bool) -> String:
	var payload: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
	match String(event.get("kind", "")):
		CampaignSession.EVENT_ROLL:
			return _format_roll(actor_name, payload)
		CampaignSession.EVENT_CHAT:
			var private_line := not String(payload.get("to", "")).is_empty()
			return "%s%s: %s" % [actor_name, " (private)" if private_line else "", String(payload.get("text", ""))]
		CampaignSession.EVENT_AP_AWARD:
			if not is_mine:
				return "%s was awarded achievement points" % actor_name
			return "%s was awarded %d AP -- %s" % [
				actor_name,
				AlternityNum.as_int(payload.get("amount", 0)),
				String(payload.get("reason", "")),
			]
		CampaignSession.EVENT_AP_SET:
			return "%s's achievement points were set to %d" % [actor_name, AlternityNum.as_int(payload.get("new_ap", 0))]
		CampaignSession.EVENT_SCENE_END:
			return "The scene ended -- your stun clears"
		CampaignSession.EVENT_ATTACK:
			return CombatAttack.from_dict(payload).describe()
		CampaignSession.EVENT_CHECK:
			return "The GM asked %s for %s" % [String(payload.get("target_name", "Everyone")), SkillCheck.from_dict(payload).describe()]
		CampaignSession.EVENT_JOIN:
			return "%s joined" % actor_name
		CampaignSession.EVENT_NOTE:
			return String(payload.get("text", ""))
		CampaignSession.EVENT_BUFF:
			var skill := String(payload.get("skill_name", "a spell"))
			var degree := String(payload.get("degree", ""))
			return "%s cast %s on %s (%s)!" % [actor_name, skill, target_name, degree]
		CampaignSession.EVENT_PERK_FLAW_GRANT:
			var kind_label := "perk" if String(payload.get("kind", "")) == "perk" else "flaw"
			var opt_name := String(payload.get("option_name", payload.get("option_id", "a trait")))
			var reason := String(payload.get("reason", "")).strip_edges()
			if reason.is_empty():
				return "%s received the %s %s (GM-given)" % [actor_name, kind_label, opt_name]
			return "%s received the %s %s (GM-given -- %s)" % [actor_name, kind_label, opt_name, reason]
		CampaignSession.EVENT_DAMAGE_CHANGE:
			var summary := String(payload.get("summary", "durability updated")).strip_edges()
			if String(payload.get("source", "")) == "gm":
				return "GM updated %s's durability: %s" % [actor_name, summary]
			return "%s updated durability: %s" % [actor_name, summary]
		CampaignSession.EVENT_FX_ENERGY_CHANGE:
			var fx_summary := String(payload.get("summary", "FX energy updated")).strip_edges()
			if String(payload.get("source", "")) == "gm":
				return "GM updated %s's FX energy: %s" % [actor_name, fx_summary]
			return "%s updated FX energy: %s" % [actor_name, fx_summary]
	return String(event.get("kind", ""))


static func format_gm(event: Dictionary, actor_name: String, resolve_name: Callable) -> String:
	var kind := String(event.get("kind", ""))
	var payload: Dictionary = event.get("payload", {}) if typeof(event.get("payload")) == TYPE_DICTIONARY else {}
	var stamp := format_time(AlternityNum.as_int(event.get("at", 0)))

	match kind:
		CampaignSession.EVENT_ROLL:
			return "%s  %s" % [stamp, _format_roll(actor_name, payload)]
		CampaignSession.EVENT_CHAT:
			var to := String(payload.get("to", ""))
			var prefix := "%s  %s" % [stamp, actor_name]
			if not to.is_empty():
				prefix += " (private to %s)" % String(resolve_name.call(to))
			return "%s: %s" % [prefix, String(payload.get("text", ""))]
		CampaignSession.EVENT_AP_AWARD:
			return "%s  %s awarded %d AP (%s) -- now %d" % [
				stamp, actor_name,
				AlternityNum.as_int(payload.get("amount", 0)),
				String(payload.get("reason", "")),
				AlternityNum.as_int(payload.get("new_ap", 0)),
			]
		CampaignSession.EVENT_AP_SET:
			return "%s  %s AP set to %d (was %d)" % [
				stamp, actor_name,
				AlternityNum.as_int(payload.get("new_ap", 0)),
				AlternityNum.as_int(payload.get("previous_ap", 0)),
			]
		CampaignSession.EVENT_SCENE_END:
			return "%s  the scene ended -- stun cleared" % stamp
		CampaignSession.EVENT_ATTACK:
			return "%s  %s" % [stamp, CombatAttack.from_dict(payload).describe()]
		CampaignSession.EVENT_CHECK:
			return "%s  the GM asked %s for %s" % [stamp, String(payload.get("target_name", "Everyone")), SkillCheck.from_dict(payload).describe()]
		CampaignSession.EVENT_JOIN:
			return "%s  %s joined" % [stamp, actor_name]
		CampaignSession.EVENT_NOTE:
			return "%s  note: %s" % [stamp, String(payload.get("text", ""))]
		CampaignSession.EVENT_BUFF:
			var explicit_target := String(payload.get("target_name", "")).strip_edges()
			var target_name := explicit_target if not explicit_target.is_empty() else String(resolve_name.call(String(payload.get("target_player_id", ""))))
			var skill := String(payload.get("skill_name", "a spell"))
			var degree := String(payload.get("degree", ""))
			return "%s  %s cast %s on %s (%s)!" % [stamp, actor_name, skill, target_name, degree]
		CampaignSession.EVENT_PERK_FLAW_GRANT:
			var kind_label := "perk" if String(payload.get("kind", "")) == "perk" else "flaw"
			var opt_name := String(payload.get("option_name", payload.get("option_id", "a trait")))
			var reason := String(payload.get("reason", "")).strip_edges()
			if reason.is_empty():
				return "%s  %s given %s: %s (GM-given)" % [stamp, actor_name, kind_label, opt_name]
			return "%s  %s given %s: %s (GM-given -- %s)" % [stamp, actor_name, kind_label, opt_name, reason]
		CampaignSession.EVENT_DAMAGE_CHANGE:
			var summary := String(payload.get("summary", "durability updated")).strip_edges()
			if String(payload.get("source", "")) == "gm":
				return "%s  GM updated %s's durability: %s" % [stamp, actor_name, summary]
			return "%s  %s updated durability: %s (approved)" % [stamp, actor_name, summary]
		CampaignSession.EVENT_FX_ENERGY_CHANGE:
			var fx_summary := String(payload.get("summary", "FX energy updated")).strip_edges()
			if String(payload.get("source", "")) == "gm":
				return "%s  GM updated %s's FX energy: %s" % [stamp, actor_name, fx_summary]
			return "%s  %s updated FX energy: %s (approved)" % [stamp, actor_name, fx_summary]
	return "%s  %s: %s" % [stamp, kind, actor_name]


static func format_time(unix: int) -> String:
	if unix <= 0:
		return "--:--"
	var t := Time.get_datetime_dict_from_unix_time(unix)
	return "%02d:%02d" % [t["hour"], t["minute"]]


static func _format_roll(who: String, payload: Dictionary) -> String:
	var check_data = payload.get("check", {})
	if typeof(check_data) == TYPE_DICTIONARY and not check_data.is_empty():
		var check := SkillCheck.from_dict(check_data)
		var degree := check.degree()
		if not degree.is_empty():
			return "%s rolled %s: %s" % [who, check.describe(), degree]
	var label := String(payload.get("label", ""))
	var what := label if not label.is_empty() else String(payload.get("notation", ""))
	return "%s rolled %s: %d" % [who, what, AlternityNum.as_int(payload.get("total", 0))]
