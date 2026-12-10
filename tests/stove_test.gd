extends Node
## Headless test of the stove: knobs, burners, pan, cooking, burning food and burning the player.
## Run:  godot --headless --path . res://tests/stove_test.tscn
## Exit code is the number of failed checks (0 = everything works).

var _failures := 0
var _stove: Stove
var _pan: Pan
var _left: XRController3D
var _right: XRController3D
var _left_pickup: Node
var _feedback: BurnFeedback
var _burns := 0
var _toggles: Array = []
var _cooked: Array[StringName] = []
var _burnt: Array[StringName] = []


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


func _seconds(seconds: float) -> void:
	await _wait(int(ceil(seconds * 60.0)))


func _find(id: StringName) -> Ingredient:
	for node in get_tree().get_nodes_in_group(&"ingredients"):
		var ingredient := node as Ingredient
		if ingredient != null and not ingredient.is_queued_for_deletion() and ingredient.data.id == id:
			return ingredient
	return null


func _data(id: StringName) -> IngredientData:
	return load("res://ingredient/data/%s.tres" % id) as IngredientData


func _make_hand(tracker: StringName, hand_name: String) -> XRController3D:
	var hand := XRController3D.new()
	hand.name = hand_name
	hand.tracker = tracker
	$Origin.add_child(hand)
	hand.add_child((load("res://player/hand_heat_sensor.tscn") as PackedScene).instantiate())
	var pickup := Node3D.new()
	pickup.name = "XRToolsFunctionPickup"
	pickup.set_script(load("res://addons/godot-xr-tools/functions/function_pickup.gd"))
	hand.add_child(pickup)
	hand.global_position = Vector3(0.0, 3.0, 2.0)  # far from everything
	return hand


## Puts a hand on a burner (or anywhere) and waits long enough for a burn to register.
func _touch(hand: XRController3D, world_position: Vector3, seconds: float) -> void:
	hand.global_position = world_position
	await _seconds(seconds)


func _burner_top(index: int, height: float = 0.03) -> Vector3:
	return _stove.get_burner(index).global_position + Vector3(0.0, height, 0.0)


