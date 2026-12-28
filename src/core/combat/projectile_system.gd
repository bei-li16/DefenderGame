class_name DefenderProjectileSystem
extends RefCounted

# Swept collision. Split horizontal bands into cells for crowded volleys.
# The index only lives for this step. All narrow tests read live positions.

const COLLISION_BAND_HEIGHT_MILLI := 120000
const CELL_SHIFT := 18 # 262144 milli-units, about four typical arrow steps.
const GRID_MIN_ENEMIES := 32
const GRID_MIN_PROJECTILES := 12
const NO_HIT := {}
const NO_TARGETS := []


static func update(model, events: Array[Dictionary]) -> void:
	var projectiles: Array[Dictionary] = model.projectiles
	if projectiles.is_empty():
		return
	var right := int(model.config["world"]["width_milli"]) + 100000
	var bottom := int(model.config["world"]["height_milli"]) + 100000
	# The whole volley often travels in empty space before reaching a wave.
	# Collect the outer edges while indexing Y so these sweeps can skip all
	# band lookups. Bounds only expand within this step, including knockback.
	var enemy_bands := {}
	var leftmost := right
	var rightmost := -100000
	var enemies: Array[Dictionary] = model.enemies
	var grid := enemies.size() >= GRID_MIN_ENEMIES and projectiles.size() >= GRID_MIN_PROJECTILES
	for enemy in enemies:
		if int(enemy["hp"]) <= 0:
			continue
		var enemy_radius := int(enemy["collision_radius_milli"])
		var enemy_x := int(enemy["x_milli"])
		var enemy_y := int(enemy["y_milli"])
		leftmost = mini(leftmost, enemy_x - enemy_radius)
		rightmost = maxi(rightmost, enemy_x + enemy_radius)
		if grid:
			_index_target(enemy_bands, enemy, enemy_x, enemy_y, enemy_radius)
		else:
			for band in range(band_index(enemy_y - enemy_radius), band_index(enemy_y + enemy_radius) + 1):
				if not enemy_bands.has(band):
					enemy_bands[band] = []
				enemy_bands[band].append(enemy)
	for projectile_index in range(projectiles.size() - 1, -1, -1):
		var projectile := projectiles[projectile_index]
		var previous_x := int(projectile["x_milli"])
		var previous_y := int(projectile["y_milli"])
		var x := previous_x + int(projectile["vx_milli"])
		var y := previous_y + int(projectile["vy_milli"])
		projectile["x_milli"] = x
		projectile["y_milli"] = y
		var age := int(projectile["age_ticks"]) + 1
		projectile["age_ticks"] = age
		var expired := age > 90 or x < -100000 or x > right or y < -100000 or y > bottom
		var radius := int(projectile["collision_radius_milli"])
		# Search the same sweep again only after a piercing hit. A fast bolt
		# may completely cross several targets between two physics ticks.
		while maxi(previous_x, x) + radius >= leftmost and mini(previous_x, x) - radius <= rightmost and not enemy_bands.is_empty():
			var hit := first_hit(enemy_bands, previous_x, previous_y, x, y, radius, projectile.get("hit_entity_ids", NO_TARGETS), grid)
			if hit.is_empty():
				break
			_apply_hit(model, hit, projectile, events)
			if projectile["power"]:
				var moved: Dictionary = hit.enemy
				var moved_x := int(moved["x_milli"])
				var moved_radius := int(moved["collision_radius_milli"])
				leftmost = mini(leftmost, moved_x - moved_radius)
				rightmost = maxi(rightmost, moved_x + moved_radius)
				if grid:
					# A later shot this tick may only cross the new cell. Old
					# entries are harmless because first_hit checks live X.
					_index_target(enemy_bands, moved, moved_x, int(moved["y_milli"]), moved_radius, true)
			var remaining := int(projectile.get("pierce_remaining", 0))
			if remaining <= 0:
				expired = true
				break
			projectile["pierce_remaining"] = remaining - 1
			if not projectile.has("hit_entity_ids"):
				projectile["hit_entity_ids"] = []
			projectile["hit_entity_ids"].append(int(hit.enemy.entity_id))
		if expired:
			projectiles.remove_at(projectile_index)


