extends SceneTree
## Real scene transitions in an isolated --script profile. Pass -- --immediate
## to click Continue while menu prefetch is still in flight.
const Art = preload("res://src/presentation/art/game_art.gd")
const Motion = preload("res://src/presentation/art/creature_animation.gd")
var failures: Array[String] = []
var app: Node


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	app = root.get_node("GameApp")
	if DisplayServer.get_name().contains("headless") or app.save_service.base_directory != "user://automated-app-data":
		push_error("Battle entry requires a display and an isolated --script profile")
		quit(2)
		return
	app.set_process(false)
	app.profile.tutorial_complete = true
	app.settings.merge({"quality": "high", "auto_fire": false}, true)
	var immediate := OS.get_cmdline_user_args().has("--immediate")
	await _enter(1, immediate)
	if failures.is_empty():
		app.profile.upgrades.lava_moat = 2
		app.profile.highest_unlocked_stage = 10
		await _enter(10, false)
	for error in failures:
		push_error(error)
	print("[ENTRY] failures=", failures.size())
	paused = false
	app.audio.shutdown()
	quit(0 if failures.is_empty() else 1)


func _enter(number: int, immediate: bool) -> void:
	app.return_to_menu()
	await scene_changed
	await RenderingServer.frame_post_draw
	var menu := current_scene
	var before: Dictionary = app.profile.duplicate(true)
	var start := Time.get_ticks_usec()
	var previous := start
	var menu_peak := 0
	while menu.is_processing() and previous - start < 10000000:
		await process_frame
		var now := Time.get_ticks_usec()
		menu_peak = maxi(menu_peak, now - previous)
		previous = now
		if immediate and not Art._pending_key.is_empty():
			break
	if immediate and Art._pending_key.is_empty():
		failures.append("Immediate entry did not exercise an in-flight request")
	if not immediate and (menu.is_processing() or not Art._pending_key.is_empty() or app.get("_gameplay_scene") == null):
		failures.append("Menu did not finish warming the battle")
	if app.profile != before:
		failures.append("Speculative loading mutated player progress")
	var warm_ms := (Time.get_ticks_usec() - start) / 1000.0
	var expected := "stage_%03d" % number
	var button := menu.find_child("ContinueButton", true, false) as Button
	start = Time.get_ticks_usec()
	button.pressed.emit()
	if app.current_stage_id != expected:
		failures.append("Continue selected the wrong stage")
		return
	await scene_changed
	await RenderingServer.frame_post_draw
	var first := Time.get_ticks_usec()
	var battle := current_scene
	var session := battle.get_node("GameSession") as DefenderGameSession
	var floor_key := "battle" if number == 1 else "lava"
	if not Art._textures.has(floor_key) or not Art._pending_key.is_empty():
		failures.append("Terrain request unresolved after scene change")
	for art in Motion.stage_sheets(session.stage_enemy_ids()):
		if not Art._textures.has("anim_" + art) or not Motion._frames.has(art):
			failures.append("Missing sheet before combat: " + art)
	var keys := Art._textures.keys()
	session.queue_command({"type": "fire_started"})
	previous = first
	var largest := 0
	var peak_tick := 0
	var peak_arrows := 0
	while previous - first < 3500000:
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var snapshot: Dictionary = battle.get("snapshot")
		peak_arrows = maxi(peak_arrows, snapshot.projectiles.size())
		if now - previous > largest:
			largest = now - previous
			peak_tick = int(snapshot.tick)
		previous = now
	if keys != Art._textures.keys() or peak_arrows < 1 or paused:
		failures.append("Unexpected texture miss, missing volley, or focus loss")
	print("[ENTRY] stage=%d immediate=%s menu_ms=%.2f menu_peak_ms=%.2f click_to_frame_ms=%.2f max_3.5s_ms=%.2f peak_tick=%d arrows=%d" % [
		number, immediate, warm_ms, menu_peak / 1000.0, (first - start) / 1000.0, largest / 1000.0, peak_tick, peak_arrows])
