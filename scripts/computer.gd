extends Node3D
## The working computer in the stump. It uses the map's own monitor and keyboard:
## the screen is drawn on a panel in front of the monitor, and the keys on the
## map's keyboard are real buttons you press by touching them with a hand.
## On a PC without a headset the keyboard works too (F1/F2/F3 = options 1/2/3).

signal action(act: String, arg: String)

const CanvasScript := preload("res://scripts/pixel_canvas.gd")

const VIEW := Vector2i(960, 540)
# Screen face, measured from the map data (world metres)
const SCREEN_CENTER := Vector3(68.8761, 11.9924, -83.3653)
const SCREEN_RIGHT := Vector3(0.3793, 0.0, 0.9253)
const SCREEN_NORMAL := Vector3(-0.9218, 0.0868, 0.3779)
const SCREEN_SIZE := Vector2(0.628, 0.351)

const KEY_NAMES := [
    "_1", "_2", "_3", "_4", "_5", "_6", "_7", "_8", "_9", "_0",
    "q", "w", "e", "r", "t", "y", "u", "i", "o", "p",
    "a", "s", "d", "f", "g", "h", "j", "k", "l",
    "z", "x", "c", "v", "b", "n", "m",
    "RandomRoom", "delete", "enter", "option_1", "option_2", "option_3",
    "up", "down", "rooms", "turn",
]
const ENTRIES := ["ROOM", "NAME", "COLOR", "TURN", "MIC", "QUEUE", "GROUP", "VOICE", "MUSIC", "ITEMS", "CREDITS"]

const FG := Color(1.0, 1.0, 1.0)
const DIM := Color(0.75, 0.9, 0.75)
const PX := 3
const COL_MENU := 56.0
const COL_TEXT := 250.0
const ROW := 46.0
const LINE := 29.0
const WRAP := 38

var game: Node
var vp: SubViewport
var canvas: Control
var keys: Array = []                # {name, node, box, rest, down, until}
var page := -1                      # -1 = start screen
var room_text := ""
var name_text := ""
var group_text := ""
var items_idx := 0
var status := ""
var status_until := 0.0
var online_players := -1
var open_rooms := -1
var _inside: Array = ["", ""]
var _last_press := 0.0
var _blink := 0.0
var _blink_on := true
var _click: AudioStreamPlayer3D


func setup(map_root: Node) -> void:
    vp = SubViewport.new()
    vp.size = VIEW
    vp.disable_3d = true
    vp.render_target_update_mode = SubViewport.UPDATE_ONCE
    add_child(vp)
    canvas = CanvasScript.new()
    canvas.size = Vector2(VIEW)
    vp.add_child(canvas)

    var n := SCREEN_NORMAL.normalized()
    var r := SCREEN_RIGHT.normalized()
    var up := n.cross(r).normalized()
    var quad := QuadMesh.new()
    quad.size = SCREEN_SIZE
    var mat := StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.albedo_texture = vp.get_texture()
    mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
    var screen := MeshInstance3D.new()
    screen.mesh = quad
    screen.material_override = mat
    screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    screen.transform = Transform3D(Basis(r, up, n).orthonormalized(), SCREEN_CENTER + n * 0.004)
    add_child(screen)

    var glow := OmniLight3D.new()
    glow.light_color = Color(0.3, 1.0, 0.35)
    glow.light_energy = 0.9
    glow.omni_range = 3.5
    glow.position = SCREEN_CENTER + n * 0.35
    add_child(glow)

    _click = AudioStreamPlayer3D.new()
    _click.stream = load("res://assets/audio/click.wav") as AudioStream
    _click.unit_size = 3.0
    add_child(_click)

    _find_keys(map_root)
    _render()


