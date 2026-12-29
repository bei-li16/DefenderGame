extends RefCounted
## Material-specific accents and boss choreography. Effects consume confirmed
## events; telegraphs never create damage, projectiles or status changes.
const Art = preload("res://src/presentation/art/game_art.gd")
const Motion = preload("res://src/presentation/art/creature_animation.gd")
const Spell = preload("res://src/presentation/art/spell_visuals.gd")
const Fortress = preload("res://src/presentation/art/fortress_visuals.gd")
const Castle = preload("res://src/presentation/art/castle_view.gd")
const COLORS := {"war_cry": Color("ff9a46"), "frost_nova": Color("92e8ff"), "storm_surge": Color("d59bff")}
# Normalized mouth, leading fist and club-head locations on each cropped
# painted cast frame. These follow both the foot pivot and the moving actor.
const ANCHORS := {
	"dragon": [Vector2(0.13, 0.30), Vector2(0.24, 0.09), Vector2(0.13, 0.20), Vector2(0.12, 0.46), Vector2(0.11, 0.40), Vector2(0.12, 0.49)],
	"giant": [Vector2(0.15, 0.83), Vector2(0.33, 0.18), Vector2(0.41, 0.12), Vector2(0.20, 0.91), Vector2(0.18, 0.91), Vector2(0.17, 0.69)],
	"matron": [Vector2(0.29, 0.27), Vector2(0.23, 0.19), Vector2(0.30, 0.15), Vector2(0.12, 0.53), Vector2(0.16, 0.63), Vector2(0.13, 0.83)]
}


static var _shadow_mesh: ArrayMesh


static func shadow_mesh() -> ArrayMesh:
	# Cache the triangulation as well as the ellipse. CanvasItem transforms
	# (including camera shake) still apply to every instance.
	if _shadow_mesh == null:
		var vertices := PackedVector3Array()
		var indices := PackedInt32Array()
		for i in range(20):
			var angle := float(i) * TAU / 20.0
			vertices.append(Vector3(cos(angle), sin(angle) * 0.17, 0))
			if i >= 2:
				indices.append_array(PackedInt32Array([0, i - 1, i]))
		var arrays := []
		arrays.resize(Mesh.ARRAY_MAX)
		arrays[Mesh.ARRAY_VERTEX] = vertices
		arrays[Mesh.ARRAY_INDEX] = indices
		_shadow_mesh = ArrayMesh.new()
		_shadow_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return _shadow_mesh


static func shadow(canvas: CanvasItem, center: Vector2, width: float, opacity: float) -> void:
	canvas.draw_mesh(shadow_mesh(), null, Transform2D(0, Vector2.ONE * width, 0, center), Color(0.025, 0.02, 0.04, opacity * 0.3))


