extends CharacterBody3D

var health = 3
var player: CharacterBody3D

func _ready():
	player = get_tree().get_first_node_in_group("Player")

func _physics_process(delta):
	var dir = (player.global_position - global_position).normalized()
	velocity = dir * 4.0
	move_and_slide()

func take_damage(amount):
	
	health -= amount
	if health <= 0:
		queue_free()
