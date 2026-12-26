extends SceneTree

var failures: Array[String] = []
var passes: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	# Cover actual keys, not only synthetic InputEventAction. Remote keyboards
	# can supply a logical keycode without a physical scan code.
	for binding in [["combat_select_fire", KEY_1], ["combat_select_ice", KEY_2], ["combat_select_lightning", KEY_3], ["game_pause", KEY_ESCAPE]]:
		for physical in [true, false]:
			var key := InputEventKey.new()
			key.pressed = true
			if physical:
				key.physical_keycode = binding[1]
			else:
				key.keycode = binding[1]
			_expect(key.is_action_pressed(binding[0]), "%s accepts %s key events" % [binding[0], "physical" if physical else "logical"])
	var app := root.get_node_or_null("GameApp")
	if app == null:
		push_error("GameApp autoload is unavailable")
		quit(1)
		return
	var original_profile: Dictionary = app.get("profile").duplicate(true)
	var original_settings: Dictionary = app.get("settings").duplicate(true)
	var test_profile := original_profile.duplicate(true)
	test_profile["tutorial_complete"] = true
	app.set("profile", test_profile)
	var legacy_settings := original_settings.duplicate(true)
	legacy_settings["auto_fire"] = false
	app.set("settings", legacy_settings)
	var gameplay := (load("res://scenes/gameplay.tscn") as PackedScene).instantiate()
	# A local viewport owns its test pointer, independent of dummy display
	# coordinates and the desktop window's letterbox transform.
	var viewport := SubViewport.new()
	viewport.size = Vector2i(1920, 1080)
	root.add_child(viewport)
	viewport.add_child(gameplay)
	await process_frame
	await process_frame
	var session: Node = gameplay.get("session")
	gameplay.set_process(false)
	gameplay.set_physics_process(false)
	session.set_physics_process(false)
	# Never rely on the OS/headless pointer origin: letterboxing can map it
	# outside the logical canvas, which is correctly not a firing position.
	var pointer := InputEventMouseMotion.new()
	pointer.position = Vector2(960, 540)
	pointer.global_position = pointer.position
	viewport.push_input(pointer, true)

	gameplay.call("_unhandled_input", _action("combat_fire", true))
	_expect(_last_command(session) == "fire_started", "combat_fire action starts continuous fire when auto-fire is off")
	gameplay.call("_unhandled_input", _action("combat_fire", false))
	_expect(_last_command(session) == "fire_stopped", "combat_fire release stops continuous fire when auto-fire is off")

	var auto_settings := legacy_settings.duplicate(true)
	auto_settings["auto_fire"] = true
	app.set("settings", auto_settings)
	gameplay.call("_update_fire_source")
	_expect(_last_command(session) == "fire_started", "hover auto-fire starts firing over the battlefield without any button press")

	var selected_snapshot: Dictionary = gameplay.get("snapshot").duplicate(true)
	selected_snapshot["selected_skill"] = "fire_ball"
	gameplay.set("snapshot", selected_snapshot)
	gameplay.call("_update_fire_source")
	_expect(_last_command(session) == "fire_stopped", "selecting a spell pauses hover auto-fire")

	gameplay.call("_unhandled_input", _action("combat_fire", true))
	_expect(bool(gameplay.get("_cast_dragging")) and _last_command(session) == "fire_stopped", "left press with a selected spell begins the drag without casting")
	gameplay.call("_unhandled_input", _action("combat_fire", false))
	_expect(not bool(gameplay.get("_cast_dragging")) and _last_command(session) == "cast_skill", "releasing the drag casts at the pointer")

	gameplay.set("snapshot", selected_snapshot)
	gameplay.call("_unhandled_input", _action("combat_fire", true))
	gameplay.call("_unhandled_input", _action("combat_cancel_cast", true))
	var cancelled_command := _last_command(session)
	gameplay.call("_unhandled_input", _action("combat_fire", false))
	_expect(cancelled_command == "cancel_skill" and _last_command(session) == "cancel_skill", "cancel during drag aborts and the release does not cast")

	gameplay.call("_unhandled_input", _action("combat_select_ice", true))
	_expect(_last_command(session) == "select_skill", "combat_select_ice action selects the configured skill")
	gameplay.call("_unhandled_input", _action("combat_fire", true))
	gameplay.call("_unhandled_input", _action("combat_fire", false))
	_expect(_last_command(session) == "cast_skill" and session.get("_pending_commands")[-1].get("skill_id") == selected_snapshot.skill_loadout.ice, "key and release before the next physics step cast the newly selected element")
	gameplay.call("_unhandled_input", _action("combat_select_lightning", true))
	gameplay.call("_unhandled_input", _action("combat_fire", true))
	root.mouse_exited.emit()
	gameplay.call("_unhandled_input", _action("combat_fire", false))
	_expect(not bool(gameplay.get("_cast_dragging")) and _last_command(session) == "cancel_skill", "leaving the window cancels a pending drag even at a stale in-bounds coordinate")
	gameplay.call("_update_fire_source")
	_expect(not bool(gameplay.get("_auto_firing")), "window exit keeps automatic shooting off")
	root.mouse_entered.emit()

	selected_snapshot["selected_skill"] = ""
	gameplay.call("_on_snapshot", selected_snapshot)
	gameplay.call("_update_fire_source")
	gameplay.call("_unhandled_input", _action("game_pause", true))
	_expect(paused and gameplay.get("_pause_overlay") != null and _last_command(session) == "fire_stopped", "game_pause action stops firing, opens the pause overlay and pauses the tree")
	var queued: int = session.get("_pending_commands").size()
	gameplay.call("_unhandled_input", _action("combat_fire", true))
	gameplay.call("_unhandled_input", _action("combat_select_fire", true))
	_expect(session.get("_pending_commands").size() == queued, "paused UI does not leak presses into the resumed battle")
	var old_clock := float(gameplay.get("_elapsed_visual"))
	gameplay.call("_process", 0.5)
	var hint := gameplay.find_child("CastHint", true, false) as Label
	_expect(not hint.is_visible_in_tree(), "pause suppresses active battle controls")
	_expect(float(gameplay.get("_elapsed_visual")) == old_clock, "pause freezes battlefield animation")
	gameplay.call("_resume_game")
	gameplay.call("_process", 0.01)
	_expect(hint.is_visible_in_tree(), "resume restores battle controls")
	_expect(float(gameplay.get("_elapsed_visual")) > old_clock, "resume restarts presentation")
	gameplay.call("_on_events", [{"type":"hit", "entity_id":11, "x_milli":800000, "y_milli":350000, "fatal":true}, {"type":"damage","entity_id":11,"amount":27,"source":"arrow"}, {"type":"damage","entity_id":11,"amount":24,"source":"arrow"}])
	_expect(gameplay.get("effects")[-1].position == Vector2(800,350), "contact flash follows the swept hit coordinate")
	_expect(gameplay.get("floating_texts").size() == 1 and gameplay.get("floating_texts")[0].amount == 51, "rapid damage labels preserve the total")

	paused = false
	root.remove_child(viewport)
	# Window callbacks may outlive the old scene by one frame.
	gameplay.call("_on_focus_lost")
	_expect(not paused, "a detached battle cannot pause the next scene")
	viewport.free()
	app.set("profile", original_profile)
	app.set("settings", original_settings)
	if app.get("audio") != null:
		app.get("audio").stop_all()
	for failure in failures:
		push_error("[INPUTMAP FAIL] " + failure)
	print("[INPUTMAP] %d passed, %d failed" % [passes, failures.size()])
	quit(failures.size())


func _action(action_name: StringName, pressed_value: bool) -> InputEventAction:
	var event := InputEventAction.new()
	event.action = action_name
	event.pressed = pressed_value
	event.strength = 1.0 if pressed_value else 0.0
	return event


func _last_command(session: Node) -> String:
	var commands: Array = session.get("_pending_commands")
	return str(commands[-1].get("type", "")) if not commands.is_empty() else ""


func _expect(condition: bool, description: String) -> void:
	if condition:
		passes += 1
		print("[INPUTMAP PASS] " + description)
	else:
		failures.append(description)
