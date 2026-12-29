extends Node2D

const GameSession = preload("res://src/application/game_session.gd")
const RunOrchestrator = preload("res://src/application/run_orchestrator.gd")
const UiTheme = preload("res://src/presentation/ui_theme.gd")
const Progression = preload("res://src/core/rules/progression.gd")
const StageCatalog = preload("res://src/core/rules/stage_catalog.gd")
const GameplayHud = preload("res://src/presentation/gameplay/gameplay_hud.gd")
const Art = preload("res://src/presentation/art/game_art.gd")
const SpellVisuals = preload("res://src/presentation/art/spell_visuals.gd")
const CreatureVisuals = preload("res://src/presentation/art/creature_visuals.gd")
const CreatureAnimation = preload("res://src/presentation/art/creature_animation.gd")
const CreatureEffects = preload("res://src/presentation/art/creature_effects.gd")
const BoltVisuals = preload("res://src/presentation/art/bolt_visuals.gd")
const CastleView = preload("res://src/presentation/art/castle_view.gd")
const CourtyardView = preload("res://src/presentation/art/courtyard_view.gd")
const FortressVisuals = preload("res://src/presentation/art/fortress_visuals.gd")
const MagicCursor = preload("res://src/presentation/gameplay/magic_cursor.gd")
const SUSPENDED_SLEEP_USEC := 16667
const BAR_BORDER := Color("858b7a")
const BAR_EMPTY := Color("1b1824")
const BAR_FILL := Color("4c9163")
const BAR_HIGHLIGHT := Color("a7d8ab")
const FLOAT_LAYOUT_LIMIT := 64
const QUALITY_PROFILES := {
	"low": {
		"background_bands": 6, "background_stones": 10, "effect_limit": 12,
		"floating_text_limit": 8, "effect_detail": 0.45, "shake_multiplier": 0.0
	},
	"medium": {
		"background_bands": 9, "background_stones": 22, "effect_limit": 32,
		"floating_text_limit": 18, "effect_detail": 0.7, "shake_multiplier": 0.65
	},
	"high": {
		"background_bands": 12, "background_stones": 34, "effect_limit": 64,
		"floating_text_limit": 32, "effect_detail": 1.0, "shake_multiplier": 1.0
	}
}

var _creatures := CreatureVisuals.new()
var _bolts := BoltVisuals.new()
var _bow_recoil := 0.0
var _reload_seconds := 0.25
var _rail_clear := true
var _tower_flash := 0.0
var _aim_visual_angle := 0.0
var _snapshot_blend := 0.0

var session: DefenderGameSession
var snapshot: Dictionary = {}
var effects: Array[Dictionary] = []
var floating_texts: Array[Dictionary] = []
var _float_layouts: Dictionary[String, TextLine] = {}
var _layout_keys: Array[String] = []
var _oldest_layout := 0
var _hud: GameplayHud
var _pause_overlay: Control
var _settings_overlay: Control
var _result_overlay: Control
var _result_delay := 0.0
var _pending_result: Dictionary = {}
var _pending_settlement: Dictionary = {}
var _tutorial_hint: Control
var _quick_settings_note: Label
var _settled: bool = false
var _shake_strength: float = 0.0
var _feedback_timer: float = 0.0
var _elapsed_visual: float = 0.0
var _announced_wave := 0
var _announced_cleanup := false
var _critical_wall_announced := false
var _feedback_priority := 0
var _battle_mood := "battle"
# Fire ownership (FR-022): with settings.auto_fire on, hovering the battlefield
# fires without a button press; fire commands are edge-driven so the core log
# stays replay-clean. With auto_fire off the classic hold-to-fire path applies.
var _auto_firing: bool = false
# Drag-cast state (FR-023): left button held while a skill is selected; the cast
# commits on release, releasing over UI cancels the spell.
var _cast_dragging: bool = false
var _queued_selection := ""
var _selection_pending := false
var _owns_hidden_cursor := false
var _pointer_inside_window := true
var _frozen := false
var _previous_low_usage := false
var _previous_sleep_usec := 0
var _draw_order := PackedInt64Array()
# Last known battlefield position per entity id. The snapshot is one tick older
# than the event stream, so same-tick spawn hits and just-died enemies would
# otherwise fall back to a screen-center position for their floating texts.
var _last_known_positions: Dictionary = {}


func _enter_tree() -> void:
	# The window outlives each battle. Limit its signal handlers to the
	# lifetime of the live scene, including the gap before deferred free.
	var window := get_window()
	window.mouse_entered.connect(_on_pointer_entered)
	window.mouse_exited.connect(_on_pointer_exited)
	window.focus_exited.connect(_on_window_focus_exited)
	window.focus_entered.connect(_on_pointer_entered)


func _on_pointer_entered() -> void:
	_pointer_inside_window = true


func _on_pointer_exited() -> void:
	_pointer_inside_window = false
	if _cast_dragging:
		_cancel_cast_drag()
	if _auto_fire_enabled():
		_apply_fire_edge(false)
	elif session != null and not get_tree().paused:
		session.queue_command({"type": "fire_stopped"})
	_sync_pointer_cursor()


func _on_window_focus_exited() -> void:
	_pointer_inside_window = false
	_sync_pointer_cursor()
	_on_focus_lost()


func _ready() -> void:
	if get_viewport() == get_tree().root:
		# Only the menu draws this full-size plate. SubViewport previews can
		# coexist with a visible menu and must leave its draw list untouched.
		Art.release_texture("menu")
		GameApp.set_battlefield_visible(true)
	process_mode = Node.PROCESS_MODE_ALWAYS
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	for key in Art.BATTLE_KEYS:
		Art.texture(key)
	GameApp.audio.play_music("battle", float(GameApp.settings.get("music_volume", 0.65)))
	GameApp.audio.set_ducked(false)
	_build_hud()
	session = GameSession.new()
	session.name = "GameSession"
	session.process_mode = Node.PROCESS_MODE_PAUSABLE
	add_child(session)
	session.events_produced.connect(_on_events)
	session.snapshot_changed.connect(_on_snapshot)
	session.run_finished.connect(_on_run_finished)
	var orchestrator := RunOrchestrator.new()
	var prepared := orchestrator.prepare(GameApp.content.rules, GameApp.current_stage_id, GameApp.current_seed, GameApp.profile)
	if not bool(prepared.get("ok", false)):
		GameApp.return_to_menu()
		return
	var start_result := session.start(prepared["config"], prepared["stage_id"], prepared["seed"], prepared["profile_snapshot"], GameApp.current_run_id)
	if not bool(start_result.get("ok", false)):
		GameApp.return_to_menu()
		return
	CreatureAnimation.prepare_stage(session.stage_enemy_ids())
	# The two full-screen paintings are mutually exclusive throughout a run.
	var floor_key := CastleView.floor_key(snapshot)
	Art.release_texture("battle" if floor_key == "lava" else "lava")
	Art.texture(floor_key)
	if int(snapshot.get("stage_number", 1)) == 1 and not bool(GameApp.profile.get("tutorial_complete", false)):
		_show_tutorial_hint()
	queue_redraw()


func _physics_process(_delta: float) -> void:
	if session == null or get_tree().paused or str(snapshot.get("status", "running")) != "running" or not _pointer_in_battlefield():
		return
	var mouse := get_global_mouse_position()
	session.queue_command({"type": "aim", "x_milli": int(mouse.x * 1000.0), "y_milli": int(mouse.y * 1000.0)})


