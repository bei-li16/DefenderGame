class_name DefenderRunModel
extends RefCounted

const DeterministicRng = preload("res://src/core/rules/deterministic_rng.gd")
const StageCatalog = preload("res://src/core/rules/stage_catalog.gd")
const ResearchCatalog = preload("res://src/core/rules/research_catalog.gd")
const SpawnSystem = preload("res://src/core/combat/spawn_system.gd")
const ProjectileSystem = preload("res://src/core/combat/projectile_system.gd")
const SkillSystem = preload("res://src/core/combat/skill_system.gd")
const SkillCatalog = preload("res://src/core/rules/skill_catalog.gd")
const AttackCatalog = preload("res://src/core/rules/attack_catalog.gd")
const DefenseSystem = preload("res://src/core/combat/defense_system.gd")

const STATUS_RUNNING := "running"
const STATUS_VICTORY := "victory"
const STATUS_DEFEAT := "defeat"
const DEFAULT_AIM := Vector2i(1200000, 540000)
const WAR_CRY_HASTE_TICKS := 45
const WAR_CRY_HASTE_PCT := 25
const FROST_NOVA_EXTRA_TICKS := 30
const STORM_AFTERSHOCK_TICKS := 30
const NO_RESISTANCES := {}
const RESISTANCE_TYPES := {
	"fire": "fire", "burn": "fire", "lava_moat": "fire",
	"ice": "ice", "lightning": "lightning", "poison": "poison"
}
const EVENT_ORDER := {
	"spawn": 10,
	"boss_warning": 11,
	"command": 20,
	"shot": 21,
	"skill_cast": 22,
	"skill_rejected": 23,
	"skill_launch": 24,
	"skill_pulse": 25,
	"defense_attack": 24,
	"hit": 30,
	"damage": 40,
	"wall_damage": 41,
	"boss_phase": 42,
	"status": 50,
	"boss_special": 51,
	"death": 60,
	"reward": 70,
	"run_end": 80
}

var config: Dictionary = {}
var stage: Dictionary = {}
var profile_snapshot: Dictionary = {}
var weapon: Dictionary = {}
var attack_stats: Dictionary = {}
var weapon_id: String = "basic_bow"
var tick: int = 0
var status: String = STATUS_RUNNING
var wall_hp: int = 0
var wall_max_hp: int = 0
var mana: int = 0
var max_mana: int = 0
var coins_earned: int = 0
var xp_earned: int = 0
var kills: int = 0
var spells_cast: int = 0
var fire_casts: int = 0
var ice_casts: int = 0
var lightning_casts: int = 0
var current_wave: int = 0
var enemies: Array[Dictionary] = []
var projectiles: Array[Dictionary] = []
var selected_skill: String = ""
var aim_x_milli: int = DEFAULT_AIM.x
var aim_y_milli: int = DEFAULT_AIM.y
var fire_down: bool = false
var fire_cooldown: int = 0
var skill_cooldowns: Dictionary = {}
var skill_loadout: Dictionary = {}
var active_spells: Array[Dictionary] = []
var _equipped_skill_definitions: Dictionary = {}
var defense_levels: Dictionary = {}
var defense_cooldowns: Dictionary = {}
var defense_freeze_ticks: int = 0
var spawn_queue: Array[Dictionary] = []
var spawn_cursor: int = 0
var next_entity_id: int = 1
var run_id: String = ""
var seed: int = 1

var _spawn_rng: DefenderDeterministicRng
var _combat_rng: DefenderDeterministicRng
var _spell_rng: DefenderDeterministicRng
var _event_sequence: int = 0
var _event_keys := PackedInt64Array()
var _boss_rewarded: bool = false
var _wall_armor: int = 0
var _mana_regen_bonus: int = 0
var _kill_coin_bonus: int = 0
var _xp_bounty: int = 0
var _kill_xp_by_base: Dictionary = {}
var bosses_slain: int = 0


