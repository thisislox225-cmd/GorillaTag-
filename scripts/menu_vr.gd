extends Node3D
## Shows a menu Control on a floating panel in VR and lets a controller ray
## click it. The ray is turned into mouse events pushed into a SubViewport.

const PANEL_METRES := Vector2(1.3, 0.85)
const PANEL_PIXELS := Vector2(1100, 720)

var viewport: SubViewport
var quad: MeshInstance3D
var cursor: MeshInstance3D
var pointer: Node3D            # node whose -Z is the ray (controller aim pose)
var trigger: XRController3D    # controller whose trigger clicks
var _pressed := false
var _last_px := Vector2.ZERO


func setup(ui: Control) -> void:
    viewport = SubViewport.new()
    viewport.size = Vector2i(PANEL_PIXELS)
    viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
    viewport.transparent_bg = false
    add_child(viewport)
    ui.custom_minimum_size = PANEL_PIXELS
    ui.size = PANEL_PIXELS
    viewport.add_child(ui)

    quad = MeshInstance3D.new()
    var qm := QuadMesh.new()
    qm.size = PANEL_METRES
    quad.mesh = qm
    var mat := StandardMaterial3D.new()
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.albedo_texture = viewport.get_texture()
    mat.cull_mode = BaseMaterial3D.CULL_DISABLED
    quad.material_override = mat
    add_child(quad)

    cursor = MeshInstance3D.new()
    var sm := SphereMesh.new()
    sm.radius = 0.012
    sm.height = 0.024
    cursor.mesh = sm
    var cm := StandardMaterial3D.new()
    cm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    cm.albedo_color = Color(1.0, 0.85, 0.2)
    cm.no_depth_test = true
    cursor.material_override = cm
    cursor.visible = false
    add_child(cursor)


func place_in_front_of(head: Transform3D, distance := 1.2) -> void:
    var fwd := -head.basis.z
    fwd.y = 0.0
    fwd = fwd.normalized() if fwd.length() > 0.01 else Vector3.FORWARD
    var pos := head.origin + fwd * distance
    pos.y = head.origin.y - 0.05
    global_position = pos
    look_at(head.origin - Vector3(0, 0.05, 0), Vector3.UP)
    rotate_object_local(Vector3.UP, PI)       # the quad faces +Z


func _process(_delta: float) -> void:
    if not visible or pointer == null or viewport == null:
        return
    var o := pointer.global_position
    var d := -pointer.global_basis.z
    var plane := Plane(quad.global_basis.z, quad.global_position)
    var hit: Variant = plane.intersects_ray(o, d)
    var on_panel := false
    if hit != null:
        var local := quad.to_local(hit as Vector3)
        if absf(local.x) <= PANEL_METRES.x * 0.5 and absf(local.y) <= PANEL_METRES.y * 0.5:
            on_panel = true
            var px := Vector2(
                (local.x / PANEL_METRES.x + 0.5) * PANEL_PIXELS.x,
                (0.5 - local.y / PANEL_METRES.y) * PANEL_PIXELS.y)
            cursor.global_position = hit as Vector3
            _send_motion(px)
            var down := trigger != null and trigger.is_button_pressed("trigger_click")
            if down != _pressed:
                _pressed = down
                _send_button(px, down)
    cursor.visible = on_panel
    if not on_panel and _pressed:
        _pressed = false
        _send_button(_last_px, false)


func _send_motion(px: Vector2) -> void:
    var ev := InputEventMouseMotion.new()
    ev.position = px
    ev.global_position = px
    ev.relative = px - _last_px
    ev.button_mask = MOUSE_BUTTON_MASK_LEFT if _pressed else 0
    _last_px = px
    viewport.push_input(ev)


func _send_button(px: Vector2, down: bool) -> void:
    var ev := InputEventMouseButton.new()
    ev.button_index = MOUSE_BUTTON_LEFT
    ev.pressed = down
    ev.position = px
    ev.global_position = px
    ev.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
    viewport.push_input(ev)
