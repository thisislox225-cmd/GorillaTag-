extends Node3D
## One player. The peer that owns the node (multiplayer authority) simulates
## it - Gorilla Tag locomotion, headset + controller tracking. Everyone else
## (and the server) just receives its head/hand poses and shows a puppet.

const Config := preload("res://scripts/config.gd")
const AvatarScript := preload("res://scripts/avatar.gd")
const GunsScript := preload("res://scripts/guns.gd")

var peer_id := 0
var game: Node
var is_local := false
var infected := false
var display_name := "Gorilla"
var role := "guest"
var cosmetic_ids: Array = []

# World-space poses shared over the network
var head_xf := Transform3D.IDENTITY
var hand_l_xf := Transform3D.IDENTITY
var hand_r_xf := Transform3D.IDENTITY
var _tgt_head := Transform3D.IDENTITY
var _tgt_l := Transform3D.IDENTITY
var _tgt_r := Transform3D.IDENTITY
var _have_net_pose := false

var avatar: Node3D

# Local-only
var body: CharacterBody3D
var head_shape: CollisionShape3D
var origin: XROrigin3D
var camera: Camera3D
var hands: Array = []
var hud: Label3D
var aim_r: Node3D          # right-hand aim pose (menu pointer, guns)
var guns: Node3D
var flashlight: SpotLight3D
var flash_on := true
var _flash_prev := false
var eyes: OmniLight3D
var color_rgb: Array = []
var _snap_ready := true
var body_shape: CollisionShape3D
var ready_to_play := false
var velocity := Vector3.ZERO
# Gorilla locomotion state (see _xr_move)
var last_hand: Array = [Vector3.ZERO, Vector3.ZERO]
var last_head := Vector3.ZERO
var last_position := Vector3.ZERO
var was_touching: Array = [false, false]
var vel_hist: Array = []
var vel_idx := 0
var vel_avg := Vector3.ZERO
var net_accum := 0.0
var pitch := 0.0
var on_ground := false


func _ready() -> void:
    is_local = game.mode != "server" and peer_id == multiplayer.get_unique_id()
    game.register_player(self)
    if game.mode != "server":
        avatar = AvatarScript.new()
        avatar.set("local_view", is_local)
        avatar.set("skin_index", peer_id)
        avatar.set("cosmetic_ids", cosmetic_ids)
        avatar.set("custom_color", color_rgb)
        avatar.set("chest_text", display_name + ("  [%s]" % role.to_upper() if role == "owner" or role == "mod" else ""))
        avatar.set("chest_color", Color(1.0, 0.85, 0.3) if role == "owner" else (Color(0.6, 0.9, 1.0) if role == "mod" else Color.WHITE))
        add_child(avatar)
        avatar.top_level = true
    if is_local:
        _setup_local()
    _build_lights()
    set_infected(game.infected.has(peer_id))


func _build_lights() -> void:
    ## Survivors carry a flashlight; the infected have glowing red eyes.
    flashlight = SpotLight3D.new()
    flashlight.top_level = true
    flashlight.spot_range = 22.0
    flashlight.spot_angle = 28.0
    flashlight.spot_angle_attenuation = 0.7
    flashlight.light_energy = 6.0
    flashlight.light_color = Color(1.0, 0.95, 0.8)
    flashlight.shadow_enabled = false     # keep Quest happy
    add_child(flashlight)
    eyes = OmniLight3D.new()
    eyes.top_level = true
    eyes.omni_range = 4.0
    eyes.light_energy = 2.5
    eyes.light_color = Color(1.0, 0.1, 0.05)
    eyes.visible = false
    add_child(eyes)


func set_cosmetics(ids: Array) -> void:
    cosmetic_ids = ids.duplicate()
    if avatar != null:
        avatar.call("set_cosmetics", ids)


func set_color(rgb: Array) -> void:
    color_rgb = rgb.duplicate()
    if avatar != null:
        avatar.call("set_tint", rgb)


