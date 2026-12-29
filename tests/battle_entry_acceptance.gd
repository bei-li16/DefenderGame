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
	if failures.is_empty():
		await _check_menu_residency()
	if failures.is_empty():
		_check_small_icons((current_scene as Control).theme)
		await _check_stage_plans()
		_check_changed_plan()
	for error in failures:
		push_error(error)
	print("[ENTRY] failures=", failures.size())
	paused = false
	app.audio.shutdown()
	quit(0 if failures.is_empty() else 1)


func _enter(number: int, immediate: bool) -> void:
	var requested := Time.get_ticks_usec()
	app.return_to_menu()
	await scene_changed
	var attached := Time.get_ticks_usec()
	await RenderingServer.frame_post_draw
	var shown := Time.get_ticks_usec()
	var menu := current_scene
	var button := menu.find_child("ContinueButton", true, false) as Button
	if not Art._textures.has("menu") or button == null or not button.is_visible_in_tree() or button.disabled or not button.get_rect().has_area():
		failures.append("First menu frame is missing its backdrop or usable Continue button")
		return
	var backdrop: WeakRef = weakref(Art._textures["menu"])
	var before: Dictionary = app.profile.duplicate(true)
	# Measure complete draw-to-draw intervals, including the frame in which
	# the last pending texture is collected and processing is switched off.
	var previous := shown
	var menu_peak := 0
	var peak_frame := 0
	var peak_step := 0
	var peak_texture := ""
	var menu_frames := 0
	var over_33 := 0
	while menu.is_processing() and previous - shown < 10000000:
		var step := int(menu.get("_warm_step"))
		var pending := ",".join(Art._pending.keys())
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		menu_frames += 1
		if now - previous > 33333:
			over_33 += 1
		if now - previous > menu_peak:
			menu_peak = now - previous
			peak_frame = menu_frames
			peak_step = step
			peak_texture = pending + "->" + ",".join(Art._pending.keys())
		previous = now
		if Art._pending.size() > Art.MAX_WARM_REQUESTS:
			failures.append("More threaded requests than available slots")
		if immediate and not Art._pending.is_empty():
			break
	if immediate and Art._pending.is_empty():
		failures.append("Immediate entry did not exercise an in-flight request")
	if not immediate and (menu.is_processing() or not Art._pending.is_empty() or app.get("_gameplay_scene") == null):
		failures.append("Menu did not finish warming the battle")
	if not immediate:
		for key in Art.BATTLE_KEYS:
			if not Art._textures.has(key):
				failures.append("Missing common texture after warmup: " + key)
	if app.profile != before:
		failures.append("Speculative loading mutated player progress")
	var warm_ms := (previous - shown) / 1000.0
	var expected := "stage_%03d" % number
	var start := Time.get_ticks_usec()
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
	if not Art._textures.has(floor_key) or not Art._pending.is_empty():
		failures.append("Terrain request unresolved after scene change")
	if Art._textures.has("menu") or backdrop.get_ref() != null:
		failures.append("Battle retained the menu backdrop")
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
	print("[MENU] stage=%d attach_ms=%.2f draw_ms=%.2f request_to_frame_ms=%.2f frames=%d over33=%d peak_frame=%d peak_step=%d pending=%s request_to_battle_ms=%.2f" % [
		number, (attached - requested) / 1000.0, (shown - attached) / 1000.0, (shown - requested) / 1000.0, menu_frames,
		over_33, peak_frame, peak_step, peak_texture, (first - requested) / 1000.0])
	print("[ENTRY] stage=%d immediate=%s menu_ms=%.2f menu_peak_ms=%.2f click_to_frame_ms=%.2f max_3.5s_ms=%.2f peak_tick=%d arrows=%d" % [
		number, immediate, warm_ms, menu_peak / 1000.0, (first - start) / 1000.0, largest / 1000.0, peak_tick, peak_arrows])


func _check_menu_residency() -> void:
	# Switch to a new slot's early-stage loadout after a late-stage battle.
	var boss: WeakRef = weakref(Art.texture("anim_dragon"))
	var moat: WeakRef = weakref(Art.texture("lava"))
	app.profile.highest_unlocked_stage = 1
	app.profile.upgrades.lava_moat = 0
	app.return_to_menu()
	await scene_changed
	var menu := current_scene
	var start := Time.get_ticks_msec()
	while menu.is_processing() and Time.get_ticks_msec() - start < 10000:
		await process_frame
	await RenderingServer.frame_post_draw
	if menu.is_processing() or boss.get_ref() != null or moat.get_ref() != null:
		failures.append("Previous battle sheets or lava survived the menu change")
	var shared: WeakRef = weakref(Art.texture("anim_snail"))
	for cycle in 3:
		menu.call("_show_tutorial", "bosses")
		await RenderingServer.frame_post_draw
		var portraits := []
		for art in ["dragon", "giant", "matron"]:
			if not Motion._frames.has(art):
				failures.append("Missing guide portrait: " + art)
			portraits.append(weakref(Art.texture("anim_" + art)))
		menu.call("_show_tutorial", "controls")
		await process_frame
		await RenderingServer.frame_post_draw
		for portrait in portraits:
			if portrait.get_ref() != null:
				failures.append("A closed guide retained its portrait")
		if shared.get_ref() == null or Art._textures.get("anim_snail") != shared.get_ref():
			failures.append("The guide discarded a shared next-stage texture")
	print("[CACHE] guide_cycles=3 sheets=", Motion._frames.keys(), " textures=", Art._textures.size())


