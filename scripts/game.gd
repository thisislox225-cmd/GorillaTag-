extends Node3D
## Main scene: world, menu, rooms, networking, PlayFab-verified joins,
## the tag rounds, and the server side of the owner-room guns.
##
## Who is who:
##   dedicated server : mode == "server" (headless, no player of its own)
##   host             : this machine is the server AND a player (mode == "host")
##   client           : joined someone else's room (mode == "client")
##   before joining   : mode == "menu"

const Config := preload("res://scripts/config.gd")
const PlayerScript := preload("res://scripts/player.gd")
const MenuScript := preload("res://scripts/menu.gd")
const MenuVRScript := preload("res://scripts/menu_vr.gd")
const StalkerScript := preload("res://scripts/stalker.gd")
const ComputerScript := preload("res://scripts/computer.gd")
const VoiceScript := preload("res://scripts/voice.gd")
const MusicScript := preload("res://scripts/music.gd")
const AntiCheatScript := preload("res://scripts/anticheat.gd")
const TouchScript := preload("res://scripts/touch_controls.gd")
const MAP_PATH := "res://assets/map/GorillaTagMap.glb"
const BANS_PATH := "user://bans.json"
const ADMIN_LOG_PATH := "user://admin_log.txt"

var mode: String = Config.DEFAULT_MODE
var address: String = Config.DEFAULT_ADDRESS
var xr_active := false
var computer: Node3D
var voice: Node

# Room
var room_kind := ""             # public | private | owner
var room_code := ""
var in_room := false
var notice := ""
var stalker: Node3D
var notice_until := 0.0
var _server_kind_arg := "public"
var _server_code_arg := ""

# Players and rounds
var players: Dictionary = {}        # peer_id -> player node
var ac = AntiCheatScript.new()          # server-side anti-cheat
var peer_info: Dictionary = {}      # peer_id -> {playfab_id, name, role, owned, verified, cos}
var infected: Dictionary = {}
var phase := "waiting"              # waiting | countdown | playing | intermission
var phase_time_left := 0.0
var immune_until: Dictionary = {}
var bans: Dictionary = {}           # key (PlayFab id or "ip:x.x.x.x") -> {reason, by, time}
var _authing: Dictionary = {}
var _last_fire: Dictionary = {}
var _connecting := false

# World
var map_root: Node3D
var players_root: Node3D
var spawner: MultiplayerSpawner

# Menu
var menu: Control
var menu_vr: Node3D
var menu_layer: CanvasLayer
var menu_open := false
var is_phone := false              # touchscreen, no headset: joystick + jump button
var touch: CanvasLayer
var menu_rig: Node3D
var menu_cam: Camera3D
var menu_left: XRController3D
var menu_right: XRController3D
var _menu_btn_prev := false


func _ready() -> void:
    _parse_args()
    _setup_xr()
    _build_world()
    voice = VoiceScript.new()
    voice.name = "Voice"
    voice.set("game", self)
    add_child(voice)
    _connect_signals()
    ac.game = self
    _load_bans()
    if mode == "server":
        _start_dedicated()
        return
    _build_menu_rig()
    _build_menu()
    is_phone = not xr_active and (OS.has_feature("mobile") or DisplayServer.is_touchscreen_available())
    if is_phone:
        touch = TouchScript.new()
        touch.connect("menu_pressed", _toggle_menu)
        add_child(touch)
        _open_menu()           # phones use the flat menu; the computer needs a headset or keyboard
    else:
        _close_menu()          # the computer in the stump is the menu now (left menu button still opens the old panel)
    Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
    if PlayFab.is_configured():
        _status("Signing in...")
    var ok := await PlayFab.login()
    if not ok and PlayFab.last_error != "":
        print(PlayFab.last_error)
    menu.show_main()
    if not ok and PlayFab.is_configured():
        _status(PlayFab.last_error)
    if computer != null:
        computer.call("refresh")
    match mode:
        "host":
            await _host_room("public")
        "join":
            _join(address, Config.PORT)


# ----------------------------------------------------------------------
# Startup
# ----------------------------------------------------------------------
func _parse_args() -> void:
    var args: Array = []
    args.append_array(OS.get_cmdline_user_args())
    args.append_array(OS.get_cmdline_args())
    for a in args:
        var s: String = str(a)
        if s == "--server":
            mode = "server"
        elif s == "--host":
            mode = "host"
        elif s.begins_with("--join="):
            mode = "join"
            address = s.substr(7)
        elif s.begins_with("--room="):
            _server_kind_arg = s.substr(7)
        elif s.begins_with("--code="):
            _server_code_arg = s.substr(7).to_upper()
    if DisplayServer.get_name() == "headless":
        mode = "server"


func _setup_xr() -> void:
    xr_active = false
    if mode == "server":
        return
    var xr := XRServer.find_interface("OpenXR")
    if xr == null:
        print("OpenXR interface not found - running in desktop fallback mode.")
        return
    if not xr.is_initialized():
        xr.initialize()
    if xr.is_initialized():
        get_viewport().use_xr = true
        DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
        xr_active = true
        print("OpenXR initialised.")
    else:
        print("OpenXR failed to initialise - running in desktop fallback mode.")