func _process(delta: float) -> void:
	var suspended := get_tree().paused or _result_overlay != null
	if suspended != _frozen:
		_frozen = suspended
		_hud.set_controls_active(not suspended)
		GameApp.audio.set_ducked(suspended)
		if suspended:
			_previous_low_usage = OS.low_processor_usage_mode
			_previous_sleep_usec = OS.low_processor_usage_mode_sleep_usec
			OS.low_processor_usage_mode_sleep_usec = maxi(_previous_sleep_usec, SUSPENDED_SLEEP_USEC)
			OS.low_processor_usage_mode = true
			GameApp.audio.stop_ambience()
			_sync_pointer_cursor()
			queue_redraw()
		else:
			_restore_processor_mode()
	if suspended:
		return
	GameApp.audio.set_ambience(int(snapshot.get("defenses", {}).get("lava_moat_level", 0)) > 0, float(GameApp.settings.get("sfx_volume", 0.85)), false)
	if is_physics_processing() and _pointer_in_battlefield():
		_aim_visual_angle = (get_global_mouse_position() - CastleView.BOW_ORIGIN).angle()
	elif snapshot.has("aim_x_milli"):
		_aim_visual_angle = (Vector2(snapshot.aim_x_milli, snapshot.aim_y_milli) / 1000.0 - CastleView.BOW_ORIGIN).angle()
	_creatures.advance(delta)
	if _result_delay > 0.0:
		_result_delay = maxf(0.0, _result_delay - delta)
		if _result_delay <= 0.0:
			_show_result(_pending_result, _pending_settlement)
			_pending_result = {}
			_pending_settlement = {}
	_snapshot_blend = minf(1.0, _snapshot_blend + delta * float(Engine.physics_ticks_per_second))
	_bow_recoil = maxf(0.0, _bow_recoil - delta / _reload_seconds)
	_tower_flash = maxf(0.0, _tower_flash - delta * 3.0)
	_elapsed_visual += delta
	for index in range(effects.size() - 1, -1, -1):
		effects[index]["age"] = float(effects[index].get("age", 0.0)) + delta
		if float(effects[index]["age"]) >= float(effects[index].get("duration", 0.5)):
			effects.remove_at(index)
	for index in range(floating_texts.size() - 1, -1, -1):
		floating_texts[index]["age"] = float(floating_texts[index].get("age", 0.0)) + delta
		floating_texts[index]["y"] = float(floating_texts[index]["y"]) - delta * 45.0
		if float(floating_texts[index]["age"]) >= 1.25:
			floating_texts.remove_at(index)
	_shake_strength = maxf(0.0, _shake_strength - delta * 32.0)
	if _feedback_timer > 0.0:
		_feedback_timer -= delta
		if _feedback_timer <= 0.0 and _hud != null:
			_hud.feedback_label.text = ""
			_feedback_priority = 0
	# Poll the physical button so a drag release consumed by UI still resolves
	# (FR-023): releasing over a Control cancels the spell instead of casting.
	if _cast_dragging and not Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT):
		_finish_cast_drag()
	_update_fire_source()
	_sync_pointer_cursor()
	queue_redraw()


func _unhandled_input(event: InputEvent) -> void:
	if session == null or _result_overlay != null:
		return
	if get_tree().paused:
		if event.is_action_pressed("game_pause") and _pause_overlay != null:
			if _settings_overlay != null:
				_settings_overlay.queue_free()
				_settings_overlay = null
				_quick_settings_note = null
			else:
				_resume_game()
		return
	if event.is_action_pressed("combat_select_fire"):
		_select_element("fire")
	elif event.is_action_pressed("combat_select_ice"):
		_select_element("ice")
	elif event.is_action_pressed("combat_select_lightning"):
		_select_element("lightning")
	elif event.is_action_pressed("game_pause"):
		if _cast_dragging or not _selected_skill().is_empty():
			_cancel_cast_drag()
		else:
			_toggle_pause()
	elif event.is_action_pressed("combat_cancel_cast"):
		_cancel_cast_drag()
	elif event.is_action_pressed("combat_fire") or event.is_action_pressed("combat_cast"):
		if not _selected_skill().is_empty():
			# FR-023: with a skill selected the left button begins a drag; the
			# cast commits on release at the pointer, not on press.
			_cast_dragging = true
		elif not _auto_fire_enabled():
			session.queue_command({"type": "fire_started"})
	elif event.is_action_released("combat_fire"):
		if _cast_dragging:
			_finish_cast_drag()
		elif not _auto_fire_enabled():
			session.queue_command({"type": "fire_stopped"})


func _auto_fire_enabled() -> bool:
	return bool(GameApp.settings.get("auto_fire", true))


func _apply_fire_edge(want_fire: bool) -> void:
	if want_fire == _auto_firing or session == null:
		return
	_auto_firing = want_fire
	session.queue_command({"type": "fire_started" if want_fire else "fire_stopped"})


func _hover_blocks_fire() -> bool:
	var hovered := get_viewport().gui_get_hovered_control()
	if hovered == null:
		return false
	# Skill buttons are casting shortcuts, not fire blockers: hovering them
	# must not silence the bow while the pointer travels across the HUD.
	for button in _hud.skill_buttons.values():
		if hovered == button:
			return false
	return true


func _update_fire_source() -> void:
	if not _auto_fire_enabled():
		# Settings can be changed while a run is alive (for example by an
		# embedded/quick settings panel or an external profile update).  Clear
		# the auto-fire edge before returning; otherwise the core keeps receiving
		# no stop command and will continue firing after auto-fire is disabled.
		_apply_fire_edge(false)
		return
	var want_fire := not _cast_dragging \
		and not get_tree().paused \
		and _result_overlay == null \
		and _selected_skill().is_empty() \
		and str(snapshot.get("status", "running")) == "running" \
		and _pointer_in_battlefield() \
		and not _hover_blocks_fire()
	_apply_fire_edge(want_fire)


func _pointer_in_battlefield() -> bool:
	# A null hovered Control can also mean that the pointer has left the game
	# window.  Restrict hover-fire to the visible viewport so moving out of the
	# window cannot keep the bow firing at a stale edge coordinate.
	var viewport := get_viewport()
	if viewport == null:
		return false
	return _pointer_inside_window and viewport.get_visible_rect().has_point(viewport.get_mouse_position())


func _finish_cast_drag() -> void:
	_cast_dragging = false
	var selected := _selected_skill()
	if selected.is_empty():
		return
	if not _pointer_in_battlefield() or get_viewport().gui_get_hovered_control() != null:
		_cancel_cast_drag()
		return
	var mouse := get_global_mouse_position()
	session.queue_command({"type": "cast_skill", "skill_id": selected, "x_milli": int(mouse.x * 1000.0), "y_milli": int(mouse.y * 1000.0)})


func _cancel_cast_drag() -> void:
	_cast_dragging = false
	_queued_selection = ""
	_selection_pending = true
	session.queue_command({"type": "cancel_skill"})


func _selected_skill() -> String:
	# A press and release may both arrive before the next 30 Hz snapshot.
	return _queued_selection if _selection_pending else str(snapshot.get("selected_skill", ""))


