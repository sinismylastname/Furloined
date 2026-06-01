extends CharacterBody3D


enum MoveState { NORMAL, DASH, WALL_RUN, SLIDE }
var current_state = MoveState.NORMAL

var gravity            = ProjectSettings.get_setting("physics/3d/default_gravity")
var jump_speed         = 5
var mouse_sensitivity  = 0.001
var in_air             = false
var max_accel          = 0.0
var current_accel_rate = 0.0


const DASH_SPEED   = 14.0
const DASH_BLEND   = 0.6
var dash_direction = Vector3.ZERO

var wall_normal  = Vector3.ZERO
var wall_tangent = Vector3.ZERO

var target_FOV: float  = 90
const DASH_FOV: float  = 100
@onready var default_cam_y: float = $Camera.position.y
@onready var target_cam_y:  float = default_cam_y

var target_tilt: float = 0.0
var turn_tilt:   float = 0.0
const TILT_ANGLE: float = 7.5

var cam_rotation_velocity: Vector2 = Vector2.ZERO
const CAM_LAG_STIFFNESS:   float   = 24.0

var noise      = FastNoiseLite.new()
var noise_time: float = 0.0
const BOB_SPEED:   float = 10.0
const BOB_AMOUNT:  float = 0.025
const IDLE_SPEED:  float = 0.5
const IDLE_AMOUNT: float = 0.01
var cam_bob_offset_x: float = 0.0
var cam_bob_offset_y: float = 0.0

const COYOTE_TIME:      float = 0.1
const JUMP_BUFFER_TIME: float = 0.1
var coyote_timer:      float = 0.0
var jump_buffer_timer: float = 0.0
var was_on_floor:      bool  = false

var prev_velocity_y: float = 0.0
const LANDING_SQUISH_SCALE:     float = 0.18
const LANDING_SQUISH_MIN_SPEED: float = 3.0

const SLIDE_MIN_DURATION:   float = 0.3
const SLIDE_FRICTION:       float = 1.1
const SLIDE_FRICTION_GRACE: float = 0.15
const SLIDE_SLOPE_SCALE:    float = 2.5
var slide_timer: float = 0.0

var pending_slide: bool = false
const AIR_DROP_IMPULSE: float = 6.0

var carried_cat: Node3D = null

@onready var dash_timer     = $DashCooldown
@onready var dash_length    = $DashLength
@onready var wallrun_hitbox = $WallrunHitbox
@onready var wallrun_timer  = $WallrunTimer

func _ready():
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	noise.noise_type = FastNoiseLite.TYPE_PERLIN
	noise.seed = randi()

func _input(event):
	if event is InputEventMouseButton and event.pressed:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		cam_rotation_velocity += Vector2(-event.relative.x, -event.relative.y) * mouse_sensitivity

	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_ESCAPE:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	if Input.is_action_just_pressed("shoot"):
		var space = get_world_3d().direct_space_state
		var query = PhysicsRayQueryParameters3D.create(
			$Camera.global_position,
			$Camera.global_position + -$Camera.global_transform.basis.z * 100
		)
		var result = space.intersect_ray(query)
		if result and result.collider.has_method("take_damage"):
			result.collider.take_damage(1)

func _physics_process(delta: float) -> void:
	in_air = not is_on_floor()

	_handle_landing()
	_tick_timers(delta)
	_apply_mouse_look(delta)

	match current_state:
		MoveState.NORMAL:   process_normal_movement(delta)
		MoveState.DASH:     process_dash_movement(delta)
		MoveState.WALL_RUN: process_wallrun_movement(delta)
		MoveState.SLIDE:    process_slide_movement(delta)

	prev_velocity_y = velocity.y
	was_on_floor    = is_on_floor()
	move_and_slide()

	process_camera_bob(delta)
	_apply_camera(delta)

func attach_cat(cat_node: Node3D) -> void:
	carried_cat = cat_node

func _handle_landing() -> void:
	if not in_air and not was_on_floor:
		var impact = -prev_velocity_y
		
		# camera squish when landing
		if impact > LANDING_SQUISH_MIN_SPEED:
			target_cam_y = default_cam_y - clampf(impact * 0.02, 0.05, LANDING_SQUISH_SCALE)
		
		# punishes bad movement by hurting the cat if you fall too hard (real)
		if carried_cat and impact > 11.0:
			var damage_amt = (impact - 11.0) * 4.0
			carried_cat.take_damage(damage_amt)

		if pending_slide:
			pending_slide = false
			if Vector3(velocity.x, 0, velocity.z).length() > 2.0:
				start_slide()
				current_state = MoveState.SLIDE

	if pending_slide and not Input.is_action_pressed("crouch"):
		pending_slide = false

