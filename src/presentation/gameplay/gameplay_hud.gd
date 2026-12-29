class_name DefenderGameplayHud
extends Control

const UiTheme = preload("res://src/presentation/ui_theme.gd")
const UiAssets = preload("res://src/presentation/art/ui_assets.gd")
const SkillButton = preload("res://src/presentation/gameplay/skill_button.gd")
const SkillCatalog = preload("res://src/core/rules/skill_catalog.gd")
const SkillText = preload("res://src/presentation/skill_text.gd")
const ResearchText = preload("res://src/presentation/research_text.gd")
const Art = preload("res://src/presentation/art/game_art.gd")
const Meter = preload("res://src/presentation/gameplay/hud_meter.gd")
const SpellIcons = preload("res://src/presentation/art/spell_icons.gd")

const EMPTY_DATA := {}
const EMPTY_ITEMS := []

signal pause_requested
signal skill_selected(skill_id)

var feedback_label: Label
var skill_buttons: Dictionary = {}
var _stage_label: Label
var _enemy_label: Label
var _progress_bar: ProgressBar
var _coin_label: Label
var _wall_bar: ProgressBar
var _mana_bar: ProgressBar
var _wall_value_label: Label
var _mana_value_label: Label
var _weapon_label: Label
var _weapon_icon: TextureRect
var _defense_label: Label
var _moat_label: Label
var _moat_icon: TextureRect
var _tower_icon: TextureRect
var _boss_panel: PanelContainer
var _boss_bar: ProgressBar
var _boss_name: Label
# Track the last telegraph independently of translated labels. Snapshots
# may be reused in place and a locale change must not erase a confirmed stop.
var _boss_entity := 0
var _boss_run := ""
var _boss_kind := ""
var _boss_tick := -1
var _charging := false
var _echo_pending := false
var _interrupt_key := ""
var _interrupt_until := 0
var _tactical_label: Label
var _cast_hint: Label
var _last_cast_key := ""
var _cast_text := ""
var _skill_descriptions := {}
var _last_labels := {}
var _last_locale := ""


func _ready() -> void:
	theme = UiTheme.create()
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_top_bar()
	_build_status_cluster()
	_build_feedback_label()
	_build_boss_banner()
	_build_skill_buttons()
	_passthrough(self)


func _passthrough(node: Node) -> void:
	for child in node.get_children():
		if child is Control and not child is BaseButton and not child is SkillButton:
			child.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_passthrough(child)


func _build_top_bar() -> void:
	var left := HBoxContainer.new()
	left.position = Vector2(24, 22)
	left.add_theme_constant_override("separation", 20)
	add_child(left)
	var pause := Button.new()
	pause.name = "PauseButton"
	pause.text = "II"
	pause.tooltip_text = GameApp.text("hud.pause")
	pause.custom_minimum_size = Vector2(58, 58)
	pause.pressed.connect(func() -> void: pause_requested.emit())
	left.add_child(pause)
	_stage_label = _label("", 26, Color("f0e3c5"))
	_stage_label.custom_minimum_size.x = 230
	left.add_child(_stage_label)
	var progress := HBoxContainer.new()
	progress.name = "WaveProgress"
	progress.set_anchors_preset(Control.PRESET_CENTER_TOP)
	progress.position = Vector2(-380, 22)
	progress.size = Vector2(760, 62)
	progress.add_theme_constant_override("separation", 10)
	add_child(progress)
	progress.add_child(UiAssets.image("battle", 40))
	var stack := VBoxContainer.new()
	stack.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stack.add_theme_constant_override("separation", 7)
	progress.add_child(stack)
	_enemy_label = _label("", 20, Color("e6e8df"))
	_enemy_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(_enemy_label)
	_progress_bar = _meter(Color("bc9752"), 16)
	stack.add_child(_progress_bar)
	progress.add_child(UiAssets.image("skull", 40))
	var purse := HBoxContainer.new()
	purse.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	purse.position = Vector2(-222, 22)
	purse.size = Vector2(190, 54)
	purse.add_theme_constant_override("separation", 10)
	purse.add_child(UiAssets.image("coin", 40))
	_coin_label = _label("", 26, Color("f0d391"))
	purse.add_child(_coin_label)
	add_child(purse)


