extends SceneTree
## Isolated --script check. The graphics path compares a shared impact buffer
## with separate buffers, then compares the spell fast path with an atlas mesh.
const Bolt = preload("res://src/presentation/art/bolt_visuals.gd")
const Spell = preload("res://src/presentation/art/spell_visuals.gd")
const Art = preload("res://src/presentation/art/game_art.gd")
const Creatures = preload("res://src/presentation/art/creature_visuals.gd")
const Effects = preload("res://src/presentation/art/creature_effects.gd")
var failures: Array[String] = []
var viewport: SubViewport
var canvas: Node2D
var shared := Bolt.new()
var reference := false
var detail := 1.0
var impacts: Array[Dictionary] = []
var crowd := Creatures.new()
var checking_shadows := false


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var app := root.get_node("GameApp")
	app.set_process(false)
	var game := (load("res://scenes/gameplay.tscn") as PackedScene).instantiate()
	var entry := {"text": "-51", "font_size": 20}
	var line: TextLine = game.call("_float_layout", entry)
	if line != game.call("_float_layout", entry.duplicate()):
		failures.append("Identical damage labels should share shaping")
	if line == game.call("_float_layout", {"text": "-51", "font_size": 26}):
		failures.append("A heavier label reused a smaller font")
	for amount in 62:
		game.call("_float_layout", {"text": "+%d" % amount, "font_size": 20})
	var newest: TextLine = game.call("_float_layout", {"text": "+61", "font_size": 20})
	game.call("_float_layout", {"text": "+62", "font_size": 20})
	if game.get("_float_layouts").size() != 64 or newest != game.call("_float_layout", {"text": "+61", "font_size": 20}) or line == game.call("_float_layout", entry):
		failures.append("A cache miss should evict only the oldest layout")
	for amount in 500:
		game.call("_float_layout", {"text": "-%d" % amount, "font_size": 20})
		if game.get("_float_layouts").size() > 64:
			failures.append("Unbounded damage layout cache")
			break
	_check_damage_positions(game)
	game.free()
	if not DisplayServer.get_name().contains("headless"):
		await _check_pixels()
	for failure in failures:
		push_error(failure)
	app.get("audio").shutdown()
	print("[COMBAT DRAW] failures=", failures.size(), " display=", DisplayServer.get_name())
	quit(0 if failures.is_empty() else 1)


func _check_damage_positions(game: Node) -> void:
	# Compare the one-pass layout with the original row-by-row search.
	var rng := RandomNumberGenerator.new()
	rng.seed = 8301
	var labels: Array[Dictionary] = game.get("floating_texts")
	for i in 256:
		labels.clear()
		var position := Vector2(rng.randf_range(270, 1940), rng.randf_range(860, 960) if i % 2 else rng.randf_range(160, 860))
		var expected := Vector2(clampf(position.x, 335, 1830), clampf(position.y - 38, 220, 875))
		for j in i % 33:
			labels.append({"x": expected.x + rng.randi_range(-105, 105), "y": expected.y + rng.randi_range(-65, 115), "age": (i % 33 - 1 - j) * 0.035})
		for attempt in 4:
			var overlaps := false
			for item in labels:
				if item.age < 0.93 and absf(item.x - expected.x) < 96 and absf(item.y - expected.y) < 27:
					overlaps = true
					break
			if not overlaps:
				break
			expected.y += 29
			if expected.y > 890:
				expected.y = position.y - 88
		if game.call("_damage_position", position) != expected:
			failures.append("Damage label position changed at sample %d" % i)
			break