func _build_world() -> void:
    players_root = Node3D.new()
    players_root.name = "Players"
    add_child(players_root)

    spawner = MultiplayerSpawner.new()
    spawner.name = "Spawner"
    add_child(spawner)
    spawner.spawn_path = players_root.get_path()
    spawner.spawn_function = _spawn_player

    if mode == "server":
        return   # a dedicated server doesn't need the map

    # ---- horror lighting: night, fog, almost no ambient light ----
    var env := Environment.new()
    env.background_mode = Environment.BG_COLOR
    env.background_color = Color(0.015, 0.02, 0.03)
    env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
    env.ambient_light_color = Color(0.10, 0.13, 0.22)
    env.ambient_light_energy = 0.35
    env.fog_enabled = true
    env.fog_light_color = Color(0.03, 0.04, 0.06)
    env.fog_density = 0.045
    env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
    env.adjustment_enabled = true
    env.adjustment_saturation = 0.55
    env.adjustment_contrast = 1.15
    var we := WorldEnvironment.new()
    we.environment = env
    add_child(we)

    var sun := DirectionalLight3D.new()      # a weak, cold moon
    sun.rotation_degrees = Vector3(-50.0, 35.0, 0.0)
    sun.light_energy = 0.25
    sun.light_color = Color(0.45, 0.55, 0.9)
    add_child(sun)

    var horror := Node.new()
    horror.set_script(load("res://scripts/horror.gd"))
    horror.set("game", self)
    horror.set("moon", sun)
    horror.set("env", env)
    horror.name = "Horror"
    add_child(horror)
    if mode != "server":
        var music := Node.new()
        music.set_script(MusicScript)
        music.set("game", self)
        music.set("horror", horror)
        music.name = "Music"
        add_child(music)

    var scene := load(MAP_PATH) as PackedScene
    if scene == null:
        push_error("Could not load map: " + MAP_PATH)
        return
    map_root = scene.instantiate()
    add_child(map_root)
    _strip_lights_and_cameras(map_root)
    _hide_map_nodes(map_root)
    _build_map_collision(map_root)
    _build_stump_light()


func _build_stump_light() -> void:
    ## Lights up the whole Stump (the tree room with the computer) so it is never dark in there.
    var main := OmniLight3D.new()
    main.name = "StumpLight"
    main.position = Config.STUMP_CENTER + Vector3(0.0, 2.6, 0.0)
    main.omni_range = Config.STUMP_LIGHT_RANGE
    main.omni_attenuation = 0.8
    main.light_energy = Config.STUMP_LIGHT_ENERGY
    main.light_color = Color(1.0, 0.86, 0.62)
    main.shadow_enabled = false
    add_child(main)
    var fill := OmniLight3D.new()
    fill.name = "StumpFill"
    fill.position = Config.COMPUTER_FILL_POS      # over the computer
    fill.omni_range = 5.5
    fill.light_energy = 1.4
    fill.light_color = Color(0.85, 0.95, 1.0)
    fill.shadow_enabled = false
    add_child(fill)

    computer = ComputerScript.new()
    computer.name = "Computer"
    computer.set("game", self)
    add_child(computer)
    computer.call("setup", map_root)
    computer.connect("action", _on_computer_action)


func _strip_lights_and_cameras(n: Node) -> void:
    # The GLB carries Blender's lights/cameras. Their intensities are in
    # physical units, so we use our own sun + sky instead.
    for c in n.get_children():
        if c is Light3D or c is Camera3D:
            c.queue_free()
        else:
            _strip_lights_and_cameras(c)


func _hide_map_nodes(root: Node) -> void:
    ## The Blender project has a huge sky ball around the map: it would ruin the night.
    for nm in Config.HIDDEN_MAP_NODES:
        var n := root.find_child(nm, true, false)
        if n is Node3D:
            (n as Node3D).visible = false


func _collect_meshes(n: Node, out: Array) -> void:
    for c in n.get_children():
        if c is MeshInstance3D and (c as Node3D).visible:
            out.append(c)
        _collect_meshes(c, out)


func _is_no_collision(mi: MeshInstance3D) -> bool:
    var mesh := mi.mesh
    if mesh == null or mesh.get_surface_count() == 0:
        return true
    for s in mesh.get_surface_count():
        var mat := mesh.surface_get_material(s)
        var mat_name := ""
        if mat != null:
            mat_name = mat.resource_name.to_lower()
        var skip := false
        for key in Config.NO_COLLISION_MATERIALS:
            if mat_name.contains(key):
                skip = true
        if not skip:
            return false   # at least one solid surface
    return true


func _build_map_collision(root: Node3D) -> void:
    # One static body with one trimesh, with every node's transform baked in
    # (the GLB has scaled/rotated nodes, and physics bodies hate scale).
    var meshes: Array = []
    _collect_meshes(root, meshes)
    var faces := PackedVector3Array()
    for mi in meshes:
        if _is_no_collision(mi):
            continue
        var f: PackedVector3Array = mi.mesh.get_faces()
        if f.is_empty():
            continue
        var xf: Transform3D = mi.global_transform
        faces.append_array(xf * f)
    if faces.is_empty():
        push_error("No collision faces built from map.")
        return
    var shape := ConcavePolygonShape3D.new()
    shape.backface_collision = true
    shape.set_faces(faces)
    var cs := CollisionShape3D.new()
    cs.shape = shape
    var body := StaticBody3D.new()
    body.name = "MapCollision"
    body.add_child(cs)
    add_child(body)
    print("Map collision built: %d triangles." % (faces.size() / 3))


