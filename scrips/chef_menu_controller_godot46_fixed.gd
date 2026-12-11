extends Node

## Add this script to a child Node of Villager (for example: ChefMenuController).
## It listens to TalkKit's event_triggered signal and opens a category menu.

const MENU_EVENT: StringName = &"open_chef_menu"
const RETURN_EVENT: StringName = &"return_chef_menu"

# These IDs match the conversation names shown in the user's TalkKit workspace.
# The conversation called "conversation" is displayed as "Técnicas culinarias".
const CATEGORY_IDS: Array[StringName] = [
	&"Alimentos",
	&"utensilios",
	&"conversation",
	&"Electrodomesticos",
	&"Higiene y seguridad",
]

const CATEGORY_LABELS: Array[String] = [
	"Alimentos",
	"Utensilios",
	"Técnicas culinarias",
	"Electrodomésticos",
	"Higiene y seguridad",
]

@export var talk_node_path: NodePath = ^"../TalkKit"

var talk: NPCTalkKit
var menu_layer: CanvasLayer
var menu_root: Control
var previous_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_VISIBLE


func _ready() -> void:
	talk = get_node_or_null(talk_node_path) as NPCTalkKit
	if talk == null:
		push_error("ChefMenuController: no se encontró NPCTalkKit en '%s'." % talk_node_path)
		return

	# TalkKit emits event_triggered(event_id, payload). A line pauses playback
	# when its event_blocking property is enabled.
	if not talk.event_triggered.is_connected(_on_event_triggered):
		talk.event_triggered.connect(_on_event_triggered)

	_build_menu()
	menu_root.hide()


func _build_menu() -> void:
	menu_layer = CanvasLayer.new()
	menu_layer.name = "ChefKnowledgeMenu"
	menu_layer.layer = 20
	add_child(menu_layer)

	menu_root = Control.new()
	menu_root.name = "MenuRoot"
	menu_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu_layer.add_child(menu_root)

	var backdrop := ColorRect.new()
	backdrop.name = "Backdrop"
	backdrop.color = Color(0.0, 0.0, 0.0, 0.62)
	backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu_root.add_child(backdrop)

	var center := CenterContainer.new()
	center.name = "Center"
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu_root.add_child(center)

	var panel := PanelContainer.new()
	panel.name = "MenuPanel"
	panel.custom_minimum_size = Vector2(460.0, 0.0)
	center.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 26)
	margin.add_theme_constant_override("margin_top", 24)
	margin.add_theme_constant_override("margin_right", 26)
	margin.add_theme_constant_override("margin_bottom", 24)
	panel.add_child(margin)

	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 11)
	margin.add_child(column)

	var title := Label.new()
	title.text = "CHEF INSTRUCTOR"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 25)
	column.add_child(title)

	var subtitle := Label.new()
	subtitle.text = "¿Qué te gustaría aprender hoy?"
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	column.add_child(subtitle)
	column.add_child(HSeparator.new())

	for index in CATEGORY_IDS.size():
		var conversation_id: StringName = CATEGORY_IDS[index]
		var button := Button.new()
		button.text = CATEGORY_LABELS[index]
		button.custom_minimum_size = Vector2(0.0, 48.0)
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(_on_category_selected.bind(conversation_id))
		column.add_child(button)


func _on_event_triggered(event_id: StringName, _payload: Variant) -> void:
	if event_id == MENU_EVENT or event_id == RETURN_EVENT:
		_show_menu()


func _on_category_selected(conversation_id: StringName) -> void:
	_hide_menu()
	# TalkKit accepts play() while paused on a blocking event.
	talk.play(conversation_id)


func _show_menu() -> void:
	if menu_root == null or menu_root.visible:
		return
	previous_mouse_mode = Input.mouse_mode
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	menu_root.show()


func _hide_menu() -> void:
	if menu_root == null or not menu_root.visible:
		return
	menu_root.hide()
	Input.mouse_mode = previous_mouse_mode
