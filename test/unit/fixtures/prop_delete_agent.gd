extends Node
## Records the props deleted through the network agent (server.gd _on_prop_delete), in order.

var deleted: Array[String] = []


func _on_prop_delete(uuid: String, _type: String) -> void:
	deleted.append(uuid)
