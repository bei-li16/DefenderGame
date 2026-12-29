extends SceneTree

var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var menu_scene := load("res://scenes/main_menu.tscn") as PackedScene
	var gameplay_scene := load("res://scenes/gameplay.tscn") as PackedScene
	var app := root.get_node("GameApp")
	var original_settings: Dictionary = app.get("settings").duplicate(true)
	var original_profile: Dictionary = app.get("profile").duplicate(true)
	var layout_profile := original_profile.duplicate(true)
	layout_profile["tutorial_complete"] = true
	layout_profile["highest_unlocked_stage"] = 10
	# Learned spells show the equipment action, leaving less room for the
	# richer current/next comparison than a locked-node-only fixture.
	for skill in app.get("content").rules.get("skills", []):
		layout_profile["upgrades"][skill["upgrade_id"]] = 3
	app.set("profile", layout_profile)
	for locale in ["zh_CN", "en_US"]:
		var localized_settings := original_settings.duplicate(true)
		localized_settings["language"] = locale
		app.set("settings", localized_settings)
		for viewport_size in [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440)]:
			await _check_scene(menu_scene, "MainMenu-%s" % locale, viewport_size)
			await _check_scene(gameplay_scene, "Gameplay-%s" % locale, viewport_size)
		await _check_window_scale(app, gameplay_scene, menu_scene, locale)
	app.set("settings", original_settings)
	app.call("_apply_settings", false)
	app.set("profile", original_profile)
	for failure in failures:
		push_error("[LAYOUT FAIL] " + failure)
	print("[LAYOUT] 2 locales x 4 resolutions x menu/gameplay states + 6 window sizes x 9 UI scales; failures=%d" % failures.size())
	quit(failures.size())


