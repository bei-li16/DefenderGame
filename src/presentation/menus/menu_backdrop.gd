extends Control

const Art = preload("res://src/presentation/art/game_art.gd")
const CreatureAnimation = preload("res://src/presentation/art/creature_animation.gd")
var _motes := Node2D.new()


func _ready() -> void:
	CreatureAnimation.prepare_stage(PackedStringArray())
	Art.release_texture("battle")
	Art.release_texture("lava")
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	# Background, shading and geometry stay in the canvas draw list. Only the
	# 20 small motes move, at display cadence, without a GDScript render loop.
	var shader := Shader.new()
	shader.code = """
		shader_type canvas_item;
		render_mode unshaded;
		uniform vec2 area;
		void vertex() {
			float i = round(COLOR.r * 255.0);
			float group = mod(i, 3.0);
			float phase = fract(TIME * (0.045 + group * 0.012) + i * 0.137);
			VERTEX.x += area.x * (0.06 + mod(i * 0.173, 0.84)) + sin(phase * TAU + i) * 30.0;
			VERTEX.y += area.y * (1.0 - phase);
			vec3 tint = group < 0.5 ? vec3(153., 223., 255.) : vec3(248., 180., 91.);
			COLOR = vec4(tint / 255.0, sin(phase * PI) * 0.25);
		}
	"""
	var material_motes := ShaderMaterial.new()
	material_motes.shader = shader
	_motes.material = material_motes
	_motes.draw.connect(_draw_motes)
	add_child(_motes)
	resized.connect(_update_size)
	GameApp.settings_changed.connect(_update_quality)
	_update_quality(GameApp.settings)
	_update_size()


func _update_size() -> void:
	_motes.material.set_shader_parameter("area", size)
	queue_redraw()


func _update_quality(settings: Dictionary) -> void:
	_motes.visible = settings.get("quality", "medium") != "low"


func _draw_motes() -> void:
	for index in range(20):
		_motes.draw_circle(Vector2.ZERO, 2.0 + index % 3, Color(index / 255.0, 0, 0))


func _draw() -> void:
	Art.cover(self, "menu", Rect2(Vector2.ZERO, size))
	draw_rect(Rect2(Vector2.ZERO, size), Color(0.02, 0.04, 0.08, 0.18))
	# Shade the command side of the illustration without boxing the hero art.
	draw_polygon(PackedVector2Array([Vector2(size.x * 0.40, 0), Vector2(size.x, 0), size, Vector2(size.x * 0.40, size.y)]),
		PackedColorArray([Color(0.02, 0.025, 0.02, 0), Color(0.02, 0.025, 0.02, 0.52), Color(0.02, 0.025, 0.02, 0.52), Color(0.02, 0.025, 0.02, 0)]))
	# Bottom vignette keeps the title readable without hiding the illustration.
	draw_polygon(PackedVector2Array([Vector2(0, size.y * 0.48), Vector2(size.x, size.y * 0.48), size, Vector2(0, size.y)]),
		PackedColorArray([Color(0.015, 0.025, 0.055, 0), Color(0.015, 0.025, 0.055, 0), Color(0.015, 0.025, 0.055, 0.78), Color(0.015, 0.025, 0.055, 0.78)]))
