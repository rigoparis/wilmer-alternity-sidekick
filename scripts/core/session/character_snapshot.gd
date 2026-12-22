class_name CharacterSnapshot
extends RefCounted
##
## The copy of a hero a player's device commits to a campaign.
##
## A player picks their character when they join, and that character is committed
## to the table: the GM can open its sheet and read anything on it. Earlier this
## carried only the numbers a GM asks for out loud -- durability, action check,
## last resorts -- on the theory that sending less was safer. It was the wrong
## trade. A GM who cannot see a player's skills cannot rule on a check involving
## them, and the numbers alone made the roster a wall of digits with no character
## behind it.
##
## Sending the whole sheet does not weaken the ownership rule, because ownership
## was never about what crossed the wire. It is about who writes:
##
##     the player's device   owns the character file and is its only writer
##     the GM's device       holds a copy, renders it, and never writes it back
##
## A snapshot is a fact about the past, taken when the character changed. Nothing
## on the GM's side can edit one, and nothing sends one back.
##

## Bumped when the stored shape changes.
##
## 2 carries the whole character. A version 1 snapshot held only derived numbers
## and cannot be opened as a sheet, so it is refused rather than shown half-empty.
const FORMAT_VERSION := 2


## Take a snapshot of a loaded character.
static func of_doc(doc: CharacterDoc) -> Dictionary:
	if doc == null:
		return {}
	var raw := doc.raw()
	var summary := doc.summary()
	var damage: Dictionary = raw.get("damage", {})
	var injured := (
		AlternityNum.as_int(damage.get("stun", 0)) > 0
		or AlternityNum.as_int(damage.get("wound", 0)) > 0
		or AlternityNum.as_int(damage.get("mortal", 0)) > 0
		or AlternityNum.as_int(damage.get("fatigue", 0)) > 0
	)
	var condition := "Unhurt"
	var species_name := ""
	var profession_name := ""
	if doc._rules != null:
		condition = String(doc._rules.combat.condition_of(raw))
		var species: Dictionary = doc._rules.get_species_by_id(AlternityNum.as_int(raw.get("species_id", 0)))
		var profession: Dictionary = doc._rules.get_profession_by_id(AlternityNum.as_int(raw.get("profession_id", 0)))
		species_name = String(species.get("name", ""))
		profession_name = String(profession.get("name", ""))
	var active_fx: Array = active_fx_names(raw)
	var durability_summary := durability_summary_of(raw, doc._rules)
	var fx_energy_summary := fx_energy_summary_of(raw, doc._rules)
	return {
		"format_version": FORMAT_VERSION,
		"hero_name": doc.get_hero_name(),
		"level": AlternityNum.as_int(summary.get("achievement_level", 1), 1),
		"species_name": species_name,
		"profession_name": profession_name,
		"condition": condition,
		"injured": injured,
		"active_fx": active_fx,
		"durability_summary": durability_summary,
		"fx_energy_summary": fx_energy_summary,
		# The whole character. Everything the GM's roster shows is derived from
		# this through the rules engine rather than shipped beside it, so the two
		# devices cannot disagree about a number. Use to_dict() so transient
		# memo keys like equipment._custom_items_by_id are stripped.
		"character": doc.to_dict(),
		"source_file": doc.source_file,
		"taken_at": int(Time.get_unix_time_from_system()),
	}


