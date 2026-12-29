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
		_benchmark_volley(rules)
	else:
		_event_order()
		_skill_cache(rules)
		_replay_inputs(rules)
		_swept_hits(rules)
		_first_contact(rules)
		_band_equivalence(rules)
		_grid_equivalence(rules)
		_grid_extremes(rules)
		_same_tick_knockback(rules)
		_defense_order(rules)
		_restart_bonuses(rules)
		_bow_traits(rules)
		_boss_combos(rules)
		_storm_interrupts(rules)
		_isolated_snapshots(rules)
		await _pause_resume(rules)
	for failure in failures:
		push_error(failure)
	print("[COMBAT] %d failures" % failures.size())
	quit(0 if failures.is_empty() else 1)


func _check(ok: bool, description: String) -> void:
	if not ok:
		failures.append(description)


func _event_order() -> void:
	var model := RunModel.new()
	var kinds := RunModel.EVENT_ORDER.keys()
	kinds.append("unknown")
	var rng := RandomNumberGenerator.new()
	rng.seed = 8301
	for count in [0, 1, 2, 8, 128, 4, 512]:
		var batch: Array[Dictionary] = []
		model._event_sequence = 0
		for i in count:
			model._emit(batch, kinds[rng.randi_range(0, kinds.size() - 1)], {"target": i % 7})
		var expected := batch.duplicate(true)
		expected.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var x := int(RunModel.EVENT_ORDER.get(a.type, 999))
			var y := int(RunModel.EVENT_ORDER.get(b.type, 999))
			return a.sequence < b.sequence if x == y else x < y
		)
		model._sort_events(batch)
		_check(batch == expected, "Priority or emission order changed for %d events" % count)


func _skill_cache(rules: Dictionary) -> void:
	var model := RunModel.new()
	model.setup(rules, "stage_001", 8301, {})
	var cached: Dictionary = model._equipped_skill_definitions.fire_ball
	var expected := cached.duplicate(true)
	var events: Array[Dictionary] = []
	SkillSystem.cast(model, "fire_ball", 1100000, 500000, events)
	_check(model.active_spells.size() == 1, "Default fire skill was rejected")
	if not model.active_spells.is_empty():
		model.active_spells[0].skill.damage = -1
		_check(cached == expected, "A barrage mutated the next cast's definition")
	SkillSystem.cast(model, "unknown", 1100000, 500000, events)
	_check(events.back().get("reason") == "invalid_target", "Unknown skill bypassed validation")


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
	# Activate the dense index. The launching bolt hits in column 2,
	# then the second bolt touches the moved target in column 3 only.
	var dense := _encounter(rules, 40)
	for other in dense.enemies:
		other.y_milli = 950000
	enemy.x_milli = 600000
	dense.enemies[0] = enemy
	dense.projectiles = [second, first]
	_add_misses(dense)
	events.clear()
	Projectiles.update(dense, events)
	hits.clear()
	for event in events:
		if event.type == "hit":
			hits.append(event.projectile_id)
	_check(hits == [9001, 9002], "Grid missed a same-tick knockback across columns")


func _add_misses(model: DefenderRunModel) -> void:
	while model.projectiles.size() < Projectiles.GRID_MIN_PROJECTILES:
		var miss := _arrow()
		miss.entity_id += model.projectiles.size() + 100
		miss.x_milli = -300000
		miss.vx_milli = 0
		miss.y_milli = -90000
		model.projectiles.append(miss)


func _grid_equivalence(rules: Dictionary) -> void:
	var model := _encounter(rules, 64)
	var rng := RandomNumberGenerator.new()
	rng.seed = 19336
	for i in model.enemies.size():
		var enemy := model.enemies[i]
		enemy.x_milli = (i % 8) << Projectiles.CELL_SHIFT
		enemy.y_milli = (i / 8) * Projectiles.COLLISION_BAND_HEIGHT_MILLI
		enemy.collision_radius_milli = rng.randi_range(1000, 165000)
		enemy.hp = 0 if i % 11 == 0 else 100000
	var contacts := 0
	for trial in 160:
		var arrow := _arrow()
		arrow.damage = 1
		arrow.x_milli = rng.randi_range(-60000, 1900000)
		arrow.y_milli = rng.randi_range(-60000, 1050000)
		arrow.vx_milli = rng.randi_range(-600000, 600000)
		arrow.vy_milli = rng.randi_range(-400000, 400000)
		arrow.hit_entity_ids = [model.enemies[trial % 64].entity_id]
		var original := model.enemies.duplicate(true)
		var reference: Array[Dictionary] = []
		model._event_sequence = 0
		model.projectiles = [arrow.duplicate(true)]
		Projectiles.update(model, reference)
		var expected := model.enemies
		model.enemies = original
		model._event_sequence = 0
		model.projectiles = [arrow]
		_add_misses(model)
		var actual: Array[Dictionary] = []
		Projectiles.update(model, actual)
		for event in actual:
			if event.type == "hit":
				contacts += 1
		_check(actual == reference and model.enemies == expected, "Dense grid changed piercing or hit order at trial %d" % trial)
	_check(contacts > 0, "Dense equivalence test did not hit any enemies")


