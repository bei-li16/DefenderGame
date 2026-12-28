extends RefCounted
## Presentation-only resource registry. Source PNGs stay untouched; Godot imports
## resize/mipmap them. Never use Image.load: exported games resolve import remaps.

const FILES := {
	"menu": "主菜单背景", "battle": "Environment/battle-ground-v2", "lava": "Environment/moat-ground-v2",
	"wall": "Environment/citadel-v3", "masonry": "Environment/masonry-slate-v1", "turret": "弩塔",
	"ballista": "弩塔",
	"bolt_types": "Weapons/bolts-v1",
	"ui_chrome": "UI/chrome-v2", "ui_symbols": "UI/symbols-v2",
	"courtyard": "城内石板地面",
	"spell_icons": "UI/spell-icons-v1", "fortress_fx": "Environment/fortress-atlas-v1",
	"vfx_fire": "VFX/fire-atlas-v1", "vfx_ice": "VFX/ice-atlas-v1",
	"vfx_lightning": "VFX/lightning-atlas-v1",
	"anim_snail": "Creatures/snail-actions-v1", "anim_fist": "Creatures/fist-actions-v1",
	"anim_tentacle": "Creatures/tentacle-actions-v1", "anim_spike": "Creatures/spike-actions-v1",
	"anim_mage": "Creatures/mage-actions-v1", "anim_bat": "Creatures/bat-actions-v1",
	"anim_dragon": "Creatures/dragon-actions-v1", "anim_giant": "Creatures/giant-actions-v1",
	"anim_matron": "Creatures/matron-actions-v1",
	# Numbered files were inspected: green=Hurricane, blue=Phantom, red=Power.
	"basic_bow": "武器图标1", "hurricane_bow": "武器图标2",
	"phantom_bow": "武器图标3", "power_bow": "武器图标4",
}
# "turret" is a legacy alias of the ballista sheet. Request it only once.
const BATTLE_KEYS: Array[String] = ["wall", "masonry", "ballista", "bolt_types", "courtyard", "fortress_fx", "vfx_fire", "vfx_ice", "vfx_lightning"]
const CREATURES := {
	"melee_basic": {"art": "snail", "motion": "scuttle", "width": 116.0},
	"fast_raider": {"art": "tentacle", "motion": "tentacle", "width": 108.0},
	"armored_guard": {"art": "fist", "motion": "heavy", "width": 150.0},
	"ranged_hexer": {"art": "mage", "motion": "cast", "width": 140.0},
	"ember_shaman": {"art": "mage", "motion": "cast", "width": 150.0, "tint": Color(1.0, 0.76, 0.65)},
	"sky_harrier": {"art": "bat", "motion": "flutter", "width": 148.0},
	"ember_warlord": {"art": "dragon", "motion": "heavy", "width": 300.0},
	"frost_titan": {"art": "giant", "motion": "heavy", "width": 282.0},
	"storm_matron": {"art": "matron", "motion": "tentacle", "width": 282.0},
}
static var _textures: Dictionary = {}
static var _regions: Dictionary = {}
static var _quads: Dictionary = {}
static var _region_quads: Dictionary = {}
static var _pending_key := ""
static var _pending_path := ""