static func telegraph(canvas: CanvasItem, actor: Dictionary, detail: float) -> void:
	var enemy: Dictionary = actor["enemy"]
	if not enemy.get("tags", []).has("boss") or actor.get("dead", false):
		return
	var charge := Motion.special_windup(enemy)
	var echo := int(enemy.get("aftershock_ticks", 0)) > 0
	var art := str(actor["definition"]["art"])
	var center := Motion.visual_center(art, actor["position"])
	var feet := center + Vector2(0, float(Motion.SETTINGS[art]["floor"]))
	var special := str(enemy.get("special", ""))
	var tint: Color = COLORS.get(special, Color.WHITE)
	if actor.has("phase_start"):
		var burst := clampf((float(actor["age"]) - float(actor["phase_start"])) / 0.62, 0, 1)
		if burst < 1:
			canvas.draw_arc(center + Vector2(0, -42), 44 + 143 * burst, 0, TAU, 40, Color(tint, (1 - burst) * 0.8), 5, true)
			for i in range(8):
				var direction := Vector2.RIGHT.rotated(i * TAU / 8)
				var start := center + Vector2(0, -42) + direction * (105 + burst * 67)
				canvas.draw_line(start, start + direction * 28 * (1 - burst), Color(tint, 1 - burst), 3.0, true)
	if charge <= 0.0 or (float(actor.get("special", 0.0)) > 0.0 and not echo):
		return
	# A small ground seal identifies a cast, rather than washing out the field.
	var points := PackedVector2Array()
	for i in range(33):
		var angle := float(i) * TAU / 32.0
		points.append(feet + Vector2(cos(angle) * 108, sin(angle) * 28))
	canvas.draw_polyline(points, Color("171225", charge * 0.85), 7, true)
	canvas.draw_polyline(points, Color(tint, charge * 0.85), 3, true)
	if echo:
		for i in range(2):
			var spark := feet + Vector2((-1 if i == 0 else 1) * 108, 0)
			arc(canvas, spark, spark + Vector2(0, -46 - charge * 68), charge + i, tint, 0.72, 1.6)
	# The front arc fills up to the real special trigger. Freezing the
	# enemy also freezes this arc because charge comes from the model.
	var filled := mini(32, ceili(charge * 32.0))
	if filled > 0:
		canvas.draw_polyline(points.slice(0, filled + 1), Color(tint.lightened(0.45), 0.82), 4, true)
	for i in range(8):
		var angle := float(i) * TAU / 8.0
		var p := feet + Vector2(cos(angle) * 97, sin(angle) * 25)
		canvas.draw_line(p, p + Vector2(cos(angle) * 10, sin(angle) * 4), Color(tint, charge * 0.8), 3, true)
	if special == "frost_nova":
		Spell._sprite(canvas, "ice", 2, feet, Vector2(220, 72), Vector2(0.5, 0.62), charge * 0.45)
	elif special == "war_cry":
		Spell._sprite(canvas, "fire", 2, feet, Vector2(185, 58), Vector2(0.5, 0.62), charge * 0.35)
	for i in range(maxi(3, int(7 * detail))):
		var p := fposmod(float(actor["clock"]) * 0.8 + i * 0.173, 1.0)
		var point := feet + Vector2(sin(i * 2.4) * 76, -p * 115)
		canvas.draw_line(point, point + Vector2(0, -5), Color(tint, sin(p * PI) * charge * 0.7), 2, true)


static func accent(canvas: CanvasItem, actor: Dictionary, pose: Dictionary, rect: Rect2, art: String) -> void:
	var state := str(pose["state"])
	var enemy: Dictionary = actor["enemy"]
	if state == "special_windup":
		var charge := float(pose["progress"])
		var element := "fire" if art == "dragon" else ("ice" if art == "giant" else "lightning")
		var anchor: Vector2 = rect.position + rect.size * ANCHORS[art][pose["frame"]]
		Spell._sprite(canvas, element, 1 if element == "lightning" else 3, anchor, Vector2.ONE * (20 + 34 * charge), Vector2(0.5, 0.5), charge * 0.68)
	elif art == "mage" and state == "attack_windup":
		var charge := float(pose["progress"])
		var flame := str(enemy.get("enemy_id", "")) == "ember_shaman"
		Spell._sprite(canvas, "fire" if flame else "lightning", 1, rect.position + rect.size * Vector2(0.23, 0.50), Vector2.ONE * (15 + charge * 24), Vector2(0.5, 0.5), charge * 0.78)
	elif state == "walk" and int(enemy.get("haste_ticks", 0)) > 0:
		for i in range(2):
			var p := fposmod(float(actor["clock"]) * 4 + i * 0.5, 1.0)
			var point: Vector2 = actor["position"] + Vector2(22 + p * 36, 8 + i * 14 - p * 12)
			canvas.draw_line(point, point + Vector2(19 * (1 - p), 0), Color("ffa453", 1 - p), 2.5, true)
	elif state == "walk" and art in ["fist", "giant", "dragon"]:
		var step := fposmod(float(actor["clock"]) * float(Motion.SETTINGS[art]["fps"]) / 3.0, 1.0)
		if step < 0.3:
			var feet: Vector2 = actor["position"] + Vector2(-12, float(Motion.SETTINGS[art]["floor"]))
			Art.draw_sprite(canvas, Art.region("fortress_fx", Fortress.CHIPS_UV), feet, Vector2(40, 22) * (0.6 + step), 0, Color(0.65, 0.66, 0.63, (1 - step / 0.3) * 0.3))


