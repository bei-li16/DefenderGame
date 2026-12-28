extends SceneTree
## Run via tools/measure_refresh.ps1. Each process exercises the real session's
## physics callback. --fixed-fps runs measure simulated cadence, never a monitor.
const TICKS := 180
const HZ := 30
const WINDOW := Vector2i(1280, 720)
var app: Node
var session: DefenderGameSession
var shot_ticks: Array[int] = []
var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	app = root.get_node("GameApp")
	var args := OS.get_cmdline_user_args()
	var headless := DisplayServer.get_name().contains("headless")
	if args.is_empty() or not args[0].is_valid_int() or (not headless and args.size() < 2) or app.save_service.base_directory != "user://automated-app-data":
		push_error("Use the refresh runner with an isolated --script profile")
		quit(2)
		return
	if not headless:
		# A minimized or obscured window can stop emitting frame_post_draw.
		# The scene timer still runs when focus loss pauses the battle.
		create_timer(30.0, true, false, true).timeout.connect(_timeout)
	var target := int(args[0])
	var row := {"physics_hz": Engine.physics_ticks_per_second, "cap": Engine.max_fps}
	if Engine.physics_ticks_per_second != HZ or int(app.content.rules.simulation_tick_rate) != HZ:
		failures.append("Expected both the project and game rules to use 30 Hz")
	if headless:
		row.kind = "fixed-fps"
		row.simulated_fps = target
		if not target in [60, 120, 144]:
			failures.append("Invalid simulation cadence")
	else:
		row.kind = "window"
		row.screens = DisplayServer.get_screen_count()
		if target < 0 or target >= int(row.screens):
			push_error("No such screen: " + str(target))
			quit(2)
			return
		# Move only the test window. The desktop refresh, resolution and GPU
		# preferences are never modified.
		var area := DisplayServer.screen_get_usable_rect(target)
		root.size = WINDOW
		root.position = area.position + (area.size - WINDOW) / 2
		if args.has("--vsync-off"):
			DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
		await process_frame
		await process_frame
		row.screen = DisplayServer.window_get_current_screen()
		row.screen_size = str(DisplayServer.screen_get_size(target))
		row.refresh_hz = DisplayServer.screen_get_refresh_rate(target)
		row.gpu = RenderingServer.get_video_adapter_name()
		row.driver = RenderingServer.get_current_rendering_driver_name()
		row.renderer = RenderingServer.get_current_rendering_method()
		row.vsync = DisplayServer.window_get_vsync_mode()
		var mobile := args.has("--mobile")
		if mobile:
			row.requested_gpu = int(args[-1])
		if row.screen != target or row.refresh_hz <= 0 or row.gpu.is_empty():
			failures.append("Wrong display, unknown display rate or missing GPU")
		if mobile and (row.renderer != "mobile" or row.driver != "vulkan"):
			failures.append("Optional Vulkan/Mobile run fell back to another renderer")
		elif not mobile and row.renderer != "gl_compatibility":
			failures.append("Expected the production Compatibility renderer")
		if row.cap != 60 or row.vsync != (DisplayServer.VSYNC_DISABLED if args.has("--vsync-off") else DisplayServer.VSYNC_ENABLED):
			failures.append("Unexpected frame cap or window VSync")
	app.set_process(false)
	app.settings.merge({"auto_fire": false, "quality": "high"}, true)
	app.current_stage_id = "stage_001"
	app.current_seed = 8301
	app.profile.tutorial_complete = true
	app.profile.current_weapon_id = "phantom_bow"
	app.profile.unlocked_weapons.append("phantom_bow")
	app.profile.upgrades.merge({"agility": 6, "multiple_arrows": 9}, true)
	var game := (load("res://scenes/gameplay.tscn") as PackedScene).instantiate()
	root.add_child(game)
	current_scene = game
	game.set_physics_process(false) # Keep the physical pointer out of the aim command.
	game.set_process_unhandled_input(false)
	session = game.get_node("GameSession")
	session.set_physics_process(false)
	session.logging_enabled = true
	session.events_produced.connect(_events)
	session.snapshot_changed.connect(_stop_at_target)
	# A single off-axis target keeps the stage running while the same five
	# bolts per volley fly across the screen, irrespective of frame cadence.
	session._model.spawn_queue.clear()
	session._model.spawn_queue.append({"enemy_id": "melee_basic", "tick": 1, "y_milli": 930000})
	await create_timer(1.0).timeout
	if not headless:
		await RenderingServer.frame_post_draw
	session.queue_command({"type": "aim", "x_milli": 1840000, "y_milli": 410000})
	session.queue_command({"type": "fire_started"})
	session.set_physics_process(true)
	var intervals: Array[int] = []
	var start := Time.get_ticks_usec()
	var previous := start
	while session._model.tick < TICKS and previous - start < 15000000:
		if headless:
			await process_frame
		else:
			await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		intervals.append(now - previous)
		previous = now
		if paused or session._model.status != "running" or (not headless and DisplayServer.window_get_current_screen() != target):
			failures.append("Window interrupted or stage ended early")
			break
	row.frames = intervals.size()
	row.ticks = session._model.tick
	row.arrows = shot_ticks.size()
	row.event_hash = session.replay_record().event_hash
	if row.ticks != TICKS or row.arrows != 450 or session._model.projectiles.is_empty():
		failures.append("Expected 180 physics ticks, 450 shots and visible projectiles")
	for i in shot_ticks.size():
		if shot_ticks[i] != 1 + 2 * floori(i / 5.0):
			failures.append("The phantom bow must fire five bolts every two ticks")
			break
	if headless:
		# The idle loop may start partway through the first physics period.
		if absi(intervals.size() - 6 * target) > ceili(float(target) / HZ) + 1:
			failures.append("Idle frame count inconsistent with --fixed-fps")
	else:
		intervals.sort()
		row.seconds = float(previous - start) / 1e6
		row.draw_fps = intervals.size() / row.seconds
		row.frame95_ms = intervals[floori(0.95 * (intervals.size() - 1))] / 1000.0
		row.ticks_per_second = row.ticks / row.seconds
		if absf(row.ticks_per_second - HZ) > 0.5 or row.draw_fps < 55.0 or row.draw_fps > 61.0 or row.frame95_ms > 25.0:
			failures.append("Measured simulation or frame times outside the acceptance range")
		_check_frame(row, args[1])
	row.failures = failures
	print("[REFRESH] ", JSON.stringify(row))
	paused = false
	game.free()
	app.audio.shutdown()
	quit(0 if failures.is_empty() else 1)


