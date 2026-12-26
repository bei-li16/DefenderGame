extends SceneTree

const ContentService = preload("res://src/application/content_service.gd")
const GameSession = preload("res://src/application/game_session.gd")
const RunModel = preload("res://src/core/combat/run_model.gd")
const EventHasher = preload("res://src/core/replay/event_hasher.gd")
const SkillSystem = preload("res://src/core/combat/skill_system.gd")
const Projectiles = preload("res://src/core/combat/projectile_system.gd")

var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var content := ContentService.new()
	if not content.load_builtin().get("ok", false):
		push_error("Missing builtin rules")
		quit(1)
		return
	var rules := content.rules
	if OS.get_cmdline_user_args().has("--benchmark"):
		_benchmark(rules)
	else:
		_replay_inputs(rules)
		_swept_hits(rules)
		_first_contact(rules)
		_isolated_snapshots(rules)
		await _pause_resume(rules)
	for failure in failures:
		push_error(failure)
	print("[COMBAT] %d failures" % failures.size())
	quit(0 if failures.is_empty() else 1)


func _check(ok: bool, description: String) -> void:
	if not ok:
		failures.append(description)


func _replay_inputs(rules: Dictionary) -> void:
	var session := GameSession.new()
	session.logging_enabled = true
	session.start(rules, "stage_001", 7401, {})
	var raw := RunModel.new()
	raw.setup(rules, "stage_001", 7401, {})
	var commands := [
		[{"type": "aim", "x_milli": 1100000}, {"type": "aim", "y_milli": 300000},
			{"type": "fire_started"}, {"type": "aim", "x_milli": 1300000},
			{"type": "aim", "x_milli": 1450000, "y_milli": 600000},
			{"type": "cast_skill", "skill_id": "fire_ball"},
			{"type": "aim", "x_milli": 950000}],
		[{"type": "aim", "x_milli": 750000}, {"type": "aim", "y_milli": 710000},
			{"type": "fire_stopped"}],
	]
	var raw_events: Array = []
	for i in range(90):
		var batch: Array = commands[i] if i < commands.size() else []
		for command in batch:
			session.queue_command(command)
		session._physics_process(1.0 / 30.0)
		raw_events.append_array(raw.step(batch))
		if i < commands.size():
			_check(session.current_snapshot() == raw.snapshot(), "Coalescing changed tick %d" % (i + 1))
	var record := session.replay_record()
	_check(record.commands.size() == 7, "Only consecutive aims in a tick may merge")
	var playback := RunModel.new()
	playback.setup(rules, record.stage_id, record.seed, {})
	var playback_events: Array = []
	var cursor := 0
	for next_tick in range(1, 91):
		var batch: Array = []
		while cursor < record.commands.size() and record.commands[cursor].get("queued_at_tick", -1) == next_tick:
			_check(record.commands[cursor].get("sequence", -1) == batch.size(), "Missing command order")
			batch.append(record.commands[cursor])
			cursor += 1
		playback_events.append_array(playback.step(batch))
	_check(cursor == record.commands.size(), "Replay has missing or invalid tick metadata")
	_check(record.event_hash == EventHasher.hash_events(raw_events), "Live event stream diverged from raw input")
	_check(record.event_hash == EventHasher.hash_events(playback_events), "Recorded inputs cannot reproduce events")
	_check(raw.snapshot() == playback.snapshot() and raw.result() == playback.result(), "Playback diverged")
	session.start(rules, "stage_001", 7401, {})
	session.queue_command({"type": "fire_started"})
	session._physics_process(1.0 / 30.0)
	var fresh := RunModel.new()
	fresh.setup(rules, "stage_001", 7401, {})
	fresh.step([{"type": "fire_started"}])
	_check(session.current_snapshot() == fresh.snapshot(), "Restart inherited the old aiming direction")
	session.free()


func _encounter(rules: Dictionary, count: int) -> DefenderRunModel:
	var config := rules.duplicate(true)
	config.stages[0].groups = [{"enemy_id": "melee_basic", "count": count, "interval_ticks": 1}]
	config.enemies[0].speed_milli_per_tick = 1
	var model := RunModel.new()
	model.setup(config, "stage_001", 7402, {})
	for i in range(count + 30):
		model.step([])
	_check(model.enemies.size() == count, "Incomplete enemy fixture")
	return model


