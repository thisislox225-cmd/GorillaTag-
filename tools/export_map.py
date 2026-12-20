# Run by .github/workflows/convert-map.yml:  blender -b GorillaTag.blend --python tools/export_map.py -- out.glb
# Exports the "Maps" collection of the Gorilla Tag Blender project as a GLB (lights, cameras, textures).
import bpy, sys, os

out = sys.argv[sys.argv.index("--") + 1]


def walk(c, d=0):
    print("  " * d + "COLLECTION", c.name, "objects:", len(c.objects))
    for ch in c.children:
        walk(ch, d + 1)


print("=== blender", bpy.app.version_string)
walk(bpy.context.scene.collection)
print("=== images")
for im in bpy.data.images:
    print("IMAGE", im.name, "|", im.filepath, "|", "PACKED" if im.packed_file else "unpacked", "|", tuple(im.size))
print("=== scenes", [s.name for s in bpy.data.scenes])

# pick the collection
target = None
for c in bpy.data.collections:
    if c.name.strip().lower() == "maps":
        target = c
if target is None:
    for c in bpy.data.collections:
        if "map" in c.name.lower():
            target = c
            break
print("=== TARGET COLLECTION:", target.name if target else None)


def find_layer(lc, col):
    if lc.collection == col:
        return lc
    for ch in lc.children:
        r = find_layer(ch, col)
        if r:
            return r
    return None


def enable_all(lc):
    lc.exclude = False
    lc.hide_viewport = False
    for ch in lc.children:
        enable_all(ch)


vl = bpy.context.view_layer
if target is not None:
    lc = find_layer(vl.layer_collection, target)
    enable_all(lc)
    vl.active_layer_collection = lc
    objs = [o for o in target.all_objects]
else:
    objs = list(bpy.context.scene.objects)
for o in objs:
    o.hide_set(False)
    o.hide_viewport = False
    o.hide_render = False
print("=== OBJECTS exported:", len(objs))
KEYS = ("computer", "keyboard", "stump", "treeroom", "tree_room", "spawn", "monitor", "key", "enter", "delete", "option", "random", "rooms", "turn")
names = sorted({o.name for o in objs})
print("=== ALL OBJECT NAMES (%d)" % len(names))
print("NAMES", " | ".join(names))
for o in objs:
    if not any(k in o.name.lower() for k in KEYS) and not (o.parent and any(k in o.parent.name.lower() for k in KEYS)):
        continue
    w = o.matrix_world.translation
    print("OBJ", o.type, repr(o.name), "(%.3f, %.3f, %.3f)" % (w.x, w.y, w.z), "parent=" + (o.parent.name if o.parent else "-"))

try:
    bpy.ops.file.pack_all()
except Exception as e:
    print("pack_all:", e)

bpy.ops.export_scene.gltf(
    filepath=out,
    export_format="GLB",
    use_active_collection=target is not None,
    export_cameras=True,
    export_lights=True,
    export_apply=True,
    export_yup=True,
    export_materials="EXPORT",
    export_image_format="AUTO",
)
print("=== wrote", out, os.path.getsize(out), "bytes")