func _connect_signals() -> void:
    multiplayer.peer_connected.connect(_on_peer_connected)
    multiplayer.peer_disconnected.connect(_on_peer_disconnected)
    multiplayer.connected_to_server.connect(_on_connected_to_server)
    multiplayer.connection_failed.connect(_on_connection_failed)
    multiplayer.server_disconnected.connect(_on_server_disconnected)


# ----------------------------------------------------------------------
# Menu rig + menu
# ----------------------------------------------------------------------
func _build_menu_rig() -> void:
    _free_menu_rig()
    menu_rig = Node3D.new()
    menu_rig.name = "MenuRig"
    add_child(menu_rig)
    var base: Vector3 = Config.COMPUTER_STAND + Vector3(0.0, Config.COMPUTER_RIG_Y_OFFSET, 0.0)
    if xr_active:
        var origin := XROrigin3D.new()
        menu_rig.add_child(origin)
        origin.global_position = base
        origin.rotate_y(Config.COMPUTER_YAW)      # face the screen
        var cam := XRCamera3D.new()
        origin.add_child(cam)
        menu_cam = cam
        menu_left = XRController3D.new()
        menu_left.tracker = &"left_hand"
        menu_left.pose = &"grip"
        origin.add_child(menu_left)
        menu_right = XRController3D.new()
        menu_right.tracker = &"right_hand"
        menu_right.pose = &"aim"
        origin.add_child(menu_right)
        origin.current = true
    else:
        menu_cam = Camera3D.new()
        menu_rig.add_child(menu_cam)
        menu_cam.look_at_from_position(Config.COMPUTER_CAM_POS, Config.COMPUTER_CAM_LOOK)
    menu_cam.current = true


func _free_menu_rig() -> void:
    if menu_rig != null:
        menu_rig.queue_free()
    menu_rig = null
    menu_cam = null
    menu_left = null
    menu_right = null


func _build_menu() -> void:
    menu = MenuScript.new()
    menu.game = self
    menu.action.connect(_on_menu_action)
    if xr_active:
        menu_vr = MenuVRScript.new()
        add_child(menu_vr)
        menu_vr.setup(menu)
    else:
        menu_layer = CanvasLayer.new()
        menu_layer.layer = 10
        add_child(menu_layer)
        menu.position = Vector2(40.0, 40.0)
        menu.custom_minimum_size = Vector2(900.0, 680.0)
        menu_layer.add_child(menu)


func _local_player() -> Node:
    if not multiplayer.has_multiplayer_peer() or mode == "server":
        return null
    return players.get(multiplayer.get_unique_id())


func _head_transform() -> Transform3D:
    var lp := _local_player()
    if lp != null and lp.get("camera") != null:
        return (lp.get("camera") as Node3D).global_transform
    if menu_cam != null:
        return menu_cam.global_transform
    return Transform3D.IDENTITY


func _open_menu() -> void:
    menu_open = true
    if touch != null:
        touch.set("hidden_for_menu", true)
        touch.call("release_all")
    if menu != null and menu.has_method("show_main"):
        menu.call("show_main")
    if xr_active:
        menu_vr.visible = true
        menu_vr.place_in_front_of(_head_transform())
    else:
        menu_layer.visible = true
        Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _show_start_menu() -> void:
    ## Back at the start: phones get the flat menu, headsets/PC use the computer in the stump.
    if is_phone:
        _open_menu()
    else:
        _close_menu()


func _close_menu() -> void:
    menu_open = false
    if touch != null:
        touch.set("hidden_for_menu", false)
    if xr_active:
        if menu_vr != null:
            menu_vr.visible = false
    else:
        if menu_layer != null:
            menu_layer.visible = false
        if _local_player() != null:
            Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _toggle_menu() -> void:
    if menu_open:
        _close_menu()
    else:
        _open_menu()


func _unhandled_input(event: InputEvent) -> void:
    var key := event as InputEventKey
    if key != null and key.pressed and not key.echo and key.keycode == KEY_TAB and not xr_active and mode != "server":
        _toggle_menu()


func _process(delta: float) -> void:
    # Clients count the clock down locally; the server does it in _physics_process.
    if multiplayer.has_multiplayer_peer() and not multiplayer.is_server():
        phase_time_left = maxf(0.0, phase_time_left - delta)
    if mode == "server" or menu == null:
        return
    if xr_active and menu_vr != null:
        var lp := _local_player()
        var ptr: Node3D = menu_right
        var left: Node3D = menu_left
        if lp != null and lp.get("aim_r") != null:
            ptr = lp.get("aim_r")
            left = (lp.get("hands") as Array)[0] if (lp.get("hands") as Array).size() == 2 else null
        menu_vr.pointer = ptr
        menu_vr.trigger = ptr as XRController3D
        var pressed := false
        if left != null and left is XRController3D:
            pressed = (left as XRController3D).is_button_pressed("menu_button")
        if pressed and not _menu_btn_prev:
            _toggle_menu()
        _menu_btn_prev = pressed


func say(text: String, seconds := 8.0) -> void:
    notice = text
    notice_until = Time.get_ticks_msec() / 1000.0 + seconds


