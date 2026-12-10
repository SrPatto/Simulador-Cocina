extends Node
## Headless physics test: washing, cutting and assembling, using the real main scene.
## Run:  godot --headless --path . res://tests/test_runner.tscn
## Exit code is the number of failed checks (0 = everything works).

const SLOW_STEP := 0.005  # meters per physics frame (0.3 m/s): too slow to cut
const FAST_STEP := 0.04   # meters per physics frame (2.4 m/s): a real cutting stroke

var _failures := 0
var _main: Node3D
var _board: CuttingBoard
var _sink: WashingSink
var _knife: RigidBody3D
var _pickup: Node
var _hits := 0
var _hints := 0
var _tap_events: Array[bool] = []


func _ready() -> void:
	_run.call_deferred()


func _check(condition: bool, label: String) -> void:
	if condition:
		print("  PASS  ", label)
	else:
		print("  FAIL  ", label)
		_failures += 1


func _wait(frames: int) -> void:
	for i in frames:
		await get_tree().physics_frame


func _find(id: StringName) -> Ingredient:
	for node in get_tree().get_nodes_in_group(&"ingredients"):
		var ingredient := node as Ingredient
		if ingredient != null and not ingredient.is_queued_for_deletion() and ingredient.data.id == id:
			return ingredient
	return null


func _slot() -> Vector3:
	return _board.get_node("SlotOrigin").global_position


## Basin floor in world space (sink-local y = 0.70).
func _basin_floor_y() -> float:
	return _sink.global_position.y + 0.70


## Picks an ingredient up like a hand would. Headless there is no tracked hand to carry it.
func _grab(ingredient: Ingredient) -> void:
	ingredient.pick_up(_pickup)
	await _wait(3)


func _move_held(ingredient: Ingredient, world_position: Vector3) -> void:
	ingredient.global_position = world_position
	await _wait(3)


func _release(ingredient: Ingredient) -> void:
	ingredient.let_go(_pickup, Vector3.ZERO, Vector3.ZERO)


## Moves the knife (blade pointing down) from above the ingredient to inside it.
func _stroke(target: Ingredient, step: float) -> void:
	var top_y := target.global_position.y + target.data.collision_size.y
	var x := target.global_position.x - 0.07
	var z := target.global_position.z
	var start_y := top_y + 1.0
	var end_y := top_y + 0.35
	var y := start_y
	var tilt := Basis(Vector3.BACK, PI)
	_knife.global_transform = Transform3D(tilt, Vector3(x, y, z))
	await _wait(2)
	while y > end_y:
		y -= step
		_knife.global_transform = Transform3D(tilt, Vector3(x, y, z))
		await get_tree().physics_frame
	# Lift the knife away and wait for the blade cooldown.
	_knife.global_transform = Transform3D(tilt, Vector3(x, start_y + 0.5, z))
	await _wait(30)


func _teleport_above_board(id: StringName) -> Ingredient:
	var ingredient := _find(id)
	ingredient.global_position = _board.global_position + Vector3(0.0, 1.0, 0.0)
	ingredient.linear_velocity = Vector3.ZERO
	await _wait(30)
	return ingredient