func _find_keys(map_root: Node) -> void:
    # The stump computer is "PhysicalComputer" in the current map ("GorillaComputer_fixed" in the old one).
    var root: Node = null
    for rn in ["PhysicalComputer", "GorillaComputer_fixed"]:
        root = map_root.find_child(rn, true, false)
        if root != null:
            break
    if root == null:
        push_warning("Computer: the stump computer was not found in the map; the keyboard will not work.")
        return
    var keys_root: Node = root.find_child("Keys", true, false)
    if keys_root == null:
        keys_root = root
    for kn in KEY_NAMES:
        # In the current map the keys are called a_1, enter_1, _0_1 ...; up/down/option_x have no suffix
        var node := keys_root.find_child(kn + "_1", true, false)
        if node == null:
            node = keys_root.find_child(kn, true, false)
        if node == null:
            continue
        var mi: MeshInstance3D = node as MeshInstance3D
        if mi == null:
            var found := node.find_children("*", "MeshInstance3D", true, false)
            if found.is_empty():
                continue
            mi = found[0] as MeshInstance3D
        var box: AABB = mi.global_transform * mi.get_aabb()
        box = AABB(box.position - Vector3(0.012, 0.015, 0.012), box.size + Vector3(0.024, 0.05, 0.024))
        keys.append({"name": kn, "node": node, "box": box, "rest": (node as Node3D).global_position, "down": false, "until": 0.0})
    print("Computer: %d keys found." % keys.size())


# ----------------------------------------------------------------------
# Input: hands on the real keys, or the PC keyboard
# ----------------------------------------------------------------------
func _process(delta: float) -> void:
    var now := Time.get_ticks_msec() / 1000.0
    for k in keys:
        if k["down"] and now >= float(k["until"]):
            (k["node"] as Node3D).global_position = k["rest"]
            k["down"] = false
    _blink += delta
    if _blink >= 0.5:
        _blink = 0.0
        _blink_on = not _blink_on
        if page == 1 or page == 0 or page == 6:
            _render()
    if status != "" and now > status_until:
        status = ""
        _render()
    if game == null or keys.is_empty():
        return
    var hands: Array = game.call("hand_nodes")
    for i in 2:
        if i >= hands.size() or hands[i] == null or not is_instance_valid(hands[i]):
            _inside[i] = ""
            continue
        var h: Node3D = hands[i]
        if not h.is_inside_tree():
            continue
        var tip := h.global_position + h.global_transform.basis * Vector3(0.0, 0.0, -0.04)
        var hit := ""
        var best := 999.0
        for k in keys:
            var box: AABB = k["box"]
            if box.has_point(tip):
                var d := tip.distance_to(box.get_center())
                if d < best:
                    best = d
                    hit = str(k["name"])
        if hit != "" and hit != str(_inside[i]) and now - _last_press > 0.15:
            _last_press = now
            press(hit)
            if h is XRController3D:
                (h as XRController3D).trigger_haptic_pulse("haptic", 0.0, 0.6, 0.08, 0.0)
        _inside[i] = hit


func _unhandled_input(event: InputEvent) -> void:
    if game == null or bool(game.get("xr_active")) or bool(game.get("in_room")):
        return
    var ke := event as InputEventKey
    if ke == null or not ke.pressed or ke.echo:
        return
    var kname := ""
    match ke.keycode:
        KEY_ENTER, KEY_KP_ENTER:
            kname = "enter"
        KEY_BACKSPACE:
            kname = "delete"
        KEY_UP:
            kname = "up"
        KEY_DOWN:
            kname = "down"
        KEY_F1:
            kname = "option_1"
        KEY_F2:
            kname = "option_2"
        KEY_F3:
            kname = "option_3"
        KEY_TAB:
            return
        _:
            if ke.unicode > 0:
                var ch := char(ke.unicode).to_lower()
                if ch >= "a" and ch <= "z":
                    kname = ch
                elif ch >= "0" and ch <= "9":
                    kname = "_" + ch
    if kname != "":
        press(kname)
        get_viewport().set_input_as_handled()


func press(key_name: String) -> void:
    var now := Time.get_ticks_msec() / 1000.0
    for k in keys:
        if k["name"] == key_name:
            if not k["down"]:
                (k["node"] as Node3D).global_position = (k["rest"] as Vector3) + Vector3(0.0, -0.006, 0.0)
                k["down"] = true
            k["until"] = now + 0.12
            if _click != null:
                _click.global_position = (k["rest"] as Vector3)
                _click.play()
            break
    handle_key(key_name)