func _on_snapshot(value: Dictionary) -> void:
	_selection_pending = false
	snapshot = value
	_snapshot_blend = 0.0
	# The model appends volleys in launch order and removes expired bolts
	# in place. Avoid painting an extra loaded arrow across a departing one.
	var shots: Array = value.get("projectiles", [])
	_bolts.sync(shots, value.get("weapon_id", "basic_bow"))
	_rail_clear = true
	if not shots.is_empty():
		var newest: Dictionary = shots.back()
		var tip := Vector2(newest["x_milli"], newest["y_milli"]) / 1000.0
		_rail_clear = tip.distance_squared_to(CastleView.BOW_ORIGIN) > 200.0 * 200.0
	var enemies: Array = value.get("enemies", [])
	_creatures.sync(enemies)
	_last_known_positions.clear()
	# Native numeric sort avoids hundreds of scripted dictionary comparisons
	# per tick. Signed Y orders the rows, snapshot order breaks ties.
	_draw_order.resize(enemies.size())
	for index in range(enemies.size()):
		_draw_order[index] = (int(enemies[index]["y_milli"]) << 32) | index
	_draw_order.sort()
	if _hud == null:
		return
	_hud.update_snapshot(value)
	var wave := int(value.get("wave", 0))
	if wave > _announced_wave:
		_announced_wave = wave
		_feedback(GameApp.text("hud.wave_arriving") % wave, Color("a2ddf5"), 2.0, 1)
	if not _announced_cleanup and int(value.get("spawn_total", 0)) > 0 and int(value.get("spawned", 0)) >= int(value.get("spawn_total", 0)) and str(value.get("status", "")) == "running":
		_announced_cleanup = true
		_feedback(GameApp.text("hud.clear_remaining"), Color("bfe4c1"), 2.0, 1)
	if not _critical_wall_announced and float(value.get("wall_hp", 0)) / maxf(1, float(value.get("wall_max_hp", 1))) <= 0.25:
		_critical_wall_announced = true
		_feedback(GameApp.text("hud.wall_critical"), Color("ff967e"), 3.0, 3)
	var mood := "boss" if _creatures.has_boss() else "battle"
	if mood != _battle_mood:
		_battle_mood = mood
		GameApp.audio.play_music(mood, float(GameApp.settings.get("music_volume", 0.65)))


func _on_events(events_value: Array) -> void:
	var sfx_volume := float(GameApp.settings.get("sfx_volume", 0.85))
	var impact_flags := {}
	for event_value in events_value:
		var event: Dictionary = event_value
		_creatures.event(event)
		# Events arrive ordered (spawn < hit < damage < death). Recording spawn
		# positions first keeps same-tick hits on freshly spawned enemies anchored
		# to the real position instead of the unknown-entity fallback.
		if str(event.get("type", "")) == "spawn":
			_last_known_positions[int(event.get("entity_id", 0))] = Vector2(float(event.get("x_milli", 0)) / 1000.0, float(event.get("y_milli", 0)) / 1000.0)
		GameApp.audio.play_event(event, sfx_volume)
		match str(event.get("type", "")):
			"shot":
				if int(event.get("volley_index", 0)) == 0:
					var interval := maxi(1, int(snapshot.get("attack_stats", {}).get("interval_ticks", 8)))
					_reload_seconds = float(interval) / maxi(1, int(GameApp.content.rules.get("simulation_tick_rate", 30)))
					_bow_recoil = 1.0
			"skill_cast":
				if str(event.get("target_mode", "")) == "screen":
					_feedback(GameApp.text("skill.screen_target"), Color("ffd166"), 1.5)
			"skill_pulse":
				var position := Vector2(float(event.get("x_milli", 0)) / 1000.0, float(event.get("y_milli", 0)) / 1000.0)
				_shake_strength = maxf(_shake_strength, _quality_shake(4.0))
				_append_effect({"kind": "spell", "element": event.get("element", ""), "tier": event.get("tier", 1), "radius": float(event.get("radius_milli", 0)) / 1000.0, "splash_radius": float(event.get("splash_radius_milli", 0)) / 1000.0, "hits": event.get("hits", []), "position": position, "age": 0.0, "duration": SpellVisuals.duration(str(event.get("element", "")))})
			"hit":
				var target_id := int(event.get("entity_id", 0))
				var hit_position: Vector2
				if event.has("x_milli") and event.has("y_milli"):
					hit_position = Vector2(event.x_milli, event.y_milli) / 1000.0
				else:
					hit_position = _entity_position(target_id)
				var flags := int(event.get("fatal", false)) + 2 * int(event.get("power", false))
				impact_flags[target_id] = int(impact_flags.get(target_id, 0)) | flags
				var victim: Dictionary = _creatures.actors.get(target_id, {})
				var armored: bool = victim.get("enemy", {}).get("tags", []).has("armored")
				var velocity := Vector2(float(event.get("vx_milli", 1)), float(event.get("vy_milli", 0)))
				_append_effect({"kind": "hit", "position": hit_position, "age": 0.0, "duration": 0.22, "flags": flags,
					"direction": velocity.normalized(), "armored": armored, "weapon_id": event.get("weapon_id", snapshot.get("weapon_id", "basic_bow"))})
			"status":
				if event.get("status") == "boss_mana" and int(event.get("amount", 0)) > 0:
					var reward := _entity_position(int(event.get("entity_id", 0)))
					_append_float({"target": event.get("entity_id"), "source": "boss_mana", "text": "+%d MP" % int(event["amount"]),
						"x": clampf(reward.x, 335, 1830), "y": clampf(reward.y - 104, 250, 875), "age": 0.0,
						"font_size": 20, "color": Color("73e8ff")})
			"damage":
				var target_id := int(event.get("entity_id", 0))
				var source := str(event.get("source", ""))
				_damage_float(target_id, source, int(event.get("amount", 0)), int(impact_flags.get(target_id, 0)) if source == "arrow" else 0)
			"death":
				# The retained actor performs its complete collapse and debris.
				if bool(event.get("boss", false)):
					_shake_strength = maxf(_shake_strength, _quality_shake(9.0))
			"wall_damage":
				var attacker := _entity_position(int(event.get("entity_id", 0)))
				if str(event.get("source", "enemy")) != "boss_special":
					var actor: Dictionary = _creatures.actors.get(int(event.get("entity_id", 0)), {})
					var enemy: Dictionary = actor.get("enemy", {})
					_append_effect({"kind": "enemy_attack", "art": Art.creature(enemy)["art"], "enemy_id": enemy.get("enemy_id", ""), "position": attacker, "age": 0.0, "duration": 0.32, "blocked": int(event.get("amount", 0)) <= 0})
				# Armor can absorb all damage. Keep the monster's attack action,
				# but do not shake the screen or report a misleading HP loss of 0.
				if int(event.get("amount", 0)) > 0:
					_shake_strength = _quality_shake(13.0)
					_feedback(GameApp.text("feedback.wall_damage") % int(event.get("amount", 0)), Color("ff7b6b"))
			"skill_rejected":
				var reason := str(event.get("reason", ""))
				var key := "feedback.no_mana" if reason == "no_mana" else ("feedback.cooldown" if reason == "cooldown" else "feedback.invalid_target")
				if reason in ["locked", "not_equipped"]:
					key = "feedback.skill_locked"
				_feedback("✕  " + GameApp.text(key), Color("ff9b7b"))
			"boss_warning":
				_feedback(GameApp.text("feedback.boss"), Color("ff587d"), 3.5, 3)
			"boss_special":
				_shake_strength = _quality_shake(18.0)
				var special := str(event.get("special", ""))
				var source_position := _entity_position(int(event.get("entity_id", 0)))
				if event.has("x_milli") and event.has("y_milli"):
					source_position = Vector2(event["x_milli"], event["y_milli"]) / 1000.0
				var duration := 0.35 if int(event.get("aftershock_ticks", 0)) > 0 else CreatureEffects.duration(special)
				_append_effect({"kind": "boss_wave", "entity_id": int(event.get("entity_id", 0)), "special": special, "position": source_position, "age": 0.0, "duration": duration, "aftershock": event.get("aftershock", false)})
			"defense_attack":
				if str(event.get("defense_id", "")) == "magic_tower":
					_tower_flash = 1.0
				_append_effect({"kind": "defense", "defense_id": event.get("defense_id", ""), "position": Vector2(float(event.get("x_milli", 0)) / 1000.0, float(event.get("y_milli", 0)) / 1000.0), "age": 0.0, "duration": 0.35})


