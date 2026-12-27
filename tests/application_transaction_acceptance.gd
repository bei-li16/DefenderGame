extends SceneTree

const FailingSaveService = preload("res://tests/support/failing_save_service.gd")

var failures: Array[String] = []
var passes: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var app := root.get_node_or_null("GameApp")
	if app == null:
		push_error("GameApp autoload is unavailable")
		quit(1)
		return
	var original_profile: Dictionary = app.get("profile").duplicate(true)
	var original_settings: Dictionary = app.get("settings").duplicate(true)
	var original_save_service: Variant = app.get("save_service")
	var test_profile := original_profile.duplicate(true)
	test_profile["coins"] = 500
	test_profile["xp"] = 0
	test_profile["highest_unlocked_stage"] = 1
	test_profile["upgrades"] = {"strength": 0, "agility": 0, "fire_mastery": 0, "ice_mastery": 0, "lightning_mastery": 0}
	test_profile["best_results"] = {}
	test_profile["reward_ledger"] = []
	test_profile["tutorial_complete"] = false
	app.set("profile", test_profile)
	app.set("save_service", FailingSaveService.new())

	var before_adjustment := test_profile.duplicate(true)
	var adjustment: Dictionary = app.call("update_balances", 777, 88)
	_expect(not bool(adjustment.get("ok", false)) and app.get("profile") == before_adjustment, "failed admin adjustment preserves both balances and lifetime stats")

	var purchase: Dictionary = app.call("purchase_upgrade", "strength")
	_expect(not bool(purchase.get("ok", false)) and int(app.get("profile")["coins"]) == 500 and int(app.get("profile")["upgrades"]["strength"]) == 0, "failed upgrade persistence leaves the in-memory profile unchanged")

	var run := {
		"run_id": "transaction-test-run",
		"reward_version": "transaction-v1",
		"stage_id": "stage_001",
		"stage_number": 1,
		"status": "victory",
		"kills": 2,
		"wall_percent": 0,
		"tick": 100,
		"coins": 50,
		"xp": 10
	}
	app.set("_playtime_buffer", 12.5)
	var settlement: Dictionary = app.call("settle_run", run)
	_expect(not bool(settlement.get("ok", false)) and app.get("profile") == before_adjustment, "failed settlement persistence does not commit rewards, best results or the idempotency key")
	_expect(float(app.get("_playtime_buffer")) == 12.5, "failed settlement keeps all pending playtime for retry")

	var settings_before: Dictionary = app.get("settings").duplicate(true)
	var scale_before := root.content_scale_factor
	var setting_result: Dictionary = app.call("update_setting", "ui_scale", 1.25 if not is_equal_approx(scale_before, 1.25) else 0.85)
	_expect(not bool(setting_result.get("ok", false)) and app.get("settings") == settings_before and is_equal_approx(root.content_scale_factor, scale_before), "failed setting persistence rolls back memory and the applied UI scale")

	var tutorial_result: Dictionary = app.call("complete_tutorial")
	_expect(not bool(tutorial_result.get("ok", false)) and not bool(app.get("profile")["tutorial_complete"]), "failed tutorial persistence keeps the tutorial incomplete")

	app.set("save_service", original_save_service)
	_test_first_clear(app, run)
	app.set("profile", original_profile)
	app.set("settings", original_settings)
	app.call("_apply_settings")
	if app.get("audio") != null:
		app.get("audio").stop_all()
	for failure in failures:
		push_error("[TRANSACTION FAIL] " + failure)
	print("[TRANSACTION] %d passed, %d failed" % [passes, failures.size()])
	quit(failures.size())


func _test_first_clear(app: Node, run: Dictionary) -> void:
	# The stage-1 clear earns three crystals and crosses the first mage tier.
	app.get("profile")["stats"]["crystals_earned"] = 27
	var defeat := run.duplicate()
	defeat.merge({"run_id": "loss", "status": "defeat"}, true)
	var loss: Dictionary = app.call("settle_run", defeat)
	_expect(bool(loss.get("ok", false)) and int(loss.get("crystals_awarded", -1)) == 0, "losing at 0% grants no crystals")
	_expect(int(app.get("profile")["stats"]["playtime_seconds"]) == 12 and float(app.get("_playtime_buffer")) == 0.5, "successful settlement commits only pending whole seconds")
	var victory: Dictionary = app.call("settle_run", run)
	_expect(bool(victory.get("ok", false)) and int(victory.get("crystals_awarded", 0)) == 3 and app.get("profile")["best_results"]["stage_001"]["status"] == "victory", "a first win rounded to 0% replaces a tied defeat and pays once after retry")
	_expect(victory.get("new_honors", []) == ["great_mage:1"] and int(victory.get("honor_coins", 0)) == 150 and int(victory.get("honor_xp", 0)) == 50, "the same first-clear settlement awards Great Mage immediately")
	var paid_coins := int(app.get("profile")["coins"])
	var paid_xp := int(app.get("profile")["xp"])
	app.call("initialize")
	var reloaded: Dictionary = app.get("profile").duplicate(true)
	_expect(bool(app.get("initialized_ok")) and int(reloaded["crystals"]) == 3 and int(reloaded["stats"]["crystals_earned"]) == 30, "first-clear crystals and lifetime income survive reload")
	_expect(int(reloaded["coins"]) == paid_coins and int(reloaded["xp"]) == paid_xp and reloaded["honor_reward_ledger"].count("great_mage:1") == 1, "reload preserves the paid mage tier without a second payout")
	app.set("_playtime_buffer", 4.5)
	var duplicate: Dictionary = app.call("settle_run", run)
	_expect(bool(duplicate.get("duplicate", false)) and app.get("profile") == reloaded and float(app.get("_playtime_buffer")) == 4.5, "resubmitting the same run after reload cannot pay or change any statistic")
	defeat.merge({"run_id": "loss-after-clear", "wall_percent": 50}, true)
	var later_loss: Dictionary = app.call("settle_run", defeat)
	_expect(bool(later_loss.get("ok", false)) and app.get("profile")["best_results"] == reloaded["best_results"], "a higher wall percentage on a loss cannot erase a first clear")
	var repeat := run.duplicate()
	repeat.merge({"run_id": "improved-clear", "wall_percent": 40}, true)
	var improved: Dictionary = app.call("settle_run", repeat)
	_expect(bool(improved.get("ok", false)) and int(improved.get("crystals_awarded", -1)) == 0 and int(app.get("profile")["crystals"]) == 3 and int(app.get("profile")["best_results"]["stage_001"]["wall_percent"]) == 40, "a better repeat victory updates the record without repaying crystals")
	_expect(improved.get("new_honors", []).is_empty() and int(improved.get("honor_coins", -1)) == 0 and int(improved.get("honor_xp", -1)) == 0, "a distinct later victory cannot pay the mage tier twice")


func _expect(condition: bool, description: String) -> void:
	if condition:
		passes += 1
		print("[TRANSACTION PASS] " + description)
	else:
		failures.append(description)
