extends Area3D

var held: bool = false
var target_node: Node3D = null
var health: float = 100.0

const COMPANION_OFFSET = Vector3(0.6, 0.5, 0.1) 

func _ready() -> void:
	body_entered.connect(_on_pickup)

func _on_pickup(body: Node) -> void:
	if not held and body.is_in_group("Player"):
		held = true
		target_node = body
		monitoring = false
		monitorable = false
		
		if body.has_method("attach_cat"):
			body.attach_cat(self)

func _physics_process(delta: float) -> void:
	if held and target_node:
		var target_pos = target_node.global_position + (target_node.global_transform.basis * COMPANION_OFFSET)
		global_position = global_position.lerp(target_pos, 1.0 - exp(-30.0 * delta))
		global_rotation = target_node.global_rotation

func take_damage(amount: float) -> void:
	# clamps hp so that you can't kill the freakin' cat
	health = maxf(1.0, health - amount)
	print("CAT HEALTH: ", health)
	# TODO: player movement debuffs when health is low