func _check_window_scale(app: Node, gameplay_scene: PackedScene, menu_scene: PackedScene, locale: String) -> void:
	# The fixed-size SubViewport tests cannot detect an incorrect Window
	# transform, cropped world edges or HUD overlap at non-default zoom.
	var original_size := root.size
	app.get("settings")["ui_scale"] = 1.25
	app.call("_apply_settings", false)
	var game := gameplay_scene.instantiate() as Node2D
	root.add_child(game)
	game.set_physics_process(false)
	game.get("session").set_physics_process(false)
	var status := game.find_child("StatusPanel", true, false) as Control
	var readout := game.find_child("TacticalReadout", true, false) as Control
	var hud: Control = game.get("_hud")
	var hint := readout.find_child("CastHint", true, false) as Label
	var stats: Label = hud.get("_tactical_label")
	var snapshot: Dictionary = game.get("snapshot").duplicate(true)
	var dock := game.find_child("SkillDock", true, false) as Control
	var world := Vector2(1920, 1080)
	var sizes := [Vector2i(1280, 720), Vector2i(1366, 768), Vector2i(1920, 1080), Vector2i(2560, 1440), Vector2i(1280, 960), Vector2i(1680, 720)]
	for dimensions in sizes:
		root.size = dimensions
		for percent in range(85, 126, 5):
			var factor := float(percent) / 100.0
			app.get("settings")["ui_scale"] = factor
			app.call("_apply_settings", false)
			await process_frame
			var label := "%s %s %d%%" % [locale, root.size, percent]
			var visible_rect := root.get_visible_rect()
			var transform := game.get_global_transform_with_canvas()
			_expect((transform * world).is_equal_approx(visible_rect.end), label + " shows the full battlefield")
			_expect((transform.affine_inverse() * visible_rect.get_center()).is_equal_approx(world * 0.5), label + " aims at the world center")
			_expect(is_equal_approx(root.content_scale_factor, factor) and dock.get_global_transform_with_canvas().get_scale().is_equal_approx(Vector2.ONE), label + " preserves HUD zoom")
			_expect(visible_rect.encloses(dock.get_global_rect()) and visible_rect.encloses(status.get_global_rect()), label + " keeps both HUD corners accessible")
			_expect(not readout.get_global_rect().intersects(status.get_global_rect()) and not readout.get_global_rect().intersects(dock.get_global_rect()), label + " separates the tactical readout")
			# Use an identical clock and unchanged combat stats to exercise cache invalidation.
			var clock_y := stats.global_position.y
			for selected in ["fire_ball", ""]:
				snapshot["selected_skill"] = selected
				hud.call("update_snapshot", snapshot)
				await process_frame
				var key := "hud.cast_hint" if selected.is_empty() else "hud.cast_cancel"
				_expect(hint.text.replace("\n", " · ") == app.call("text", key), label + " updates " + key)
				_expect(is_equal_approx(clock_y, stats.global_position.y), label + " keeps clock stable")
				_expect(visible_rect.encloses(readout.get_global_rect()) and readout.get_global_rect().encloses(hint.get_global_rect()), label + " contains cast controls")
				_expect(not stats.get_global_rect().intersects(hint.get_global_rect()) and hint.get_line_count() <= 2 and hint.get_minimum_size().y <= hint.size.y, label + " fits both actions")
			var physical := root.get_final_transform() * visible_rect
			var fit := minf(root.size.x / world.x, root.size.y / world.y)
			_expect((physical.size - world * fit).length() < 2.0 and (physical.get_center() - Vector2(root.size) * 0.5).length() < 2.0, label + " centers the letterboxed playfield")
	app.get("settings")["language"] = "en_US" if locale == "zh_CN" else "zh_CN"
	hud.call("update_snapshot", snapshot)
	_expect(hint.text.replace("\n", " · ") == app.call("text", "hud.cast_hint"), "language change invalidates controls for an identical snapshot")
	app.get("settings")["language"] = locale
	game.free()
	_expect(root.canvas_transform.is_equal_approx(Transform2D.IDENTITY), locale + " restores the menu canvas")
	var menu := menu_scene.instantiate() as Control
	root.add_child(menu)
	var tip := menu.find_child("TacticsTip", true, false) as Control
	var text := menu.find_child("MenuTactics", true, false) as Label
	var grid := menu.find_child("NavigationButtons", true, false) as Control
	var exit_button := menu.find_child("QuitButton", true, false) as Control
	var error := menu.find_child("LoadoutError", true, false) as Label
	error.text = app.call("text", "feedback.save_failed")
	for dimensions in sizes:
		root.size = dimensions
		for percent in range(85, 126, 5):
			root.content_scale_factor = percent / 100.0
			for show_error in [false, true]:
				error.visible = show_error
				await process_frame
				await process_frame
				var label := "%s menu %s %d%% error=%s" % [locale, dimensions, percent, show_error]
				var overflow: Array[String] = []
				_collect_out_of_bounds(menu, root.get_visible_rect(), overflow)
				_expect(overflow.is_empty(), "%s %s" % [label, overflow])
				_expect(text.text == app.call("text", "menu.tactics.warlord") and text.is_visible_in_tree() and tip.get_global_rect().encloses(text.get_global_rect()), label + " fits tactics")
				_expect(grid.get_global_rect().end.y <= tip.global_position.y and tip.get_global_rect().end.y <= exit_button.global_position.y, label + " separates tactics from buttons")
	menu.call("_show_tutorial")
	_expect(menu.find_child("TacticsTip", true, false) == null, "tactics only appear on the home page")
	menu.call("_show_main_navigation")
	_expect(menu.find_children("TacticsTip", "", true, false).size() == 1, "back restores a single tactics row")
	menu.free()
	root.size = original_size


