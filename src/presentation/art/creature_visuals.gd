extends RefCounted
## Read-only presentation: authored frames, authoritative release events,
## independent actor clocks and bounded corpses. No combat RNG.
const Art = preload("res://src/presentation/art/game_art.gd")
const Motion = preload("res://src/presentation/art/creature_animation.gd")
const Effects = preload("res://src/presentation/art/creature_effects.gd")
const CORPSE_LIMIT := 48
const SHADOW_BATCH_MIN := 8
const EMPTY_TAGS := []
var actors: Dictionary = {}
var retired: Array[Dictionary] = []
var _bosses: Array[Dictionary] = []
var _generation := 0
var _shadows: MultiMesh
var _draw_pose: Dictionary = {}


func has_boss() -> bool:
	return not _bosses.is_empty()


func sync(enemies: Array) -> void:
	_generation += 1
	_bosses.clear()
	for enemy in enemies:
		var id := int(enemy["entity_id"])
		var target := Vector2(float(enemy["x_milli"]), float(enemy["y_milli"])) / 1000.0
		if not actors.has(id):
			actors[id] = {"clock": float(id % 17) * 0.19, "attack": 0.0, "special": 0.0, "hurt": 0.0, "flash": 0.0, "age": 0.0, "position": target}
			actors[id]["enemy"] = {"entity_id": id}
		var actor: Dictionary = actors[id]
		actor["generation"] = _generation
		if actor["position"] == target:
			actor["blend"] = 1.0
		else:
			actor["from"] = actor["position"]
			actor["blend"] = 0.0
		actor["target"] = target
		# Keep animation state writable and separate from the core. Reuse it
		# across snapshots, including tags unless the source content changed.
		var local: Dictionary = actor["enemy"]
		var tags: Array = enemy.get("tags", EMPTY_TAGS)
		if local.get("enemy_id") != enemy.get("enemy_id", "") or local.get("tags") != tags:
			actor["cell_index"] = -1
			local["enemy_id"] = enemy.get("enemy_id", "")
			local["tags"] = tags.duplicate()
			actor["definition"] = Art.creature(enemy)
			actor["boss"] = tags.has("boss")
			var art := str(actor["definition"]["art"])
			var settings: Dictionary = Motion.SETTINGS[art]
			actor["shadow_width"] = float(settings["size"]) * 0.28
			actor["feet_offset"] = Vector2(0, float(settings["floor"]))
			# Bat wings rise above the torso. Keep its bar tied to the body.
			var height := 0.62 if art == "bat" else 0.85
			actor["bar_offset"] = float(settings["floor"]) - float(settings["size"]) * height - 8.0
		if actor["boss"]:
			_bosses.append(actor)
			local["boss_phase"] = enemy.get("boss_phase", 1)
			local["aftershock_ticks"] = enemy.get("aftershock_ticks", 0)
			local["special"] = enemy.get("special", "")
			local["special_interval_ticks"] = enemy.get("special_interval_ticks", 0)
			local["special_counter"] = enemy.get("special_counter", 0)
		local["haste_ticks"] = enemy.get("haste_ticks", 0)
		local["x_milli"] = enemy.x_milli
		local["y_milli"] = enemy.y_milli
		local["attack_x_milli"] = enemy.get("attack_x_milli", 350000)
		local["attack_interval_ticks"] = enemy.get("attack_interval_ticks", 25)
		local["attack_cooldown"] = enemy.get("attack_cooldown", 25)
		local["freeze_ticks"] = enemy.get("freeze_ticks", 0)
		local["stun_ticks"] = enemy.get("stun_ticks", 0)
		local["slow_ticks"] = enemy.get("slow_ticks", 0)
		local["slow_permille"] = enemy.get("slow_permille", 1000)
	# IDs are unique in a snapshot. Only copy the key set after removals.
	if actors.size() != enemies.size():
		for id in actors.keys():
			if actors[id]["generation"] != _generation:
				actors.erase(id)


func event(value: Dictionary) -> void:
	var id := int(value.get("entity_id", -1))
	if not actors.has(id) or actors[id].get("dead", false):
		return
	var actor: Dictionary = actors[id]
	match str(value.get("type", "")):
		"damage", "hit":
			var source := str(value.get("source", "arrow"))
			actor["damage_source"] = source
			if source == "poison" or source == "burn":
				return
			if value.get("type") == "hit":
				actor["impact"] = Vector2(float(value.get("vx_milli", 1)), float(value.get("vy_milli", 0))).normalized()
				actor["power"] = value.get("power", false)
			actor["flash"] = 0.09
			# Rapid arrows must not pin the actor in hurt frame zero.
			if float(actor["hurt"]) <= 0.0:
				actor["hurt"] = 0.24
		"wall_damage":
			if str(value.get("source", "enemy")) != "boss_special":
				actor["attack"] = Motion.attack_seconds(actor["enemy"])
		"boss_special":
			# Leave room to visibly raise the club again during the echo warning.
			actor["release_seconds"] = 0.34 if int(value.get("aftershock_ticks", 0)) > 0 else 0.85
			actor["special"] = actor["release_seconds"]
			actor["attack"] = 0.0
		"boss_phase":
			actor["phase_start"] = actor["age"]
		"death":
			actor["dead"] = true
			var corpse := actor.duplicate(true)
			corpse["death"] = 0.0
			retired.append(corpse)
			while retired.size() > CORPSE_LIMIT:
				retired.pop_front()


