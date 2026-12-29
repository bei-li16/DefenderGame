extends SceneTree
## Serial, isolated --script fixture. Exercises real presentation event routing
## and captures actual Godot frames, not a mockup of the desired appearance.
const Motion = preload("res://src/presentation/art/creature_animation.gd")
const Art = preload("res://src/presentation/art/game_art.gd")
const Creatures = preload("res://src/presentation/art/creature_visuals.gd")
const OUTPUT := "res://Builds/creature-review"
var app: Node
var passes := 0
var failures: Array[String] = []
var viewport: SubViewport
var game: Node2D
var sample: Dictionary


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	app = root.get_node("GameApp")
	app.set_process(false)
	app.get("settings")["auto_fire"] = false
	app.get("settings")["screen_shake"] = false
	app.get("settings")["quality"] = "high"
	app.get("settings")["sfx_volume"] = 0.0
	var profile: Dictionary = app.call("_default_profile")
	profile["tutorial_complete"] = true
	app.set("profile", profile)
	_check_assets()
	_check_stage_cache()
	_check_states()
	await _check_gameplay()
	await _check_live_bosses()
	app.get("audio").stop_all()
	for failure in failures:
		push_error("[CREATURE FAIL] " + failure)
	print("[CREATURE ANIMATION] %d passed, %d failed" % [passes, failures.size()])
	quit(0 if failures.is_empty() else 1)


func _check_stage_cache() -> void:
	Motion.prepare_stage(PackedStringArray(["fast_raider", "ember_shaman"]))
	_expect(Art._textures.has("anim_spike") and Art._textures.has("anim_tentacle") and Art._textures.has("anim_mage"), "stage preloads both raider skins and shared mage sheet")
	for key in ["spike", "tentacle", "mage"]:
		_expect(Motion._bounds.has(key) and Motion._frames.has(key) and not Motion._frames[key].slice(0, Motion.COLUMNS).has(null), "walking cycle is ready before first draw: " + key)
	_expect(not Art._textures.has("anim_dragon") and not Motion._frames.has("dragon") and not Art._regions.has("anim_dragon"), "stage evicts unused boss atlas and frames")
	var mage := Motion.cell("mage", 0, 0)
	Motion.prepare_stage(PackedStringArray(["ranged_hexer"]))
	_expect(mage == Motion.cell("mage", 0, 0), "consecutive stages share required frames")
	Motion.prepare_stage(PackedStringArray())
	_expect(not Art._region_quads.has(mage) and not Art._textures.has("anim_mage"), "returning to menu releases atlas mesh references")


func _enemy(id: String, entity: int = 1) -> Dictionary:
	for definition in app.get("content").rules["enemies"]:
		if str(definition["id"]) == id:
			var enemy: Dictionary = definition.duplicate(true)
			enemy.merge({"enemy_id": id, "entity_id": entity, "max_hp": enemy["hp"], "x_milli": 1080000, "y_milli": 620000, "attack_cooldown": 20, "special_counter": 0}, true)
			return enemy
	return {}


func _check_assets() -> void:
	for art in Motion.SETTINGS:
		var sheet := Art.texture("anim_" + art)
		_expect(sheet != null and sheet.get_width() <= 2048, art + " imported bounded sheet")
		# CPU pixel reads need a decompressed copy of the entire atlas.
		# Keep the actual texture compressed for the live draw checks below.
		var sheet_image := sheet.get_image()
		if sheet_image.is_compressed():
			var decoded := sheet_image.decompress()
			_expect(decoded == OK, art + " supports pixel checks")
			if decoded != OK:
				continue
		var distinct := {}
		for row in range(4):
			for frame in range(6):
				var cell := Motion.cell(art, row, frame)
				var pixels := sheet_image.get_region(Rect2i(cell.region))
				distinct[hash(pixels.get_data())] = true
				_expect(pixels.detect_alpha() != Image.ALPHA_NONE, "%s %d/%d real alpha" % [art, row, frame])
				var rect := Motion.rectangle(art, row, frame, Vector2(900, 600))
				var actual_ratio := rect.size.x / rect.size.y
				var original_ratio := cell.region.size.x / cell.region.size.y
				_expect(absf(actual_ratio - original_ratio) < 0.004, art + " uniform pixel scale")
		_expect(distinct.size() == 24, art + " has 24 independently painted frames")