func _check_scene(scene: PackedScene, scene_name: String, viewport_size: Vector2i) -> void:
	var viewport := SubViewport.new()
	viewport.size = viewport_size
	viewport.size_2d_override = Vector2i(1920, 1080)
	viewport.size_2d_override_stretch = true
	viewport.disable_3d = true
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(viewport)
	var instance := scene.instantiate()
	viewport.add_child(instance)
	await process_frame
	await process_frame
	_check_current_view(instance, scene_name + "-initial", viewport_size)
	if scene_name.begins_with("MainMenu"):
		for view in [
			["_show_stage_select", "stage-select"],
			["_show_upgrades", "upgrades"],
			["_show_research_page", "magic-research", "magic"],
			["_show_settings", "settings"],
			["_show_honors", "honors"],
			["_show_save_data", "saves"],
			["_show_bow_comparison", "bow-comparison"],
			["_show_tutorial", "tutorial"]
		]:
			if view.size() == 3:
				instance.call(view[0], view[2])
			else:
				instance.call(view[0])
			await process_frame
			_check_current_view(instance, scene_name + "-" + view[1], viewport_size)
			if view[1] == "magic-research":
				for skill in root.get_node("GameApp").get("content").rules.get("skills", []):
					var research_button := instance.find_child("Research_" + str(skill["upgrade_id"]), true, false) as Button
					if research_button != null:
						research_button.pressed.emit()
						await process_frame
						await process_frame
						_check_current_view(instance, scene_name + "-magic-" + str(skill["id"]), viewport_size)
						_check_magic_chains(instance, scene_name + "-magic-" + str(skill["id"]))
			if view[1] == "upgrades":
				for definition in root.get_node("GameApp").get("content").rules.get("upgrades", []):
					if str(definition.get("page", "")) == "attack":
						var research_button := instance.find_child("Research_" + str(definition["id"]), true, false) as Button
						if research_button != null:
							research_button.pressed.emit()
							await process_frame
							_check_current_view(instance, scene_name + "-attack-" + str(definition["id"]), viewport_size)
		var app := root.get_node("GameApp")
		var previous_frontier := int(app.get("profile")["highest_unlocked_stage"])
		var upgrades: Dictionary = app.get("profile")["upgrades"]
		var previous_upgrades := upgrades.duplicate()
		upgrades.lava_moat = 0
		upgrades.magic_tower = 0
		var tactics := {1: "", 20: ".titan_unbuilt", 30: ".matron", 31: ".vanguard", 34: ".airborne", 37: ".phalanx", 40: ".warlord", 50: ".titan"}
		for frontier in tactics:
			if frontier == 50:
				upgrades.magic_tower = 1
			app.get("profile")["highest_unlocked_stage"] = frontier
			instance.call("_show_main_navigation")
			await process_frame
			await process_frame
			var tip := instance.find_child("MenuTactics", true, false) as Label
			var key: String = "menu.tactics" + tactics[frontier]
			_expect(tip.text == app.call("text", key) and tip.text != key and tip.get_minimum_size().y <= tip.size.y, scene_name + " tactic for stage " + str(frontier))
			_check_current_view(instance, scene_name + "-tactics-" + str(frontier), viewport_size)
		app.get("profile")["upgrades"] = previous_upgrades
		for frontier in [59, 1000001]:
			app.get("profile")["highest_unlocked_stage"] = frontier
			instance.call("_show_stage_select")
			await process_frame
			await process_frame
			await process_frame
			_check_current_view(instance, scene_name + "-endless-" + str(frontier), viewport_size)
		app.get("profile")["highest_unlocked_stage"] = previous_frontier
		var original_levels: Dictionary = app.get("profile")["upgrades"].duplicate(true)
		for node in app.get("content").rules["upgrades"]:
			app.get("profile")["upgrades"][node["id"]] = 1000000 if bool(node.get("endless", false)) else int(node["max_level"])
		for research_view in [["attack", "strength"], ["magic", "armageddon"], ["magic", "ice_age"], ["magic", "ragnarok"], ["weapons", "forge_phantom_bow"], ["defense", "magic_tower"]]:
			instance.call("_show_research_page", research_view[0], research_view[1])
			await process_frame
			await process_frame
			_check_current_view(instance, scene_name + "-deep-research-" + str(research_view[1]), viewport_size)
			if research_view[0] == "magic":
				_check_magic_chains(instance, scene_name + "-deep-research-" + str(research_view[1]))
		app.get("profile")["upgrades"] = original_levels
	else:
		instance.call("_show_pause")
		await process_frame
		_check_current_view(instance, scene_name + "-pause", viewport_size)
		instance.call("_show_quick_settings")
		await process_frame
		_check_current_view(instance, scene_name + "-quick-settings", viewport_size)
		instance.call("_resume_game")
		instance.call("_show_result", {
			"status": "victory", "stage_number": 9, "wave": 3, "wave_total": 3,
			"kills": 59, "wall_percent": 87, "coins": 928, "xp": 273
		})
		await process_frame
		_check_current_view(instance, scene_name + "-result", viewport_size)
		_check_result_actions(instance, scene_name + "-victory-result", true)
		var victory_overlay := instance.get("_result_overlay") as Control
		victory_overlay.free()
		instance.set("_result_overlay", null)
		instance.call("_show_result", {
			"status": "defeat", "stage_number": 8, "wave": 2, "wave_total": 2,
			"kills": 4, "wall_percent": 0, "coins": 32, "xp": 8
		}, {"ok": true})
		await process_frame
		_check_current_view(instance, scene_name + "-defeat-result", viewport_size)
		_check_result_actions(instance, scene_name + "-defeat-result", false)
	paused = false
	root.remove_child(viewport)
	viewport.free()


