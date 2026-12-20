extends Node
## Autoload "Lobby": room codes and the public room list, using PlayFab Lobby
## as a directory. The actual game traffic is direct ENet to the host, so the
## host machine must be reachable: we try UPnP to open the port automatically,
## or set Config.PUBLIC_IP_OVERRIDE (and forward UDP 7777 yourself).
##
## Each room is one PlayFab lobby whose SearchData says how to reach it:
##   string_key1 = room code        number_key1 = port
##   string_key2 = kind             number_key2 = last heartbeat (unix time)
##   string_key3 = host address     number_key3 = current players

const Config := preload("res://scripts/config.gd")
const CODE_CHARS := "ABCDEFGHJKLMNPQRSTUVWXYZ"

var lobby_id := ""
var code := ""
var kind := ""
var external_ip := ""
var player_count := 1
var _upnp: UPNP
var _timer: Timer


func _ready() -> void:
    _timer = Timer.new()
    _timer.wait_time = Config.LOBBY_HEARTBEAT
    _timer.timeout.connect(_heartbeat)
    add_child(_timer)


func normalize(c: String) -> String:
    return c.strip_edges().to_upper()


func make_code() -> String:
    var s := ""
    for i in Config.CODE_LENGTH:
        s += CODE_CHARS[randi() % CODE_CHARS.length()]
    return s


func _open_port() -> String:
    if Config.PUBLIC_IP_OVERRIDE != "":
        return Config.PUBLIC_IP_OVERRIDE
    _upnp = UPNP.new()
    if _upnp.discover(2000, 2, "") != UPNP.UPNP_RESULT_SUCCESS:
        return ""
    var gw := _upnp.get_gateway()
    if gw == null or not gw.is_valid_gateway():
        return ""
    if _upnp.add_port_mapping(Config.PORT, Config.PORT, "GorillaTagVR", "UDP", 0) != UPNP.UPNP_RESULT_SUCCESS:
        return ""
    return _upnp.query_external_address()


func create(p_kind: String, p_code := "") -> Dictionary:
    ## Registers a room. Returns {"ok", "code", "ip", "listed", "warning"}
    kind = p_kind
    external_ip = _open_port()
    var warning := ""
    if external_ip == "":
        warning = "Could not open the port automatically - friends outside your network can't join. Forward UDP %d or set PUBLIC_IP_OVERRIDE." % Config.PORT
    if not PlayFab.is_logged_in:
        code = normalize(p_code) if p_code != "" else make_code()
        return {"ok": true, "code": code, "ip": external_ip, "listed": false,
            "warning": (warning + " " if warning != "" else "") + "Not signed in to PlayFab, so the room is not listed."}

    if p_code != "":
        code = normalize(p_code)
    else:
        for attempt in 6:
            code = make_code()
            var existing := await find_by_code(code)
            if existing.is_empty():
                break
    var now := Time.get_unix_time_from_system()
    var ent := PlayFab.entity_key()
    var r := await PlayFab.post("/Lobby/CreateLobby", {
        "MaxPlayers": Config.MAX_PLAYERS,
        "Owner": ent,
        "RestrictInvitesToLobbyOwner": false,
        "UseConnections": false,
        "AccessPolicy": "Public",
        "OwnerMigrationPolicy": "None",
        "Members": [{"MemberEntity": ent}],
        "SearchData": {
            "string_key1": code,
            "string_key2": kind,
            "string_key3": external_ip,
            "number_key1": Config.PORT,
            "number_key2": now,
            "number_key3": 1,
            "string_key4": Settings.queue,
            "string_key5": Settings.group if Settings.group != "" else "-",
        },
        "LobbyData": {"code": code},
    }, PlayFab.entity_headers())
    if not r["ok"]:
        return {"ok": true, "code": code, "ip": external_ip, "listed": false,
            "warning": "Room works locally but could not be listed: " + str(r["error"])}
    lobby_id = str((r["data"] as Dictionary).get("LobbyId", ""))
    _timer.start()
    return {"ok": true, "code": code, "ip": external_ip, "listed": true, "warning": warning}


func _summary_to_room(s: Dictionary) -> Dictionary:
    var sd: Dictionary = s.get("SearchData", {})
    return {
        "code": str(sd.get("string_key1", "")),
        "kind": str(sd.get("string_key2", "")),
        "ip": str(sd.get("string_key3", "")),
        "port": int(sd.get("number_key1", Config.PORT)),
        "heartbeat": float(sd.get("number_key2", 0)),
        "players": int(sd.get("number_key3", 1)),
        "max": int(s.get("MaxPlayers", Config.MAX_PLAYERS)),
        "queue": str(sd.get("string_key4", "default")),
        "group": str(sd.get("string_key5", "")),
    }


func _is_fresh(room: Dictionary) -> bool:
    return Time.get_unix_time_from_system() - float(room["heartbeat"]) <= Config.LOBBY_STALE_SECONDS


func find_by_code(c: String) -> Dictionary:
    if not PlayFab.is_logged_in:
        return {}
    var safe := normalize(c).replace("'", "")
    var r := await PlayFab.post("/Lobby/FindLobbies", {
        "Filter": "string_key1 eq '%s'" % safe,
        "Pagination": {"PageSizeRequested": 5},
    }, PlayFab.entity_headers())
    if not r["ok"]:
        return {}
    for s in (r["data"] as Dictionary).get("Lobbies", []):
        var room := _summary_to_room(s)
        if room["ip"] != "" and _is_fresh(room):
            return room
    return {}


func list_public() -> Array:
    var out: Array = []
    if PlayFab.is_logged_in:
        var r := await PlayFab.post("/Lobby/FindLobbies", {
            "Filter": "string_key2 eq 'public'",
            "Pagination": {"PageSizeRequested": 30},
        }, PlayFab.entity_headers())
        if r["ok"]:
            for s in (r["data"] as Dictionary).get("Lobbies", []):
                var room := _summary_to_room(s)
                if room["ip"] != "" and _is_fresh(room) and room["players"] < room["max"]:
                    out.append(room)
        # Always-on servers you list yourself in PlayFab Title Data key "public_servers":
        #   [{"name": "Official 1", "address": "1.2.3.4", "port": 7777}]
        var servers: Variant = await PlayFab.get_title_json("public_servers")
        if servers is Array:
            for sv in servers:
                var d: Dictionary = sv
                out.append({"code": str(d.get("name", "Server")), "kind": "public", "ip": str(d.get("address", "")),
                    "port": int(d.get("port", Config.PORT)), "players": -1, "max": Config.MAX_PLAYERS, "heartbeat": 0.0})
    return out


func _heartbeat() -> void:
    if lobby_id == "" or not PlayFab.is_logged_in:
        return
    await PlayFab.post("/Lobby/UpdateLobby", {
        "LobbyId": lobby_id,
        "SearchData": {"number_key2": Time.get_unix_time_from_system(), "number_key3": player_count},
    }, PlayFab.entity_headers())


func update_players(n: int) -> void:
    player_count = n


func close() -> void:
    _timer.stop()
    if lobby_id != "" and PlayFab.is_logged_in:
        await PlayFab.post("/Lobby/LeaveLobby", {"LobbyId": lobby_id, "MemberEntity": PlayFab.entity_key()}, PlayFab.entity_headers())
    lobby_id = ""
    if _upnp != null:
        _upnp.delete_port_mapping(Config.PORT, "UDP")
        _upnp = null
    code = ""
    kind = ""
