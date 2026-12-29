extends RefCounted
## Bounded presentation-only animation. No particles/nodes spawned per frame,
## no combat RNG, no scheduling damage and no changes to collision anchors.
const Art = preload("res://src/presentation/art/game_art.gd")
const Castle = preload("res://src/presentation/art/castle_view.gd")
const Spell = preload("res://src/presentation/art/spell_visuals.gd")
const Bolt = preload("res://src/presentation/art/bolt_visuals.gd")
const LAVA_UV := Rect2(0.0, 0.5, 0.5, 0.5)
const CHIPS_UV := Rect2(0.5, 0.5, 0.5, 0.5)
# Source-space outlines separate the original upper assembly and pedestal.
# Unlike a rectangular crop, this excludes the old hinge/tower without cutting
# through the lower bowstring. UVs still sample the untouched imported PNG.
# Cut around the painted cyan bolt and strings so the rail is actually empty
# between release and loading. Both limbs rotate about their inlaid sockets.
const UPPER_OUTLINE := [Vector2(100, 190), Vector2(490, 190), Vector2(608, 235), Vector2(646, 269), Vector2(634, 332), Vector2(756, 320), Vector2(781, 314), Vector2(1098, 298), Vector2(1150, 304), Vector2(1154, 375), Vector2(966, 363), Vector2(804, 385), Vector2(777, 403), Vector2(760, 395), Vector2(705, 378), Vector2(636, 394), Vector2(568, 403), Vector2(535, 425), Vector2(455, 439), Vector2(300, 447), Vector2(266, 477), Vector2(147, 477), Vector2(100, 415)]
const TOP_LIMB := [Vector2(698, 0), Vector2(1160, 0), Vector2(1151, 242), Vector2(1060, 235), Vector2(939, 235), Vector2(795, 145), Vector2(726, 136), Vector2(705, 95)]
const BOTTOM_LIMB := [Vector2(960, 343), Vector2(1110, 357), Vector2(1156, 318), Vector2(1180, 445), Vector2(980, 583), Vector2(909, 586), Vector2(891, 515), Vector2(925, 469), Vector2(943, 448)]
const SOCKETS := [Vector2(1071, 228), Vector2(1088, 365)]
const NOCKS := [Vector2(722, 96), Vector2(901, 501)]
# Follow bends in the painted lava channel. Leave the bow rail and the
# lower health/mana area clear, even at the smallest viewport.
const FROST_PATCHES := [Vector2(393, 155), Vector2(363, 240), Vector2(388, 317), Vector2(372, 425),
	Vector2(418, 494), Vector2(391, 644), Vector2(416, 728), Vector2(399, 809), Vector2(389, 894)]
const BASE_OUTLINE := [Vector2(516, 519), Vector2(730, 519), Vector2(763, 553), Vector2(789, 676), Vector2(728, 693), Vector2(530, 693), Vector2(476, 677), Vector2(493, 560)]
const BASE_FOOT_SOURCE := Vector2(635, 693)
static var _upper_mesh: ArrayMesh
static var _base_mesh: ArrayMesh
static var _limbs: Array[ArrayMesh] = []


static func _decal(canvas: CanvasItem, cell: AtlasTexture, center: Vector2, size: Vector2, tint: Color) -> void:
	canvas.draw_texture_rect_region(cell.atlas, Rect2(center - size * 0.5, size), cell.region, tint, false, false)


static func terrain(canvas: CanvasItem, moat: bool, clock: float, detail: float) -> void:
	if not moat:
		return
	# Decorations remain INSIDE the painted channel. No vertical overlay strip,
	# no tint over the courtyard, and no screen-wide flash or refraction pass.
	var lava := Art.region("fortress_fx", LAVA_UV)
	for index in range(maxi(3, int(7 * detail))):
		var phase := fposmod(clock * 0.28 + index * 0.618, 1.0)
		var y := 185.0 + fposmod(index * 173.0 + clock * 8.0, 880.0)
		var x := 365.0 + y * 0.046 + sin(y * 0.008) * 12.0
		var alpha := sin(PI * phase) * 0.23
		_decal(canvas, lava, Vector2(x, y), Vector2(38, 25) * (0.6 + phase), Color(1, 0.8, 0.6, alpha))
	var count := maxi(4, int(14 * detail))
	var lines := PackedVector2Array()
	var colors := PackedColorArray()
	lines.resize(count * 2)
	colors.resize(count)
	for index in count:
		var phase := fposmod(clock * 0.22 + index * 0.382, 1.0)
		var y := 160.0 + fposmod(index * 97.0, 910.0) - phase * 45.0
		var point := Vector2(360.0 + y * 0.047 + sin(index * 3.7 + clock) * 20, y)
		colors[index] = Color(1, 0.49, 0.12, sin(phase * PI) * 0.65)
		lines[2 * index] = point
		lines[2 * index + 1] = point + Vector2(1, 4)
	canvas.draw_multiline_colors(lines, colors, 1.6, true)


