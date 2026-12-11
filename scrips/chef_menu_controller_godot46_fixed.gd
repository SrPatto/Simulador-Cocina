extends Node

## Godot 4.6 + NPC TalkKit 2.2
## World-space VR menu: renders the existing category UI to a SubViewport,
## displays it on a QuadMesh near the chef, and forwards controller-ray clicks.

const MENU_EVENT: StringName = &"open_chef_menu"
const MENU_COLLISION_LAYER: int = 1 << 19
const VIEWPORT_SIZE := Vector2i(1200, 900)
const PANEL_SIZE_METERS := Vector2(1.12, 0.84)

@export var talk_node_path: NodePath = ^"../TalkKit"
@export var xr_camera_path: NodePath
@export var right_controller_path: NodePath
@export var talk_area_path: NodePath = ^"../TalkArea"
@export var xr_button_action: StringName = &"ax_button"
@export var menu_height: float = 1.55
@export var menu_distance_from_chef: float = 0.70
@export var enable_desktop_mouse_fallback: bool = true

var talk: NPCTalkKit
var xr_camera: Camera3D
var right_controller: XRController3D
var talk_area: Area3D
var _talk_area_initial_monitoring := true
var _talk_area_initial_input_action: StringName = &"ui_accept"
var _talk_area_input_gated := false

var ui_viewport: SubViewport
var ui_root: Control
var category_container: VBoxContainer
var status_label: Label

var menu_anchor: Node3D
var menu_surface: MeshInstance3D
var menu_hit_area: Area3D
var controller_ray: RayCast3D
var laser_instance: MeshInstance3D
var laser_mesh: ImmediateMesh
var laser_material: StandardMaterial3D

var _category_ids: Array[StringName] = []
var _menu_open := false
var _pointer_over_menu := false
var _pointer_position := Vector2.ZERO
var _mouse_inside_viewport := false

const COLOR_PANEL := Color(0.075, 0.095, 0.112, 0.98)
const COLOR_BORDER := Color(0.34, 0.39, 0.39, 1.0)
const COLOR_ACCENT := Color(0.91, 0.59, 0.27, 1.0)
const COLOR_TEXT := Color(0.96, 0.94, 0.88, 1.0)
const COLOR_MUTED := Color(0.69, 0.74, 0.75, 1.0)
const COLOR_BUTTON := Color(0.12, 0.15, 0.17, 1.0)
const COLOR_BUTTON_HOVER := Color(0.18, 0.22, 0.23, 1.0)
const COLOR_BUTTON_PRESSED := Color(0.23, 0.20, 0.16, 1.0)


func _ready() -> void:
	talk = get_node_or_null(talk_node_path) as NPCTalkKit
	if talk == null:
		push_error("[ChefMenuVR] No se encontró TalkKit en: %s" % talk_node_path)
		return

	if not talk.event_blocked.is_connected(_on_event_blocked):
		talk.event_blocked.connect(_on_event_blocked)
	if not talk.conversation_finished.is_connected(_on_conversation_finished):
		talk.conversation_finished.connect(_on_conversation_finished)

	xr_camera = get_node_or_null(xr_camera_path) as Camera3D
	if xr_camera == null:
		xr_camera = _find_xr_camera(get_tree().current_scene)
	if xr_camera == null:
		xr_camera = get_viewport().get_camera_3d()

	talk_area = get_node_or_null(talk_area_path) as Area3D
	if talk_area != null:
		_talk_area_initial_monitoring = talk_area.monitoring
		var saved_action: Variant = talk_area.get("input_action")
		if saved_action != null:
			_talk_area_initial_input_action = StringName(saved_action)
	else:
		push_warning("[ChefMenuVR] No encontré TalkArea en: %s" % talk_area_path)

	right_controller = get_node_or_null(right_controller_path) as XRController3D
	if right_controller == null:
		right_controller = _find_right_controller(get_tree().current_scene)

	_build_world_menu()
	_read_conversation_ids()
	_set_menu_visible(false)

	if right_controller != null:
		_setup_controller_pointer()
		print("[ChefMenuVR] Control derecho conectado: ", right_controller.get_path())
	else:
		push_warning("[ChefMenuVR] No encontré XRController3D derecho. Asigna RightHand en right_controller_path del Inspector.")

	if xr_camera == null:
		push_warning("[ChefMenuVR] No encontré XRCamera3D. Asigna la cámara XR en xr_camera_path del Inspector.")