func _build_status_cluster() -> void:
	# This sits beside the near bastion, never across its silhouette. Fixed
	# dimensions keep large HP values and translated labels from moving bars.
	var cluster := VBoxContainer.new()
	cluster.name = "StatusPanel"
	cluster.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	cluster.position = Vector2(430, -160)
	cluster.size = Vector2(350, 130)
	cluster.add_theme_constant_override("separation", 8)
	add_child(cluster)
	_wall_bar = _status_meter(cluster, "health", Color("b13e3d"))
	_wall_value_label = _wall_bar.get_node("Value")
	_mana_bar = _status_meter(cluster, "mana", Color("327e9c"))
	_mana_value_label = _mana_bar.get_node("Value")
	var equipment := HBoxContainer.new()
	equipment.add_theme_constant_override("separation", 8)
	cluster.add_child(equipment)
	_weapon_icon = UiAssets.image("battle", 26)
	equipment.add_child(_weapon_icon)
	_weapon_label = _label("", 18, Color("d1d7c6"))
	_weapon_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_weapon_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	equipment.add_child(_weapon_label)
	_moat_icon = UiAssets.image("tower", 24)
	_moat_icon.texture = SpellIcons.texture("fire", 1)
	equipment.add_child(_moat_icon)
	_moat_label = _label("", 18, Color("d1c699"))
	equipment.add_child(_moat_label)
	_tower_icon = UiAssets.image("tower", 26)
	equipment.add_child(_tower_icon)
	_defense_label = _label("", 18, Color("d1c699"))
	equipment.add_child(_defense_label)


func _status_meter(parent: Control, icon: String, color: Color) -> ProgressBar:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.custom_minimum_size.y = 34
	parent.add_child(row)
	row.add_child(UiAssets.image(icon, 34))
	var bar := _meter(color, 28)
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(bar)
	var value := _label("", 18, Color.WHITE)
	value.name = "Value"
	value.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	value.add_theme_color_override("font_outline_color", Color("14221f"))
	bar.add_child(value)
	return bar


func _build_feedback_label() -> void:
	feedback_label = _label("", 26, Color.WHITE)
	feedback_label.set_anchors_preset(Control.PRESET_CENTER_TOP)
	feedback_label.position = Vector2(-420, 205)
	feedback_label.size = Vector2(840, 46)
	feedback_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	feedback_label.add_theme_constant_override("outline_size", 4)
	feedback_label.add_theme_color_override("font_outline_color", Color("17221c"))
	add_child(feedback_label)
	# At 125% zoom there are only 296 px between the two HUD clusters.
	# Reserve two lines for the controls so selection never moves the clock.
	var readout := VBoxContainer.new()
	readout.name = "TacticalReadout"
	readout.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	readout.offset_left = 790
	readout.offset_right = -450
	readout.offset_top = -104
	readout.offset_bottom = -18
	readout.add_theme_constant_override("separation", 4)
	add_child(readout)
	_tactical_label = _label("", 18, Color("d8ddcf"))
	_tactical_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	readout.add_child(_tactical_label)
	_cast_hint = _label("", 18, Color.WHITE)
	_cast_hint.name = "CastHint"
	_cast_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_cast_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	readout.add_child(_cast_hint)
	_cast_hint.resized.connect(_fit_cast_hint)


func set_controls_active(active: bool) -> void:
	_cast_hint.visible = active


func _fit_cast_hint() -> void:
	if _cast_text.is_empty() or _cast_hint.size.x <= 0:
		return
	# Break between actions, not in the middle of a shortcut like Right-click.
	var font := _cast_hint.get_theme_font("font")
	var width := font.get_string_size(_cast_text, HORIZONTAL_ALIGNMENT_LEFT, -1, _cast_hint.get_theme_font_size("font_size")).x
	_cast_hint.text = _cast_text if width <= _cast_hint.size.x else _cast_text.replace(" · ", "\n")