static func tower(canvas: CanvasItem, clock: float, flash: float, detail: float) -> void:
	var glow := Spell.cell("lightning", 1)
	var count := maxi(2, int(4 * detail))
	var lines := PackedVector2Array()
	lines.resize(count * 2)
	for point in Castle.crystal_origins():
		# The structure layer already draws its crowns. Light the existing
		# crystal instead of stacking a second crown and orbital ring on top.
		var pulse := 0.08 + sin(clock * 2.2) * 0.025 + flash * 0.3
		_decal(canvas, glow, point, Vector2(39, 48), Color(0.42, 0.8, 1, pulse))
		for index in count:
			var angle := clock * 0.85 + index * TAU / 4
			var orbit := point + Vector2(cos(angle) * 12, sin(angle) * 7)
			lines[2 * index] = orbit
			lines[2 * index + 1] = orbit + Vector2(0, -2)
		canvas.draw_multiline(lines, Color(0.65, 0.9, 1, 0.2 + flash * 0.35), 1.2, true)


static func frozen_defenses(canvas: CanvasItem, moat: bool, tower_active: bool, remaining: int) -> void:
	# The last few ticks thin the ice just before the defenses reactivate.
	var opacity := clampf(float(remaining) / 9.0, 0.0, 1.0)
	if tower_active:
		for point in Castle.crystal_origins():
			Spell._sprite(canvas, "ice", 1, point + Vector2(0, 34), Vector2(105, 127), Vector2(0.5, 0.90), opacity * 0.92)
	if moat:
		for i in range(FROST_PATCHES.size()):
			var center: Vector2 = FROST_PATCHES[i]
			var tilt := 0.32 * sin(i * 2.8)
			Spell._sprite(canvas, "ice", 2, center, Vector2(138, 155), Vector2(0.5, 0.5), opacity * 0.6, tilt)
			if i in [1, 3, 6, 7]:
				Spell._sprite(canvas, "ice", 1, center + Vector2(12, 23), Vector2(72, 98) * (1.0 + tilt), Vector2(0.5, 0.9), opacity * 0.88, -tilt)


static func ballista(canvas: CanvasItem, angle: float, recoil: float, weapon: String = "basic_bow", rail_clear: bool = true) -> void:
	prepare_ballista()
	var axis := Vector2.RIGHT.rotated(angle)
	var cycle := 1.0 - recoil
	var kick := (0.5 + 0.5 * smoothstep(0.0, 0.15, cycle)) * (1.0 - smoothstep(0.15, 0.62, cycle))
	var pivot := Castle.BOW_ORIGIN - axis * kick * 7.0
	var rotation := angle - Castle.BOW_RAIL_ANGLE
	var scale := Vector2.ONE * Castle.BOW_SCALE
	var part := Art.texture("ballista")
	var tint := Color(0.73, 0.84, 0.86)
	var accent: Color = Bolt.COLORS.get(weapon, Bolt.COLORS["basic_bow"])
	var stock := Transform2D(rotation, scale, 0, pivot)
	var slack := 1.0 - smoothstep(0.16, 0.84, cycle)
	var catch := pivot + axis * (slack * 39.0 - 5.0)
	# The foot is fixed at the painted platform for every aim/recoil state.
	canvas.draw_mesh(_base_mesh, part, Transform2D(0, scale, 0, Castle.MOUNT_POSITION), tint)
	for index in range(2):
		var joint: Vector2 = stock * (SOCKETS[index] - Castle.BOW_RAIL_SOURCE)
		var swing := (0.15 if index == 0 else -0.15) * slack
		var limb := Transform2D(rotation + swing, scale, 0, joint)
		var nock: Vector2 = limb * (NOCKS[index] - SOCKETS[index])
		canvas.draw_line(nock, catch, Color("132335"), 4.2, true)
		canvas.draw_line(nock, catch, accent.lightened(0.25), 1.8, true)
		canvas.draw_mesh(_limbs[index], part, limb, tint)
	canvas.draw_mesh(_upper_mesh, part, Transform2D(rotation, scale, 0, pivot + Vector2(2, 3)), Color(0.015, 0.025, 0.04, 0.22))
	canvas.draw_mesh(_upper_mesh, part, stock, tint)
	var rail_end := pivot + axis * 91
	canvas.draw_line(pivot, rail_end, Color("171a20"), 12.0, true)
	canvas.draw_line(pivot, rail_end, Color("465364"), 7.0, true)
	canvas.draw_line(pivot, rail_end, Color("17191e"), 3.0, true)
	var normal := axis.orthogonal()
	canvas.draw_line(catch - normal * 5, catch + normal * 5, Color("bbc3bc"), 4.0, true)
	var loading := smoothstep(0.5, 0.87, cycle)
	if loading > 0 and rail_clear:
		Bolt.draw_at_tip(canvas, weapon, pivot + axis * (107.0 + loading * 18.0), angle, 1.55, loading)
	for offset in [30.0, 76.0]:
		var band: Vector2 = pivot + axis * offset
		canvas.draw_line(band - normal * 7, band + normal * 7, Color("101921"), 5.2, true)
		canvas.draw_line(band - normal * 6, band + normal * 6, Color("859bb0"), 3.1, true)
		canvas.draw_line(band - normal * 4, band, Color("cbdce3"), 2.0, true)
	if cycle < 0.30:
		var flash := 1.0 - cycle / 0.30
		canvas.draw_line(rail_end, rail_end + axis * 33 * flash, Color(accent, flash * 0.8), 3.0, true)