func _grid_extremes(rules: Dictionary) -> void:
	# Compare a stationary bolt at a cell corner with targets whose centres
	# are in different cells. Each circle touches at t=0, so ID breaks ties.
	var model := _encounter(rules, 40)
	for enemy in model.enemies:
		enemy.y_milli = 950000
	var x := 3 << Projectiles.CELL_SHIFT
	var y := 3 * Projectiles.COLLISION_BAND_HEIGHT_MILLI
	var radius := 1 << Projectiles.CELL_SHIFT
	var offsets := [Vector2i(radius, 0), Vector2i(0, -radius), Vector2i(-radius, 0)]
	var expected := []
	for i in offsets.size():
		var target := model.enemies[i]
		target.merge({"x_milli": x + offsets[i].x, "y_milli": y + offsets[i].y,
			"collision_radius_milli": radius - 1000, "hp": 100}, true)
		expected.append(target.entity_id)
	# This smaller target shares a bucket with a tangent but misses by one.
	model.enemies[3].merge({"x_milli": x - radius, "y_milli": y,
		"collision_radius_milli": radius - 1001}, true)
	var bolt := _arrow()
	bolt.merge({"x_milli": x, "y_milli": y, "vx_milli": 0, "damage": 1,
		"pierce_remaining": 6}, true)
	model.projectiles = [bolt]
	_add_misses(model)
	var events: Array[Dictionary] = []
	Projectiles.update(model, events)
	_check(bolt.hit_entity_ids == expected, "Dense grid lost a tangent contact or changed tie order")
	_add_misses(model)
	Projectiles.update(model, events)
	_check(bolt.hit_entity_ids == expected and bolt.pierce_remaining == 3, "Stationary shot hit twice")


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


func _fixture(rules: Dictionary, ids: Array, bow: String = "basic_bow", upgrades: Dictionary = {}) -> DefenderRunModel:
	var model := RunModel.new()
	model.setup(rules, "stage_001", 19001,
		{"current_weapon_id": bow, "unlocked_weapons": [bow], "upgrades": upgrades})
	model.spawn_queue.clear()
	for id in ids:
		model.spawn_queue.append({"tick": 1, "enemy_id": id, "y_milli": 480000})
	model.step([])
	for i in range(model.enemies.size()):
		var enemy := model.enemies[i]
		enemy.x_milli = 600000 + i * 120000
		enemy.y_milli = 480000
		enemy.speed_milli_per_tick = 0
		enemy.patrol_amplitude_milli = 0
	return model


func _events_of(events: Array, kind: String) -> Array:
	return events.filter(func(event): return event.type == kind)