func _build_boss_banner() -> void:
	_boss_panel = PanelContainer.new()
	_boss_panel.add_theme_stylebox_override("panel", UiTheme.empty())
	_boss_panel.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_boss_panel.position = Vector2(-280, 114)
	_boss_panel.size = Vector2(560, 64)
	_boss_panel.visible = false
	add_child(_boss_panel)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 8)
	_boss_panel.add_child(stack)
	_boss_name = _label("", 24, Color("f3b1a0"))
	_boss_name.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_boss_name.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	stack.add_child(_boss_name)
	_boss_bar = _meter(Color("ab494d"), 18)
	stack.add_child(_boss_bar)


func _build_skill_buttons() -> void:
	var skills := HBoxContainer.new()
	skills.name = "SkillDock"
	skills.set_anchors_preset(Control.PRESET_BOTTOM_RIGHT)
	skills.position = Vector2(-440, -158)
	skills.size = Vector2(410, 126)
	skills.alignment = BoxContainer.ALIGNMENT_END
	skills.add_theme_constant_override("separation", 20)
	add_child(skills)
	var loadout := SkillCatalog.loadout(GameApp.content.rules, GameApp.profile)
	var index := 0
	for element in ["fire", "ice", "lightning"]:
		var button := SkillButton.new()
		button.skill_id = str(loadout.get(element, ""))
		button.hotkey = str(index + 1)
		button.element = element
		button.low_mana_text = GameApp.text("feedback.no_mana")
		button.name = "Spell_" + button.skill_id
		button.pressed.connect(func() -> void: skill_selected.emit(button.skill_id))
		skills.add_child(button)
		skill_buttons[button.skill_id] = button
		index += 1


func update_snapshot(snapshot: Dictionary) -> void:
	var locale := str(GameApp.settings.get("language", "zh_CN"))
	if locale != _last_locale:
		_last_locale = locale
		_last_cast_key = ""
		_last_labels.clear()
		_skill_descriptions.clear()
	# Selection can change without a tick of the displayed clock or any
	# other label change. A rejected cast keeps the spell selected.
	var selected := not str(snapshot.get("selected_skill", "")).is_empty()
	var cast_key := "hud.cast_cancel" if selected else "hud.cast_hint"
	if cast_key != _last_cast_key:
		_last_cast_key = cast_key
		_cast_text = GameApp.text(cast_key)
		_fit_cast_hint()
		_cast_hint.add_theme_color_override("font_color", Color("ffe09a") if selected else Color("bfdceb"))
	var rate := maxi(1, int(GameApp.content.rules.get("simulation_tick_rate", 30)))
	_update_skill_buttons(snapshot, rate)
	_update_boss_bar(snapshot, rate)
	_update_vitals(snapshot)
	_update_progress(snapshot, rate)
	_update_loadout(snapshot, rate)


# Cache only independent display values. Snapshots may be updated in place.
# A mana tick must not rebuild the weapon, progress text or wall tooltip.
func _update_vitals(snapshot: Dictionary) -> void:
	# Endless research can exceed 32-bit Vector2i components.
	var wall := int(snapshot.get("wall_hp", 0))
	var wall_max := maxi(1, int(snapshot.get("wall_max_hp", 1)))
	if _last_labels.get("wall") != wall or _last_labels.get("wall_max") != wall_max:
		_last_labels["wall"] = wall
		_last_labels["wall_max"] = wall_max
		_wall_bar.max_value = wall_max
		_wall_bar.value = wall
		_wall_bar.tooltip_text = "%s %d / %d" % [GameApp.text("hud.wall"), _wall_bar.value, _wall_bar.max_value]
		_wall_value_label.text = "%s / %s" % [ResearchText.compact(int(_wall_bar.value)), ResearchText.compact(int(_wall_bar.max_value))]
		var low_wall := _wall_bar.value / _wall_bar.max_value <= 0.25
		if _last_labels.get("low_wall") != low_wall:
			_last_labels["low_wall"] = low_wall
			_wall_value_label.add_theme_color_override("font_color", Color("ffb1a1") if low_wall else Color.WHITE)
	var mana := int(snapshot.get("mana", 0))
	var mana_max := maxi(1, int(snapshot.get("max_mana", 1)))
	if _last_labels.get("mana") != mana or _last_labels.get("mana_max") != mana_max:
		_last_labels["mana"] = mana
		_last_labels["mana_max"] = mana_max
		_mana_bar.max_value = mana_max
		_mana_bar.value = mana
		_mana_bar.tooltip_text = "%s %d / %d" % [GameApp.text("hud.mana"), _mana_bar.value, _mana_bar.max_value]
		_mana_value_label.text = "%s / %s" % [ResearchText.compact(int(_mana_bar.value)), ResearchText.compact(int(_mana_bar.max_value))]


