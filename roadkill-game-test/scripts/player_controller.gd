extends CharacterBody3D

# Head is the camera pivot so pitch, bob, and tilt feel attached to a body.
@onready var head: Node3D = $Head
@onready var camera: Camera3D = $Head/Camera3D

@export_range(2.0, 12.0, 0.1) var move_speed: float = 6.6
@export_range(6.0, 30.0, 0.1) var ground_acceleration: float = 22.0
@export_range(6.0, 30.0, 0.1) var ground_deceleration: float = 18.0
@export_range(1.0, 12.0, 0.1) var air_acceleration: float = 5.0
@export_range(4.0, 18.0, 0.1) var jump_velocity: float = 5.9
@export_range(0.001, 0.02, 0.001) var mouse_sensitivity: float = 0.006
@export_range(0.0, 0.3, 0.01) var coyote_time: float = 0.14
@export_range(0.0, 0.3, 0.01) var jump_buffer_time: float = 0.16
@export_range(0.0, 0.3, 0.01) var head_bob_amount: float = 0.06
@export_range(1.0, 14.0, 0.1) var head_bob_speed: float = 8.8
@export_range(0.0, 8.0, 0.1) var landing_dip_amount: float = 0.08
@export_range(0.0, 12.0, 0.1) var landing_dip_speed: float = 8.0
@export_range(0.0, 8.0, 0.1) var strafe_tilt_degrees: float = 2.6

var _gravity: float = ProjectSettings.get_setting("physics/3d/default_gravity")
var _look_pitch: float = 0.0
var _bob_time: float = 0.0
var _base_head_position: Vector3 = Vector3.ZERO
var _coyote_timer: float = 0.0
var _jump_buffer_timer: float = 0.0
var _snap_suppression_timer: float = 0.0
var _landing_dip: float = 0.0
var _was_on_floor: bool = false


func _ready() -> void:
	_base_head_position = head.position
	head.rotation = Vector3.ZERO
	camera.transform = Transform3D.IDENTITY
	camera.current = true
	floor_snap_length = 0.45
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	if event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		rotate_y(-event.relative.x * mouse_sensitivity)
		_look_pitch = clampf(_look_pitch - event.relative.y * mouse_sensitivity, deg_to_rad(-80.0), deg_to_rad(80.0))


func _physics_process(delta: float) -> void:
	var was_grounded := is_on_floor()
	_update_jump_timers(delta, was_grounded)

	var input_vector := _get_input_vector()
	var move_direction := _get_move_direction(input_vector)
	var horizontal_velocity := Vector3(velocity.x, 0.0, velocity.z)
	var target_velocity := move_direction * move_speed

	if was_grounded:
		horizontal_velocity = _accelerate_horizontal(horizontal_velocity, target_velocity, ground_acceleration, ground_deceleration, delta)
	else:
		horizontal_velocity = _accelerate_horizontal(horizontal_velocity, target_velocity, air_acceleration, air_acceleration, delta)

	velocity.x = horizontal_velocity.x
	velocity.z = horizontal_velocity.z

	if _should_jump():
		velocity.y = jump_velocity
		_coyote_timer = 0.0
		_jump_buffer_timer = 0.0
		_snap_suppression_timer = 0.14
	else:
		if was_grounded and velocity.y < 0.0:
			velocity.y = -0.2
		else:
			velocity.y -= _gravity * delta

	if _snap_suppression_timer > 0.0:
		floor_snap_length = 0.0
		_snap_suppression_timer = maxf(0.0, _snap_suppression_timer - delta)
	else:
		floor_snap_length = 0.45

	move_and_slide()

	var grounded := is_on_floor()
	if grounded and not _was_on_floor:
		var impact_speed := absf(velocity.y)
		_landing_dip = minf(landing_dip_amount, impact_speed * 0.012)
	_was_on_floor = grounded

	_update_head_motion(delta, input_vector, grounded)


func _get_input_vector() -> Vector2:
	var input_vector := Vector2.ZERO
	if Input.is_key_pressed(KEY_W):
		input_vector.y += 1.0
	if Input.is_key_pressed(KEY_S):
		input_vector.y -= 1.0
	if Input.is_key_pressed(KEY_A):
		input_vector.x -= 1.0
	if Input.is_key_pressed(KEY_D):
		input_vector.x += 1.0
	return input_vector.normalized() if input_vector.length() > 0.0 else Vector2.ZERO


func _get_move_direction(input_vector: Vector2) -> Vector3:
	if input_vector == Vector2.ZERO:
		return Vector3.ZERO
	var basis := global_transform.basis
	var move_direction := (-basis.z * input_vector.y) + (basis.x * input_vector.x)
	move_direction.y = 0.0
	return move_direction.normalized()


func _accelerate_horizontal(current: Vector3, target: Vector3, accel: float, decel: float, delta: float) -> Vector3:
	var current_horizontal := Vector2(current.x, current.z)
	var target_horizontal := Vector2(target.x, target.z)
	var rate := accel if target_horizontal.length() > 0.01 else decel
	current_horizontal = current_horizontal.move_toward(target_horizontal, rate * delta)
	return Vector3(current_horizontal.x, 0.0, current_horizontal.y)


func _update_jump_timers(delta: float, grounded: bool) -> void:
	if grounded:
		_coyote_timer = coyote_time
	else:
		_coyote_timer = maxf(0.0, _coyote_timer - delta)

	if Input.is_key_pressed(KEY_SPACE):
		_jump_buffer_timer = jump_buffer_time
	else:
		_jump_buffer_timer = maxf(0.0, _jump_buffer_timer - delta)


func _should_jump() -> bool:
	return _jump_buffer_timer > 0.0 and _coyote_timer > 0.0


func _update_head_motion(delta: float, input_vector: Vector2, grounded: bool) -> void:
	var horizontal_speed := Vector2(velocity.x, velocity.z).length()
	var bob_offset := Vector3.ZERO
	if grounded and horizontal_speed > 0.2:
		_bob_time += delta * head_bob_speed * clampf(horizontal_speed / move_speed, 0.45, 1.8)
		bob_offset.x = cos(_bob_time * 0.5) * head_bob_amount * 0.9
		bob_offset.y = absf(sin(_bob_time)) * head_bob_amount
	else:
		_bob_time = lerpf(_bob_time, 0.0, delta * 6.0)

	_landing_dip = move_toward(_landing_dip, 0.0, landing_dip_speed * delta)
	var target_head_position := _base_head_position + bob_offset - Vector3(0.0, _landing_dip, 0.0)
	head.position = head.position.lerp(target_head_position, minf(1.0, delta * 12.0))

	var target_roll := deg_to_rad(-input_vector.x * strafe_tilt_degrees)
	head.rotation = Vector3(
		lerpf(head.rotation.x, _look_pitch, minf(1.0, delta * 14.0)),
		0.0,
		lerpf(head.rotation.z, target_roll, minf(1.0, delta * 10.0))
	)
