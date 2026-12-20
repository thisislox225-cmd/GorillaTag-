extends Node3D
## TR33 stalker. Spawned (locally, per player) when you join the room whose
## code is Config.STALKER_CODE. It uses the same gorilla rig as the players
## (avatar.gd), builds a leaderboard of the names in the room, points at YOUR
## name, then walks to you. When its palm reaches your face you are kicked
## back to the menu.

const Config := preload("res://scripts/config.gd")
const AvatarScript := preload("res://scripts/avatar.gd")

var game: Node

var avatar: Node3D
var eyes: OmniLight3D
var board: Node3D
var rows: Dictionary = {}          # peer_id -> Label3D
var _row_sig := ""
var _board_center := Vector3.ZERO
var _row_pos := Vector3.ZERO       # world position of MY row

var _state := "waiting"            # waiting | pointing | chasing | searching | grabbing | done
var voice: AudioStreamPlayer3D
var _voice_lines: Dictionary = {}
var _voice_cd := 0.0
var _taunt_t := 8.0
var _last_known := Vector3.ZERO
var _since_sensed := 0.0
var _search_t := 0.0
var _prev_head := Vector3.ZERO
var _noise := 0.0
var _sees := false
var _hears := false
var _chase_clock := 0.0
const VOICE_KEYS := ["see", "hear", "where", "found", "run", "name", "closer", "behind"]
var _t := 0.0
var _head_pos := Vector3.ZERO      # stalker eye position
var _look := Vector3.FORWARD
var _grab_t := 0.0
var _hand_r := Vector3.ZERO
var _hand_l := Vector3.ZERO


func setup(g: Node) -> void:
    game = g


func _ready() -> void:
    avatar = AvatarScript.new()
    avatar.set("skin_index", 0)
    add_child(avatar)
    avatar.top_level = true
    avatar.call("set_infected", true)       # lava skin
    eyes = OmniLight3D.new()
    eyes.light_color = Color(1.0, 0.1, 0.05)
    eyes.light_energy = 1.6
    eyes.omni_range = 4.0
    add_child(eyes)
    eyes.top_level = true
    voice = AudioStreamPlayer3D.new()
    voice.unit_size = 9.0
    voice.max_distance = 70.0
    voice.volume_db = 4.0
    add_child(voice)
    voice.top_level = true
    for k in VOICE_KEYS:
        var path := "res://assets/audio/tr33_%s.wav" % k
        if ResourceLoader.exists(path):
            _voice_lines[k] = load(path)


func _me() -> Node3D:
    var p = game._local_player()
    if p != null and p.get("ready_to_play"):
        return p
    return null


