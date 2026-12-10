class_name HandHeatSensor
extends Area3D
## Put one under each XRController3D (see hand_heat_sensor.tscn). When the hand stays inside a hot
## surface for a moment, [signal burned] is emitted. [BurnFeedback] turns that into haptics and a red flash.
##
## Layer 0 / mask 16: it only sees [HotSurface] areas.

signal burned(sensor: HandHeatSensor, surface: HotSurface)

## Seconds the hand must stay on a hot surface before it burns (a very quick brush is forgiven).
@export var contact_time: float = 0.1
## Seconds before the same hand can be burned again.
@export var cooldown: float = 1.5

var _contact := 0.0
var _cooldown_left := 0.0


func _ready() -> void:
	add_to_group(&"hand_heat_sensors")


## The controller this sensor is attached to (null if it is not under one).
func get_controller() -> XRController3D:
	var node := get_parent()
	while node != null and not node is XRController3D:
		node = node.get_parent()
	return node as XRController3D


func _physics_process(delta: float) -> void:
	_cooldown_left = maxf(_cooldown_left - delta, 0.0)

	var hottest: HotSurface = null
	for area in get_overlapping_areas():
		var surface := area as HotSurface
		if surface != null and surface.is_hot():
			if hottest == null or surface.temperature > hottest.temperature:
				hottest = surface
	if hottest == null:
		_contact = 0.0
		return

	_contact += delta
	if _contact >= contact_time and _cooldown_left <= 0.0:
		_contact = 0.0
		_cooldown_left = cooldown
		burned.emit(self, hottest)