func _on_run_finished(result: Dictionary) -> void:
	if _settled:
		return
	_settled = true
	if session != null:
		session.export_debug_replay()
	var settlement := GameApp.settle_run(result)
	# Persist immediately, then let the final enemy actually fall before the
	# result panel covers the battlefield. No live combat ticks are delayed.
	if str(result.get("outcome", result.get("status", ""))) == "victory" and not _creatures.retired.is_empty():
		_pending_result = result.duplicate(true)
		_pending_settlement = settlement
		_result_delay = 0.65
		for corpse in _creatures.retired:
			if corpse["enemy"].get("tags", []).has("boss"):
				_result_delay = maxf(_result_delay, 1.25 - float(corpse["death"]))
	else:
		_show_result(result, settlement)


func _build_hud() -> void:
	var canvas := CanvasLayer.new()
	canvas.name = "Hud"
	add_child(canvas)
	_hud = GameplayHud.new()
	_hud.pause_requested.connect(_toggle_pause)
	_hud.skill_selected.connect(_select_skill)
	canvas.add_child(_hud)


func _show_tutorial_hint() -> void:
	var canvas := get_node("Hud") as CanvasLayer
	_tutorial_hint = PanelContainer.new()
	_tutorial_hint.theme = UiTheme.create()
	_tutorial_hint.set_anchors_preset(Control.PRESET_CENTER)
	_tutorial_hint.position = Vector2(-360, -110)
	_tutorial_hint.size = Vector2(720, 220)
	_tutorial_hint.process_mode = Node.PROCESS_MODE_ALWAYS
	canvas.add_child(_tutorial_hint)
	var stack := VBoxContainer.new()
	_tutorial_hint.add_child(stack)
	var title := Label.new()
	title.text = GameApp.text("tutorial.title")
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 32)
	title.add_theme_color_override("font_color", Color("ffd166"))
	stack.add_child(title)
	var body := Label.new()
	body.text = GameApp.text("tutorial.body")
	body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(body)
	var close := Button.new()
	close.text = GameApp.text("hud.resume")
	close.pressed.connect(func() -> void:
		var save_result := GameApp.complete_tutorial()
		if not bool(save_result.get("ok", false)):
			body.text = GameApp.text("tutorial.body") + "\n\n" + GameApp.text("feedback.save_failed")
			return
		get_tree().paused = false
		_tutorial_hint.queue_free()
		_tutorial_hint = null
	)
	stack.add_child(close)
	get_tree().paused = true


func _toggle_pause() -> void:
	if _result_overlay != null:
		return
	if get_tree().paused:
		_resume_game()
	else:
		_show_pause()


func _on_focus_lost() -> void:
	# Window signals can still arrive between scene removal and deferred free.
	if not is_inside_tree():
		return
	# Never resume automatically; the player chooses when to re-enter combat.
	# Offscreen test viewports do not own the application's live scene.
	if session != null and get_tree().current_scene == self and not get_tree().paused and _result_overlay == null and str(snapshot.get("status", "")) == "running":
		_cancel_cast_drag()
		_show_pause()


func _show_pause() -> void:
	if _pause_overlay != null:
		return
	_cast_dragging = false
	if session != null:
		if _auto_fire_enabled():
			_apply_fire_edge(false)
		else:
			session.queue_command({"type": "fire_stopped"})
	_pause_overlay = _overlay_panel(Vector2(520, 560))
	var stack := _pause_overlay.get_meta("stack") as VBoxContainer
	var title := _overlay_title(GameApp.text("hud.pause"))
	stack.add_child(title)
	var resume := _overlay_button(GameApp.text("hud.resume"))
	UiTheme.primary(resume)
	resume.pressed.connect(_resume_game)
	stack.add_child(resume)
	var restart := _overlay_button(GameApp.text("hud.restart"))
	restart.pressed.connect(func() -> void:
		get_tree().paused = false
		GameApp.start_stage(GameApp.current_stage_id, GameApp.current_seed)
	)
	stack.add_child(restart)
	var settings_button := _overlay_button(GameApp.text("menu.settings"))
	settings_button.pressed.connect(_show_quick_settings)
	stack.add_child(settings_button)
	var menu := _overlay_button(GameApp.text("hud.main_menu"))
	menu.pressed.connect(_confirm_return_to_menu)
	stack.add_child(menu)
	get_tree().paused = true


func _resume_game() -> void:
	get_tree().paused = false
	if _settings_overlay != null:
		_settings_overlay.queue_free()
		_settings_overlay = null
		_quick_settings_note = null
	if _pause_overlay != null:
		_pause_overlay.queue_free()
		_pause_overlay = null


func _show_quick_settings() -> void:
	if _settings_overlay != null:
		return
	_settings_overlay = _overlay_panel(Vector2(600, 600))
	var stack := _settings_overlay.get_meta("stack") as VBoxContainer
	stack.add_child(_overlay_title(GameApp.text("settings.title")))
	for setting in [["settings.master", "master_volume"], ["settings.music", "music_volume"], ["settings.sfx", "sfx_volume"]]:
		var row := HBoxContainer.new()
		var label := Label.new()
		label.text = GameApp.text(setting[0])
		label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(label)
		var slider := HSlider.new()
		slider.custom_minimum_size.x = 240
		slider.min_value = 0.0
		slider.max_value = 1.0
		slider.step = 0.05
		slider.value = float(GameApp.settings.get(setting[1], 0.8))
		slider.value_changed.connect(func(value: float) -> void: _save_quick_setting(str(setting[1]), value))
		row.add_child(slider)
		stack.add_child(row)
	var shake := CheckButton.new()
	shake.text = GameApp.text("settings.shake")
	shake.button_pressed = bool(GameApp.settings.get("screen_shake", true))
	shake.toggled.connect(func(value: bool) -> void: _save_quick_setting("screen_shake", value))
	stack.add_child(shake)
	var quality_row := HBoxContainer.new()
	var quality_label := Label.new()
	quality_label.text = GameApp.text("settings.quality")
	quality_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	quality_row.add_child(quality_label)
	var quality := OptionButton.new()
	var quality_values := ["low", "medium", "high"]
	for quality_value in quality_values:
		quality.add_item(GameApp.text("quality." + quality_value))
	quality.selected = maxi(0, quality_values.find(str(GameApp.settings.get("quality", "medium"))))
	quality.item_selected.connect(func(index: int) -> void: _save_quick_setting("quality", quality_values[index]))
	quality_row.add_child(quality)
	stack.add_child(quality_row)
	_quick_settings_note = Label.new()
	_quick_settings_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_quick_settings_note.add_theme_color_override("font_color", Color("9fb2c8"))
	stack.add_child(_quick_settings_note)
	var close := _overlay_button(GameApp.text("menu.back"))
	close.pressed.connect(func() -> void:
		_settings_overlay.queue_free()
		_settings_overlay = null
		_quick_settings_note = null
	)
	stack.add_child(close)


func _confirm_return_to_menu() -> void:
	var dialog := ConfirmationDialog.new()
	dialog.theme = UiTheme.create()
	dialog.process_mode = Node.PROCESS_MODE_ALWAYS
	dialog.title = GameApp.text("hud.main_menu")
	dialog.dialog_text = GameApp.text("dialog.abandon_run")
	dialog.ok_button_text = GameApp.text("hud.main_menu")
	dialog.cancel_button_text = GameApp.text("menu.back")
	dialog.confirmed.connect(func() -> void: GameApp.return_to_menu())
	add_child(dialog)
	dialog.popup_centered(Vector2i(520, 220))