## Compact durability readout for party roster cards (current/max per track plus
## remaining temporary boxes). Never exposes raw skills, equipment, or sheet data.
static func durability_summary_of(raw: Dictionary, rules = null) -> Dictionary:
	if raw.is_empty():
		return {}
	var damage: Dictionary = raw.get("damage", {}) if typeof(raw.get("damage")) == TYPE_DICTIONARY else {}
	var temp_dur: Dictionary = raw.get("temporary_durability", {}) if typeof(raw.get("temporary_durability")) == TYPE_DICTIONARY else {}
	var dur: Dictionary = rules.durability(raw) if rules != null else {}
	return {
		"stun": AlternityNum.as_int(damage.get("stun", 0)),
		"max_stun": AlternityNum.as_int(dur.get("stun", 0)),
		"wound": AlternityNum.as_int(damage.get("wound", 0)),
		"max_wound": AlternityNum.as_int(dur.get("wound", 0)),
		"mortal": AlternityNum.as_int(damage.get("mortal", 0)),
		"max_mortal": AlternityNum.as_int(dur.get("mortal", 0)),
		"fatigue": AlternityNum.as_int(damage.get("fatigue", 0)),
		"max_fatigue": AlternityNum.as_int(dur.get("fatigue", 0)),
		"temp_stun": maxi(0, AlternityNum.as_int(temp_dur.get("max_stun", 0)) - AlternityNum.as_int(temp_dur.get("stun", 0))),
		"temp_wound": maxi(0, AlternityNum.as_int(temp_dur.get("max_wound", 0)) - AlternityNum.as_int(temp_dur.get("wound", 0))),
		"temp_mortal": maxi(0, AlternityNum.as_int(temp_dur.get("max_mortal", 0)) - AlternityNum.as_int(temp_dur.get("mortal", 0))),
		"temp_fatigue": maxi(0, AlternityNum.as_int(temp_dur.get("max_fatigue", 0)) - AlternityNum.as_int(temp_dur.get("fatigue", 0))),
	}


## Apply a settled durability update to a stored snapshot copy so the GM roster
## and public party view stay immediately consistent while the player's device
## absorbs the event into its authoritative character file.
static func with_updated_damage(
	snapshot: Dictionary,
	damage: Dictionary,
	temp_durability: Dictionary,
	rules = null
) -> Dictionary:
	if not is_usable(snapshot):
		return snapshot
	var updated := snapshot.duplicate(true)
	var character: Dictionary = updated.get("character", {})
	var clean_damage: Dictionary = {}
	var existing_damage: Dictionary = character.get("damage", {}) if typeof(character.get("damage")) == TYPE_DICTIONARY else {}
	for track in ["stun", "wound", "mortal", "fatigue"]:
		clean_damage[track] = maxi(0, AlternityNum.as_int(damage.get(track, existing_damage.get(track, 0))))
	character["damage"] = clean_damage
	if temp_durability.is_empty():
		character.erase("temporary_durability")
	else:
		character["temporary_durability"] = temp_durability.duplicate(true)
	if rules != null:
		rules.clamp_trackers(character)
		updated["condition"] = String(rules.combat.condition_of(character))
	else:
		var m := AlternityNum.as_int(character.get("damage", {}).get("mortal", 0))
		updated["condition"] = "Dying" if m > 0 else "Unhurt"
	var final_damage: Dictionary = character.get("damage", {})
	updated["injured"] = (
		AlternityNum.as_int(final_damage.get("stun", 0)) > 0
		or AlternityNum.as_int(final_damage.get("wound", 0)) > 0
		or AlternityNum.as_int(final_damage.get("mortal", 0)) > 0
		or AlternityNum.as_int(final_damage.get("fatigue", 0)) > 0
	)
	updated["active_fx"] = active_fx_names(character)
	updated["durability_summary"] = durability_summary_of(character, rules)
	updated["character"] = character
	updated["taken_at"] = int(Time.get_unix_time_from_system())
	return updated


## Compact FX energy readout for party roster cards and GM roster.
static func fx_energy_summary_of(raw: Dictionary, rules = null) -> Dictionary:
	if raw.is_empty() or rules == null or rules.fx == null:
		return {}
	if not rules.fx.is_fx_active(raw):
		return {}
	var pool: Dictionary = rules.fx.fx_energy(raw.duplicate(true))
	var spendable := AlternityNum.as_int(pool.get("spendable", 0))
	if spendable <= 0:
		return {}
	return {
		"used": AlternityNum.as_int(pool.get("used", 0)),
		"spendable": spendable,
		"max": AlternityNum.as_int(pool.get("max", spendable)),
		"reserved": AlternityNum.as_int(pool.get("reserved", 0)),
	}


