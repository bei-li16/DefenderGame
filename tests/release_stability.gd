extends Node
## Autoload only in the disposable Release built by measure_stability.ps1.
## Real scene changes, rendering, audio, combat and saves. Synthetic waves keep
## the same load alive for every sample. This is not a progression benchmark.
const Art = preload("res://src/presentation/art/game_art.gd")
const Motion = preload("res://src/presentation/art/creature_animation.gd")
const PHASES := ["normal", "dense", "spells", "boss"]
const BOSSES := ["ember_warlord", "frost_titan", "storm_matron"]
const ELEMENTS := ["fire", "ice", "lightning"]
const STALL_USEC := 33333
var base := OS.get_executable_path().get_base_dir()
var cycle := 0
var phase := ""
var key := ""
var session: DefenderGameSession
var records: Array[Dictionary] = []
var spikes: Array[Dictionary] = []
var steps: Array[int] = []
var specials: Array[int] = []
var frame_steps := 0
var frame_cpu := 0
var frame_events := 0
var recent_action := ""
var action_tick := -1000
var peak_arrows := 0
var special_count := 0
var casts := {}
var last_idle := 0
var last_pre_draw := 0
var failed := false
var departed: Array[WeakRef] = []
var menu_connections := -1


func _ready() -> void:
	process_mode = PROCESS_MODE_ALWAYS
	if OS.has_feature("editor") or not GameApp.initialized_ok or GameApp.save_service.base_directory != base.path_join("savedata") or not FileAccess.file_exists(base.path_join("stability.json")):
		_fail("Expected a fresh isolated portable Release")
		return
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED)
	DisplayServer.window_set_size(Vector2i(1920, 1080))
	GameApp.settings.merge({"quality": "high", "auto_fire": false}, true)
	_profile("normal")
	get_tree().process_frame.connect(func() -> void: last_idle = Time.get_ticks_usec())
	RenderingServer.frame_pre_draw.connect(func() -> void: last_pre_draw = Time.get_ticks_usec())
	_run()


func _run() -> void:
	var options: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(base.path_join("stability.json")))
	var start := Time.get_ticks_usec()
	for index in int(options.cycles):
		cycle = index
		for kind in PHASES:
			if index > 0 or kind != "normal":
				_profile(kind)
				start = Time.get_ticks_usec()
				GameApp.return_to_menu()
				await get_tree().scene_changed
			await _window("menu-" + kind, start, 1.0)
			if failed:
				return
			departed.append(weakref(get_tree().current_scene))
			start = Time.get_ticks_usec()
			var id := "stage_%03d" % GameApp.profile.highest_unlocked_stage
			if not GameApp.start_stage(id, 8301).get("ok", false):
				_fail("Could not start " + id)
				return
			await get_tree().scene_changed
			_inject_wave(kind)
			await _window(kind, start, float(options.seconds))
			if failed:
				return
			departed.append(weakref(get_tree().current_scene))
			departed.append(weakref(session))
			departed.append(weakref(session._model))
			session = null
		_save("frames.json", JSON.stringify(records))
		_save("spikes.json", JSON.stringify(spikes))
	_profile("normal")
	start = Time.get_ticks_usec()
	GameApp.return_to_menu()
	await get_tree().scene_changed
	await _window("menu-final", start, 1.0)
	_save("frames.json", JSON.stringify(records))
	_save("spikes.json", JSON.stringify(spikes))
	GameApp.audio.shutdown()
	get_tree().quit(2 if failed else 0)


func _profile(kind: String) -> void:
	var profile := GameApp._default_profile()
	profile.tutorial_complete = true
	if kind != "normal":
		profile.highest_unlocked_stage = 10 * (1 + cycle % 3) if kind == "boss" else (20 if kind == "spells" else 10)
		profile.upgrades.merge({"agility": 6, "multiple_arrows": 9, "mana_capacity": 20, "magic_tower": 2, "lava_moat": 2}, true)
		profile.current_weapon_id = "phantom_bow"
		profile.unlocked_weapons.append("phantom_bow")
		for skill in GameApp.content.rules.skills:
			profile.upgrades[skill.upgrade_id] = 1
			if int(skill.tier) == 3:
				profile.equipped_skills[skill.element] = skill.id
	GameApp.profile = profile


