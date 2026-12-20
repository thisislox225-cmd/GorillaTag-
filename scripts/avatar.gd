extends Node3D
## The gorilla body. Loads the rigged GLB, retextures it per player, and each
## frame poses the skeleton: the head follows the headset and each arm is a
## two-bone IK chain that reaches for its controller.
##
## The player script drives it with drive(head, left_hand, right_hand) using
## world-space transforms. This node is top_level, so we position it ourselves.

const RIG_PATH := "res://assets/player/gorilla_rig.glb"
const SKIN_DIR := "res://assets/skins/"
const SKINS := ["blue_paint", "bubbles", "iceberg", "orange_paint", "small_splatter"]
const INFECTED_SKIN := "lava"

## The rig is ~1.1 m of arm at scale 1. Raise this to make a bigger gorilla.
const AVATAR_SCALE := 1.0
## How far back (m) the body sits behind your eyes for the local player, so
## the head mesh isn't in your face.
const LOCAL_BACK_OFFSET := 0.14
## The rig faces +Z (glTF convention). We want it to face -Z like the headset.
const FACING_FIX := PI
## Where the elbow bends: (outward, down, back) in metres from the shoulder.
const ELBOW_POLE := Vector3(0.35, -0.5, 0.4)
## Triplanar tiling of the skin textures on the fur mesh.
const SKIN_TILE := 1.6

var local_view := false
var skin_index := 0
var custom_color: Array = []        # [r, g, b] 0-9, or empty for the stock skin
var infected := false

var sk: Skeleton3D
var rig: Node3D
var body_mesh: MeshInstance3D

var b_head := -1
var b_head_end := -1
var b_upper: Array = [-1, -1]   # [left, right]
var b_fore: Array = [-1, -1]
var b_hand: Array = [-1, -1]

var eye_rest := Vector3.ZERO    # eye anchor in avatar-local space at rest (scale 1)
var _yaw := Basis.IDENTITY
var b_body := -1
var cosmetic_ids: Array = []
var chest_text := ""
var chest_color := Color.WHITE
const NAME_FONT := "res://assets/fonts/Tiny5-Regular.ttf"
const CHEST_POS := Vector3(0.0, 0.1, 0.26)   # on the front of the chest, in the gorilla's frame
var _chest_att: Node
var _cos_nodes: Array = []


func _ready() -> void:
    var packed := load(RIG_PATH) as PackedScene
    if packed == null:
        push_error("Could not load rig: " + RIG_PATH)
        return
    rig = packed.instantiate()
    add_child(rig)
    sk = _find_skeleton(rig)
    if sk == null:
        push_error("No Skeleton3D found in rig.")
        return
    _index_bones()
    _find_body_mesh(rig)
    _compute_rest()
    _apply_skin()
    set_cosmetics(cosmetic_ids)
    set_chest_text(chest_text, chest_color)
    visible = false     # hidden until the first pose arrives


func _find_skeleton(n: Node) -> Skeleton3D:
    if n is Skeleton3D:
        return n
    for c in n.get_children():
        var r := _find_skeleton(c)
        if r != null:
            return r
    return null


func _index_bones() -> void:
    for i in sk.get_bone_count():
        var n := sk.get_bone_name(i)
        if n.begins_with("head_02"):
            b_head = i
        elif n.begins_with("head_end"):
            b_head_end = i
        elif n.begins_with("body_01"):
            b_body = i
        elif n.begins_with("upper_arm_L"):
            b_upper[0] = i
        elif n.begins_with("upper_arm_R"):
            b_upper[1] = i
        elif n.begins_with("forearm_L"):
            b_fore[0] = i
        elif n.begins_with("forearm_R"):
            b_fore[1] = i
        elif n.begins_with("hand_L"):
            b_hand[0] = i
        elif n.begins_with("hand_R"):
            b_hand[1] = i
    if b_head < 0 or b_upper[0] < 0 or b_fore[0] < 0 or b_hand[0] < 0 \
            or b_upper[1] < 0 or b_fore[1] < 0 or b_hand[1] < 0:
        push_error("Avatar: expected bones missing. Bones found:")
        for i in sk.get_bone_count():
            print("  ", sk.get_bone_name(i))


func _find_body_mesh(n: Node) -> void:
    # The fur/body is the mesh with by far the most triangles.
    var best := 0
    var stack: Array = [n]
    while not stack.is_empty():
        var cur: Node = stack.pop_back()
        if cur is MeshInstance3D and cur.mesh != null:
            var count: int = (cur.mesh as Mesh).get_faces().size()
            if count > best:
                best = count
                body_mesh = cur
        stack.append_array(cur.get_children())


func _compute_rest() -> void:
    # Eye anchor: somewhere between the head bone and the top of the head
    var to_avatar := global_transform.affine_inverse() * sk.global_transform
    var head_pos := (to_avatar * sk.get_bone_global_rest(b_head)).origin
    eye_rest = head_pos
    if b_head_end >= 0:
        var top := (to_avatar * sk.get_bone_global_rest(b_head_end)).origin
        eye_rest = head_pos.lerp(top, 0.55)


