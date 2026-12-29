extends SceneTree
## Isolated --script check. The graphics path compares a shared impact buffer
## with separate buffers, then compares the spell fast path with an atlas mesh.
const Bolt = preload("res://src/presentation/art/bolt_visuals.gd")
const Spell = preload("res://src/presentation/art/spell_visuals.gd")
const Art = preload("res://src/presentation/art/game_art.gd")
var failures: Array[String] = []
var viewport: SubViewport
var canvas: Node2D
var shared := Bolt.new()
var reference := false
var detail := 1.0
var impacts: Array[Dictionary] = []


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
	game.free()
	if not DisplayServer.get_name().contains("headless"):
		await _check_pixels()
	for failure in failures:
		push_error(failure)
	app.get("audio").shutdown()
	print("[COMBAT DRAW] failures=", failures.size(), " display=", DisplayServer.get_name())
	quit(0 if failures.is_empty() else 1)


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
	viewport.free()


func _render() -> Image:
	canvas.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw
	return viewport.get_texture().get_image()


func _draw_fixture() -> void:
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