func _process(_delta: float) -> void:
	_update_talk_area_gate()

	if not _menu_open:
		return

	if xr_camera == null or not is_instance_valid(xr_camera):
		xr_camera = get_node_or_null(xr_camera_path) as Camera3D
		if xr_camera == null:
			xr_camera = get_viewport().get_camera_3d()

	_place_menu_in_front_of_player()
	_update_controller_pointer()


func _input(event: InputEvent) -> void:
	if not enable_desktop_mouse_fallback or not _menu_open or xr_camera == null:
		return

	if event is InputEventMouseMotion:
		var mouse_event := event as InputEventMouseMotion
		var pixel := _mouse_ray_to_menu(mouse_event.position)
		if _is_valid_pixel(pixel):
			_send_mouse_motion(pixel)

	elif event is InputEventMouseButton:
		var button_event := event as InputEventMouseButton
		if button_event.button_index == MOUSE_BUTTON_LEFT and button_event.pressed:
			var pixel := _mouse_ray_to_menu(button_event.position)
			if _is_valid_pixel(pixel):
				_send_mouse_motion(pixel)
				_send_mouse_click(pixel)


func _find_xr_camera(root: Node) -> Camera3D:
	if root == null:
		return null
	if root is XRCamera3D:
		return root as Camera3D
	for child in root.get_children():
		var found := _find_xr_camera(child)
		if found != null:
			return found
	return null


func _find_right_controller(root: Node) -> XRController3D:
	if root == null:
		return null
	if root is XRController3D and String(root.name).to_lower().contains("right"):
		return root as XRController3D
	for child in root.get_children():
		var found := _find_right_controller(child)
		if found != null:
			return found
	return null