func setup(game_config: Dictionary, stage_id: String, run_seed: int, player_profile: Dictionary, run_instance_id: String = "") -> Dictionary:
	config = game_config.duplicate(true)
	stage = StageCatalog.resolve(config, stage_id)
	if stage.is_empty():
		return {"ok": false, "error_code": "unknown_stage", "field_path": "stage_id"}
	profile_snapshot = player_profile.duplicate(true)
	skill_loadout = SkillCatalog.loadout(config, profile_snapshot)
	_equipped_skill_definitions = _skill_definitions()
	active_spells.clear()
	weapon_id = str(profile_snapshot.get("current_weapon_id", "basic_bow"))
	var unlocked_value: Variant = profile_snapshot.get("unlocked_weapons", [])
	var unlocked_weapons: Array = unlocked_value if unlocked_value is Array else []
	# A missing/empty unlock list is a legacy or incomplete profile, not a
	# wildcard entitlement.  Only the baseline bow is implicitly available;
	# every other weapon must be explicitly unlocked before a run can equip it.
	if weapon_id != "basic_bow" and not unlocked_weapons.has(weapon_id):
		weapon_id = "basic_bow"
	weapon = _find_by_id(config.get("weapons", []), weapon_id)
	if weapon.is_empty():
		weapon_id = "basic_bow"
		weapon = _find_by_id(config.get("weapons", []), weapon_id)
	if weapon.is_empty():
		return {"ok": false, "error_code": "missing_weapon", "field_path": "weapons.basic_bow"}
	attack_stats = AttackCatalog.effective(config, profile_snapshot, weapon)
	seed = run_seed if run_seed != 0 else 1
	run_id = run_instance_id if not run_instance_id.is_empty() else "%s-%d-%d" % [stage_id, seed, int(config.get("config_version", 0))]
	_spawn_rng = DeterministicRng.new(seed ^ 0x4f1bbcdc)
	_combat_rng = DeterministicRng.new(seed ^ 0x2c9277b5)
	_spell_rng = DeterministicRng.new(seed ^ 0x61c88647)
	tick = 0
	status = STATUS_RUNNING
	var player: Dictionary = config.get("player", {})
	max_mana = int(player.get("max_mana", 100))
	max_mana += _reward_bonus("mana_capacity")
	coins_earned = 0
	xp_earned = 0
	kills = 0
	spells_cast = 0
	fire_casts = 0
	ice_casts = 0
	lightning_casts = 0
	current_wave = 0
	enemies.clear()
	projectiles.clear()
	selected_skill = ""
	aim_x_milli = DEFAULT_AIM.x
	aim_y_milli = DEFAULT_AIM.y
	fire_down = false
	fire_cooldown = 0
	skill_cooldowns.clear()
	# These normalized levels cannot change during a run. Rebuild on restart
	# so simulation and HUD never consult another profile's upgrades.
	defense_levels = {
		"lava_moat": ResearchCatalog.level(config, profile_snapshot, "lava_moat"),
		"magic_tower": ResearchCatalog.level(config, profile_snapshot, "magic_tower")
	}
	defense_cooldowns = {"lava_moat": 0, "magic_tower": 0}
	defense_freeze_ticks = 0
	_wall_armor = _upgrade_level("wall_armor") * _upgrade_effect_per_level("wall_armor")
	_mana_regen_bonus = _reward_bonus("mana_regen")
	_kill_coin_bonus = _reward_bonus("coin_bounty") + _honor_level("big_spender")
	_xp_bounty = _reward_bonus("xp_bounty")
	_kill_xp_by_base.clear()
	spawn_queue.clear()
	spawn_cursor = 0
	next_entity_id = 1
	_event_sequence = 0
	_boss_rewarded = false
	bosses_slain = 0
	wall_max_hp = int(player.get("wall_hp", 500)) + _reward_bonus("wall_repair")
	wall_max_hp = _percent_boosted(wall_max_hp, "wall_hp_pct")
	max_mana = _percent_boosted(max_mana, "max_mana_pct")
	mana = max_mana
	wall_hp = wall_max_hp
	_build_spawn_queue()
	return {"ok": true, "run_id": run_id}


func step(commands: Array) -> Array[Dictionary]:
	var events: Array[Dictionary] = []
	if status != STATUS_RUNNING:
		return events
	tick += 1
	_event_sequence = 0
	_tick_cooldowns()
	_spawn_due_enemies(events)
	_process_commands(commands, events)
	SkillSystem.update(self, events)
	_regenerate_mana(events)
	_update_enemies(events)
	_update_defenses(events)
	_update_projectiles(events)
	_resolve_deaths(events)
	_resolve_run_end(events)
	_sort_events(events)
	return events


func snapshot() -> Dictionary:
	# The native array copy also isolates nested tags, resistances and
	# hit_entity_ids. A later piercing hit must not change an earlier frame.
	return _snapshot_with_entities(enemies.duplicate(true), projectiles.duplicate(true))


