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
		_band_equivalence(rules)
		_same_tick_knockback(rules)
		_defense_order(rules)
		_restart_bonuses(rules)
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


func _band_equivalence(rules: Dictionary) -> void:
	# Compare the accelerated lookup with an exhaustive scan of live targets.
	# Cover negative and boundary Y, different sizes, and both shot directions.
	var model := _encounter(rules, 48)
	var rng := RandomNumberGenerator.new()
	rng.seed = 7404
	for i in range(model.enemies.size()):
		var enemy := model.enemies[i]
		enemy.x_milli = rng.randi_range(260000, 1600000)
		enemy.y_milli = (i % 10 - 1) * Projectiles.COLLISION_BAND_HEIGHT_MILLI
		enemy.collision_radius_milli = rng.randi_range(1000, 155000)
		enemy.hp = 0 if i % 7 == 0 else 10000
	var contacts := 0
	for i in range(160):
		var arrow := _arrow()
		arrow.pierce_remaining = 0
		arrow.damage = 1
		arrow.hit_entity_ids = [model.enemies[i % model.enemies.size()].entity_id]
		var ax := rng.randi_range(0, 1800000)
		var ay := rng.randi_range(-150000, 1050000)
		var bx := rng.randi_range(0, 1800000)
		var by := rng.randi_range(-150000, 1050000)
		arrow.x_milli = ax
		arrow.y_milli = ay
		arrow.vx_milli = bx - ax
		arrow.vy_milli = by - ay
		var best_t := 2.0
		var expected := -1
		for enemy in model.enemies:
			if enemy.hp <= 0 or arrow.hit_entity_ids.has(enemy.entity_id):
				continue
			var t := Projectiles.segment_hit_t(ax, ay, bx, by, enemy.x_milli, enemy.y_milli,
				enemy.collision_radius_milli + arrow.collision_radius_milli)
			if t >= 0.0 and (t < best_t or (t == best_t and enemy.entity_id < expected)):
				best_t = t
				expected = enemy.entity_id
		model.projectiles = [arrow]
		var events: Array[Dictionary] = []
		Projectiles.update(model, events)
		var actual := -1
		for event in events:
			if event.type == "hit":
				actual = event.entity_id
				contacts += 1
		_check(actual == expected, "Broad phase changed first contact for sweep %d" % i)
	_check(contacts > 0 and contacts < 160, "Collision fixture must exercise both hits and misses")


func _same_tick_knockback(rules: Dictionary) -> void:
	var model := _encounter(rules, 1)
	var enemy := model.enemies[0]
	enemy.merge({"x_milli": 600000, "y_milli": 480000, "hp": 1000,
		"knockback_resistance_permille": 0, "collision_radius_milli": 30000}, true)
	var first := _arrow()
	first.merge({"x_milli": 600000, "vx_milli": 0, "power": true, "damage": 1,
		"knockback_milli": 200000, "pierce_remaining": 0}, true)
	var second := first.duplicate(true)
	second.merge({"x_milli": 831000, "power": false, "entity_id": 9002}, true)
	# Reverse iteration moves the target to X=800000 before the second bolt
	# touches its new right edge (including both collision radii).
	model.projectiles = [second, first]
	var events: Array[Dictionary] = []
	Projectiles.update(model, events)
	var hits := []
	for event in events:
		if event.type == "hit":
			hits.append(event.projectile_id)
	_check(hits == [9001, 9002], "Later shots missed a target knocked outside the old bounds")


func _defense_order(rules: Dictionary) -> void:
	var model := _encounter(rules, 4)
	model.defense_levels = {"lava_moat": 1, "magic_tower": 1}
	for i in range(4):
		var enemy := model.enemies[i]
		enemy.x_milli = int(rules.world.castle_x_milli) + (100000 if i == 3 else 50000)
		enemy.hp = 1 if i == 0 else 1000
	var expected := [model.enemies[0].entity_id, model.enemies[1].entity_id,
		model.enemies[2].entity_id, model.enemies[3].entity_id, model.enemies[1].entity_id]
	model.enemies.reverse()
	var events: Array[Dictionary] = []
	model._update_defenses(events)
	var targets := []
	for event in events:
		if event.type == "damage":
			targets.append(event.entity_id)
	_check(targets == expected, "Tower must skip moat kills and break equal-X ties by entity ID")


func _restart_bonuses(rules: Dictionary) -> void:
	var model := RunModel.new()
	var rewards := []
	for profile in [{"upgrades": {"coin_bounty": 3, "senior_hunter": 5, "wall_armor": 2}}, {}]:
		model.setup(rules, "stage_001", 7405, profile)
		var events: Array[Dictionary] = []
		model._damage_wall(50, "enemy", 1, events)
		for id in [1, 2]:
			model.enemies.append({"entity_id": id, "enemy_id": "melee_basic", "tags": [],
				"hp": 0, "reward_xp": 1000, "reward_coins": 10})
		model._resolve_deaths(events)
		rewards.append([model.coins_earned, model.xp_earned, model.wall_max_hp - model.wall_hp])
	_check(rewards[0][0] > 20 and rewards[0][1] > 2000 and rewards[0][2] < 50
		and rewards[1] == [20, 2000, 50], "Restart carried over cached rewards or armor")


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
	for key in ["entity_id", "enemy_id", "name_key", "x_milli", "y_milli", "hp", "max_hp", "tags",
			"collision_radius_milli", "attack_x_milli", "attack_interval_ticks", "attack_cooldown",
			"special", "special_interval_ticks", "special_counter", "freeze_ticks", "stun_ticks",
			"slow_ticks", "slow_permille", "burn_ticks", "poison_ticks"]:
		_check(frame.enemies[0].get(key) == enemy[key], "Incorrect presentation field: " + key)
	frame.enemies[0].tags.append("boss")
	frame.enemies[0].hp = -1
	_check(not enemy.tags.has("boss") and enemy.hp > 0, "Displayed enemy shared mutable state")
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