func _check_states() -> void:
	for id in Art.CREATURES:
		var enemy := _enemy(id, 11)
		var visuals := Creatures.new()
		visuals.sync([enemy])
		var actor: Dictionary = visuals.actors[11]
		visuals.advance(0.1)
		var walking := Motion.pose(actor)
		var scratch := {}
		_expect(is_same(Motion.pose(actor, scratch), scratch) and scratch == walking, id + " rendering reuses pose storage")
		var original := JSON.stringify(enemy)
		var clock := float(actor["clock"])
		actor["enemy"]["freeze_ticks"] = 12
		visuals.advance(0.2)
		_expect(is_equal_approx(float(actor["clock"]), clock), id + " freeze holds gait")
		actor["enemy"]["freeze_ticks"] = 0
		actor["enemy"]["slow_ticks"] = 30
		actor["enemy"]["slow_permille"] = 400
		visuals.advance(0.2)
		_expect(is_equal_approx(float(actor["clock"]) - clock, 0.08), id + " slow changes gait tempo")
		_expect(JSON.stringify(enemy) == original, id + " snapshots are not mutated")
		actor["enemy"]["x_milli"] = enemy["attack_x_milli"]
		actor["enemy"]["attack_cooldown"] = 1
		_expect(Motion.pose(actor)["row"] == 1 and Motion.pose(actor)["frame"] == 2, id + " winds up before real damage")
		visuals.event({"type": "wall_damage", "entity_id": 11, "source": "enemy"})
		_expect(Motion.pose(actor)["frame"] == 3, id + " contact frame starts on damage event")
		_expect(Motion.pose(actor, scratch).state == "attack" and walking.state == "walk", id + " rendering preserves earlier poses")
		actor["enemy"]["attack_cooldown"] = 20
		visuals.advance(0.15)
		_expect(Motion.pose(actor)["frame"] >= 4, id + " authored follow-through")
		if enemy.get("tags", []).has("boss"):
			actor["enemy"]["special_counter"] = int(enemy["special_interval_ticks"]) - 3
			_expect(Motion.pose(actor)["state"] == "special_windup", id + " telegraphs signature")
			visuals.event({"type": "boss_special", "entity_id": 11})
			_expect(Motion.pose(actor)["row"] == 2 and Motion.pose(actor)["frame"] == 3, id + " signature release frame")
		visuals.event({"type": "death", "entity_id": 11})
		visuals.event({"type": "death", "entity_id": 11})
		_expect(visuals.retired.size() == 1, id + " duplicate death does not duplicate body")
		visuals.sync([])
		visuals.advance(0.5)
		_expect(not visuals.retired.is_empty() and Motion.pose(visuals.retired[0])["row"] == 3, id + " full collapse survives actor removal")
		visuals.advance(2.0)
		_expect(visuals.retired.is_empty(), id + " corpse expires")


