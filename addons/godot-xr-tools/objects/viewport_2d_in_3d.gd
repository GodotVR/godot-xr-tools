@tool
class_name XRToolsViewport2DIn3D
extends Node3D

## XR Tools Viewport 2D in 3D
##
## This script manages a 2D scene rendered as a texture on a 3D quad.
## Pointer and keyboard input are mapped into the 2D scene.


## Emitted from an [XRToolsFunctionPointer]
signal pointer_event(event: XRToolsPointerEvent)


## Transparency
enum TransparancyMode {
	OPAQUE,				## Render opaque
	TRANSPARENT,		## Render transparent
	SCISSOR,			## Render using alpha-scissor
}

## How often the viewport updates
enum UpdateMode {
	UPDATE_ONCE, 		## Update once (redraw triggered if set again to UPDATE_ONCE)
	UPDATE_ALWAYS,		## Update on every frame
	UPDATE_THROTTLED,	## Update at throttled rate
}


# The following dirty flags are private (leading _) to suppress them in the
# generated documentation. Unfortunately, gdlint complains on private constants
# (see https://github.com/Scony/godot-gdscript-toolkit/issues/223). Until this
# is fixed, we suppress the rule.
# gdlint: disable=constant-name

# State dirty flags
const _DIRTY_NONE			:= 0x0000	# Everything up to date
const _DIRTY_MATERIAL		:= 0x0001	# Material needs update
const _DIRTY_SCENE			:= 0x0002	# Scene needs update
const _DIRTY_SIZE			:= 0x0004	# Viewport size needs update
const _DIRTY_ALBEDO			:= 0x0008	# Albedo texture needs update
const _DIRTY_UPDATE			:= 0x0010	# Update mode needs update
const _DIRTY_TRANSPARENCY	:= 0x0020	# Transparency needs update
const _DIRTY_ALPHA_SCISSOR	:= 0x0040	# Alpha scissor needs update
const _DIRTY_UNSHADED		:= 0x0080	# Shade mode needs update
const _DIRTY_FILTERED		:= 0x0100	# Filter mode needs update
const _DIRTY_SURFACE		:= 0x0200	# Surface material needs update
const _DIRTY_REDRAW			:= 0x0400	# Redraw required
const _DIRTY_ALL			:= 0x07FF	# All dirty

## Default layer of 1:static-world, 21:pointable, 23:ui-objects
const DEFAULT_LAYER := 0b0000_0000_0101_0000_0000_0000_0000_0001


# Physics properties
@export_group("Physics")

## How big the screen is in physical space
@export var screen_size := Vector2(3.0, 2.0): set = set_screen_size

## Whether the viewport can be collided with
@export var enabled := true: set = set_enabled

## Layer that the 3D quad lies in
@export_flags_3d_physics var collision_layer := DEFAULT_LAYER:
	set = set_collision_layer

# Content properties
@export_group("Content")

## Scene to display in the viewport
@export var scene: PackedScene: set = set_scene

## How much of the scene to display in the viewport
@export var viewport_size := Vector2(300.0, 200.0):set = set_viewport_size

## How often we should update the viewport
@export var update_mode := UpdateMode.UPDATE_ALWAYS: set = set_update_mode

## How many frames per second the viewport can display
@export_custom(PROPERTY_HINT_NONE, "suffix:fps") var throttle_fps := 30.0

# Input properties
@export_group("Input")

## Whether to allow the viewport to parse physical keyboard input
@export var input_keyboard := true

## Whether to allow the viewport to parse gamepad input
@export var input_gamepad := false

# Rendering properties
@export_group("Rendering")

## Custom material to use for the 3D quad that displays the viewport
@export var material: StandardMaterial3D = null: set = set_material

## Type of transparency to use for the 3D quad
var transparent := TransparancyMode.TRANSPARENT: set = set_transparent

## Alpha Scissor Threshold for the 3D quad[br][br]
## [b]Note[/b]: ignored when custom material is provided
var alpha_scissor_threshold := 0.25: set = set_alpha_scissor_threshold

## Whether the 3D quad should be unshaded[br][br]
## [b]Note[/b]: ignored when custom material is provided
var unshaded := false: set = set_unshaded

## Whether the 3D quad should use linear filtering instead of nearest[br][br]
## [b]Note[/b]: ignored when custom material is provided
var filter := true: set = set_filter

var is_ready := false
var scene_node: Node
var scene_properties_keys: PackedStringArray = []
var scene_properties: Array[Dictionary] = []
# Needed to apply custom properties of the scene before it is instanced,
# as these are set on ready. But, at this point in time,
# the scene is not instanced yet.
var scene_proxy_configuration: Dictionary = {}
var viewport_texture: ViewportTexture
var time_since_last_update := 0.0

