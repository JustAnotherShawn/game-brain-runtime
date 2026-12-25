@tool
extends EditorPlugin
## Enabling the plugin only confirms the install: the runtime is plain scripts with global class names (JacBrain,
## JacPersonality, JacRoster, JacStarter, JacSim, JacReplay, JacMatchLog, JacMemory, JacRng, JacExplorer), which
## work whether or not the plugin is enabled. Disabling it changes nothing in a running game.

func _enter_tree() -> void:
	print_verbose("Game Brain for Just Another Classifier %s is installed" % JacBrain.VERSION)

func _exit_tree() -> void:
	pass
