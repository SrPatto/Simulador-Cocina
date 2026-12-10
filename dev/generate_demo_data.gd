extends SceneTree
## Generates example IngredientData and Recipe resources from the models in res://assets/obj.
## Run from the editor (File > Run, with this script open) or from a terminal:
##   godot --headless --path . --script res://dev/generate_demo_data.gd
## Safe to run again: it overwrites the generated .tres files.

const OBJ_DIR := "res://assets/obj"
const INGREDIENT_DIR := "res://ingredient/data"
const RECIPE_DIR := "res://recipes/data"
const MATERIAL_DIR := "res://ingredient/materials"
## The Kenney food models are about 0.7 m wide. At 0.2 a patty is 14 cm wide, which fits the kitchennette
## stove and pan. Use 0.5 if your world is made of the big Kenney furniture instead.
const MESH_SCALE := 0.2
## Colliders are never thinner than this, so thin slices do not tunnel through the board.
const MIN_COLLIDER_HEIGHT := 0.04

# id -> [display name, obj file name without extension]
const INGREDIENTS := {
	&"tomato": ["Tomato", "food_ingredient_tomato"],
	&"tomato_slice": ["Tomato slice", "food_ingredient_tomato_slice"],
	&"lettuce": ["Lettuce", "food_ingredient_lettuce"],
	&"lettuce_slice": ["Lettuce leaf", "food_ingredient_lettuce_slice"],
	&"cheese": ["Cheese", "food_ingredient_cheese"],
	&"cheese_slice": ["Cheese slice", "food_ingredient_cheese_slice"],
	&"onion": ["Onion", "food_ingredient_onion"],
	&"onion_rings": ["Onion rings", "food_ingredient_onion_rings"],
	&"carrot": ["Carrot", "food_ingredient_carrot"],
	&"carrot_chopped": ["Chopped carrot", "food_ingredient_carrot_chopped"],
	&"steak": ["Steak", "food_ingredient_steak"],
	&"steak_pieces": ["Steak pieces", "food_ingredient_steak_pieces"],
	&"bun_bottom": ["Bottom bun", "food_ingredient_bun_bottom"],
	&"bun_top": ["Top bun", "food_ingredient_bun_top"],
	&"burger_patty_raw": ["Raw patty", "food_ingredient_burger_uncooked"],
	&"burger_patty": ["Cooked patty", "food_ingredient_burger_cooked"],
	&"burger_patty_burnt": ["Burnt patty", "food_ingredient_burger_trash"],
	&"ham": ["Ham", "food_ingredient_ham"],
	&"ham_cooked": ["Cooked ham", "food_ingredient_ham_cooked"],
	&"ham_burnt": ["Burnt ham", "food_ingredient_ham_trash"],
	&"burger": ["Burger", "food_burger"],
	# Washed vegetables: same model with a wet overlay (third value = true).
	&"tomato_washed": ["Washed tomato", "food_ingredient_tomato", true],
	&"lettuce_washed": ["Washed lettuce", "food_ingredient_lettuce", true],
	&"onion_washed": ["Washed onion", "food_ingredient_onion", true],
	&"carrot_washed": ["Washed carrot", "food_ingredient_carrot", true],
}

var _data := {}
var _wet_material: Material