static func collapse(canvas: CanvasItem, actor: Dictionary, feet: Vector2, art: String) -> void:
	var age := float(actor["death"])
	var boss: bool = actor["enemy"].get("tags", []).has("boss")
	var source := str(actor.get("damage_source", ""))
	if age < 0.44 and not source.is_empty():
		var q := age / 0.44
		var center: Vector2 = actor["position"]
		var shards := Color("cce4fb") if art == "fist" else Color("ffba6c")
		if source == "ice":
			shards = Color("82eaff")
		elif source == "lightning":
			shards = Color("ce9fff")
		elif source == "poison":
			shards = Color("aaff73")
		var motion: Vector2 = actor.get("impact", Vector2.RIGHT) if source == "arrow" else Vector2.UP
		for i in range(5):
			var dir := motion.rotated(i * 1.43)
			var point := center + (dir * (50 + 5 * i) + motion * 19) * q + Vector2(0, q * q * 64 - q * 33)
			canvas.draw_line(point, point + dir * (9 - q * 6), Color(shards, 1 - q), 2.8, true)
	var delay := 0.5 if boss else 0.24
	var p := clampf((age - delay) / 0.6, 0, 1)
	if p <= 0 or p >= 1:
		return
	var size := 175.0 if boss else 65.0
	var tint := Color(0.7, 0.74, 0.78, sin(p * PI) * 0.6)
	Art.draw_sprite(canvas, Art.region("fortress_fx", Fortress.CHIPS_UV), feet + Vector2(0, -10 + p * 13), Vector2(size, size * 0.5) * (0.65 + p * 0.65), 0, tint)
	if art in ["dragon", "giant", "matron"]:
		var element := "fire" if art == "dragon" else ("ice" if art == "giant" else "lightning")
		for i in range(5):
			var position := feet + Vector2(sin(i * 2.7) * p * 115, -sin(p * PI) * (30 + i * 12))
			Spell._sprite(canvas, element, 3 if element != "ice" else 0, position, Vector2(20, 37) * (1 - p * 0.4), Vector2(0.5, 0.7), (1 - p) * 0.6, sin(i * 3.2) * p)


static func duration(special: String) -> float:
	return 1.3 if special == "frost_nova" else (0.82 if special == "war_cry" else 0.9)


static func strike(canvas: CanvasItem, effect: Dictionary, progress: float, detail: float) -> void:
	var center: Vector2 = effect["position"]
	var art := str(effect.get("art", "snail"))
	var target := Castle.impact_position(center.y)
	var fade := pow(1 - progress, 2.0)
	if effect.get("blocked", false):
		canvas.draw_arc(target, 18 + 24 * progress, -1.23, 1.23, 15, Color("aee6ff", fade), 3, true)
	else:
		Fortress.wall_hit(canvas, target, progress)
	if art == "mage":
		var flame := str(effect.get("enemy_id", "")) == "ember_shaman"
		var color := Color("ffb15c") if flame else Color("bdb4ff")
		arc(canvas, center + Vector2(-38, -14), target, progress, color, fade, 2.4)
		Spell._sprite(canvas, "fire" if flame else "lightning", 1, target, Vector2(82, 95), Vector2(0.5, 0.7), fade * 0.75)
	elif art in ["dragon", "matron", "tentacle", "bat"]:
		var count := 3 if art in ["dragon", "bat"] else 1
		for i in range(count):
			var points := PackedVector2Array()
			for j in range(12):
				var a := lerpf(-1.4, 0.7, float(j) / 11.0)
				points.append(target + Vector2(24 + i * 10 + cos(a) * (48 + i * 8), sin(a) * 47))
			canvas.draw_polyline(points, Color(1.0, 0.85, 0.63, fade * 0.7), 3.0 if count > 1 else 6.0, true)
	else:
		Art.draw_sprite(canvas, Art.region("fortress_fx", Fortress.CHIPS_UV), target + Vector2(15, 7), Vector2(90, 70) * (0.7 + progress * 0.4), 0, Color(0.8, 0.84, 0.87, fade * detail))


