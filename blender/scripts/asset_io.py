"""
Shared import helpers for third-party models.

- load_any(path): import fbx / glb / gltf / obj, or open a .blend with scripts disabled.
- relink_images(root): fix missing texture paths by matching file names anywhere under the asset's folder
  (packs often ship textures in a sibling "textures/" folder that importers do not search).
- mesh_stats(): triangle count and world bounding box of all meshes.
"""
import os

import bpy
from mathutils import Vector

IMG_EXT = (".png", ".jpg", ".jpeg", ".tga", ".bmp", ".tif", ".tiff", ".webp")


def load_any(path):
    ext = os.path.splitext(path)[1].lower()
    if ext == ".blend":
        bpy.ops.wm.open_mainfile(filepath=path, load_ui=False, use_scripts=False)
    else:
        bpy.ops.wm.read_factory_settings(use_empty=True)
        if ext == ".fbx":
            bpy.ops.import_scene.fbx(filepath=path)
        elif ext in (".glb", ".gltf"):
            bpy.ops.import_scene.gltf(filepath=path)
        elif ext == ".obj":
            bpy.ops.wm.obj_import(filepath=path)
        else:
            raise SystemExit(f"unsupported {ext}")


def asset_root(path):
    """The asset's top folder: the parent of a 'source' folder if there is one, else the file's folder."""
    d = os.path.dirname(os.path.abspath(path))
    return os.path.dirname(d) if os.path.basename(d).lower() == "source" else d


def _index(root):
    idx = {}
    for dp, _, fs in os.walk(root):
        for f in fs:
            if f.lower().endswith(IMG_EXT):
                idx.setdefault(f.lower(), os.path.join(dp, f))
                idx.setdefault(os.path.splitext(f)[0].lower(), os.path.join(dp, f))
    return idx


def relink_images(root):
    """Point every missing image at a same-named file under root. Returns (fixed, still_missing)."""
    idx = _index(root)
    fixed, missing = 0, []
    for im in bpy.data.images:
        if im.source != "FILE" or im.packed_file is not None:
            continue
        p = bpy.path.abspath(im.filepath)
        if p and os.path.exists(p):
            continue
        base = os.path.basename(p.replace("\\", "/"))
        hit = idx.get(base.lower()) or idx.get(os.path.splitext(base)[0].lower()) or idx.get(im.name.lower())
        if hit:
            im.filepath = hit
            im.reload()
            fixed += 1
        else:
            missing.append(base or im.name)
    return fixed, missing


def mesh_stats(objs=None):
    dg = bpy.context.evaluated_depsgraph_get()
    meshes = [o for o in (objs or bpy.context.scene.objects) if o.type == "MESH"]
    tris = 0
    for o in meshes:
        ev = o.evaluated_get(dg)
        me = ev.to_mesh()
        me.calc_loop_triangles()
        tris += len(me.loop_triangles)
        ev.to_mesh_clear()
    pts = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
    lo = Vector([min(p[i] for p in pts) for i in range(3)])
    hi = Vector([max(p[i] for p in pts) for i in range(3)])
    return tris, lo, hi
