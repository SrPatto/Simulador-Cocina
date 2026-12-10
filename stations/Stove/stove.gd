class_name Stove
extends Node3D
## The stove: four knobs, four burners. Each knob (an XR Tools hinge you grab and twist) controls the
## burner with the same index.
##
## Scene tree (stove.tscn, origin on the floor, +Z is the front):
##   Stove (Node3D, this script)
##   ├─ Model                      <- kitchennette-stove.glb
##   ├─ Body (StaticBody3D)        <- cabinet and burner discs
##   ├─ Burners (Node3D)           <- 4 x StoveBurner
##   ├─ Knobs (Node3D)             <- 4 x stove_knob.tscn (a Node3D wrapper with a "Hinge" child)
##   └─ Pan (Pan)                  <- starts on the front-left burner
##
## Knob angle: below [member off_angle] the burner is off; the rest of the turn goes from low to high.

signal burner_toggled(index: int, is_on: bool)

## Knob angle (degrees) under which the burner is off.
@export var off_angle: float = 10.0
## Burner level right after the knob leaves "off" (1 = full heat at the end of the turn).
@export_range(0.0, 1.0) var low_level: float = 0.3

var _knobs: Array[XRToolsInteractableHinge] = []
var _burners: Array[StoveBurner] = []


func _ready() -> void:
	for wrapper in $Knobs.get_children():
		var hinge := wrapper.get_node_or_null("Hinge") as XRToolsInteractableHinge
		if hinge != null:
			_knobs.append(hinge)
	for node in $Burners.get_children():
		var burner := node as StoveBurner
		if burner != null:
			_burners.append(burner)

	for i in mini(_knobs.size(), _burners.size()):
		_knobs[i].hinge_moved.connect(_on_knob_moved.bind(i))
		_burners[i].state_changed.connect(func(is_on: bool): burner_toggled.emit(i, is_on))


func get_burner(index: int) -> StoveBurner:
	return _burners[index]


func get_knob(index: int) -> XRToolsInteractableHinge:
	return _knobs[index]


func burner_count() -> int:
	return _burners.size()


## Sets a burner from 0 (off) to 1 (full heat) by turning its knob, exactly like the player would.
func set_burner_level(index: int, level: float) -> void:
	var knob := _knobs[index]
	var angle := 0.0
	if level > 0.0:
		var t := (clampf(level, low_level, 1.0) - low_level) / maxf(1.0 - low_level, 0.001)
		angle = lerpf(off_angle, knob.hinge_limit_max, t)
	knob.move_hinge(deg_to_rad(angle))


func turn_all_off() -> void:
	for i in _knobs.size():
		set_burner_level(i, 0.0)


func _on_knob_moved(angle: float, index: int) -> void:
	var knob := _knobs[index]
	var level := 0.0
	if angle >= off_angle:
		var t := (angle - off_angle) / maxf(knob.hinge_limit_max - off_angle, 1.0)
		level = lerpf(low_level, 1.0, t)
	_burners[index].level = level
