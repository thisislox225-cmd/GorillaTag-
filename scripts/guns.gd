extends Node3D
## Owner-room moderation guns. Only does anything for a player whose role is in
## Config.GUN_ROLES, inside an owner room. This script only aims and asks; the
## SERVER checks the shooter's verified role again and decides what is hit.
##
## VR : left X button cycles Off > Kill gun > Ban gun. Right trigger fires.
##      The ban gun must be held on target for BAN_CHARGE_SECONDS.
## PC : Q cycles, left mouse fires.

const Config := preload("res://scripts/config.gd")

var player: Node
var game: Node
var aim: Node3D            # the node that points (right-hand aim pose, or the camera)
var left_hand: Node3D
var right_ctrl: Node3D
var xr := false

var mode := 0              # 0 off, 1 kill, 2 ban
var cooldown := 0.0
var charge := 0.0
var _cycle_prev := false
var _mesh: MeshInstance3D
var _mat := StandardMaterial3D.new()
var hint := ""


func _ready() -> void:
    _mesh = MeshInstance3D.new()
    var box := BoxMesh.new()
    box.size = Vector3(0.04, 0.07, 0.22)
    _mesh.mesh = box
    _mat.emission_enabled = true
    _mesh.material_override = _mat
    _mesh.position = Vector3(0.0, -0.02, -0.12)
    _mesh.visible = false
    aim.add_child(_mesh)


func active() -> bool:
    return game.room_kind == "owner" and Config.GUN_ROLES.has(player.role)


func _process(delta: float) -> void:
    if not active():
        _mesh.visible = false
        hint = ""
        return
    cooldown = maxf(0.0, cooldown - delta)

    var cycle_now := false
    var fire := false
    if xr:
        cycle_now = (left_hand as XRController3D).is_button_pressed("ax_button")
        fire = (right_ctrl as XRController3D).is_button_pressed("trigger_click")
    else:
        cycle_now = Input.is_key_pressed(KEY_Q)
        fire = Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT) and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
    if cycle_now and not _cycle_prev:
        mode = (mode + 1) % 3
        charge = 0.0
    _cycle_prev = cycle_now

    _mesh.visible = mode != 0
    var o := aim.global_position
    var d := -aim.global_basis.z

    match mode:
        0:
            hint = ""
        1:
            _mat.albedo_color = Color(0.9, 0.1, 0.1)
            _mat.emission = Color(1.0, 0.1, 0.1)
            hint = "KILL GUN"
            if fire and cooldown <= 0.0:
                cooldown = Config.GUN_COOLDOWN
                game.request_fire("kill", o, d)
        2:
            _mat.albedo_color = Color(0.6, 0.1, 0.9)
            _mat.emission = Color(0.7, 0.2, 1.0)
            hint = "BAN GUN"
            if fire:
                charge += delta
                hint = "BAN GUN  %d%%" % int(clampf(charge / Config.BAN_CHARGE_SECONDS, 0.0, 1.0) * 100.0)
                if charge >= Config.BAN_CHARGE_SECONDS and cooldown <= 0.0:
                    cooldown = 1.5
                    charge = 0.0
                    game.request_fire("ban", o, d)
            else:
                charge = 0.0
