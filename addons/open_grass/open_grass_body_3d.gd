@tool
class_name OpenGrassBody3D
extends Node3D
## Put one under a character, a wheel or a prop: the grass parts around it.

@export_range(0.1, 10.0) var radius := 0.8
## Leaves flattened grass behind when it moves near the ground.
@export var leaves_trail := true

var _stamped := Vector3.INF # where it last pressed the grass

func _enter_tree() -> void:
	add_to_group(&"open_grass_body")