func _status(text: String) -> void:
    if menu != null:
        menu.set_status(text)
    if computer != null:
        computer.call("set_status", text)


func hand_nodes() -> Array:
    ## The two controllers that can press the computer's keys right now.
    var lp := _local_player()
    if lp != null and lp.get("hands") is Array and (lp.get("hands") as Array).size() == 2:
        return lp.get("hands")
    if menu_left != null and menu_right != null:
        return [menu_left, menu_right]
    return []


func _on_computer_action(act: String, arg: String) -> void:
    match act:
        "join_or_create":
            await _join_or_create(arg)
        "quick":
            await _quick_play()
        "leave":
            if in_room:
                await _return_to_menu("You left the room.")
        "create":
            await _host_room(arg)
        "equip":
            _toggle_equip(arg)
        "color":
            apply_color_change()
        "name":
            if PlayFab.is_logged_in:
                await PlayFab.update_display_name(arg)


# ----------------------------------------------------------------------
# Menu actions
# ----------------------------------------------------------------------
func _on_menu_action(act: String, arg: String) -> void:
    match act:
        "quick":
            await _quick_play()
        "list":
            _status("Searching...")
            var rooms := await Lobby.list_public()
            menu.show_rooms(rooms)
        "create":
            await _host_room(arg)
        "join_code":
            await _join_code(arg)
        "join_addr":
            var parts := arg.rsplit(":", true, 1)
            _join(parts[0], int(parts[1]))
        "equip":
            _toggle_equip(arg)
        "leave":
            await _return_to_menu("You left the room.")
        "close":
            _close_menu()
        "quit":
            get_tree().quit()


func _quick_play() -> void:
    _status("Looking for a room...")
    var rooms := await Lobby.list_public()
    var best: Dictionary = {}
    var best_score := -1.0
    for r in rooms:
        var d: Dictionary = r
        if int(d["players"]) < 0:
            continue
        var score := float(d["players"])
        if Settings.group != "" and str(d.get("group", "")) == Settings.group:
            score += 1000.0
        if str(d.get("queue", "default")) == Settings.queue:
            score += 100.0
        if score > best_score:
            best_score = score
            best = d
    if best.is_empty() and not rooms.is_empty():
        best = rooms[0]
    if best.is_empty():
        await _host_room("public")
    else:
        _join(str(best["ip"]), int(best["port"]))


func _join_or_create(c: String) -> void:
    if in_room or _connecting:
        _status("You are already in a room. Leave it first.")
        return
    var code := Lobby.normalize(c)
    if code == "":
        return
    _status("Looking for room %s ..." % code)
    var room := await Lobby.find_by_code(code)
    if not room.is_empty():
        _join(str(room["ip"]), int(room["port"]))
        return
    if not PlayFab.is_logged_in:
        _status("Room codes need a PlayFab sign-in.")
        return
    _status("Making room %s ..." % code)
    await _host_room("private", code)


func _join_code(c: String) -> void:
    _status("Looking up room %s ..." % c)
    var room := await Lobby.find_by_code(c)
    if room.is_empty():
        if not PlayFab.is_logged_in:
            _status("Room codes need a PlayFab sign-in.")
        else:
            _status("No room with code %s (or it just closed)." % c)
        return
    _join(str(room["ip"]), int(room["port"]))


func _host_room(kind: String, want_code := "") -> void:
    if _connecting or in_room:
        return
    if kind == "owner" and not Config.OWNER_ROOM_ROLES.has(PlayFab.role):
        _status("The owner room is for owners only.")
        return
    _connecting = true
    _status("Creating room...")
    var r := await Lobby.create(kind, want_code)
    if Net.start_server() != OK:
        _connecting = false
        _status("Could not start the server (is UDP %d already in use?)" % Config.PORT)
        await Lobby.close()
        return
    mode = "host"
    room_kind = kind
    room_code = str(r["code"])
    in_room = true
    _connecting = false
    peer_info[1] = {
        "playfab_id": PlayFab.playfab_id if PlayFab.is_logged_in else "host_local",
        "name": Settings.effective_name(),
        "role": PlayFab.role,
        "owned": PlayFab.owned_ids,
        "verified": PlayFab.is_logged_in,
        "cos": Cosmetics.filter_allowed(PlayFab.equipped_ids, PlayFab.role, PlayFab.owned_ids),
        "col": Settings.color_array(),
    }
    spawner.spawn(_spawn_data(1))
    var msg := "Room code: %s" % room_code
    if kind == "owner" and not PlayFab.can_verify():
        msg += "\nOthers can't join until this machine has PLAYFAB_SECRET_KEY set."
    if str(r.get("warning", "")) != "":
        msg += "\n" + str(r["warning"])
    say(msg, 20.0)
    _close_menu()


func _join(ip: String, port: int) -> void:
    if _connecting or in_room:
        return
    _connecting = true
    _status("Connecting to %s ..." % ip)
    if Net.start_client(ip, port) != OK:
        _connecting = false
        _status("Could not connect to %s." % ip)
        return
    mode = "client"
    await get_tree().create_timer(12.0).timeout
    if _connecting:      # never got a welcome
        _connecting = false
        Net.stop()
        mode = "menu"
        _status("Could not connect (timed out).")


func _start_stalker() -> void:
    if stalker != null:
        stalker.queue_free()
    stalker = Node3D.new()
    stalker.set_script(StalkerScript)
    stalker.call("setup", self)
    add_child(stalker)