func _build_world_menu() -> void:
	# The SubViewport renders the 2D controls to a texture.
	ui_viewport = SubViewport.new()
	ui_viewport.name = "ChefMenuSubViewport"
	ui_viewport.size = VIEWPORT_SIZE
	ui_viewport.transparent_bg = true
	ui_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	ui_viewport.gui_disable_input = false
	add_child(ui_viewport)

	ui_root = Control.new()
	ui_root.name = "ChefMenuUI"
	ui_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	ui_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_viewport.add_child(ui_root)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui_root.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(920.0, 0.0)
	panel.add_theme_stylebox_override("panel", _make_style(
		COLOR_PANEL, COLOR_BORDER, 24, 3, Color(0.0, 0.0, 0.0, 0.45), 18
	))
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 34)
	margin.add_theme_constant_override("margin_top", 28)
	margin.add_theme_constant_override("margin_right", 34)
	margin.add_theme_constant_override("margin_bottom", 28)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 12)
	margin.add_child(column)

	var eyebrow := Label.new()
	eyebrow.text = "ACADEMIA DE COCINA"
	eyebrow.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	eyebrow.add_theme_color_override("font_color", COLOR_ACCENT)
	eyebrow.add_theme_font_size_override("font_size", 18)
	column.add_child(eyebrow)

	var title := Label.new()
	title.text = "CHEF INSTRUCTOR"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_color_override("font_color", COLOR_TEXT)
	title.add_theme_font_size_override("font_size", 42)
	column.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "¿Qué te gustaría aprender hoy?"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_color_override("font_color", COLOR_MUTED)
	subtitle.add_theme_font_size_override("font_size", 24)
	column.add_child(subtitle)
	column.add_child(_make_separator())

	var section := Label.new()
	section.text = "SELECCIONA UN TEMA"
	section.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	section.add_theme_color_override("font_color", COLOR_ACCENT)
	section.add_theme_font_size_override("font_size", 17)
	column.add_child(section)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0.0, 390.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.mouse_filter = Control.MOUSE_FILTER_PASS
	column.add_child(scroll)

	category_container = VBoxContainer.new()
	category_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	category_container.add_theme_constant_override("separation", 10)
	scroll.add_child(category_container)

	status_label = Label.new()
	status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	status_label.add_theme_color_override("font_color", COLOR_ACCENT)
	status_label.add_theme_font_size_override("font_size", 16)
	status_label.visible = false
	column.add_child(status_label)

	column.add_child(_make_separator())

	var close_button := Button.new()
	close_button.text = "VOLVER A LA COCINA"
	close_button.custom_minimum_size.y = 62.0
	close_button.add_theme_font_size_override("font_size", 19)
	close_button.add_theme_stylebox_override("normal", _make_style(
		Color(0.10, 0.12, 0.13, 1.0), COLOR_BORDER, 12, 2
	))
	close_button.add_theme_stylebox_override("hover", _make_style(
		COLOR_BUTTON_HOVER, COLOR_ACCENT, 12, 2
	))
	close_button.add_theme_stylebox_override("pressed", _make_style(
		COLOR_BUTTON_PRESSED, COLOR_ACCENT, 12, 2
	))
	close_button.pressed.connect(_on_close_pressed)
	column.add_child(close_button)

	# A Node3D sibling of the controller script, parented to the Villager.
	var npc := get_parent() as Node3D
	if npc == null:
		push_error("[ChefMenuVR] ChefMenuController debe ser hijo de Villager (Node3D).")
		return

	menu_anchor = Node3D.new()
	menu_anchor.name = "ChefMenuWorldPanel"
	# Villager may still be adding its children while this script enters _ready().
	# Defer attaching the new 3D panel to avoid "Parent node is busy".
	npc.call_deferred("add_child", menu_anchor)

	menu_surface = MeshInstance3D.new()
	menu_surface.name = "MenuQuad"
	var quad := QuadMesh.new()
	quad.size = PANEL_SIZE_METERS
	menu_surface.mesh = quad
	# The menu anchor basis is built with local +Z facing the player.
	menu_surface.rotation = Vector3.ZERO
	menu_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.albedo_texture = ui_viewport.get_texture()
	material.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	menu_surface.material_override = material
	menu_anchor.add_child(menu_surface)

	# Dedicated Area3D layer, so the controller ray doesn't hit kitchen objects.
	menu_hit_area = Area3D.new()
	menu_hit_area.name = "MenuHitArea"
	menu_hit_area.collision_layer = MENU_COLLISION_LAYER
	menu_hit_area.collision_mask = 0
	menu_hit_area.monitoring = false
	menu_hit_area.monitorable = true
	menu_anchor.add_child(menu_hit_area)

	var hit_shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(PANEL_SIZE_METERS.x, PANEL_SIZE_METERS.y, 0.10)
	hit_shape.shape = box
	menu_hit_area.add_child(hit_shape)


func _read_conversation_ids() -> void:
	_category_ids.clear()
	for child in category_container.get_children():
		child.queue_free()

	var available_ids: Array[StringName] = talk.list_conversations()
	print("[ChefMenuVR] Conversaciones TalkKit: ", available_ids)

	for conversation_id in available_ids:
		var normalized := String(conversation_id).strip_edges().to_lower().replace("_", " ")
		if normalized in ["bienvenida", "chef bienvenida", "greeting", "chef bienvenida"]:
			continue
		_category_ids.append(conversation_id)
		_add_category_button(conversation_id)

	if _category_ids.is_empty():
		status_label.text = "No se encontraron categorías en TalkKit."
		status_label.visible = true
		push_warning("[ChefMenuVR] No hay conversaciones de categoría.")


