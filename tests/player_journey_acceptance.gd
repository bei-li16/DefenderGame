extends SceneTree

# Use the real autoload, scene transitions, tutorial, live battle session and
# slot files. Advance only the session clock while autoplaying the first map.
const RUN_SEED := 7001
var app: Node
var failures: Array[String] = []
var checks := 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	app = root.get_node_or_null("GameApp")
	if app == null or not OS.get_cmdline_args().has("--script") or app.save_service.base_directory != "user://automated-app-data":
		push_error("Player journey requires the automated save directory")
		quit(1)
		return
	app.set_process(false)
	if not app.initialized_ok or app.active_save_slot != 1 or not app.profile.reward_ledger.is_empty():
		push_error("Expected a freshly initialized first slot")
		quit(1)
		return
	var fresh: Dictionary = app.profile.duplicate(true)
	app.return_to_menu()
	await scene_changed
	_check_stage_cards(false)
	var locked: Dictionary = app.start_stage("stage_002", RUN_SEED)
	_check(locked.get("error_code") == "stage_locked" and app.current_run_id.is_empty(), "Locked stage started")
	var started: Dictionary = app.start_stage("stage_001", RUN_SEED)
	if not started.get("ok", false):
		push_error("Could not start the first battle")
		quit(1)
		return
	await scene_changed
	var session := current_scene.get_node_or_null("GameSession") as DefenderGameSession
	if session == null or not paused or current_scene.get("_tutorial_hint") == null:
		push_error("Missing first-run tutorial or session")
		quit(1)
		return
	var buttons: Array[Node] = current_scene.get("_tutorial_hint").find_children("*", "Button", true, false)
	if buttons.size() != 1:
		push_error("Missing tutorial action")
		quit(1)
		return
	(buttons[0] as Button).pressed.emit()
	_check(not paused and app.profile.tutorial_complete, "Tutorial did not persist or resume")
	var before_damage := int(session.current_snapshot().attack_stats.damage)
	var outcome := _play_first_stage(session)
	_check(outcome.run_id == started.run_id and outcome.stage_id == "stage_001", "Run identity changed")
	if outcome.status != "victory":
		push_error("Fresh player did not clear the first stage")
		quit(1)
		return
	_check(outcome.kills > 0 and outcome.spells_cast > 0, "Autoplay skipped combat")
	_check(app.profile.stats.battles_won == 1 and app.profile.stats.total_kills == outcome.kills,
		"Live session failed to settle exactly one victory")
	_check(app.profile.coins >= fresh.coins + outcome.coins and app.profile.xp >= fresh.xp + outcome.xp,
		"Missing stage rewards")
	_check(app.profile.highest_unlocked_stage == 2 and app.profile.reward_ledger == [outcome.idempotency_key],
		"Incorrect progression or ledger")
	print("[JOURNEY] seed=%d tick=%d wall=%d%% kills=%d casts=%d coins=%d xp=%d" % [
		RUN_SEED, outcome.tick, outcome.wall_percent, outcome.kills, outcome.spells_cast, app.profile.coins, app.profile.xp])
	app.return_to_menu("research")
	await scene_changed
	var wallet := int(app.profile.coins)
	var purchase: Dictionary = app.purchase_upgrade("strength")
	var price := int(purchase.get("price", 0))
	_check(purchase.get("ok", false) and price > 0 and app.profile.upgrades.strength == 1,
		"Strength unavailable after first victory")
	_check(app.profile.coins == wallet - price and app.profile.stats.coins_spent == price, "Incorrect charge")
	var saved: Dictionary = app.profile.duplicate(true)
	var reload_result: Dictionary = app.save_service.load_profile_slot(1, {})
	_check(reload_result.get("ok", false) and _same_progress(saved, reload_result.get("payload", {})), "Disk profile differs from memory")
	for slot in [2, 3]:
		var switched: Dictionary = app.switch_save_slot(slot)
		_check(switched.get("ok", false) and app.active_save_slot == slot and app.profile.install_id != fresh.install_id,
			"Could not open independent slot %d" % slot)
		_check(app.profile.coins == fresh.coins and app.profile.upgrades.strength == 0 and
			app.profile.highest_unlocked_stage == 1 and not app.profile.tutorial_complete and app.profile.reward_ledger.is_empty(),
			"Slot %d inherited progress" % slot)
	var restored: Dictionary = app.switch_save_slot(1)
	_check(restored.get("ok", false) and app.active_save_slot == 1 and _same_progress(saved, app.profile), "First profile not restored")
	app.initialize()
	_check(app.initialized_ok and _same_progress(saved, app.profile), "Reinitialization changed the saved career")
	var before_duplicate: Dictionary = app.profile.duplicate(true)
	var duplicate: Dictionary = app.settle_run(outcome)
	_check(duplicate.get("duplicate", false) and app.profile == before_duplicate, "Reload allowed duplicate settlement")
	_check_stage_cards(true)
	var next: Dictionary = app.start_stage("stage_002", RUN_SEED)
	if next.get("ok", false):
		await scene_changed
		var second := current_scene.get_node("GameSession") as DefenderGameSession
		var snapshot := second.current_snapshot()
		_check(not paused and snapshot.stage_id == "stage_002" and snapshot.run_id != outcome.run_id, "Progression failed")
		_check(snapshot.attack_stats.damage > before_damage, "Purchased research did not affect the next battle")
		print("[JOURNEY] strength=%d spent=%d balance=%d arrow=%d->%d" % [
			app.profile.upgrades.strength, price, app.profile.coins, before_damage, snapshot.attack_stats.damage])
		app.return_to_menu()
		await scene_changed
	else:
		_check(false, "Newly unlocked stage could not start")
	app.audio.stop_all()
	for failure in failures:
		push_error("[JOURNEY] " + failure)
	print("[JOURNEY] %d checks, %d failed" % [checks, failures.size()])
	quit(0 if failures.is_empty() else 1)