static func prepare_ballista() -> void:
	if _upper_mesh == null:
		_upper_mesh = _source_mesh(PackedVector2Array(UPPER_OUTLINE), Castle.BOW_RAIL_SOURCE)
		_base_mesh = _source_mesh(PackedVector2Array(BASE_OUTLINE), BASE_FOOT_SOURCE)
		_limbs.append(_source_mesh(PackedVector2Array(TOP_LIMB), SOCKETS[0]))
		_limbs.append(_source_mesh(PackedVector2Array(BOTTOM_LIMB), SOCKETS[1]))


static func _source_mesh(outline: PackedVector2Array, origin: Vector2) -> ArrayMesh:
	var vertices := PackedVector3Array()
	var uvs := PackedVector2Array()
	for point in outline:
		vertices.append(Vector3(point.x - origin.x, point.y - origin.y, 0))
		uvs.append(point / Castle.BOW_SOURCE_SIZE)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = Geometry2D.triangulate_polygon(outline)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func defense(canvas: CanvasItem, defense_id: String, target: Vector2, progress: float, detail: float) -> void:
	if defense_id == "lava_moat":
		_decal(canvas, Art.region("fortress_fx", LAVA_UV), target - Vector2(0, 14), Vector2(90, 94) * (0.65 + progress * 0.5), Color(1, 1, 1, 1 - progress))
		return
	var origin := Castle.magic_origin()
	var axis := target - origin
	var perpendicular := axis.normalized().orthogonal()
	var points := PackedVector2Array()
	for index in range(13):
		var ratio := float(index) / 12.0
		var flutter := sin(index * 2.7 + floor(progress * 8) * 1.6) * 9 * sin(PI * ratio)
		points.append(origin + axis * ratio + perpendicular * flutter)
	var alpha := pow(1 - progress, 1.7)
	canvas.draw_polyline(points, Color(0.16, 0.5, 1, alpha * 0.22), 13, true)
	canvas.draw_polyline(points, Color(0.35, 0.77, 1, alpha * 0.7), 4, true)
	canvas.draw_polyline(points, Color(0.85, 0.98, 1, alpha), 1.4, true)
	var glow := Spell.cell("lightning", 1)
	_decal(canvas, glow, target, Vector2(88, 72) * (0.65 + progress * 0.5), Color(0.5, 0.86, 1, alpha))
	for index in range(maxi(2, int(5 * detail))):
		var point := origin + axis * fposmod(progress * 2 + index * 0.23, 1.0)
		_decal(canvas, glow, point, Vector2(23, 18), Color(0.55, 0.86, 1, alpha * 0.65))


static func wall_hit(canvas: CanvasItem, position: Vector2, progress: float) -> void:
	Art.draw_sprite(canvas, Art.region("fortress_fx", CHIPS_UV), position + Vector2(progress * 18, progress * progress * 20), Vector2(82, 70) * (0.55 + progress * 0.7), 0, Color(1, 1, 1, 1 - progress))