func _apply_turn(delta: float) -> void:
    ## Right thumbstick turning, configured on the computer (TURN page).
    var mode: String = Settings.turn_mode
    if mode == "off" or hands.size() < 2:
        return
    var stick := (hands[1] as XRController3D).get_vector2("primary")
    var ang := 0.0
    if mode == "snap":
        if absf(stick.x) > 0.7 and _snap_ready:
            ang = -signf(stick.x) * deg_to_rad(Settings.snap_degrees())
            _snap_ready = false
        elif absf(stick.x) < 0.3:
            _snap_ready = true
    elif absf(stick.x) > 0.2:
        ang = -stick.x * deg_to_rad(Settings.smooth_degrees_per_second()) * delta
    if ang == 0.0:
        return
    var pivot := camera.global_position
    var rot := Basis(Vector3.UP, ang)
    var t := origin.global_transform
    t.basis = rot * t.basis
    t.origin = pivot + rot * (t.origin - pivot)
    origin.global_transform = t
    for i in 2:
        last_hand[i] = pivot + rot * ((last_hand[i] as Vector3) - pivot)


func on_killed() -> void:
    ## Owner "kill gun": send the player back to spawn.
    if is_local and ready_to_play:
        _respawn()
        if game.xr_active:
            for h in hands:
                (h as XRController3D).trigger_haptic_pulse("haptic", 0.0, 1.0, 0.5, 0.0)
        game.say("You were eliminated by an owner.", 5.0)


func _exit_tree() -> void:
    if game != null:
        game.unregister_player(self)


func set_infected(v: bool) -> void:
    var changed := v != infected
    infected = v
    if avatar != null:
        avatar.call("set_infected", v)
    if changed and v and is_local and game.xr_active:
        for h in hands:
            (h as XRController3D).trigger_haptic_pulse("haptic", 0.0, 1.0, 0.4, 0.0)


# ----------------------------------------------------------------------
# Local rig
# ----------------------------------------------------------------------
func _setup_local() -> void:
    body = CharacterBody3D.new()
    body.collision_layer = 0
    body.collision_mask = 1
    body.motion_mode = CharacterBody3D.MOTION_MODE_FLOATING
    add_child(body)
    body.top_level = true

    head_shape = CollisionShape3D.new()
    var s := SphereShape3D.new()
    s.radius = Config.HEAD_RADIUS
    head_shape.shape = s
    body.add_child(head_shape)

    body_shape = CollisionShape3D.new()      # torso capsule hanging under the head
    var cap := CapsuleShape3D.new()
    cap.radius = 0.15
    cap.height = 0.5
    body_shape.shape = cap
    body.add_child(body_shape)

    origin = XROrigin3D.new()
    body.add_child(origin)

    if game.xr_active:
        var cam := XRCamera3D.new()
        camera = cam
        origin.add_child(cam)
        for i in 2:
            var c := XRController3D.new()
            c.tracker = &"left_hand" if i == 0 else &"right_hand"
            c.pose = &"grip"
            origin.add_child(c)
            hands.append(c)
        var aim := XRController3D.new()
        aim.tracker = &"right_hand"
        aim.pose = &"aim"
        origin.add_child(aim)
        aim_r = aim
        origin.current = true
    else:
        camera = Camera3D.new()
        camera.position = Vector3(0.0, 1.6, 0.0)
        origin.add_child(camera)
        for i in 2:
            var h := Node3D.new()
            h.position = Vector3(-0.3 if i == 0 else 0.3, -0.35, -0.5)
            camera.add_child(h)
            hands.append(h)
        Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
        aim_r = camera
    camera.current = true

    guns = GunsScript.new()
    guns.set("player", self)
    guns.set("game", game)
    guns.set("aim", aim_r)
    guns.set("left_hand", hands[0])
    guns.set("right_ctrl", aim_r if game.xr_active else camera)
    guns.set("xr", game.xr_active)
    add_child(guns)

    hud = Label3D.new()
    hud.font_size = 72
    hud.pixel_size = 0.0006
    hud.outline_size = 10
    hud.no_depth_test = true
    hud.billboard = BaseMaterial3D.BILLBOARD_ENABLED
    hud.position = Vector3(0.0, 0.12, 0.0)
    hands[0].add_child(hud)

    # Wait for the map collision to be registered with the physics server
    await get_tree().physics_frame
    await get_tree().physics_frame
    body.global_position = _find_spawn()
    _reset_locomotion()
    ready_to_play = true