func _return_to_menu(message: String) -> void:
    if stalker != null:
        stalker.queue_free()
        stalker = null
    var was_host := multiplayer.has_multiplayer_peer() and multiplayer.is_server()
    _build_menu_rig()
    Net.stop()
    for p in players_root.get_children():
        p.queue_free()
    players.clear()
    peer_info.clear()
    infected.clear()
    in_room = false
    room_kind = ""
    room_code = ""
    _connecting = false
    phase = "waiting"
    mode = "menu"
    if was_host:
        await Lobby.close()
    _show_start_menu()
    Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
    _status(message)


func _toggle_equip(id: String) -> void:
    var ids: Array = PlayFab.equipped_ids.duplicate()
    if ids.has(id):
        ids.erase(id)
    else:
        var slot := str(Cosmetics.get_item(id).get("slot", "head"))
        for other in ids.duplicate():
            if str(Cosmetics.get_item(str(other)).get("slot", "head")) == slot:
                ids.erase(other)
        ids.append(id)
    ids = Cosmetics.filter_allowed(ids, PlayFab.role, PlayFab.owned_ids)
    PlayFab.save_equipped(ids)
    menu.refresh()
    if in_room and multiplayer.has_multiplayer_peer():
        if multiplayer.is_server():
            _server_set_cosmetics(multiplayer.get_unique_id(), ids)
        else:
            rpc_id(1, "_net_equip", ids)


# ----------------------------------------------------------------------
# Dedicated server
# ----------------------------------------------------------------------
func _start_dedicated() -> void:
    room_kind = _server_kind_arg if ["public", "private", "owner"].has(_server_kind_arg) else "public"
    room_code = _server_code_arg if _server_code_arg != "" else Lobby.make_code()
    if room_kind == "owner" and not PlayFab.can_verify():
        push_error("Owner rooms need PLAYFAB_SECRET_KEY (and the title id in config.gd) to verify players. Exiting.")
        get_tree().quit(1)
        return
    if PlayFab.can_verify() == false and Config.REQUIRE_AUTH:
        push_error("REQUIRE_AUTH is on but PLAYFAB_SECRET_KEY is not set. Exiting.")
        get_tree().quit(1)
        return
    if Net.start_server() == OK:
        in_room = true
        print("Dedicated %s room '%s' on UDP %d (verification: %s)" % [room_kind, room_code, Config.PORT, str(PlayFab.can_verify())])


# ----------------------------------------------------------------------
# Players, auth, rooms (server side)
# ----------------------------------------------------------------------
func _spawn_data(id: int) -> Dictionary:
    var info: Dictionary = peer_info.get(id, {})
    return {"id": id, "name": info.get("name", "Gorilla"), "role": info.get("role", "guest"), "cos": info.get("cos", []), "col": info.get("col", [])}


func _spawn_player(data: Variant) -> Node:
    # Runs on every peer with the same data, so all peers build the same node.
    var d: Dictionary = data
    var p := Node3D.new()
    p.set_script(PlayerScript)
    p.name = str(int(d["id"]))
    p.set_multiplayer_authority(int(d["id"]))
    p.set("peer_id", int(d["id"]))
    p.set("game", self)
    p.set("display_name", str(d.get("name", "Gorilla")))
    p.set("role", str(d.get("role", "guest")))
    p.set("cosmetic_ids", d.get("cos", []))
    p.set("color_rgb", d.get("col", []))
    return p


func register_player(p: Node) -> void:
    var id := int(p.get("peer_id"))
    players[id] = p
    Lobby.update_players(players.size())
    if mode != "server" and multiplayer.has_multiplayer_peer() and id == multiplayer.get_unique_id():
        _free_menu_rig()


func unregister_player(p: Node) -> void:
    var id := int(p.get("peer_id"))
    if players.get(id) == p:
        players.erase(id)
        Lobby.update_players(players.size())


func _ip_key(id: int) -> String:
    var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
    if enet != null:
        var pp := enet.get_peer(id)
        if pp != null:
            return "ip:" + pp.get_remote_address()
    return "ip:unknown"


func _clean_name(s: String) -> String:
    var out := ""
    for ch in s.strip_edges():
        if out.length() < 16 and ch.unicode_at(0) >= 32 and ch.unicode_at(0) != 127:
            out += ch
    return out if out != "" else "Gorilla"


func _on_peer_connected(id: int) -> void:
    if not multiplayer.is_server():
        return
    if bans.has(_ip_key(id)):
        _kick(id, "You are banned from this server.")
        return
    _auth_timeout(id)


func _auth_timeout(id: int) -> void:
    await get_tree().create_timer(10.0).timeout
    if multiplayer.has_multiplayer_peer() and multiplayer.get_peers().has(id) and not peer_info.has(id):
        _disconnect_peer(id)


func _disconnect_peer(id: int) -> void:
    var enet := multiplayer.multiplayer_peer as ENetMultiplayerPeer
    if enet != null:
        enet.disconnect_peer(id)


