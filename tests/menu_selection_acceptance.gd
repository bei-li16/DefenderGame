extends SceneTree

const SaveService = preload("res://src/application/save_service.gd")
const Attack = preload("res://src/core/rules/attack_catalog.gd")
const ResearchText = preload("res://src/presentation/research_text.gd")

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
	var original_save_service: Variant = app.get("save_service")
	var test_directory := "user://menu-selection-acceptance-test"
	var absolute_directory := ProjectSettings.globalize_path(test_directory)
	_delete_test_directory(absolute_directory)
	app.set("save_service", SaveService.new(test_directory))
	var test_profile := original_profile.duplicate(true)
	test_profile["tutorial_complete"] = true
	var upgrades: Dictionary = test_profile.get("upgrades", {}).duplicate(true)
	upgrades["coin_bounty"] = 0
	upgrades["xp_bounty"] = 4
	test_profile["upgrades"] = upgrades
	test_profile["coins"] = 100000
	app.set("profile", test_profile)

	var menu := (load("res://scenes/main_menu.tscn") as PackedScene).instantiate()
	root.add_child(menu)
	await process_frame
	await process_frame

	menu.call("_show_research_page", "utility")
	await process_frame
	var tree := _research_tree(menu)
	_expect(tree != null, "research page builds a research tree")
	_expect(tree != null and str(tree.call("selected")) == "coin_bounty", "a freshly opened research page selects its first node")

	var purchase_button := _purchase_button(menu)
	_expect(purchase_button != null and not purchase_button.disabled, "the selected node offers an affordable purchase button")
	if tree != null:
		tree.call("select", "xp_bounty")
		await process_frame
	purchase_button = _purchase_button(menu)
	if purchase_button != null:
		purchase_button.emit_signal("pressed")
	await process_frame

	var rebuilt_tree := _research_tree(menu)
	_expect(rebuilt_tree != null and rebuilt_tree != tree, "purchasing rebuilds the research page")
	_expect(rebuilt_tree != null and str(rebuilt_tree.call("selected")) == "xp_bounty", "selection survives the purchase rebuild")
	var updated_upgrades: Dictionary = app.get("profile").get("upgrades", {})
	_expect(int(updated_upgrades.get("xp_bounty", 0)) == 5, "the purchase itself landed on the selected node")

	menu.call("_show_research_page", "magic")
	await process_frame
	var magic_tree := _research_tree(menu)
	_expect(magic_tree != null and str(magic_tree.call("selected")) == "mana_capacity", "switching pages restarts selection at the Mana Research root")

	await _check_research_navigation(menu, app)
	menu.call("_show_settings")
	await process_frame
	var password_edit := menu.find_child("AdminPassword", true, false) as LineEdit
	var unlock_button := menu.find_child("AdminUnlock", true, false) as Button
	var admin_panel := menu.find_child("AdminPanel", true, false)
	_expect(password_edit != null and unlock_button != null and admin_panel != null and not admin_panel.visible, "settings page shows a locked admin console")
	password_edit.text = "wrong"
	unlock_button.pressed.emit()
	await process_frame
	_expect(not admin_panel.visible, "a wrong password keeps the admin panel hidden")
	password_edit.text = "root"
	unlock_button.pressed.emit()
	await process_frame
	_expect(admin_panel.visible, "the root password unlocks the admin panel")
	var coins_edit := menu.find_child("AdminCoins", true, false) as SpinBox
	var crystals_edit := menu.find_child("AdminCrystals", true, false) as SpinBox
	var apply_button := menu.find_child("AdminApply", true, false) as Button
	coins_edit.value = 4321
	crystals_edit.value = 87
	apply_button.pressed.emit()
	await process_frame
	_expect(int(app.get("profile").get("coins", 0)) == 4321 and int(app.get("profile").get("crystals", 0)) == 87, "applying the admin panel updates both balances")
	var persisted: Dictionary = app.get("save_service").load_profile_slot(app.get("active_save_slot"), {})
	_expect(int(persisted.get("payload", {}).get("coins", 0)) == 4321 and int(persisted.get("payload", {}).get("crystals", 0)) == 87, "admin balance changes survive save reload")

	root.remove_child(menu)
	menu.free()
	app.set("profile", original_profile)
	app.set("save_service", original_save_service)
	_delete_test_directory(absolute_directory)
	if app.get("audio") != null:
		app.get("audio").stop_all()
	for failure in failures:
		push_error("[MENUSEL FAIL] " + failure)
	print("[MENUSEL] %d passed, %d failed" % [passes, failures.size()])
	quit(failures.size())