static func special(canvas: CanvasItem, effect: Dictionary, detail: float, actor: Dictionary = {}) -> void:
	var kind := str(effect["special"])
	var p := clampf(float(effect["age"]) / float(effect["duration"]), 0, 1)
	var center: Vector2 = actor["position"] if not actor.is_empty() else effect["position"]
	var target := Castle.impact_position(center.y)
	var art := "dragon" if kind == "war_cry" else ("giant" if kind == "frost_nova" else "matron")
	center = Motion.visual_center(art, center)
	var frame := 3
	if not actor.is_empty():
		var pose := Motion.pose(actor)
		if pose["state"] == "special":
			frame = int(pose["frame"])
	var rect := Motion.rectangle(art, 2, frame, center)
	var origin: Vector2 = rect.position + rect.size * ANCHORS[art][frame]
	match kind:
		"war_cry":
			var axis := target - origin
			var fade := (1 - smoothstep(0.40, 0.69, p)) * minf(1, p * 24 + 0.2)
			var count := maxi(5, int(clampf(axis.length() / 53.0, 5, 16) * detail))
			for i in range(count):
				var t := float(i) / maxf(1, count - 1)
				var anchor := origin + axis * t + Vector2(0, sin(i * 2.1 + p * 38) * 7 * t)
				var size := Vector2(135 + t * 170, 120 + t * 125)
				Spell._sprite(canvas, "fire", 0, anchor, size, Vector2(0.5, 0.75), fade * (0.60 + t * 0.2), axis.angle() - PI * 0.5)
			Spell._sprite(canvas, "fire", 3, origin, Vector2(54, 74), Vector2(0.5, 0.5), fade * 0.9, axis.angle() - PI * 0.5)
			Spell._sprite(canvas, "fire", 1, target, Vector2(135, 182), Vector2(0.5, 0.72), fade * 0.85)
			Fortress.wall_hit(canvas, target, p)
		"frost_nova":
			var feet := origin if frame < 5 else center + Vector2(-45, 78)
			var fade := 1 - smoothstep(0.65, 1, p)
			Spell._sprite(canvas, "ice", 2, feet, Vector2(310, 106) * (0.7 + p * 0.6), Vector2(0.5, 0.65), fade * 0.78)
			# Jagged ground fronts spread from the slam; defenses encase on the
			# confirmed release, matching their actual freeze rather than damage.
			for i in range(maxi(5, int(12 * detail))):
				var t := float(i) / maxf(1, int(12 * detail) - 1)
				var local := clampf(p * 4.0 - t * 1.3, 0, 1)
				if local <= 0:
					continue
				var anchor := feet.lerp(Vector2(290, feet.y + sin(i * 2.6) * 56), t)
				var scale := sin(minf(1.0, local * 2) * PI * 0.5)
				Spell._sprite(canvas, "ice", 1, anchor, Vector2(74, 115) * scale, Vector2(0.5, 0.90), fade * 0.76, sin(i * 5.1) * 0.18)
		"storm_surge":
			var fade := (1 - smoothstep(0.4, 1, p)) * (0.7 + sin(p * 65) * 0.2)
			var echo := bool(effect.get("aftershock", false))
			if echo:
				arc(canvas, target + Vector2(55, -174), target, p, Color("cdbaff"), fade, 5.0)
			arc(canvas, origin, target, p, Color("c697ff"), fade, 3.0 if echo else 4.0)
			# The tentacles feed the club; its head emits the return stroke.
			for tip in [Vector2(-6, -202), Vector2(113, -190)]:
				arc(canvas, center + tip, origin, p + tip.x, Color("ce8eff"), fade * 0.5, 1.6)
			for i in range(maxi(2, int(4 * detail))):
				var branch_target := target + Vector2(18, (i - 1.5) * 58)
				arc(canvas, origin.lerp(target, 0.38 + i * 0.12), branch_target, p + i * 0.2, Color("a7c9ff"), fade * 0.6, 1.8)
			Spell._sprite(canvas, "lightning", 1, target, Vector2(178, 165), Vector2(0.5, 0.7), fade * 0.88)
			Spell._sprite(canvas, "lightning", 3, center + Vector2(0, 77), Vector2(238, 95), Vector2(0.5, 0.5), fade * 0.65)


static func arc(canvas: CanvasItem, start: Vector2, end: Vector2, phase: float, color: Color, opacity: float, width: float) -> void:
	var axis := end - start
	var normal := axis.normalized().orthogonal()
	var points := PackedVector2Array()
	for i in range(17):
		var t := float(i) / 16.0
		var jag := sin(i * 8.17 + floor(phase * 18) * 1.7) * sin(PI * t) * 16.0
		points.append(start + axis * t + normal * jag)
	canvas.draw_polyline(points, Color(color, opacity * 0.18), width * 4, true)
	canvas.draw_polyline(points, Color(color, opacity * 0.85), width, true)
	canvas.draw_polyline(points, Color(0.94, 0.96, 1.0, opacity), maxf(1, width * 0.33), true)
