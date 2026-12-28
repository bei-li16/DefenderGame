extends RefCounted
## Shared, rigid projectile sprites. A weapon owns one color and silhouette;
## combat flags never select or tint a different bolt.
const Art = preload("res://src/presentation/art/game_art.gd")
const ROWS := {"basic_bow": 0, "power_bow": 1, "hurricane_bow": 2, "phantom_bow": 3}
const COLORS := {"basic_bow": Color("ffce66"), "power_bow": Color("ff5c32"), "hurricane_bow": Color("65f387"), "phantom_bow": Color("5adfff")}
const WIDTH := 96.0
# Measured transparent gutters and opaque head tips in the 1536x1024 source.
# The authored rows are uneven; equal-quarter slicing would clip the fins.
const SOURCE_SIZE := Vector2(1536, 1024)
const BANDS := [Vector2(0, 304), Vector2(304, 533), Vector2(533, 746), Vector2(746, 1024)]
const TIPS := [Vector2(108, 193), Vector2(98, 420), Vector2(110, 643), Vector2(100, 862)]
static var _sprites: Dictionary = {}
static var _dimensions: Dictionary = {}
static var _tip_offsets: Dictionary = {}
static var _fans: Dictionary = {}
static var _disk: ArrayMesh
var _vertices := PackedVector2Array()
var _indices := PackedInt32Array()
var _uvs := PackedVector2Array()
var _draw_indices := PackedInt32Array()
var _draw_uvs := PackedVector2Array()
var _white := PackedColorArray([Color.WHITE])
var _sheet: Texture2D
var _weapon := ""
# CanvasItem consumes the line arrays during each call. The next impact can
# overwrite them immediately. Keep them local to this battlefield.
var _spark_points := PackedVector2Array()
var _spark_colors := PackedColorArray()


func sync(shots: Array, fallback: String) -> void:
	# Positions change at 30 Hz. Reuse the canvas triangle path already used
	# for the background, avoiding a new instancing shader on the first shot.
	# Mixed rows keep the single-sprite path and their original paint order.
	_sheet = null
	var count := shots.size()
	if count < 4:
		return
	var weapon := weapon_key(shots[0], fallback)
	var row := int(ROWS[weapon])
	var asset := sprite(weapon)
	if weapon != _weapon:
		_uvs.clear()
		_indices.clear()
		_draw_uvs.clear()
		_weapon = weapon
	if _uvs.size() < count * 4:
		var sheet_size := asset.atlas.get_size()
		var uv := Rect2(asset.region.position / sheet_size, asset.region.size / sheet_size)
		var corners := PackedVector2Array([uv.position, Vector2(uv.end.x, uv.position.y), uv.end, Vector2(uv.position.x, uv.end.y)])
		for first in range(_uvs.size(), count * 4, 4):
			_uvs.append_array(corners)
			_indices.append_array(PackedInt32Array([first, first + 1, first + 2, first, first + 2, first + 3]))
	if _draw_uvs.size() != count * 4:
		_draw_indices = _indices if _indices.size() == count * 6 else _indices.slice(0, count * 6)
		_draw_uvs = _uvs if _uvs.size() == count * 4 else _uvs.slice(0, count * 4)
	_vertices.resize(count * 4)
	var size: Vector2 = _dimensions[row]
	var offset: Vector2 = _tip_offsets[row] + size * 0.5
	for i in count:
		var shot: Dictionary = shots[i]
		if shot.get("weapon_id", fallback) != weapon:
			return
		var tip := Vector2(shot.x_milli, shot.y_milli) / 1000.0
		var axis := -Vector2(shot.vx_milli, shot.vy_milli).normalized()
		var normal := Vector2(-axis.y, axis.x)
		var corner := tip - axis * offset.x - normal * offset.y
		var right := axis * size.x
		var down := normal * size.y
		_vertices[4 * i] = corner
		_vertices[4 * i + 1] = corner + right
		_vertices[4 * i + 2] = corner + right + down
		_vertices[4 * i + 3] = corner + down
	_sheet = asset.atlas


func draw_volley(canvas: CanvasItem, shots: Array, fallback: String) -> void:
	if _sheet != null:
		RenderingServer.canvas_item_add_triangle_array(canvas.get_canvas_item(), _draw_indices, _vertices, _white, _draw_uvs, PackedInt32Array(), PackedFloat32Array(), _sheet.get_rid())
	else:
		for shot in shots:
			draw(canvas, shot, fallback)


static func weapon_key(projectile: Dictionary, fallback: String = "basic_bow") -> String:
	var key := str(projectile.get("weapon_id", fallback))
	return key if ROWS.has(key) else "basic_bow"