var _screen_material: StandardMaterial3D
var _dirty := _DIRTY_ALL


@onready var _collider: CollisionShape3D = $StaticBody3D/CollisionShape3D
@onready var _screen: MeshInstance3D = $Screen
@onready var _static_body: StaticBody3D = $StaticBody3D
@onready var _viewport: SubViewport = $Viewport


# When the node enters the scene tree for the first time.
func _ready() -> void:
	is_ready = true

	# Listen for pointer events on the screen body
	_static_body.connect("pointer_event", _on_pointer_event)

	# Update enabled based on visibility
	visibility_changed.connect(_on_visibility_changed)

	# Apply physics properties
	_update_screen_size()
	_update_enabled()
	_update_collision_layer()

	# Update the render objects
	await RenderingServer.frame_post_draw
	await get_tree().process_frame
	_update_render()


# Processes events
func _process(delta: float) -> void:
	# Process screen refreshing
	if Engine.is_editor_hint():
		# Perform periodic material refreshes to handle the user modifying the
		# material properties in the editor
		time_since_last_update += delta
		if time_since_last_update > 1.0:
			time_since_last_update = 0.0
			# Trigger material refresh
			_dirty = _DIRTY_MATERIAL
			_update_render()
	elif update_mode == UpdateMode.UPDATE_THROTTLED:
		# Perform throttled updates of the viewport
		var frame_time := 1.0 / throttle_fps
		time_since_last_update += delta
		if time_since_last_update > frame_time:
			time_since_last_update = 0.0
			# Trigger update
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
	else:
		# This is no longer needed
		set_process(false)


# Gets custom properties of the child scene
func _get(property: StringName) -> Variant:
	if scene_properties_keys.has(property):
		var return_value: Variant = null

		# If our scene is already instanced then get the property directly
		if is_instance_valid(scene_node):
			return_value = scene_node.get(property)
		# If it is not instanced, we use the proxy configuration
		elif scene_proxy_configuration.has(property):
			return_value = scene_proxy_configuration[property]

		# Special handling is required for NodePaths, as they are relative to the scene
		if return_value is NodePath and not return_value.is_absolute():
			var path_string := str(return_value)
			# Remove the additional leading ../../
			return_value = NodePath(path_string.substr(6, -1))

		return return_value
	# Keep normal behaviour
	return null


# Provides custom property information
func _get_property_list() -> Array[Dictionary]:
	# Select visibility of properties
	var show_transparency := not material
	var show_alpha_scissor := (
			not material
			and transparent == TransparancyMode.SCISSOR
	)
	var show_unshaded := not material
	var show_filter := not material

	var extra_properties: Array[Dictionary] = [
		{
			name = "Rendering",
			type = TYPE_NIL,
			usage = PROPERTY_USAGE_GROUP,
		},
		{
			name = "transparent",
			type = TYPE_BOOL,
			usage = (
					PROPERTY_USAGE_DEFAULT
					if show_transparency
					else PROPERTY_USAGE_NO_EDITOR
			),
		},
		{
			name = "alpha_scissor_threshold",
			type = TYPE_FLOAT,
			usage = (
					PROPERTY_USAGE_DEFAULT
					if show_alpha_scissor
					else PROPERTY_USAGE_NO_EDITOR
			),
			hint = PROPERTY_HINT_RANGE,
			hint_string = "0.0,1.0",
		},
		{
			name = "unshaded",
			type = TYPE_BOOL,
			usage = (
					PROPERTY_USAGE_DEFAULT
					if show_unshaded
					else PROPERTY_USAGE_NO_EDITOR
			),
		},
		{
			name = "filter",
			type = TYPE_BOOL,
			usage = (
					PROPERTY_USAGE_DEFAULT
					if show_filter
					else PROPERTY_USAGE_NO_EDITOR
			),
		},
		# Store the scene property keys on the disk, so that,
		# even before the scene is loaded,
		# we know about the custom properties
		{
			name = "scene_properties_keys",
			type = TYPE_PACKED_STRING_ARRAY,
			usage = PROPERTY_USAGE_NO_EDITOR | PROPERTY_USAGE_STORAGE,
		},
	]

	# Add all the custom properties of the subscene so they show up in the editor
	if scene_properties_keys.size() > 0:
		extra_properties.append_array(scene_properties)

	return extra_properties