func _process(delta: float) -> void:
    _voice_cd = maxf(0.0, _voice_cd - delta)
    var me := _me()
    if me == null:
        return
    var head: Transform3D = me.get("head_xf")
    match _state:
        "waiting":
            _t += delta
            if _t >= Config.STALKER_DELAY:
                _begin(head)
        "pointing":
            _update_board(me)
            _t += delta
            var to_row := (_row_pos - _head_pos).normalized()
            _look = _look.lerp(to_row, minf(1.0, delta * 3.0)).normalized()
            _hand_r = _head_pos + to_row * 0.95
            _hand_l = _hand_down()
            if _t >= Config.STALKER_POINT_TIME:
                _state = "chasing"
                _t = 0.0
                _last_known = head.origin
                _prev_head = head.origin
                _say("see", true)
        "chasing", "searching":
            _update_board(me)
            _chase_clock += delta
            _sense(me, head, delta)
            var target := head.origin
            var speed := minf(Config.STALKER_SPEED_MAX, Config.STALKER_SPEED + _chase_clock * Config.STALKER_RAMP)
            var goal := target
            var safe := _in_stump(target)
            if safe:
                # you are safe in the Stump: it waits below and watches
                var cc: Vector3 = Config.STUMP_CENTER
                var away := Vector3(_head_pos.x - cc.x, 0.0, _head_pos.z - cc.z)
                if away.length() < 0.1:
                    away = Vector3.FORWARD
                goal = Vector3(cc.x, _head_pos.y, cc.z) + away.normalized() * Config.STALKER_STANDOFF
                _state = "chasing"
                _since_sensed = 0.0
                _search_t = 0.0
            if safe:
                pass
            elif _state == "chasing":
                if _sees or _hears:
                    _last_known = target
                    _since_sensed = 0.0
                else:
                    _since_sensed += delta
                    goal = _last_known
                    if _since_sensed >= Config.STALKER_LOSE_TIME:
                        _state = "searching"
                        _search_t = 0.0
                        _say("where")
            else:
                goal = _last_known
                _search_t += delta
                if _sees or _hears:
                    _state = "chasing"
                    _last_known = target
                    _since_sensed = 0.0
                    _say("see" if _sees else "hear", true)
                elif _search_t >= Config.STALKER_SEARCH_TIME:
                    # gave up searching: it says your name, points at the board and knows where you are
                    _say("name", true)
                    _last_known = target
                    _state = "chasing"
                    _since_sensed = 0.0
            var flat := Vector3(goal.x - _head_pos.x, 0.0, goal.z - _head_pos.z)
            var dist := flat.length()
            if dist > 0.6:
                _head_pos += flat.normalized() * speed * delta
                _look = _look.lerp((goal - _head_pos).normalized(), minf(1.0, delta * 5.0)).normalized()
            elif safe:
                _look = _look.lerp((target - _head_pos).normalized(), minf(1.0, delta * 3.0)).normalized()
            elif _state == "searching":
                # arrived at the last known spot: look around
                _look = _look.rotated(Vector3.UP, delta * 1.6)
            _snap_to_ground(_head_pos)
            var wob := sin(_chase_clock * 9.0) * 0.06
            _hand_r = _head_pos + _look * 0.75 + Vector3(wob, 0.0, 0.0)
            _hand_l = _hand_down()
            _taunt_t -= delta
            if _taunt_t <= 0.0:
                _taunt_t = randf_range(8.0, 14.0)
                _say(["run", "closer", "behind"].pick_random())
            if not safe and (target - _head_pos).length() <= Config.STALKER_REACH + 0.25 and (_sees or _hears or (target - _head_pos).length() < 1.4):
                _state = "grabbing"
                _grab_t = 0.0
                _say("found", true)
        "grabbing":
            _grab_t += delta
            var face: Vector3 = head.origin + head.basis * Vector3(0.0, -0.02, -0.14)
            _look = (head.origin - _head_pos).normalized()
            var k := clampf(_grab_t / Config.STALKER_GRAB_TIME, 0.0, 1.0)
            var from := _head_pos + _look * 0.75
            _hand_r = from.lerp(face, k)
            _hand_l = _hand_down()
            if _hand_r.distance_to(face) < 0.05 or k >= 1.0:
                _state = "done"
                _caught()
        _:
            pass
    if _state in ["pointing", "chasing", "searching", "grabbing"]:
        _pose()


func _begin(head: Transform3D) -> void:
    var fwd := -head.basis.z
    fwd.y = 0.0
    if fwd.length() < 0.1:
        fwd = Vector3.FORWARD
    fwd = fwd.normalized()
    _board_center = head.origin + fwd * 4.0 + Vector3(0.0, 0.6, 0.0)
    _build_board()
    if _in_stump(head.origin):
        var cc: Vector3 = Config.STUMP_CENTER
        _head_pos = Vector3(cc.x, head.origin.y, cc.z) + fwd * (Config.STALKER_SPAWN_DISTANCE - 1.0)
    else:
        _head_pos = head.origin + fwd * Config.STALKER_SPAWN_DISTANCE
    _snap_to_ground(_head_pos)
    _look = (_board_center - _head_pos).normalized()
    _state = "pointing"
    _t = 0.0
    game.say("TR33 is watching...", 6.0)


func _snap_to_ground(pos: Vector3) -> void:
    var space := get_world_3d().direct_space_state
    # start just above where it already stands so it never snaps up onto the tree room
    var q := PhysicsRayQueryParameters3D.create(pos + Vector3(0, 2, 0), pos + Vector3(0, -80, 0))
    var hit := space.intersect_ray(q)
    if not hit.is_empty():
        _head_pos.y = (hit["position"] as Vector3).y + Config.STALKER_EYE_HEIGHT


func _hand_down() -> Vector3:
    var b := Basis.looking_at(Vector3(_look.x, 0.0, _look.z).normalized() if Vector2(_look.x, _look.z).length() > 0.01 else Vector3.FORWARD, Vector3.UP)
    return _head_pos + b * Vector3(-0.3, -0.75, -0.1)


