extends Node
## Entry scene only for the isolated instrumented Release built by
## tools/measure_release.ps1. Never installed in the distributed game.
const Motion = preload("res://src/presentation/art/creature_animation.gd")
var game: Node
var session: Node
var phase := ""
var simulation: Array[int] = []
var counts := {}
var report := []
var base := OS.get_executable_path().get_base_dir()
var measuring := false
var repeat := 0


func _ready() -> void:
	process_mode = PROCESS_MODE_ALWAYS
	call_deferred("_run")


func _run() -> void:
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	for iteration in range(3):
		repeat = iteration
		var slot_result: Dictionary = GameApp.switch_save_slot(iteration + 1)
		if not slot_result.get("ok", false):
			push_error("Failed to switch benchmark slot")
			get_tree().quit(2)
			return
		GameApp.settings.merge({"quality": "high", "auto_fire": false}, true)
		GameApp.current_seed = 8301
		GameApp.current_stage_id = "stage_001"
		var menu_start := Time.get_ticks_usec()
		var menu := (load("res://scenes/main_menu.tscn") as PackedScene).instantiate()
		add_child(menu)
		await _sample("menu", menu_start)
		menu.queue_free()
		await get_tree().process_frame
		for kind in ["normal", "dense", "spells", "boss"]:
			var battle_start := Time.get_ticks_usec()
			_make_battle(kind)
			await _sample(kind, battle_start)
			if kind == "boss":
				game.call("_show_pause")
				await _sample("pause")
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MINIMIZED)
				await _sample("minimized")
				DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
				game.call("_resume_game")
			game.queue_free()
			session = null
			game = null
			await get_tree().process_frame
			await get_tree().process_frame
	GameApp.audio.shutdown()
	get_tree().quit()


func _make_battle(kind: String) -> void:
	phase = kind
	var profile: Dictionary = GameApp.call("_default_profile")
	profile["tutorial_complete"] = true
	if kind != "normal":
		profile["upgrades"].merge({"agility": 6, "multiple_arrows": 9, "mana_capacity": 20, "magic_tower": 2, "lava_moat": 2}, true)
		profile["current_weapon_id"] = "phantom_bow"
		profile["unlocked_weapons"].append("phantom_bow")
		for skill in GameApp.content.rules["skills"]:
			profile["upgrades"][skill["upgrade_id"]] = 1
			if int(skill["tier"]) == 3:
				profile["equipped_skills"][skill["element"]] = skill["id"]
	GameApp.profile = profile
	game = (load("res://scenes/gameplay.tscn") as PackedScene).instantiate()
	add_child(game)
	game.set_physics_process(false)
	session = game.get("session")
	session.set_physics_process(false)
	var model = session.get("_model")
	model.spawn_queue.clear()
	var roster := PackedStringArray()
	var number := 100 if kind == "dense" else (8 if kind == "normal" else 18)
	for i in range(number):
		var id := str(["fast_raider", "melee_basic", "armored_guard", "sky_harrier"][i % 4])
		if kind == "boss" and i == 0:
			id = "ember_warlord"
		if not roster.has(id):
			roster.append(id)
		model.spawn_queue.append({"enemy_id": id, "tick": 1, "y_milli": 180000 + (i * 137 % 690) * 1000})
	# The injected waves replace the actual stage_001 roster after _ready.
	# Include the replacement sheets in entryMs, never lazy-load in _draw.
	Motion.prepare_stage(roster)
	model.step([])
	for i in range(model.enemies.size()):
		var enemy: Dictionary = model.enemies[i]
		enemy.merge({"x_milli": 940000 + (i * 97 % 940) * 1000, "hp": 1000000, "max_hp": 1000000}, true)
		if enemy["tags"].has("boss"):
			enemy["special_interval_ticks"] = 60
			enemy["y_milli"] = 500000
	session.call("queue_command", {"type": "fire_started"})


func _physics_process(delta: float) -> void:
	if session == null or get_tree().paused:
		return
	var model = session.get("_model")
	var tick := int(model.tick)
	session.call("queue_command", {"type": "aim", "x_milli": 1740000, "y_milli": 540000 + int(sin(tick * 0.11) * 250000)})
	if phase == "spells" and tick in [31, 38, 45]:
		var element := str(["fire", "ice", "lightning"][(tick - 31) / 7])
		session.call("queue_command", {"type": "cast_skill", "skill_id": GameApp.profile["equipped_skills"][element], "x_milli": 1500000, "y_milli": 540000})
	var start := Time.get_ticks_usec()
	session.call("_physics_process", delta)
	if measuring:
		simulation.append(Time.get_ticks_usec() - start)
		counts["peak_arrows"] = maxi(counts.get("peak_arrows", 0), model.projectiles.size())
		counts["enemies"] = model.enemies.size()
		counts["mana"] = model.mana


func _save(name: String, value: String) -> void:
	var file := FileAccess.open(base.path_join(name), FileAccess.WRITE)
	file.store_string(value)
	file.close()


func _sample(kind: String, requested_at: int = 0) -> void:
	var entry_ms := 0.0
	var warmup_max := 0
	if requested_at != 0:
		await RenderingServer.frame_post_draw
		entry_ms = (Time.get_ticks_usec() - requested_at) / 1000.0
	# Scene construction, screenshot encoding and catch-up ticks can consume
	# the delta of a SceneTreeTimer. Measure a real second after first paint.
	var warmup := Time.get_ticks_usec()
	var previous := warmup
	while previous - warmup < 1000000:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		warmup_max = maxi(warmup_max, now - previous)
		previous = now
	simulation.clear()
	counts = {}
	var frames: Array[int] = []
	var calls := 0
	_save("phase", str(repeat, "-", kind))
	var start := Time.get_ticks_usec()
	var last := start
	measuring = true
	while last - start < 2500000:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		frames.append(now - last)
		calls += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		last = now
	measuring = false
	_save("phase", "")
	simulation.sort()
	frames.sort()
	report.append({"round": repeat, "phase": kind, "window": str(DisplayServer.window_get_size()), "mode": DisplayServer.window_get_mode(),
		"entryMs": entry_ms, "warmupMax": warmup_max / 1000.0, "drawCalls": float(calls) / frames.size(),
		"vsync": DisplayServer.window_get_vsync_mode(), "nodes": get_tree().get_node_count(), "fps": frames.size() * 1e6 / (last - start),
		"frame95": frames[int((frames.size() - 1) * 0.95)] / 1000.0, "frame99": frames[int((frames.size() - 1) * 0.99)] / 1000.0,
		"frameMax": frames.max() / 1000.0, "static": OS.get_static_memory_usage(), "ticks": simulation.size(), "counts": counts,
		"step95": 0 if simulation.is_empty() else simulation[int((simulation.size() - 1) * 0.95)] / 1000.0})
	_save("frames.json", JSON.stringify(report))
	if repeat == 0 and kind != "minimized":
		# Idle pause has no outstanding redraw. Request the screenshot frame
		# after sampling, otherwise frame_post_draw may never arrive.
		if kind == "pause":
			game.queue_redraw()
		await RenderingServer.frame_post_draw
		get_viewport().get_texture().get_image().save_png(base.path_join(kind + ".png"))