func _find_spawn() -> Vector3:
    var space := get_world_3d().direct_space_state
    if Config.SPAWN_IN_STUMP:
        for i in 40:
            var soff := Vector3.ZERO if i == 0 else Vector3(randf_range(-1.5, 1.5), 0.0, randf_range(-1.5, 1.5))
            var sfrom: Vector3 = Config.STUMP_CENTER + soff + Vector3.UP * 2.0
            var sq := PhysicsRayQueryParameters3D.create(sfrom, sfrom + Vector3.DOWN * 6.0)
            var shit := space.intersect_ray(sq)
            if not shit.is_empty() and shit["normal"].y > 0.7:
                var dy: float = shit["position"].y - Config.STUMP_CENTER.y
                if dy > -1.0 and dy < 0.3:
                    return shit["position"] + Vector3.UP * 0.05
    for i in 60:
        var off := Vector3(
            randf_range(-Config.SPAWN_SPREAD, Config.SPAWN_SPREAD), 0.0,
            randf_range(-Config.SPAWN_SPREAD, Config.SPAWN_SPREAD))
        var from: Vector3 = Config.SPAWN_CENTER + off + Vector3.UP * 4.0
        var q := PhysicsRayQueryParameters3D.create(from, from + Vector3.DOWN * 14.0)
        var hit := space.intersect_ray(q)
        if not hit.is_empty() and hit["normal"].y > 0.7:
            return hit["position"] + Vector3.UP * 0.05
    return Config.SPAWN_CENTER


func _respawn() -> void:
    body.global_position = _find_spawn()
    _reset_locomotion()


func _reset_locomotion() -> void:
    velocity = Vector3.ZERO
    vel_hist.clear()
    for i in Config.VELOCITY_HISTORY:
        vel_hist.append(Vector3.ZERO)
    vel_idx = 0
    vel_avg = Vector3.ZERO
    was_touching = [false, false]
    if camera != null:
        last_head = camera.global_position
        last_hand[0] = _hand_pos(0)
        last_hand[1] = _hand_pos(1)
    last_position = body.global_position


# ----------------------------------------------------------------------
# Per-frame
# ----------------------------------------------------------------------
func _physics_process(delta: float) -> void:
    if not is_local or not ready_to_play:
        return
    head_shape.global_position = camera.global_position
    body_shape.global_position = camera.global_position + Vector3(0.0, -0.3, 0.0)
    if game.xr_active:
        _xr_move(delta)
    else:
        _desktop_move(delta)
    if body.global_position.y < Config.KILL_Y or body.global_position.length() > Config.MAP_RADIUS:
        _respawn()
    _capture_pose()
    net_accum += delta
    if net_accum >= 1.0 / Config.NET_RATE:
        net_accum = 0.0
        if multiplayer.has_multiplayer_peer() and multiplayer.get_peers().size() > 0:
            rpc("_net_pose", head_xf, hand_l_xf, hand_r_xf)


func _process(delta: float) -> void:
    if is_local and ready_to_play:
        _poll_flashlight_button()
    if is_local:
        if ready_to_play:
            _capture_pose()
            hud.text = _hud_text()
    elif _have_net_pose:
        var w := clampf(delta * 18.0, 0.0, 1.0)
        head_xf = head_xf.interpolate_with(_tgt_head, w)
        hand_l_xf = hand_l_xf.interpolate_with(_tgt_l, w)
        hand_r_xf = hand_r_xf.interpolate_with(_tgt_r, w)
    if avatar != null and (_have_net_pose or (is_local and ready_to_play)):
        avatar.call("drive", head_xf, hand_l_xf, hand_r_xf)
    if flashlight != null and (_have_net_pose or is_local):
        flashlight.global_transform = Transform3D(head_xf.basis, head_xf.origin + head_xf.basis * Vector3(0.0, -0.1, -0.1))
        flashlight.visible = flash_on and not infected
        eyes.global_position = head_xf.origin + head_xf.basis * Vector3(0.0, 0.0, -0.2)
        eyes.visible = infected