func presentation_snapshot() -> Dictionary:
	# Include the fields read by the HUD, creature animations and effects.
	# Do not share mutable tags with the simulation. Damage, resistances,
	# timers for periodic damage and hit histories stay in snapshot().
	var creatures: Array[Dictionary] = []
	for e in enemies:
		creatures.append({
			"entity_id": e.entity_id, "enemy_id": e.enemy_id, "name_key": e.name_key,
			"x_milli": e.x_milli, "y_milli": e.y_milli,
			"hp": e.hp, "max_hp": e.max_hp, "tags": e.tags.duplicate(),
			"collision_radius_milli": e.collision_radius_milli,
			"attack_x_milli": e.attack_x_milli, "attack_interval_ticks": e.attack_interval_ticks,
			"attack_cooldown": e.attack_cooldown, "special": e.special,
			"special_interval_ticks": e.special_interval_ticks, "special_counter": e.special_counter,
			"boss_phase": e.boss_phase, "aftershock_ticks": e.aftershock_ticks,
			"haste_ticks": e.haste_ticks,
			"freeze_ticks": e.get("freeze_ticks", 0), "stun_ticks": e.stun_ticks,
			"slow_ticks": e.slow_ticks, "slow_permille": e.slow_permille,
			"burn_ticks": e.burn_ticks, "poison_ticks": e.poison_ticks
		})
	var bolts: Array[Dictionary] = []
	for p in projectiles:
		bolts.append({
			"entity_id": p.entity_id, "weapon_id": p.get("weapon_id", weapon_id),
			"x_milli": p.x_milli, "y_milli": p.y_milli,
			"vx_milli": p.vx_milli, "vy_milli": p.vy_milli
		})
	return _snapshot_with_entities(creatures, bolts)


func _snapshot_with_entities(creatures: Array[Dictionary], bolts: Array[Dictionary]) -> Dictionary:
	return {
		"tick": tick,
		"status": status,
		"stage_id": str(stage.get("id", "")),
		"stage_number": int(stage.get("number", 0)),
		"run_id": run_id,
		"weapon_id": weapon_id,
		"attack_stats": attack_stats.duplicate(true),
		"weapon_name_key": str(weapon.get("name_key", "weapon.basic_bow")),
		"aim_x_milli": aim_x_milli,
		"aim_y_milli": aim_y_milli,
		"wall_hp": wall_hp,
		"wall_max_hp": wall_max_hp,
		"mana": mana,
		"max_mana": max_mana,
		"coins_earned": coins_earned,
		"xp_earned": xp_earned,
		"kills": kills,
		"spells_cast": spells_cast,
		"fire_casts": fire_casts,
		"ice_casts": ice_casts,
		"lightning_casts": lightning_casts,
		"wave": current_wave,
		"wave_total": int(stage.get("wave_count", stage.get("groups", []).size())),
		"spawn_duration_ticks": int(stage.get("spawn_duration_ticks", 0)),
		"spawned": spawn_cursor,
		"spawn_total": spawn_queue.size(),
		"selected_skill": selected_skill,
		"skill_cooldowns": skill_cooldowns.duplicate(),
		"skill_loadout": skill_loadout.duplicate(),
		"skill_definitions": _equipped_skill_definitions.duplicate(true),
		"falling_spells": SkillSystem.falling_snapshot(self),
		"defenses": {
			"lava_moat_level": _upgrade_level("lava_moat"),
			"magic_tower_level": _upgrade_level("magic_tower"),
			"freeze_remaining_ticks": defense_freeze_ticks
		},
		"enemies": creatures,
		"projectiles": bolts
	}


func result() -> Dictionary:
	var clear_reward: Dictionary = stage.get("clear_reward", {}) if status == STATUS_VICTORY else {}
	var reward_version := str(config.get("ruleset_version", "unknown"))
	var clear_coins := int(clear_reward.get("coins", 0)) + _reward_bonus("coin_bounty") if status == STATUS_VICTORY else 0
	var clear_xp := AttackCatalog.reward_xp(config, profile_snapshot, int(clear_reward.get("xp", 0)) + _reward_bonus("xp_bounty")) if status == STATUS_VICTORY else 0
	return {
		"run_id": run_id,
		"weapon_id": weapon_id,
		"reward_version": reward_version,
		"reward_source": "run_settlement",
		"idempotency_key": run_id + ":" + reward_version,
		"stage_id": str(stage.get("id", "")),
		"stage_number": int(stage.get("number", 0)),
		"status": status,
		"tick": tick,
		"kills": kills,
		"spells_cast": spells_cast,
		"fire_casts": fire_casts,
		"ice_casts": ice_casts,
		"lightning_casts": lightning_casts,
		"wave": current_wave,
		"wave_total": int(stage.get("wave_count", stage.get("groups", []).size())),
		"wall_percent": int(round(float(wall_hp) * 100.0 / maxf(1.0, float(wall_max_hp)))),
		"boss_slain": _boss_rewarded,
		"bosses_slain": bosses_slain,
		"coins": coins_earned + clear_coins,
		"xp": xp_earned + clear_xp
	}