func _show_result(result: Dictionary, settlement: Dictionary = {"ok": true}) -> void:
	# The run is over: never show the result panel on top of a paused tree,
	# otherwise PAUSABLE HUD children would stop responding to input.
	get_tree().paused = false
	_result_overlay = _overlay_panel(Vector2(820, 960 if not bool(settlement.get("ok", false)) else 840))
	var stack := _result_overlay.get_meta("stack") as VBoxContainer
	var victory := str(result.get("status", "")) == "victory"
	var title := _overlay_title(GameApp.text("result.victory") if victory else GameApp.text("result.defeat"))
	title.add_theme_color_override("font_color", Color("ffd166") if victory else Color("ff7697"))
	stack.add_child(title)
	# Stage Complete level bar (参考 Stage Complete screen: Level N [bar] into/needed).
	var xp_after := int(GameApp.profile.get("xp", 0))
	var xp_gain := int(result.get("xp", 0)) + int(settlement.get("honor_xp", 0))
	var xp_before := xp_after
	if bool(settlement.get("ok", false)) and not bool(settlement.get("duplicate", false)):
		xp_before = maxi(0, xp_after - xp_gain)
	var rules: Dictionary = GameApp.content.rules
	var level_after: Dictionary = Progression.level_progress(rules, xp_after)
	var level_before: Dictionary = Progression.level_progress(rules, xp_before)
	var level_row := HBoxContainer.new()
	level_row.alignment = BoxContainer.ALIGNMENT_CENTER
	level_row.add_theme_constant_override("separation", 12)
	stack.add_child(level_row)
	var level_label := Label.new()
	level_label.text = _level_text(level_after)
	level_label.add_theme_font_size_override("font_size", 24)
	level_row.add_child(level_label)
	var level_bar := ProgressBar.new()
	level_bar.custom_minimum_size = Vector2(280, 18)
	level_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	level_bar.max_value = maxi(1, int(level_after.get("needed", 1)))
	level_bar.value = int(level_after.get("into_level", 0))
	level_bar.show_percentage = false
	level_bar.tooltip_text = "%d / %d" % [int(level_after.get("into_level", 0)), int(level_after.get("needed", 1))]
	level_row.add_child(level_bar)
	var level_value := Label.new()
	level_value.text = "%d / %d" % [int(level_after.get("into_level", 0)), int(level_after.get("needed", 1))]
	level_value.add_theme_font_size_override("font_size", 20)
	level_row.add_child(level_value)
	if int(settlement.get("crystals_awarded", 0)) > 0:
		var crystal_note := Label.new()
		crystal_note.text = "%s +%d" % [GameApp.text("result.crystals"), int(settlement.get("crystals_awarded", 0))]
		crystal_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		crystal_note.add_theme_color_override("font_color", Color("9bd1ff"))
		stack.add_child(crystal_note)
	if int(level_after.get("level", 1)) > int(level_before.get("level", 1)) or int(level_after.get("rank", 0)) > int(level_before.get("rank", 0)):
		var level_up := Label.new()
		level_up.text = "%s  %s → %s" % [
			GameApp.text("result.level_up"),
			_level_text(level_before), level_label.text
		]
		level_up.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		level_up.add_theme_color_override("font_color", Color("8ce99a"))
		stack.add_child(level_up)
	var stage_label := _overlay_title("%s %02d" % [GameApp.text("common.stage"), int(result.get("stage_number", 0))])
	stage_label.add_theme_font_size_override("font_size", 23)
	stack.add_child(stage_label)
	var assets := preload("res://src/presentation/art/ui_assets.gd")
	var summary := GridContainer.new()
	summary.columns = 3
	summary.add_theme_constant_override("h_separation", 16)
	summary.add_theme_constant_override("v_separation", 10)
	stack.add_child(summary)
	for entry in [
		["battle", "result.wave", "%d / %d" % [int(result.get("wave", 0)), int(result.get("wave_total", 0))]],
		["skull", "result.kills", str(result.get("kills", 0))],
		["health", "result.wall", "%d%%" % int(result.get("wall_percent", 0))],
		["coin", "result.coins", "+%d" % int(result.get("coins", 0))],
		["honor", "result.xp", "+%d" % int(result.get("xp", 0))]
	]:
		summary.add_child(assets.image(str(entry[0]), 28))
		var caption := Label.new()
		caption.text = GameApp.text(str(entry[1]))
		caption.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		summary.add_child(caption)
		var amount := Label.new()
		amount.text = str(entry[2])
		amount.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		amount.add_theme_color_override("font_color", Color("dfc892"))
		summary.add_child(amount)
	var duration_note := Label.new()
	var seconds := int(result.get("tick", 0)) / int(rules.get("simulation_tick_rate", 30))
	duration_note.text = GameApp.text("result.duration") % [seconds / 60, seconds % 60, int(result.get("spells_cast", 0))]
	duration_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	duration_note.add_theme_font_size_override("font_size", 20)
	duration_note.add_theme_color_override("font_color", Color("a8cada"))
	stack.add_child(duration_note)
	if not victory:
		var tip := Label.new()
		tip.text = GameApp.text("result.defeat_tip")
		tip.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		tip.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tip.add_theme_font_size_override("font_size", 19)
		stack.add_child(tip)
	if not bool(settlement.get("ok", false)):
		var save_error := Label.new()
		save_error.text = GameApp.text("feedback.save_failed")
		save_error.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		save_error.add_theme_color_override("font_color", Color("ff8d7a"))
		stack.add_child(save_error)
		var retry_save := _overlay_button(GameApp.text("result.retry_save"))
		retry_save.pressed.connect(func() -> void: _retry_settlement(result))
		stack.add_child(retry_save)
	var has_next := StageCatalog.has_next(GameApp.content.rules, int(result.get("stage_number", 0)))
	if victory and has_next and bool(settlement.get("ok", false)):
		var unlocked := Label.new()
		unlocked.text = GameApp.text("result.stage_unlocked") % (int(result.get("stage_number", 0)) + 1)
		unlocked.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		unlocked.add_theme_color_override("font_color", Color("8ce99a"))
		stack.add_child(unlocked)
	var actions := HBoxContainer.new()
	actions.name = "ResultActions"
	actions.alignment = BoxContainer.ALIGNMENT_CENTER
	stack.add_child(actions)
	var restart := _overlay_button(GameApp.text("hud.restart"))
	restart.custom_minimum_size.x = 200
	restart.pressed.connect(func() -> void: GameApp.start_stage(GameApp.current_stage_id))
	actions.add_child(restart)
	var menu := _overlay_button(GameApp.text("hud.main_menu"))
	menu.custom_minimum_size.x = 200
	menu.pressed.connect(func() -> void: GameApp.return_to_menu())
	actions.add_child(menu)
	if not settlement.get("new_honors", []).is_empty():
		var honor_names: Array[String] = []
		for honor_key in settlement.get("new_honors", []):
			# Chain keys look like "honor_id:level"; show the achieved level.
			var parts := str(honor_key).split(":")
			var honor := GameApp.content.find_by_id("honors", str(parts[0]))
			if not honor.is_empty():
				var honor_name := GameApp.text(str(honor.get("name_key", str(parts[0]))))
				honor_names.append("%s %s" % [honor_name, GameApp.text("status.level_short") % int(parts[1]) if parts.size() > 1 else honor_name])
		var honors_label := Label.new()
		honors_label.text = "%s: %s" % [GameApp.text("result.honors"), ", ".join(honor_names)]
		honors_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		honors_label.add_theme_color_override("font_color", Color("8ce99a"))
		stack.add_child(honors_label)
		honors_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		honors_label.add_theme_font_size_override("font_size", 18)
	var research := _overlay_button(GameApp.text("result.research"))
	research.name = "ResultResearchButton"
	research.pressed.connect(func() -> void: GameApp.return_to_menu("research"))
	stack.add_child(research)
	if victory and has_next:
		var next := _overlay_button(GameApp.text("result.next"))
		next.name = "NextStageButton"
		next.custom_minimum_size.x = 200
		next.disabled = not bool(settlement.get("ok", false))
		UiTheme.primary(next)
		next.pressed.connect(func() -> void:
			GameApp.start_stage("stage_%03d" % (int(result.get("stage_number", 0)) + 1))
		)
		actions.add_child(next)
	for button in actions.get_children():
		button.process_mode = Node.PROCESS_MODE_ALWAYS
	restart.call_deferred("grab_focus")