func _add_category_button(conversation_id: StringName) -> void:
	var data := _category_presentation(conversation_id)
	var button := Button.new()
	button.custom_minimum_size = Vector2(0.0, 66.0)
	button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	button.focus_mode = Control.FOCUS_ALL
	button.add_theme_font_size_override("font_size", 22)
	button.add_theme_color_override("font_color", COLOR_TEXT)
	button.add_theme_color_override("font_hover_color", COLOR_TEXT)
	button.add_theme_stylebox_override("normal", _make_style(
		COLOR_BUTTON, COLOR_BORDER, 12, 2
	))
	button.add_theme_stylebox_override("hover", _make_style(
		COLOR_BUTTON_HOVER, COLOR_ACCENT, 12, 2
	))
	button.add_theme_stylebox_override("pressed", _make_style(
		COLOR_BUTTON_PRESSED, COLOR_ACCENT, 12, 2
	))
	button.text = "%s    %s" % [String(data["mark"]), String(data["title"])]
	button.pressed.connect(_on_category_selected.bind(conversation_id))
	category_container.add_child(button)


func _category_presentation(conversation_id: StringName) -> Dictionary:
	var normalized := String(conversation_id).strip_edges().to_lower().replace("_", " ")
	match normalized:
		"alimentos", "chef alimentos":
			return {"title": "Alimentos", "mark": "A"}
		"utensilios", "utensilios de cocina", "chef utensilios":
			return {"title": "Utensilios", "mark": "U"}
		"conversation", "tecnicas", "técnicas", "tecnicas culinarias", "técnicas culinarias", "chef tecnicas":
			return {"title": "Técnicas culinarias", "mark": "T"}
		"electrodomesticos", "electrodomésticos", "chef electrodomesticos":
			return {"title": "Electrodomésticos", "mark": "E"}
		"higiene y seguridad", "chef higiene":
			return {"title": "Higiene y seguridad", "mark": "H"}
		_:
			var fallback := normalized.capitalize()
			return {"title": fallback, "mark": fallback.substr(0, 1).to_upper()}


func _make_separator() -> ColorRect:
	var separator := ColorRect.new()
	separator.color = Color(0.27, 0.32, 0.33, 1.0)
	separator.custom_minimum_size = Vector2(0.0, 2.0)
	return separator


func _make_style(background: Color, border: Color, radius: int, border_width: int,
		shadow: Color = Color(0, 0, 0, 0), shadow_size: int = 0) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = background
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(radius)
	style.shadow_color = shadow
	style.shadow_size = shadow_size
	style.shadow_offset = Vector2(0.0, 6.0)
	style.content_margin_left = 16.0
	style.content_margin_right = 16.0
	style.content_margin_top = 10.0
	style.content_margin_bottom = 10.0
	return style


func _update_talk_area_gate() -> void:
	if talk_area == null or not is_instance_valid(talk_area):
		return

	# TalkInteractionArea3D keeps a list of bodies already inside its range.
	# Turning Area3D.monitoring off alone does NOT stop its input callback, so
	# it could call play() again when the player presses the trigger to advance
	# a line or select a menu item. Gate input as well as physics monitoring.
	var should_disable := _menu_open or (talk != null and talk.is_running())
	var wanted_monitoring := _talk_area_initial_monitoring and not should_disable
	if talk_area.monitoring != wanted_monitoring:
		talk_area.set_deferred("monitoring", wanted_monitoring)

	if should_disable == _talk_area_input_gated:
		return

	_talk_area_input_gated = should_disable
	if should_disable:
		# Disable both Godot input callbacks and replace the action with an
		# action that is not mapped, covering TalkArea variants that listen to
		# unhandled input or to an XR button signal.
		talk_area.set_process_input(false)
		talk_area.set_process_unhandled_input(false)
		talk_area.set("input_action", &"__chef_dialogue_locked")
	else:
		talk_area.set("input_action", _talk_area_initial_input_action)
		talk_area.set_process_input(true)
		talk_area.set_process_unhandled_input(true)