func advance(delta: float) -> void:
	for id in actors:
		var actor: Dictionary = actors[id]
		var enemy: Dictionary = actor["enemy"]
		if actor["blend"] < 1.0:
			actor["blend"] = minf(1.0, float(actor["blend"]) + delta * 30.0)
			actor["position"] = (actor["from"] as Vector2).lerp(actor["target"], float(actor["blend"]))
		actor["age"] = float(actor["age"]) + delta
		if actor["flash"] > 0.0:
			actor["flash"] = maxf(0.0, float(actor["flash"]) - delta)
		if int(enemy.get("freeze_ticks", 0)) > 0 or int(enemy.get("stun_ticks", 0)) > 0:
			continue
		var speed := float(enemy.get("slow_permille", 1000)) / 1000.0 if int(enemy.get("slow_ticks", 0)) > 0 else 1.0
		if int(enemy["haste_ticks"]) > 0:
			speed *= 1.25
		actor["clock"] = float(actor["clock"]) + delta * speed
		# Slow affects gait only. Recovery follows the real attack interval.
		if actor.attack > 0.0:
			actor.attack = maxf(0.0, actor.attack - delta)
		if actor.special > 0.0:
			actor.special = maxf(0.0, actor.special - delta)
		if actor.hurt > 0.0:
			actor.hurt = maxf(0.0, actor.hurt - delta)
	for index in range(retired.size() - 1, -1, -1):
		retired[index]["death"] = float(retired[index]["death"]) + delta
		if float(retired[index]["death"]) >= Motion.death_seconds(retired[index]["enemy"]):
			retired.remove_at(index)


func draw_ground(canvas: CanvasItem, detail: float) -> void:
	for actor in _bosses:
		Effects.telegraph(canvas, actor, detail)


func draw_shadows(canvas: CanvasItem) -> bool:
	# Crowds share one ground layer. The animation and health passes still
	# use depth order. Keep corpses, bosses and small groups on their own path.
	var count := actors.size() - _bosses.size()
	if count < SHADOW_BATCH_MIN:
		return false
	if _shadows == null:
		_shadows = MultiMesh.new()
		_shadows.transform_format = MultiMesh.TRANSFORM_2D
		_shadows.use_colors = true
		_shadows.mesh = Effects.shadow_mesh()
	if count > _shadows.instance_count:
		_shadows.instance_count = nearest_po2(count)
	var index := 0
	for id in actors:
		var actor: Dictionary = actors[id]
		if actor.boss or actor.get("dead", false):
			continue
		var feet: Vector2 = actor.position + actor.feet_offset
		var width: float = actor.shadow_width
		_shadows.set_instance_transform_2d(index, Transform2D(0, Vector2.ONE * width, 0, feet))
		_shadows.set_instance_color(index, Color(0.025, 0.02, 0.04, minf(1.0, actor.age / 0.12) * 0.3))
		index += 1
	_shadows.visible_instance_count = index
	canvas.draw_multimesh(_shadows, null)
	return true


func draw_enemy(canvas: CanvasItem, enemy: Dictionary, batched_shadows: bool = false) -> Vector2:
	# The draw list and actor table are synced from the same snapshot.
	var actor: Dictionary = actors[int(enemy["entity_id"])]
	if not actor.get("dead", false):
		_draw_actor(canvas, actor, batched_shadows and not actor.boss)
	return actor["position"]


func draw_retired(canvas: CanvasItem) -> void:
	for actor in retired:
		_draw_actor(canvas, actor)


func _draw_actor(canvas: CanvasItem, actor: Dictionary, shadow_drawn: bool = false) -> void:
	var enemy: Dictionary = actor["enemy"]
	var definition: Dictionary = actor["definition"]
	var art := str(definition["art"])
	var center: Vector2 = Motion.visual_center(art, actor["position"]) if actor["boss"] else actor["position"]
	var pose := Motion.pose(actor, _draw_pose)
	var tint: Color = definition.get("tint", Color.WHITE)
	var alpha := minf(1.0, float(actor["age"]) / 0.12)
	if actor.has("death"):
		alpha = 1.0 - smoothstep(0.66, 1.0, float(pose["progress"]))
	elif float(actor.get("flash", 0.0)) > 0.0:
		var flash := float(actor["flash"]) / 0.09
		tint = tint.lerp(Color(1.75, 1.5, 1.35), flash * (0.32 if actor["boss"] else 0.64))
		if pose["state"] == "hurt" and actor.get("damage_source") == "arrow" and int(enemy["freeze_ticks"]) == 0:
			var direction: Vector2 = actor.get("impact", Vector2.RIGHT)
			center += direction * sin(flash * PI) * (5 if actor.get("power", false) else 2)
	if int(enemy.get("freeze_ticks", 0)) > 0 and not actor.has("death"):
		tint = tint.lerp(Color(0.4, 0.8, 1.3), 0.55)
	tint.a = alpha
	var feet: Vector2 = center + actor.feet_offset
	if not shadow_drawn:
		Effects.shadow(canvas, feet, actor.shadow_width, alpha)
	# Animation advances at 7–14 fps. Reuse the local bounds and sheet
	# selection while the same pose interpolates between physics ticks.
	var index := int(pose.row) * Motion.COLUMNS + int(pose.frame)
	if actor["cell_index"] != index:
		actor["cell_index"] = index
		actor["cell"] = Motion.cell(art, pose.row, pose.frame)
		actor["bounds"] = Motion.rectangle(art, pose.row, pose.frame, Vector2.ZERO)
	var rect: Rect2 = actor["bounds"]
	rect.position += center
	var cell: AtlasTexture = actor["cell"]
	canvas.draw_texture_rect_region(cell.atlas, rect, cell.region, tint, false, false)
	if actor.has("death"):
		Effects.collapse(canvas, actor, feet, art)
	else:
		Effects.accent(canvas, actor, pose, rect, art)
