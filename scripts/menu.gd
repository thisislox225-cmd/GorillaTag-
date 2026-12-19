extends PanelContainer
## The menu UI (plain Control tree). In VR it is drawn onto a floating panel
## (menu_vr.gd); on PC it sits on screen. It only emits `action`; game.gd does the work.

const Config := preload("res://scripts/config.gd")
const LETTERS := "ABCDEFGHJKLMNPQRSTUVWXYZ"

signal action(name: String, arg: String)

var game: Node
var _content: VBoxContainer
var _status: Label
var _code := ""
var _screen := "main"


func _ready() -> void:
    var th := Theme.new()
    th.default_font_size = 34
    theme = th
    var bg := StyleBoxFlat.new()
    bg.bg_color = Color(0.08, 0.1, 0.09, 0.96)
    bg.set_corner_radius_all(24)
    add_theme_stylebox_override("panel", bg)

    var margin := MarginContainer.new()
    for side in ["margin_left", "margin_right", "margin_top", "margin_bottom"]:
        margin.add_theme_constant_override(side, 28)
    add_child(margin)
    var col := VBoxContainer.new()
    col.add_theme_constant_override("separation", 10)
    margin.add_child(col)

    var title := Label.new()
    title.text = "GorillaTag?"
    title.add_theme_color_override("font_color", Color(0.85, 0.1, 0.08))
    title.add_theme_font_size_override("font_size", 56)
    title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    col.add_child(title)

    _status = Label.new()
    _status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
    _status.custom_minimum_size = Vector2(0, 80)
    _status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    col.add_child(_status)

    _content = VBoxContainer.new()
    _content.size_flags_vertical = Control.SIZE_EXPAND_FILL
    _content.add_theme_constant_override("separation", 10)
    col.add_child(_content)
    show_main()


func set_status(text: String) -> void:
    if _status != null:
        _status.text = text


func _clear() -> void:
    for c in _content.get_children():
        c.queue_free()


func _button(text: String, cb: Callable, disabled := false) -> Button:
    var b := Button.new()
    b.text = text
    b.disabled = disabled
    b.custom_minimum_size = Vector2(0, 64)
    b.pressed.connect(cb)
    _content.add_child(b)
    return b


func refresh() -> void:
    match _screen:
        "main":
            show_main()
        "cosmetics":
            show_cosmetics()


func show_main() -> void:
    _screen = "main"
    _clear()
    var who := PlayFab.display_name if PlayFab.is_logged_in else "Guest (not signed in)"
    if PlayFab.is_logged_in and PlayFab.role != "guest":
        who += "  [" + PlayFab.role.to_upper() + "]"
    if game.in_room:
        set_status("%s\nRoom %s (%s)" % [who, game.room_code, game.room_kind])
        _button("Cosmetics", show_cosmetics)
        _button("Leave Room", func(): action.emit("leave", ""))
        _button("Close Menu", func(): action.emit("close", ""))
        return
    set_status(who)
    _button("Quick Play", func(): action.emit("quick", ""))
    _button("Public Rooms", func(): action.emit("list", ""))
    _button("Create Public Room", func(): action.emit("create", "public"))
    _button("Create Private Room (code)", func(): action.emit("create", "private"))
    _button("Join With Code", show_join)
    _button("Cosmetics", show_cosmetics)
    if Config.OWNER_ROOM_ROLES.has(PlayFab.role):
        _button("Owner Room", func(): action.emit("create", "owner"))
    _button("Quit", func(): action.emit("quit", ""))


func show_join() -> void:
    _screen = "join"
    _clear()
    set_status("Enter the room code")
    var code_label := Label.new()
    code_label.name = "Code"
    code_label.text = _code if _code != "" else "_ _ _ _"
    code_label.add_theme_font_size_override("font_size", 64)
    code_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
    _content.add_child(code_label)
    var grid := GridContainer.new()
    grid.columns = 8
    grid.add_theme_constant_override("h_separation", 6)
    grid.add_theme_constant_override("v_separation", 6)
    _content.add_child(grid)
    for i in LETTERS.length():
        var ch := LETTERS[i]
        var b := Button.new()
        b.text = ch
        b.custom_minimum_size = Vector2(96, 60)
        b.pressed.connect(func(): _type(ch, code_label))
        grid.add_child(b)
    var row := HBoxContainer.new()
    _content.add_child(row)
    for pair in [["Delete", "del"], ["Join", "join"], ["Back", "back"]]:
        var b2 := Button.new()
        b2.text = pair[0]
        b2.custom_minimum_size = Vector2(0, 64)
        b2.size_flags_horizontal = Control.SIZE_EXPAND_FILL
        var which: String = pair[1]
        b2.pressed.connect(func(): _join_key(which, code_label))
        row.add_child(b2)


func _type(ch: String, label: Label) -> void:
    if _code.length() < Config.CODE_LENGTH:
        _code += ch
    label.text = _code


func _join_key(which: String, label: Label) -> void:
    match which:
        "del":
            _code = _code.substr(0, maxi(0, _code.length() - 1))
            label.text = _code if _code != "" else "_ _ _ _"
        "join":
            if _code.length() == Config.CODE_LENGTH:
                action.emit("join_code", _code)
        "back":
            show_main()


func show_rooms(rooms: Array) -> void:
    _screen = "rooms"
    _clear()
    set_status("Public rooms" if not rooms.is_empty() else "No public rooms right now.\nCreate one!")
    for r in rooms:
        var d: Dictionary = r
        var count := "" if int(d["players"]) < 0 else "  %d/%d" % [d["players"], d["max"]]
        var label := "%s%s" % [d["code"], count]
        var ip: String = d["ip"]
        var port: int = d["port"]
        _button(label, func(): action.emit("join_addr", "%s:%d" % [ip, port]))
    _button("Refresh", func(): action.emit("list", ""))
    _button("Back", show_main)


func show_cosmetics() -> void:
    _screen = "cosmetics"
    _clear()
    var equipped: Array = PlayFab.equipped_ids
    set_status("Cosmetics  (%d / %d worn)" % [equipped.size(), Config.MAX_EQUIPPED])
    var scroll := ScrollContainer.new()
    scroll.custom_minimum_size = Vector2(0, 380)
    scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
    scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
    _content.add_child(scroll)
    var list := VBoxContainer.new()
    list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
    list.add_theme_constant_override("separation", 8)
    scroll.add_child(list)
    for id in Cosmetics.order:
        var item: Dictionary = Cosmetics.get_item(id)
        var allowed := Cosmetics.is_allowed(id, PlayFab.role, PlayFab.owned_ids)
        var on := equipped.has(id)
        var b := Button.new()
        b.custom_minimum_size = Vector2(0, 60)
        b.text = ("[x] " if on else "[  ] ") + str(item.get("name", id)) + ("" if allowed else "   (locked)")
        b.disabled = not allowed
        var item_id: String = id
        b.pressed.connect(func(): action.emit("equip", item_id))
        list.add_child(b)
    _button("Back", show_main)