func _pose() -> void:
    var basis := Basis.looking_at(_look, Vector3.UP)
    var head_t := Transform3D(basis, _head_pos)
    avatar.call("drive", head_t, Transform3D(Basis.IDENTITY, _hand_l), Transform3D(Basis.IDENTITY, _hand_r))
    eyes.global_position = _head_pos + basis * Vector3(0.0, 0.0, -0.25)
    voice.global_position = _head_pos


func _in_stump(pos: Vector3) -> bool:
    var c: Vector3 = Config.STUMP_CENTER
    if Vector2(pos.x - c.x, pos.z - c.z).length() > Config.STUMP_SAFE_RADIUS:
        return false
    return pos.y >= c.y - Config.STUMP_SAFE_BELOW and pos.y <= c.y + Config.STUMP_SAFE_ABOVE


# ---- senses ------------------------------------------------------------------
func _sense(me: Node3D, head: Transform3D, delta: float) -> void:
    var target := head.origin
    var to := target - _head_pos
    var dist := to.length()
    # hearing: how loud you are depends on how fast you move; standing still is silent
    var speed := (target - _prev_head).length() / maxf(delta, 0.0001)
    _prev_head = target
    var loud := clampf((speed - 0.6) * Config.STALKER_HEAR_PER_SPEED, 0.0, Config.STALKER_HEAR_MAX)
    _noise = lerpf(_noise, loud, minf(1.0, delta * 8.0))
    var was_hears := _hears
    _hears = dist <= _noise or dist < 2.5
    # sight: inside the view cone, close enough and nothing in the way
    var was_sees := _sees
    _sees = false
    if dist <= Config.STALKER_SIGHT_RANGE and dist > 0.01:
        var ang := rad_to_deg(acos(clampf(_look.dot(to / dist), -1.0, 1.0)))
        if ang <= Config.STALKER_FOV_DEG * 0.5 or dist < 2.5:
            var space := get_world_3d().direct_space_state
            var q := PhysicsRayQueryParameters3D.create(_head_pos, target - to.normalized() * 0.45)
            _sees = space.intersect_ray(q).is_empty()
    if _state == "chasing":
        if _sees and not was_sees and _since_sensed > 1.0:
            _say("see", true)
        elif _hears and not was_hears and not _sees and _since_sensed > 1.0:
            _say("hear", true)


func _say(key: String, force := false) -> void:
    if not _voice_lines.has(key) or voice == null:
        return
    if not force and (voice.playing or _voice_cd > 0.0):
        return
    voice.stream = _voice_lines[key]
    voice.pitch_scale = randf_range(0.92, 1.0)
    voice.play()
    _voice_cd = 2.0


# ---- leaderboard -----------------------------------------------------------
func _build_board() -> void:
    board = Node3D.new()
    add_child(board)
    board.top_level = true
    board.global_position = _board_center
    var title := _label("LEADERBOARD", Color(1.0, 0.85, 0.3), 80)
    board.add_child(title)
    title.position = Vector3(0, 0.55, 0)
    _update_board(_me())


func _label(text: String, col: Color, size: int) -> Label3D:
    var l := Label3D.new()
    l.text = text
    l.font_size = size
    l.pixel_size = 0.0012
    l.outline_size = 12
    l.modulate = col
    l.billboard = BaseMaterial3D.BILLBOARD_FIXED_Y
    l.no_depth_test = true
    return l


func _update_board(me: Node3D) -> void:
    if board == null or me == null:
        return
    var ids: Array = game.players.keys()
    ids.sort()
    var sig := str(ids)
    for id in ids:
        sig += str(game.players[id].get("display_name"))
    if sig != _row_sig:
        _row_sig = sig
        for r in rows.values():
            (r as Node).queue_free()
        rows.clear()
        var i := 0
        for id in ids:
            var p = game.players[id]
            var mine: bool = (p == me)
            var l := _label(str(p.get("display_name")), Color(1.0, 0.2, 0.15) if mine else Color.WHITE, 56)
            board.add_child(l)
            l.position = Vector3(0, 0.3 - i * 0.2, 0)
            rows[id] = l
            i += 1
    var my_id := int(me.get("peer_id"))
    if rows.has(my_id):
        _row_pos = (rows[my_id] as Node3D).global_position


# ---- the kick ----------------------------------------------------------------
func _caught() -> void:
    if game != null:
        game.call("_return_to_menu", "TR33 got you.")
