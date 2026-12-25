"""Builds the Tag Arena character: low-poly mannequin + armature + animations.

  flatpak run org.blender.Blender -b --python art/make_character.py -- out_dir

Writes <out_dir>/runner.glb (+ runner.blend) and preview renders of each action.
Conventions: Z up, character faces +Y (Godot imports this facing -Z, like the
capsule's "nose"), origin at the feet, height 1.8 m.
Materials: "Body" (tinted per role in Godot), "Accent" (joints), "Visor" (emissive).
"""
import math
import os
import sys

import bpy
from mathutils import Vector

OUT = sys.argv[sys.argv.index("--") + 1] if "--" in sys.argv else os.path.dirname(__file__)
os.makedirs(OUT, exist_ok=True)
FPS = 30

# ---------------------------------------------------------------- reset scene
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
scene.render.fps = FPS


def mat(name, color, emission=None, rough=0.6):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    bsdf = m.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (*color, 1)
    bsdf.inputs["Roughness"].default_value = rough
    if emission:
        bsdf.inputs["Emission Color"].default_value = (*emission, 1)
        bsdf.inputs["Emission Strength"].default_value = 2.0
    return m


M_BODY = mat("Body", (0.85, 0.85, 0.85), rough=0.45)
M_ACCENT = mat("Accent", (0.08, 0.08, 0.1), rough=0.7)
M_VISOR = mat("Visor", (0.95, 0.93, 0.85), emission=(0.95, 0.93, 0.85), rough=0.2)

# ---------------------------------------------------------------- armature
# name: (head, tail, parent, roll_axis)   roll_axis = desired local Z direction
UP, DOWN, FWD = (0, -1, 0), (0, 1, 0), (0, 0, 1)
BONES = {
    "hips":  ((0, 0, 0.90), (0, 0, 1.05), None, UP),
    "spine": ((0, 0, 1.05), (0, 0, 1.25), "hips", UP),
    "chest": ((0, 0, 1.25), (0, 0, 1.45), "spine", UP),
    "neck":  ((0, 0, 1.45), (0, 0, 1.55), "chest", UP),
    "head":  ((0, 0, 1.55), (0, 0, 1.80), "neck", UP),
}
for side, sx in (("L", -1), ("R", 1)):  # facing +Y: character's right = +X
    BONES.update({
        f"upper_arm.{side}": ((0.21 * sx, 0, 1.42), (0.24 * sx, 0, 1.14), "chest", DOWN),
        f"forearm.{side}":   ((0.24 * sx, 0, 1.14), (0.26 * sx, 0, 0.88), f"upper_arm.{side}", DOWN),
        f"hand.{side}":      ((0.26 * sx, 0, 0.88), (0.27 * sx, 0, 0.78), f"forearm.{side}", DOWN),
        f"thigh.{side}":     ((0.10 * sx, 0, 0.90), (0.10 * sx, 0, 0.50), "hips", DOWN),
        f"shin.{side}":      ((0.10 * sx, 0, 0.50), (0.10 * sx, 0, 0.08), f"thigh.{side}", DOWN),
        f"foot.{side}":      ((0.10 * sx, 0, 0.08), (0.10 * sx, 0.17, 0.03), f"shin.{side}", FWD),
    })

arm_data = bpy.data.armatures.new("Rig")
rig = bpy.data.objects.new("Rig", arm_data)
scene.collection.objects.link(rig)
bpy.context.view_layer.objects.active = rig
bpy.ops.object.mode_set(mode="EDIT")
for name, (h, t, parent, roll) in BONES.items():
    eb = arm_data.edit_bones.new(name)
    eb.head, eb.tail = Vector(h), Vector(t)
    eb.align_roll(Vector(roll))
for name, (_, _, parent, _) in BONES.items():
    if parent:
        eb = arm_data.edit_bones[name]
        eb.parent = arm_data.edit_bones[parent]
        eb.use_connect = (Vector(BONES[parent][1]) - eb.head).length < 1e-4
bpy.ops.object.mode_set(mode="OBJECT")

# ---------------------------------------------------------------- mesh parts
parts = []


def add_part(obj, bone, material):
    obj.data.materials.append(material)
    vg = obj.vertex_groups.new(name=bone)
    vg.add(list(range(len(obj.data.vertices))), 1.0, "REPLACE")
    parts.append(obj)


def box(size, loc, bone, material=M_BODY, bevel=0.02):
    bpy.ops.mesh.primitive_cube_add(size=1, location=loc)
    o = bpy.context.active_object
    o.scale = size
    bpy.ops.object.transform_apply(scale=True)
    if bevel:
        md = o.modifiers.new("bev", "BEVEL")
        md.width = bevel
        md.segments = 1
        bpy.ops.object.modifier_apply(modifier=md.name)
    add_part(o, bone, material)