# Handles input events
func _input(event: InputEvent) -> void:
	# Map keyboard events to the viewport if enabled
	if input_keyboard and (
			event is InputEventKey
			or event is InputEventShortcut
	):
		_viewport.push_input(event)
		return

	# Map gamepad events to the viewport if enable
	if input_gamepad and (
			event is InputEventJoypadButton
			or event is InputEventJoypadMotion
			# This should later include gyroscope and accelerometer events
	):
		_viewport.push_input(event)
		return


# Allows revert of custom properties
func _property_can_revert(property: StringName) -> bool:
	match property:
		"alpha_scissor_threshold":
			return true
		"unshaded":
			return true
		"filter":
			return true
		_:
			return false


# Provides revert values for custom properties
func _property_get_revert(property: StringName) -> Variant:
	match property:
		"alpha_scissor_threshold":
			return 0.25
		"unshaded":
			return false
		"filter":
			return true
		_:
			return null


# Sets custom properties of the child scene
func _set(property: StringName, value: Variant) -> bool:
	if scene_properties_keys.has(property):
		# Special handling is required for NodePaths, as they are relative to the scene
		if value is NodePath and not value.is_absolute():
			# Add the additional leading ../../
			value = NodePath("../../" + str(value))

		# If our scene is already instanced then set the property directly
		if is_instance_valid(scene_node):
			scene_node.set(property, value)
		# If it is not instanced yet, store it to the proxy configuration,
		# which will get applied on scene load
		else:
			scene_proxy_configuration[property] = value

		return true
	# Keep normal behaviour
	return false


## Connects a 2D scene signal
func connect_scene_signal(
		which: String,
		callback: Callable,
		flags: int = 0,
) -> void:
	if scene_node:
		scene_node.connect(which, callback, flags)


## Gets the 2D scene instance
func get_scene_instance() -> Node:
	return scene_node


## Adds support for [method is_xr_class] on XRTools classes
func is_xr_class(xr_name: String) -> bool:
	return xr_name == "XRToolsViewport2DIn3D"


## Set the alpha scissor threshold of the 3D quad
func set_alpha_scissor_threshold(new_threshold: float) -> void:
	alpha_scissor_threshold = new_threshold
	_dirty |= _DIRTY_ALPHA_SCISSOR
	if is_ready:
		_update_render()


## Sets collision layer of the 3D quad
func set_collision_layer(new_layer: int) -> void:
	collision_layer = new_layer
	if is_ready:
		_update_collision_layer()


## Sets whether collision is enabled
func set_enabled(is_enabled: bool) -> void:
	enabled = is_enabled
	if is_ready:
		_update_enabled()


## Sets whether the 3D quad should use linear filtering instead of nearest
func set_filter(new_filter: bool) -> void:
	filter = new_filter
	_dirty |= _DIRTY_FILTERED
	if is_ready:
		_update_render()


## Sets custom material for the 3D quad
func set_material(new_material: StandardMaterial3D) -> void:
	material = new_material
	notify_property_list_changed()

	# Discard our screen material, _update_render will create a new one.
	_screen_material = null

	_dirty |= _DIRTY_MATERIAL
	if is_ready:
		_update_render()


## Sets scene for the viewport to render
func set_scene(new_scene: PackedScene) -> void:
	scene = new_scene
	_dirty |= _DIRTY_SCENE
	if is_ready:
		_update_render()


## Sets size of the 3D quad
func set_screen_size(new_size: Vector2) -> void:
	screen_size = new_size
	if is_ready:
		_update_screen_size()


## Sets transparency of the 3D quad
func set_transparent(new_transparent: TransparancyMode) -> void:
	transparent = new_transparent
	notify_property_list_changed()
	_dirty |= _DIRTY_TRANSPARENCY
	if is_ready:
		_update_render()


## Sets whether the 3D quad is unshaded
func set_unshaded(new_unshaded: bool) -> void:
	unshaded = new_unshaded
	_dirty |= _DIRTY_UNSHADED
	if is_ready:
		_update_render()


## Sets how often the viewport should update
func set_update_mode(new_update_mode: UpdateMode) -> void:
	update_mode = new_update_mode
	_dirty |= _DIRTY_UPDATE
	if is_ready:
		_update_render()


## Set how much of the scene that the viewport should render
func set_viewport_size(new_size: Vector2) -> void:
	viewport_size = new_size
	_dirty |= _DIRTY_SIZE
	if is_ready:
		_update_render()


# Handles pointer event from screen-body
func _on_pointer_event(event: XRToolsPointerEvent) -> void:
	pointer_event.emit(event)