func _check_pixels() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(640, 384)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	canvas = Node2D.new()
	canvas.draw.connect(_draw_fixture)
	viewport.add_child(canvas)
	for i in 8:
		impacts.append({"direction": Vector2.from_angle(0.42 * i), "armored": i >= 4, "flags": i % 4,
			"weapon_id": Bolt.ROWS.keys()[i % 4], "position": Vector2(78 + (i % 4) * 158, 52 + (i / 4) * 96)})
	for quality in [1.0, 0.45, 0.7, 1.0]:
		detail = quality
		reference = true
		var expected := await _render()
		reference = false
		var actual := await _render()
		var area := Rect2i(0, 0, 640, 192)
		if expected.get_region(area).get_data() != actual.get_region(area).get_data():
			failures.append("Impact geometry changed at detail %s" % quality)
		if shared._spark_points.size() != maxi(3, int(9 * detail)) * 2 or shared._spark_colors.size() != maxi(3, int(9 * detail)):
			failures.append("Impact buffers failed to track detail %s" % quality)
		# Allow subpixel rounding when comparing mesh and rectangle UVs.
		for i in 3:
			var brightness := 0.0
			var error := 0.0
			for y in range(200, 380, 4):
				for x in range(10 + i * 210, 210 + i * 210, 4):
					var color := expected.get_pixel(x, y)
					var delta := actual.get_pixel(x, y) - color
					error += absf(delta.r) + absf(delta.g) + absf(delta.b)
					brightness += color.r + color.g + color.b
			if brightness < 1.0 or error > brightness * 0.01:
				failures.append("Wrong atlas region or pivot for %s, RGB error %s/%s" % [Spell.ELEMENTS[i], error, brightness])
	await _check_shadows()
	viewport.free()


func _check_shadows() -> void:
	checking_shadows = true
	var enemies := []
	for i in 18:
		enemies.append({"entity_id": i + 1, "enemy_id": "melee_basic", "tags": [],
			"x_milli": 60000 + (i % 6) * 102000, "y_milli": 24000 + (i / 6) * 105000})
	# Grow and shrink the batch and return to the individual mesh path.
	# Include a newly spawned row to check per-instance alpha.
	for count in [8, 18, 9, 3]:
		crowd.sync(enemies.slice(0, count))
		crowd.advance(0.06)
		reference = true
		var expected := await _render()
		reference = false
		var actual := await _render()
		var difference := 0.0
		var shadow := 0.0
		for y in range(0, 340, 2):
			for x in range(0, 640, 2):
				var value := expected.get_pixel(x, y).r
				difference += absf(actual.get_pixel(x, y).r - value)
				shadow += 1.0 - value
		if shadow < 10 or difference > shadow * 0.03:
			failures.append("Shadow mismatch at %d actors: %s/%s" % [count, difference, shadow])


func _render() -> Image:
	canvas.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()


func _draw_fixture() -> void:
	if checking_shadows:
		canvas.draw_rect(Rect2(0, 0, 640, 384), Color.WHITE)
		if not reference:
			var batched := crowd.draw_shadows(canvas)
			if batched != (crowd.actors.size() >= Creatures.SHADOW_BATCH_MIN):
				failures.append("Wrong shadow path")
			if batched:
				return
		for id in crowd.actors:
			var actor: Dictionary = crowd.actors[id]
			Effects.shadow(canvas, actor.position + Vector2(0, 36), 140.0 * 0.28, minf(1.0, actor.age / 0.12))
		return
	canvas.draw_rect(Rect2(0, 0, 640, 384), Color.BLACK)
	for effect in impacts:
		var brush := Bolt.new() if reference else shared
		brush.impact(canvas, effect, 0.22, detail)
	for i in 3:
		var element: String = Spell.ELEMENTS[i]
		var anchor := Vector2(110 + i * 210, 322)
		var size := Vector2(157, 141)
		var pivot := Vector2(0.48, 0.79)
		if reference:
			Art.draw_sprite(canvas, Spell.cell(element, 1), anchor + (Vector2(0.5, 0.5) - pivot) * size, size, 0, Color(1, 1, 1, 0.8))
		else:
			Spell._sprite(canvas, element, 1, anchor, size, pivot, 0.8)