func _run() -> void:
	print("== Loading main scene")
	_main = (load("res://main.tscn") as PackedScene).instantiate()
	add_child(_main)
	_board = _main.get_node("CuttingBoard") as CuttingBoard
	_sink = _main.get_node("WashingSink") as WashingSink
	_knife = _main.get_node("Knife") as RigidBody3D
	_pickup = _main.get_node("XROrigin3D/Right_hand/XRToolsFunctionPickup")
	_board.needs_washing.connect(func(_i): _hints += 1)
	_sink.tap_changed.connect(func(open: bool): _tap_events.append(open))
	await _wait(240)

	print("== 1. Everything rests on the bar")
	for id in [&"tomato", &"lettuce", &"cheese", &"bun_bottom", &"burger_patty", &"bun_top"]:
		var item := _find(id)
		_check(item != null, "%s spawned" % id)
		if item != null:
			var y := item.global_position.y
			_check(y > 1.2 and y < 1.5, "%s rests on the bar (y=%.3f)" % [id, y])
	_check(_knife.global_position.y > 1.25 and _knife.global_position.y < 1.8,
			"knife rests on the bar (y=%.3f)" % _knife.global_position.y)
	_check(not _sink.tap_open, "tap is closed at the start")

	print("== 2. A thin slice thrown fast at the bar does not tunnel")
	var slice_data := load("res://ingredient/data/lettuce_slice.tres") as IngredientData
	var thin := Ingredient.spawn(slice_data, _main, Vector3(0.2, 3.0, 0.85))
	thin.linear_velocity = Vector3(0.0, -9.0, 0.0)
	await _wait(120)
	_check(thin.global_position.y > 1.2, "thin slice stopped on the bar (y=%.3f)" % thin.global_position.y)
	thin.queue_free()

	print("== 3. Raw tomato tossed onto the board")
	var tomato := _find(&"tomato")
	tomato.global_position = _board.global_position + Vector3(0.0, 0.9, 1.2)
	tomato.linear_velocity = Vector3(0.0, 0.0, -2.0)
	await _wait(90)
	_check(_board._items.has(tomato), "tomato registered on the board")
	_check(tomato.freeze, "tomato frozen in place")
	_check(tomato.global_position.distance_to(_slot()) < 0.01, "tomato snapped to the slot")

	print("== 4. A raw vegetable cannot be cut: it must be washed first")
	_knife.freeze_mode = RigidBody3D.FREEZE_MODE_KINEMATIC
	_knife.freeze = true
	await _stroke(tomato, FAST_STEP)
	await _stroke(tomato, FAST_STEP)
	_check(_hints >= 1, "the board asked for washing (%d hint(s))" % _hints)
	_check(tomato.data.id == &"tomato" and _board._items.has(tomato), "raw tomato is untouched on the board")
	_check(_find(&"tomato_slice") == null, "no slices were produced")
	var hint := _board.get_node("HintLabel") as Label3D
	_check(hint.visible, "the 'Wash it first!' hint is visible")

	print("== 5. Washing the tomato in the sink (resting in the basin)")
	await _grab(tomato)
	_check(_board._items.is_empty(), "taking the tomato clears the board")
	await _move_held(tomato, _sink.to_global(Vector3(0.0, 0.95, 0.1)))
	_release(tomato)
	await _wait(30)
	_check(not tomato.freeze, "tomato is not frozen after leaving the board")
	_check(_sink.tap_open, "tap opened by itself when a washable ingredient arrived")
	await _wait(150)
	_check(tomato.data.id == &"tomato_washed", "tomato became tomato_washed after 2 seconds")
	_check(tomato.data.overlay_material != null, "washed tomato has the wet overlay")
	await _wait(60)
	_check(not _sink.tap_open, "tap closed after washing")
	var rest_y := tomato.global_position.y
	_check(absf(rest_y - _basin_floor_y()) < 0.05, "tomato rests on the basin floor (y=%.3f, floor=%.3f)" % [rest_y, _basin_floor_y()])
	_check(tomato.global_position.y < _sink.global_position.y + 1.0, "tomato stays inside the basin")

	print("== 6. A washed tomato can be cut")
	await _grab(tomato)
	await _move_held(tomato, _board.global_position + Vector3(0.0, 1.0, 0.0))
	_release(tomato)
	await _wait(30)
	_check(_board._items.has(tomato), "washed tomato registered on the board")
	_hints = 0
	await _stroke(tomato, SLOW_STEP)
	_check(tomato.work_done == 0.0, "a slow knife movement does not cut")
	await _stroke(tomato, FAST_STEP)
	_check(is_equal_approx(tomato.work_done, 1.0), "first fast stroke counts one cut")
	await _stroke(tomato, FAST_STEP)
	await _wait(10)
	_check(not is_instance_valid(tomato), "washed tomato removed after the cuts")
	_check(_find(&"tomato_slice") != null, "tomato_slice appeared")
	_check(_hints == 0, "no wash hint for a washed vegetable")
	_check(_board._items.size() == 1, "board holds exactly one item (%d)" % _board._items.size())

	print("== 7. Washing the lettuce while holding it under the tap")
	var lettuce := _find(&"lettuce")
	await _grab(lettuce)
	await _move_held(lettuce, _sink.to_global(Vector3(0.0, 1.1, -0.02)))
	await _wait(150)
	_check(lettuce.is_picked_up(), "lettuce is still in the hand")
	_check(lettuce.data.id == &"lettuce_washed", "held lettuce was washed under the tap")
	await _move_held(lettuce, _board.global_position + Vector3(0.0, 1.0, 0.0))
	_release(lettuce)
	await _wait(30)
	_check(_board._items.size() == 2, "lettuce joined the stack (%d items)" % _board._items.size())
	var slice_height := _find(&"tomato_slice").data.layer_height
	_check(absf(lettuce.global_position.y - (_slot().y + slice_height)) < 0.01,
			"lettuce stacked above the slice (y=%.3f, expected %.3f)" % [lettuce.global_position.y, _slot().y + slice_height])
	await _stroke(lettuce, FAST_STEP)
	await _stroke(lettuce, FAST_STEP)
	await _wait(10)
	_check(_find(&"lettuce_slice") != null, "lettuce_slice appeared")
	_check(not is_instance_valid(lettuce), "washed lettuce removed")
	_check(_board._items.size() == 2, "stack has tomato slice + lettuce leaf (%d)" % _board._items.size())

	print("== 8. Cheese needs no washing")
	var cheese := await _teleport_above_board(&"cheese")
	await _stroke(cheese, FAST_STEP)
	await _stroke(cheese, FAST_STEP)
	await _wait(10)
	_check(_find(&"cheese_slice") != null, "cheese was cut without washing")
	_check(_board._items.size() == 3, "stack: tomato slice, lettuce leaf, cheese slice (%d)" % _board._items.size())

	print("== 9. Assembling the cheeseburger")
	await _teleport_above_board(&"bun_bottom")
	await _teleport_above_board(&"burger_patty")
	_check(_find(&"burger") == null, "no burger yet with 5 items")
	await _teleport_above_board(&"bun_top")
	await _wait(20)
	var burger := _find(&"burger")
	_check(burger != null, "cheeseburger assembled")
	_check(_board._items.size() == 1, "board holds only the burger (%d)" % _board._items.size())
	_check(_find(&"bun_top") == null and _find(&"burger_patty") == null, "ingredients were consumed")
	if burger != null:
		_check(burger.freeze and burger.global_position.distance_to(_slot()) < 0.01, "burger sits on the board")
		await _grab(burger)
		_check(_board._items.is_empty(), "picking the burger up clears the board")
		await _move_held(burger, Vector3(1.25, 1.6, 1.6))
		_release(burger)
		await _wait(120)
		_check(not burger.freeze, "burger is NOT frozen after being released away from the board")
		_check(burger.global_position.y < 1.0, "burger falls after release instead of floating (y=%.3f)" % burger.global_position.y)

	print("== 10. Reset (R key / B button)")
	var spawner := _main.get_node("DemoSpawner") as DemoSpawner
	await spawner.reset()
	await _wait(120)
	var count := 0
	for node in get_tree().get_nodes_in_group(&"ingredients"):
		if not (node as Node).is_queued_for_deletion():
			count += 1
	_check(count == 6, "6 ingredients respawned (%d)" % count)
	_check(_knife.global_position.distance_to(Vector3(1.35, 1.5, 0.78)) < 0.5, "knife returned near its start")

	print("")
	print("tap events: ", _tap_events)
	if _failures == 0:
		print("ALL CHECKS PASSED")
	else:
		print("%d CHECK(S) FAILED" % _failures)
	get_tree().quit(_failures)