# Handles visibility changes
func _on_visibility_changed() -> void:
	# Fire visibility changed in scene
	if scene_node:
		scene_node.propagate_notification(
			CanvasItem.NOTIFICATION_VISIBILITY_CHANGED)

	# Update collision and rendering based on visibility
	_update_enabled()
	_dirty |= _DIRTY_UPDATE
	_update_render()


# Updates the collision layers of the 3D quad
func _update_collision_layer() -> void:
	_static_body.collision_layer = collision_layer


# Updates whether collision for the 3D quad is enable3d
func _update_enabled() -> void:
	if Engine.is_editor_hint():
		return

	_collider.disabled = (
			not enabled
			or not is_visible_in_tree()
	)


# Processes the render dirty flags and performs the minimal number of updates
# to get the render objects into the correct state.
func _update_render() -> void:
	# Handle material change
	if _dirty & _DIRTY_MATERIAL:
		_dirty &= ~_DIRTY_MATERIAL

		if material:
			# We can't use our material directly because each instance uses
			# it's own ViewportTexture. So we duplicate our material.
			if not _screen_material:
				_screen_material = material.duplicate()
			else:
				# We should only get here if we're in our editor.
				# We can't detect when our material changes,
				# so we need to check for changed properties.
				for property: Dictionary in ClassDB.class_get_property_list(
						"BaseMaterial3D",
						true,
				):
					# If any of the material properties we don't manage changed,
					# update them.
					if property.name != "albedo_texture":
						var was_value = _screen_material.get(property.name)
						var new_value = material.get(property.name)
						if was_value != new_value:
							_screen_material.set(property.name, new_value)
		elif not _screen_material:
			# Create new local material
			_screen_material = StandardMaterial3D.new()

			# Disable culling
			_screen_material.cull_mode = StandardMaterial3D.CULL_DISABLED

			# Ensure local material is configured
			_dirty |= (
					_DIRTY_TRANSPARENCY
					| _DIRTY_ALPHA_SCISSOR
					| _DIRTY_UNSHADED
					| _DIRTY_FILTERED
			)

		# Ensure new material renders viewport onto surface
		_dirty |= _DIRTY_ALBEDO | _DIRTY_SURFACE

	# If we have no screen material then skip everything else
	if not _screen_material:
		return

	# Handle scene change
	if _dirty & _DIRTY_SCENE:
		_dirty &= ~_DIRTY_SCENE

		# Out with the old
		if is_instance_valid(scene_node):
			if scene_node.property_list_changed.is_connected(
					_update_scene_property_list
			):
				scene_node.property_list_changed.disconnect(
						_update_scene_property_list
				)

			_viewport.remove_child(scene_node)
			scene_node.queue_free()
			_update_scene_property_list()

		# In with the new
		if scene:
			# Instantiate provided scene
			scene_node = scene.instantiate()
			_update_scene_property_list()
			scene_node.property_list_changed.connect(_update_scene_property_list)

			# Apply the scene proxy configuration on the first load
			for key in scene_properties_keys:
				if not scene_proxy_configuration.has(key):
					continue

				var value: Variant = scene_proxy_configuration[key]
				# The parent resolves exported Node paths before the viewport
				# creates its children. Keep the scene's own child reference
				# when the saved path came back as a null Object.
				if typeof(value) == TYPE_OBJECT and not is_instance_valid(value):
					var target: Variant = scene_node.get(key)
					if target is Node and scene_node.is_ancestor_of(target):
						continue

				scene_node.set(key, value)

			# Finally add it to the scene, so values are available in _ready
			_viewport.add_child(scene_node)
		elif _viewport.get_child_count() == 1:
			# Use already-provided scene
			scene_node = _viewport.get_child(0)

		# Ensure the new scene is rendered at least once
		_dirty |= _DIRTY_REDRAW

	# Handle viewport size change
	if _dirty & _DIRTY_SIZE:
		_dirty &= ~_DIRTY_SIZE

		# Set the viewport size
		_viewport.size = viewport_size
		_static_body.viewport_size = viewport_size

		# Perform redraw to let viewport texture update correctly after changing the viewport's size
		_dirty |= _DIRTY_REDRAW

	# Handle albedo change:
	if _dirty & _DIRTY_ALBEDO:
		_dirty &= ~_DIRTY_ALBEDO

		# Set the screen material to use the viewport for the albedo channel
		viewport_texture = _viewport.get_texture()
		_screen_material.albedo_texture = viewport_texture

	# Handle update mode change
	if _dirty & _DIRTY_UPDATE:
		_dirty &= ~_DIRTY_UPDATE

		# Apply update rules
		if Engine.is_editor_hint():
			# Update once. Process function used for editor refreshes
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
			set_process(true)
		elif update_mode == UpdateMode.UPDATE_ONCE or not is_visible_in_tree():
			# Update once. Process function not used
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
			set_process(false)
		elif update_mode == UpdateMode.UPDATE_ALWAYS:
			# Update always. Process function not used
			_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
			set_process(false)
		elif update_mode == UpdateMode.UPDATE_THROTTLED:
			# Update once. Process function triggers periodic refresh
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE
			set_process(true)

	# Handle transparency update
	if _dirty & _DIRTY_TRANSPARENCY:
		_dirty &= ~_DIRTY_TRANSPARENCY

		# If using a temporary material then update transparency
		if _screen_material and not material:
			# Set the transparancy mode
			match transparent:
				TransparancyMode.OPAQUE:
					_screen_material.transparency = BaseMaterial3D.TRANSPARENCY_DISABLED
				TransparancyMode.TRANSPARENT:
					_screen_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				TransparancyMode.SCISSOR:
					_screen_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR

		# Set the viewport background transparency mode and force a redraw
		_viewport.transparent_bg = transparent != TransparancyMode.OPAQUE
		_dirty |= _DIRTY_REDRAW

	# Handle alpha scissor update
	if _dirty & _DIRTY_ALPHA_SCISSOR:
		_dirty &= ~_DIRTY_ALPHA_SCISSOR

		# If using a temporary material with alpha-scissor then update
		if (
				_screen_material
				and not material
				and transparent == TransparancyMode.SCISSOR
		):
			_screen_material.params_alpha_scissor_threshold = alpha_scissor_threshold

	# Handle unshaded update
	if _dirty & _DIRTY_UNSHADED:
		_dirty &= ~_DIRTY_UNSHADED

		# If using a temporary material then update the shading mode and force a redraw
		if _screen_material and not material:
			_screen_material.shading_mode = (
					BaseMaterial3D.SHADING_MODE_UNSHADED
					if unshaded
					else BaseMaterial3D.SHADING_MODE_PER_PIXEL
			)
			#_dirty |= _DIRTY_REDRAW

	# Handle filter update
	if _dirty & _DIRTY_FILTERED:
		_dirty &= ~_DIRTY_FILTERED

		# If using a temporary material then update the filter mode and force a redraw
		if _screen_material and not material:
			_screen_material.texture_filter = (
					BaseMaterial3D.TEXTURE_FILTER_LINEAR
					if filter
					else BaseMaterial3D.TEXTURE_FILTER_NEAREST
			)
			#_dirty |= _DIRTY_REDRAW

	# Handle surface material update
	if _dirty & _DIRTY_SURFACE:
		_dirty &= ~_DIRTY_SURFACE

		# Set the screen to render using the new screen material
		_screen.set_surface_override_material(0, _screen_material)

	# Handle forced redraw of the viewport
	if _dirty & _DIRTY_REDRAW:
		_dirty &= ~_DIRTY_REDRAW

		# Force a redraw of the viewport
		if Engine.is_editor_hint() or update_mode == UpdateMode.UPDATE_ONCE:
			_viewport.render_target_update_mode = SubViewport.UPDATE_ONCE