func _poll_flashlight_button() -> void:
    ## Quest: B (right) or Y (left) toggles the flashlight. Computer: F.
    var pressed := false
    if game.xr_active:
        if aim_r is XRController3D:
            pressed = (aim_r as XRController3D).is_button_pressed("by_button")
        if not pressed and hands.size() == 2 and hands[0] is XRController3D:
            pressed = (hands[0] as XRController3D).is_button_pressed("by_button")
    else:
        pressed = Input.is_key_pressed(KEY_F) and not game.menu_open
        if game.is_phone and game.touch != null:
            pressed = pressed or bool(game.touch.get("flash_pressed"))
    if pressed and not _flash_prev:
        flash_on = not flash_on
        if game.xr_active:
            (aim_r as XRController3D).trigger_haptic_pulse("haptic", 0.0, 0.6, 0.06, 0.0)
        if multiplayer.has_multiplayer_peer():
            rpc("_net_flash", flash_on)
    _flash_prev = pressed


@rpc("authority", "call_remote", "reliable")
func _net_flash(on: bool) -> void:
    flash_on = on


func _capture_pose() -> void:
    head_xf = camera.global_transform
    hand_l_xf = (hands[0] as Node3D).global_transform
    hand_r_xf = (hands[1] as Node3D).global_transform
    if game.xr_active:
        # show the hands where they are pinned on a surface, not inside it
        hand_l_xf.origin = last_hand[0]
        hand_r_xf.origin = last_hand[1]


func _hud_text() -> String:
    var t := ""
    match game.phase:
        "waiting":
            t = "Something is waiting...\n%d / %d" % [game.players.size(), Config.MIN_PLAYERS]
        "countdown":
            t = "Starting in %d" % ceili(game.phase_time_left)
        "playing":
            var who := "YOU ARE THE THING.\nFind them." if infected else "RUN.\nIT IS HUNTING YOU."
            t = "%s\n%d s" % [who, ceili(game.phase_time_left)]
        "intermission":
            t = "You survived. For now."
    if game.room_code != "":
        t += "\nRoom " + game.room_code
    if guns != null and str(guns.get("hint")) != "":
        t += "\n" + str(guns.get("hint"))
    if Time.get_ticks_msec() / 1000.0 < game.notice_until:
        t += "\n" + game.notice
    return t


@rpc("authority", "call_remote", "unreliable_ordered")
func _net_pose(h: Transform3D, l: Transform3D, r: Transform3D) -> void:
    if multiplayer.is_server() and Config.AC_ENABLED and peer_id != multiplayer.get_unique_id():
        var sender := multiplayer.get_remote_sender_id()
        if sender != peer_id:
            game.ac.strike(sender, "sent a pose for another player", 2.0)
            return
        var checked: Array = game.ac.check_pose(peer_id, h, l, r)
        if checked.is_empty():
            return
        h = checked[0]
        l = checked[1]
        r = checked[2]
    _tgt_head = h
    _tgt_l = l
    _tgt_r = r
    if not _have_net_pose or game.mode == "server":
        head_xf = h
        hand_l_xf = l
        hand_r_xf = r
        _have_net_pose = true


# ----------------------------------------------------------------------
# Gorilla Tag locomotion - a port of the original GorillaLocomotion Player.cs
# ----------------------------------------------------------------------
# A hand touching a surface is pinned there. Moving your hand moves your body
# the opposite way. Your launch velocity is the rolling average of how fast
# your body moved while pushing.

func _hand_pos(i: int) -> Vector3:
    # Hand position, clamped to MAX_ARM_LENGTH from the head
    var head := camera.global_position
    var hp := (hands[i] as Node3D).global_position
    var d := hp - head
    if d.length() < Config.MAX_ARM_LENGTH:
        return hp
    return head + d.normalized() * Config.MAX_ARM_LENGTH