func debug_force_wall_damage(amount: int) -> void:
	wall_hp = maxi(0, wall_hp - maxi(0, amount))


func _build_spawn_queue() -> void:
	SpawnSystem.build_queue(self)


func _spawn_due_enemies(events: Array[Dictionary]) -> void:
	SpawnSystem.spawn_due(self, events)


func _process_commands(commands: Array, events: Array[Dictionary]) -> void:
	for command_value in commands:
		if not command_value is Dictionary:
			continue
		var command: Dictionary = command_value
		var command_type := str(command.get("type", ""))
		match command_type:
			"aim":
				aim_x_milli = clampi(int(command.get("x_milli", aim_x_milli)), 0, int(config["world"]["width_milli"]))
				aim_y_milli = clampi(int(command.get("y_milli", aim_y_milli)), 0, int(config["world"]["height_milli"]))
			"fire_started":
				fire_down = true
				_emit(events, "command", {"command": "fire_started"})
				if selected_skill.is_empty() and fire_cooldown <= 0:
					_fire_arrow(events)
			"fire_stopped":
				fire_down = false
				_emit(events, "command", {"command": "fire_stopped"})
			"select_skill":
				var skill_id := str(command.get("skill_id", ""))
				if SkillCatalog.available(config, profile_snapshot, skill_id) and skill_loadout.values().has(skill_id):
					selected_skill = skill_id
					_emit(events, "command", {"command": "select_skill", "skill_id": selected_skill})
			"cancel_skill":
				selected_skill = ""
				_emit(events, "command", {"command": "cancel_skill"})
			"cast_skill":
				var cast_id := str(command.get("skill_id", selected_skill))
				_cast_skill(cast_id, int(command.get("x_milli", aim_x_milli)), int(command.get("y_milli", aim_y_milli)), events)
	if fire_down and selected_skill.is_empty() and fire_cooldown <= 0:
		_fire_arrow(events)


func _fire_arrow(events: Array[Dictionary]) -> void:
	var player: Dictionary = config.get("player", {})
	var origin_x := int(player.get("bow_origin_x_milli", 245000))
	var origin_y := int(player.get("bow_origin_y_milli", 555000))
	var delta_x := aim_x_milli - origin_x
	var speed := int(weapon.get("projectile_speed_milli_per_tick", 56000))
	var base_damage := int(attack_stats["damage"])
	var power_chance := int(attack_stats["power_shot_chance_per_10000"])
	var projectile_count := int(attack_stats["projectile_count"])
	var pierce := int(attack_stats["pierce"])
	var spread := int(attack_stats["spread_milli"])
	var volley_id := next_entity_id
	for projectile_index in range(projectile_count):
		# Half-step centering keeps two/four-arrow volleys symmetric as well.
		var spread_offset := (2 * projectile_index - (projectile_count - 1)) * spread / 2
		var adjusted_target_y := aim_y_milli + spread_offset
		var adjusted_delta_y := adjusted_target_y - origin_y
		# Euclidean normalization per arrow: max-norm (Chebyshev) would make
		# diagonal and outer volley arrows up to 41% faster than the configured
		# projectile speed.  Normalizing by the true length keeps every arrow at
		# the configured speed regardless of its spread direction.
		var arrow_length := sqrt(float(delta_x) * float(delta_x) + float(adjusted_delta_y) * float(adjusted_delta_y))
		if arrow_length < 1.0:
			arrow_length = 1.0
		var fatal := _combat_rng.chance_per_10000(int(attack_stats["fatal_chance_per_10000"]))
		var power := _combat_rng.chance_per_10000(power_chance)
		var damage := base_damage
		if fatal:
			damage *= 2
		var projectile := {
			"entity_id": next_entity_id,
			"weapon_id": weapon_id,
			"x_milli": origin_x,
			"y_milli": origin_y,
			"vx_milli": int(round(delta_x * speed / arrow_length)),
			"vy_milli": int(round(adjusted_delta_y * speed / arrow_length)),
			"damage": damage,
			"fatal": fatal,
			"power": power,
			"knockback_milli": int(attack_stats["knockback_milli"]),
			"poison_damage": int(attack_stats["poison_damage"]),
			"poison_duration_ticks": int(attack_stats["poison_duration_ticks"]),
			"poison_interval_ticks": int(attack_stats["poison_interval_ticks"]),
			"pierce_remaining": pierce,
			"hit_entity_ids": [],
			"collision_radius_milli": int(weapon.get("collision_radius_milli", 18000)),
			"age_ticks": 0
		}
		# Snapshot the applicable trait just like damage and knockback.
		match weapon_id:
			"basic_bow":
				projectile["volley_id"] = volley_id
				projectile["boss_mana"] = int(attack_stats.get("boss_mana", 0))
			"power_bow":
				projectile["armor_ignore_pct"] = int(attack_stats.get("armor_ignore_pct", 0))
			"hurricane_bow":
				projectile["flying_bonus_pct"] = int(attack_stats.get("flying_bonus_pct", 0))
			"phantom_bow":
				projectile["pierce_bonus_pct"] = int(attack_stats.get("pierce_bonus_pct", 0))
		next_entity_id += 1
		projectiles.append(projectile)
		_emit(events, "shot", {"entity_id": projectile["entity_id"], "fatal": fatal, "power": power, "weapon_id": weapon_id, "volley_index": projectile_index, "volley_size": projectile_count})
	fire_cooldown = int(attack_stats["interval_ticks"])