func _check_gameplay() -> void:
	viewport = SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	viewport.size_2d_override = Vector2i(1920, 1080)
	viewport.size_2d_override_stretch = true
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(viewport)
	game = (load("res://scenes/gameplay.tscn") as PackedScene).instantiate()
	viewport.add_child(game)
	game.set_process(false)
	game.set_physics_process(false)
	game.get("session").set_physics_process(false)
	game.set("_pointer_inside_window", false)
	sample = game.get("snapshot").duplicate(true)
	sample["defenses"] = {"lava_moat_level": 0, "magic_tower_level": 0}
	sample["projectiles"] = []
	var minors: Array = []
	var ids := ["melee_basic", "armored_guard", "fast_raider", "ranged_hexer", "sky_harrier", "ember_shaman"]
	for i in range(ids.size()):
		var enemy := _enemy(ids[i], i * 2 + 11)
		enemy["x_milli"] = (760 + i % 3 * 430) * 1000
		enemy["y_milli"] = (420 + i / 3 * 340) * 1000
		minors.append(enemy)
	for action in ["walk", "windup", "attack", "hurt", "death"]:
		_set_enemies(minors)
		var visuals: RefCounted = game.get("_creatures")
		for actor in visuals.actors.values():
			actor["clock"] = 0.18
			if action == "windup":
				actor["enemy"]["attack_x_milli"] = actor["enemy"]["x_milli"]
				actor["enemy"]["attack_cooldown"] = 2
			if action in ["attack", "hurt", "death"]:
				visuals.event({"type": {"attack": "wall_damage", "hurt": "damage", "death": "death"}[action], "entity_id": actor["enemy"]["entity_id"]})
		if action == "death":
			sample["enemies"] = []
			game.call("_on_snapshot", sample)
		game.call("_process", 0.06 if action != "death" else 0.58)
		await _capture("minions-" + action)
	for id in ["ember_warlord", "frost_titan", "storm_matron"]:
		var enemy := _enemy(id, 55)
		_set_enemies([enemy])
		await _capture(id + "-walk")
		var actor: Dictionary = game.get("_creatures").actors[55]
		actor["enemy"]["special_counter"] = int(enemy["special_interval_ticks"]) - 2
		await _capture(id + "-windup")
		actor["enemy"]["special_counter"] = 0
		game.call("_on_events", [{"type": "boss_special", "entity_id": 55, "special": enemy["special"]}])
		game.call("_process", 0.13)
		_expect(game.get("effects").size() == 1 and game.get("effects")[0]["kind"] == "boss_wave", id + " one signature effect")
		await _capture(id + "-release")
		game.call("_process", 0.34)
		await _capture(id + "-follow-through")
		var before: Dictionary = Motion.pose(actor)
		paused = true
		game.call("_process", 0.3)
		_expect(Motion.pose(actor) == before, id + " pause freezes cast")
		paused = false
		# Basic attacks during a special must not replace the signature pose.
		game.call("_on_events", [{"type": "wall_damage", "entity_id": 55, "amount": 0, "source": "boss_special"}])
		_expect(Motion.pose(actor)["state"] == "special", id + " special damage keeps signature pose")
		game.set("effects", [] as Array[Dictionary])
		game.call("_on_events", [{"type": "death", "entity_id": 55, "boss": true}])
		sample["enemies"] = []
		game.call("_on_snapshot", sample)
		game.call("_process", 0.86)
		await _capture(id + "-death")
		await _clip(id, enemy)
		# The real attack anchor is much closer to the parapet than the isolated
		# cast showcase. Verify the extended weapon and effect there as well.
		var at_wall := enemy.duplicate(true)
		at_wall["x_milli"] = at_wall["attack_x_milli"]
		_set_enemies([at_wall])
		game.call("_on_events", [{"type": "wall_damage", "entity_id": 55, "amount": 0, "source": "enemy"}])
		game.call("_process", 0.04)
		await _capture(id + "-wall-attack")
		_set_enemies([at_wall])
		game.call("_on_events", [{"type": "boss_special", "entity_id": 55, "special": enemy["special"]}])
		game.call("_process", 0.13)
		await _capture(id + "-wall-special")
		viewport.size = Vector2i(1280, 720)
		await _capture(id + "-wall-special-720p")
		viewport.size = Vector2i(1920, 1080)
	await _check_phase_feedback()
	await _check_interruption_feedback()
	game.free()
	viewport.free()