func _tick_timers(delta: float) -> void:
	coyote_timer = COYOTE_TIME if not in_air else coyote_timer - delta
	jump_buffer_timer = JUMP_BUFFER_TIME if Input.is_action_pressed("jump") else jump_buffer_timer - delta

func _apply_mouse_look(delta: float) -> void:
	rotate_y(cam_rotation_velocity.x)
	$Camera.rotate_x(cam_rotation_velocity.y)
	$Camera.rotation.x = clampf($Camera.rotation.x, -deg_to_rad(70), deg_to_rad(70))
	turn_tilt = lerpf(turn_tilt, cam_rotation_velocity.x * 40.0, 1.0 - exp(-12.0 * delta))
	cam_rotation_velocity = cam_rotation_velocity.lerp(Vector2.ZERO, 1.0 - exp(-CAM_LAG_STIFFNESS * delta))

func _apply_camera(delta: float) -> void:
	if not in_air and current_state != MoveState.SLIDE:
		target_cam_y = lerpf(target_cam_y, default_cam_y, 1.0 - exp(-6.0 * delta))

	$Camera.position.y = lerpf($Camera.position.y, target_cam_y, 1.0 - exp(-12.0 * delta)) + cam_bob_offset_y
	$Camera.position.x = lerpf($Camera.position.x, cam_bob_offset_x, 1.0 - exp(-10.0 * delta))
	$Camera.rotation.z = lerpf($Camera.rotation.z, deg_to_rad(target_tilt + turn_tilt), 1.0 - exp(-10.0 * delta))
	$Camera.fov        = lerpf($Camera.fov, target_FOV, 1.0 - exp(-15.0 * delta))

func process_camera_bob(delta: float) -> void:
	if current_state == MoveState.SLIDE:
		cam_bob_offset_x = 0.0
		cam_bob_offset_y = 0.0
		return

	var speed      = Vector3(velocity.x, 0, velocity.z).length()
	var is_moving  = speed > 0.5 and is_on_floor()
	var bob_speed  = BOB_SPEED * (speed / 8.0) if is_moving else IDLE_SPEED
	var bob_amount = BOB_AMOUNT if is_moving else IDLE_AMOUNT

	noise_time += delta * bob_speed

	cam_bob_offset_x = lerpf(cam_bob_offset_x, noise.get_noise_2d(noise_time, 0.0) * bob_amount * 0.5, 1.0 - exp(-10.0 * delta))
	cam_bob_offset_y = sin(noise_time) * bob_amount

func process_normal_movement(delta: float) -> void:
	target_tilt = 0.0
	target_FOV  = 90
	velocity.y += -gravity * delta

	if in_air:
		max_accel = 1.5;  current_accel_rate = 18.0
	else:
		max_accel = 8.0;  current_accel_rate = 80.0

	var move_dir = (transform.basis * Vector3(Input.get_vector("left","right","forward","back").x, 0, Input.get_vector("left","right","forward","back").y)).normalized()

	if not in_air and not Input.is_action_pressed("jump"):
		var hvel = Vector3(velocity.x, 0, velocity.z)
		var spd  = hvel.length()
		if spd > 0:
			var ns  = maxf(0.0, spd - spd * 10.0 * delta)
			velocity.x = (velocity.x / spd) * ns
			velocity.z = (velocity.z / spd) * ns

	var hvel     = Vector3(velocity.x, 0, velocity.z)
	var headroom = max_accel - hvel.dot(move_dir)
	velocity    += minf(current_accel_rate * delta, headroom if headroom > 0 else 0) * move_dir

	if coyote_timer > 0.0 and jump_buffer_timer > 0.0:
		velocity.y = jump_speed;  coyote_timer = 0.0;  jump_buffer_timer = 0.0

	if is_on_floor() and Input.is_action_just_pressed("crouch"):
		if Vector3(velocity.x, 0, velocity.z).length() > 2.0:
			start_slide();  current_state = MoveState.SLIDE;  return

	if in_air and Input.is_action_just_pressed("crouch") and not pending_slide:
		velocity.y -= AIR_DROP_IMPULSE;  pending_slide = true

	if Input.is_action_just_pressed("dash") and dash_timer.time_left == 0:
		var fwd       = -$Camera.global_transform.basis.z
		dash_direction = Vector3(fwd.x, 0, fwd.z).normalized()
		dash_timer.start();  dash_length.start()
		current_state = MoveState.DASH;  return

	if in_air and wallrun_timer.time_left == 0 and wallrun_hitbox.is_colliding():
		for i in wallrun_hitbox.get_collision_count():
			var norm = wallrun_hitbox.get_collision_normal(i)
			if absf(norm.y) < 0.1:
				wall_normal  = norm
				wall_tangent = norm.cross(Vector3.UP).normalized()
				if wall_tangent.dot(-transform.basis.z.normalized()) < 0:
					wall_tangent = -wall_tangent
				current_state = MoveState.WALL_RUN;  break

