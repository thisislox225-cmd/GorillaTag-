extends Node
## Autoload "Cosmetics": the catalog and the rules for who may wear what.
##
## Items live in data/cosmetics.json. An item is either a model file ("asset")
## or a list of simple shapes ("parts"). Who can wear it:
##   "free": true        everyone
##   otherwise           the player must own it in PlayFab: an inventory item with the
##                       same ItemId, or its id in the "cosmetics" read-only player data
##                       (comma separated). The "owner" role owns everything if
##                       Config.OWNER_OWNS_ALL is true.
##   "owner_only": true  additionally requires the "owner" role.
## Slots decide the bone: head, face, back, hand_l, hand_r. One item per slot.

const Config := preload("res://scripts/config.gd")
const CATALOG_PATH := "res://data/cosmetics.json"

var items: Dictionary = {}     # id -> item dictionary
var order: Array = []          # ids in catalog order


func _ready() -> void:
    _load()


func _load() -> void:
    items.clear()
    order.clear()
    if not FileAccess.file_exists(CATALOG_PATH):
        push_warning("No cosmetics catalog at " + CATALOG_PATH)
        return
    var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(CATALOG_PATH))
    if not (parsed is Dictionary) or not (parsed as Dictionary).has("items"):
        push_error("cosmetics.json should be {\"items\": [...]}")
        return
    for it in (parsed as Dictionary)["items"]:
        var d: Dictionary = it
        var id := str(d.get("id", ""))
        if id == "":
            continue
        items[id] = d
        order.append(id)


func get_item(id: String) -> Dictionary:
    return items.get(id, {})


func is_allowed(id: String, role: String, owned: Array) -> bool:
    var it := get_item(id)
    if it.is_empty():
        return false
    if bool(it.get("owner_only", false)) and role != "owner":
        return false
    if bool(it.get("free", false)):
        return true
    if Config.OWNER_OWNS_ALL and role == "owner":
        return true
    return owned.has(id)


func filter_allowed(wanted: Array, role: String, owned: Array) -> Array:
    ## Keeps only what the player may wear, one per slot, at most MAX_EQUIPPED.
    var out: Array = []
    var used_slots: Array = []
    for w in wanted:
        var id := str(w)
        if not is_allowed(id, role, owned):
            continue
        var slot := str(get_item(id).get("slot", "head"))
        if used_slots.has(slot):
            continue
        used_slots.append(slot)
        out.append(id)
        if out.size() >= Config.MAX_EQUIPPED:
            break
    return out


# ----------------------------------------------------------------------
# Building the visuals
# ----------------------------------------------------------------------
func build_node(item: Dictionary) -> Node3D:
    var root := Node3D.new()
    var asset := str(item.get("asset", ""))
    if asset != "" and ResourceLoader.exists(asset):
        var ps := load(asset) as PackedScene
        if ps != null:
            root.add_child(ps.instantiate())
            return root
    for p in item.get("parts", []):
        root.add_child(_build_part(p))
    return root


func _vec(a: Variant, fallback: Vector3) -> Vector3:
    if a is Array and (a as Array).size() >= 3:
        return Vector3(float(a[0]), float(a[1]), float(a[2]))
    return fallback


func _build_sprite(p: Dictionary) -> MeshInstance3D:
    ## A flat picture that always turns to face whoever is looking at it (name tags, titles).
    ## "texture": res:// path, "size": [width, height] in metres, "pos": where it floats.
    var size := _vec(p.get("size", null), Vector3(0.5, 0.12, 0.0))
    var q := QuadMesh.new()
    q.size = Vector2(size.x, size.y)
    var mat := StandardMaterial3D.new()
    var tex_path := str(p.get("texture", ""))
    if tex_path != "" and ResourceLoader.exists(tex_path):
        mat.albedo_texture = load(tex_path) as Texture2D
    mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR
    mat.alpha_scissor_threshold = 0.4
    mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
    mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
    mat.billboard_mode = BaseMaterial3D.BILLBOARD_FIXED_Y
    mat.billboard_keep_scale = true
    mat.disable_fog = true
    mat.cull_mode = BaseMaterial3D.CULL_DISABLED
    var mi := MeshInstance3D.new()
    mi.mesh = q
    mi.material_override = mat
    mi.position = _vec(p.get("pos", null), Vector3.ZERO)
    mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
    return mi


func _build_part(p: Dictionary) -> MeshInstance3D:
    if str(p.get("shape", "")) == "sprite":
        return _build_sprite(p)
    var size := _vec(p.get("size", null), Vector3(0.1, 0.1, 0.1))
    var mesh: Mesh
    match str(p.get("shape", "sphere")):
        "box":
            var m := BoxMesh.new()
            m.size = size
            mesh = m
        "cylinder":
            var m := CylinderMesh.new()
            m.top_radius = size.x * 0.5
            m.bottom_radius = size.x * 0.5
            m.height = size.y
            mesh = m
        "cone":
            var m := CylinderMesh.new()
            m.top_radius = 0.0
            m.bottom_radius = size.x * 0.5
            m.height = size.y
            mesh = m
        "capsule":
            var m := CapsuleMesh.new()
            m.radius = size.x * 0.5
            m.height = maxf(size.y, size.x)
            mesh = m
        "torus":
            var m := TorusMesh.new()
            m.outer_radius = size.x * 0.5
            m.inner_radius = size.x * 0.5 - maxf(size.y, 0.005)
            mesh = m
        _:
            var m := SphereMesh.new()
            m.radius = size.x * 0.5
            m.height = size.x
            mesh = m
    var mi := MeshInstance3D.new()
    mi.mesh = mesh
    var mat := StandardMaterial3D.new()
    mat.albedo_color = Color.html(str(p.get("color", "#ffffff")))
    mat.metallic = float(p.get("metallic", 0.0))
    mat.roughness = float(p.get("roughness", 0.6))
    var glow := float(p.get("emission", 0.0))
    if glow > 0.0:
        mat.emission_enabled = true
        mat.emission = mat.albedo_color
        mat.emission_energy_multiplier = glow
    mi.material_override = mat
    mi.position = _vec(p.get("pos", null), Vector3.ZERO)
    mi.rotation_degrees = _vec(p.get("rot", null), Vector3.ZERO)
    return mi