func _update_progress(snapshot: Dictionary, rate: int) -> void:
	var stage := int(snapshot.get("stage_number", 0))
	if _last_labels.get("stage") != stage:
		_last_labels["stage"] = stage
		_stage_label.text = "%s  %02d" % [GameApp.text("common.stage"), stage]
	var total := int(snapshot.get("spawn_total", 0))
	var wave := Vector4i(int(snapshot.get("wave", 0)), int(snapshot.get("wave_total", 0)), int(snapshot.get("kills", 0)), total)
	if _last_labels.get("wave") != wave:
		_last_labels["wave"] = wave
		var wave_text := GameApp.text("hud.wave_progress") % [wave.x, wave.y]
		_enemy_label.text = wave_text + "   |   %s  %d / %d" % [GameApp.text("hud.wave"), wave.z, total]
	var elapsed := int(snapshot.get("tick", 0)) / rate
	var spawned := int(snapshot.get("spawned", 0))
	var duration := int(snapshot.get("spawn_duration_ticks", 0))
	var progress := Vector4i(spawned, total, duration, elapsed)
	if _last_labels.get("progress") != progress:
		_last_labels["progress"] = progress
		_progress_bar.max_value = maxi(1, total)
		_progress_bar.value = spawned
		var tooltip := "%s %d / %d" % [GameApp.text("hud.wave"), spawned, total]
		_progress_bar.tooltip_text = tooltip + "\n" + GameApp.text("hud.spawn_window") % [float(duration) / rate, float(elapsed)]
	var coins := int(snapshot.get("coins_earned", 0))
	if _last_labels.get("coins") != coins:
		_last_labels["coins"] = coins
		_coin_label.text = ResearchText.compact(coins)
	var enemies := int(snapshot.get("enemies", EMPTY_ITEMS).size())
	var tactical := Vector2i(enemies, elapsed)
	if _last_labels.get("tactical") != tactical:
		_last_labels["tactical"] = tactical
		_tactical_label.text = GameApp.text("hud.tactical") % [enemies, elapsed / 60, elapsed % 60]


func _update_loadout(snapshot: Dictionary, rate: int) -> void:
	var weapon_name := str(snapshot.get("weapon_name_key", "weapon.basic_bow"))
	if _last_labels.get("weapon_name") != weapon_name:
		_last_labels["weapon_name"] = weapon_name
		_weapon_label.text = GameApp.text(weapon_name)
	var weapon := str(snapshot.get("weapon_id", "basic_bow"))
	if _last_labels.get("weapon") != weapon:
		_last_labels["weapon"] = weapon
		_weapon_icon.texture = Art.texture(weapon)
	var defenses: Dictionary = snapshot.get("defenses", EMPTY_DATA)
	var moat := int(defenses.get("lava_moat_level", 0))
	var tower := int(defenses.get("magic_tower_level", 0))
	# The ice can outlive its caster. Keep its timer visible here if the
	# banner is gone or is showing a more urgent cue, never in both places.
	var ice := 0
	var frozen := int(defenses.get("freeze_remaining_ticks", 0))
	if frozen > 0 and (moat > 0 or tower > 0) and (not _boss_panel.visible or _last_labels.get("warning") != "hud.defense_frozen"):
		ice = ceili(10.0 * frozen / rate)
	var showing_ice := ice > 0
	if _last_labels.get("moat") != moat or _last_labels.get("tower") != tower or _last_labels.get("ice_active") != showing_ice:
		_last_labels["moat"] = moat
		_last_labels["tower"] = tower
		_last_labels["ice_active"] = showing_ice
		_moat_icon.visible = not showing_ice or moat > 0
		_tower_icon.visible = not showing_ice or tower > 0
		_moat_label.visible = not showing_ice
		_moat_icon.modulate = Color("9cdeff") if showing_ice else Color.WHITE
		_tower_icon.modulate = _moat_icon.modulate
		_defense_label.add_theme_color_override("font_color", Color("9cdeff") if showing_ice else Color("d1c699"))
		_moat_label.text = str(moat)
		if not showing_ice:
			_defense_label.text = str(tower)
		_defense_label.tooltip_text = "%s %d / %s %d" % [GameApp.text("hud.lava_moat"), moat, GameApp.text("hud.magic_tower"), tower]
	if _last_labels.get("ice_tenths") != ice:
		_last_labels["ice_tenths"] = ice
		if showing_ice:
			_defense_label.text = GameApp.text("hud.defense_frozen") % (ice / 10.0)