func _sphere_cast(start: Vector3, radius: float, motion: Vector3) -> Dictionary:
    # Sweep a sphere. Returns {hit, pos (sphere centre at contact), normal}.
    var space := get_world_3d().direct_space_state
    var q := PhysicsShapeQueryParameters3D.new()
    var sph := SphereShape3D.new()
    sph.radius = maxf(radius, 0.001)
    q.shape = sph
    q.transform = Transform3D(Basis.IDENTITY, start)
    q.motion = motion
    q.collision_mask = 1
    q.exclude = [body.get_rid()]
    var r := space.cast_motion(q)
    if r.size() < 2 or r[1] >= 1.0:
        return {"hit": false}
    var safe_pos := start + motion * r[0]
    # find the surface normal where the sphere first touches
    var n := Vector3.UP
    var q2 := PhysicsShapeQueryParameters3D.new()
    var sph2 := SphereShape3D.new()
    sph2.radius = sph.radius + 0.01
    q2.shape = sph2
    q2.transform = Transform3D(Basis.IDENTITY, start + motion * r[1])
    q2.collision_mask = 1
    q2.exclude = [body.get_rid()]
    var info := space.get_rest_info(q2)
    if not info.is_empty():
        n = info["normal"]
    return {"hit": true, "pos": safe_pos, "normal": n}


func _overlaps(pos: Vector3, radius: float) -> bool:
    var q := PhysicsShapeQueryParameters3D.new()
    var sph := SphereShape3D.new()
    sph.radius = maxf(radius, 0.001)
    q.shape = sph
    q.transform = Transform3D(Basis.IDENTITY, pos)
    q.collision_mask = 1
    q.exclude = [body.get_rid()]
    return get_world_3d().direct_space_state.intersect_shape(q, 1).size() > 0


func _iter_cast(start: Vector3, radius: float, move: Vector3, precision: float, single_hand: bool) -> Dictionary:
    # Port of IterativeCollisionSphereCast: cast, then slide a little along the surface.
    var r := _sphere_cast(start, radius * precision, move)
    if r["hit"]:
        var first: Vector3 = r["pos"]
        var slip := 0.001 if single_hand else Config.SLIDE_FACTOR
        var slide := (start + move - first).slide(r["normal"]) * slip
        var r2 := _sphere_cast(first, radius, slide)
        if r2["hit"]:
            return {"hit": true, "pos": r2["pos"]}
        var remaining := start + move - (first + slide)
        var r3 := _sphere_cast(first + slide, radius, remaining)
        if r3["hit"]:
            return {"hit": true, "pos": r3["pos"]}
        return {"hit": true, "pos": first}
    # sanity check: we may already be touching a surface the cast couldn't see
    if _overlaps(start, radius * precision * 0.66):
        return {"hit": true, "pos": start}
    return {"hit": false}


func _xr_move(delta: float) -> void:
    _apply_turn(delta)
    var colliding: Array = [false, false]
    var first_iter: Array = [Vector3.ZERO, Vector3.ZERO]
    var head := camera.global_position

    # --- hands (with a little gravity so a resting hand still registers the floor)
    for i in 2:
        var cur := _hand_pos(i)
        var travel: Vector3 = cur - last_hand[i] + Vector3.DOWN * 2.0 * Config.GRAVITY * delta * delta
        var r := _iter_cast(last_hand[i], Config.HAND_RADIUS, travel, Config.PRECISION, true)
        if r["hit"]:
            if was_touching[i]:
                first_iter[i] = last_hand[i] - cur
            else:
                first_iter[i] = (r["pos"] as Vector3) - cur
            velocity = Vector3.ZERO
            colliding[i] = true

    var both: bool = (colliding[0] or was_touching[0]) and (colliding[1] or was_touching[1])
    var move: Vector3
    if both:
        move = (first_iter[0] + first_iter[1]) / 2.0
    else:
        move = first_iter[0] + first_iter[1]

    # --- make sure the head doesn't get pushed through geometry
    var hr := _iter_cast(last_head, Config.HEAD_RADIUS, head + move - last_head, Config.PRECISION, false)
    if hr["hit"]:
        move = (hr["pos"] as Vector3) - last_head

    if move != Vector3.ZERO:
        body.global_position += move
    head = camera.global_position
    last_head = head

    # --- final hand positions
    for i in 2:
        var cur := _hand_pos(i)
        var travel: Vector3 = cur - last_hand[i]
        var both_now: bool = (colliding[0] or was_touching[0]) and (colliding[1] or was_touching[1])
        var r := _iter_cast(last_hand[i], Config.HAND_RADIUS, travel, Config.PRECISION, not both_now)
        if r["hit"]:
            last_hand[i] = r["pos"]
            colliding[i] = true
        else:
            last_hand[i] = cur

    _store_velocities(delta)

    # --- launch velocity while pushing
    if colliding[0] or colliding[1]:
        var speed := vel_avg.length()
        var mult: float = Config.INFECTED_JUMP_MULT if infected else Config.JUMP_MULT
        var cap: float = Config.INFECTED_MAX_JUMP_SPEED if infected else Config.MAX_JUMP_SPEED
        if speed > Config.VELOCITY_LIMIT:
            if speed * mult > cap:
                velocity = vel_avg.normalized() * cap
            else:
                velocity = mult * vel_avg

    # --- release hands that got stuck far from the controller
    for i in 2:
        if colliding[i]:
            var cur := _hand_pos(i)
            if (cur - last_hand[i]).length() > Config.UNSTICK_DISTANCE:
                var to_hand := cur - head
                var clear: bool = not _sphere_cast(head, Config.HAND_RADIUS * Config.PRECISION, to_hand.normalized() * maxf(to_hand.length() - Config.HAND_RADIUS, 0.0))["hit"]
                if clear:
                    last_hand[i] = cur
                    colliding[i] = false

    was_touching = [colliding[0], colliding[1]]

    # --- rigid-body part: gravity + sliding against head/body colliders
    velocity.y -= Config.GRAVITY * delta
    body.velocity = velocity
    body.move_and_slide()
    velocity = body.velocity
    for i in body.get_slide_collision_count():
        if body.get_slide_collision(i).get_normal().y > 0.7:
            velocity.x *= 0.85
            velocity.z *= 0.85
            break