func _ac_kick(id: int, reason: String) -> void:
    ## Called by the anti-cheat when a player collects too many strikes.
    if not Config.AC_ENABLED or not multiplayer.is_server() or id == multiplayer.get_unique_id():
        return
    var info: Dictionary = peer_info.get(id, {})
    var who := str(info.get("name", "?"))
    var secs := 0.0
    for key in [str(info.get("playfab_id", "")), _ip_key(id)]:
        if key != "":
            secs = maxf(secs, ac.note_kick(key))
    _admin_log("ANTICHEAT KICKED %s (peer %d, %s) for %s - locked out %d s" % [who, id, str(info.get("playfab_id", "")), reason, int(secs)])
    _kick(id, "Removed by anti-cheat (%s)." % reason)


func _kick(id: int, reason: String) -> void:
    rpc_id(id, "_net_reject", reason)
    await get_tree().create_timer(0.4).timeout
    _disconnect_peer(id)


func _on_peer_disconnected(id: int) -> void:
    if not multiplayer.is_server():
        return
    if players.has(id):
        players[id].queue_free()
    players.erase(id)
    peer_info.erase(id)
    infected.erase(id)
    ac.forget(id)
    Lobby.update_players(players.size())
    _broadcast()


func _on_connected_to_server() -> void:
    rpc_id(1, "_net_auth", Settings.effective_name(), PlayFab.session_ticket, PlayFab.equipped_ids, Settings.color_array())


func _on_connection_failed() -> void:
    _connecting = false
    Net.stop()
    mode = "menu"
    if menu != null:
        _status("Connection failed.")


func _on_server_disconnected() -> void:
    if mode == "server":
        return
    await _return_to_menu("Disconnected from the room.")


func _authenticate(id: int, p_name: String, ticket: String) -> Dictionary:
    if PlayFab.can_verify():
        var v := await PlayFab.server_verify(ticket)
        if not v["ok"]:
            return {}
        var prof := await PlayFab.server_profile(str(v["playfab_id"]))
        return {"playfab_id": v["playfab_id"], "name": v["name"], "role": prof["role"], "owned": prof["owned"], "verified": true}
    if Config.REQUIRE_AUTH:
        return {}
    # Unverified (local testing / friends on a LAN): no roles unless DEV_ALL_OWNER
    return {
        "playfab_id": "guest_%d" % id,
        "name": _clean_name(p_name),
        "role": "owner" if Config.DEV_ALL_OWNER else "guest",
        "owned": [],
        "verified": false,
    }


@rpc("any_peer", "call_remote", "reliable")
func _net_auth(p_name: String, ticket: String, want_cos: Array, want_col: Array) -> void:
    if not multiplayer.is_server():
        return
    var id := multiplayer.get_remote_sender_id()
    if peer_info.has(id) or _authing.has(id):
        return
    _authing[id] = true
    var info := await _authenticate(id, p_name, ticket)
    _authing.erase(id)
    if not multiplayer.has_multiplayer_peer() or not multiplayer.get_peers().has(id):
        return
    if info.is_empty():
        _kick(id, "Sign-in could not be verified.")
        return
    if bans.has(str(info["playfab_id"])) or bans.has(_ip_key(id)):
        _kick(id, "You are banned from this server.")
        return
    var wait: float = maxf(ac.locked_out(str(info["playfab_id"])), ac.locked_out(_ip_key(id)))
    if wait > 0.0:
        _kick(id, "Anti-cheat: you were removed from this room. Try again in %d minutes." % ceili(wait / 60.0))
        return
    if room_kind == "owner" and not Config.OWNER_ROOM_ROLES.has(str(info["role"])):
        _kick(id, "This is an owner room.")
        return
    if players.size() >= Config.MAX_PLAYERS:
        _kick(id, "Room is full.")
        return
    info["cos"] = Cosmetics.filter_allowed(want_cos, str(info["role"]), info["owned"])
    info["col"] = _clean_col(want_col)
    peer_info[id] = info
    rpc_id(id, "_net_welcome", room_kind, room_code)
    spawner.spawn(_spawn_data(id))
    rpc_id(id, "_net_state", phase, phase_time_left, infected.keys())


@rpc("authority", "call_remote", "reliable")
func _net_welcome(kind: String, code: String) -> void:
    room_kind = kind
    room_code = code
    in_room = true
    _connecting = false
    mode = "client"
    say("Room code: %s" % code, 12.0)
    _close_menu()
    if code == Config.STALKER_CODE and not (Config.STALKER_PC_ONLY and xr_active):
        _start_stalker()


@rpc("authority", "call_remote", "reliable")
func _net_reject(reason: String) -> void:
    _connecting = false
    Net.stop()
    mode = "menu"
    in_room = false
    _show_start_menu()
    _status(reason)


@rpc("authority", "call_remote", "reliable")
func _net_kicked(reason: String) -> void:
    await _return_to_menu(reason)


# ----------------------------------------------------------------------
# Fur colour over the network
# ----------------------------------------------------------------------
func _clean_col(col: Variant) -> Array:
    if not (col is Array) or (col as Array).size() != 3:
        return []
    var c: Array = col
    return [clampi(int(c[0]), 0, 9), clampi(int(c[1]), 0, 9), clampi(int(c[2]), 0, 9)]


func apply_color_change() -> void:
    ## Called after the computer's COLOR page changes your colour.
    if not in_room or not multiplayer.has_multiplayer_peer():
        return
    if multiplayer.is_server():
        _server_set_color(multiplayer.get_unique_id(), Settings.color_array())
    else:
        rpc_id(1, "_net_set_color", Settings.color_array())


