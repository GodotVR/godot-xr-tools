@tool
class_name XRToolsStaging
extends Node3D

## XR Tools Staging Class
##
## When creating a game with multiple levels where you want to make use of
## background loading and have some nice structure in place, the Staging scene
## can be used as a base to handle all the startup and scene switching code.
## Just inherit this scene, set it up, and make the resulting scene your startup
## scene.[br][br]
##
## Furthermore, this scene has our loading screen and an anchor point into
## which we load the actual scene we wish the user to interact with. You can
## configure the first scene to load and kick off your game by setting the
## [member main_scene] property.[br][br]
##
## If you are creating a game with a single level, you may wish to simplify
## things. Check out the demo included in the source repository, and then use
## the techniques explained in individual demos found there.


## Emitted when the current scene starts to be unloaded. The [param scene]
## parameter is the path of the current scene, and the [param user_data]
## parameter is the optional data passed from the current scene to the next.
signal scene_exiting(scene: XRToolsSceneBase, user_data: Variant)

## Emitted when the old scene has been unloaded and the user is fading into the
## loading scene. The [param user_data] parameter is the optional data provided
## by the old scene.
signal switching_to_loading_scene(user_data: Variant)

## Emitted when the new scene has been loaded before it becomes visible. The
## [param scene] parameter is the path of the new scene, and the
## [param user_data] parameter is the optional data passed from the old scene
## to the new scene.
signal scene_loaded(scene: XRToolsSceneBase, user_data: Variant)

## Emitted when the new scene has become fully visible to the player. The
## [param scene] parameter is the path of the new scene, and the
## [param user_data] parameter is the optional data passed from the old scene
## to the new scene.
signal scene_visible(scene: XRToolsSceneBase, user_data: Variant)

## Emitted when the XR experience starts.
signal xr_started

## Emitted when the XR experience ends. This usually occurs when the player
## removes the headset. The game may want to react by pausing until the player
## puts the headset back on and the [signal xr_started] signal is emitted.
signal xr_ended


## Scene file to load into
@export_file('*.tscn') var main_scene: String

## Whether the player is prompted to continue
@export var prompt_for_continue := true


## The current scene
var current_scene: XRToolsSceneBase

## The current scene path
var current_scene_path: String

# Loading screen
var _loading_screen: Node3D

# Parent node where the main scene will be loaded underneath
var _scene_parent: Node3D

# Tween for fading
var _tween: Tween

## [XROrigin3D] node used while staging
@onready var xr_origin := XRHelpers.get_xr_origin(self)

## [XRCamera3D] node used while staging
@onready var xr_camera := XRHelpers.get_xr_camera(self)


func _ready() -> void:
	# Do not initialise if in the editor
	if Engine.is_editor_hint():
		return

	_loading_screen = $LoadingScreen
	_scene_parent = $Scene

	# Specify the camera to track
	if xr_camera:
		_loading_screen.set_camera(xr_camera)

	# We start by loading our main level scene
	load_scene(main_scene)


# Verifies that our staging has a valid configuration.
func _get_configuration_warnings() -> PackedStringArray:
	var warnings := PackedStringArray()

	# Report missing XR Origin
	var test_origin := XRHelpers.get_xr_origin(self)
	if not test_origin:
		warnings.append("No XROrigin3D node found, please add one")

	# Report missing XR Camera
	var test_camera := XRHelpers.get_xr_camera(self)
	if not test_camera:
		warnings.append("No XRCamera3D node found, please add one to your XROrigin3D node")

	# Report main scene not specified
	if main_scene == "":
		warnings.append("No main scene selected")

	# Report main scene invalid
	if not FileAccess.file_exists(main_scene):
		warnings.append("Main scene doesn't exist")

	# Return warnings
	return warnings


## Adds support for [method is_xr_class] on XRTools classes
func is_xr_class(xr_name: String) -> bool:
	return xr_name == "XRToolsStaging"