func _check_small_icons(theme: Theme) -> void:
	# Keep readback out of the timed draw loops and of the production cache.
	var sheet := Art.texture("ui_symbols").get_image()
	if sheet == null or (sheet.is_compressed() and sheet.decompress() != OK):
		failures.append("Cannot inspect the symbol atlas")
		return
	var cell := sheet.get_size() / 4
	for example in [["HSlider", "grabber", 0, 24], ["HSlider", "grabber_highlight", 0, 28],
			["CheckBox", "checked", 14, 32], ["CheckBox", "unchecked", 15, 32]]:
		var icon := theme.get_icon(example[1], example[0])
		var peer := "VSlider" if example[0] == "HSlider" else "CheckButton"
		if theme.get_icon(example[1], peer) != icon:
			failures.append("Duplicate theme icon: " + str(example[1]))
		var index := int(example[2])
		var side := int(example[3])
		var expected := sheet.get_region(Rect2i(Vector2i(index % 4, index / 4) * cell, cell))
		expected.resize(side, side, Image.INTERPOLATE_LANCZOS)
		var actual := icon.get_image()
		if actual == null or actual.get_size() != Vector2i(side, side) or actual.get_data() != expected.get_data():
			failures.append("Incorrect cropped theme icon: " + str(example[1]))
	print("[CACHE] small_icons=4")


func _check_stage_plans() -> void:
	# Compare the lightweight menu preview with the full shuffled spawn plan.
	# Go back to the original slot's stage to exercise eviction as well.
	var menu := current_scene
	var original := int(app.profile.highest_unlocked_stage)
	var samples := [31, 34, 37, 40, 50, 60, 100, 1000000, original]
	for number in samples:
		app.profile.highest_unlocked_stage = number
		menu.call("_show_main_navigation")
		var started := Time.get_ticks_msec()
		while menu.is_processing() and Time.get_ticks_msec() - started < 10000:
			await RenderingServer.frame_post_draw
		var stage: Dictionary = app.content.find_by_id("stages", "stage_%03d" % number)
		var ids := PackedStringArray()
		for group in stage["groups"]:
			ids.append(group["enemy_id"])
		var expected := Motion.stage_sheets(ids)
		if menu.is_processing() or not Art._pending.is_empty() or menu.get("_warm_sheets") != expected:
			failures.append("Menu did not finish the expected stage plan: %d" % number)
		for art in Motion.SETTINGS:
			if Art._textures.has("anim_" + art) != expected.has(art):
				failures.append("Wrong sheet residency at stage %d: %s" % [number, art])
	print("[CACHE] stage_plans=", samples.size(), " final_textures=", Art._textures.size())


func _check_changed_plan() -> void:
	# Replan before either request can be polled. Stage 1 uses neither a
	# moat nor a dragon. A late completion must not put them back in cache.
	Art.warm_texture("lava")
	Art.warm_texture("anim_dragon")
	Art.warm_texture("anim_matron")
	if Art._pending.size() != 2 or Art._pending.has("anim_matron"):
		failures.append("Prefetch did not retain exactly two bounded requests")
	current_scene.call("_show_main_navigation")
	if Art._pending.size() != 2:
		failures.append("Switching stage plans blocked on an obsolete texture")
	Art.finish_warmup()
	if not Art._pending.is_empty() or Art._textures.has("lava") or Art._textures.has("anim_dragon"):
		failures.append("An obsolete terrain or sheet survived a changed plan")
	# Restore the previous loadout before polling the outstanding request.
	Art.warm_texture("lava")
	current_scene.call("_show_main_navigation")
	if Art._pending.get("lava", true):
		failures.append("A dry map kept a pending lava request")
	app.profile.upgrades.lava_moat = 1
	current_scene.call("_show_main_navigation")
	Art.finish_warmup()
	if not Art._textures.has("lava"):
		failures.append("Switching back discarded an in-flight texture")
	app.profile.upgrades.lava_moat = 0
	current_scene.call("_show_main_navigation")
	# The player can still request a previously dropped asset on demand.
	Art.warm_texture("anim_dragon")
	Art.release_texture("anim_dragon")
	var dragon := Art.texture("anim_dragon")
	if dragon == null or not Art._pending.is_empty() or Art._textures.get("anim_dragon") != dragon:
		failures.append("On-demand access did not join a discarded request")
	Art.release_texture("anim_dragon")
	print("[CACHE] changed_plan=1 pending=", Art._pending.size())