@rpc("any_peer", "call_remote", "reliable")
func _net_set_color(col: Array) -> void:
    if multiplayer.is_server():
        if not ac.rate_ok(multiplayer.get_remote_sender_id(), "color", 2.0, 4.0):
            return
        _server_set_color(multiplayer.get_remote_sender_id(), col)


func _server_set_color(id: int, col: Array) -> void:
    var info: Dictionary = peer_info.get(id, {})
    if info.is_empty():
        return
    var ok := _clean_col(col)
    info["col"] = ok
    rpc("_net_color", id, ok)


@rpc("authority", "call_local", "reliable")
func _net_color(id: int, col: Array) -> void:
    if players.has(id):
        players[id].call("set_color", col)


# ----------------------------------------------------------------------
# Cosmetics over the network
# ----------------------------------------------------------------------
@rpc("any_peer", "call_remote", "reliable")
func _net_equip(ids: Array) -> void:
    if multiplayer.is_server():
        if ids.size() > 16 or not ac.rate_ok(multiplayer.get_remote_sender_id(), "equip", 2.0, 4.0):
            return
        _server_set_cosmetics(multiplayer.get_remote_sender_id(), ids)


func _server_set_cosmetics(id: int, wanted: Array) -> void:
    var info: Dictionary = peer_info.get(id, {})
    if info.is_empty():
        return
    var ok := Cosmetics.filter_allowed(wanted, str(info["role"]), info["owned"])
    info["cos"] = ok
    rpc("_net_cosmetics", id, ok)


@rpc("authority", "call_local", "reliable")
func _net_cosmetics(id: int, ids: Array) -> void:
    if players.has(id):
        players[id].call("set_cosmetics", ids)


# ----------------------------------------------------------------------
# Owner-room guns (server decides everything)
# ----------------------------------------------------------------------
func request_fire(kind: String, origin: Vector3, dir: Vector3) -> void:
    if not multiplayer.has_multiplayer_peer():
        return
    if multiplayer.is_server():
        _server_fire(multiplayer.get_unique_id(), kind, origin, dir)
    else:
        rpc_id(1, "_net_fire", kind, origin, dir)


@rpc("any_peer", "call_remote", "reliable")
func _net_fire(kind: String, origin: Vector3, dir: Vector3) -> void:
    if multiplayer.is_server():
        if not ac.rate_ok(multiplayer.get_remote_sender_id(), "fire", 6.0, 8.0):
            return
        _server_fire(multiplayer.get_remote_sender_id(), kind, origin, dir)


func _can_use_guns(id: int) -> bool:
    var info: Dictionary = peer_info.get(id, {})
    if info.is_empty() or room_kind != "owner":
        return false
    if not Config.GUN_ROLES.has(str(info["role"])):
        return false
    return bool(info["verified"]) or Config.DEV_ALL_OWNER


func _ray_sphere(o: Vector3, d: Vector3, c: Vector3, r: float) -> float:
    var oc := o - c
    var b := oc.dot(d)
    var cc := oc.dot(oc) - r * r
    var disc := b * b - cc
    if disc < 0.0:
        return -1.0
    var s := sqrt(disc)
    var t := -b - s
    if t < 0.0:
        t = -b + s
    return t


func _server_fire(shooter: int, kind: String, origin: Vector3, dir: Vector3) -> void:
    if kind != "kill" and kind != "ban":
        return
    if not _can_use_guns(shooter):
        return
    var now := Time.get_ticks_msec() / 1000.0
    if now - float(_last_fire.get(shooter, -10.0)) < 0.25:
        return
    _last_fire[shooter] = now
    var d := dir.normalized()
    if d.length() < 0.5:
        return

    var best := -1
    var best_t := Config.GUN_RANGE
    for id in players.keys():
        if id == shooter:
            continue
        if Config.GUN_ROLES.has(str(peer_info.get(id, {}).get("role", ""))):
            continue      # other owners can't be shot
        var hp: Vector3 = players[id].head_xf.origin
        for sph in [[hp, 0.25], [hp + Vector3(0.0, -0.35, 0.0), 0.32]]:
            var t := _ray_sphere(origin, d, sph[0], sph[1])
            if t >= 0.0 and t < best_t:
                best_t = t
                best = id
    rpc("_net_beam", origin, origin + d * best_t, kind)
    if best < 0:
        return
    var who := str(peer_info.get(shooter, {}).get("name", "?"))
    var target_name := str(peer_info.get(best, {}).get("name", "?"))
    if kind == "kill":
        _admin_log("%s KILLED %s" % [who, target_name])
        rpc("_net_killed", best)
    else:
        _admin_log("%s BANNED %s (%s)" % [who, target_name, str(peer_info.get(best, {}).get("playfab_id", ""))])
        _server_ban(shooter, best)


func _server_ban(shooter: int, target: int) -> void:
    var info: Dictionary = peer_info.get(target, {})
    if info.is_empty():
        return
    var verified: bool = bool(info["verified"])
    var key: String = str(info["playfab_id"]) if verified else _ip_key(target)
    var reason := "Banned by owner"
    bans[key] = {
        "reason": reason,
        "by": str(peer_info.get(shooter, {}).get("playfab_id", "")),
        "time": Time.get_datetime_string_from_system(true),
    }
    _save_bans()
    if verified and PlayFab.can_verify():
        PlayFab.server_ban(str(info["playfab_id"]), Config.BAN_HOURS, reason)
    rpc_id(target, "_net_kicked", "You were banned from this room.")
    await get_tree().create_timer(0.4).timeout
    _disconnect_peer(target)