## Apply a settled FX energy update to a stored snapshot copy.
static func with_updated_fx_energy(snapshot: Dictionary, energy_used: int, rules = null) -> Dictionary:
	if not is_usable(snapshot):
		return snapshot
	var updated := snapshot.duplicate(true)
	var character: Dictionary = updated.get("character", {})
	if rules != null and rules.fx != null:
		rules.fx.set_energy_used(character, energy_used)
	else:
		var fx_data: Dictionary = character.get("fx", {}) if typeof(character.get("fx")) == TYPE_DICTIONARY else {}
		fx_data["energy_used"] = maxi(0, energy_used)
		character["fx"] = fx_data
	updated["fx_energy_summary"] = fx_energy_summary_of(character, rules)
	updated["character"] = character
	updated["taken_at"] = int(Time.get_unix_time_from_system())
	return updated


## Visible active FX/buff names on a character (e.g. Fortitude).
static func active_fx_names(character: Dictionary) -> Array:
	var names: Array = []
	var effects = character.get("active_fx_effects", {})
	if typeof(effects) == TYPE_DICTIONARY:
		for key in effects.keys():
			var text := String(key).strip_edges()
			if not text.is_empty() and not names.has(text):
				names.append(text)
	var temp_dur = character.get("temporary_durability", {})
	if typeof(temp_dur) == TYPE_DICTIONARY and not temp_dur.is_empty():
		var has_temp := (
			AlternityNum.as_int(temp_dur.get("max_stun", 0)) > 0
			or AlternityNum.as_int(temp_dur.get("max_wound", 0)) > 0
			or AlternityNum.as_int(temp_dur.get("max_mortal", 0)) > 0
			or AlternityNum.as_int(temp_dur.get("max_fatigue", 0)) > 0
		)
		if has_temp:
			var src := String(temp_dur.get("source", "Temporary durability")).strip_edges()
			if src.is_empty():
				src = "Temporary durability"
			if not names.has(src):
				names.append(src)
	names.sort()
	return names


## Whether a received snapshot is worth showing.
##
## Checked rather than trusted: it arrives from another device. A version this
## build does not know is refused outright, because showing a partly understood
## character is worse than showing none -- the missing halves would read as
## zeroes, which look exactly like a real hero with nothing on their sheet.
static func is_usable(snapshot: Dictionary) -> bool:
	if snapshot.is_empty():
		return false
	if AlternityNum.as_int(snapshot.get("format_version", 0)) != FORMAT_VERSION:
		return false
	return typeof(snapshot.get("character")) == TYPE_DICTIONARY


## The committed character, or {} if there is not a usable one.
##
## Duplicated on the way out. The GM's copy is read-only by rule, and handing out
## the stored dictionary would make that rule depend on every caller remembering
## it.
static func character_of(snapshot: Dictionary) -> Dictionary:
	if not is_usable(snapshot):
		return {}
	return (snapshot.get("character") as Dictionary).duplicate(true)


## Open the committed character as a document the sheet can render.
##
## Deliberately not given a `source_file`: a document with one could be saved,
## and the GM's copy must never be written to disk on the GM's device.
static func doc_of(snapshot: Dictionary, rules) -> CharacterDoc:
	var character := character_of(snapshot)
	if character.is_empty() or rules == null:
		return null
	return CharacterDoc.from_dict(rules, character)


static func hero_name_of(snapshot: Dictionary) -> String:
	return String(snapshot.get("hero_name", ""))


## How long ago a snapshot was taken, in seconds, or -1 when it does not say.
##
## Negative clock skew between two devices is clamped away: "taken -4 seconds
## ago" helps nobody.
static func age_seconds(snapshot: Dictionary) -> int:
	var taken := AlternityNum.as_int(snapshot.get("taken_at", 0))
	if taken <= 0:
		return -1
	return maxi(0, int(Time.get_unix_time_from_system()) - taken)


## "just now", "4 minutes ago", or "at some point".
static func freshness(snapshot: Dictionary) -> String:
	var age := age_seconds(snapshot)
	if age < 0:
		return "at some point"
	if age < 60:
		return "just now"
	if age < 3600:
		var minutes := int(age / 60.0)
		return "1 minute ago" if minutes == 1 else "%d minutes ago" % minutes
	var hours := int(age / 3600.0)
	return "1 hour ago" if hours == 1 else "%d hours ago" % hours