# ----------------------------------------------------------------------
# What each key does
# ----------------------------------------------------------------------
func handle_key(k: String) -> void:
    if page == -1:
        page = 0
        _refresh_stats()
        _render()
        return
    match k:
        "up":
            page = (page - 1 + ENTRIES.size()) % ENTRIES.size()
        "down":
            page = (page + 1) % ENTRIES.size()
        "rooms":
            page = 0
        "turn":
            page = 3
        "RandomRoom":
            set_status("LOOKING FOR A ROOM...")
            action.emit("quick", "")
        "enter":
            _enter()
        "delete":
            _delete()
        "option_1":
            _option(1)
        "option_2":
            _option(2)
        "option_3":
            _option(3)
        _:
            _type(k)
    if k == "up" or k == "down" or k == "rooms":
        if ENTRIES[page] == "ROOM":
            _refresh_stats()
    _render()


func _char_for(k: String) -> String:
    if k.length() == 1 and k >= "a" and k <= "z":
        return k.to_upper()
    if k.length() == 2 and k.begins_with("_"):
        return k.substr(1)
    return ""


func _type(k: String) -> void:
    var ch := _char_for(k)
    if ch == "":
        return
    match ENTRIES[page]:
        "ROOM":
            if room_text.length() < 8:
                room_text += ch
        "NAME":
            if name_text.length() < Settings.NAME_MAX:
                name_text += ch
        "GROUP":
            if group_text.length() < 8:
                group_text += ch
        "TURN":
            if ch >= "1" and ch <= "9":
                Settings.turn_speed = int(ch)
                Settings.save_settings()
        "MUSIC":
            if ch >= "0" and ch <= "9":
                Settings.music_volume = int(ch)
                Settings.save_settings()


func _delete() -> void:
    match ENTRIES[page]:
        "ROOM":
            room_text = room_text.substr(0, maxi(0, room_text.length() - 1))
        "NAME":
            name_text = name_text.substr(0, maxi(0, name_text.length() - 1))
        "GROUP":
            group_text = group_text.substr(0, maxi(0, group_text.length() - 1))


func _enter() -> void:
    match ENTRIES[page]:
        "ROOM":
            if room_text == "":
                set_status("FINDING A ROOM...")
                action.emit("quick", "")
            else:
                set_status("CONNECTING...")
                action.emit("join_or_create", room_text)
        "NAME":
            var err := Settings.try_set_name(name_text)
            if err != "":
                set_status(err)
            else:
                name_text = ""
                set_status("NAME CHANGED TO " + Settings.player_name)
                action.emit("name", Settings.player_name)
        "GROUP":
            if group_text == "":
                set_status("TYPE A GROUP CODE FIRST")
            else:
                Settings.group = group_text
                Settings.save_settings()
                set_status("JOINED GROUP " + group_text)
                group_text = ""


func _option(n: int) -> void:
    match ENTRIES[page]:
        "ROOM":
            if n == 1:
                if bool(game.get("in_room")):
                    action.emit("leave", "")
                else:
                    set_status("YOU ARE NOT IN A ROOM")
            elif n == 2:
                set_status("CREATING A PUBLIC ROOM...")
                action.emit("create", "public")
            else:
                set_status("CREATING A PRIVATE ROOM...")
                action.emit("create", "private")
        "NAME":
            if n == 1:
                name_text = "GORILLA%d" % (randi() % 9000 + 1000)
        "COLOR":
            Settings.bump_color(n - 1)
            action.emit("color", "")
        "TURN":
            Settings.turn_mode = ["snap", "smooth", "off"][n - 1]
            Settings.save_settings()
        "MIC":
            Settings.mic_mode = ["on", "off", "ptt"][n - 1]
            Settings.save_settings()
        "QUEUE":
            Settings.queue = ["default", "casual", "competitive"][n - 1]
            Settings.save_settings()
        "GROUP":
            if n == 1:
                Settings.group = ""
                set_status("LEFT THE GROUP")
            elif n == 2:
                var chars := "ABCDEFGHJKLMNPQRSTUVWXYZ"
                var g := ""
                for i in 5:
                    g += chars[randi() % chars.length()]
                Settings.group = g
                set_status("NEW GROUP " + g + " - TELL YOUR FRIENDS")
            Settings.save_settings()
        "VOICE":
            if n == 1:
                Settings.voice_on = true
            elif n == 2:
                Settings.voice_on = false
            else:
                Settings.voice_far = not Settings.voice_far
            Settings.save_settings()
        "MUSIC":
            Settings.music_volume = clampi(Settings.music_volume + (1 if n == 1 else -1 if n == 2 else 0), 0, 9)
            if n == 3:
                Settings.music_volume = 0 if Settings.music_volume > 0 else 6
            Settings.save_settings()
        "ITEMS":
            var count: int = Cosmetics.order.size()
            if count == 0:
                return
            if n == 1:
                items_idx = (items_idx - 1 + count) % count
            elif n == 2:
                items_idx = (items_idx + 1) % count
            else:
                action.emit("equip", str(Cosmetics.order[items_idx]))


