extends RefCounted
## Authored frames, uniformly scaled. Foot pivots anchor changing silhouettes.
const Art = preload("res://src/presentation/art/game_art.gd")
const COLUMNS := 6
const ROWS := 4
const SETTINGS := {
	"snail": {"size": 140.0, "fps": 9.0, "floor": 36.0},
	"fist": {"size": 174.0, "fps": 8.0, "floor": 44.0},
	"tentacle": {"size": 148.0, "fps": 13.0, "floor": 38.0},
	"spike": {"size": 136.0, "fps": 13.0, "floor": 34.0},
	"mage": {"size": 164.0, "fps": 9.0, "floor": 43.0},
	"bat": {"size": 170.0, "fps": 14.0, "floor": 58.0},
	"dragon": {"size": 354.0, "fps": 8.0, "floor": 77.0},
	"giant": {"size": 332.0, "fps": 7.0, "floor": 84.0},
	"matron": {"size": 352.0, "fps": 8.0, "floor": 81.0},
}
static var _layouts: Dictionary = {}
static var _frames: Dictionary = {}
static var _bounds: Dictionary = {}


static func stage_sheets(enemy_ids: PackedStringArray) -> Dictionary:
	var required := {}
	for id in enemy_ids:
		if Art.CREATURES.has(id):
			required[Art.CREATURES[id]["art"]] = true
		if id == "fast_raider":
			required["spike"] = true
	return required


static func retain_sheets(required: Dictionary) -> void:
	# Release both owners before requesting new sheets. The guide also uses
	# this cache, but its portraits must not pin three unused boss atlases.
	for art in SETTINGS:
		if not required.has(art):
			_frames.erase(art)
			Art.release_texture("anim_" + art)


static func prepare_stage(enemy_ids: PackedStringArray) -> void:
	var required := stage_sheets(enemy_ids)
	retain_sheets(required)
	for art in SETTINGS:
		if required.has(art):
			Art.texture("anim_" + art)
			# Parse the layout and resolve the walking cycle before the first spawn.
			rectangle(art, 0, 0, Vector2.ZERO)
			for frame in COLUMNS:
				cell(art, 0, frame)


static func cell(art: String, row: int, frame: int) -> AtlasTexture:
	var index := clampi(row, 0, ROWS - 1) * COLUMNS + clampi(frame, 0, COLUMNS - 1)
	if not _frames.has(art):
		var cells: Array[AtlasTexture] = []
		cells.resize(ROWS * COLUMNS)
		_frames[art] = cells
	if _frames[art][index] != null:
		return _frames[art][index]
	var texture := Art.texture("anim_" + art)
	var entry: Array = layout(art)["rects"][index]
	var source := Rect2(float(entry[0]), float(entry[1]), float(entry[2]), float(entry[3]))
	var inset := Vector2.ONE / texture.get_size() * 0.5
	_frames[art][index] = Art.region("anim_" + art, Rect2(source.position / texture.get_size() + inset, source.size / texture.get_size() - inset * 2.0))
	return _frames[art][index]


static func layout(art: String) -> Dictionary:
	if _layouts.is_empty():
		_layouts = JSON.parse_string(FileAccess.get_file_as_string("res://Gamematerials/Creatures/animation-layouts.json"))
	return _layouts[art]


static func pivot(art: String, row: int, frame: int) -> Vector2:
	var entry: Array = layout(art)["pivots"][clampi(row, 0, 3) * COLUMNS + clampi(frame, 0, 5)]
	return Vector2(float(entry[0]), float(entry[1]))


static func rectangle(art: String, row: int, frame: int, center: Vector2) -> Rect2:
	# Store the authored offset and dimensions, never a world position.
	# At most ROWS * COLUMNS rectangles per creature sheet.
	if not _bounds.has(art):
		var size := float(SETTINGS[art]["size"])
		var sheet := layout(art)
		var bounds: Array[Rect2] = []
		for i in range(ROWS * COLUMNS):
			var entry: Array = sheet["rects"][i]
			var point: Array = sheet["pivots"][i]
			var offset := Vector2(float(point[0]), float(point[1])) * size
			var dimensions := Vector2(float(entry[2]), float(entry[3])) * size / float(sheet["unit"])
			bounds.append(Rect2(-offset, dimensions))
		_bounds[art] = bounds
	var index := clampi(row, 0, ROWS - 1) * COLUMNS + clampi(frame, 0, COLUMNS - 1)
	var rect: Rect2 = _bounds[art][index]
	rect.position += center + Vector2(0, float(SETTINGS[art]["floor"]))
	return rect


