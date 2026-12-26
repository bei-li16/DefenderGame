extends SceneTree
## Same-seed combat comparisons from actual first clears, without debug income,
## save writes, or modifying any combat stat. --full continues the route to 100.
const Stages = preload("res://src/core/rules/stage_catalog.gd")
const Skills = preload("res://src/core/rules/skill_catalog.gd")
const Research = preload("res://src/core/rules/research_catalog.gd")
const UpgradeService = preload("res://src/application/upgrade_service.gd")
const HonorService = preload("res://src/application/honor_service.gd")
const BOWS := ["basic_bow", "power_bow", "hurricane_bow", "phantom_bow"]
const OPENING := {
	"agility": 4, "strength": 4, "unlock_power_bow": 1, "wall_armor": 1, "wall_repair": 1,
	"mana_capacity": 1, "mana_regen": 3, "fire_mastery": 3, "ice_mastery": 3, "lightning_mastery": 3,
}
const MIDDLE := {
	"unlock_hurricane_bow": 1, "unlock_phantom_bow": 1, "agility": 5, "strength": 6,
	"power_shot": 3, "fatal_blow": 3, "poisoned_arrow": 2, "multiple_arrows": 2,
	"meteor": 3, "armageddon": 1, "frost_nova": 3, "ice_age": 1, "thunder_storm": 3, "ragnarok": 1,
}
const LATE := {
	"agility": 6, "strength": 10, "multiple_arrows": 6, "fatal_blow": 5, "poisoned_arrow": 4,
	"mana_capacity": 6, "mana_regen": 6, "spell_radius": 5, "cooldown_mastery": 6,
	"magic_tower": 3, "lava_moat": 3, "wall_repair": 5, "wall_armor": 5,
}

# Meter the actual HP delta (including armor & resistances), not raw tooltips.
class Meter extends DefenderRunModel:
	var effective := 0
	var overkill := 0
	var magic := 0
	var defense := 0
	var hard := 0
	var slow := 0
	var boss_hard := 0
	var boss_alive := 0
	var knockback := 0

	func _apply_enemy_damage(enemy: Dictionary, raw_damage: int, source: String, events: Array[Dictionary]) -> void:
		var before := int(enemy["hp"])
		super(enemy, raw_damage, source, events)
		var dealt := before - int(enemy["hp"])
		if dealt > 0:
			effective += dealt
			overkill += int(events[-1]["amount"]) - dealt
			if source in ["fire", "ice", "lightning", "burn"]:
				magic += dealt
			if source in ["lava_moat", "magic_tower"]:
				defense += dealt

	func _update_enemies(events: Array[Dictionary]) -> void:
		for enemy in enemies:
			if int(enemy["hp"]) <= 0:
				continue
			var stunned := int(enemy["stun_ticks"]) > 0
			hard += int(stunned)
			slow += int(not stunned and int(enemy["slow_ticks"]) > 0)
			if enemy["tags"].has("boss"):
				boss_alive += 1
				boss_hard += int(stunned)
		super(events)

	func _update_projectiles(events: Array[Dictionary]) -> void:
		var xs: Array[int] = []
		for enemy in enemies:
			xs.append(enemy["x_milli"])
		super(events)
		for i in enemies.size():
			if int(enemies[i]["hp"]) > 0:
				knockback += int(enemies[i]["x_milli"]) - xs[i]

var rules: Dictionary
var service := UpgradeService.new()
var honors := HonorService.new()
var failures: Array[String] = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var app := root.get_node("GameApp")
	app.set_process(false)
	rules = app.get("content").rules
	var player: Dictionary = app.call("_default_profile")
	print("[GROWTH] sample,stage,bow,skill,status,seconds,hp_lost,hp_left,effective,overkill,spell_and_burn,defense_direct,hard_s,slow_s,push_px,boss_hard_pct,mp,coins,strength_price,runs_from_zero,runs_with_wallet")
	var last := 100 if OS.get_cmdline_user_args().has("--full") else 31
	for stage in range(1, last + 1):
		if stage > 1:
			player = _buy(player, OPENING)
		if stage > 10:
			player = _buy(player, MIDDLE)
		if stage > 20:
			player = _buy(player, LATE)
		if stage > 31:
			player = _buy(player, {"multiple_arrows": 9, "fatal_blow": 9, "strength": 20, "forge_hurricane_bow": 10, "wall_repair": 10})
		if stage in [1, 10, 20, 30, 31, 100]:
			print("[BUDGET] stage=%d gold=%d crystals=%d unspent=%d/%d" % [
				stage, int(player.stats.coins_spent) + int(player.coins), int(player.stats.crystals_earned), player.coins, player.crystals])
		if stage == 20:
			_compare(player)
		if stage == 30:
			for bow in BOWS:
				_fight("late", player, stage, bow)
		if stage == 100:
			var forged := _buy(player, {"forge_power_bow": 10, "forge_phantom_bow": 10})
			for bow in BOWS:
				_fight("endless", forged, stage, bow)
		var bow_id: String = "hurricane_bow" if stage > 31 else player.unlocked_weapons.back()
		var result := _fight("route", player, stage, bow_id, "glacial_spike", stage in [1, 5, 10, 15, 20, 25, 30, 31, 50, 100])
		if result.status != "victory" or bool(result.boss_slain) != (stage % 10 == 0):
			failures.append("first-clear route stopped at %d" % stage)
			break
		player = service.apply_run_reward(player, result).profile
		player = honors.apply_result(player, result, rules).profile
		player.best_results[result.stage_id] = {"status": result.status}
		player.highest_unlocked_stage = stage + 1
	for failure in failures:
		push_error("[GROWTH] " + failure)
	print("[GROWTH] failures=%d" % failures.size())
	quit(0 if failures.is_empty() else 1)