func process_dash_movement(_delta: float) -> void:
	target_tilt  = 0.0
	target_cam_y = default_cam_y
	target_FOV   = DASH_FOV
	velocity.y   = 0.0
	velocity.x   = lerpf(velocity.x, dash_direction.x * DASH_SPEED, DASH_BLEND)
	velocity.z   = lerpf(velocity.z, dash_direction.z * DASH_SPEED, DASH_BLEND)

	if Input.is_action_just_pressed("jump"):
		velocity.y = 10.0;  dash_length.stop();  current_state = MoveState.NORMAL;  return

	if dash_length.time_left == 0:
		current_state = MoveState.NORMAL

func process_wallrun_movement(delta: float) -> void:
	target_cam_y  = default_cam_y
	velocity.y   += (-gravity / 2) * delta
	target_tilt   = TILT_ANGLE if wall_normal.dot(transform.basis.x) < 0 else -TILT_ANGLE

	if in_air:
		var step = 10.0 * delta
		velocity.x = move_toward(velocity.x, wall_tangent.x * 20, step)
		velocity.z = move_toward(velocity.z, wall_tangent.z * 20, step)
	else:
		current_state = MoveState.NORMAL

	if Input.is_action_just_pressed("jump"):
		var ts    = Vector3(velocity.x, 0, velocity.z).dot(wall_tangent)
		var tk    = wall_tangent * clampf(ts, 0.0, 20.0)
		velocity.x = tk.x + wall_normal.x * 6.0
		velocity.z = tk.z + wall_normal.z * 6.0
		velocity.y = jump_speed * 2.0
		wallrun_timer.start();  current_state = MoveState.NORMAL;  return

	if Input.is_action_just_pressed("crouch"):
		velocity.y -= AIR_DROP_IMPULSE;  pending_slide = true
		wallrun_timer.start();  current_state = MoveState.NORMAL

	if not wallrun_hitbox.is_colliding():
		current_state = MoveState.NORMAL

func process_slide_movement(delta: float) -> void:
	slide_timer += delta
	target_FOV   = 97
	velocity.y  += -gravity * delta

	var hvel  = Vector3(velocity.x, 0, velocity.z)
	var speed = hvel.length()

	if is_on_floor():
		var fn = get_floor_normal()
		if fn.y < 0.99:
			var sg = Vector3(0, -gravity, 0)
			var sa = sg - fn * sg.dot(fn)
			velocity.x += sa.x * SLIDE_SLOPE_SCALE * delta
			velocity.z += sa.z * SLIDE_SLOPE_SCALE * delta

	target_tilt = -(transform.basis.inverse() * hvel.normalized()).x * 4.0 if speed > 0.5 else 0.0

	if speed > 0:
		var t        = clampf(slide_timer / SLIDE_FRICTION_GRACE, 0.0, 1.0)
		var friction = lerpf(0.05, SLIDE_FRICTION, t)
		var ns       = maxf(0.0, speed - speed * friction * delta)
		velocity.x   = (velocity.x / speed) * ns
		velocity.z   = (velocity.z / speed) * ns

	if jump_buffer_timer > 0.0 and is_on_floor():
		velocity.y = jump_speed;  jump_buffer_timer = 0.0
		exit_slide();  current_state = MoveState.NORMAL;  return

	if (not Input.is_action_pressed("crouch") and slide_timer >= SLIDE_MIN_DURATION) or speed < 1.0:
		exit_slide();  current_state = MoveState.NORMAL

func start_slide() -> void:
	$Hitbox.shape.height = 1.0
	$Hitbox.position.y   = -0.5
	target_cam_y         = default_cam_y - 0.6
	slide_timer          = 0.0

	var hvel      = Vector3(velocity.x, 0, velocity.z)
	var slide_dir = hvel.normalized() if hvel != Vector3.ZERO else -transform.basis.z.normalized()

	if velocity.y < 0:
		var bonus   = -velocity.y * 0.4
		velocity.x += slide_dir.x * bonus
		velocity.z += slide_dir.z * bonus
		velocity.y  = 0.0

	var kick    = clampf(hvel.length() * 0.6, 3.0, 8.0)
	velocity.x += slide_dir.x * kick
	velocity.z += slide_dir.z * kick

func exit_slide() -> void:
	$Hitbox.shape.height = 2.0
	$Hitbox.position.y   = 0.0
	target_tilt          = 0.0
	target_cam_y         = default_cam_y
	slide_timer          = 0.0