static func visual_center(art: String, center: Vector2) -> Vector2:
	# Set the body back as a boss closes on the wall, leaving room for its
	# authored extended claw/fist/club to meet the parapet instead of clipping.
	if art in ["dragon", "giant", "matron"]:
		return center + Vector2(clampf((550.0 - center.x) / 160.0, 0, 1) * 42.0, 0)
	return center


static func death_seconds(enemy: Dictionary) -> float:
	return 1.85 if enemy.get("tags", []).has("boss") else 1.1


static func attack_seconds(enemy: Dictionary) -> float:
	return minf(0.34, float(enemy.get("attack_interval_ticks", 25)) / 30.0 * 0.48)


static func special_windup(enemy: Dictionary) -> float:
	var remaining := int(enemy.get("aftershock_ticks", 0))
	if remaining <= 0:
		remaining = int(enemy.get("special_interval_ticks", 0)) - int(enemy.get("special_counter", 0))
	if remaining <= 0 or remaining > 30 or int(enemy.get("stun_ticks", 0)) > 0:
		return 0.0
	return maxf(0.001, float(30 - remaining) / 30.0)


static func _write_pose(out: Dictionary, row: int, frame: int, state: String, progress: float) -> Dictionary:
	out.row = row
	out.frame = frame
	out.state = state
	out.progress = progress
	return out


# Callers that keep a pose get an independent value. The renderer consumes
# one pose at a time and can pass its own scratch dictionary for the frame.
static func pose(actor: Dictionary, out: Dictionary = {}) -> Dictionary:
	var enemy: Dictionary = actor["enemy"]
	var art := str(actor["definition"]["art"]) if actor.has("definition") else str(Art.creature(enemy)["art"])
	var boss: bool = actor["boss"] if actor.has("boss") else enemy.get("tags", []).has("boss")
	if actor.has("death"):
		var collapse := 1.1 if boss else 0.64
		return _write_pose(out, 3, mini(5, int(float(actor["death"]) / collapse * 6.0)), "death", float(actor["death"]) / death_seconds(enemy))
	if float(actor.get("special", 0.0)) > 0.0:
		var progress := 1.0 - float(actor["special"]) / float(actor.get("release_seconds", 0.85))
		return _write_pose(out, 2, 3 if progress < 0.24 else (4 if progress < 0.68 else 5), "special", progress)
	if boss:
		var windup := special_windup(enemy)
		if windup > 0.0:
			return _write_pose(out, 2, mini(2, int(windup * 3.0)), "special_windup", windup)
	if float(actor.get("attack", 0.0)) > 0.0:
		var progress := clampf(1.0 - float(actor["attack"]) / attack_seconds(enemy), 0.0, 1.0)
		return _write_pose(out, 1, mini(5, 3 + int(progress * 3.0)), "attack", progress)
	var moving := int(enemy["x_milli"]) > int(enemy.get("attack_x_milli", 350000))
	if not moving:
		var anticipation_ticks := mini(10, int(enemy.get("attack_interval_ticks", 25)) / 2)
		var cooldown := int(enemy.get("attack_cooldown", 25))
		if cooldown <= anticipation_ticks:
			var progress := clampf(1.0 - float(cooldown) / maxf(1.0, anticipation_ticks), 0, 1)
			return _write_pose(out, 1, mini(2, int(progress * 3.0)), "attack_windup", progress)
	if not boss and float(actor.get("hurt", 0.0)) > 0.0:
		return _write_pose(out, 2, mini(5, int((1.0 - float(actor["hurt"]) / 0.24) * 6.0)), "hurt", 0.0)
	var phase := fposmod(float(actor["clock"]) * float(SETTINGS[art]["fps"]), 6.0)
	return _write_pose(out, 0, int(phase) if moving or art == "bat" else 0, "walk" if moving else "idle", phase / 6.0)