func set_status(text: String) -> void:
    status = text.to_upper()
    status_until = Time.get_ticks_msec() / 1000.0 + 8.0
    if canvas != null:
        _render()


func refresh() -> void:
    _render()


func _refresh_stats() -> void:
    var rooms: Array = await Lobby.list_public()
    var total := 0
    for r in rooms:
        var d: Dictionary = r
        if int(d["players"]) > 0:
            total += int(d["players"])
    online_players = total if PlayFab.is_logged_in else -1
    open_rooms = rooms.size() if PlayFab.is_logged_in else -1
    _render()


# ----------------------------------------------------------------------
# Drawing
# ----------------------------------------------------------------------
func _render() -> void:
    if canvas == null:
        return
    canvas.call("clear")
    _draw_menu_column()
    if page == -1:
        _draw_start()
    else:
        _draw_page(str(ENTRIES[page]))
    if status != "":
        var lines := _wrap(status, WRAP)
        var y := 500.0 - float(lines.size() - 1) * LINE
        for l in lines:
            canvas.call("add_text", l, COL_TEXT, y, PX, Color(1.0, 0.95, 0.5))
            y += LINE
    canvas.queue_redraw()
    vp.render_target_update_mode = SubViewport.UPDATE_ONCE


func _draw_menu_column() -> void:
    for i in ENTRIES.size():
        var label: String = ENTRIES[i]
        var c := FG
        if page == i:
            label += " <-"
        elif page != -1:
            c = DIM
        canvas.call("add_text", label, COL_MENU, 36.0 + ROW * i, PX, c)


func _draw_start() -> void:
    canvas.call("add_text", "GORILLATAG? OS", COL_TEXT, 36.0, PX, FG)
    var people := "OFFLINE" if online_players < 0 else "%d PLAYERS ONLINE" % online_players
    canvas.call("add_text", people, COL_TEXT, 36.0 + ROW * 2, PX, FG)
    var rooms := "SIGN IN TO SEE ROOMS" if open_rooms < 0 else "%d ROOMS OPEN" % open_rooms
    canvas.call("add_text", rooms, COL_TEXT, 36.0 + ROW * 4, PX, FG)
    if _blink_on:
        canvas.call("add_text", "PRESS ANY KEY TO BEGIN", COL_TEXT, 36.0 + ROW * 6, PX, FG)


func _cursor() -> String:
    return "_" if _blink_on else " "