func _check_phase_feedback() -> void:
	var hud: Control = game.get("_hud")
	var title: Label = hud.get("_boss_name")
	var panel: Control = hud.get("_boss_panel")
	sample["defenses"] = {"lava_moat_level": 4, "magic_tower_level": 4, "freeze_remaining_ticks": 0}
	for id in ["ember_warlord", "frost_titan", "storm_matron"]:
		var boss := _enemy(id, 55)
		boss["boss_phase"] = 2
		boss["special_counter"] = int(boss["special_interval_ticks"]) - 6
		_set_enemies([boss])
		game.call("_on_events", [{"type": "boss_phase", "entity_id": 55, "boss_phase": 2}])
		var actor: Dictionary = game.get("_creatures").actors[55]
		_expect(title.text.contains("Ⅱ") and title.text.contains("0.2"), id + " phase and final warning tenths")
		_expect(Motion.pose(actor)["state"] == "special_windup" and Motion.pose(actor)["frame"] == 2, id + " last windup frame")
		game.call("_process", 0.2)
		await _capture(id + "-phase-two")
		_expect(panel.size.x <= 560 and not panel.get_global_rect().intersects(hud.get("feedback_label").get_global_rect()), id + " warning stays in the existing boss banner")
		boss["special_counter"] = 0
		boss["aftershock_ticks"] = 30 if id == "storm_matron" else 0
		var cast := {"type": "boss_special", "entity_id": 55, "special": boss["special"], "boss_phase": 2, "aftershock_ticks": boss["aftershock_ticks"]}
		game.call("_on_events", [cast])
		sample["enemies"] = [boss]
		if id == "frost_titan":
			sample["defenses"]["freeze_remaining_ticks"] = 120
		if id == "ember_warlord":
			var ally := _enemy("armored_guard", 72)
			ally["haste_ticks"] = 45
			ally["x_milli"] = 750000
			sample["enemies"].append(ally)
		game.call("_on_snapshot", sample)
		_expect(Motion.pose(actor)["frame"] == 3, id + " release uses contact frame")
		game.call("_process", 0.16)
		await _capture(id + "-phase-two-release")
		if id == "storm_matron":
			boss["aftershock_ticks"] = 9
			game.call("_on_snapshot", sample)
			game.call("_process", 0.57)
			_expect(Motion.pose(actor)["state"] == "special_windup" and title.text.contains("0.3"), "storm echo has its own warning and raised club")
			await _capture("storm-echo-warning")
			boss["aftershock_ticks"] = 0
			boss["stun_ticks"] = 15
			game.call("_on_snapshot", sample)
			_expect(Motion.pose(actor)["state"] != "special_windup" and not title.text.contains("0.3"), "stun clears the echo pose and countdown")
			boss["stun_ticks"] = 0
			game.call("_on_snapshot", sample)
			cast["aftershock_ticks"] = 0
			cast["aftershock"] = true
			game.call("_on_events", [cast])
			game.call("_process", 0.09)
			_expect(game.get("effects").back()["aftershock"], "confirmed echo releases a second stroke")
			await _capture("storm-echo-release")
		elif id == "frost_titan":
			game.call("_process", 1.55)
			sample["defenses"]["freeze_remaining_ticks"] = 69
			game.call("_on_snapshot", sample)
			_expect(title.text.contains("2.3") and game.get("effects").is_empty(), "freeze outlives the impact and reflects actual defense state")
			viewport.size = Vector2i(1280, 720)
			await _capture("frost-defenses-still-frozen-720p")
			viewport.size = Vector2i(1920, 1080)
			sample["defenses"]["freeze_remaining_ticks"] = 0
			game.call("_on_snapshot", sample)
			_expect(not title.text.contains("2.3"), "defense thaw removes warning")
			await _capture("frost-defenses-thawed")
		else:
			var ally: Dictionary = game.get("_creatures").actors[72]
			var initial := float(ally["clock"])
			game.call("_process", 0.2)
			_expect(is_equal_approx(float(ally["clock"]) - initial, 0.25), "war cry visibly accelerates allied movement")
	_set_enemies([_enemy("armored_guard", 32)])
	game.call("_on_events", [{"type": "hit", "entity_id": 32, "vx_milli": 44000, "vy_milli": 0, "power": true}])
	_expect(game.get("effects")[0]["armored"], "armor uses metal fragments")
	game.call("_process", 0.04)
	await _capture("guard-heavy-impact")
	game.call("_on_events", [{"type": "death", "entity_id": 32}])
	sample["enemies"] = []
	game.call("_on_snapshot", sample)
	game.call("_process", 0.18)
	await _capture("guard-heavy-collapse")


