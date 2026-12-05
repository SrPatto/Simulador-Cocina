class_name DemoSpawner
extends Node3D
## Spawns the demo ingredients and respawns everything with a button, so a take can be repeated fast.
##
## Add a Marker3D child for every ingredient. The marker NAME is the ingredient id
## (the file name in res://ingredient/data without ".tres"), e.g. "tomato" or "bun_bottom".
## Move the markers in the editor to change where each ingredient starts.
##
## Reset: right-hand B/Y button in VR, or the R key on desktop.

const INGREDIENT_DIR := "res://ingredient/data"

## Controller whose button resets the demo.
@export var reset_controller: XRController3D
@export var reset_action: StringName = &"by_button"
## Knife (or any other pickable) that goes back to its start pose on reset.
@export var knife: RigidBody3D

var _knife_start := Transform3D.IDENTITY


func _ready() -> void:
	if knife != null:
		_knife_start = knife.global_transform
	if reset_controller != null:
		reset_controller.button_pressed.connect(_on_button_pressed)
	# Deferred: the parent is still setting up its children during _ready.
	spawn_all.call_deferred()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_R:
		reset()


## Removes every ingredient in the world and spawns the starting ones again.
func reset() -> void:
	get_tree().call_group(&"ingredients", "queue_free")
	if knife != null and not _is_held(knife):
		knife.global_transform = _knife_start
		knife.linear_velocity = Vector3.ZERO
		knife.angular_velocity = Vector3.ZERO
	# Wait one frame so the old bodies are really gone before the new ones appear.
	await get_tree().physics_frame
	spawn_all()


func spawn_all() -> void:
	for child in get_children():
		var marker := child as Marker3D
		if marker == null:
			continue
		var path := "%s/%s.tres" % [INGREDIENT_DIR, marker.name]
		var data := load(path) as IngredientData
		if data == null:
			push_warning("DemoSpawner: no ingredient data at " + path)
			continue
		Ingredient.spawn(data, get_parent(), marker.global_position)


func _on_button_pressed(action_name: String) -> void:
	if action_name == reset_action:
		reset()


func _is_held(body: RigidBody3D) -> bool:
	return body.has_method("is_picked_up") and body.call("is_picked_up")
