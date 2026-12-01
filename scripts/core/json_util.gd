class_name JsonUtil
extends RefCounted
##
## Safe JSON parsing helpers.
##
## Uses JSON.new().parse() rather than JSON.parse_string(): the latter pushes an
## engine error on malformed input, whereas a bad paste, truncated log line, or
## corrupt packet is an ordinary condition for callers to handle cleanly.
##


static func parse(text: String) -> Variant:
	var json := JSON.new()
	if json.parse(text) != OK:
		return null
	return json.get_data()


static func read_file(path: String) -> Variant:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null:
		return null
	var text := file.get_as_text()
	file.close()
	return parse(text)