# ----------------------------------------------------------------------
# Skins
# ----------------------------------------------------------------------
func set_tint(rgb: Array) -> void:
    custom_color = rgb.duplicate()
    if body_mesh != null:
        _apply_skin()


func set_infected(v: bool) -> void:
    infected = v
    if body_mesh != null:
        _apply_skin()


func _apply_skin() -> void:
    if body_mesh == null:
        return
    var skin_name: String = INFECTED_SKIN if infected else SKINS[absi(skin_index) % SKINS.size()]
    var tex := load(SKIN_DIR + skin_name + ".png") as Texture2D
    var mat := StandardMaterial3D.new()
    if not infected and custom_color.size() == 3:
        mat.albedo_color = Color(0.08 + 0.92 * float(custom_color[0]) / 9.0, 0.08 + 0.92 * float(custom_color[1]) / 9.0, 0.08 + 0.92 * float(custom_color[2]) / 9.0)
    else:
        mat.albedo_texture = tex
        mat.uv1_triplanar = true
        mat.uv1_scale = Vector3.ONE * SKIN_TILE
    mat.roughness = 0.75
    if infected:
        mat.emission_enabled = true
        mat.emission_texture = tex
        mat.emission_energy_multiplier = 0.8
    body_mesh.material_override = mat


# ----------------------------------------------------------------------
# Posing
# ----------------------------------------------------------------------
func drive(head: Transform3D, left_hand: Transform3D, right_hand: Transform3D) -> void:
    if sk == null or b_head < 0:
        return
    visible = true

    # Body faces where the head faces, flattened to the ground plane
    var fwd := -head.basis.z
    fwd.y = 0.0
    if fwd.length() < 0.2:
        fwd = -head.basis.y      # looking straight up/down: use the head's "up" instead
        fwd.y = 0.0
    if fwd.length() < 0.001:
        fwd = Vector3.FORWARD
    fwd = fwd.normalized()
    _yaw = Basis.looking_at(fwd, Vector3.UP)
    var facing := _yaw * Basis(Vector3.UP, FACING_FIX)
    var bs := facing.scaled(Vector3.ONE * AVATAR_SCALE)

    var pos := head.origin - bs * eye_rest
    if local_view:
        pos += (_yaw * Vector3.BACK) * LOCAL_BACK_OFFSET
    global_transform = Transform3D(bs, pos)

    # Reset everything we pose, then pose parent-to-child
    sk.set_bone_pose_rotation(b_head, Quaternion.IDENTITY)
    _pose_head(head, facing)
    _solve_arm(0, left_hand.origin)
    _solve_arm(1, right_hand.origin)


func _basis_sk_to_avatar() -> Basis:
    # Rotation taking skeleton-space vectors into avatar-space (the glTF
    # import adds fixed rotations above the skeleton)
    return (global_transform.basis.orthonormalized().inverse() * sk.global_transform.basis.orthonormalized())


func _pose_head(head: Transform3D, facing: Basis) -> void:
    # How far the real head is rotated away from "looking straight ahead"
    var head_in_yaw := _yaw.inverse() * head.basis.orthonormalized()
    var flip := Basis(Vector3.UP, FACING_FIX)
    var delta_avatar := flip.inverse() * head_in_yaw * flip
    var rs := _basis_sk_to_avatar()
    var delta_sk := rs.inverse() * delta_avatar * rs
    var rest_global := sk.get_bone_global_rest(b_head).basis.orthonormalized()
    _set_global_basis(b_head, delta_sk * rest_global)


func _set_global_basis(bone: int, desired_global: Basis) -> void:
    var parent := sk.get_bone_parent(bone)
    var parent_basis := Basis.IDENTITY
    if parent >= 0:
        parent_basis = sk.get_bone_global_pose(parent).basis.orthonormalized()
    var rest_local := sk.get_bone_rest(bone).basis.orthonormalized()
    var local := parent_basis.inverse() * desired_global.orthonormalized()
    var pose := rest_local.inverse() * local
    sk.set_bone_pose_rotation(bone, pose.get_rotation_quaternion())