func _retry_settlement(result: Dictionary) -> void:
	var settlement := GameApp.settle_run(result)
	if bool(settlement.get("ok", false)):
		_result_overlay.free()
		_result_overlay = null
		_show_result(result, settlement)


func _save_quick_setting(key: String, value: Variant) -> void:
	var save_result := GameApp.update_setting(key, value)
	if _quick_settings_note == null or not is_instance_valid(_quick_settings_note):
		return
	if bool(save_result.get("ok", false)):
		_quick_settings_note.text = GameApp.text("settings.applied")
		_quick_settings_note.add_theme_color_override("font_color", Color("9fb2c8"))
	else:
		_quick_settings_note.text = GameApp.text("feedback.save_failed")
		_quick_settings_note.add_theme_color_override("font_color", Color("ff8d7a"))


func _overlay_panel(panel_size: Vector2) -> Control:
	var canvas := get_node("Hud") as CanvasLayer
	var overlay := ColorRect.new()
	overlay.color = Color(0.01, 0.02, 0.04, 0.76)
	overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	overlay.mouse_filter = Control.MOUSE_FILTER_STOP
	overlay.process_mode = Node.PROCESS_MODE_ALWAYS
	canvas.add_child(overlay)
	var panel := PanelContainer.new()
	panel.theme = UiTheme.create()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.position = -panel_size * 0.5
	panel.size = panel_size
	panel.process_mode = Node.PROCESS_MODE_ALWAYS
	overlay.add_child(panel)
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 34)
	margin.add_theme_constant_override("margin_right", 34)
	margin.add_theme_constant_override("margin_top", 28)
	margin.add_theme_constant_override("margin_bottom", 28)
	panel.add_child(margin)
	var stack := VBoxContainer.new()
	stack.alignment = BoxContainer.ALIGNMENT_CENTER
	stack.add_theme_constant_override("separation", 18)
	margin.add_child(stack)
	overlay.set_meta("stack", stack)
	return overlay


func _overlay_title(value: String) -> Label:
	var label := Label.new()
	label.text = value
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 34)
	label.add_theme_color_override("font_color", Color("dcc28b"))
	return label


func _overlay_button(value: String) -> Button:
	var button := Button.new()
	button.text = value
	button.custom_minimum_size = Vector2(390, 62)
	return button


func _select_element(element: String) -> void:
	_select_skill(str(snapshot.get("skill_loadout", {}).get(element, "")))


func _select_skill(skill_id: String) -> void:
	if get_tree().paused or session == null:
		return
	_cast_dragging = false
	_queued_selection = skill_id
	_selection_pending = true
	if not _auto_fire_enabled():
		# Legacy hold-to-fire: selecting a spell re-purposes the left button.
		session.queue_command({"type": "fire_stopped"})
	session.queue_command({"type": "select_skill", "skill_id": skill_id})


func _feedback(value: String, color: Color, duration: float = 1.7, priority: int = 0) -> void:
	if _feedback_timer > 0.0 and _feedback_priority > priority:
		return
	_hud.feedback_label.text = value
	_hud.feedback_label.add_theme_color_override("font_color", color)
	_feedback_timer = duration
	_feedback_priority = priority


func _level_text(progress: Dictionary) -> String:
	if int(progress.get("rank", 0)) > 0:
		return GameApp.text("status.veteran") % str(progress["rank"])
	return GameApp.text("status.level_short") % int(progress.get("level", 1))


func _damage_position(position: Vector2) -> Vector2:
	# Mark all four candidate rows during one scan, keeping the original
	# priority and bottom-edge wrap even when every row is occupied.
	var point := Vector2(clampf(position.x, 335, 1830), clampf(position.y - 38, 220, 875))
	var rows := Vector4.ZERO
	var y := point.y
	for i in 4:
		rows[i] = y
		y = y + 29 if y + 29 <= 890 else position.y - 88
	var blocked := 0
	for index in range(floating_texts.size() - 1, -1, -1):
		var item := floating_texts[index]
		if float(item.age) >= 0.93:
			break
		if absf(float(item.x) - point.x) >= 96:
			continue
		var other_y := float(item.y)
		for i in 4:
			if absf(other_y - rows[i]) < 27:
				blocked |= 1 << i
		if blocked == 15:
			break
	for i in 4:
		if not (blocked & (1 << i)):
			return Vector2(point.x, rows[i])
	return Vector2(point.x, y)


func _damage_float(target_id: int, source: String, amount: int, flags: int) -> void:
	# Aggregate only one short burst from one source on one victim. Keep the
	# original lifetime so a continuous volley cannot pin the label forever.
	var entry: Dictionary = {}
	for index in range(floating_texts.size() - 1, -1, -1):
		var previous: Dictionary = floating_texts[index]
		if float(previous.age) > 0.24:
			break
		if previous.target == target_id and previous.source == source:
			entry = previous
			break
	if entry.is_empty():
		var point := _damage_position(_entity_position(target_id))
		entry = {"target": target_id, "source": source, "amount": 0, "flags": 0, "x": point.x, "y": point.y, "age": 0.0}
		_append_float(entry)
	entry.amount += amount
	entry.flags |= flags
	var prefix := ("!" if entry.flags & 1 else "") + ("»" if entry.flags & 2 else "")
	entry.text = "%s-%s" % [prefix, entry.amount]
	entry.erase("line")
	entry.color = Color("ffae60") if entry.flags & 2 else (Color("ffe17f") if entry.flags & 1 else _damage_color(source))
	# Reuse the briefing and alert glyph sizes for ordinary and heavy hits.
	entry.font_size = 26 if entry.flags else 20


func _append_float(entry: Dictionary) -> void:
	var limit := int(_quality_profile()["floating_text_limit"])
	while floating_texts.size() >= limit:
		floating_texts.pop_front()
	floating_texts.append(entry)


func _float_layout(entry: Dictionary) -> TextLine:
	# Most arrows in a burst repeat the same number across many enemies.
	# Share only immutable glyph layout; color, position and age stay per hit.
	var key := "%d:%s" % [entry.font_size, entry.text]
	var line: TextLine = _float_layouts.get(key)
	if line == null:
		line = TextLine.new()
		line.width = 140
		line.alignment = HORIZONTAL_ALIGNMENT_CENTER
		line.add_string(entry.text, ThemeDB.fallback_font, entry.font_size)
		# A new damage value should evict one layout, not every other
		# number in the same volley. Visible labels keep their own reference.
		if _layout_keys.size() < FLOAT_LAYOUT_LIMIT:
			_layout_keys.append(key)
		else:
			_float_layouts.erase(_layout_keys[_oldest_layout])
			_layout_keys[_oldest_layout] = key
			_oldest_layout = (_oldest_layout + 1) % FLOAT_LAYOUT_LIMIT
		_float_layouts[key] = line
	return line