func _inject_wave(kind: String) -> void:
	var battle := get_tree().current_scene
	battle.set_physics_process(false)
	session = battle.get_node("GameSession")
	session.set_physics_process(false)
	session.events_produced.connect(_events)
	var model := session._model
	var roster := PackedStringArray()
	model.spawn_queue.clear()
	model.stage.max_active_enemies = 100
	var count := 100 if kind == "dense" else (8 if kind == "normal" else 18)
	for i in count:
		var id := str(["fast_raider", "melee_basic", "armored_guard", "sky_harrier"][i % 4])
		if kind == "boss" and i == 0:
			id = BOSSES[cycle % 3]
		if not roster.has(id):
			roster.append(id)
		model.spawn_queue.append({"enemy_id": id, "tick": 1, "y_milli": 180000 + (i * 137 % 690) * 1000})
	Motion.prepare_stage(roster)
	model.step([])
	model.wall_max_hp = 10000000
	model.wall_hp = model.wall_max_hp
	for i in model.enemies.size():
		var enemy: Dictionary = model.enemies[i]
		enemy.merge({"x_milli": 940000 + (i * 97 % 940) * 1000, "hp": 10000000, "max_hp": 10000000, "speed_milli_per_tick": 0}, true)
		if enemy.tags.has("boss"):
			enemy.special_interval_ticks = 60
			enemy.y_milli = 500000
			enemy.hp = 4900000


func _physics_process(delta: float) -> void:
	if session == null or get_tree().paused:
		return
	var model := session._model
	var tick := model.tick
	session.queue_command({"type": "aim", "x_milli": 1740000, "y_milli": 540000 + int(sin(tick * 0.11) * 250000)})
	if not model.fire_down:
		session.queue_command({"type": "fire_started"})
	if phase == "spells" and tick >= 35 and (tick - 35) % 20 == 0:
		# Force sustained tier III barrage pressure independently of mana balance.
		var element: String = ELEMENTS[int((tick - 35) / 20) % 3]
		var skill: String = GameApp.profile.equipped_skills[element]
		model.skill_cooldowns[skill] = 0
		model.mana = model.max_mana
		session.queue_command({"type": "cast_skill", "skill_id": skill, "x_milli": 1500000, "y_milli": 540000})
	var start := Time.get_ticks_usec()
	session._physics_process(delta)
	var elapsed := Time.get_ticks_usec() - start
	steps.append(elapsed)
	frame_cpu += elapsed
	frame_steps += 1
	peak_arrows = maxi(peak_arrows, model.projectiles.size())


func _events(events: Array) -> void:
	frame_events += events.size()
	for event in events:
		if event.type == "boss_special":
			special_count += 1
			recent_action = event.special + ("-echo" if event.aftershock else "")
			action_tick = event.tick
		elif event.type == "skill_cast":
			casts[event.element] = casts.get(event.element, 0) + 1
			recent_action = event.skill_id
			action_tick = event.tick