func _check_frame(row: Dictionary, path: String) -> void:
	# Read back only after the timed sample. A blank or placeholder texture
	# must not count as a working graphics device just because frames arrived.
	var picture := root.get_texture().get_image()
	if picture == null or picture.is_empty() or picture.get_size() != WINDOW:
		failures.append("No full-size frame on the requested display")
		return
	var colors := {}
	var lit := 0
	var samples := 0
	for y in range(110, WINDOW.y - 110, 13):
		for x in range(50, WINDOW.x - 50, 13):
			var pixel := picture.get_pixel(x, y)
			colors[pixel.to_rgba32()] = true
			lit += int(pixel.get_luminance() > 0.08)
			samples += 1
	row.scene_colors = colors.size()
	row.lit_ratio = float(lit) / samples
	if colors.size() < 128 or row.lit_ratio < 0.5:
		failures.append("Battlefield region appears blank")
	if picture.save_png(path) != OK:
		failures.append("Failed to save the final frame")


func _timeout() -> void:
	push_error("Refresh check timed out waiting for the graphical window")
	quit(2)


func _events(events: Array) -> void:
	for event in events:
		if event.type == "shot":
			shot_ticks.append(event.tick)


func _stop_at_target(_snapshot: Dictionary) -> void:
	if session._model.tick == TICKS:
		session.set_physics_process(false)