func _solve_arm(side: int, target_world: Vector3) -> void:
    var ua: int = b_upper[side]
    var fa: int = b_fore[side]
    var ha: int = b_hand[side]
    if ua < 0 or fa < 0 or ha < 0:
        return

    sk.set_bone_pose_rotation(ua, Quaternion.IDENTITY)
    sk.set_bone_pose_rotation(fa, Quaternion.IDENTITY)
    sk.set_bone_pose_rotation(ha, Quaternion.IDENTITY)

    var to_sk := sk.global_transform.affine_inverse()
    var target := to_sk * target_world

    var parent_g := sk.get_bone_global_pose(sk.get_bone_parent(ua))
    var g_ua := parent_g * sk.get_bone_rest(ua)
    var shoulder := g_ua.origin
    var v1 := sk.get_bone_rest(fa).origin     # upper arm -> elbow (in upper arm space)
    var v2 := sk.get_bone_rest(ha).origin     # forearm -> hand (in forearm space)
    var l1 := v1.length()
    var l2 := v2.length()

    # Elbow pole target: out to the side, down and back, in world space
    var side_sign := -1.0 if side == 0 else 1.0
    var pole_world := (sk.global_transform * shoulder) \
        + _yaw * Vector3(side_sign * ELBOW_POLE.x, ELBOW_POLE.y, ELBOW_POLE.z)
    var pole := to_sk * pole_world

    var to_t := target - shoulder
    var reach := (l1 + l2) * 0.999
    var dist := clampf(to_t.length(), 0.05 * (l1 + l2), reach)
    var dir_t := to_t.normalized()
    var cos_a := clampf((l1 * l1 + dist * dist - l2 * l2) / (2.0 * l1 * dist), -1.0, 1.0)
    var ang := acos(cos_a)

    var pole_dir := pole - shoulder
    pole_dir = pole_dir - dir_t * pole_dir.dot(dir_t)
    if pole_dir.length() < 0.001:
        pole_dir = dir_t.cross(Vector3.RIGHT)
    pole_dir = pole_dir.normalized()

    var elbow_dir := (dir_t * cos(ang) + pole_dir * sin(ang)).normalized()
    var hand_pos := shoulder + dir_t * dist

    # Upper arm: swing its rest direction onto the elbow direction
    var cur1 := (g_ua.basis * v1).normalized()
    _set_global_basis(ua, Basis(Quaternion(cur1, elbow_dir)) * g_ua.basis.orthonormalized())

    # Forearm: swing onto elbow -> hand
    var g_fa := sk.get_bone_global_pose(ua) * sk.get_bone_rest(fa)
    var cur2 := (g_fa.basis * v2).normalized()
    var new2 := (hand_pos - g_fa.origin).normalized()
    _set_global_basis(fa, Basis(Quaternion(cur2, new2)) * g_fa.basis.orthonormalized())


# ----------------------------------------------------------------------
# Cosmetics
# ----------------------------------------------------------------------
func _slot_bone(slot: String) -> int:
    match slot:
        "head", "face", "above":
            return b_head
        "back":
            return b_body if b_body >= 0 else b_head
        "hand_l":
            return b_hand[0]
        "hand_r":
            return b_hand[1]
    return b_head


func set_chest_text(text: String, color: Color = Color.WHITE) -> void:
    ## The player's name, written on the chest. It is stuck to the chest bone, so it
    ## faces the way the chest faces (not the viewer), and is only readable from the front.
    chest_text = text
    chest_color = color
    if is_instance_valid(_chest_att):
        _chest_att.queue_free()
    _chest_att = null
    if sk == null or text == "" or b_body < 0:
        return
    var att := BoneAttachment3D.new()
    att.name = "ChestName"
    sk.add_child(att)
    att.bone_name = sk.get_bone_name(b_body)
    var bone_in_avatar := global_transform.affine_inverse() * sk.global_transform * sk.get_bone_global_rest(b_body)
    var holder := Node3D.new()
    holder.transform = Transform3D(bone_in_avatar.basis.inverse(), Vector3.ZERO)
    att.add_child(holder)
    var label := Label3D.new()
    if ResourceLoader.exists(NAME_FONT):
        label.font = load(NAME_FONT) as Font
    label.text = text
    label.font_size = 48
    label.pixel_size = 0.0011
    label.outline_size = 10
    label.outline_modulate = Color.BLACK
    label.modulate = color
    label.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
    label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
    label.double_sided = false
    label.position = CHEST_POS
    holder.add_child(label)
    _chest_att = att


func set_cosmetics(ids: Array) -> void:
    cosmetic_ids = ids.duplicate()
    for n in _cos_nodes:
        if is_instance_valid(n):
            n.queue_free()
    _cos_nodes.clear()
    if sk == null:
        return
    for id in ids:
        var item: Dictionary = Cosmetics.get_item(str(id))
        if item.is_empty():
            continue
        var bone := _slot_bone(str(item.get("slot", "head")))
        if bone < 0:
            continue
        var att := BoneAttachment3D.new()
        att.name = "Cos_" + str(id)
        sk.add_child(att)
        att.bone_name = sk.get_bone_name(bone)
        # A holder that cancels the bone's rotation and the model import scale, so item
        # numbers are metres in the gorilla's own frame (+Z front, +Y up)
        var bone_in_avatar := global_transform.affine_inverse() * sk.global_transform * sk.get_bone_global_rest(bone)
        var holder := Node3D.new()
        holder.transform = Transform3D(bone_in_avatar.basis.inverse(), Vector3.ZERO)
        att.add_child(holder)
        var node := Cosmetics.build_node(item)
        holder.add_child(node)
        _cos_nodes.append(att)
