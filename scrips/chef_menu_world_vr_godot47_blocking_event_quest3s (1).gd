extends Node

## Godot 4.7 + NPC TalkKit 2.2
## World-space VR menu for Godot 4.7 / NPC TalkKit 2.2 / Meta Quest 3S.
## Uses a BLOCKING TalkKit line event (Event ID plus Blocking enabled).
## Controller pointing uses direct ray/plane math, not physics collision layers.
## TalkKit pauses on the event; selecting a category replaces the paused conversation.

const MENU_EVENT: StringName = &"open_chef_menu"
const VIEWPORT_SIZE := Vector2i(1200, 900)
const PANEL_SIZE_METERS := Vector2(1.12, 0.84)

@export var talk_node_path: NodePath = ^"../TalkKit"
@export var xr_camera_path: NodePath
@export var right_controller_path: NodePath
@export var talk_area_path: NodePath = ^"../TalkArea"
@export var xr_button_action: StringName = &"ax_button"
@export var xr_trigger_float_action: StringName = &"trigger"
@export_range(0.1, 1.0, 0.05) var xr_trigger_threshold: float = 0.70
@export var debug_menu_key: Key = KEY_F9
@export var menu_height: float = 1.55
@export var menu_distance_from_chef: float = 0.70
@export var enable_desktop_mouse_fallback: bool = true
@export var controller_ray_local_direction: Vector3 = Vector3(0.0, 0.0, -1.0)
@export_range(1.0, 20.0, 0.5) var controller_ray_length: float = 8.0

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
var controller_ray: RayCast3D
var laser_instance: MeshInstance3D
var laser_mesh: ImmediateMesh
var laser_material: StandardMaterial3D

var _category_ids: Array[StringName] = []
var _menu_open := false
var _pointer_over_menu := false
var _pointer_position := Vector2.ZERO
var _mouse_inside_viewport := false
var _xr_trigger_was_down := false
var _last_xr_click_msec := 0
var _last_pointer_log_msec := 0
var _last_pointer_collider_id := 0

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

    # A blocking TalkKit event pauses the current conversation. In that state,
    # TalkKit accepts play(category_id) as the response to the event.
    # In Bienvenida line 2, keep Event ID=open_chef_menu and enable Blocking.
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

    # Build UI and runtime nodes only after Villager and its children have
    # completed _ready(). This avoids Godot's "parent is busy setting up
    # children" error when the controller is instanced as part of villager.tscn.
    print("[ChefMenuVR] TalkKit encontrado en: ", talk.get_path())
    print("[ChefMenuVR] Escuchando TalkKit.event_blocked para 'open_chef_menu' (Blocking activado).")
    call_deferred("_initialize_menu_runtime")


func _initialize_menu_runtime() -> void:
    if not is_inside_tree():
        return

    _build_world_menu()
    if ui_viewport == null or menu_anchor == null or category_container == null:
        push_error("[ChefMenuVR] No se pudo construir el menú 3D.")
        return

    _read_conversation_ids()
    _set_menu_visible(false)

    if right_controller != null:
        _setup_controller_pointer()
        print("[ChefMenuVR] Control derecho conectado: ", right_controller.get_path())
    else:
        push_warning("[ChefMenuVR] No encontré XRController3D derecho. Asigna RightHand en right_controller_path del Inspector.")

    if xr_camera != null:
        print("[ChefMenuVR] Cámara XR conectada: ", xr_camera.get_path())
    else:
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


func _unhandled_key_input(event: InputEvent) -> void:
    if event is InputEventKey and event.pressed and not event.echo and event.keycode == debug_menu_key:
        print("[ChefMenuVR] F9: prueba manual del panel 3D (sin depender del evento TalkKit).")
        if _menu_open:
            _set_menu_visible(false)
        else:
            _show_menu()
        get_viewport().set_input_as_handled()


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
    # _build_world_menu() is called deferred, after Villager has finished
    # entering the tree, so attaching the panel is now safe.
    npc.add_child(menu_anchor)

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



func _read_conversation_ids() -> void:
    if talk == null or category_container == null or status_label == null:
        push_error("[ChefMenuVR] No se pueden leer categorías: menú aún no inicializado.")
        return

    _category_ids.clear()
    for child in category_container.get_children():
        child.queue_free()

    var available_ids: Array[StringName] = []

    # Prefer the actual TalkConversation resources; this avoids guessing IDs
    # from their display labels. Keep list_conversations as a compatibility fallback.
    var conversation_resources: Variant = talk.get("conversations")
    if conversation_resources is Array:
        for conversation in conversation_resources:
            if conversation == null:
                continue
            var raw_id: Variant = conversation.get("conversation_id")
            if raw_id != null and not String(raw_id).strip_edges().is_empty():
                available_ids.append(StringName(raw_id))

    if available_ids.is_empty() and talk.has_method("list_conversations"):
        var listed: Variant = talk.call("list_conversations")
        if listed is Array:
            for raw_id in listed:
                available_ids.append(StringName(raw_id))

    print("[ChefMenuVR] IDs reales de TalkKit: ", available_ids)

    for conversation_id in available_ids:
        var normalized := _normalize_id(conversation_id)
        if normalized in ["bienvenida", "chef bienvenida", "greeting", "chef bienvenida"]:
            continue
        _category_ids.append(conversation_id)
        _add_category_button(conversation_id)

    if _category_ids.is_empty():
        status_label.text = "No se encontraron conversaciones de categorías. Revisa TalkKit."
        status_label.visible = true
        push_warning("[ChefMenuVR] No se encontraron categorías. IDs leídos: %s" % str(available_ids))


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