func _check_stage_cards(after_win: bool) -> void:
	current_scene.call("_show_stage_select")
	var first := current_scene.find_child("Stage_1", true, false) as Button
	var second := current_scene.find_child("Stage_2", true, false) as Button
	_check(first != null and not first.disabled and second != null and second.disabled != after_win,
		"Stage availability on the menu does not match progression")


func _same_progress(saved: Dictionary, loaded: Dictionary) -> bool:
	# JSON numbers can round-trip as floats. Compare the player-visible
	# values and ledger, including the actual research and career counters.
	var keys := ["install_id", "coins", "xp", "crystals", "current_weapon_id", "highest_unlocked_stage",
		"tutorial_complete", "upgrades", "best_results", "reward_ledger", "stats", "honors", "honor_reward_ledger"]
	var matches := true
	for key in keys:
		if JSON.parse_string(JSON.stringify(saved.get(key))) != JSON.parse_string(JSON.stringify(loaded.get(key))):
			print("[JOURNEY] changed field %s %s -> %s" % [key, saved.get(key), loaded.get(key)])
			matches = false
	return matches


func _play_first_stage(session: DefenderGameSession) -> Dictionary:
	session.queue_command({"type": "fire_started"})
	for i in range(9000):
		var frame: Dictionary = current_scene.get("snapshot")
		if frame.status != "running":
			break
		var target: Dictionary = {}
		for enemy in frame.enemies:
			if target.is_empty() or enemy.x_milli < target.x_milli:
				target = enemy
		if not target.is_empty():
			session.queue_command({"type": "aim", "x_milli": target.x_milli, "y_milli": target.y_milli})
			for skill_id in ["fire_ball", "glacial_spike"]:
				if skill_id == "fire_ball" and frame.enemies.size() < 2:
					continue
				var skill: Dictionary = frame.skill_definitions[skill_id]
				if frame.skill_cooldowns.get(skill_id, 0) == 0 and frame.mana >= skill.mana_cost:
					session.queue_command({"type": "cast_skill", "skill_id": skill_id})
					break
		session._physics_process(1.0 / Engine.physics_ticks_per_second)
	return session.current_result()


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures.append(message)