def limb(a, b, r, bone, material=M_BODY, verts=10):
    a, b = Vector(a), Vector(b)
    d = b - a
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=r, depth=d.length, location=(a + b) / 2)
    o = bpy.context.active_object
    o.rotation_mode = "QUATERNION"
    o.rotation_quaternion = Vector((0, 0, 1)).rotation_difference(d.normalized())
    bpy.ops.object.transform_apply(rotation=True)
    add_part(o, bone, material)


def ball(loc, r, bone, material=M_ACCENT, seg=10, rings=6, scale=(1, 1, 1)):
    bpy.ops.mesh.primitive_uv_sphere_add(segments=seg, ring_count=rings, radius=r, location=loc)
    o = bpy.context.active_object
    o.scale = scale
    bpy.ops.object.transform_apply(scale=True)
    add_part(o, bone, material)


box((0.30, 0.18, 0.14), (0, 0, 0.95), "hips")
box((0.25, 0.15, 0.16), (0, 0, 1.12), "spine", M_ACCENT, 0.01)
box((0.38, 0.22, 0.26), (0, 0, 1.33), "chest", bevel=0.04)
limb((0, 0, 1.44), (0, 0, 1.56), 0.045, "neck", M_ACCENT)
ball((0, 0, 1.67), 0.12, "head", M_BODY, seg=12, rings=8, scale=(0.9, 1.0, 1.05))
box((0.17, 0.05, 0.06), (0, 0.105, 1.69), "head", M_VISOR, 0.01)
for side, sx in (("L", -1), ("R", 1)):
    ball((0.21 * sx, 0, 1.42), 0.065, f"upper_arm.{side}")
    limb((0.21 * sx, 0, 1.40), (0.24 * sx, 0, 1.16), 0.05, f"upper_arm.{side}")
    ball((0.24 * sx, 0, 1.14), 0.048, f"forearm.{side}")
    limb((0.24 * sx, 0, 1.12), (0.26 * sx, 0, 0.90), 0.043, f"forearm.{side}")
    box((0.06, 0.08, 0.10), (0.265 * sx, 0, 0.83), f"hand.{side}", M_ACCENT, 0.015)
    ball((0.10 * sx, 0, 0.90), 0.075, f"thigh.{side}")
    limb((0.10 * sx, 0, 0.88), (0.10 * sx, 0, 0.52), 0.075, f"thigh.{side}")
    ball((0.10 * sx, 0, 0.50), 0.058, f"shin.{side}")
    limb((0.10 * sx, 0, 0.48), (0.10 * sx, 0, 0.10), 0.06, f"shin.{side}")
    box((0.10, 0.24, 0.07), (0.10 * sx, 0.05, 0.035), f"foot.{side}", M_ACCENT, 0.015)

bpy.ops.object.select_all(action="DESELECT")
for p in parts:
    p.select_set(True)
bpy.context.view_layer.objects.active = parts[0]
bpy.ops.object.join()
body = bpy.context.active_object
body.name = "Body"
for poly in body.data.polygons:
    poly.use_smooth = False
body.parent = rig
md = body.modifiers.new("Armature", "ARMATURE")
md.object = rig

# ---------------------------------------------------------------- animation
pb = rig.pose.bones
for b in pb:
    b.rotation_mode = "XYZ"
D = math.radians


def pose(frame, rot=None, loc=None):
    """rot: {bone: (x, y, z) degrees}; loc: {bone: (x, y, z)} bone-local."""
    for name, r in (rot or {}).items():
        pb[name].rotation_euler = (D(r[0]), D(r[1]), D(r[2]))
        pb[name].keyframe_insert("rotation_euler", frame=frame)
    loc = dict(loc or {})
    loc.setdefault("hips", (0, 0, 0))   # always key the root so clips don't inherit offsets
    for name, v in loc.items():
        pb[name].location = v
        pb[name].keyframe_insert("location", frame=frame)


def mirror(r):
    """mirror a rotation dict from R to L side (flip y/z about the X axis)."""
    out = {}
    for k, (x, y, z) in r.items():
        if k.endswith(".R"):
            out[k[:-2] + ".L"] = (x, -y, -z)
    return out


ALL = list(BONES)
ARM_OUT = 8  # degrees the arms are held away from the body


def new_action(name, length, cyclic=True):
    act = bpy.data.actions.new(name)
    act.use_fake_user = True
    rig.animation_data_create()
    rig.animation_data.action = act
    # rest key on every bone so channels exist and actions don't leak into each other
    for b in pb:
        b.rotation_euler = (0, 0, 0)
        b.location = (0, 0, 0)
    act["tag_cyclic"] = cyclic
    act.use_frame_range = True
    act.frame_range = (0, length)
    act.use_cyclic = cyclic
    return act