func _setup_controller_pointer() -> void:
	if right_controller == null:
		return

	controller_ray = RayCast3D.new()
	controller_ray.name = "ChefMenuRay"
	controller_ray.target_position = Vector3(0.0, 0.0, -8.0)
	controller_ray.collision_mask = MENU_COLLISION_LAYER
	controller_ray.collide_with_areas = true
	controller_ray.collide_with_bodies = false
	controller_ray.enabled = true
	right_controller.call_deferred("add_child", controller_ray)

	laser_mesh = ImmediateMesh.new()
	laser_instance = MeshInstance3D.new()
	laser_instance.name = "ChefMenuLaser"
	laser_instance.mesh = laser_mesh
	laser_material = StandardMaterial3D.new()
	laser_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	laser_material.albedo_color = COLOR_ACCENT
	laser_instance.material_override = laser_material
	right_controller.call_deferred("add_child", laser_instance)
	laser_instance.visible = false

	if not right_controller.button_pressed.is_connected(_on_xr_button_pressed):
		right_controller.button_pressed.connect(_on_xr_button_pressed)


func _place_menu_in_front_of_player() -> void:
	if menu_anchor == null or xr_camera == null:
		return
	var npc := get_parent() as Node3D
	if npc == null:
		return

	var toward_player := xr_camera.global_position - npc.global_position
	toward_player.y = 0.0
	if toward_player.length_squared() < 0.001:
		toward_player = Vector3.FORWARD
	toward_player = toward_player.normalized()

	var panel_position := npc.global_position + Vector3.UP * menu_height + toward_player * menu_distance_from_chef
	# Build a basis where local +Z faces the player and local +X is screen-right.
	# This keeps the QuadMesh texture readable (not mirrored) from the headset.
	var right_axis := Vector3.UP.cross(toward_player).normalized()
	var up_axis := toward_player.cross(right_axis).normalized()
	menu_anchor.global_transform = Transform3D(Basis(right_axis, up_axis, toward_player), panel_position)
	menu_surface.rotation = Vector3.ZERO


func _update_controller_pointer() -> void:
	if controller_ray == null or laser_instance == null:
		return

	controller_ray.force_raycast_update()
	_pointer_over_menu = controller_ray.is_colliding() and controller_ray.get_collider() == menu_hit_area

	var laser_end := controller_ray.target_position
	if controller_ray.is_colliding():
		laser_end = right_controller.to_local(controller_ray.get_collision_point())

	laser_mesh.clear_surfaces()
	laser_mesh.surface_begin(Mesh.PRIMITIVE_LINES, laser_material)
	laser_mesh.surface_add_vertex(Vector3.ZERO)
	laser_mesh.surface_add_vertex(laser_end)
	laser_mesh.surface_end()
	laser_instance.visible = _menu_open

	if _pointer_over_menu:
		var pixel := _world_to_viewport(controller_ray.get_collision_point())
		if _is_valid_pixel(pixel):
			_pointer_position = pixel
			_send_mouse_motion(pixel)


func _on_xr_button_pressed(action_name: String) -> void:
	if StringName(action_name) != xr_button_action:
		return
	if not _menu_open or not _pointer_over_menu:
		return
	_send_mouse_click(_pointer_position)


func _world_to_viewport(world_point: Vector3) -> Vector2:
	if menu_surface == null or ui_viewport == null:
		return Vector2(-1.0, -1.0)
	var local_point := menu_surface.to_local(world_point)
	if absf(local_point.x) > PANEL_SIZE_METERS.x * 0.5 or absf(local_point.y) > PANEL_SIZE_METERS.y * 0.5:
		return Vector2(-1.0, -1.0)

	var x := (local_point.x / PANEL_SIZE_METERS.x + 0.5) * float(VIEWPORT_SIZE.x)
	var y := (0.5 - local_point.y / PANEL_SIZE_METERS.y) * float(VIEWPORT_SIZE.y)
	return Vector2(x, y)