# Updates the property list when the [member scene_node] changes
func _update_scene_property_list() -> void:
	scene_properties = []
	scene_properties_keys = []

	if is_instance_valid(scene_node):
		# If the scene is queued for deletion, clear the scene proxy configuration
		if scene_node.is_queued_for_deletion():
			scene_proxy_configuration = {}
		else:
			# Extract relevant properties of the provided scene to display in
			# the editor (forwarded)
			var node_script: Script = scene_node.get_script() as Script
			if node_script:
				var all_properties := node_script.get_script_property_list()

				# Join this with the custom property list of the object created
				# by the script
				if scene_node.has_method("_get_property_list"):
					all_properties.append_array(
							scene_node.call("_get_property_list")
					)

				for property: Dictionary in all_properties:
					# Filter out only the properties that are supposed to be
					# stored, or are used for grouping
					if property["usage"] & (
							PROPERTY_USAGE_STORAGE
							| PROPERTY_USAGE_GROUP
							| PROPERTY_USAGE_CATEGORY
							| PROPERTY_USAGE_SUBGROUP
					):
						scene_properties.append(property)
						scene_properties_keys.append(property["name"])

	notify_property_list_changed()


# Updates the physical size of the 3D quad
func _update_screen_size() -> void:
	_screen.mesh.size = screen_size
	_static_body.screen_size = screen_size
	_collider.shape.size = Vector3(
			screen_size.x,
			screen_size.y,
			0.02,
	)