@rpc("authority", "call_local", "unreliable")
func _net_beam(from: Vector3, to: Vector3, kind: String) -> void:
    if mode == "server":
        return
    var mi := MeshInstance3D.new()
    var cyl := CylinderMesh.new()
    cyl.top_radius = 0.012
    cyl.bottom_radius = 0.012
    cyl.height = from.distance_to(to)
    mi.mesh = cyl
    var mat := StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.albedo_color = Color(1.0, 0.15, 0.15) if kind == "kill" else Color(0.7, 0.25, 1.0)
    mi.material_override = mat
    add_child(mi)
    var mid := (from + to) * 0.5
    var up := Vector3.UP if absf((to - from).normalized().dot(Vector3.UP)) < 0.99 else Vector3.RIGHT
    mi.look_at_from_position(mid, to, up)
    mi.rotate_object_local(Vector3.RIGHT, PI / 2.0)    # cylinders run along Y, look_at points -Z
    get_tree().create_timer(0.12).timeout.connect(mi.queue_free)


@rpc("authority", "call_local", "reliable")
func _net_killed(id: int) -> void:
    if players.has(id):
        players[id].call("on_killed")


func _admin_log(text: String) -> void:
    var line := "[%s] %s" % [Time.get_datetime_string_from_system(true), text]
    print("ADMIN ", line)
    var f := FileAccess.open(ADMIN_LOG_PATH, FileAccess.READ_WRITE)
    if f == null:
        f = FileAccess.open(ADMIN_LOG_PATH, FileAccess.WRITE)
    if f != null:
        f.seek_end()
        f.store_line(line)


func _load_bans() -> void:
    if FileAccess.file_exists(BANS_PATH):
        var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(BANS_PATH))
        if parsed is Dictionary:
            bans = parsed


func _save_bans() -> void:
    var f := FileAccess.open(BANS_PATH, FileAccess.WRITE)
    if f != null:
        f.store_string(JSON.stringify(bans, "  "))


# ----------------------------------------------------------------------
# Round logic (server only)
# ----------------------------------------------------------------------
func _physics_process(delta: float) -> void:
    if not multiplayer.has_multiplayer_peer() or not multiplayer.is_server():
        return
    var n := players.size()
    match phase:
        "waiting":
            if n >= Config.MIN_PLAYERS:
                _set_phase("countdown", Config.COUNTDOWN)
        "countdown":
            phase_time_left -= delta
            if n < Config.MIN_PLAYERS:
                _set_phase("waiting", 0.0)
            elif phase_time_left <= 0.0:
                _start_round()
        "playing":
            phase_time_left -= delta
            if n < Config.MIN_PLAYERS:
                infected.clear()
                _set_phase("waiting", 0.0)
                return
            if infected.is_empty():
                _pick_first_infected()
            _check_tags()
            if infected.size() >= n or phase_time_left <= 0.0:
                _set_phase("intermission", Config.INTERMISSION)
        "intermission":
            phase_time_left -= delta
            if phase_time_left <= 0.0:
                infected.clear()
                _set_phase("waiting", 0.0)


func _set_phase(p: String, t: float) -> void:
    phase = p
    phase_time_left = t
    _broadcast()


func _start_round() -> void:
    infected.clear()
    _pick_first_infected()
    _set_phase("playing", Config.ROUND_TIME)


func _pick_first_infected() -> void:
    var ids := players.keys()
    if ids.is_empty():
        return
    infected[ids[randi() % ids.size()]] = true
    _broadcast()


func _check_tags() -> void:
    var now := Time.get_ticks_msec() / 1000.0
    for a_id in infected.keys():
        if not players.has(a_id):
            continue
        var a = players[a_id]
        var a_pts: Array = [a.head_xf.origin, a.hand_l_xf.origin, a.hand_r_xf.origin]
        for b_id in players.keys():
            if infected.has(b_id):
                continue
            if immune_until.get(b_id, 0.0) > now:
                continue
            var b = players[b_id]
            var b_pts: Array = [b.head_xf.origin, b.head_xf.origin + Vector3(0.0, -0.3, 0.0)]
            if _any_close(a_pts, b_pts, Config.TAG_DISTANCE):
                infected[b_id] = true
                immune_until[b_id] = now + Config.TAG_IMMUNITY
                _broadcast()


func _any_close(a_pts: Array, b_pts: Array, dist: float) -> bool:
    for p in a_pts:
        for q in b_pts:
            if (p as Vector3).distance_to(q as Vector3) < dist:
                return true
    return false


func _broadcast() -> void:
    if multiplayer.has_multiplayer_peer():
        rpc("_net_state", phase, phase_time_left, infected.keys())


@rpc("authority", "call_local", "reliable")
func _net_state(p_phase: String, t_left: float, infected_ids: Array) -> void:
    phase = p_phase
    phase_time_left = t_left
    infected.clear()
    for id in infected_ids:
        infected[int(id)] = true
    for id in players.keys():
        players[id].call("set_infected", infected.has(id))