def finish(act, cyclic):
    for fc in _fcurves(act):
        for kp in fc.keyframe_points:
            kp.interpolation = "BEZIER"
        if cyclic:
            fc.modifiers.new("CYCLES")


def _fcurves(act):
    # Blender 5 layered actions: action.layers[].strips[].channelbag(slot).fcurves
    if hasattr(act, "layers") and act.layers:
        for layer in act.layers:
            for strip in layer.strips:
                for slot in act.slots:
                    cb = strip.channelbag(slot)
                    if cb:
                        yield from cb.fcurves
    elif hasattr(act, "fcurves"):
        yield from act.fcurves


def base(extra=None):
    d = {n: (0, 0, 0) for n in ALL}
    d["upper_arm.R"] = (0, 0, ARM_OUT)
    d["upper_arm.L"] = (0, 0, -ARM_OUT)
    d.update(extra or {})
    return d


actions = {}

# idle: breathing, slight sway (2 s loop)
act = new_action("idle", 60)
for f, s in ((0, 0), (30, 1), (60, 0)):
    pose(f, base({"chest": (-2 * s, 0, 0), "spine": (1 * s, 0, 0), "head": (2 * s, 0, 0),
                  "upper_arm.R": (2 * s, 0, ARM_OUT + 2 * s), "upper_arm.L": (2 * s, 0, -ARM_OUT - 2 * s),
                  "forearm.R": (10 + 3 * s, 0, 0), "forearm.L": (10 + 3 * s, 0, 0)}),
         {"hips": (0, -0.01 * s, 0)})
actions["idle"] = (act, True)

# run: 20-frame stride cycle
act = new_action("run", 20)
thigh = {0: 42, 5: 10, 10: -38, 15: 5, 20: 42}
shin = {0: -15, 5: -25, 10: -40, 15: -100, 20: -15}
foot = {0: 10, 5: 0, 10: -25, 15: 10, 20: 10}
for f in (0, 5, 10, 15, 20):
    g = (f + 10) % 20 if f != 20 else 10   # left leg half a cycle later
    sw = thigh[f] / 42.0
    r = base({
        "spine": (-14, 0, 0), "chest": (-4, 6 * sw, 0), "head": (12, -6 * sw, 0),
        "thigh.R": (thigh[f], 0, 0), "shin.R": (shin[f], 0, 0), "foot.R": (foot[f], 0, 0),
        "thigh.L": (thigh[g], 0, 0), "shin.L": (shin[g], 0, 0), "foot.L": (foot[g], 0, 0),
        "upper_arm.R": (-40 * sw, 0, ARM_OUT + 4), "forearm.R": (75, 0, 0),
        "upper_arm.L": (40 * sw, 0, -ARM_OUT - 4), "forearm.L": (75, 0, 0),
    })
    bob = 0.035 if f in (5, 15) else -0.01
    pose(f, r, {"hips": (0, bob, 0)})
actions["run"] = (act, True)

# jump / air
act = new_action("jump", 12, cyclic=False)
pose(0, base({"thigh.R": (20, 0, 0), "shin.R": (-30, 0, 0), "thigh.L": (20, 0, 0), "shin.L": (-30, 0, 0),
              "spine": (-10, 0, 0), "upper_arm.R": (-30, 0, 15), "upper_arm.L": (-30, 0, -15)}))
pose(6, base({"thigh.R": (60, 0, 0), "shin.R": (-80, 0, 0), "thigh.L": (25, 0, 0), "shin.L": (-50, 0, 0),
              "spine": (-6, 0, 0), "upper_arm.R": (130, 0, 30), "upper_arm.L": (110, 0, -30),
              "forearm.R": (30, 0, 0), "forearm.L": (30, 0, 0)}))
pose(12, base({"thigh.R": (50, 0, 0), "shin.R": (-60, 0, 0), "thigh.L": (35, 0, 0), "shin.L": (-55, 0, 0),
               "upper_arm.R": (60, 0, 45), "upper_arm.L": (60, 0, -45),
               "forearm.R": (20, 0, 0), "forearm.L": (20, 0, 0)}))
actions["jump"] = (act, False)

# climb: alternate reaching hands and pushing legs
act = new_action("climb", 16)
for f, s in ((0, 1), (8, -1), (16, 1)):
    pose(f, base({
        "spine": (-12, 0, 0), "head": (-15, 0, 0),
        "upper_arm.R": (165 if s > 0 else 120, 0, 10), "forearm.R": (15 if s > 0 else 60, 0, 0),
        "upper_arm.L": (120 if s > 0 else 165, 0, -10), "forearm.L": (60 if s > 0 else 15, 0, 0),
        "thigh.R": (70 if s > 0 else 20, 0, 0), "shin.R": (-90 if s > 0 else -30, 0, 0),
        "thigh.L": (20 if s > 0 else 70, 0, 0), "shin.L": (-30 if s > 0 else -90, 0, 0),
    }))
