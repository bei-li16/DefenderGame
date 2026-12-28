extends SceneTree

const REQUIRED_PATHS: Array[String] = [
	"res://content/build/build-manifest.json",
	"res://content/config/game_rules.json",
	"res://content/catalogs/localization.json",
	"res://scenes/bootstrap.tscn",
	"res://scenes/main_menu.tscn",
	"res://scenes/gameplay.tscn",
	"res://src/autoload/game_app.gd",
	"res://src/presentation/art/spell_visuals.gd",
	"res://src/presentation/art/spell_icons.gd",
	"res://src/presentation/art/fortress_visuals.gd",
	"res://src/presentation/art/creature_animation.gd",
	"res://src/presentation/art/creature_effects.gd",
	"res://src/presentation/art/bolt_visuals.gd",
	"res://Gamematerials/Weapons/bolts-v1.png",
	"res://Gamematerials/Creatures/animation-layouts.json",
	"res://src/presentation/art/ui_assets.gd",
	"res://src/presentation/gameplay/hud_meter.gd",
	"res://Gamematerials/UI/chrome-v2.png",
	"res://Gamematerials/UI/symbols-v2.png",
	"res://Gamematerials/Environment/citadel-v3.png",
	"res://Gamematerials/Environment/masonry-slate-v1.png",
	"res://Gamematerials/弩塔.png",
	"res://src/infrastructure/audio/sound_bank.gd",
	"res://Gamematerials/Audio/credits.json",
	"res://Gamematerials/UI/spell-icons-v1.png",
	"res://Gamematerials/Environment/battle-ground-v2.png",
	"res://Gamematerials/Environment/moat-ground-v2.png",
	"res://Gamematerials/Environment/fortress-atlas-v1.png",
	"res://Gamematerials/VFX/fire-atlas-v1.png",
	"res://Gamematerials/VFX/ice-atlas-v1.png",
	"res://Gamematerials/VFX/lightning-atlas-v1.png"
]

const EXCLUDED_PATHS: Array[String] = [
	"res://savedata/slot_1.json",
	"res://savedata/settings.json",
	"res://tests/release_scenarios.gd",
	"res://tests/release_stability.gd",
	"res://tests/refresh_acceptance.gd",
	"res://tests/combat_draw_acceptance.gd",
	"res://tests/support/texture_pixels.gd",
	"res://tools/measure_refresh.ps1",
	"res://tests/battle_entry_acceptance.gd",
	"res://tools/measure_stability.ps1",
	"res://release_stability.gd",
	"res://performance_entry.gd",
	"res://Gamematerials/Environment/ballista-v3.png",
	"res://Gamematerials/战斗场地背景.png",
	"res://Gamematerials/熔岩沟场景变体.png",
	"res://Gamematerials/主城墙.png",
	"res://Gamematerials/主城墙new.png",
	"res://Gamematerials/箭矢投射物.png",
	"res://Gamematerials/红蜗牛龟.png",
	"res://Gamematerials/红拳石怪.png",
	"res://Gamematerials/粉色触手怪.png",
	"res://Gamematerials/刺猬球怪.png",
	"res://Gamematerials/法师怪.png",
	"res://Gamematerials/飞行怪.png",
	"res://Gamematerials/红龙Boss.png",
	"res://Gamematerials/岩石巨人Boss.png",
	"res://Gamematerials/巨型触手领主Boss.png",
	"res://tests/run_all.gd",
	"res://tests/fortress_art_acceptance.gd",
	"res://tests/production_ui_acceptance.gd",
	"res://tests/support/failing_save_service.gd",
	"res://tools/build_windows.ps1",
	"res://tools/verify_export_pack.gd",
	"res://tools/audio_sources/crossbow_dryshot.flac",
	"res://tests/combat_audio_acceptance.gd",
	"res://tests/creature_animation_acceptance.gd",
	"res://tests/bolt_presentation_acceptance.gd",
	"res://tests/weapon_forge_acceptance.gd",
	"res://tools/measure_creature_atlases.py",
	"res://docs/implementation-status.md",
	"res://release/license-templates/MIT.template.txt",
	"res://参考/来源清单.csv",
	"res://参考/01_官方/app-store_01_主菜单.webp"
]