func _bow_traits(rules: Dictionary) -> void:
	for bow in ["power_bow", "hurricane_bow", "phantom_bow"]:
		var model := _fixture(rules, ["armored_guard", "sky_harrier", "melee_basic"], bow)
		var events: Array[Dictionary] = []
		model._fire_arrow(events)
		var bolt := model.projectiles[0]
		bolt.merge({"x_milli": 500000, "y_milli": 480000, "vx_milli": 600000, "vy_milli": 0,
			"power": false, "fatal": true, "damage": 100, "pierce_remaining": 2,
			"poison_damage": 7, "poison_duration_ticks": 90, "poison_interval_ticks": 15}, true)
		model.projectiles = [bolt]
		for enemy in model.enemies:
			enemy.hp = 1000
			enemy.armor = 9
		Projectiles.update(model, events)
		var hits := _events_of(events, "hit")
		_check(hits.size() == 3 and hits[0].weapon_id == bow and hits[0].vx_milli == 600000
			and hits[0].vy_milli == 0, "Missing hit trajectory or weapon: " + bow)
		var damage := []
		for enemy in model.enemies:
			damage.append(1000 - enemy.hp)
			_check(enemy.poison_damage == 7 and enemy.armor == 9, "Trait changed poison or armor: " + bow)
		var expected := {"power_bow": [95, 95, 95], "hurricane_bow": [91, 106, 91], "phantom_bow": [91, 101, 111]}
		_check(damage == expected[bow], "Incorrect direct damage for %s: %s" % [bow, damage])

	var basic := _fixture(rules, ["ember_warlord"], "basic_bow", {"multiple_arrows": 1})
	var events: Array[Dictionary] = []
	basic.mana = basic.max_mana - 3
	for i in range(2):
		basic._fire_arrow(events)
	for i in range(basic.projectiles.size()):
		# Stagger two overlapping volleys, not just two simultaneous hits.
		basic.projectiles[i].merge({"x_milli": 600000 - (i % 2) * 200000, "y_milli": 480000,
			"vx_milli": 100000, "vy_milli": 0}, true)
	Projectiles.update(basic, events)
	Projectiles.update(basic, events)
	_check(_events_of(events, "hit").size() == 4 and basic.mana == basic.max_mana - 1
		and _events_of(events, "status").size() == 2, "Boss mana must be paid once per volley")
	basic._fire_arrow(events)
	basic.mana = basic.max_mana
	for arrow in basic.projectiles:
		arrow.merge({"x_milli": 600000, "y_milli": 480000}, true)
	Projectiles.update(basic, events)
	_check(basic.mana == basic.max_mana and _events_of(events, "status").size() == 2,
		"Full mana should not emit a false recovery")


func _boss_combos(rules: Dictionary) -> void:
	for id in ["ember_warlord", "frost_titan", "storm_matron"]:
		var model := _fixture(rules, ["melee_basic", id, "melee_basic"], "basic_bow", {"wall_armor": 1})
		var boss := model.enemies[1]
		boss.hp = int(boss.max_hp) / 2 + 1
		boss.special_counter = int(boss.special_interval_ticks) - 1
		var normal := _events_of(model.step([]), "boss_special")
		_check(normal.size() == 1 and normal[0].boss_phase == 1 and normal[0].aftershock_ticks == 0
			and normal[0].haste_ticks == 0 and normal[0].freeze_ticks == (90 if id == "frost_titan" else 0),
			"Phase one should keep the original ability: " + id)
		boss.hp -= 1
		boss.special_counter = int(boss.special_interval_ticks) - 2
		var phase_events := model.step([])
		_check(_events_of(phase_events, "boss_phase").size() == 1 and _events_of(phase_events, "boss_special").is_empty()
			and model.presentation_snapshot().enemies[1].boss_phase == 2, "Half HP should change phase once: " + id)
		var before := model.wall_hp
		var cast := model.step([])
		var specials := _events_of(cast, "boss_special")
		_check(specials.size() == 1 and specials[0].boss_phase == 2 and specials[0].special == boss.special
			and _events_of(cast, "boss_phase").is_empty() and boss.special_counter == 0, "Phase reset cadence: " + id)
		match id:
			"ember_warlord":
				_check(before - model.wall_hp == 17 and boss.haste_ticks == 0, "War cry armor or self haste")
				for ally in [model.enemies[0], model.enemies[2]]:
					_check(ally.haste_ticks == 45, "Rally timer depends on spawn order")
					ally.speed_milli_per_tick = 1000
					ally.x_milli = 900000
				for i in range(46):
					model.step([])
				for ally in [model.enemies[0], model.enemies[2]]:
					_check(ally.x_milli == 842750 and ally.haste_ticks == 0, "Rally must expire after 45 ticks")
			"frost_titan":
				_check(model.wall_hp == before and model.presentation_snapshot().defenses.freeze_remaining_ticks == 120
					and model.defense_cooldowns.magic_tower == 120, "Upgraded freeze must disable defenses for four seconds")
				model.defense_cooldowns.magic_tower = 150
				for i in range(120):
					model.step([])
				_check(model.snapshot().defenses.freeze_remaining_ticks == 0 and model.defense_cooldowns.magic_tower == 30,
					"Normal reload must not extend the displayed freeze")
				model.defense_freeze_ticks = 60
				model.setup(rules, "stage_001", 19002, {})
				_check(model.presentation_snapshot().defenses.freeze_remaining_ticks == 0, "Restart inherited a freeze")
			"storm_matron":
				_check(before - model.wall_hp == 27 and model.presentation_snapshot().enemies[1].aftershock_ticks == 30,
					"Missing storm windup or incorrect primary armor")
				for i in range(29):
					model.step([])
				_check(boss.aftershock_ticks == 1 and before - model.wall_hp == 27, "Early storm aftershock")
				var echo := _events_of(model.step([]), "boss_special")
				_check(echo.size() == 1 and echo[0].aftershock and echo[0].amount == 15 and before - model.wall_hp == 39
					and boss.special_counter == 30 and boss.aftershock_ticks == 0, "Echo damage, armor or cadence")