func _update_skill_buttons(snapshot: Dictionary, rate: int) -> void:
	var selected := str(snapshot.get("selected_skill", ""))
	var cooldowns: Dictionary = snapshot.get("skill_cooldowns", EMPTY_DATA)
	var definitions: Dictionary = snapshot.get("skill_definitions", EMPTY_DATA)
	var mana := int(snapshot.get("mana", 0))
	for skill_id in skill_buttons:
		var button: SkillButton = skill_buttons[skill_id]
		var cooldown := int(cooldowns.get(skill_id, 0))
		var definition: Dictionary = definitions.get(skill_id, EMPTY_DATA)
		if definition.is_empty():
			definition = _skill_definition(skill_id)
		var max_cooldown := maxi(1, int(definition.get("cooldown_ticks", 1)))
		var seconds := ceili(float(cooldown) / rate)
		if seconds != button.cooldown_seconds:
			button.cooldown_seconds = seconds
			button.queue_redraw()
		if _skill_descriptions.get(skill_id) != definition:
			button.tier = int(definition.get("tier", 1))
			button.mana_cost = int(definition.get("mana_cost", 0))
			button.low_mana_text = GameApp.text("feedback.no_mana")
			button.tooltip_text = GameApp.text(str(definition.get("name_key", ""))) + "\n" + SkillText.summary(definition, GameApp.text, rate)
			_skill_descriptions[skill_id] = definition.duplicate(true)
			button.queue_redraw()
		button.set_state(float(cooldown) / float(max_cooldown), mana >= button.mana_cost, selected == skill_id)


func _skill_definition(skill_id: String) -> Dictionary:
	for skill in GameApp.content.rules.get("skills", []):
		if skill is Dictionary and str(skill.get("id", "")) == skill_id:
			return skill
	return {}


func _update_boss_bar(snapshot: Dictionary, rate: int) -> void:
	var boss: Dictionary = EMPTY_DATA
	for enemy in snapshot.get("enemies", EMPTY_ITEMS):
		if enemy.get("tags", EMPTY_ITEMS).has("boss"):
			boss = enemy
			break
	_boss_panel.visible = not boss.is_empty()
	if boss.is_empty():
		if _boss_entity != 0:
			_boss_entity = 0
			_interrupt_key = ""
		return
	_boss_bar.max_value = int(boss.get("max_hp", 1))
	_boss_bar.value = int(boss.get("hp", 0))
	_refresh_boss_title(boss, snapshot, rate)