static func sprite(weapon: String) -> AtlasTexture:
	var row := int(ROWS.get(weapon, 0))
	if not _sprites.has(row):
		# The four authored rows have different heights and head positions.
		# Only the world transform varies between arrows of the same weapon.
		var band: Vector2 = BANDS[row]
		var asset := Art.region("bolt_types", Rect2(Vector2(0, band.x) / SOURCE_SIZE, Vector2(SOURCE_SIZE.x, band.y - band.x) / SOURCE_SIZE))
		_sprites[row] = asset
		_dimensions[row] = Vector2(WIDTH, WIDTH * asset.get_height() / asset.get_width())
		_tip_offsets[row] = (TIPS[row] - Vector2(SOURCE_SIZE.x * 0.5, (band.x + band.y) * 0.5)) * WIDTH / SOURCE_SIZE.x
	return _sprites[row]


static func draw(canvas: CanvasItem, projectile: Dictionary, fallback: String = "basic_bow") -> void:
	var position := Vector2(float(projectile["x_milli"]), float(projectile["y_milli"])) / 1000.0
	var velocity := Vector2(float(projectile["vx_milli"]), float(projectile["vy_milli"]))
	draw_at_tip(canvas, weapon_key(projectile, fallback), position, velocity.angle())


static func draw_at_tip(canvas: CanvasItem, weapon: String, tip: Vector2, heading: float, scale: float = 1.0, opacity: float = 1.0) -> void:
	var asset := sprite(weapon)
	var row := int(ROWS.get(weapon, 0))
	var tip_offset: Vector2 = _tip_offsets[row]
	var angle := heading + PI
	Art.draw_sprite(canvas, asset, tip - tip_offset.rotated(angle) * scale, _dimensions[row] * scale, angle, Color(Color.WHITE, opacity))


static func _fan(count: int) -> PackedVector2Array:
	if not _fans.has(count):
		var rays := PackedVector2Array()
		for i in count:
			var direction := -Vector2.RIGHT.rotated(lerpf(-1.38, 1.38, float(i) / (count - 1)))
			rays.append(direction * (0.76 + 0.24 * cos(i * 3.7)))
			rays.append(direction)
		_fans[count] = rays
	return _fans[count]


static func _flash_disk() -> ArrayMesh:
	if _disk == null:
		var vertices := PackedVector3Array()
		var indices := PackedInt32Array()
		for i in 32:
			var angle := i * TAU / 32.0
			vertices.append(Vector3(cos(angle), sin(angle), 0))
			if i >= 2:
				indices.append_array(PackedInt32Array([0, i - 1, i]))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_INDEX] = indices
		_disk = ArrayMesh.new()
		_disk.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _disk


func impact(canvas: CanvasItem, effect: Dictionary, progress: float, detail: float) -> void:
	var center: Vector2 = effect["position"]
	var axis: Vector2 = effect["direction"]
	var flags := int(effect["flags"])
	var critical := (flags & 1) != 0
	var heavy := (flags & 2) != 0
	var armor := bool(effect["armored"])
	var color: Color = COLORS.get(effect["weapon_id"], COLORS["basic_bow"])
	var reach := (48.0 if heavy else 31.0) * (1.3 if critical else 1.0)
	var fade := 1.0 - progress
	var core := maxf(0.0, 1.0 - progress * 3.0)
	if core > 0:
		var radius := (11.0 if critical else 7.0) * core
		canvas.draw_mesh(_flash_disk(), null, Transform2D(0, Vector2.ONE * radius, 0, center), Color(color, core * 0.7))
		canvas.draw_line(center - axis * 16 * core, center + axis * 7, Color(1, 0.98, 0.82, core), 3.0, true)
	if heavy:
		var facing := axis.angle() + PI
		canvas.draw_arc(center, 7 + 28 * progress, facing - 1.2, facing + 1.2, 12, Color(color, fade), 2.5, true)
	var count := maxi(3, int((9 if critical else 6) * detail))
	# The axis and fan stay fixed for this impact. Rebuild only on a quality
	# change, and keep independent line segments (no connecting strokes).
	var rays: PackedVector2Array = effect["rays"] if effect.has("rays") else PackedVector2Array()
	if rays.size() != count * 2:
		var basis := Transform2D(axis, Vector2(-axis.y, axis.x), Vector2.ZERO)
		rays = basis * _fan(count)
		effect["rays"] = rays
	if _spark_points.size() != count * 2:
		_spark_points.resize(count * 2)
	var origin := center + Vector2(0, 14 * progress * progress)
	var length := (16.0 if armor else 9.0) * fade
	var spread := reach * (1.0 - fade * fade)
	for i in range(0, count * 2, 2):
		var start := origin + rays[i] * spread
		_spark_points[i] = start
		_spark_points[i + 1] = start + rays[i + 1] * length
	var tint := Color(color, fade)
	if armor:
		if _spark_colors.size() != count:
			_spark_colors.resize(count)
		var glint := Color(Color("fff3bf"), fade)
		for i in count:
			_spark_colors[i] = glint if i % 2 == 0 else tint
		canvas.draw_multiline_colors(_spark_points, _spark_colors, 1.7, true)
	else:
		canvas.draw_multiline(_spark_points, tint, 2.8, true)