func _window(kind: String, requested: int, seconds: float) -> void:
	phase = kind
	key = "%02d-%s" % [cycle, phase]
	recent_action = ""
	action_tick = -1000
	special_count = 0
	peak_arrows = 0
	casts = {}
	specials.clear()
	await RenderingServer.frame_post_draw
	var first := Time.get_ticks_usec()
	var window := get_window()
	var connections := window.mouse_entered.get_connections().size() + window.mouse_exited.get_connections().size() \
		+ window.focus_entered.get_connections().size() + window.focus_exited.get_connections().size()
	if menu_connections < 0:
		menu_connections = connections
	if connections != menu_connections + (4 if session != null else 0):
		_fail("Window signal connections changed during " + key)
		return
	var entry := (first - requested) / 1000.0
	var now := first
	var warm_peak := 0
	var frames: Array[int] = []
	# CPU wall-clock boundaries, not GPU timestamps. The first interval also
	# contains the frame limiter and any time waiting for the OS or driver.
	var before_idle: Array[int] = []
	var prepare: Array[int] = []
	var submit: Array[int] = []
	var calls := 0
	var slow := 0
	var start := 0
	while start == 0 or now - start < seconds * 1e6:
		if start == 0 and now - first >= 1000000:
			for old in departed:
				if old.get_ref() != null:
					_fail("Previous scene, session or model still retained at " + key)
					return
			departed.clear()
			_save("phase", key)
			steps.clear()
			start = now
		frame_cpu = 0
		frame_steps = 0
		frame_events = 0
		var previous := now
		await RenderingServer.frame_post_draw
		now = Time.get_ticks_usec()
		if get_tree().paused or DisplayServer.window_get_mode() != DisplayServer.WINDOW_MODE_WINDOWED or DisplayServer.window_get_size() != Vector2i(1920, 1080) or DisplayServer.window_get_vsync_mode() != DisplayServer.VSYNC_ENABLED:
			_fail("Invalid window state or lost focus during " + key)
			return
		var dt := now - previous
		if last_idle < previous or last_pre_draw < last_idle or now < last_pre_draw:
			_fail("Invalid frame boundaries in " + key)
			return
		var tick := session._model.tick if session != null else 0
		var near_action := tick - action_tick <= 12
		if start == 0:
			warm_peak = maxi(warm_peak, dt)
		else:
			frames.append(dt)
			before_idle.append(last_idle - previous)
			prepare.append(last_pre_draw - last_idle)
			submit.append(now - last_pre_draw)
			calls += RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
			if near_action:
				specials.append(dt)
		if dt > STALL_USEC:
			if start != 0:
				slow += 1
			spikes.append({"key": key, "period": "warmup" if start == 0 else "steady", "tick": tick,
				"elapsedMs": (now - first) / 1000.0, "frameMs": dt / 1000.0, "steps": frame_steps,
				"stepMs": frame_cpu / 1000.0, "idleToDrawMs": (now - last_idle) / 1000.0,
				"beforeIdleMs": (last_idle - previous) / 1000.0,
				"prepareMs": (last_pre_draw - last_idle) / 1000.0, "submitMs": (now - last_pre_draw) / 1000.0,
				"events": frame_events, "action": recent_action if near_action else "",
				"enemies": session._model.enemies.size() if session else 0,
				"arrows": session._model.projectiles.size() if session else 0,
				"effects": get_tree().current_scene.effects.size() if session else 0})
	_save("phase", "")
	frames.sort()
	before_idle.sort()
	prepare.sort()
	submit.sort()
	steps.sort()
	specials.sort()
	var row := {"key": key, "cycle": cycle, "phase": phase, "entryMs": entry, "warmupMax": warm_peak / 1000.0,
		"duration": (now - start) / 1e6, "fps": frames.size() * 1e6 / (now - start), "frames": frames.size(),
		"frame95": _ms(frames, 0.95), "frame99": _ms(frames, 0.99), "frameMax": _ms(frames, 1.0), "over33": slow,
		"beforeIdle95": _ms(before_idle, 0.95), "prepare95": _ms(prepare, 0.95), "submit95": _ms(submit, 0.95),
		"beforeIdle99": _ms(before_idle, 0.99), "prepare99": _ms(prepare, 0.99), "submit99": _ms(submit, 0.99),
		"step99": _ms(steps, 0.99),
		"ticks": steps.size(), "step95": _ms(steps, 0.95), "stepMax": _ms(steps, 1.0), "drawCalls": float(calls) / frames.size(),
		"peakArrows": peak_arrows, "enemies": session._model.enemies.size() if session else 0, "casts": casts,
		"boss": BOSSES[cycle % 3] if phase == "boss" else "", "specials": special_count,
		"actionFrames": specials.size(), "action95": _ms(specials, 0.95), "actionMax": _ms(specials, 1.0),
		"nodes": get_tree().get_node_count(), "resources": Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT),
		"objects": Performance.get_monitor(Performance.OBJECT_COUNT), "staticBytes": OS.get_static_memory_usage(),
		"windowConnections": connections,
		"textureBytes": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TEXTURE_MEM_USED),
		"textures": Art._textures.keys(), "sheets": Motion._frames.keys()}
	records.append(row)
	print("[STABILITY] ", key, "  fps=", snappedf(row.fps, 0.01), "  p95=", row.frame95, "  over33=", slow)
	if session != null and (row.ticks < seconds * 20 or peak_arrows == 0 or session._model.status != "running" or (phase == "dense" and row.enemies != 100) or (phase == "boss" and special_count == 0) or (phase == "spells" and casts.size() < 3)):
		_fail("Incomplete simulation " + JSON.stringify(row))


func _ms(sorted: Array[int], quantile: float) -> float:
	return 0.0 if sorted.is_empty() else sorted[int((sorted.size() - 1) * quantile)] / 1000.0


func _save(name: String, value: String) -> void:
	var file := FileAccess.open(base.path_join(name), FileAccess.WRITE)
	if file == null:
		_fail("Cannot write " + name)
		return
	file.store_string(value)
	file.close()


func _fail(message: String) -> void:
	failed = true
	push_error(message)
	get_tree().quit(2)