func _draw_page(entry: String) -> void:
    var lines: Array = []
    match entry:
        "ROOM":
            var cur := "NOT IN ROOM"
            if bool(game.get("in_room")):
                cur = str(game.get("room_code"))
                if cur == "":
                    cur = "ONLINE"
            var online := "OFFLINE" if online_players < 0 else str(online_players)
            lines = ["PRESS ENTER TO JOIN OR CREATE A CUSTOM ROOM WITH THE ENTERED CODE.",
                "OPTION 1: LEAVE ROOM", "OPTION 2: NEW PUBLIC ROOM", "OPTION 3: NEW PRIVATE ROOM",
                "ROOMKEY: RANDOM PUBLIC ROOM", "",
                "CURRENT ROOM: " + cur, "PLAYERS ONLINE: " + online, "",
                "ROOM TO JOIN: " + room_text + _cursor()]
        "NAME":
            lines = ["PRESS ENTER TO CHANGE YOUR NAME TO THE ENTERED NEW NAME.", "OPTION 1: RANDOM NAME", "",
                "CURRENT NAME: " + Settings.effective_name().to_upper(), "",
                "NEW NAME: " + name_text + _cursor()]
        "COLOR":
            var rgb: Array = Settings.color
            lines = ["USE THE OPTION KEYS TO CHANGE YOUR FUR COLOR.", "", "RED: %d    (OPTION 1)" % int(rgb[0]),
                "GREEN: %d  (OPTION 2)" % int(rgb[1]), "BLUE: %d   (OPTION 3)" % int(rgb[2]), "",
                "COLOR IN USE" if Settings.color_custom else "NO COLOR PICKED YET - USING STOCK SKINS"]
            canvas.call("add_rect", Rect2(COL_TEXT + 330.0, 150.0, 150.0, 150.0), Settings.color_value())
        "TURN":
            lines = ["TURN MODE: " + Settings.turn_mode.to_upper(), "OPTION 1: SNAP TURN", "OPTION 2: SMOOTH TURN", "OPTION 3: TURNING OFF", "",
                "TURN SPEED: %d" % Settings.turn_speed, "PRESS A NUMBER KEY 1-9 TO SET THE SPEED.", "",
                "TURN WITH THE RIGHT THUMBSTICK."]
        "MIC":
            var m := {"on": "ON", "off": "OFF", "ptt": "PUSH TO TALK"}
            lines = ["MIC: " + str(m.get(Settings.mic_mode, "OFF")), "OPTION 1: MIC ON", "OPTION 2: MIC OFF", "OPTION 3: PUSH TO TALK", "",
                "PUSH TO TALK: HOLD THE LEFT GRIP.", "VOICE CHAT IS EXPERIMENTAL."]
        "QUEUE":
            lines = ["QUEUE: " + Settings.queue.to_upper(), "OPTION 1: DEFAULT", "OPTION 2: CASUAL", "OPTION 3: COMPETITIVE", "",
                "RANDOM ROOM PREFERS ROOMS IN YOUR QUEUE."]
        "GROUP":
            var g := Settings.group if Settings.group != "" else "NOT IN A GROUP"
            lines = ["PRESS ENTER TO JOIN THE ENTERED GROUP CODE. FRIENDS IN THE SAME GROUP GET THE SAME ROOMS FROM RANDOM ROOM.", "",
                "CURRENT GROUP: " + g, "GROUP TO JOIN: " + group_text + _cursor(), "",
                "OPTION 1: LEAVE GROUP", "OPTION 2: MAKE A NEW GROUP"]
        "VOICE":
            lines = ["VOICE CHAT: " + ("ON" if Settings.voice_on else "OFF"), "OPTION 1: HEAR OTHERS", "OPTION 2: MUTE EVERYONE",
                "OPTION 3: HEARING RANGE", "", "RANGE: " + ("FAR" if Settings.voice_far else "NEAR")]
        "MUSIC":
            lines = ["MUSIC VOLUME: %d" % Settings.music_volume, "OPTION 1: LOUDER", "OPTION 2: QUIETER", "OPTION 3: MUTE OR UNMUTE", "",
                "PRESS A NUMBER KEY 0-9 TO SET IT."]
        "ITEMS":
            lines = ["OPTION 1: PREVIOUS  OPTION 2: NEXT", "OPTION 3: WEAR OR REMOVE", ""]
            var count: int = Cosmetics.order.size()
            if count == 0:
                lines.append("NO ITEMS YET")
            var first := 0
            var last := count
            if count > 5:
                first = clampi(items_idx - 2, 0, count - 5)
                last = first + 5
            for idx in range(first, last):
                var id: String = Cosmetics.order[idx]
                var item: Dictionary = Cosmetics.get_item(id)
                var s := ("> " if idx == items_idx else "  ") + str(item.get("name", id))
                if PlayFab.equipped_ids.has(id):
                    s += " [WORN]"
                elif not Cosmetics.is_allowed(id, PlayFab.role, PlayFab.owned_ids):
                    s += " [LOCKED]"
                lines.append(s)
        "CREDITS":
            lines = ["GORILLATAG? FAN PROJECT", "", "MADE WITH GODOT 4", "", "BASED ON GORILLA TAG. NOT MADE BY OR", "AFFILIATED WITH THE OFFICIAL GAME."]
    var y := 36.0
    for l in lines:
        for w in _wrap(str(l), WRAP):
            canvas.call("add_text", w, COL_TEXT, y, PX, FG)
            y += LINE


func _wrap(text: String, width: int) -> Array:
    var out: Array = []
    var cur := ""
    for word in text.split(" "):
        if cur == "":
            cur = word
        elif cur.length() + 1 + word.length() <= width:
            cur += " " + word
        else:
            out.append(cur)
            cur = word
    out.append(cur)
    return out