func _normalize_id(conversation_id: StringName) -> String:
    return String(conversation_id).strip_edges().to_lower().replace("_", " ")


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
    controller_ray.target_position = controller_ray_local_direction.normalized() * controller_ray_length
    # Used as a tracked pointer transform only. We calculate the panel hit
    # mathematically (ray vs QuadMesh plane), not through physics collision.
    controller_ray.enabled = false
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
    if not right_controller.input_float_changed.is_connected(_on_xr_float_changed):
        right_controller.input_float_changed.connect(_on_xr_float_changed)

    print("[ChefMenuVR] Escuchando XRController3D: button_pressed + input_float_changed.")
    print("[ChefMenuVR] Acción digital esperada: '%s'; acción analógica: '%s'." % [xr_button_action, xr_trigger_float_action])


func _place_menu_in_front_of_player() -> void:
    if menu_anchor == null:
        return
    var npc := get_parent() as Node3D
    if npc == null:
        return

    if xr_camera == null or not is_instance_valid(xr_camera):
        # Fallback: place it in front of the NPC using the NPC's local -Z.
        menu_anchor.global_transform = npc.global_transform * Transform3D(
            Basis.IDENTITY, Vector3(0.0, menu_height, -menu_distance_from_chef)
        )
        return

    var toward_player := xr_camera.global_position - npc.global_position
    toward_player.y = 0.0
    if toward_player.length_squared() < 0.001:
        toward_player = Vector3.FORWARD
    toward_player = toward_player.normalized()

    var panel_position := npc.global_position + Vector3.UP * menu_height + toward_player * menu_distance_from_chef
    var right_axis := Vector3.UP.cross(toward_player).normalized()
    var up_axis := toward_player.cross(right_axis).normalized()
    menu_anchor.global_transform = Transform3D(Basis(right_axis, up_axis, toward_player), panel_position)
    menu_surface.rotation = Vector3.ZERO


func _update_controller_pointer() -> void:
    if controller_ray == null or laser_instance == null or right_controller == null or menu_surface == null:
        return

    # Use an analytic ray/plane intersection instead of physics collision layers.
    # This is more reliable for a SubViewport panel rendered on a QuadMesh in XR.
    var ray_origin: Vector3 = controller_ray.global_position
    var local_dir := controller_ray_local_direction.normalized()
    var ray_direction: Vector3 = (controller_ray.global_transform.basis * local_dir).normalized()
    var panel_normal: Vector3 = menu_surface.global_transform.basis.z.normalized()
    var denominator := panel_normal.dot(ray_direction)

    var has_plane_hit := false
    var hit_inside_panel := false
    var hit_point := ray_origin + ray_direction * controller_ray_length

    if absf(denominator) > 0.0001:
        var distance := panel_normal.dot(menu_surface.global_position - ray_origin) / denominator
        if distance > 0.02 and distance <= controller_ray_length:
            has_plane_hit = true
            hit_point = ray_origin + ray_direction * distance
            var local_hit := menu_surface.to_local(hit_point)
            hit_inside_panel = (
                absf(local_hit.x) <= PANEL_SIZE_METERS.x * 0.5
                and absf(local_hit.y) <= PANEL_SIZE_METERS.y * 0.5
            )

    _pointer_over_menu = hit_inside_panel

    # Draw the laser to the panel when intersecting it; otherwise draw its full range.
    var laser_end_local := laser_instance.to_local(hit_point)
    laser_mesh.clear_surfaces()
    laser_mesh.surface_begin(Mesh.PRIMITIVE_LINES, laser_material)
    laser_mesh.surface_add_vertex(Vector3.ZERO)
    laser_mesh.surface_add_vertex(laser_end_local)
    laser_mesh.surface_end()
    laser_instance.visible = _menu_open

    if _pointer_over_menu:
        var pixel := _world_to_viewport(hit_point)
        if _is_valid_pixel(pixel):
            _pointer_position = pixel
            _send_mouse_motion(pixel)

    # Throttled diagnostics report whether the controller ray intersects the menu plane.
    var now := Time.get_ticks_msec()
    if _menu_open and now - _last_pointer_log_msec >= 1500:
        _last_pointer_log_msec = now
        if _pointer_over_menu:
            print("[ChefMenuVR] Láser sobre el panel 3D. Pixel: ", _pointer_position)
        elif has_plane_hit:
            var outside_local := menu_surface.to_local(hit_point)
            print("[ChefMenuVR] El rayo cruza el plano, pero fuera del panel. Coordenada local: ", outside_local)
        else:
            print("[ChefMenuVR] El rayo no cruza el plano del panel. Origen: ", ray_origin, " Dirección: ", ray_direction, " Normal panel: ", panel_normal)