actions["climb"] = (act, True)

# slide: lean back, lead leg out, trailing leg tucked, hips low
act = new_action("slide", 10, cyclic=True)
for f in (0, 10):
    pose(f, base({
        "spine": (28, 0, 0), "chest": (10, 0, 0), "head": (-30, 0, 0),
        "thigh.R": (85, 0, 0), "shin.R": (-8, 0, 0), "foot.R": (15, 0, 0),
        "thigh.L": (55, 0, -10), "shin.L": (-115, 0, 0),
        "upper_arm.R": (-20, 0, 55), "forearm.R": (20, 0, 0),
        "upper_arm.L": (30, 0, -40), "forearm.L": (40, 0, 0),
    }), {"hips": (0, -0.55, 0.05)})
actions["slide"] = (act, True)

# crouch walk (no headroom): deep squat, small steps
act = new_action("crouch", 24)
for f, s in ((0, 1), (12, -1), (24, 1)):
    pose(f, base({
        "spine": (-35, 0, 0), "head": (25, 0, 0),
        "thigh.R": (95 + 20 * s, 0, 0), "shin.R": (-120 + 10 * s, 0, 0), "foot.R": (25, 0, 0),
        "thigh.L": (95 - 20 * s, 0, 0), "shin.L": (-120 - 10 * s, 0, 0), "foot.L": (25, 0, 0),
        "upper_arm.R": (40, 0, 15), "forearm.R": (50, 0, 0),
        "upper_arm.L": (40, 0, -15), "forearm.L": (50, 0, 0),
    }), {"hips": (0, -0.42, 0.0)})
actions["crouch"] = (act, True)

# tag: right-hand swipe
act = new_action("tag", 12, cyclic=False)
pose(0, base({"spine": (-10, -15, 0), "upper_arm.R": (40, 0, 60), "forearm.R": (60, 0, 0)}))
pose(5, base({"spine": (-20, 25, 0), "chest": (-5, 10, 0), "upper_arm.R": (95, 0, 5), "forearm.R": (5, 0, 0),
              "upper_arm.L": (-30, 0, -20)}))
pose(12, base({"spine": (-8, 10, 0), "upper_arm.R": (60, 0, 10), "forearm.R": (30, 0, 0)}))
actions["tag"] = (act, False)

# celebrate (tagger after a tag / runner after escaping): arms up
act = new_action("cheer", 20)
for f, s in ((0, 0), (10, 1), (20, 0)):
    pose(f, base({"upper_arm.R": (160, 0, 25 + 10 * s), "upper_arm.L": (160, 0, -25 - 10 * s),
                  "forearm.R": (20 * s, 0, 0), "forearm.L": (20 * s, 0, 0), "spine": (5 * s, 0, 0),
                  "head": (-10 * s, 0, 0)}), {"hips": (0, 0.05 * s, 0)})
actions["cheer"] = (act, True)

for name, (act, cyc) in actions.items():
    finish(act, cyc)
    # push to its own NLA track so the exporter sees every action
    tr = rig.animation_data.nla_tracks.new()
    tr.name = name
    strip = tr.strips.new(name, 0, act)
    tr.mute = True
rig.animation_data.action = None

# ---------------------------------------------------------------- export
bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "runner.blend"))
bpy.ops.export_scene.gltf(
    filepath=os.path.join(OUT, "runner.glb"),
    export_format="GLB",
    export_animations=True,
    export_animation_mode="NLA_TRACKS",
    export_force_sampling=True,
    export_frame_range=False,
    export_apply=False,
    export_yup=True,
)
print("EXPORTED", os.path.join(OUT, "runner.glb"))

# ---------------------------------------------------------------- previews
if "--previews" in sys.argv:
    cam_data = bpy.data.cameras.new("cam")
    cam = bpy.data.objects.new("cam", cam_data)
    scene.collection.objects.link(cam)
    cam.location = (2.6, 2.4, 1.35)
    cam.rotation_euler = (D(85), 0, D(132))
    scene.camera = cam
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
    sun.rotation_euler = (D(40), D(10), D(30))
    scene.collection.objects.link(sun)
    scene.render.engine = "BLENDER_WORKBENCH"
    scene.display.shading.light = "STUDIO"
    scene.display.shading.color_type = "MATERIAL"
    scene.render.resolution_x = 360
    scene.render.resolution_y = 420
    scene.render.film_transparent = False
    for name, (act, _) in actions.items():
        rig.animation_data.action = act
        lo, hi = act.frame_range
        for i, f in enumerate((lo, (lo + hi) / 2)):
            scene.frame_set(int(f))
            scene.render.filepath = os.path.join(OUT, f"prev_{name}_{i}.png")
            bpy.ops.render.render(write_still=True)
    print("PREVIEWS done")