func _check_research_navigation(menu: Node, app: Node) -> void:
	var language: String = app.get("settings")["language"]
	var original_scale := root.content_scale_factor
	var original_profile: Dictionary = app.get("profile").duplicate(true)
	for locale in ["zh_CN", "en_US"]:
		app.get("settings")["language"] = locale
		app.get("profile")["unlocked_weapons"] = ["basic_bow", "power_bow"]
		app.get("profile")["current_weapon_id"] = "basic_bow"
		app.get("profile")["upgrades"]["strength"] = 3
		for scale in [1.0, 1.25]:
			root.content_scale_factor = scale
			menu.call("_show_research_page", "magic", "meteor")
			await process_frame
			await process_frame
			var jump := menu.find_child("ResearchPrerequisite", true, false) as Button
			var purchase := menu.find_child("ResearchPurchaseButton", true, false) as Button
			_expect(jump.visible and purchase.disabled and jump.text.contains(app.call("text", "skill.fire")), locale + " locked spell names its first missing prerequisite")
			_expect(root.get_visible_rect().encloses(jump.get_global_rect()) and not jump.get_global_rect().intersects(purchase.get_global_rect()), locale + " prerequisite navigation fits below the detail panel")
			await _capture("%s-%d-prerequisite" % [locale, int(scale * 100)])
			jump.pressed.emit()
			await process_frame
			_expect(_research_tree(menu).call("selected") == "fire_mastery", locale + " prerequisite action selects the fire spell")
			jump.pressed.emit()
			await process_frame
			_expect(_research_tree(menu).call("selected") == "mana_capacity" and not jump.visible, locale + " prerequisite chain stops at its unlocked root")
			(menu.find_child("ResearchTab_utility", true, false) as Button).pressed.emit()
			await process_frame
			_expect(_research_tree(menu).call("selected") == "xp_bounty", locale + " returning to a tab restores its last selected upgrade")
			(menu.find_child("ResearchTab_weapons", true, false) as Button).pressed.emit()
			await process_frame
			(menu.find_child("CompareBows", true, false) as Button).pressed.emit()
			await process_frame
			await process_frame
			var compare := menu.find_child("BowComparison", true, false) as ScrollContainer
			var header := menu.find_child("BowColumnHeadings", true, false) as Control
			_expect(root.get_visible_rect().encloses(compare.get_global_rect()) and compare.get_h_scroll_bar().max_value <= compare.size.x + 1, locale + " comparison fits without horizontal scrolling")
			for definition in app.get("content").rules["weapons"]:
				var id := str(definition["id"])
				var stats := Attack.effective(app.get("content").rules, app.get("profile"), definition)
				(menu.find_child("Matchup_" + id, true, false) as Button).pressed.emit()
				await process_frame
				var damage := menu.find_child("BowDamage_" + id, true, false) as Label
				var trait_label := menu.find_child("BowTrait_" + id, true, false) as Label
				var advice := menu.find_child("BowAdvice", true, false) as Label
				var action := menu.find_child("BowAction_" + id, true, false) as Button
				_expect(damage.text == str(stats["damage"]) and trait_label.text == ResearchText.bow_trait(definition, Callable(app, "text")), locale + " " + id + " matches effective attack and trait")
				_expect(advice.text.contains(app.call("text", "bows.advice." + id)) and compare.get_global_rect().encloses(action.get_global_rect()), locale + " " + id + " matchup reveals its action and tactical advice")
			_expect(header.get_global_rect().end.y <= compare.global_position.y and root.get_visible_rect().encloses(header.get_global_rect()), locale + " column headings stay fixed when inspecting the last bow")
			await _capture("%s-%d-bows" % [locale, int(scale * 100)])
			(menu.find_child("BowAction_power_bow", true, false) as Button).pressed.emit()
			await process_frame
			_expect(app.get("profile")["current_weapon_id"] == "power_bow" and (menu.find_child("BowAction_power_bow", true, false) as Button).disabled, locale + " comparison equips and refreshes an owned bow")
			(menu.find_child("BowAction_phantom_bow", true, false) as Button).pressed.emit()
			await process_frame
			_expect(_research_tree(menu).call("selected") == "unlock_phantom_bow" and app.get("profile")["current_weapon_id"] == "power_bow", locale + " locked bow leads to research without changing equipment")
			app.get("profile")["current_weapon_id"] = "basic_bow"
	app.get("settings")["language"] = language
	app.set("profile", original_profile)
	root.content_scale_factor = original_scale


func _capture(file_name: String) -> void:
	if DisplayServer.get_name() == "headless" or not OS.get_cmdline_user_args().has("--capture"):
		return
	await RenderingServer.frame_post_draw
	var path := ProjectSettings.globalize_path("res://Builds/menu190-review")
	DirAccess.make_dir_recursive_absolute(path)
	_expect(root.get_texture().get_image().save_png(path.path_join(file_name + ".png")) == OK, "captured " + file_name)


func _research_tree(menu: Node) -> Node:
	# Match by script path: preloading the tree script here would compile it
	# before autoload registration and break its GameApp references.
	for child in menu.find_children("*", "", true, false):
		var script: Variant = child.get_script()
		if script != null and str(script.resource_path).ends_with("research_tree.gd"):
			return child
	return null


func _purchase_button(menu: Node) -> Button:
	var upgrade_label: String = str(root.get_node("GameApp").call("text", "common.upgrade"))
	for child in menu.find_children("*", "Button", true, false):
		var button := child as Button
		if button != null and button.text.contains(upgrade_label):
			return button
	return null


func _expect(condition: bool, description: String) -> void:
	if condition:
		passes += 1
		print("[MENUSEL PASS] " + description)
	else:
		failures.append(description)


func _delete_test_directory(absolute_path: String) -> void:
	if not DirAccess.dir_exists_absolute(absolute_path):
		return
	var directory := DirAccess.open(absolute_path)
	if directory == null:
		return
	directory.list_dir_begin()
	var item := directory.get_next()
	while not item.is_empty():
		var item_path := absolute_path.path_join(item)
		if directory.current_is_dir():
			_delete_test_directory(item_path)
		else:
			DirAccess.remove_absolute(item_path)
		item = directory.get_next()
	directory.list_dir_end()
	DirAccess.remove_absolute(absolute_path)