static func _apply_hit(model, hit: Dictionary, projectile: Dictionary, events: Array[Dictionary]) -> void:
	var enemy: Dictionary = hit.enemy
	var weapon_id := str(projectile.get("weapon_id", model.weapon_id))
	var damage := int(projectile["damage"])
	# Fatal damage is fixed at launch. Conditional traits modify this direct
	# hit only, leaving poison, other arrows and the target's armor unchanged.
	match weapon_id:
		"power_bow":
			# The normal damage path subtracts all armor. Offset only the
			# ignored part so the common min-damage/kill handling still runs.
			damage += int(enemy.get("armor", 0)) * int(projectile.get("armor_ignore_pct", 0)) / 100
		"hurricane_bow":
			if enemy["tags"].has("flying"):
				damage += damage * int(projectile.get("flying_bonus_pct", 0)) / 100
		"phantom_bow":
			var prior := mini(2, projectile.get("hit_entity_ids", NO_TARGETS).size())
			damage += damage * prior * int(projectile.get("pierce_bonus_pct", 0)) / 100
	model._emit(events, "hit", {
		"projectile_id": projectile["entity_id"], "entity_id": enemy["entity_id"],
		"x_milli": hit.x_milli, "y_milli": hit.y_milli,
		"vx_milli": projectile["vx_milli"], "vy_milli": projectile["vy_milli"], "weapon_id": weapon_id,
		"fatal": projectile["fatal"], "power": projectile["power"]
	})
	model._apply_enemy_damage(enemy, damage, "arrow", events)
	if weapon_id == "basic_bow" and int(projectile.get("boss_mana", 0)) > 0 and enemy["tags"].has("boss"):
		_restore_volley_mana(model, enemy, projectile, events)
	apply_poison(model, enemy, projectile, events)
	if bool(projectile["power"]):
		var resistance := clampi(int(enemy.get("knockback_resistance_permille", 0)), 0, 1000)
		var knockback := int(projectile.get("knockback_milli", 0)) * (1000 - resistance) / 1000
		enemy["x_milli"] = clampi(
			int(enemy["x_milli"]) + knockback,
			int(enemy["attack_x_milli"]),
			int(model.config["world"]["enemy_spawn_x_milli"])
		)


static func _restore_volley_mana(model, enemy: Dictionary, projectile: Dictionary, events: Array[Dictionary]) -> void:
	# Consume this volley's single chance, even at full mana. Keeping the
	# marker on live bolts bounds its lifetime and allows overlapping volleys.
	var gain := mini(int(projectile["boss_mana"]), int(model.max_mana) - int(model.mana))
	var volley_id := int(projectile["volley_id"])
	for bolt in model.projectiles:
		if bolt.get("volley_id", -1) == volley_id:
			bolt["boss_mana"] = 0
	if gain > 0:
		model.mana += gain
		model._emit(events, "status", {
			"status": "boss_mana", "mana": model.mana, "amount": gain,
			"entity_id": enemy["entity_id"], "projectile_id": projectile["entity_id"]
		})


static func apply_poison(model, enemy: Dictionary, projectile: Dictionary, events: Array[Dictionary]) -> void:
	var damage := int(projectile.get("poison_damage", 0))
	if damage <= 0 or int(enemy["hp"]) <= 0:
		return
	var duration: int = model._resisted_ticks(enemy, int(projectile.get("poison_duration_ticks", 0)))
	if duration <= 0:
		return
	var active := int(enemy.get("poison_ticks", 0)) > 0
	# One poison per target. Refresh duration and keep the strongest active
	# damage without resetting its tick timer (rapid fire cannot starve DoT).
	enemy["poison_ticks"] = maxi(int(enemy.get("poison_ticks", 0)), duration)
	enemy["poison_damage"] = maxi(int(enemy.get("poison_damage", 0)), damage) if active else damage
	if not active:
		enemy["poison_interval_ticks"] = maxi(1, int(projectile.get("poison_interval_ticks", 1)))
		enemy["poison_counter"] = enemy["poison_interval_ticks"]
		model._emit(events, "status", {"status": "poison", "entity_id": enemy["entity_id"], "duration_ticks": duration})