func _set_enemies(enemies: Array) -> void:
	game.set("_creatures", Creatures.new())
	game.set("effects", [] as Array[Dictionary])
	game.set("floating_texts", [] as Array[Dictionary])
	sample["enemies"] = enemies.duplicate(true)
	game.call("_on_snapshot", sample)
	game.get("_creatures").advance(0.18)


func _check_interruption_feedback() -> void:
	var hud: Control = game.get("_hud")
	var title: Label = hud.get("_boss_name")
	var panel: Control = hud.get("_boss_panel")
	var timer: Label = hud.get("_defense_label")
	var moat: Label = hud.get("_moat_label")
	var original := str(app.get("settings").get("language", "zh_CN"))
	var original_size := viewport.size
	viewport.size = Vector2i(1280, 720)
	for locale in ["zh_CN", "en_US"]:
		app.get("settings")["language"] = locale
		var boss := _enemy("frost_titan", 78)
		boss["boss_phase"] = 2
		boss["special_counter"] = int(boss["special_interval_ticks"]) - 12
		sample["tick"] = 160
		sample["defenses"] = {"lava_moat_level": 0, "magic_tower_level": 0}
		_set_enemies([boss])
		_expect(title.text.contains(app.call("text", "hud.nova_warning") % 0.4), locale + " no false threat to unbuilt defenses")
		sample["enemies"] = [boss]
		boss["freeze_ticks"] = 18
		boss["stun_ticks"] = 18
		sample["tick"] = 161
		game.call("_on_snapshot", sample)
		_expect(title.text.contains(app.call("text", "hud.cast_paused") % 0.6), locale + " ice pauses a charge without cancelling it")
		await _capture(locale + "-cast-paused")
		boss["freeze_ticks"] = 0
		boss["stun_ticks"] = 0
		sample["tick"] = 179
		game.call("_on_snapshot", sample)
		_expect(title.text.contains(app.call("text", "hud.nova_warning") % 0.4), locale + " thaw resumes at the old charge")
		sample["defenses"] = {"lava_moat_level": 4, "magic_tower_level": 4, "freeze_remaining_ticks": 69}
		boss["stun_ticks"] = 15
		boss["special_counter"] = 0
		sample["tick"] = 180
		game.call("_on_snapshot", sample)
		_expect(title.text.contains(app.call("text", "hud.cast_interrupted")), locale + " lightning reset confirms interruption")
		_expect(timer.text == app.call("text", "hud.defense_frozen") % 2.3 and not moat.visible, locale + " ice remains in equipment row during interruption")
		await _capture(locale + "-cast-interrupted")
		_expect(panel.size.x <= 560 and title.get_theme_font("font").get_string_size(title.text, HORIZONTAL_ALIGNMENT_LEFT, -1, 24).x <= 560, locale + " interruption fits banner")
		_expect((timer.get_parent() as Control).size.x <= 350, locale + " timer fits equipment row")
		app.get("settings")["language"] = "en_US" if locale == "zh_CN" else "zh_CN"
		hud.call("update_snapshot", sample)
		_expect(title.text.contains(app.call("text", "hud.cast_interrupted")) and timer.text == app.call("text", "hud.defense_frozen") % 2.3, locale + " translating a live confirmation keeps both messages")
		app.get("settings")["language"] = locale
		sample["tick"] = 210
		boss["stun_ticks"] = 0
		game.call("_on_snapshot", sample)
		_expect(title.text.contains(app.call("text", "hud.defense_frozen") % 2.3) and timer.text == "4" and moat.visible, locale + " confirmation expires and ice appears only once")
		sample["defenses"]["lava_moat_level"] = 0
		sample["defenses"]["freeze_remaining_ticks"] = 48
		_set_enemies([_enemy("armored_guard", 79)])
		_expect(not panel.visible and timer.text == app.call("text", "hud.defense_frozen") % 1.6, locale + " ice outlives its caster")
		_expect(not hud.get("_moat_icon").visible and hud.get("_tower_icon").visible, locale + " only installed defenses marked frozen")
		await _capture(locale + "-ice-after-boss")
		sample["defenses"]["freeze_remaining_ticks"] = 0
		game.call("_on_snapshot", sample)
		_expect(timer.text == "4" and moat.visible and moat.text == "0", locale + " thaw restores both research levels")
		boss = _enemy("storm_matron", 80)
		boss["boss_phase"] = 2
		boss["aftershock_ticks"] = 9
		boss["special_counter"] = 21
		_set_enemies([boss])
		sample["enemies"] = [boss]
		sample["tick"] = 211
		boss["aftershock_ticks"] = 0
		boss["stun_ticks"] = 12
		boss["freeze_ticks"] = 12
		game.call("_on_snapshot", sample)
		_expect(title.text.contains(app.call("text", "hud.echo_cancelled")), locale + " freezing cancels pending echo")
		await _capture(locale + "-echo-cancelled")
		boss["entity_id"] = 81
		game.call("_on_snapshot", sample)
		var plain := title.text
		_expect(plain == app.call("text", "enemy.storm_boss") + "  Ⅱ", locale + " ordinary control on a new entity has no confirmation")
		boss["special_counter"] = 0
		game.call("_on_snapshot", sample)
		_expect(title.text == plain, locale + " resetting an unannounced cast never reports a stop")
		boss.erase("entity_id")
		boss["stun_ticks"] = 0
		boss["freeze_ticks"] = 0
		boss["aftershock_ticks"] = 5
		hud.call("update_snapshot", sample)
		boss["aftershock_ticks"] = 0
		boss["stun_ticks"] = 10
		hud.call("update_snapshot", sample)
		_expect(title.text == plain, locale + " snapshots without identity do not infer interruptions")
	app.get("settings")["language"] = original
	viewport.size = original_size