func _storm_interrupts(rules: Dictionary) -> void:
	for action in ["lightning_strike", "glacial_spike", "death"]:
		var hashes := []
		for repeat in range(2):
			var model := _fixture(rules, ["storm_matron"])
			var boss := model.enemies[0]
			boss.hp = int(boss.max_hp) / 2
			boss.special_counter = int(boss.special_interval_ticks) - 1
			var events := model.step([])
			var before := model.wall_hp
			# Time a real cast so its impact reaches the boss on the very
			# tick when the pending echo would damage the wall.
			var cast_at := -1
			if action != "death":
				cast_at = 30 - int(model.snapshot().skill_definitions[action].fall_ticks)
			for elapsed in range(1, 30):
				var commands := []
				if elapsed == cast_at:
					commands.append({"type": "cast_skill", "skill_id": action,
						"x_milli": boss.x_milli, "y_milli": boss.y_milli})
				events.append_array(model.step(commands))
			_check(boss.aftershock_ticks == 1, "Pending echo disappeared before impact: " + action)
			if action == "death":
				boss.hp = 0
			events.append_array(model.step([]))
			if action != "death":
				_check(boss.aftershock_ticks == 0 and boss.special_counter == (0 if action == "lightning_strike" else 29),
					"Wrong interrupted timers: " + action)
			for i in range(35):
				events.append_array(model.step([]))
			_check(model.wall_hp == before and _events_of(events, "boss_special").size() == 1,
				"Cancelled storm still dealt damage: " + action)
			hashes.append(EventHasher.hash_events(events))
		_check(hashes[0] == hashes[1], "Fixed-seed boss events changed: " + action)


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
			"slow_ticks", "slow_permille", "burn_ticks", "poison_ticks", "boss_phase", "aftershock_ticks", "haste_ticks"]:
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


# Reproduce the sweeping aim used by the dense Release probe. Compare the
# complete event stream, including ordering, separately from the step timer.
func _benchmark_volley(rules: Dictionary) -> void:
	var profile: Dictionary = root.get_node("GameApp").call("_default_profile")
	profile.upgrades.merge({"agility": 6, "multiple_arrows": 9, "mana_capacity": 20, "magic_tower": 2, "lava_moat": 2}, true)
	profile.current_weapon_id = "phantom_bow"
	profile.unlocked_weapons.append("phantom_bow")
	profile.highest_unlocked_stage = 10
	var roster := ["fast_raider", "melee_basic", "armored_guard", "sky_harrier"]
	for trial in 3:
		var model := RunModel.new()
		model.setup(rules, "stage_010", 8301, profile)
		model.spawn_queue.clear()
		model.stage.max_active_enemies = 100
		for i in 100:
			model.spawn_queue.append({"enemy_id": roster[i % 4], "tick": 1, "y_milli": 180000 + (i * 137 % 690) * 1000})
		model.step([])
		for i in model.enemies.size():
			model.enemies[i].merge({"x_milli": 940000 + (i * 97 % 940) * 1000, "hp": 10000000, "max_hp": 10000000, "speed_milli_per_tick": 0}, true)
		var samples: Array[int] = []
		var all_events: Array[Dictionary] = []
		var hits := 0
		var powers := 0
		for i in 750:
			var inputs: Array[Dictionary] = [{"type": "aim", "x_milli": 1740000, "y_milli": 540000 + int(sin(model.tick * 0.11) * 250000)}]
			if not model.fire_down:
				inputs.append({"type": "fire_started"})
			var start := Time.get_ticks_usec()
			var events := model.step(inputs)
			var elapsed := Time.get_ticks_usec() - start
			if i >= 100:
				samples.append(elapsed)
			for event in events:
				if event.type == "hit":
					hits += 1
					powers += int(event.power)
			all_events.append_array(events)
		samples.sort()
		var digest := EventHasher.hash_events(all_events).left(12)
		print("[VOLLEY] trial=%d step us p50=%d p95=%d hits=%d power=%d digest=%s" % [
			trial + 1, samples[324], samples[616], hits, powers, digest])
		_check(hits == 5331 and powers == 835 and digest == "41ca29cdba17", "Dense volley diverged from v1.9.1")