static func _index_target(bands: Dictionary, enemy: Dictionary, x: int, y: int, radius: int, moved: bool = false) -> void:
	var first := (x - radius) >> CELL_SHIFT
	var last := (x + radius) >> CELL_SHIFT
	for band in range(band_index(y - radius), band_index(y + radius) + 1):
		for column in range(first, last + 1):
			var cell := Vector2i(column, band)
			if not bands.has(cell):
				bands[cell] = []
			if not moved or not bands[cell].has(enemy):
				bands[cell].append(enemy)


static func first_hit(bands: Dictionary, ax: int, ay: int, bx: int, by: int, radius: int, hit_ids: Array, grid: bool = false) -> Dictionary:
	var nearest: Dictionary = NO_HIT
	var best_t := 2.0
	var top := mini(ay, by) - radius
	var bottom := maxi(ay, by) + radius
	var minimum_band := band_index(top)
	var maximum_band := band_index(bottom)
	var left := mini(ax, bx)
	var right := maxi(ax, bx)
	var first := (left - radius) >> CELL_SHIFT if grid else 0
	var last := (right + radius) >> CELL_SHIFT if grid else 0
	for band in range(minimum_band, maximum_band + 1):
		for column in range(first, last + 1):
			var candidates: Array = bands.get(Vector2i(column, band) if grid else band, NO_TARGETS)
			for enemy: Dictionary in candidates:
				var x := int(enemy["x_milli"])
				var enemy_radius := int(enemy["collision_radius_milli"])
				var combined := enemy_radius + radius
				if x + combined < left or x - combined > right:
					continue
				var y := int(enemy["y_milli"])
				if y + enemy_radius < top or y - enemy_radius > bottom:
					continue
				# Test a large target once, in its first overlapping cell.
				if band != minimum_band and y - enemy_radius < band * COLLISION_BAND_HEIGHT_MILLI:
					continue
				if column != first and x - enemy_radius < (column << CELL_SHIFT):
					continue
				if int(enemy["hp"]) <= 0 or hit_ids.has(int(enemy["entity_id"])):
					continue
				var t := segment_hit_t(ax, ay, bx, by, x, y, combined)
				if t >= 0.0 and (t < best_t or (t == best_t and int(enemy["entity_id"]) < int(nearest["entity_id"]))):
					nearest = enemy
					best_t = t
	if nearest.is_empty():
		return NO_HIT
	return {
		"enemy": nearest,
		"x_milli": roundi(ax + (bx - ax) * best_t),
		"y_milli": roundi(ay + (by - ay) * best_t)
	}


static func band_index(y_milli: int) -> int:
	return int(floor(float(y_milli) / float(COLLISION_BAND_HEIGHT_MILLI)))


static func segment_hit_t(ax: int, ay: int, bx: int, by: int, px: int, py: int, radius: int) -> float:
	# Time of first contact with the expanded circle, not closest approach
	# to its centre. Large bosses can intercept a shot before a nearer centre.
	var ox := float(px - ax)
	var oy := float(py - ay)
	var outside := ox * ox + oy * oy - float(radius) * radius
	if outside <= 0.0:
		return 0.0
	var dx := float(bx - ax)
	var dy := float(by - ay)
	var projection := ox * dx + oy * dy
	if projection <= 0.0:
		return -1.0
	var length_squared := dx * dx + dy * dy
	var discriminant := projection * projection - length_squared * outside
	if discriminant < 0.0:
		return -1.0
	var t := outside / (projection + sqrt(discriminant))
	return t if t <= 1.0 else -1.0
