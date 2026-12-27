class_name DefenderDefenseSystem
extends RefCounted

const ResearchCatalog = preload("res://src/core/rules/research_catalog.gd")
const SkillSystem = preload("res://src/core/combat/skill_system.gd")
const DEFENSE_ORDER := ["lava_moat", "magic_tower"]
const NO_DEFENSES := {}

# Lava Moat and Magic Tower updates, extracted from RunModel (architecture
# §6.1 DefenseSystem).  Functions receive the RunModel facade as `model`;
# code is behaviour-preserving.

static func update(model, events: Array[Dictionary]) -> void:
	var enemies: Array[Dictionary] = model.enemies
	if enemies.is_empty():
		return
	var defenses: Dictionary = model.config.get("defenses", NO_DEFENSES)
	for defense_id in DEFENSE_ORDER:
		var level: int = model._upgrade_level(defense_id)
		if level <= 0:
			continue
		var definition: Dictionary = defenses.get(defense_id, NO_DEFENSES)
		if definition.is_empty() or int(model.defense_cooldowns.get(defense_id, 0)) > 0:
			continue
		var target_enemies: Array[Dictionary] = []
		var range_milli := int(definition.get("range_milli", 0))
		var castle_x := int(model.config["world"].get("castle_x_milli", 0))
		var area_attack: bool = defense_id == "lava_moat"
		for enemy in enemies:
			if int(enemy.get("hp", 0)) <= 0:
				continue
			if absi(int(enemy.get("x_milli", 0)) - castle_x) > range_milli:
				continue
			# The tower needs only the first target in the moat's ordering.
			if area_attack or target_enemies.is_empty():
				target_enemies.append(enemy)
			elif _target_before(enemy, target_enemies[0]):
				target_enemies[0] = enemy
		if target_enemies.is_empty():
			continue
		var damage := ResearchCatalog.add_scaled(int(definition.get("damage", 0)), int(definition.get("damage_per_level", 0)), maxi(0, level - 1))
		if area_attack:
			target_enemies.sort_custom(_target_before)
			for enemy in target_enemies:
				model._apply_enemy_damage(enemy, damage, "lava_moat", events)
				SkillSystem.apply_burn(enemy, definition, int(definition["burn_duration_ticks"]))
		else:
			model._apply_enemy_damage(target_enemies[0], damage, "magic_tower", events)
		model._emit(events, "defense_attack", {"defense_id": defense_id, "level": level, "target_count": target_enemies.size(), "x_milli": int(target_enemies[0]["x_milli"]), "y_milli": int(target_enemies[0]["y_milli"])})
		model.defense_cooldowns[defense_id] = maxi(1, int(definition.get("interval_ticks", 30)))


static func _target_before(a: Dictionary, b: Dictionary) -> bool:
	if int(a["x_milli"]) == int(b["x_milli"]):
		return int(a["entity_id"]) < int(b["entity_id"])
	return int(a["x_milli"]) < int(b["x_milli"])