func _initialize() -> void:
	DirAccess.make_dir_recursive_absolute(INGREDIENT_DIR)
	DirAccess.make_dir_recursive_absolute(RECIPE_DIR)
	_wet_material = _make_wet_material()
	for id in INGREDIENTS:
		var entry: Array = INGREDIENTS[id]
		_data[id] = _make_ingredient(id, entry[0], entry[1], entry.size() > 2 and entry[2])

	# WASHING recipes: hold the vegetable under the tap (work_amount = seconds).
	_make_recipe(&"wash_tomato", "Wash tomato", Recipe.StationType.WASHING, [&"tomato"], [&"tomato_washed"], &"", 2)
	_make_recipe(&"wash_lettuce", "Wash lettuce", Recipe.StationType.WASHING, [&"lettuce"], [&"lettuce_washed"], &"", 2)
	_make_recipe(&"wash_onion", "Wash onion", Recipe.StationType.WASHING, [&"onion"], [&"onion_washed"], &"", 2)
	_make_recipe(&"wash_carrot", "Wash carrot", Recipe.StationType.WASHING, [&"carrot"], [&"carrot_washed"], &"", 2)

	# SKILLET recipes: food in a hot pan (work_amount = seconds at min_heat or hotter).
	# A recipe whose id starts with "burn_" turns cooked food into burnt food, so leaving it too long ruins it.
	_make_recipe(&"cook_patty", "Cook patty", Recipe.StationType.SKILLET, [&"burger_patty_raw"], [&"burger_patty"], &"", 6, 0.5)
	_make_recipe(&"burn_patty", "Burn patty", Recipe.StationType.SKILLET, [&"burger_patty"], [&"burger_patty_burnt"], &"", 8, 0.5)
	_make_recipe(&"cook_ham", "Cook ham", Recipe.StationType.SKILLET, [&"ham"], [&"ham_cooked"], &"", 4, 0.5)
	_make_recipe(&"burn_ham", "Burn ham", Recipe.StationType.SKILLET, [&"ham_cooked"], [&"ham_burnt"], &"", 6, 0.5)

	# CUTTING recipes: one ingredient, hit N times with the knife. Vegetables must be washed first.
	_make_recipe(&"cut_tomato", "Slice tomato", Recipe.StationType.CUTTING, [&"tomato_washed"], [&"tomato_slice"], &"knife", 2)
	_make_recipe(&"cut_lettuce", "Slice lettuce", Recipe.StationType.CUTTING, [&"lettuce_washed"], [&"lettuce_slice"], &"knife", 2)
	_make_recipe(&"cut_cheese", "Slice cheese", Recipe.StationType.CUTTING, [&"cheese"], [&"cheese_slice"], &"knife", 2)
	_make_recipe(&"cut_onion", "Cut onion rings", Recipe.StationType.CUTTING, [&"onion_washed"], [&"onion_rings"], &"knife", 3)
	_make_recipe(&"cut_carrot", "Chop carrot", Recipe.StationType.CUTTING, [&"carrot_washed"], [&"carrot_chopped"], &"knife", 3)
	_make_recipe(&"cut_steak", "Cut steak", Recipe.StationType.CUTTING, [&"steak"], [&"steak_pieces"], &"knife", 2)

	# ASSEMBLY recipes: stack these on the cutting board (order does not matter).
	_make_recipe(&"assemble_burger", "Burger", Recipe.StationType.ASSEMBLY,
			[&"bun_bottom", &"burger_patty", &"lettuce_slice", &"tomato_slice", &"bun_top"], [&"burger"], &"", 0)
	_make_recipe(&"assemble_cheeseburger", "Cheeseburger", Recipe.StationType.ASSEMBLY,
			[&"bun_bottom", &"burger_patty", &"cheese_slice", &"lettuce_slice", &"tomato_slice", &"bun_top"], [&"burger"], &"", 0)

	print("Generated %d ingredients and recipes." % _data.size())
	quit()


func _make_wet_material() -> Material:
	DirAccess.make_dir_recursive_absolute(MATERIAL_DIR)
	var material := StandardMaterial3D.new()
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.albedo_color = Color(0.72, 0.88, 1.0, 0.22)
	material.roughness = 0.05
	material.metallic_specular = 1.0
	var path := MATERIAL_DIR + "/wet_overlay.tres"
	ResourceSaver.save(material, path)
	return ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)


func _make_ingredient(id: StringName, display_name: String, obj_name: String, wet: bool = false) -> IngredientData:
	var mesh := load("%s/%s.obj" % [OBJ_DIR, obj_name]) as Mesh
	assert(mesh != null, "Missing mesh: " + obj_name)
	var box := mesh.get_aabb()
	var size := box.size * MESH_SCALE

	var item := IngredientData.new()
	item.id = id
	item.display_name = display_name
	item.mesh = mesh
	item.mesh_scale = MESH_SCALE
	# Move the mesh so the origin is the bottom center of its bounding box.
	var center := box.get_center()
	item.mesh_offset = Vector3(-center.x, -box.position.y, -center.z) * MESH_SCALE
	item.collision_size = Vector3(size.x, maxf(size.y, MIN_COLLIDER_HEIGHT), size.z)
	item.layer_height = size.y
	if wet:
		item.overlay_material = _wet_material
	var error := ResourceSaver.save(item, "%s/%s.tres" % [INGREDIENT_DIR, id])
	assert(error == OK, "Could not save ingredient " + str(id))
	# Reload from disk so recipes reference the .tres file instead of embedding a copy.
	return ResourceLoader.load("%s/%s.tres" % [INGREDIENT_DIR, id], "", ResourceLoader.CACHE_MODE_REPLACE) as IngredientData


func _make_recipe(id: StringName, display_name: String, type: Recipe.StationType,
		inputs: Array, outputs: Array, tool_id: StringName, work_amount: float, min_heat: float = 0.0) -> void:
	var recipe := Recipe.new()
	recipe.id = id
	recipe.display_name = display_name
	recipe.station_type = type
	for input_id in inputs:
		recipe.inputs.append(_data[input_id])
	for output_id in outputs:
		recipe.outputs.append(_data[output_id])
	recipe.required_tool = tool_id
	recipe.work_amount = work_amount
	recipe.min_heat = min_heat
	var error := ResourceSaver.save(recipe, "%s/%s.tres" % [RECIPE_DIR, id])
	assert(error == OK, "Could not save recipe " + str(id))