func _cast_skill(skill_id: String, target_x: int, target_y: int, events: Array[Dictionary]) -> void:
	SkillSystem.cast(self, skill_id, target_x, target_y, events)


func _update_enemies(events: Array[Dictionary]) -> void:
	var rally := false
	for enemy in enemies:
		# Once the wall reaches zero, defeat is the terminal outcome for this
		# tick.  Do not let later enemies emit additional attacks or boss specials
		# after the lethal hit; this keeps the wall-damage event stream meaningful
		# and honours the "stop on zero" rule.
		if wall_hp <= 0:
			break
		if int(enemy["hp"]) <= 0:
			continue
		var frozen := int(enemy.get("freeze_ticks", 0))
		if frozen > 0:
			enemy["freeze_ticks"] = frozen - 1
		var haste := int(enemy.get("haste_ticks", 0))
		if haste > 0:
			enemy["haste_ticks"] = haste - 1
		if int(enemy.get("poison_ticks", 0)) > 0:
			enemy["poison_ticks"] = int(enemy["poison_ticks"]) - 1
			enemy["poison_counter"] = int(enemy["poison_counter"]) - 1
			if int(enemy["poison_counter"]) <= 0:
				enemy["poison_counter"] = enemy["poison_interval_ticks"]
				_apply_enemy_damage(enemy, int(enemy["poison_damage"]), "poison", events)
		if int(enemy["burn_ticks"]) > 0:
			enemy["burn_ticks"] = int(enemy["burn_ticks"]) - 1
			enemy["burn_counter"] = int(enemy["burn_counter"]) - 1
			if int(enemy["burn_counter"]) <= 0:
				enemy["burn_counter"] = enemy["burn_interval_ticks"]
				_apply_enemy_damage(enemy, int(enemy["burn_damage"]), "burn", events)
		if int(enemy["hp"]) <= 0:
			continue
		if int(enemy.get("boss_phase", 0)) == 1:
			_check_boss_phase(enemy, events)
		var stun := int(enemy["stun_ticks"])
		if stun > 0 or frozen > 0:
			enemy["stun_ticks"] = maxi(0, stun - 1)
			enemy["aftershock_ticks"] = 0
			continue
		var slow_ticks := int(enemy["slow_ticks"])
		var slow_permille := int(enemy["slow_permille"])
		if slow_ticks > 0:
			enemy["slow_ticks"] = slow_ticks - 1
		elif slow_permille != 1000:
			slow_permille = 1000
			enemy["slow_permille"] = 1000
		if enemy.get("movement_style", "ground") == "flying":
			var amplitude := int(enemy.get("patrol_amplitude_milli", 0))
			var period := maxi(1, int(enemy.get("patrol_period_ticks", 1)))
			enemy["y_milli"] = int(enemy.get("base_y_milli", enemy["y_milli"])) + int(round(sin(float(tick) * TAU / float(period)) * float(amplitude)))
		var x := int(enemy["x_milli"])
		var attack_x := int(enemy["attack_x_milli"])
		if x > attack_x:
			var movement := int(enemy["speed_milli_per_tick"]) * slow_permille / 1000
			if haste > 0:
				movement = movement * (100 + WAR_CRY_HASTE_PCT) / 100
			enemy["x_milli"] = maxi(attack_x, x - movement)
		else:
			if int(enemy["attack_cooldown"]) > 0:
				enemy["attack_cooldown"] = int(enemy["attack_cooldown"]) - 1
			else:
				enemy["attack_cooldown"] = int(enemy["attack_interval_ticks"])
				_damage_wall(int(enemy["attack_damage"]), "enemy", enemy["entity_id"], events)
				if wall_hp <= 0:
					break
		if int(enemy.get("special_interval_ticks", 0)) > 0 and enemy["tags"].has("boss"):
			# A charged echo runs alongside the regular cooldown. An
			# interrupt or a kill removes the pending attack with its owner.
			if int(enemy.get("aftershock_ticks", 0)) > 0:
				enemy["aftershock_ticks"] = int(enemy["aftershock_ticks"]) - 1
				if enemy["aftershock_ticks"] == 0:
					_cast_boss_special(enemy, events, true)
					if wall_hp <= 0:
						break
			enemy["special_counter"] = int(enemy["special_counter"]) + 1
			if int(enemy["special_counter"]) >= int(enemy["special_interval_ticks"]):
				enemy["special_counter"] = 0
				_cast_boss_special(enemy, events, false)
				if wall_hp <= 0:
					break
				if enemy["special"] == "war_cry" and enemy["boss_phase"] == 2:
					rally = true
	# Start after all movement so the buff lasts the same number of ticks
	# regardless of whether a minion spawned before or after the warlord.
	if rally and wall_hp > 0:
		for ally in enemies:
			if int(ally["hp"]) > 0 and not ally["tags"].has("boss"):
				ally["haste_ticks"] = WAR_CRY_HASTE_TICKS