func _arrow() -> Dictionary:
	return {
		"entity_id": 9001, "weapon_id": "basic_bow", "x_milli": 500000, "y_milli": 480000,
		"vx_milli": 600000, "vy_milli": 0, "damage": 99999,
		"knockback_milli": 0, "poison_damage": 0, "poison_duration_ticks": 0, "poison_interval_ticks": 0,
		"fatal": false, "power": false, "collision_radius_milli": 1000,
		"age_ticks": 0, "hit_entity_ids": [], "pierce_remaining": 2
	}


func _swept_hits(rules: Dictionary) -> void:
	var model := _encounter(rules, 3)
	var expected := []
	var expected_x := []
	for i in range(3):
		var enemy := model.enemies[i]
		enemy.x_milli = 950000 - i * 150000
		enemy.y_milli = 480000
		enemy.speed_milli_per_tick = 0
		expected.push_front(enemy.entity_id)
		expected_x.push_front(enemy.x_milli - enemy.collision_radius_milli - 1000)
	model.enemies[0].tags.append("boss")
	model.projectiles.append(_arrow())
	var hits := []
	var rewards := {}
	var deaths := 0
	var ends := 0
	for event in model.step([]):
		match event.type:
			"hit":
				_check(hits.size() < expected_x.size() and event.get("x_milli") == expected_x[hits.size()]
					and event.get("y_milli") == 480000, "Incorrect first contact point")
				hits.append(event.entity_id)
			"death":
				deaths += 1
			"reward":
				_check(not rewards.has(event.idempotency_key), "Duplicate payment")
				rewards[event.idempotency_key] = true
			"run_end":
				ends += 1
	_check(hits == expected, "Piercing arrow must sweep all targets in flight order")
	_check(deaths == 3 and rewards.size() == 4 and ends == 1, "Same-tick kill or clear rewards lost")
	_check(model.projectiles.is_empty() and model.bosses_slain == 1, "Pierce cap or boss count incorrect")
	var result := model.result()
	_check(model.step([]).is_empty() and model.result() == result, "A finished battle settled twice")


func _first_contact(rules: Dictionary) -> void:
	var model := _encounter(rules, 2)
	# A larger circle has its centre behind the small target, but its
	# leading edge is closer. One non-piercing projectile can only hit it.
	for i in range(2):
		var enemy := model.enemies[i]
		enemy.x_milli = 800000 + i * 30000
		enemy.y_milli = 480000
		enemy.speed_milli_per_tick = 0
		enemy.collision_radius_milli = 10000 + i * 50000
	var expected_id: int = model.enemies[1].entity_id
	var arrow := _arrow()
	arrow.pierce_remaining = 0
	model.projectiles.append(arrow)
	var hits := []
	for event in model.step([]):
		if event.type == "hit":
			hits.append([event.entity_id, event.x_milli, event.y_milli])
	_check(hits == [[expected_id, 769000, 480000]], "Incorrect hit order for different radii")
	_check(Projectiles.segment_hit_t(0, 0, 10, 0, 5, 1, 1) == 0.5, "Tangent missed")
	_check(Projectiles.segment_hit_t(0, 0, 10, 0, 11, 0, 1) == 1.0, "Endpoint missed")
	_check(Projectiles.segment_hit_t(0, 0, 10, 0, 12, 0, 1) < 0, "Hit beyond the segment")
	_check(Projectiles.segment_hit_t(0, 0, 0, 0, 0, 2, 1) < 0, "Stationary arrow hit outside its radius")