func _store_velocities(delta: float) -> void:
    vel_idx = (vel_idx + 1) % Config.VELOCITY_HISTORY
    var oldest: Vector3 = vel_hist[vel_idx]
    var current := (body.global_position - last_position) / delta
    vel_avg += (current - oldest) / float(Config.VELOCITY_HISTORY)
    vel_hist[vel_idx] = current
    last_position = body.global_position


# ----------------------------------------------------------------------
# Desktop fallback (no headset): WASD + mouse + Space. For testing only.
# ----------------------------------------------------------------------
func _unhandled_input(event: InputEvent) -> void:
    if not is_local or game.xr_active or camera == null or game.menu_open:
        return
    var mm := event as InputEventMouseMotion
    if mm != null and not game.is_phone:
        origin.rotate_y(-mm.relative.x * 0.003)
        pitch = clampf(pitch - mm.relative.y * 0.003, -1.4, 1.4)
        camera.rotation.x = pitch
        return
    var key := event as InputEventKey
    if key != null and key.pressed and key.keycode == KEY_ESCAPE:
        Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _desktop_move(delta: float) -> void:
    var dir := Vector3.ZERO
    var typing: bool = game.menu_open
    if game.is_phone and game.touch != null:
        var look: Vector2 = game.touch.call("consume_look")
        if not typing:
            origin.rotate_y(-look.x * 0.005)
            pitch = clampf(pitch - look.y * 0.005, -1.4, 1.4)
            camera.rotation.x = pitch
    var fwd := -origin.global_basis.z
    var right := origin.global_basis.x
    if game.is_phone and game.touch != null and not typing:
        var mv: Vector2 = game.touch.get("move")
        dir += right * mv.x + fwd * mv.y
    if not typing:
        if Input.is_key_pressed(KEY_W):
            dir += fwd
        if Input.is_key_pressed(KEY_S):
            dir -= fwd
        if Input.is_key_pressed(KEY_D):
            dir += right
        if Input.is_key_pressed(KEY_A):
            dir -= right
    dir.y = 0.0
    dir = dir.normalized() * 4.5 * minf(dir.length(), 1.0)
    velocity.x = dir.x
    velocity.z = dir.z
    velocity.y -= Config.GRAVITY * delta
    var jump_wanted: bool = Input.is_key_pressed(KEY_SPACE) or (game.is_phone and game.touch != null and bool(game.touch.get("jump_held")))
    if on_ground and not typing and jump_wanted:
        velocity.y = 5.0
    body.velocity = velocity
    body.move_and_slide()
    velocity = body.velocity
    on_ground = false
    for i in body.get_slide_collision_count():
        if body.get_slide_collision(i).get_normal().y > 0.7:
            on_ground = true
            break