func _initialize() -> void:
	var failures: Array[String] = []
	for path in REQUIRED_PATHS:
		if not _path_exists(path):
			failures.append("missing:" + path)
	var audio_count := 0
	var bolts := load("res://Gamematerials/Weapons/bolts-v1.png") as Texture2D
	if bolts == null or bolts.get_size() != Vector2(768, 512):
		failures.append("missing_or_invalid_bolt_atlas")
	for kind in ["shot", "hit", "fire", "ice", "lightning", "fire_launch", "ice_launch", "lightning_launch"]:
		for variant in range(1, 4):
			var path := "res://Gamematerials/Audio/%s-%02d.wav" % [kind, variant]
			var clip := load(path) as AudioStreamWAV
			if clip == null or clip.format != AudioStreamWAV.FORMAT_16_BITS or clip.mix_rate != 44100:
				failures.append("missing_or_invalid_recorded_audio:" + path)
			audio_count += 1
	var creature_count := 0
	var layouts: Variant = JSON.parse_string(FileAccess.get_file_as_string("res://Gamematerials/Creatures/animation-layouts.json"))
	for art in ["snail", "fist", "tentacle", "spike", "mage", "bat", "dragon", "giant", "matron"]:
		var path := "res://Gamematerials/Creatures/%s-actions-v1.png" % art
		var sheet := load(path) as Texture2D
		if sheet == null or sheet.get_width() != 1536 or sheet.get_height() != 1024:
			failures.append("missing_or_invalid_creature_atlas:" + path)
		if not layouts is Dictionary or not layouts.has(art) or layouts[art].get("rects", []).size() != 24 or layouts[art].get("pivots", []).size() != 24:
			failures.append("missing_or_invalid_creature_layout:" + art)
		creature_count += 1
	for path in EXCLUDED_PATHS:
		if _path_exists(path):
			failures.append("unexpected:" + path)
	for folder in ["savedata", "参考", "tests", "tools", "docs", "Builds"]:
		if DirAccess.dir_exists_absolute("res://" + folder):
			failures.append("unexpected_directory:" + folder)
	for file in DirAccess.get_files_at("res://.godot/imported"):
		for forbidden in EXCLUDED_PATHS:
			if file.begins_with(forbidden.get_file() + "-"):
				failures.append("unexpected_import:" + file)

	var manifest_text := FileAccess.get_file_as_string("res://content/build/build-manifest.json")
	var manifest: Variant = JSON.parse_string(manifest_text)
	var config_text := FileAccess.get_file_as_string("res://content/config/game_rules.json")
	var config: Variant = JSON.parse_string(config_text)
	if not manifest is Dictionary:
		failures.append("invalid_manifest")
	elif not config is Dictionary:
		failures.append("invalid_config")
	else:
		if str(manifest.get("config_hash", "")) != config_text.sha256_text():
			failures.append("config_hash_mismatch")
		if int(manifest.get("config_version", -1)) != int(config.get("config_version", -2)):
			failures.append("config_version_mismatch")
		if str(manifest.get("app_version", "")) != str(ProjectSettings.get_setting("application/config/version", "")):
			failures.append("app_version_mismatch")
		if str(manifest.get("godot_version", "")) != str(Engine.get_version_info().get("string", "")):
			failures.append("godot_version_mismatch")
		if str(manifest.get("build_utc", "")).is_empty():
			failures.append("missing_build_time")
		var expected_git_sha := _user_argument("expected-git-sha")
		if expected_git_sha.is_empty() or str(manifest.get("git_commit", "")) != expected_git_sha:
			failures.append("git_commit_mismatch")

	for failure in failures:
		push_error("[PACK PROBE] " + failure)
	print("[PACK PROBE] required=%d recorded_audio=%d creature_atlases=%d excluded=%d failures=%d" % [REQUIRED_PATHS.size(), audio_count, creature_count, EXCLUDED_PATHS.size(), failures.size()])
	quit(failures.size())


static func _path_exists(path: String) -> bool:
	return FileAccess.file_exists(path) or ResourceLoader.exists(path)


static func _user_argument(argument_name: String) -> String:
	var prefix := "--%s=" % argument_name
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with(prefix):
			return argument.trim_prefix(prefix)
	return ""