func _check_boss_phase(enemy: Dictionary, events: Array[Dictionary]) -> void:
	if int(enemy["hp"]) > int(enemy["max_hp"]) / 2:
		return
	enemy["boss_phase"] = 2
	_emit(events, "boss_phase", {
		"entity_id": enemy["entity_id"], "enemy_id": enemy["enemy_id"], "boss_phase": 2,
		"special": enemy["special"], "x_milli": enemy["x_milli"], "y_milli": enemy["y_milli"]
	})


func _cast_boss_special(enemy: Dictionary, events: Array[Dictionary], aftershock: bool) -> void:
	var special := str(enemy["special"])
	var phase := int(enemy["boss_phase"])
	var damage := maxi(0, int(enemy.get("special_damage", 0)))
	var freeze_ticks := 0
	var haste_ticks := 0
	if special == "frost_nova":
		damage = 0
		freeze_ticks = maxi(1, int(enemy.get("special_freeze_ticks", 75)))
		if phase == 2:
			freeze_ticks += FROST_NOVA_EXTRA_TICKS
		# A tower's own reload may outlast the freeze. Only the ice timer
		# should be visible as frozen to the player.
		defense_freeze_ticks = maxi(defense_freeze_ticks, freeze_ticks)
		for defense_id in defense_cooldowns:
			defense_cooldowns[defense_id] = maxi(int(defense_cooldowns[defense_id]), freeze_ticks)
	else:
		if aftershock:
			damage /= 2
		_damage_wall(damage, "boss_special", enemy["entity_id"], events)
		if phase == 2 and wall_hp > 0 and not aftershock:
			if special == "war_cry":
				haste_ticks = WAR_CRY_HASTE_TICKS
			elif special == "storm_surge":
				enemy["aftershock_ticks"] = STORM_AFTERSHOCK_TICKS
	_emit(events, "boss_special", {
		"entity_id": enemy["entity_id"], "enemy_id": enemy["enemy_id"], "special": special,
		"boss_phase": phase, "x_milli": enemy["x_milli"], "y_milli": enemy["y_milli"],
		"amount": damage, "wall_hp": wall_hp, "freeze_ticks": freeze_ticks,
		"haste_ticks": haste_ticks, "aftershock": aftershock, "aftershock_ticks": enemy["aftershock_ticks"]
	})


func _update_projectiles(events: Array[Dictionary]) -> void:
	ProjectileSystem.update(self, events)