func _append_effect(effect: Dictionary) -> void:
	var limit := int(_quality_profile()["effect_limit"])
	while effects.size() >= limit:
		effects.pop_front()
	effects.append(effect)


func _quality_shake(base_strength: float) -> float:
	if not bool(GameApp.settings.get("screen_shake", true)):
		return 0.0
	return base_strength * float(_quality_profile()["shake_multiplier"])


func _quality_profile() -> Dictionary:
	return QUALITY_PROFILES.get(GameApp.settings.get("quality", "medium"), QUALITY_PROFILES["medium"])


func _entity_position(entity_id: int) -> Vector2:
	if _last_known_positions.has(entity_id):
		return _last_known_positions[entity_id]
	# Actor targets already store the last authoritative position. Only
	# same-tick spawns need a temporary position before their first snapshot.
	if _creatures.actors.has(entity_id):
		return _creatures.actors[entity_id]["target"]
	return Vector2(980, 520)


func _draw() -> void:
	var offset := Vector2.ZERO
	if _shake_strength > 0.0:
		offset = Vector2(sin(_elapsed_visual * 71.0), cos(_elapsed_visual * 83.0)) * _shake_strength
	draw_set_transform(offset)
	var detail := float(_quality_profile()["effect_detail"])
	_draw_background(detail)
	# Scorch/frost decals sit on the floor, behind creatures and architecture.
	var active_spells := 0
	for effect in effects:
		if effect.kind == "spell":
			SpellVisuals.ground(self, effect)
			active_spells += 1
	# Let the initial contact read in front, then settle lingering bursts
	# into the floor layer when several barrages overlap. Every effect keeps
	# its full animation, lifetime and particle count.
	var crowded := active_spells >= 8
	if crowded:
		for effect in effects:
			if effect.kind == "spell" and effect.age >= 0.14:
				_draw_effect(effect, detail)
	_creatures.draw_ground(self, detail)
	var batched_shadows := _creatures.draw_shadows(self)
	_creatures.draw_retired(self)
	var enemies: Array = snapshot.get("enemies", [])
	for key in _draw_order:
		_draw_enemy(enemies[key & 0xffffffff], batched_shadows)
	# The complete fortress already contains its own architectural occlusion.
	# Draw it once over contacting attackers, then its independently aimed bow.
	_draw_castle(detail)
	_bolts.draw_volley(self, snapshot.get("projectiles", []), snapshot.get("weapon_id", "basic_bow"))
	_draw_falling_spells()
	for effect in effects:
		if crowded and effect.kind == "spell" and effect.age >= 0.14:
			continue
		_draw_effect(effect, detail)
	# Keep health readable through bright contact flashes and crystal clusters.
	for key in _draw_order:
		_draw_enemy_health(enemies[key & 0xffffffff])
	for text_data in floating_texts:
		var alpha := clampf(1.0 - float(text_data["age"]) / 1.25, 0.0, 1.0)
		var color: Color = text_data["color"]
		color.a = alpha
		var text_position := Vector2(clampf(float(text_data["x"]) - 70, 260, 1770), clampf(float(text_data["y"]), 160, 900))
		var line: TextLine = text_data.get("line")
		if line == null:
			line = _float_layout(text_data)
			text_data["line"] = line
		text_position.y -= line.get_line_ascent()
		line.draw_outline(get_canvas_item(), text_position, 4 if text_data.font_size == 26 else 5, Color(0.02, 0.035, 0.065, alpha * 0.9))
		line.draw(get_canvas_item(), text_position, color)
	draw_set_transform(Vector2.ZERO)
	# Aiming overlays belong to the pointer, never to the screen shake.
	if not _pointer_cursor_kind().is_empty():
		_draw_cast_drag_indicator()
		_draw_crosshair()


func _draw_background(detail: float) -> void:
	# These are complete alternate plates, not pieces of one tiled background.
	var floor_key := CastleView.floor_key(snapshot)
	Art.cover(self, floor_key, Rect2(0, 0, 1920, 1080), CastleView.FLOOR_TINT)
	CourtyardView.draw(self)
	var freeze := int(snapshot.get("defenses", {}).get("freeze_remaining_ticks", 0))
	if freeze > 0 and floor_key == "lava":
		FortressVisuals.frozen_defenses(self, true, false, freeze)
	else:
		FortressVisuals.terrain(self, floor_key == "lava", _elapsed_visual, detail)
	# Continuous edge shading, not the old hard horizontal band at y=145.
	draw_polygon(PackedVector2Array([Vector2.ZERO, Vector2(1920, 0), Vector2(1920, 260), Vector2(0, 260)]), PackedColorArray([Color(0.02, 0.04, 0.07, 0.28), Color(0.02, 0.04, 0.07, 0.28), Color(0.02, 0.04, 0.07, 0), Color(0.02, 0.04, 0.07, 0)]))


func _draw_castle(detail: float) -> void:
	var tower_active := int(snapshot.get("defenses", {}).get("magic_tower_level", 0)) > 0
	CastleView.draw_structure(self)
	var freeze := int(snapshot.get("defenses", {}).get("freeze_remaining_ticks", 0))
	if tower_active and freeze > 0:
		FortressVisuals.frozen_defenses(self, false, true, freeze)
	elif tower_active:
		FortressVisuals.tower(self, _elapsed_visual, _tower_flash, detail)
	# The mount stays on the platform; only the upper weapon aims and recoils.
	FortressVisuals.ballista(self, _aim_visual_angle, _bow_recoil, str(snapshot.get("weapon_id", "basic_bow")), _rail_clear)

func _draw_enemy(enemy: Dictionary, batched_shadows: bool) -> void:
	var position: Vector2 = _creatures.draw_enemy(self, enemy, batched_shadows)
	var radius := float(enemy["collision_radius_milli"]) / 1000.0
	if int(enemy.get("burn_ticks", 0)) > 0 or int(enemy.get("freeze_ticks", 0)) > 0 or int(enemy.get("stun_ticks", 0)) > 0:
		SpellVisuals.status(self, enemy, position, radius, _elapsed_visual)
	if int(enemy.get("poison_ticks", 0)) > 0:
		# Bubbles + a distinct damage colour keep poison readable beside burn/ice.
		for bubble in range(3):
			draw_circle(position + Vector2(radius + 8 + bubble * 6, -12 - bubble * 14), 5 - bubble, Color("91e76d"))


func _draw_enemy_health(enemy: Dictionary) -> void:
	# Boss health already occupies the dedicated, named top HUD meter.
	var actor: Dictionary = _creatures.actors[int(enemy["entity_id"])]
	if actor["boss"]:
		return
	var position: Vector2 = actor["position"]
	var radius := float(enemy["collision_radius_milli"]) / 1000.0
	var bar_width := radius * 2.0
	var bar_y := position.y + float(actor["bar_offset"])
	var hp_ratio := float(enemy["hp"]) / maxf(1.0, float(enemy["max_hp"]))
	# Use only filled rectangles. Keeping the entire row of bars in one
	# canvas batch avoids alternating line and quad draws for every actor.
	var left := position.x - radius
	var width := bar_width * hp_ratio
	draw_rect(Rect2(left - 2.5, bar_y - 2.5, bar_width + 5, 11), BAR_BORDER)
	draw_rect(Rect2(left - 1.5, bar_y - 1.5, bar_width + 3, 9), BAR_EMPTY)
	draw_rect(Rect2(left, bar_y, width, 6), BAR_FILL)
	draw_rect(Rect2(left, bar_y - 0.5, width, 1), BAR_HIGHLIGHT)

