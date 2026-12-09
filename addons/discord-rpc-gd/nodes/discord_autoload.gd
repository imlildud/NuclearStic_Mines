## This is a GDscript Node wich gets automatically added as Autoload while installing the addon.
##
## It can run in the background to comunicate with Discord.
## You don't need to use it. If you remove it make sure to run [code]Engine.get_singleton("DiscordRPC").run_callbacks()[/code] in a [code]_process[/code] function.
##
## @tutorial: https://github.com/vaporvee/discord-rpc-godot/wiki
##
## LOCAL PATCH (NuclearStic Mines): the original script did
## `@onready var discord_rpc = Engine.get_singleton("DiscordRPC")` and called
## `run_callbacks()` unconditionally. When the GDExtension is not available
## (mobile/web exports, disabled plugin, failed load) the singleton is null,
## so `_ready()` raised "Failed to retrieve non-existent singleton" and
## `_process()` spammed a null-instance error every frame. Now it resolves
## defensively and disables polling when there is nothing to drive.
extends Node

var discord_rpc: Object = null


func _ready() -> void:
	if Engine.has_singleton("DiscordRPC"):
		discord_rpc = Engine.get_singleton("DiscordRPC")
	# Nothing to drive: stop polling instead of erroring every frame.
	set_process(discord_rpc != null)


func _process(_delta: float) -> void:
	discord_rpc.run_callbacks()