func _mouse_ray_to_menu(screen_position: Vector2) -> Vector2:
	if xr_camera == null or menu_surface == null:
		return Vector2(-1.0, -1.0)
	var ray_origin := xr_camera.project_ray_origin(screen_position)
	var ray_direction := xr_camera.project_ray_normal(screen_position)
	var normal := menu_surface.global_transform.basis.z.normalized()
	var plane := Plane(normal, normal.dot(menu_surface.global_position))
	var hit: Variant = plane.intersects_ray(ray_origin, ray_direction)
	if hit == null:
		return Vector2(-1.0, -1.0)
	return _world_to_viewport(hit as Vector3)


func _send_mouse_motion(pixel: Vector2) -> void:
	if ui_viewport == null:
		return
	if not _mouse_inside_viewport:
		ui_viewport.notify_mouse_entered()
		_mouse_inside_viewport = true
	var event := InputEventMouseMotion.new()
	event.position = pixel
	event.global_position = pixel
	ui_viewport.push_input(event, true)


func _send_mouse_click(pixel: Vector2) -> void:
	if ui_viewport == null or not _is_valid_pixel(pixel):
		return
	_send_mouse_motion(pixel)

	var press := InputEventMouseButton.new()
	press.button_index = MOUSE_BUTTON_LEFT
	press.pressed = true
	press.position = pixel
	press.global_position = pixel
	ui_viewport.push_input(press, true)

	var release := InputEventMouseButton.new()
	release.button_index = MOUSE_BUTTON_LEFT
	release.pressed = false
	release.position = pixel
	release.global_position = pixel
	ui_viewport.push_input(release, true)


func _is_valid_pixel(pixel: Vector2) -> bool:
	return pixel.x >= 0.0 and pixel.y >= 0.0 and pixel.x <= float(VIEWPORT_SIZE.x) and pixel.y <= float(VIEWPORT_SIZE.y)


func _on_event_blocked(event_id: StringName, _payload: Variant) -> void:
	print("[ChefMenuVR] Evento bloqueante: ", event_id)
	if event_id == MENU_EVENT:
		_show_menu()


func _on_category_selected(conversation_id: StringName) -> void:
	print("[ChefMenuVR] Seleccionaste: ", conversation_id)
	if talk.is_running() and not talk.is_blocked():
		status_label.text = "Espera a que termine el diálogo actual."
		status_label.visible = true
		return

	var started: bool = talk.play(conversation_id)
	print("[ChefMenuVR] play('%s') = %s" % [conversation_id, started])
	if started:
		_set_menu_visible(false)
	else:
		status_label.text = "No se pudo iniciar '%s'. Revisa su ID y validación." % String(conversation_id)
		status_label.visible = true
		push_warning("[ChefMenuVR] IDs disponibles: %s" % str(talk.list_conversations()))


func _on_conversation_finished(conversation_id: StringName) -> void:
	if _category_ids.has(conversation_id):
		print("[ChefMenuVR] Terminó '%s'; vuelvo a mostrar el menú." % conversation_id)
		_show_menu()


func _on_close_pressed() -> void:
	_set_menu_visible(false)
	if talk != null and talk.is_running():
		talk.stop()


func _show_menu() -> void:
	if menu_anchor == null:
		return
	if talk_area != null:
		talk_area.set_deferred("monitoring", false)
	_place_menu_in_front_of_player()
	_set_menu_visible(true)
	print("[ChefMenuVR] Menú flotante visible.")


func _set_menu_visible(value: bool) -> void:
	_menu_open = value
	if menu_anchor != null:
		menu_anchor.visible = value
	if laser_instance != null:
		laser_instance.visible = value
	if not value and ui_viewport != null and _mouse_inside_viewport:
		ui_viewport.notify_mouse_exited()
		_mouse_inside_viewport = false
	_pointer_over_menu = false


func _on_conversation_invalidated() -> void:
	status_label.text = "La conversación seleccionada no es válida."
	status_label.visible = true


func _exit_tree() -> void:
	if right_controller != null and is_instance_valid(right_controller):
		if right_controller.button_pressed.is_connected(_on_xr_button_pressed):
			right_controller.button_pressed.disconnect(_on_xr_button_pressed)