func _check_current_view(instance: Node, view_name: String, viewport_size: Vector2i) -> void:
	var out_of_bounds: Array[String] = []
	_collect_out_of_bounds(instance, Rect2(Vector2.ZERO, Vector2(1920, 1080)), out_of_bounds)
	if not out_of_bounds.is_empty():
		failures.append("%s at %dx%d: %s" % [view_name, viewport_size.x, viewport_size.y, out_of_bounds])
	else:
		print("[LAYOUT PASS] %s %dx%d" % [view_name, viewport_size.x, viewport_size.y])


func _check_magic_chains(instance: Node, view_name: String) -> void:
	var scroll := instance.find_child("ResearchScroll", true, false) as ScrollContainer
	for skill in root.get_node("GameApp").get("content").rules.get("skills", []):
		var node := instance.find_child("Research_" + str(skill["upgrade_id"]), true, false) as Control
		_expect(node != null and scroll.get_global_rect().encloses(node.get_global_rect()), "%s keeps %s visible above the detail panel" % [view_name, skill["id"]])


func _check_result_actions(instance: Node, view_name: String, victory: bool) -> void:
	var app := instance.get_tree().root.get_node("GameApp")
	var overlay := instance.get("_result_overlay") as Control
	var actions := overlay.find_child("ResultActions", true, false) as HBoxContainer
	_expect(actions != null, "%s has the named result-action row" % view_name)
	if actions == null:
		return
	var research := overlay.find_child("ResultResearchButton", true, false) as Button
	_expect(research != null and research.is_visible_in_tree(), "%s offers research preparation" % view_name)
	var expected_count := 3 if victory else 2
	_expect(actions.get_child_count() == expected_count, "%s exposes %d result actions" % [view_name, expected_count])
	if actions.get_child_count() < 2:
		return
	var restart := actions.get_child(0) as Button
	var menu := actions.get_child(1) as Button
	_expect(restart.text == app.call("text", "hud.restart"), "%s exposes restart action" % view_name)
	_expect(menu.text == app.call("text", "hud.main_menu"), "%s exposes main-menu action" % view_name)
	for child in actions.get_children():
		var button := child as Button
		_expect(button != null and button.process_mode == Node.PROCESS_MODE_ALWAYS, "%s keeps result buttons input-active" % view_name)
	_expect(not paused, "%s leaves the scene unpaused" % view_name)


func _expect(condition: bool, description: String) -> void:
	if not condition:
		failures.append(description)


func _collect_out_of_bounds(node: Node, bounds: Rect2, output: Array[String], inside_scroll: bool = false) -> void:
	var now_inside_scroll := inside_scroll or node is ScrollContainer
	if node is Control and node.is_visible_in_tree() and not now_inside_scroll:
		var control := node as Control
		var rect := control.get_global_rect()
		if rect.size.x > 1.0 and rect.size.y > 1.0:
			var tolerance := 2.0
			if rect.position.x < -tolerance or rect.position.y < -tolerance or rect.end.x > bounds.end.x + tolerance or rect.end.y > bounds.end.y + tolerance:
				output.append("%s rect=%s" % [control.get_path(), rect])
	for child in node.get_children():
		_collect_out_of_bounds(child, bounds, output, now_inside_scroll)
