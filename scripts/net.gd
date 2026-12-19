extends Node
## Autoload "Net": creates the ENet peer. All game logic lives in game.gd.

const Config := preload("res://scripts/config.gd")


func start_server() -> Error:
    var peer := ENetMultiplayerPeer.new()
    var err := peer.create_server(Config.PORT, Config.MAX_PLAYERS)
    if err != OK:
        push_error("Could not start server on port %d (error %d)" % [Config.PORT, err])
        return err
    multiplayer.multiplayer_peer = peer
    return OK


func start_client(address: String, port: int = Config.PORT) -> Error:
    var peer := ENetMultiplayerPeer.new()
    var err := peer.create_client(address, port)
    if err != OK:
        push_error("Could not connect to %s:%d (error %d)" % [address, port, err])
        return err
    multiplayer.multiplayer_peer = peer
    return OK


func stop() -> void:
    if multiplayer.multiplayer_peer != null:
        multiplayer.multiplayer_peer.close()
    multiplayer.multiplayer_peer = null
