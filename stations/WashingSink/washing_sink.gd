class_name WashingSink
extends Node3D
## A sink where ingredients are washed. Any ingredient that has a WASHING recipe and is inside the
## basin (resting in it, or held under the tap) is washed while the water runs.
##
## The water runs by itself while a washable ingredient is in the basin ([member auto_tap]).
## To use a lever or button instead, turn auto_tap off and call set_tap_open() from it.
##
## Scene tree (washing_sink.tscn):
##   WashingSink (Node3D, this script)
##   ├─ Model (MeshInstance3D)               <- the sink model
##   ├─ Body (StaticBody3D)                  <- collision: counter slab, basin walls and basin floor
##   ├─ WashArea (Area3D)                    <- volume of the basin up to the tap; mask = ingredient layer
##   ├─ TapNozzle (Marker3D)                 <- where the water leaves the faucet
##   │   └─ WaterJet (MeshInstance3D)        <- thin stream shown while the tap is open
##   └─ Splash (GPUParticles3D)              <- droplets at the bottom of the basin

signal tap_changed(is_open: bool)
signal washing_progress(ingredient: Ingredient, progress: float)
signal recipe_completed(recipe: Recipe, ingredient: Ingredient)

## When true, the water starts by itself when a washable ingredient is in the basin.
@export var auto_tap: bool = true
## Seconds the water keeps running after the last washable ingredient is done or removed.
@export var tap_off_delay: float = 0.5

var tap_open := false

var _manual_open := false
var _off_timer := 0.0

@onready var _wash_area: Area3D = $WashArea
@onready var _jet: Node3D = $TapNozzle/WaterJet
@onready var _splash: GPUParticles3D = $Splash


func _ready() -> void:
	_apply_tap(false)


## Opens or closes the tap by hand (lever, button...). It works together with auto_tap.
func set_tap_open(value: bool) -> void:
	_manual_open = value


func _physics_process(delta: float) -> void:
	var washable: Array[Ingredient] = []
	for body in _wash_area.get_overlapping_bodies():
		var ingredient := body as Ingredient
		if ingredient != null and not ingredient.is_queued_for_deletion() and _wash_recipe(ingredient) != null:
			washable.append(ingredient)

	var wanted := _manual_open or (auto_tap and not washable.is_empty())
	if wanted:
		_off_timer = tap_off_delay
	else:
		_off_timer = maxf(_off_timer - delta, 0.0)
	var should_run := wanted or _off_timer > 0.0
	if should_run != tap_open:
		_apply_tap(should_run)

	if not tap_open:
		return
	for ingredient in washable:
		_wash(ingredient, delta)


func _wash(ingredient: Ingredient, delta: float) -> void:
	var recipe := _wash_recipe(ingredient)
	if recipe == null or recipe.outputs.is_empty():
		return
	ingredient.work_done += delta
	washing_progress.emit(ingredient, clampf(ingredient.work_done / recipe.work_amount, 0.0, 1.0))
	if ingredient.work_done >= recipe.work_amount:
		ingredient.transform_to(recipe.outputs[0])
		recipe_completed.emit(recipe, ingredient)


func _wash_recipe(ingredient: Ingredient) -> Recipe:
	var inputs: Array[IngredientData] = [ingredient.data]
	return RecipeDatabase.find_recipe(Recipe.StationType.WASHING, inputs)


func _apply_tap(open: bool) -> void:
	tap_open = open
	_jet.visible = open
	_splash.emitting = open
	tap_changed.emit(open)
