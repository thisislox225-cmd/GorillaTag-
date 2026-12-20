extends Node
## Autoload "PlayFab": a small REST client.
##
## Client side  : anonymous login, role, owned cosmetics, equipped cosmetics, title data.
## Server side  : verify a player's session ticket, look up their role/inventory, ban.
##                (needs the title secret key in the PLAYFAB_SECRET_KEY environment variable;
##                 only ever set that on a machine you control, never in a client build)

const Config := preload("res://scripts/config.gd")

signal logged_in(ok: bool)

var title_id: String = Config.PLAYFAB_TITLE_ID
var is_logged_in := false
var playfab_id := ""
var session_ticket := ""
var entity_id := ""
var entity_type := ""
var entity_token := ""
var display_name := ""
var role := "guest"
var owned_ids: Array = []
var equipped_ids: Array = []
var last_error := ""


func is_configured() -> bool:
    return title_id != ""


func secret_key() -> String:
    return OS.get_environment("PLAYFAB_SECRET_KEY")


func can_verify() -> bool:
    return is_configured() and secret_key() != ""


# ----------------------------------------------------------------------
# HTTP
# ----------------------------------------------------------------------
func post(path: String, body: Dictionary, extra_headers: Array = []) -> Dictionary:
    ## Returns {"ok": bool, "data": Dictionary, "error": String}
    var req := HTTPRequest.new()
    req.timeout = 12.0
    add_child(req)
    var headers := PackedStringArray(["Content-Type: application/json"])
    for h in extra_headers:
        headers.append(str(h))
    var url := "https://%s.playfabapi.com%s" % [title_id, path]
    var err := req.request(url, headers, HTTPClient.METHOD_POST, JSON.stringify(body))
    if err != OK:
        req.queue_free()
        return {"ok": false, "data": {}, "error": "request failed to start (%d)" % err}
    var res: Array = await req.request_completed
    req.queue_free()
    var text: String = (res[3] as PackedByteArray).get_string_from_utf8()
    var parsed: Variant = JSON.parse_string(text)
    var d: Dictionary = parsed if parsed is Dictionary else {}
    if int(res[1]) != 200:
        var snippet := text.strip_edges().replace("\n", " ").substr(0, 90)
        var msg: String = str(d.get("errorMessage", d.get("error", "")))
        if msg == "":
            msg = "HTTP %d at %s.playfabapi.com %s" % [int(res[1]), title_id, snippet]
        elif d.has("errorDetails"):
            msg += " " + JSON.stringify(d["errorDetails"]).substr(0, 80)
        return {"ok": false, "data": d, "error": msg}
    var data: Variant = d.get("data", {})
    return {"ok": true, "data": data if data is Dictionary else {}, "error": ""}


func update_display_name(n: String) -> bool:
    ## Best effort: saves your chosen name on your PlayFab account (3-25 characters).
    if not is_logged_in:
        return false
    var r := await post("/Client/UpdateUserTitleDisplayName", {"DisplayName": n}, _client_headers())
    if r["ok"]:
        display_name = n
    return bool(r["ok"])


func _client_headers() -> Array:
    return ["X-Authorization: " + session_ticket]


func _server_headers() -> Array:
    return ["X-SecretKey: " + secret_key()]


func entity_key() -> Dictionary:
    return {"Id": entity_id, "Type": entity_type}


func entity_headers() -> Array:
    return ["X-EntityToken: " + entity_token]


# ----------------------------------------------------------------------
# Client: login + profile
# ----------------------------------------------------------------------
func _custom_id() -> String:
    var cfg := ConfigFile.new()
    var path := "user://playfab_id.cfg"
    if cfg.load(path) == OK and str(cfg.get_value("id", "custom", "")) != "":
        return str(cfg.get_value("id", "custom"))
    var id := ""
    var chars := "abcdefghijklmnopqrstuvwxyz0123456789"
    for i in 24:
        id += chars[randi() % chars.length()]
    cfg.set_value("id", "custom", id)
    cfg.save(path)
    return id


func login() -> bool:
    if not is_configured():
        last_error = "PlayFab Title ID not set (scripts/config.gd). Playing without an account."
        logged_in.emit(false)
        return false
    var r := await post("/Client/LoginWithCustomID", {
        "TitleId": title_id,
        "CustomId": _custom_id(),
        "CreateAccount": true,
        "InfoRequestParameters": {
            "GetPlayerProfile": true,
            "ProfileConstraints": {"ShowDisplayName": true},
        },
    })
    if not r["ok"]:
        last_error = "PlayFab login failed: " + str(r["error"])
        logged_in.emit(false)
        return false
    var d: Dictionary = r["data"]
    playfab_id = str(d.get("PlayFabId", ""))
    session_ticket = str(d.get("SessionTicket", ""))
    var et: Dictionary = d.get("EntityToken", {})
    entity_token = str(et.get("EntityToken", ""))
    var ent: Dictionary = et.get("Entity", {})
    entity_id = str(ent.get("Id", ""))
    entity_type = str(ent.get("Type", ""))
    var payload: Dictionary = d.get("InfoResultPayload", {})
    var profile: Dictionary = payload.get("PlayerProfile", {})
    display_name = str(profile.get("DisplayName", ""))
    if display_name == "":
        display_name = "Gorilla" + playfab_id.substr(maxi(0, playfab_id.length() - 4))
    is_logged_in = true
    await refresh_profile()
    logged_in.emit(true)
    return true


