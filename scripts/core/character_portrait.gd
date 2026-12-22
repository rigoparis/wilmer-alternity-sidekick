class_name CharacterPortrait
extends RefCounted
## Small self-contained JPEGs travel with saves; no device-local paths on the wire.
const EDGE := 256
const MAX_ENCODED := 100000
const MAX_FILE_BYTES := 20000000
const SUPPORTED_EXTENSIONS := [
	"png", "jpg", "jpeg", "jfif", "jpe", "webp", "bmp", "tga", "svg", "ktx", "dds", "hdr", "exr",
]
const FILE_DIALOG_FILTERS := [
	"*.png,*.jpg,*.jpeg,*.jfif,*.jpe,*.webp,*.bmp,*.tga,*.svg,*.ktx,*.dds,*.hdr,*.exr ; Portrait images",
	"* ; All files",
]
const SUPPORTED_LABEL := "PNG, JPEG, WebP, BMP, TGA, SVG, KTX, DDS, HDR or EXR"

static func import_file(path: String) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if file == null or file.get_length() > MAX_FILE_BYTES:
		return {"error": "Choose an image (%s) smaller than 20 MB." % SUPPORTED_LABEL}
	var bytes := file.get_buffer(file.get_length())
	if bytes.is_empty():
		return {"error": "That image file is empty."}
	var img := _load_image_from_bytes(bytes, path.get_extension().to_lower())
	if img == null or img.is_empty():
		# Fallback to Godot's file loader (handles formats like HDR/EXR or platform loaders).
		var direct := Image.new()
		if direct.load(path) == OK and not direct.is_empty():
			img = direct
	if img == null or img.is_empty():
		return {"error": "That image could not be opened. Supported formats: %s." % SUPPORTED_LABEL}
	return {"portrait": encode(img)}


static func _load_image_from_bytes(bytes: PackedByteArray, ext: String) -> Image:
	var order: Array[String] = []
	var detected := _detect_format(bytes)
	if not detected.is_empty():
		order.append(detected)
	var by_ext := _format_for_extension(ext)
	if not by_ext.is_empty() and not order.has(by_ext):
		order.append(by_ext)
	for candidate in ["png", "jpg", "webp", "bmp", "svg", "ktx", "dds", "tga"]:
		if not order.has(candidate):
			order.append(candidate)

	for fmt in order:
		var img := _try_load_format(bytes, fmt)
		if img != null and not img.is_empty():
			return img
	return null


static func _format_for_extension(ext: String) -> String:
	match ext.to_lower():
		"png": return "png"
		"jpg", "jpeg", "jfif", "jpe": return "jpg"
		"webp": return "webp"
		"bmp": return "bmp"
		"tga": return "tga"
		"svg": return "svg"
		"ktx": return "ktx"
		"dds": return "dds"
	return ""


static func _detect_format(bytes: PackedByteArray) -> String:
	var n := bytes.size()
	if n >= 8 and bytes[0] == 0x89 and bytes[1] == 0x50 and bytes[2] == 0x4E and bytes[3] == 0x47:
		return "png"
	if n >= 3 and bytes[0] == 0xFF and bytes[1] == 0xD8 and bytes[2] == 0xFF:
		return "jpg"
	if n >= 12 and bytes[0] == 0x52 and bytes[1] == 0x49 and bytes[2] == 0x46 and bytes[3] == 0x46 \
		and bytes[8] == 0x57 and bytes[9] == 0x45 and bytes[10] == 0x42 and bytes[11] == 0x50:
		return "webp"
	if n >= 2 and bytes[0] == 0x42 and bytes[1] == 0x4D:
		return "bmp"
	if n >= 4 and bytes[0] == 0x44 and bytes[1] == 0x44 and bytes[2] == 0x53 and bytes[3] == 0x20:
		return "dds"
	if n >= 4 and bytes[0] == 0xAB and bytes[1] == 0x4B and bytes[2] == 0x54 and bytes[3] == 0x58:
		return "ktx"
	if n >= 4:
		var head := bytes.slice(0, mini(n, 256)).get_string_from_utf8().strip_edges().to_lower()
		if head.begins_with("<svg") or (head.begins_with("<?xml") and head.contains("<svg")):
			return "svg"
	return ""


static func _try_load_format(bytes: PackedByteArray, fmt: String) -> Image:
	var img := Image.new()
	var err := ERR_FILE_UNRECOGNIZED
	match fmt:
		"png": err = img.load_png_from_buffer(bytes)
		"jpg": err = img.load_jpg_from_buffer(bytes)
		"webp": err = img.load_webp_from_buffer(bytes)
		"bmp": err = img.load_bmp_from_buffer(bytes)
		"tga": err = img.load_tga_from_buffer(bytes)
		"svg": err = img.load_svg_from_buffer(bytes, 2.0)
		"ktx": err = img.load_ktx_from_buffer(bytes)
		"dds": err = img.load_dds_from_buffer(bytes)
	if err == OK and not img.is_empty():
		return img
	return null


static func encode(source: Image) -> String:
	var work := source.duplicate() as Image
	if work.is_compressed():
		work.decompress()
	if work.get_width() <= 0 or work.get_height() <= 0:
		return ""
	var side := mini(work.get_width(), work.get_height())
	var img := work.get_region(Rect2i((work.get_width() - side) / 2, (work.get_height() - side) / 2, side, side))
	img.resize(EDGE, EDGE, Image.INTERPOLATE_LANCZOS)
	if img.get_format() != Image.FORMAT_RGB8:
		img.convert(Image.FORMAT_RGB8)
	return Marshalls.raw_to_base64(img.save_jpg_to_buffer(0.8))

static func decode(encoded: String) -> Image:
	if encoded.is_empty() or encoded.length() > MAX_ENCODED:
		return null
	var img := Image.new()
	if img.load_jpg_from_buffer(Marshalls.base64_to_raw(encoded)) != OK:
		return null
	if img.get_width() != EDGE or img.get_height() != EDGE:
		return null
	return img
