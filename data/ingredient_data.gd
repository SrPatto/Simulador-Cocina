class_name IngredientData
extends Resource
## Describes one kind of ingredient (raw tomato, cabbage leaf, cooked bacon...).
## Create one .tres per ingredient state: "chicken_raw" and "chicken_pieces" are two different resources.

@export var id: StringName
@export var display_name: String = ""
@export var icon: Texture2D
@export var mesh: Mesh
## Uniform scale applied to the MESH only (physics bodies are never scaled).
@export var mesh_scale: float = 1.0
## Moves the mesh so the ingredient origin sits at the bottom center of the model.
@export var mesh_offset: Vector3 = Vector3.ZERO
## Optional material drawn on top of the mesh (used for the wet look of washed ingredients).
@export var overlay_material: Material
## Size of the box collider generated for the physical ingredient (already scaled).
@export var collision_size: Vector3 = Vector3(0.1, 0.1, 0.1)
## Height used when this ingredient is stacked on the cutting board (already scaled).
@export var layer_height: float = 0.02