func _resolve_deaths(events: Array[Dictionary]) -> void:
	for index in range(enemies.size() - 1, -1, -1):
		var enemy: Dictionary = enemies[index]
		if int(enemy["hp"]) > 0:
			# Defense and bolt damage happen after the enemy turn. Publish
			# their phase transition in this frame, but never on a corpse.
			if int(enemy.get("boss_phase", 0)) == 1:
				_check_boss_phase(enemy, events)
			continue
		kills += 1
		var coins := int(enemy.get("reward_coins", 0)) + _kill_coin_bonus
		# Enemies in a wave share a handful of base rewards. Cache the
		# catalog's exact integer result, not a rounded multiplier.
		var base_xp := int(enemy.get("reward_xp", 0)) + _xp_bounty
		if not _kill_xp_by_base.has(base_xp):
			_kill_xp_by_base[base_xp] = AttackCatalog.reward_xp(config, profile_snapshot, base_xp)
		var xp := int(_kill_xp_by_base[base_xp])
		coins_earned += coins
		xp_earned += xp
		_emit(events, "death", {"entity_id": enemy["entity_id"], "enemy_id": enemy["enemy_id"], "boss": enemy["tags"].has("boss")})
		var reward_version := str(config.get("ruleset_version", "unknown"))
		_emit(events, "reward", {
			"source": "kill",
			"entity_id": enemy["entity_id"],
			"coins": coins,
			"xp": xp,
			"reward_version": reward_version,
			"idempotency_key": "%s:%s:kill:%d" % [run_id, reward_version, int(enemy["entity_id"])]
		})
		if enemy["tags"].has("boss"):
			_boss_rewarded = true
			bosses_slain += 1
		enemies.remove_at(index)


func _resolve_run_end(events: Array[Dictionary]) -> void:
	if status != STATUS_RUNNING:
		return
	if wall_hp <= 0:
		status = STATUS_DEFEAT
		active_spells.clear()
		fire_down = false
		_emit(events, "run_end", result())
		return
	if spawn_cursor >= spawn_queue.size() and enemies.is_empty():
		status = STATUS_VICTORY
		active_spells.clear()
		fire_down = false
		var result_data := result()
		var clear_coins := int(stage["clear_reward"]["coins"]) + _reward_bonus("coin_bounty")
		var clear_xp := AttackCatalog.reward_xp(config, profile_snapshot, int(stage["clear_reward"]["xp"]) + _reward_bonus("xp_bounty"))
		_emit(events, "reward", {
			"source": "stage_clear",
			"coins": clear_coins,
			"xp": clear_xp,
			"reward_version": str(config["ruleset_version"]),
			"idempotency_key": result_data["idempotency_key"]
		})
		_emit(events, "run_end", result_data)


func _apply_enemy_damage(enemy: Dictionary, raw_damage: int, source: String, events: Array[Dictionary]) -> void:
	if int(enemy["hp"]) <= 0:
		return
	var resistance_type: String = RESISTANCE_TYPES.get(source, "")
	var resistance := int(enemy.get("resistances", NO_RESISTANCES).get(resistance_type, 0)) if not resistance_type.is_empty() else 0
	resistance = clampi(resistance, 0, 1000)
	var elemental_damage := maxi(1, raw_damage * (1000 - resistance) / 1000)
	var damage := maxi(1, elemental_damage - int(enemy.get("armor", 0)))
	enemy["hp"] = maxi(0, int(enemy["hp"]) - damage)
	_emit(events, "damage", {"entity_id": enemy["entity_id"], "amount": damage, "source": source, "hp": enemy["hp"]})


func _update_defenses(events: Array[Dictionary]) -> void:
	DefenseSystem.update(self, events)


func _regenerate_mana(events: Array[Dictionary]) -> void:
	var player: Dictionary = config.get("player", {})
	var interval := maxi(1, int(player.get("mana_regen_interval_ticks", 15)))
	if tick % interval == 0 and mana < max_mana:
		mana = clampi(mana + int(player.get("mana_regen_amount", 1)) + _mana_regen_bonus, 0, max_mana)
		_emit(events, "status", {"status": "mana_regen", "mana": mana})


func _tick_cooldowns() -> void:
	if defense_freeze_ticks > 0:
		defense_freeze_ticks -= 1
	if fire_cooldown > 0:
		fire_cooldown -= 1
	for skill_id in skill_cooldowns:
		skill_cooldowns[skill_id] = maxi(0, int(skill_cooldowns[skill_id]) - 1)
	for defense_id in defense_cooldowns:
		defense_cooldowns[defense_id] = maxi(0, int(defense_cooldowns[defense_id]) - 1)