# One outstanding request at a time keeps disk and upload work spread across
# menu frames. The main thread is the sole owner of the registry.
static func warm_texture(key: String) -> bool:
	if not _pending_key.is_empty():
		if ResourceLoader.load_threaded_get_status(_pending_path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			return false
		finish_warmup()
	if _textures.has(key):
		return true
	var path := "res://Gamematerials/%s.png" % FILES[key]
	if ResourceLoader.load_threaded_request(path, "Texture2D") == OK:
		_pending_key = key
		_pending_path = path
		return false
	# A failed speculative request must not prevent a normal synchronous load.
	return true


static func finish_warmup() -> void:
	# Every successful threaded request needs a matching get, even if the
	# menu closes before the next poll. Keep the result for immediate play.
	if not _pending_key.is_empty():
		texture(_pending_key)


static func _finish_request() -> Texture2D:
	var resource := ResourceLoader.load_threaded_get(_pending_path) as Texture2D
	_pending_key = ""
	_pending_path = ""
	return resource


static func texture(key: String) -> Texture2D:
	if key == _pending_key and not key.is_empty():
		var resource := _finish_request()
		if resource != null:
			_textures[key] = resource
	if not _textures.has(key):
		if not FILES.has(key):
			return null
		_textures[key] = load("res://Gamematerials/%s.png" % FILES[key]) as Texture2D
	return _textures[key]


static func release_texture(key: String) -> void:
	if key == _pending_key and not key.is_empty():
		_finish_request()
	if _regions.has(key):
		for atlas in _regions[key].values():
			_region_quads.erase(atlas)
		_regions.erase(key)
	_textures.erase(key)


static func creature(enemy: Dictionary) -> Dictionary:
	var definition: Dictionary = CREATURES.get(str(enemy.get("enemy_id", "")), CREATURES["melee_basic"])
	# Cosmetic variants share precisely the same core fast-raider stats.
	if str(enemy.get("enemy_id", "")) == "fast_raider" and int(enemy.get("entity_id", 0)) % 2 == 0:
		return {"art": "spike", "motion": "roll", "width": 106.0}
	return definition


static func region(key: String, uv: Rect2) -> AtlasTexture:
	# All atlas UVs are authored cells. Keep hot lookups in native Rect2 keys.
	if not _regions.has(key):
		_regions[key] = {}
	var cells: Dictionary = _regions[key]
	if not cells.has(uv):
		var atlas := AtlasTexture.new()
		atlas.atlas = texture(key)
		atlas.region = Rect2(uv.position * atlas.atlas.get_size(), uv.size * atlas.atlas.get_size())
		atlas.filter_clip = true
		cells[uv] = atlas
		# Only the registry's immutable atlas entries can own a cached mesh.
		_region_quads[atlas] = null
	return cells[uv]


static func content_uv_scale(logical: Vector2) -> Vector2:
	# BC7 stores complete 4x4 blocks. The last row/column can have padding
	# beyond the logical PNG size, which must not shift the artwork.
	return logical / ((logical / 4.0).ceil() * 4.0)


static func cover(canvas: CanvasItem, key: String, destination: Rect2, tint: Color = Color.WHITE) -> void:
	var asset := texture(key)
	var source_size := asset.get_size()
	var scale_factor := maxf(destination.size.x / source_size.x, destination.size.y / source_size.y)
	var crop_size := destination.size / scale_factor
	var scale := content_uv_scale(source_size)
	canvas.draw_texture_rect_region(asset, destination, Rect2((source_size - crop_size) * 0.5 * scale, crop_size * scale), tint)


static func draw_sprite(canvas: CanvasItem, asset: Texture2D, center: Vector2, dimensions: Vector2, angle: float = 0.0, tint: Color = Color.WHITE) -> void:
	var mesh: ArrayMesh
	if asset is AtlasTexture:
		# CanvasItem.draw_mesh does NOT apply AtlasTexture.region to mesh UVs.
		# Resolve it explicitly or each turret layer renders the entire tower.
		mesh = _region_quads.get(asset)
		if mesh == null:
			var sheet_size: Vector2 = asset.atlas.get_size()
			mesh = quad(Rect2(asset.region.position / sheet_size, asset.region.size / sheet_size))
			if _region_quads.has(asset):
				_region_quads[asset] = mesh
		asset = asset.atlas
	else:
		mesh = quad()
	canvas.draw_mesh(mesh, asset, Transform2D(angle, dimensions, 0.0, center), tint)


static func quad(uv: Rect2 = Rect2(0, 0, 1, 1)) -> ArrayMesh:
	if not _quads.has(uv):
		var mesh := ArrayMesh.new()
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3(-0.5, -0.5, 0), Vector3(0.5, -0.5, 0), Vector3(0.5, 0.5, 0), Vector3(-0.5, 0.5, 0)])
		arrays[Mesh.ARRAY_TEX_UV] = PackedVector2Array([uv.position, uv.position + Vector2(uv.size.x, 0), uv.end, uv.position + Vector2(0, uv.size.y)])
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array([0, 1, 2, 0, 2, 3])
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		_quads[uv] = mesh
	return _quads[uv]