func _check_live_bosses() -> void:
	# Arrange one boss at the castle, then use the real fixed-tick model and
	# GameSession signals for every attack, signature and terminal death.
	for id in ["ember_warlord", "frost_titan", "storm_matron"]:
		var live := (load("res://scenes/gameplay.tscn") as PackedScene).instantiate()
		root.add_child(live)
		live.set_process(false)
		live.set_physics_process(false)
		live.set("_pointer_inside_window", false)
		var session: Node = live.get("session")
		session.set_physics_process(false)
		var profile: Dictionary = app.call("_default_profile")
		profile["tutorial_complete"] = true
		profile["upgrades"]["wall_repair"] = 100
		app.set("profile", profile)
		var run_id: String = "creature-live-" + str(id) + "-" + str(Time.get_ticks_usec())
		session.call("start", app.get("content").rules, "stage_001", 913, profile, run_id)
		var model: RefCounted = session.get("_model")
		model.set("spawn_queue", [{"tick": 1, "wave": 1, "enemy_id": id, "y_milli": 600000}] as Array[Dictionary])
		var counts := {"basic": 0, "special": 0, "death": 0, "contact_pose": 0, "cast_pose": 0}
		session.connect("events_produced", func(events: Array) -> void:
			for event in events:
				var kind := str(event.get("type", ""))
				if kind == "death":
					counts["death"] += 1
				var actor: Dictionary = live.get("_creatures").actors.get(int(event.get("entity_id", -1)), {})
				if actor.is_empty():
					continue
				if kind == "wall_damage" and event.get("source", "") == "enemy":
					counts["basic"] += 1
					if Motion.pose(actor)["state"] in ["attack", "special", "special_windup"]:
						counts["contact_pose"] += 1
				if kind == "boss_special":
					counts["special"] += 1
					if Motion.pose(actor)["state"] == "special" and Motion.pose(actor)["frame"] == 3:
						counts["cast_pose"] += 1
		)
		for tick in range(390):
			session.call("_physics_process", 1.0 / 30.0)
			if tick == 0:
				model.get("enemies")[0]["x_milli"] = model.get("enemies")[0]["attack_x_milli"]
			live.call("_process", 1.0 / 30.0)
			if tick % 30 == 0:
				await process_frame
		_expect(counts["basic"] > 10 and counts["special"] >= 2, id + " real model exercises basic and signature cycles")
		_expect(counts["cast_pose"] == counts["special"] and counts["contact_pose"] == counts["basic"], id + " real event/pose timing matches")
		model.get("enemies")[0]["hp"] = 0
		session.call("_physics_process", 1.0 / 30.0)
		_expect(model.get("status") == "victory" and counts["death"] == 1, id + " core terminates before presentation delay")
		_expect(live.get("_result_overlay") == null and live.get("_result_delay") > 1.0, id + " final boss collapse remains visible")
		_expect(not app.get("profile")["reward_ledger"].is_empty(), id + " rewards persisted before collapse delay")
		live.call("_process", 0.7)
		_expect(live.get("_result_overlay") == null and not live.get("_creatures").retired.is_empty(), id + " death remains visible mid-collapse")
		live.call("_process", 0.7)
		_expect(live.get("_result_overlay") != null and live.get("_pending_result").is_empty(), id + " result appears once after collapse")
		print("[CREATURE LIVE] %s %s" % [id, counts])
		live.free()


