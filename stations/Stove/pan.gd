class_name Pan
extends XRToolsPickable
## A frying pan. It heats up when it sits on a burner that is on, and cooks (then burns) the food in it.
## Cooking uses SKILLET recipes: [member Recipe.min_heat] is the pan temperature needed and
## [member Recipe.work_amount] the seconds at that temperature. A "burn_" recipe turns cooked food into burnt food.
##
## Scene tree (pan.tscn):
##   Pan (XRToolsPickable, this script)   <- origin = center of the pan, on its base
##   ├─ Mesh (MeshInstance3D)
##   ├─ CookArea (Area3D)                 <- inside of the pan; mask = ingredient layer
##   ├─ HotSurface (Area3D)               <- body of the pan (not the handle); layer 5
##   ├─ Steam / Smoke (GPUParticles3D)
##   └─ (collision shapes are generated in _ready: base, 12 wall segments and the handle)

signal food_cooked(ingredient: Ingredient, recipe: Recipe)
signal food_burnt(ingredient: Ingredient, recipe: Recipe)

## Radius of the pan body (the handle points to +Z).
@export var body_radius: float = 0.13
@export var wall_height: float = 0.065
@export var wall_thickness: float = 0.012
## How fast the pan temperature follows the burner (per second).
@export var heat_conduction: float = 1.2
## How fast the pan loses heat when it is not on a burner (per second).
@export var cool_down_rate: float = 0.1

var temperature := 0.0

var _heat_input := -1.0

@onready var _cook_area: Area3D = $CookArea
@onready var _hot: HotSurface = $HotSurface
@onready var _steam: GPUParticles3D = $Steam
@onready var _smoke: GPUParticles3D = $Smoke


func _ready() -> void:
	super()
	_build_collision()


## Called every physics frame by a burner this pan sits on.
func heat_from(burner_temperature: float) -> void:
	_heat_input = maxf(_heat_input, burner_temperature)


func _physics_process(delta: float) -> void:
	var target := maxf(_heat_input, 0.0)
	var rate := heat_conduction if target > temperature else cool_down_rate
	temperature = move_toward(temperature, target, rate * delta)
	_heat_input = -1.0
	_hot.temperature = temperature

	var cooking := false
	var burning := false
	for body in _cook_area.get_overlapping_bodies():
		var ingredient := body as Ingredient
		if ingredient == null or ingredient.is_picked_up() or ingredient.is_queued_for_deletion():
			continue
		var inputs: Array[IngredientData] = [ingredient.data]
		var recipe := RecipeDatabase.find_recipe(Recipe.StationType.SKILLET, inputs)
		if recipe == null or recipe.outputs.is_empty() or temperature < recipe.min_heat:
			continue
		cooking = true
		ingredient.work_done += delta
		var is_burn_recipe := String(recipe.id).begins_with("burn_")
		if is_burn_recipe and ingredient.work_done > recipe.work_amount * 0.4:
			burning = true
		if ingredient.work_done >= recipe.work_amount:
			ingredient.transform_to(recipe.outputs[0])
			if is_burn_recipe:
				food_burnt.emit(ingredient, recipe)
			else:
				food_cooked.emit(ingredient, recipe)
	_steam.emitting = cooking
	_smoke.emitting = burning


func _build_collision() -> void:
	var base := CollisionShape3D.new()
	var cylinder := CylinderShape3D.new()
	cylinder.radius = body_radius
	cylinder.height = 0.012
	base.shape = cylinder
	base.position = Vector3(0.0, 0.006, 0.0)
	add_child(base)

	# Walls: 12 boxes around the rim so food does not slide out when the pan moves.
	var segments := 12
	var segment_length := TAU * body_radius / segments + 0.01
	for i in segments:
		var angle := TAU * i / segments
		var box := BoxShape3D.new()
		box.size = Vector3(wall_thickness, wall_height, segment_length)
		var wall := CollisionShape3D.new()
		wall.shape = box
		var outward := Vector3(cos(angle), 0.0, sin(angle))
		wall.transform = Transform3D(Basis(Vector3.UP, -angle),
				outward * (body_radius - wall_thickness * 0.5) + Vector3(0.0, wall_height * 0.5, 0.0))
		add_child(wall)

	var handle_box := BoxShape3D.new()
	handle_box.size = Vector3(0.03, 0.02, 0.13)
	var handle := CollisionShape3D.new()
	handle.shape = handle_box
	handle.position = Vector3(0.0, 0.045, body_radius + 0.065)
	add_child(handle)