func _draw_effect(effect: Dictionary, detail: float) -> void:
	var kind: String = effect.kind
	if kind == "spell":
		SpellVisuals.impact(self, effect, detail)
		return
	var progress := clampf(float(effect.get("age", 0.0)) / maxf(0.01, float(effect.get("duration", 1.0))), 0.0, 1.0)
	match kind:
		"enemy_attack":
			CreatureEffects.strike(self, effect, progress, detail)
		"defense":
			FortressVisuals.defense(self, str(effect.get("defense_id", "")), effect.position, progress, detail)
		"hit":
			_bolts.impact(self, effect, progress, detail)
		"boss_wave":
			var live_actor: Dictionary = _creatures.actors.get(int(effect.get("entity_id", -1)), {})
			CreatureEffects.special(self, effect, detail, live_actor)


func _draw_falling_spells() -> void:
	# Render only authoritative in-flight objects. Presentation never schedules damage.
	var tick := float(snapshot.get("tick", 0)) + _snapshot_blend
	for falling in snapshot.get("falling_spells", []):
		SpellVisuals.flight(self, falling, tick)


func _draw_ice_prison(position: Vector2, radius: float, opacity: float) -> void:
	SpellVisuals.cage(self, position, radius, opacity)


func _pointer_cursor_kind() -> String:
	if not _pointer_inside_window or not _pointer_in_battlefield() or get_tree().paused or _result_overlay != null or str(snapshot.get("status", "")) != "running":
		return ""
	if get_viewport().gui_get_hovered_control() != null:
		return ""
	var selected := str(snapshot.get("selected_skill", ""))
	if selected.is_empty():
		return "crosshair"
	return str(snapshot.get("skill_definitions", {}).get(selected, {}).get("element", ""))


func _sync_pointer_cursor() -> void:
	if not _pointer_cursor_kind().is_empty():
		if Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
			Input.mouse_mode = Input.MOUSE_MODE_HIDDEN
			_owns_hidden_cursor = true
	elif _owns_hidden_cursor:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_owns_hidden_cursor = false


func _restore_processor_mode() -> void:
	OS.low_processor_usage_mode_sleep_usec = _previous_sleep_usec
	OS.low_processor_usage_mode = _previous_low_usage


func _exit_tree() -> void:
	var window := get_window()
	window.mouse_entered.disconnect(_on_pointer_entered)
	window.mouse_exited.disconnect(_on_pointer_exited)
	window.focus_exited.disconnect(_on_window_focus_exited)
	window.focus_entered.disconnect(_on_pointer_entered)
	if get_viewport() == get_tree().root:
		GameApp.set_battlefield_visible(false)
	if _frozen:
		_restore_processor_mode()
	GameApp.audio.stop_ambience()
	if _owns_hidden_cursor:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _draw_crosshair() -> void:
	var kind := _pointer_cursor_kind()
	if kind.is_empty():
		return
	var mouse := get_global_mouse_position()
	if kind != "crosshair":
		var skill: Dictionary = snapshot.get("skill_definitions", {}).get(str(snapshot.get("selected_skill", "")), {})
		MagicCursor.draw(self, mouse, kind, int(skill.get("tier", 1)), _cast_target_valid(skill, mouse), _elapsed_visual)
		return
	var color := Color("f4ead5")
	var radius := 22.0
	draw_arc(mouse, radius, 0, TAU, 32, Color(0.035, 0.045, 0.065, 0.82), 6, true)
	draw_circle(mouse, 4.0, Color("141722"))
	draw_circle(mouse, 2.5, color)
	draw_arc(mouse, radius, 0, TAU, 28, color, 3)
	draw_line(mouse + Vector2(-radius - 10, 0), mouse + Vector2(-radius + 8, 0), color, 3)
	draw_line(mouse + Vector2(radius - 8, 0), mouse + Vector2(radius + 10, 0), color, 3)
	draw_line(mouse + Vector2(0, -radius - 10), mouse + Vector2(0, -radius + 8), color, 3)
	draw_line(mouse + Vector2(0, radius - 8), mouse + Vector2(0, radius + 10), color, 3)
	if bool(GameApp.settings.get("aim_assist", true)):
		var target := _nearest_enemy(mouse, 130.0)
		if target != Vector2.INF:
			draw_line(mouse, target, Color(1.0, 0.84, 0.36, 0.28), 2)


func _draw_cast_drag_indicator() -> void:
	if not _cast_dragging:
		return
	var skill_id := str(snapshot.get("selected_skill", ""))
	var skill: Dictionary = snapshot.get("skill_definitions", {}).get(skill_id, {})
	if skill.is_empty():
		return
	var mouse := get_global_mouse_position()
	var valid := _cast_target_valid(skill, mouse)
	var color := Color(0.44, 0.91, 0.63, 0.85) if valid else Color(1.0, 0.48, 0.42, 0.85)
	var mode := str(skill.get("target_mode", "point"))
	if mode == "screen":
		var world: Dictionary = GameApp.content.rules["world"]
		var left := float(world["castle_x_milli"]) / 1000.0
		var rect := Rect2(left, 0, float(world["width_milli"]) / 1000.0 - left, float(world["height_milli"]) / 1000.0)
		draw_rect(rect, Color(color, 0.035))
		draw_rect(rect.grow(-3), color, false, 3)
		draw_string(ThemeDB.fallback_font, Vector2(750, 180), GameApp.text("skill.screen_target"), HORIZONTAL_ALIGNMENT_CENTER, 480, 26, color)
		return
	var radius := float(skill.get("area_radius_milli", 0) if mode == "area" else skill.get("splash_radius_milli", 0)) / 1000.0
	draw_arc(mouse, maxf(14.0, radius), 0.0, TAU, 48, color, 4.0)
	if mode == "point":
		draw_arc(mouse, maxf(10.0, float(skill.get("radius_milli", 0)) / 1000.0), 0.0, TAU, 36, Color(color, 0.4), 2.0)
	draw_circle(mouse, 5.0, color)
	if not valid:
		var cross := 12.0
		draw_line(mouse + Vector2(-cross, -cross), mouse + Vector2(cross, cross), color, 3.0)
		draw_line(mouse + Vector2(cross, -cross), mouse + Vector2(-cross, cross), color, 3.0)


func _cast_target_valid(skill: Dictionary, position: Vector2) -> bool:
	var skill_id := str(skill.get("id", ""))
	var cooldowns: Dictionary = snapshot.get("skill_cooldowns", {})
	if int(cooldowns.get(skill_id, 0)) > 0:
		return false
	if int(snapshot.get("mana", 0)) < int(skill.get("mana_cost", 0)):
		return false
	if str(skill.get("target_mode", "")) == "screen":
		return true
	var world: Dictionary = GameApp.content.rules.get("world", {})
	var x_milli := position.x * 1000.0
	var y_milli := position.y * 1000.0
	return x_milli >= float(world.get("castle_x_milli", 0)) and x_milli <= float(world.get("width_milli", 1920000)) and y_milli >= 0.0 and y_milli <= float(world.get("height_milli", 1080000))


func _nearest_enemy(position: Vector2, maximum_distance: float) -> Vector2:
	var best := Vector2.INF
	var best_distance := maximum_distance * maximum_distance
	for enemy in snapshot.get("enemies", []):
		var enemy_position := Vector2(float(enemy["x_milli"]) / 1000.0, float(enemy["y_milli"]) / 1000.0)
		var distance := position.distance_squared_to(enemy_position)
		if distance < best_distance:
			best_distance = distance
			best = enemy_position
	return best


static func _damage_color(source: String) -> Color:
	match source:
		"fire", "burn": return Color("ff8a4c")
		"ice": return Color("6edcff")
		"lightning": return Color("d7b2ff")
		"poison": return Color("91e76d")
		_: return Color("fff0a8")
