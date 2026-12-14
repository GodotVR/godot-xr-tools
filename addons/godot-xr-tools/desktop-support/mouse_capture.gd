@tool
class_name XRToolsDesktopMouseCapture
extends XRToolsMovementProvider

## XR Tools Mouse Capture
##
## This script provides support for desktop mouse capture. This script works
## with the PlayerBody attached to the player's [XROrigin3D].

## Movement provider order
@export var order: int = 1

## Action that toggles mouse capture
@export var escape_action: String = "ui_cancel"

## Last mouse capture status and should it be auto captured
@export var capture: bool = true


## XRStart node
@onready var xr_start_node: XRToolsStartXR = XRToolsStartXR.get_start_xr_node()


## Add support for is_xr_class on XRTools classes
func is_xr_class(xr_name: String) -> bool:
	return xr_name == "XRToolsDesktopMouseCapture" or super(xr_name)


## Toggle mouse capture when the escape action is pressed
func physics_movement(
		_delta: float,
		player_body: XRToolsPlayerBody,
		_disabled: bool,
) -> bool:
	# Skip if the player body isn't active
	var xr_active: bool = (
			xr_start_node.is_xr_active()
			and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	)

	if not player_body.enabled or xr_active:
		return false

	if Input.is_action_just_pressed(escape_action):
		capture = not capture

	if not xr_start_node.is_xr_active() and capture:
		# If XR is not active and the mouse should be captured
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		# If XR is active and the mouse should not be captured
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	return false