func _isolated_snapshots(rules: Dictionary) -> void:
	var model := _encounter(rules, 1)
	var enemy := model.enemies[0]
	enemy.x_milli = 500000
	enemy.y_milli = 480000
	var arrow := _arrow()
	arrow.vx_milli = 0
	arrow.damage = 1
	model.projectiles.append(arrow)
	var before := model.snapshot()
	model.step([])
	model.step([])
	_check(before.projectiles[0].hit_entity_ids.is_empty(), "Model mutated a historical snapshot")
	_check(arrow.hit_entity_ids == [enemy.entity_id] and arrow.pierce_remaining == 1, "Repeated overlap counted twice")
	var current := model.snapshot()
	var frame: Dictionary = model.call("presentation_snapshot") if model.has_method("presentation_snapshot") else model.snapshot()
	_check(frame.projectiles.size() == 1 and frame.projectiles[0].x_milli == arrow.x_milli
		and frame.projectiles[0].weapon_id == model.weapon_id, "Displayed arrow differs from simulated arrow")
	frame.projectiles[0].x_milli = -1000
	_check(arrow.x_milli == 500000, "Frame mutation changed the projectile")
	current.projectiles[0].hit_entity_ids.clear()
	current.enemies[0].tags.append("boss")
	current.enemies[0].resistances.fire = 999
	_check(arrow.hit_entity_ids.size() == 1 and not enemy.tags.has("boss") and enemy.resistances.get("fire") != 999,
		"Presentation mutated the live simulation")


func _pause_resume(rules: Dictionary) -> void:
	var session := GameSession.new()
	session.process_mode = Node.PROCESS_MODE_PAUSABLE
	root.add_child(session)
	session.start(rules, "stage_001", 7403, {})
	session.queue_command({"type": "fire_started"})
	await physics_frame
	await physics_frame
	paused = true
	var stalled := session.current_snapshot()
	for i in range(4):
		await physics_frame
	_check(stalled == session.current_snapshot(), "Pause changed the session")
	session.queue_command({"type": "fire_stopped"})
	paused = false
	await physics_frame
	await physics_frame
	_check(session.current_snapshot().tick > stalled.tick and not session._model.fire_down, "Resume failed")
	var settlements := []
	session.run_finished.connect(func(result: Dictionary) -> void: settlements.append(result))
	session._model.debug_force_wall_damage(session._model.wall_max_hp)
	for i in range(4):
		await physics_frame
	_check(settlements.size() == 1 and session.current_result().status == "defeat", "Repeated defeat after resume")
	session.free()


# Optional microbenchmark. Run with -- --benchmark. Cost of preparing fixtures
# and computing percentiles is outside the measured sections.
func _benchmark(rules: Dictionary) -> void:
	for repeat in range(3):
		var model := _encounter(rules, 100)
		for i in range(100):
			var enemy := model.enemies[i]
			enemy.x_milli = 700000 + (i % 10) * 120000
			enemy.y_milli = 100000 + (i / 10) * 90000
			enemy.hp = 100000000
		for i in range(200):
			var arrow := _arrow()
			arrow.entity_id += i
			arrow.x_milli = 300000 + (i % 10) * 5000
			arrow.y_milli = 100000 + (i / 10) * 45000
			arrow.vx_milli = 500
			arrow.age_ticks = -1000
			model.projectiles.append(arrow)
		var fire: Dictionary = model.snapshot().skill_definitions.fire_ball
		var capture: Callable = Callable(model, "presentation_snapshot") if model.has_method("presentation_snapshot") else model.snapshot
		var samples := {"step": [], "snapshot": [], "pulse": []}
		var hits := 0
		for i in range(550):
			var events: Array[Dictionary] = []
			var start := Time.get_ticks_usec()
			model.step([])
			var stepped := Time.get_ticks_usec()
			capture.call()
			var copied := Time.get_ticks_usec()
			SkillSystem.apply_pulse(model, fire, 1200000, 500000, events)
			var pulsed := Time.get_ticks_usec()
			hits += events[-1].hits.size()
			if i >= 50:
				samples.step.append(stepped - start)
				samples.snapshot.append(copied - stepped)
				samples.pulse.append(pulsed - copied)
		_check(model.enemies.size() == 100 and model.projectiles.size() == 200 and hits > 0, "Benchmark load changed")
		for name in samples:
			var times: Array = samples[name]
			times.sort()
			print("[BENCH] trial=%d %s us p50=%d p95=%d mean=%.1f hits=%d" % [
				repeat + 1, name, times[249], times[474], float(times.reduce(func(a, b): return a + b)) / times.size(), hits])