## Loads the [param p_scene_path] scene file.[br][br]
##
## The [param user_data] parameter contains optional data passed from the old
## scene to the new scene.[br][br]
##
## See [method XRToolsSceneBase.scene_loaded] for details on how to implement
## advanced scene-switching.
func load_scene(p_scene_path: String, user_data = null) -> void:
	# Do not load if in the editor
	if Engine.is_editor_hint():
		return

	if not xr_origin:
		return

	if not xr_camera:
		return

	# Start the threaded loading of the scene. If the scene is already cached
	# then this will finish immediately with THREAD_LOAD_LOADED
	ResourceLoader.load_threaded_request(p_scene_path)

	# If a current scene is visible then fade it out and unload it.
	if current_scene:
		# Report pre-exiting and remove the scene signals
		current_scene.scene_pre_exiting(user_data)
		_remove_signals(current_scene)

		# Fade to black
		if _tween:
			_tween.kill()
		_tween = get_tree().create_tween()
		_tween.tween_method(set_fade, 0.0, 1.0, 1.0)
		await _tween.finished

		# Now we remove our scene
		scene_exiting.emit(current_scene, user_data)
		current_scene.scene_exiting(user_data)
		_scene_parent.remove_child(current_scene)
		current_scene.queue_free()
		current_scene = null

	# If a continue-prompt is desired or the new scene has not finished
	# loading, then switch to the loading screen.
	if (
			prompt_for_continue
			or ResourceLoader.load_threaded_get_status(p_scene_path) != ResourceLoader.THREAD_LOAD_LOADED
	):
		# Make our loading screen visible again and reset some stuff
		xr_origin.set_process_internal(true)
		xr_origin.current = true
		xr_camera.current = true
		_loading_screen.progress = 0.0
		_loading_screen.enable_press_to_continue = false
		_loading_screen.follow_camera = true
		_loading_screen.visible = true
		switching_to_loading_scene.emit(user_data)

		# Fade to visible
		if _tween:
			_tween.kill()
		_tween = get_tree().create_tween()
		_tween.tween_method(set_fade, 1.0, 0.0, 1.0)
		await _tween.finished

	# If the loading screen is visible then show the progress and optionally
	# wait for the continue. Once done fade out the loading screen.
	if _loading_screen.visible:
		# Loop waiting for the scene to load
		var res: ResourceLoader.ThreadLoadStatus
		while true:
			var progress := []
			res = ResourceLoader.load_threaded_get_status(p_scene_path, progress)
			if res != ResourceLoader.THREAD_LOAD_IN_PROGRESS:
				break

			_loading_screen.progress = progress[0]
			await get_tree().create_timer(0.1).timeout

		# Handle load error
		if res != ResourceLoader.THREAD_LOAD_LOADED:
			# Report the error to the log and console
			push_error("Error ", res, " loading resource ", p_scene_path)

			# Halt if running in the debugger
			# gdlint:ignore=expression-not-assigned
			breakpoint

			# Terminate with a non-zero error code to indicate failure
			get_tree().quit(1)

		# Wait for user to be ready
		if prompt_for_continue:
			_loading_screen.enable_press_to_continue = true
			await _loading_screen.continue_pressed

		# Fade to black
		if _tween:
			_tween.kill()
		_tween = get_tree().create_tween()
		_tween.tween_method(set_fade, 0.0, 1.0, 1.0)
		await _tween.finished

		# Hide our loading screen
		_loading_screen.follow_camera = false
		_loading_screen.visible = false
		xr_origin.set_process_internal(false)

	# Get the loaded scene
	var new_scene: PackedScene = ResourceLoader.load_threaded_get(p_scene_path)

	# Setup our new scene
	current_scene = new_scene.instantiate()
	current_scene_path = p_scene_path
	_scene_parent.add_child(current_scene)
	_add_signals(current_scene)

	# We create a small delay here to give tracking some time to update our nodes...
	await get_tree().create_timer(0.1).timeout
	var loaded_scene := current_scene
	await loaded_scene.scene_loaded(user_data)
	# A different scene may have loaded while this one was preparing.
	if not is_instance_valid(loaded_scene) or current_scene != loaded_scene:
		return

	scene_loaded.emit(current_scene, user_data)

	# Fade to visible
	if _tween:
		_tween.kill()
	_tween = get_tree().create_tween()
	_tween.tween_method(set_fade, 1.0, 0.0, 1.0)
	await _tween.finished

	# Report new scene visible
	current_scene.scene_visible(user_data)
	scene_visible.emit(current_scene, user_data)


## Sets the fade-alpha for scene transitions, allowing us to black out the
## screen for transitions.. The [param p_value] parameter must be in the range
## [0.0 - 1.0].[br][br]
##
## [b]Note[/b]: our AABB is set to be HUGE, so it should always be rendered
## unless hidden.
func set_fade(p_value: float) -> void:
	XRToolsFade.set_fade("staging", Color(0, 0, 0, p_value))


func _add_signals(p_scene: XRToolsSceneBase) -> void:
	p_scene.request_exit_to_main_menu.connect(_on_exit_to_main_menu)
	p_scene.request_load_scene.connect(_on_load_scene)
	p_scene.request_reset_scene.connect(_on_reset_scene)
	p_scene.request_quit.connect(_on_quit)


func _on_exit_to_main_menu() -> void:
	load_scene(main_scene)


func _on_load_scene(p_scene_path: String, user_data: Variant) -> void:
	load_scene(p_scene_path, user_data)


func _on_quit() -> void:
	$StartXR.end_xr()


func _on_reset_scene(user_data: Variant) -> void:
	load_scene(current_scene_path, user_data)


func _on_StartXR_xr_ended() -> void:
	xr_ended.emit()


func _on_StartXR_xr_started() -> void:
	xr_started.emit()


func _remove_signals(p_scene: XRToolsSceneBase) -> void:
	p_scene.request_exit_to_main_menu.disconnect(_on_exit_to_main_menu)
	p_scene.request_load_scene.disconnect(_on_load_scene)
	p_scene.request_reset_scene.disconnect(_on_reset_scene)
	p_scene.request_quit.disconnect(_on_quit)
