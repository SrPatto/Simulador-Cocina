class_name StoveBurner
extends Node3D
## One electric burner. Its [member level] (set by the knob) is the temperature it heads for.
## The temperature rises quickly but falls slowly, so a burner that was just switched off still
## burns for several seconds. A pan sitting on the burner is heated through [method Pan.heat_from].
##
## Scene tree (origin = center of the burner, on its top surface):
##   StoveBurner (Node3D, this script)
##   ├─ Glow (MeshInstance3D)         <- thin disc that glows red/orange when hot
##   ├─ Light (OmniLight3D)
##   ├─ PanZone (Area3D)              <- the pan is heated while it overlaps this; mask = pickable layer
##   └─ HotSurface (Area3D)           <- burns hands; layer 5

signal state_changed(is_on: bool)

## Radius of the burner disc in meters.
@export var radius: float = 0.1
## Temperature gained per second while heating (0 to 1 in 1 / heat_up_rate seconds).
@export var heat_up_rate: float = 0.35
## Temperature lost per second while cooling. Small on purpose: residual heat.
@export var cool_down_rate: float = 0.08
## How far (beyond the radius) the center of the pan may be and still count as "on the burner".
@export var pan_margin: float = 0.05

## Target temperature (0 = off). Normally driven by the knob through [Stove].
var level := 0.0:
	set = set_level
var temperature := 0.0
var is_on := false

var _glow_material: StandardMaterial3D

@onready var _glow: MeshInstance3D = $Glow
@onready var _light: OmniLight3D = $Light
@onready var _pan_zone: Area3D = $PanZone
@onready var _hot: HotSurface = $HotSurface


func _ready() -> void:
	_glow_material = StandardMaterial3D.new()
	_glow_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_glow_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_glow_material.albedo_color = Color(1.0, 0.3, 0.05, 0.0)
	_glow.material_override = _glow_material
	_update_visuals()


func set_level(value: float) -> void:
	level = clampf(value, 0.0, 1.0)
	var now_on := level > 0.0
	if now_on != is_on:
		is_on = now_on
		state_changed.emit(is_on)


func _physics_process(delta: float) -> void:
	var rate := heat_up_rate if level > temperature else cool_down_rate
	temperature = move_toward(temperature, level, rate * delta)
	_hot.temperature = temperature
	_update_visuals()

	if temperature <= 0.0:
		return
	for body in _pan_zone.get_overlapping_bodies():
		var pan := body as Pan
		if pan != null and _is_on_burner(pan):
			pan.heat_from(temperature)


func _is_on_burner(pan: Pan) -> bool:
	var offset := pan.global_position - global_position
	return Vector2(offset.x, offset.z).length() <= radius + pan_margin


func _update_visuals() -> void:
	_glow_material.albedo_color.a = clampf(temperature * 0.9, 0.0, 0.9)
	_light.light_energy = temperature * 0.8
	_glow.visible = temperature > 0.02