func refresh_profile() -> void:
    owned_ids = []
    var ro := await post("/Client/GetUserReadOnlyData", {"Keys": ["role", "cosmetics"]}, _client_headers())
    if ro["ok"]:
        var data: Dictionary = (ro["data"] as Dictionary).get("Data", {})
        role = _value(data, "role", "guest")
        owned_ids.append_array(_csv(_value(data, "cosmetics", "")))
    var inv := await post("/Client/GetUserInventory", {}, _client_headers())
    if inv["ok"]:
        for it in (inv["data"] as Dictionary).get("Inventory", []):
            var item_id := str((it as Dictionary).get("ItemId", ""))
            if item_id != "" and not owned_ids.has(item_id):
                owned_ids.append(item_id)
    var ud := await post("/Client/GetUserData", {"Keys": ["equipped"]}, _client_headers())
    if ud["ok"]:
        var data2: Dictionary = (ud["data"] as Dictionary).get("Data", {})
        var parsed: Variant = JSON.parse_string(_value(data2, "equipped", "[]"))
        equipped_ids = parsed if parsed is Array else []


func save_equipped(ids: Array) -> void:
    equipped_ids = ids.duplicate()
    if not is_logged_in:
        return
    await post("/Client/UpdateUserData", {"Data": {"equipped": JSON.stringify(ids)}}, _client_headers())


func get_title_json(key: String) -> Variant:
    ## Reads one PlayFab Title Data key and parses it as JSON.
    if not is_logged_in:
        return null
    var r := await post("/Client/GetTitleData", {"Keys": [key]}, _client_headers())
    if not r["ok"]:
        return null
    var data: Dictionary = (r["data"] as Dictionary).get("Data", {})
    if not data.has(key):
        return null
    return JSON.parse_string(str(data[key]))


func _value(data: Dictionary, key: String, fallback: String) -> String:
    if data.has(key) and data[key] is Dictionary:
        return str((data[key] as Dictionary).get("Value", fallback))
    return fallback


func _csv(s: String) -> Array:
    var out: Array = []
    for part in s.split(",", false):
        var t := part.strip_edges()
        if t != "":
            out.append(t)
    return out


# ----------------------------------------------------------------------
# Server: verify players, read their role, ban them
# ----------------------------------------------------------------------
func server_verify(ticket: String) -> Dictionary:
    ## {"ok", "playfab_id", "name"}
    var r := await post("/Server/AuthenticateSessionTicket", {"SessionTicket": ticket}, _server_headers())
    if not r["ok"]:
        return {"ok": false}
    var d: Dictionary = r["data"]
    if bool(d.get("IsSessionTicketExpired", true)):
        return {"ok": false}
    var info: Dictionary = d.get("UserInfo", {})
    var title_info: Dictionary = info.get("TitleInfo", {})
    if bool(title_info.get("isBanned", false)):
        return {"ok": false}
    var pid := str(info.get("PlayFabId", ""))
    if pid == "":
        return {"ok": false}
    var nm := str(title_info.get("DisplayName", ""))
    if nm == "":
        nm = "Gorilla" + pid.substr(maxi(0, pid.length() - 4))
    return {"ok": true, "playfab_id": pid, "name": nm}


func server_profile(pid: String) -> Dictionary:
    ## {"role", "owned"}
    var role_out := "guest"
    var owned: Array = []
    var ro := await post("/Server/GetUserReadOnlyData", {"PlayFabId": pid, "Keys": ["role", "cosmetics"]}, _server_headers())
    if ro["ok"]:
        var data: Dictionary = (ro["data"] as Dictionary).get("Data", {})
        role_out = _value(data, "role", "guest")
        owned.append_array(_csv(_value(data, "cosmetics", "")))
    var inv := await post("/Server/GetUserInventory", {"PlayFabId": pid}, _server_headers())
    if inv["ok"]:
        for it in (inv["data"] as Dictionary).get("Inventory", []):
            var item_id := str((it as Dictionary).get("ItemId", ""))
            if item_id != "" and not owned.has(item_id):
                owned.append(item_id)
    return {"role": role_out, "owned": owned}


func server_ban(pid: String, hours: float, reason: String) -> bool:
    var ban := {"PlayFabId": pid, "Reason": reason.substr(0, 140)}
    if hours > 0.0:
        ban["DurationInHours"] = hours
    var r := await post("/Server/BanUsers", {"Bans": [ban]}, _server_headers())
    return r["ok"]