func _buy(original: Dictionary, plan: Dictionary, gold_limit := -1) -> Dictionary:
	var player := original.duplicate(true)
	for id in plan:
		while int(player.upgrades[id]) < int(plan[id]):
			var paid := service.purchase(player, rules, id)
			if not paid.ok:
				if not str(paid.error_code).begins_with("insufficient_") and paid.error_code != "missing_prerequisite":
					failures.append("purchase %s failed: %s" % [id, paid.error_code])
				break
			if gold_limit >= 0 and int(original.coins) - int(paid.profile.coins) > gold_limit:
				break
			player = paid.profile
			player.stats[paid.currency + "_spent"] += int(paid.price)
			if id.begins_with("unlock_"):
				player.unlocked_weapons.append(id.trim_prefix("unlock_"))
	return player


func _compare(player: Dictionary) -> void:
	# Every branch inherits the same wallet and first-clear history. Unspent
	# funds remain in the account; no refunds or respecs are required.
	for bow in BOWS:
		_fight("mid", player, 20, bow)
	for skill in rules.skills:
		_fight("spell", player, 20, "basic_bow", skill.id)
	# Same 1.5 s on / 1.5 s off firing cycle to allow enemies into moat range.
	_fight("control", player, 20, "basic_bow", "", true, true)
	for id in ["wall_armor", "wall_repair", "lava_moat", "magic_tower"]:
		var invested := _buy(player, {id: 10}, 2400)
		print("[INVEST] %s level=%d cost=%d" % [id, invested.upgrades[id], player.coins - invested.coins])
		_fight(id, invested, 20, "basic_bow", "", true, true)
	_fight("agility6", _buy(player, {"agility": 6}), 20, "phantom_bow")


func _fight(label: String, source: Dictionary, number: int, bow: String, skill_id := "", report := true, intermittent := false) -> Dictionary:
	var player := source.duplicate(true)
	player.current_weapon_id = bow
	var spell := Skills.find(rules, skill_id)
	if not spell.is_empty():
		player.equipped_skills[spell.element] = skill_id
	var model := Meter.new()
	var setup := model.setup(rules, Stages.id_for(number), 7000 + number, player)
	if not setup.ok or model.weapon_id != bow or (not spell.is_empty() and not model.skill_loadout.values().has(skill_id)):
		failures.append("unavailable loadout %s/%s on %d" % [bow, skill_id, number])
	var mana := 0
	for t in range(18000):
		var commands := []
		if t == 0 or (intermittent and t % 90 == 0):
			commands.append({"type": "fire_started"})
		elif intermittent and t % 90 == 45:
			commands.append({"type": "fire_stopped"})
		var nearest: Dictionary = {}
		for enemy in model.enemies:
			if nearest.is_empty() or int(enemy.x_milli) < int(nearest.x_milli):
				nearest = enemy
		if not nearest.is_empty():
			commands.append({"type": "aim", "x_milli": nearest.x_milli, "y_milli": nearest.y_milli})
			if not spell.is_empty() and model.mana >= int(spell.mana_cost) and int(model.skill_cooldowns.get(skill_id, 0)) == 0:
				commands.append({"type": "select_skill", "skill_id": skill_id})
				commands.append({"type": "cast_skill", "skill_id": skill_id, "x_milli": nearest.x_milli, "y_milli": nearest.y_milli})
		for event in model.step(commands):
			if event.type == "skill_cast":
				mana += int(event.mana_cost)
		if model.status != "running":
			break
	var result := model.result()
	if result.status == "running" or model.effective <= 0 or (not spell.is_empty() and mana == 0):
		failures.append("no settlement/damage/cast in %s %d" % [label, number])
	if report:
		var price := Research.price_for_level(Research.find(rules, "strength"), player.upgrades.strength)
		var hz := float(rules.simulation_tick_rate)
		var coins := int(result.coins)
		print("[GROWTH] %s,%d,%s,%s,%s,%.2f,%d,%d,%d,%d,%d,%d,%.2f,%.2f,%.1f,%.1f,%d,%d,%d,%d,%d" % [
			label, number, bow, skill_id, result.status, model.tick / hz,
			model.wall_max_hp - model.wall_hp, model.wall_hp, model.effective, model.overkill,
			model.magic, model.defense, model.hard / hz, model.slow / hz, model.knockback / 1000.0,
			100.0 * model.boss_hard / maxi(1, model.boss_alive), mana, coins, price,
			ceili(float(price) / coins) if coins else -1, ceili(float(maxi(0, price - player.coins)) / coins) if coins else -1])
	return result