func _refresh_boss_title(boss: Dictionary, snapshot: Dictionary, rate: int) -> void:
	var name_key := str(boss.get("name_key", "enemy.boss"))
	var phase := int(boss.get("boss_phase", 1))
	var counter := int(boss.get("special_counter", 0))
	var remaining := int(boss.get("special_interval_ticks", 0)) - counter
	var windup := remaining > 0 and remaining <= rate
	var echo := int(boss.get("aftershock_ticks", 0))
	var freeze := int(boss.get("freeze_ticks", 0))
	var controlled := freeze > 0 or int(boss.get("stun_ticks", 0)) > 0
	var entity := int(boss.get("entity_id", 0))
	var tick := int(snapshot.get("tick", 0))
	var run := str(snapshot.get("run_id", ""))
	# A normal discharge also resets the counter. Only confirm a previous
	# telegraph stopped by control on the same boss, never an ordinary stun.
	var same_boss := entity > 0 and entity == _boss_entity and name_key == _boss_kind and run == _boss_run
	var stopped_echo := _echo_pending and echo == 0 and boss.has("aftershock_ticks")
	var stopped_cast := _charging and counter == 0 and boss.has("special_counter")
	if not same_boss or tick < _boss_tick or tick > _boss_tick + 1:
		_interrupt_key = ""
	elif controlled and (stopped_echo or stopped_cast):
		_interrupt_key = "hud.echo_cancelled" if stopped_echo else "hud.cast_interrupted"
		_interrupt_until = tick + rate
	elif tick >= _interrupt_until or echo > 0 or windup:
		_interrupt_key = ""
	_boss_entity = entity
	_boss_kind = name_key
	_boss_tick = tick
	_boss_run = run
	_charging = windup and counter > 0
	_echo_pending = echo > 0
	var defenses: Dictionary = snapshot.get("defenses", EMPTY_DATA)
	var frozen := int(defenses.get("freeze_remaining_ticks", 0))
	var installed := int(defenses.get("lava_moat_level", 0)) > 0 or int(defenses.get("magic_tower_level", 0)) > 0
	var warning_key := _interrupt_key
	if not warning_key.is_empty():
		remaining = 0
	elif freeze > 0 and _charging:
		remaining = freeze
		warning_key = "hud.cast_paused"
	elif not controlled and echo > 0:
		remaining = echo
		warning_key = "hud.aftershock_warning"
	elif not controlled and windup:
		match str(boss.get("special", "")):
			"frost_nova": warning_key = "hud.freeze_warning" if installed else "hud.nova_warning"
			"war_cry": warning_key = "hud.haste_warning" if phase == 2 else "hud.wall_warning"
			_: warning_key = "hud.wall_warning"
	elif frozen > 0 and installed:
		remaining = frozen
		warning_key = "hud.defense_frozen"
	var tenths := ceili(10.0 * remaining / rate) if not warning_key.is_empty() else 0
	if _last_labels.get("boss") == name_key and _last_labels.get("phase") == phase and _last_labels.get("warning") == warning_key and _last_labels.get("tenths") == tenths:
		return
	_last_labels["boss"] = name_key
	_last_labels["phase"] = phase
	_last_labels["warning"] = warning_key
	_last_labels["tenths"] = tenths
	var title := GameApp.text(name_key) + ("  Ⅱ" if phase == 2 else "  Ⅰ")
	var color := Color("ffad7d") if phase == 2 else Color("f3b1a0")
	if not _interrupt_key.is_empty():
		title += "   ·   " + GameApp.text(_interrupt_key)
		color = Color("94efc4")
	elif tenths > 0:
		title += "   ·   " + GameApp.text(warning_key) % (tenths / 10.0)
		color = Color("9cdeff") if warning_key == "hud.defense_frozen" or warning_key == "hud.cast_paused" else Color("ffe08c")
	_boss_name.text = title
	_boss_name.add_theme_color_override("font_color", color)


static func _label(value: String, font_size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", font_size)
	label.add_theme_color_override("font_color", color)
	# Share the same 18 px glyph and outline atlases across the lower HUD.
	label.add_theme_constant_override("outline_size", 3 if font_size == 18 else 2)
	label.add_theme_color_override("font_outline_color", Color("17221c"))
	return label


static func _meter(color: Color, height: int) -> ProgressBar:
	var bar := Meter.new()
	bar.show_percentage = false
	bar.custom_minimum_size.y = height
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.enamel = color
	return bar
