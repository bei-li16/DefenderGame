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


static func impact(canvas: CanvasItem, effect: Dictionary, progress: float, detail: float) -> void:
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
		canvas.draw_circle(center, (11.0 if critical else 7.0) * core, Color(color, core * 0.7))
		canvas.draw_line(center - axis * 16 * core, center + axis * 7, Color(1, 0.98, 0.82, core), 3.0, true)
	if heavy:
		var facing := axis.angle() + PI
		canvas.draw_arc(center, 7 + 28 * progress, facing - 1.2, facing + 1.2, 12, Color(color, fade), 2.5, true)
	var count := maxi(3, int((9 if critical else 6) * detail))
	for i in range(count):
		var direction := -axis.rotated(lerpf(-1.38, 1.38, float(i) / (count - 1)))
		var span := reach * (0.76 + 0.24 * cos(i * 3.7))
		var front := center + direction * span * (1.0 - fade * fade) + Vector2(0, 14 * progress * progress)
		var tint := Color("fff3bf") if armor and i % 2 == 0 else color
		var length := (16.0 if armor else 9.0) * fade
		canvas.draw_line(front, front + direction * length, Color(tint, fade), 1.7 if armor else 2.8, true)