func _run() -> void:
	print("== Building the test world")
	var ground := StaticBody3D.new()
	var ground_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(12.0, 0.5, 12.0)
	ground_shape.shape = box
	ground.add_child(ground_shape)
	ground.position = Vector3(0.0, -0.25, 0.0)
	add_child(ground)

	_stove = (load("res://stations/Stove/stove.tscn") as PackedScene).instantiate() as Stove
	add_child(_stove)
	var origin := XROrigin3D.new()
	origin.name = "Origin"
	add_child(origin)
	var camera := XRCamera3D.new()
	camera.position = Vector3(0.0, 1.6, 1.5)
	origin.add_child(camera)
	_left = _make_hand(&"left_hand", "LeftHand")
	_right = _make_hand(&"right_hand", "RightHand")
	_left_pickup = _left.get_node("XRToolsFunctionPickup")
	_feedback = (load("res://player/burn_feedback.tscn") as PackedScene).instantiate() as BurnFeedback
	add_child(_feedback)
	_feedback.player_burned.connect(func(_c, _s): _burns += 1)
	_stove.burner_toggled.connect(func(i: int, on: bool): _toggles.append([i, on]))
	_pan = _stove.get_node("Pan") as Pan
	_pan.food_cooked.connect(func(i: Ingredient, _r): _cooked.append(i.data.id))
	_pan.food_burnt.connect(func(i: Ingredient, _r): _burnt.append(i.data.id))
	await _seconds(2.0)

	print("== 1. The pan rests on the front-left burner")
	var fl := _stove.get_burner(1)
	var offset := _pan.global_position - fl.global_position
	_check(Vector2(offset.x, offset.z).length() < 0.03, "pan is centered on the burner (off by %.3f m)" % Vector2(offset.x, offset.z).length())
	_check(absf(offset.y) < 0.03, "pan sits on the burner surface (dy=%.3f)" % offset.y)
	_check(_stove.burner_count() == 4, "4 burners found")
	for i in 4:
		_check(not _stove.get_burner(i).is_on and _stove.get_burner(i).temperature == 0.0, "burner %d starts off and cold" % i)

	print("== 2. Knobs turn burners on and off")
	_stove.get_knob(1).move_hinge(deg_to_rad(5.0))
	_check(not fl.is_on, "a small knob movement (5 deg) keeps the burner off")
	_stove.get_knob(1).move_hinge(deg_to_rad(40.0))
	_check(fl.is_on and fl.level > 0.3 and fl.level < 1.0, "40 deg turns it on at medium-low (level %.2f)" % fl.level)
	var level_40 := fl.level
	_stove.get_knob(1).move_hinge(deg_to_rad(200.0))
	_check(fl.level > level_40, "turning further raises the level (%.2f)" % fl.level)
	_stove.get_knob(1).move_hinge(deg_to_rad(0.0))
	_check(not fl.is_on and fl.level == 0.0, "knob back to 0 turns the burner off")
	_check(_toggles == [[1, true], [1, false]], "burner_toggled fired on and off once: %s" % str(_toggles))
	_stove.get_knob(1).move_hinge(deg_to_rad(400.0))
	_check(is_equal_approx(_stove.get_knob(1).hinge_position, 270.0), "the knob stops at its 270 degree limit")
	_stove.set_burner_level(1, 0.0)

	print("== 3. Food does not cook in a cold pan")
	var ham := Ingredient.spawn(_data(&"ham"), self, _pan.global_position + Vector3(0.0, 0.12, 0.0))
	await _seconds(5.0)
	var ham_offset := ham.global_position - _pan.global_position
	_check(Vector2(ham_offset.x, ham_offset.z).length() < 0.11 and ham_offset.y > 0.0 and ham_offset.y < 0.1,
			"ham rests inside the pan (dxz=%.3f dy=%.3f)" % [Vector2(ham_offset.x, ham_offset.z).length(), ham_offset.y])
	_check(ham.data.id == &"ham" and is_zero_approx(ham.work_done), "ham is still raw after 5 s in a cold pan")
	ham.queue_free()
	await _wait(5)

	print("== 4. Heating up")
	_stove.set_burner_level(1, 1.0)
	await _seconds(4.0)
	_check(fl.temperature > 0.95, "burner reached full temperature (%.2f)" % fl.temperature)
	_check(_pan.temperature > 0.9, "the pan on it heated up too (%.2f)" % _pan.temperature)
	_check(_stove.get_burner(0).temperature == 0.0, "other burners stayed cold")

	print("== 5. Cooking, then burning the meat")
	var patty := Ingredient.spawn(_data(&"burger_patty_raw"), self, _pan.global_position + Vector3(0.0, 0.1, 0.0))
	await _seconds(3.0)
	_check(patty.data.id == &"burger_patty_raw", "raw patty after 3 s")
	_check((_pan.get_node("Steam") as GPUParticles3D).emitting, "steam rises while the patty cooks")
	_check(not (_pan.get_node("Smoke") as GPUParticles3D).emitting, "no smoke yet")
	await _seconds(4.0)
	_check(patty.data.id == &"burger_patty", "cooked patty after ~6 s of hot pan")
	_check(_cooked == [&"burger_patty"], "food_cooked reported the patty: %s" % str(_cooked))
	await _seconds(5.0)
	_check(patty.data.id == &"burger_patty", "still just cooked 5 s later")
	_check((_pan.get_node("Smoke") as GPUParticles3D).emitting, "smoke warns that it is about to burn")
	await _seconds(4.0)
	_check(patty.data.id == &"burger_patty_burnt", "the patty burnt after leaving it ~8 s more")
	_check(_burnt == [&"burger_patty_burnt"], "food_burnt reported it: %s" % str(_burnt))
	await _wait(5)
	_check(not (_pan.get_node("Smoke") as GPUParticles3D).emitting, "smoke stops when nothing is left to burn")
	patty.queue_free()
	await _wait(5)

	print("== 6. Burning the player by accident")
	var fr := _stove.get_burner(2)
	await _touch(_left, _burner_top(2), 0.6)
	_check(_burns == 0, "touching a COLD burner is safe")
	_stove.set_burner_level(2, 1.0)
	await _seconds(0.3)
	await _touch(_left, _burner_top(2), 0.0)
	await _seconds(0.5)
	_check(_burns == 0, "a burner that is only slightly warm does not burn yet (temp %.2f)" % fr.temperature)
	await _touch(_left, Vector3(0.0, 3.0, 2.0), 3.5)
	_check(fr.temperature > 0.9, "front-right burner is hot (%.2f)" % fr.temperature)
	await _touch(_left, _burner_top(2, 0.5), 0.8)
	_check(_burns == 0, "a hand 50 cm above the hot burner is fine")

	# Holding something when it happens: the hand must let go.
	var tomato := Ingredient.spawn(_data(&"tomato"), self, Vector3(0.0, 3.0, 2.0))
	await _wait(2)
	tomato.freeze = true
	_left_pickup.call("_pick_up_object", tomato)
	await _wait(2)
	_check(tomato.is_picked_up(), "the left hand is holding a tomato")
	await _touch(_left, _burner_top(2), 0.5)
	_check(_burns == 1, "touching the hot burner burns the hand (burns=%d)" % _burns)
	_check(not tomato.is_picked_up(), "the burnt hand dropped the tomato")
	var flash := camera.get_child(camera.get_child_count() - 1) as MeshInstance3D
	_check(flash != null and flash.visible, "the red flash is on screen")
	tomato.queue_free()
	await _seconds(1.0)
	_check(_burns == 1, "no second burn during the 1.5 s cooldown")
	await _seconds(1.0)
	_check(_burns == 2, "keeping the hand there burns it again after the cooldown (burns=%d)" % _burns)

	print("== 7. Residual heat after switching off")
	await _touch(_left, Vector3(0.0, 3.0, 2.0), 0.5)
	_stove.set_burner_level(2, 0.0)
	_check(not fr.is_on, "burner 2 is off")
	await _seconds(2.0)
	_check(fr.temperature > 0.7, "it is still very hot 2 s after switching off (%.2f)" % fr.temperature)
	var before := _burns
	await _touch(_left, _burner_top(2), 0.5)
	_check(_burns == before + 1, "an OFF but still hot burner burns")
	await _touch(_left, Vector3(0.0, 3.0, 2.0), 1.0)
	await _seconds(7.0)
	_check(fr.temperature < 0.45, "it cooled down below the burn temperature (%.2f)" % fr.temperature)
	before = _burns
	await _touch(_left, _burner_top(2), 0.8)
	_check(_burns == before, "once cool, touching it is safe again")
	await _touch(_left, Vector3(0.0, 3.0, 2.0), 0.3)

	print("== 8. A hot pan burns, but its handle does not")
	_check(fl.temperature > 0.95 and _pan.temperature > 0.9, "front-left burner and pan are still hot")
	_stove.set_burner_level(1, 0.0)
	_pan.global_position = Vector3(1.2, 0.5, 0.6)
	_pan.linear_velocity = Vector3.ZERO
	_pan.angular_velocity = Vector3.ZERO
	await _seconds(1.5)
	_check(_pan.global_position.y < 0.2, "the pan fell to the floor away from the stove (y=%.2f)" % _pan.global_position.y)
	_check(_pan.temperature > 0.5, "the pan is still hot (%.2f)" % _pan.temperature)
	before = _burns
	await _touch(_right, _pan.to_global(Vector3(0.0, 0.03, 0.235)), 0.6)
	_check(_burns == before, "holding the pan by the handle is safe")
	await _touch(_right, _pan.to_global(Vector3(0.0, 0.04, 0.0)), 0.5)
	_check(_burns == before + 1, "touching the hot pan itself burns")
	await _touch(_right, Vector3(0.0, 3.0, 2.0), 1.0)
	await _seconds(8.0)
	_check(_pan.temperature < 0.45, "the pan cooled down (%.2f)" % _pan.temperature)
	before = _burns
	await _touch(_right, _pan.to_global(Vector3(0.0, 0.04, 0.0)), 0.6)
	_check(_burns == before, "a cold pan is safe")

	print("== 9. Everything off")
	_stove.set_burner_level(0, 0.6)
	_stove.set_burner_level(3, 1.0)
	_stove.turn_all_off()
	var all_off := true
	for i in 4:
		all_off = all_off and not _stove.get_burner(i).is_on and is_zero_approx(_stove.get_knob(i).hinge_position)
	_check(all_off, "turn_all_off switched every burner off and returned the knobs to 0")

	print("")
	if _failures == 0:
		print("ALL CHECKS PASSED")
	else:
		print("%d CHECK(S) FAILED" % _failures)
	get_tree().quit(_failures)