func _upgrade_level(upgrade_id: String) -> int:
	if defense_levels.has(upgrade_id):
		return int(defense_levels[upgrade_id])
	return ResearchCatalog.level(config, profile_snapshot, upgrade_id)


func _upgrade_effect_per_level(upgrade_id: String) -> int:
	var definition := _find_by_id(config.get("upgrades", []), upgrade_id)
	return int(definition.get("effect_per_level", 0))


# Honor chain helpers: profile_snapshot.honors maps honor id -> achieved level
# (0-3). Legacy bool saves were migrated to ints, but treat true as level 1 for
# extra safety. Bonus magnitudes come from the honor definitions in config.
func _honor_level(honor_id: String) -> int:
	var honors: Dictionary = profile_snapshot.get("honors", {})
	var value: Variant = honors.get(honor_id, 0)
	if value is bool:
		return 1 if bool(value) else 0
	return clampi(int(value), 0, 3)


func _honor_bonus_permille(bonus_type: String) -> int:
	for honor in config.get("honors", []):
		if honor is Dictionary and str(honor.get("bonus_type", "")) == bonus_type:
			return _honor_level(str(honor.get("id", ""))) * maxi(0, int(honor.get("bonus_per_level", 0))) * 10
	return 0


func _percent_boosted(value: int, bonus_type: String) -> int:
	return value * (1000 + _honor_bonus_permille(bonus_type)) / 1000


func _reward_bonus(upgrade_id: String) -> int:
	return ResearchCatalog.bonus(config, profile_snapshot, upgrade_id)


func _skill_radius(skill: Dictionary) -> int:
	var base_radius := int(skill.get("radius_milli", 0))
	var bonus_permille := _upgrade_level("spell_radius") * _upgrade_effect_per_level("spell_radius")
	return maxi(1, base_radius * (1000 + bonus_permille) / 1000)


func _effective_skill_cooldown(skill: Dictionary) -> int:
	return maxi(1, int(skill.get("cooldown_ticks", 1)) - _upgrade_level("cooldown_mastery") * _upgrade_effect_per_level("cooldown_mastery"))


func _skill_definitions() -> Dictionary:
	var definitions := {}
	for id in skill_loadout.values():
		definitions[str(id)] = SkillCatalog.effective(config, profile_snapshot, str(id))
	return definitions


func _damage_wall(raw_damage: int, source: String, entity_id: int, events: Array[Dictionary]) -> void:
	if wall_hp <= 0:
		return
	var actual_damage := maxi(0, raw_damage - _wall_armor)
	wall_hp = maxi(0, wall_hp - actual_damage)
	_emit(events, "wall_damage", {"entity_id": entity_id, "amount": actual_damage, "raw_amount": raw_damage, "source": source, "wall_hp": wall_hp})


func _resisted_ticks(enemy: Dictionary, base_ticks: int) -> int:
	var floor_permille := int(config.get("rules", {}).get("status_resistance_floor_permille", 950))
	var resistance := clampi(int(enemy.get("status_resistance_permille", 0)), 0, floor_permille)
	return maxi(1, base_ticks * (1000 - resistance) / 1000) if base_ticks > 0 else 0


# Takes ownership of a fresh payload. Callers must not pass live state or
# nested containers that can change after this event (e.g. spell impacts).
func _emit(events: Array[Dictionary], event_type: String, event: Dictionary) -> void:
	event["type"] = event_type
	event["tick"] = tick
	event["sequence"] = _event_sequence
	_event_sequence += 1
	events.append(event)


func _sort_events(events: Array[Dictionary]) -> void:
	if events.size() < 2:
		return
	# Each step starts an empty list. Only _emit appends to it, so the
	# original index is also the sequence within every priority group.
	_event_keys.resize(events.size())
	var previous := -1
	var ordered := true
	for i in events.size():
		var rank := int(EVENT_ORDER.get(events[i]["type"], 999))
		_event_keys[i] = (rank << 32) | i
		if rank < previous:
			ordered = false
		previous = rank
	if ordered:
		return
	_event_keys.sort()
	var original := events.duplicate()
	for i in events.size():
		events[i] = original[_event_keys[i] & 0xffffffff]


static func _find_by_id(items: Array, item_id: String) -> Dictionary:
	for value in items:
		if value is Dictionary and str(value.get("id", "")) == item_id:
			return value.duplicate(true)
	return {}


static func _square(value: int) -> int:
	return value * value


static func _distance_squared(ax: int, ay: int, bx: int, by: int) -> int:
	var dx := ax - bx
	var dy := ay - by
	return dx * dx + dy * dy
