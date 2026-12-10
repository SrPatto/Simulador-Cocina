class_name BurnFeedback
extends Node
## Reacts when a hand gets burned: haptic pulse, red flash in front of the eyes and the hand drops
## whatever it was holding. Add one to the main scene; it finds every [HandHeatSensor] by itself.

signal player_burned(controller: XRController3D, surface: HotSurface)

@export var flash_seconds: float = 0.7
@export_range(0.0, 1.0) var flash_strength: float = 0.55
@export var haptic_seconds: float = 0.5
@export var drop_held_object: bool = true

var burn_count := 0

var _flash: MeshInstance3D
var _flash_material: StandardMaterial3D
var _flash_tween: Tween


func _ready() -> void:
	# Sensors may be created after this node, so connect on the next frame.
	_connect_sensors.call_deferred()


func _connect_sensors() -> void:
	for node in get_tree().get_nodes_in_group(&"hand_heat_sensors"):
		var sensor := node as HandHeatSensor
		if sensor != null and not sensor.burned.is_connected(_on_burned):
			sensor.burned.connect(_on_burned)


func _on_burned(sensor: HandHeatSensor, surface: HotSurface) -> void:
	burn_count += 1
	var controller := sensor.get_controller()
	if controller != null:
		controller.trigger_haptic_pulse("haptic", 0.0, 1.0, haptic_seconds, 0.0)
		if drop_held_object:
			for child in controller.get_children():
				if child.has_method("drop_object"):
					child.call("drop_object")
	_show_flash()
	player_burned.emit(controller, surface)


func _show_flash() -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	if _flash == null or _flash.get_parent() != camera:
		_flash = MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Vector2(3.0, 3.0)
		_flash.mesh = quad
		_flash_material = StandardMaterial3D.new()
		_flash_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		_flash_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_flash_material.cull_mode = BaseMaterial3D.CULL_DISABLED
		_flash_material.no_depth_test = true
		_flash_material.render_priority = 127
		_flash.material_override = _flash_material
		_flash.position = Vector3(0.0, 0.0, -0.12)
		_flash.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		camera.add_child(_flash)
	_flash.visible = true
	_flash_material.albedo_color = Color(1.0, 0.1, 0.0, flash_strength)
	if _flash_tween != null:
		_flash_tween.kill()
	_flash_tween = create_tween()
	_flash_tween.tween_property(_flash_material, "albedo_color:a", 0.0, flash_seconds)
	_flash_tween.tween_callback(_flash.hide)
