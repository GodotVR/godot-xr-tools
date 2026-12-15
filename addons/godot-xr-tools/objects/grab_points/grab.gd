class_name Grab
extends Grabber

## Grab Class
##
## This class encodes information about an active grab. Additionally, it applies
## hand poses and collision exceptions when appropriate.


## Priority for grip poses
const GRIP_POSE_PRIORITY := 100

## Priority for grip targeting
const GRIP_TARGET_PRIORITY := 100


## Grab target
var what: XRToolsPickable

## Grab point information
var point: XRToolsGrabPoint

## Hand grab point information
var hand_point: XRToolsGrabPointHand

## Grab transform
var transform: Transform3D

## Position drive strength
var drive_position := 1.0

## Angle drive strength
var drive_angle := 1.0

## Aim drive strength
var drive_aim := 0.0

## Whether target has arrived at grab point
var _arrived := false

## Collision exceptions we manage
var _collision_exceptions: Array[int]


# Initialises the grab
func _init(
		p_grabber: Grabber,
		p_what: XRToolsPickable,
		p_point: XRToolsGrabPoint,
		p_precise: bool,
) -> void:

	# Copy the grabber information
	by = p_grabber.by
	pickup = p_grabber.pickup
	controller = p_grabber.controller
	hand = p_grabber.hand
	collision_hand = p_grabber.collision_hand

	# Set the point
	what = p_what
	point = p_point
	hand_point = p_point as XRToolsGrabPointHand

	# Calculate the grab transform
	if hand_point:
		# Get our adjusted grab point (palm position)
		transform = hand_point.get_palm_transform()
	elif point:
		transform = point.transform
	elif p_precise:
		transform = p_what.global_transform.affine_inverse() * by.global_transform
	else:
		transform = Transform3D.IDENTITY

	# Set the drive parameters
	if hand_point:
		drive_position = hand_point.drive_position
		drive_angle = hand_point.drive_angle
		drive_aim = hand_point.drive_aim

	# Apply collision exceptions
	if collision_hand:
		collision_hand.max_distance_reached.connect(_on_max_distance_reached)
		_add_collision_exceptions(what)


## Releases the grip
func release() -> void:
	# Clear any hand pose
	_clear_hand_pose()

	# Remove collision exceptions with a small delay
	if is_instance_valid(collision_hand) and not _collision_exceptions.is_empty():
		collision_hand.release_grab_exceptions(_collision_exceptions)
		_collision_exceptions = []

	# Report the release
	print_verbose("%s> released by %s", [what.name, by.name])
	what.released.emit(what, by)


## Sets the target as arrived at the grab-point
func set_arrived() -> void:
	# Ignore if already arrived
	if _arrived:
		return

	# Set arrived and apply any hand pose
	print_verbose("%s> arrived at %s" % [what.name, point])
	_arrived = true
	_set_hand_pose()

	# Report the grab
	print_verbose("%s> grabbed by %s", [what.name, by.name])
	what.grabbed.emit(what, by)


## Sets the grab point
func set_grab_point(p_point: XRToolsGrabPoint) -> void:
	# Skip if no change
	if p_point == point:
		return

	# Remove any current pose override
	_clear_hand_pose()

	# Update the grab point
	point = p_point
	hand_point = point as XRToolsGrabPointHand

	# Update the transform
	if point:
		# Get our adjusted grab point (palm position)
		transform = p_point.get_palm_transform()

	# Apply the new hand grab-point settings
	if hand_point:
		drive_position = hand_point.drive_position
		drive_angle = hand_point.drive_angle
		drive_aim = hand_point.drive_aim

	# Apply any pose overrides
	if _arrived:
		_set_hand_pose()

	# Report switch
	print_verbose("%s> switched grab point to %s", [what.name, point.name])
	what.released.emit(what, by)
	what.grabbed.emit(what, by)


# Adds collision exceptions for the grabbed object and any of its children
func _add_collision_exceptions(from: Node) -> void:
	if not is_instance_valid(collision_hand):
		return

	if not is_instance_valid(from):
		return

	# If this is a physics body, add an exception
	if from is PhysicsBody3D:
		_collision_exceptions.push_back(from.get_instance_id())
		collision_hand.add_grab_exception(from)

	# Check all children
	for child: Node in from.get_children():
		_add_collision_exceptions(child)


# Clears any hand-pose overrides
func _clear_hand_pose() -> void:
	# Skip if not hand
	if not is_instance_valid(hand) or not is_instance_valid(hand_point):
		return

	# Remove hand-pose
	hand.remove_pose_override(hand_point)

	# Remove hand snapping
	hand.remove_target_override(hand_point)


# When the hand has moved too far away from object & can no longer hold on to it.
func _on_max_distance_reached() -> void:
	pickup.drop_object()


# Sets hand-pose overrides
func _set_hand_pose() -> void:
	# Skip if not hand
	if not is_instance_valid(hand) or not is_instance_valid(hand_point):
		return

	# Apply the hand-pose
	if hand_point.hand_pose:
		hand.add_pose_override(hand_point, GRIP_POSE_PRIORITY, hand_point.hand_pose)

	# Apply hand snapping
	if hand_point.snap_hand:
		hand.add_target_override(hand_point, GRIP_TARGET_PRIORITY)