func _clip(id: String, enemy: Dictionary) -> void:
	if not OS.get_cmdline_user_args().has("--movie") or DisplayServer.get_name().contains("headless"):
		return
	_set_enemies([enemy])
	var original_size := viewport.size
	viewport.size = Vector2i(960, 540)
	var visuals: RefCounted = game.get("_creatures")
	var actor: Dictionary = visuals.actors[55]
	for frame in range(120):
		var t := frame / 20.0
		if t < 1.0:
			actor["enemy"]["x_milli"] = 1100000
		elif t < 2.0:
			actor["enemy"]["special_counter"] = int(enemy["special_interval_ticks"]) - int((2.0 - t) * 30)
		elif frame == 40:
			actor["enemy"]["special_counter"] = 0
			game.call("_on_events", [{"type": "boss_special", "entity_id": 55, "special": enemy["special"]}])
		elif frame == 67:
			game.set("effects", [] as Array[Dictionary])
			game.call("_on_events", [{"type": "death", "entity_id": 55, "boss": true}])
			sample["enemies"] = []
			game.call("_on_snapshot", sample)
		game.call("_process", 1.0 / 20.0)
		await _capture("frames/" + id + "/%04d" % frame)
	viewport.size = original_size


func _capture(label: String) -> void:
	if not OS.get_cmdline_user_args().has("--capture") or DisplayServer.get_name().contains("headless"):
		return
	game.queue_redraw()
	await process_frame
	await RenderingServer.frame_post_draw
	var path := OUTPUT.path_join(label + ".png")
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var image := viewport.get_texture().get_image()
	_expect(image.save_png(path) == OK, "capture " + label)


func _expect(condition: bool, message: String) -> void:
	if condition:
		passes += 1
	else:
		failures.append(message)