func _on_xr_button_pressed(action_name: String) -> void:
    var action := String(action_name).to_lower()
    print("[ChefMenuVR] XR button_pressed recibido: '", action_name, "'.")
    if not _menu_open:
        return

    var is_expected := StringName(action_name) == xr_button_action
    var is_trigger_click := action.contains("trigger") and action.contains("click")
    if is_expected or is_trigger_click:
        _activate_menu_pointer("XR button: " + action_name)


func _on_xr_float_changed(action_name: String, value: float) -> void:
    var action := String(action_name).to_lower()
    if not _menu_open:
        _xr_trigger_was_down = value >= xr_trigger_threshold
        return

    var is_expected := StringName(action_name) == xr_trigger_float_action
    var is_trigger_axis := action.contains("trigger") and not action.contains("click")
    if not (is_expected or is_trigger_axis):
        return

    var down_now := value >= xr_trigger_threshold
    if down_now and not _xr_trigger_was_down:
        _activate_menu_pointer("XR analog trigger: " + action_name)
    _xr_trigger_was_down = down_now


func _activate_menu_pointer(source: String) -> void:
    var now := Time.get_ticks_msec()
    if now - _last_xr_click_msec < 220:
        return
    _last_xr_click_msec = now

    if not _menu_open:
        return
    if not _pointer_over_menu:
        print("[ChefMenuVR] Se recibió el gatillo (", source, ") pero el láser no apunta al menú.")
        return

    print("[ChefMenuVR] Click VR enviado al menú desde ", source)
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
    print("[ChefMenuVR] TalkKit.event_blocked recibido: '", event_id, "'.")
    if event_id != MENU_EVENT:
        print("[ChefMenuVR] Evento ignorado; esperaba '", MENU_EVENT, "'.")
        return

    if _menu_open:
        return

    print("[ChefMenuVR] Evento bloqueante correcto. TalkKit está pausado; abriendo menú.")
    # Do not call talk.stop() here. TalkKit is intentionally paused on this
    # blocking event, and play(category_id) must be called while it is blocked.
    call_deferred("_show_menu")


func _on_category_selected(conversation_id: StringName) -> void:
    print("[ChefMenuVR] Categoría seleccionada: '", conversation_id, "'.")

    if talk == null or not is_instance_valid(talk):
        push_error("[ChefMenuVR] No se puede iniciar la categoría: TalkKit no está disponible.")
        return

    # TalkKit refuses play() while another line is actively being read.
    # It accepts play() when the conversation is paused on a Blocking event,
    # which is exactly the state created by open_chef_menu.
    if talk.is_running() and not talk.is_blocked():
        if status_label != null:
            status_label.text = "La bienvenida sigue reproduciéndose. Activa Blocking en open_chef_menu."
            status_label.visible = true
        push_warning("[ChefMenuVR] TalkKit sigue leyendo una línea y no está bloqueado. Comprueba Blocking en Bienvenida, línea 2.")
        return

    var started: bool = talk.play(conversation_id)
    print("[ChefMenuVR] talk.play('%s') -> %s (running=%s, blocked=%s)" % [
        String(conversation_id), str(started), str(talk.is_running()), str(talk.is_blocked())
    ])

    if started:
        _set_menu_visible(false)
        if status_label != null:
            status_label.visible = false
    else:
        if status_label != null:
            status_label.text = "TalkKit no inició '%s'. Revisa el ID y valida esa conversación." % String(conversation_id)
            status_label.visible = true
        push_warning("[ChefMenuVR] TalkKit rechazó '%s'. IDs disponibles: %s" % [String(conversation_id), str(_category_ids)])


func _on_conversation_finished(conversation_id: StringName) -> void:
    if _category_ids.has(conversation_id):
        print("[ChefMenuVR] Terminó '%s'; vuelvo a mostrar el menú." % conversation_id)
        _show_menu()


func _on_close_pressed() -> void:
    _set_menu_visible(false)
    if talk != null and talk.is_running():
        talk.stop()
    _update_talk_area_gate()


func _show_menu() -> void:
    if menu_anchor == null:
        push_error("[ChefMenuVR] Llegó open_chef_menu, pero el panel todavía no está construido.")
        return
    _place_menu_in_front_of_player()
    _set_menu_visible(true)
    _update_talk_area_gate()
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
        if right_controller.input_float_changed.is_connected(_on_xr_float_changed):
            right_controller.input_float_changed.disconnect(_on_xr_float_changed)
