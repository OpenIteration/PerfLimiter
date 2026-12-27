"""Chip with fan for PerfLimiter. Original work, built only from the numbers below.

A stout little processor that stands on its own contacts like feet, one corner cut,
a titanium layer showing in its side, and a fan in the middle.

Run:  Blender --background --factory-startup --python chip_fan.py -- [--out DIR] [--size 1024]
      [--samples 192] [--strip]
Writes chip-fan.blend, chip-fan.glb, chip-fan.png and chip-fan.webp to DIR (default: beside this
file). --strip writes chip-fan-strip.png instead: 9 views side by side, -12 to 12 degrees.
Final files:  --size 1024 --samples 224, then --size 192 --samples 256 --strip, then
cwebp -q 50 -alpha_q 20 -m 6 -sharp_yuv chip-fan-strip.png -o chip-fan-strip.webp
The .blend and .glb hold the light live model; the pictures use the same shapes with finer steps.

In the .glb the node "Fan" has its origin on the axle: turn it about its own Y axis (glTF)
to spin it. The file holds no animation, so nothing moves unless the page asks for it.
"""
import argparse, math, os, sys
import bmesh
import bpy
from mathutils import Matrix, Vector

ap = argparse.ArgumentParser()
ap.add_argument("--size", type=int, default=1024)
ap.add_argument("--samples", type=int, default=192)
ap.add_argument("--out", default=os.path.dirname(os.path.abspath(__file__)))
ap.add_argument("--strip", action="store_true")
A = ap.parse_args(sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else [])

bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
TAU = math.tau
HERE = os.path.abspath(A.out)
os.makedirs(HERE, exist_ok=True)
FINE = 1                               # steps per curve; 4 for pictures


# ---------- materials (guide section 8: graphite, titanium, glass, one amber detail)
def linear(h):
    c = [int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    return [x / 12.92 if x <= .04045 else ((x + .055) / 1.055) ** 2.4 for x in c] + [1]


def material(name, colour, rough, metal=0.0, glow=0.0, coat=0.0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    p = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    p.inputs["Base Color"].default_value = linear(colour)
    p.inputs["Roughness"].default_value = rough
    p.inputs["Metallic"].default_value = metal
    p.inputs["Coat Weight"].default_value = coat
    p.inputs["Coat Roughness"].default_value = .12
    if glow:
        p.inputs["Emission Color"].default_value = linear(colour)
        p.inputs["Emission Strength"].default_value = glow
    m.use_backface_culling = True
    return m


GRAPHITE = material("Graphite", "#2c3036", .42, coat=.35)
TITANIUM = material("Titanium", "#c9c2b6", .32, .7, coat=.3)
SATIN = material("TitaniumSatin", "#d6cfc3", .38, .25, coat=.3)      # the blades, lighter than the ring
GLASS = material("DarkGlass", "#101317", .08)
AMBER = material("Amber", "#e4af65", .32, 0, .12, coat=.5)


# ---------- geometry helpers
def mesh_object(name, verts, faces, mat, parent, sharp=40):
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.validate()
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.set_sharp_from_angle(angle=math.radians(sharp))
    me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    scene.collection.objects.link(ob)
    ob.parent = parent
    w = ob.modifiers.new("Normals", "WEIGHTED_NORMAL")
    w.keep_sharp = True
    return ob


def loft(rings, cap_first=False, cap_last=False, base=0):
    """Join rings (same point count, anticlockwise from above, listed outside-in going up)."""
    n = len(rings[0])
    verts = [p for r in rings for p in r]
    faces = []
    for k in range(len(rings) - 1):
        a, b = base + k * n, base + (k + 1) * n
        faces += [(a + i, a + (i + 1) % n, b + (i + 1) % n, b + i) for i in range(n)]
    if cap_first:
        faces.append(tuple(base + i for i in reversed(range(n))))
    if cap_last:
        faces.append(tuple(base + (len(rings) - 1) * n + i for i in range(n)))
    return verts, faces


def circle(r, z, n, start=0.0):
    return [(r * math.cos(start + TAU * i / n), r * math.sin(start + TAU * i / n), z) for i in range(n)]


def arc(cx, cz, r, a0, a1, n):
    """Points of a profile as (radius or inset, height)."""
    n *= FINE
    return [(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
             cz + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)]


R, CUT = .30, .50                      # corner radius; the one cut corner


def outline(inset, z):
    """Square of half width 1 with soft corners; the +x +y corner is cut."""
    k, r = 1 - R, R - inset
    q = 1 - CUT - R * math.sqrt(2) + R
    corners = [(-k, -k, 180, 270, 6), (k, -k, 270, 360, 6), (k, q, 0, 45, 4),
               (q, k, 45, 90, 4), (-k, k, 90, 180, 6)]
    pts = []
    for cx, cy, a0, a1, n in corners:
        n *= FINE
        pts.append([(cx + r * math.cos(math.radians(a0 + (a1 - a0) * i / n)),
                     cy + r * math.sin(math.radians(a0 + (a1 - a0) * i / n))) for i in range(n + 1)])
    out = []
    for i, c in enumerate(pts):
        out += c
        nx = pts[(i + 1) % len(pts)][0]
        steps = (2 if i == 2 else 4) * FINE
        out += [(c[-1][0] + (nx[0] - c[-1][0]) * s / steps,
                 c[-1][1] + (nx[1] - c[-1][1]) * s / steps) for s in range(1, steps)]
    return [(x, y, z) for x, y in out]


# ---------- the object
TOP, WELL, FLOOR, AXLE = .66, .82, .20, .485
YAW = -25                              # turned so that the lamp takes the face and the rim the side


def pill(cx, cy, w, l, z0, z1, along_x):
    """Soft little block; w across, l outwards."""
    hw, hl = (l / 2, w / 2) if along_x else (w / 2, l / 2)
    b = .055
    rr = min(hw, hl) * .80
    prof = [(b - b * math.sin(t), z0 + b - b * math.cos(t)) for t in (math.pi / 2 * i / (2 * FINE) for i in range(2 * FINE + 1))]
    prof += [(b - b * math.cos(t), z1 - b + b * math.sin(t)) for t in (math.pi / 2 * i / (2 * FINE) for i in range(2 * FINE + 1))]
    out = []
    for ins, z in prof:
        ring_ = []
        for sx, sy, a0 in ((-1, -1, 180), (1, -1, 270), (1, 1, 0), (-1, 1, 90)):
            for i in range(3 * FINE + 1):
                t = math.radians(a0 + 90 * i / (3 * FINE))
                ring_.append((cx + sx * (hw - rr) + (rr - ins) * math.cos(t),
                              cy + sy * (hl - rr) + (rr - ins) * math.sin(t), z))
        out.append(ring_)
    return out


def blade_rings(b, blades):
    """One stout blade, swept forward, with a round tip."""
    root_n, tip_n, sect = 5 * FINE, 5 * FINE, 10 if FINE == 1 else 28
    places = [.58 * i / root_n for i in range(root_n)]
    places += [.58 + .42 * math.sin(math.radians(87) * i / tip_n) for i in range(tip_n + 1)]
    rings = []
    for t in places:
        r = .20 + (.735 - .20) * t
        u = max(0, (t - .58) / .42)
        soft = (1 - u ** 2.4) ** (1 / 2.4)                      # rounds the tip
        mid = TAU * b / blades + .60 * t ** 1.4
        half = (.150 + .105 * t) * (.84 + .16 * math.sin(math.pi / 2 * min(1, t / .5))) * soft
        pitch = math.radians(38 - 14 * t)
        thick = (.036 - .010 * t) * soft ** .6
        sec = []
        for k in range(sect):
            a = TAU * k / sect
            c, d = half * math.cos(a), thick * math.copysign(abs(math.sin(a)) ** .8, math.sin(a))
            camber = .035 * soft * (1 - math.cos(a) ** 2)
            along = c * math.cos(pitch) - d * math.sin(pitch)
            up = c * math.sin(pitch) + (d + camber) * math.cos(pitch) - .01
            ang = mid - along / r
            sec.append((r * math.cos(ang), r * math.sin(ang), up))
        rings.append(sec)
    return rings


def several(name, parts, mat, parent, sharp=40, first=True):
    """One mesh from several lofted parts."""
    verts, faces = [], []
    for rings in parts:
        v, f = loft(rings, first, True, len(verts))
        verts += v
        faces += f
    return mesh_object(name, verts, faces, mat, parent, sharp)


def build():
    root = bpy.data.objects.new("ChipFan", None)
    scene.collection.objects.link(root)
    n64, n40 = (128, 120) if FINE > 1 else (52, 32)

    # back shell, titanium layer, front shell: the layer lies behind the middle and is set in a little
    b = .13
    back = [(b + x, z) for x, z in arc(0, b, b, 270, 180, 4)] + arc(.02, .195, .02, 180, 90, 1) + [(.06, .215)]
    several("BodyBack", [[outline(i, z) for i, z in back]], GRAPHITE, root)
    layer = [(.06, .205), (.02, .218), (.006, .232), (.006, .298), (.02, .312), (.06, .325)]
    several("Layer", [[outline(i, z) for i, z in layer]], TITANIUM, root)
    front = [(.06, .315)] + arc(.02, .335, .02, 270, 180, 1) + [(b + x, z) for x, z in arc(0, TOP - b, b, 180, 90, 5)]
    rings = [outline(i, z) for i, z in front]
    n = len(rings[0])
    start = math.atan2(rings[0][0][1], rings[0][0][0]) - .22
    rings += [circle(WELL, TOP, n, start), circle(WELL - .02, TOP - .02, n, start), circle(WELL - .02, FLOOR + .13, n, start)]
    mesh_object("BodyFront", *loft(rings, True, True), GRAPHITE, root)

    # titanium ring round the well: fat soft lip, open in the middle
    lip = [(.915, TOP - .01)] + arc(.862, TOP + .032, .053, 0, 180, 5) + [(.803, TOP - .05), (.812, TOP - .062)]
    mesh_object("Ring", *loft([circle(r, z, n64) for r, z in lip]), TITANIUM, root)

    # contacts: three to a side, two where the corner is cut; the lower three are its feet
    pins = []
    for side in range(4):
        for at in ((-.52, 0, .52) if side in (2, 3) else (-.52, 0)):
            foot = side == 3
            d = 1.03 if side in (0, 1) else -1.03 - .05 * foot
            x, y = (d, at) if side in (0, 2) else (at, d)
            pins.append(pill(x, y, .27 + .05 * foot, .42 + .10 * foot, .11, .43 + .11 * foot, side in (0, 2)))
    several("Contacts", pins, TITANIUM, root)

    # three round fixings; the cut corner has none
    c = [(.080, TOP - .01), (.080, TOP + .006)] + [(.080 * math.cos(math.radians(a)), TOP + .006 + .034 * math.sin(math.radians(a)))
                                                   for a in (85 * i / (3 * FINE) for i in range(1, 3 * FINE + 1))]
    several("Fixings", [[[(x + sx * .775, y + sy * .775, z) for x, y, z in circle(r, h, 16 * (2 if FINE > 1 else 1))]
                         for r, h in c] for sx, sy in ((-1, -1), (1, -1), (-1, 1))], TITANIUM, root, first=False)

    # the fan: its own node, origin on the axle
    fan = bpy.data.objects.new("Fan", None)
    scene.collection.objects.link(fan)
    fan.parent = root
    fan.location = (0, 0, AXLE)
    several("Blades", [blade_rings(k, 7) for k in range(7)], SATIN, fan, 70)
    hub = [(.285, -.11), (.285, .11)] + arc(.245, .115, .04, 0, 90, 3) + [(.20, .155)]
    mesh_object("Hub", *loft([circle(r, z, n40) for r, z in hub], False, True), GRAPHITE, fan)
    band = [(.246, .145)] + arc(.216, .160, .030, 0, 180, 4) + [(.186, .145)]
    mesh_object("AmberRing", *loft([circle(r, z, n40) for r, z in band]), AMBER, fan)
    dome = [(.19 * math.cos(math.radians(a)), .150 + .062 * math.sin(math.radians(a)))
            for a in (89 * i / (4 * FINE) for i in range(4 * FINE + 1))]
    mesh_object("HubGlass", *loft([circle(r, z, n40) for r, z in dome], False, True), GLASS, fan)
    fan.rotation_euler.z = math.radians(9)
    swept = [v.co for ob in fan.children for v in ob.data.vertices]       # it must turn freely
    low, wide = AXLE + min(p.z for p in swept), max(math.hypot(p.x, p.y) for p in swept)
    print(f"FAN GAPS floor {low - FLOOR - .13:.3f}, wall {WELL - .02 - wide:.3f}")
    assert low > FLOOR + .13 and wide < WELL - .03

    turn(root, 0)
    return root


def turn(root, degrees):
    """Upright on its lower contacts; the face looks to the front left."""
    root.rotation_euler = (Matrix.Rotation(math.radians(YAW + degrees), 3, "Z") @ Matrix.Rotation(math.radians(90), 3, "X")).to_euler()
    bpy.context.view_layer.update()


# ---------- normals must point outwards before anything is drawn
def outwards():
    for ob in scene.objects:
        if ob.type == "MESH":
            bm = bmesh.new()
            bm.from_mesh(ob.data)
            if all(e.is_manifold for e in bm.edges) and bm.calc_volume(signed=True) < 0:
                bmesh.ops.reverse_faces(bm, faces=bm.faces)
                bm.to_mesh(ob.data)
                print("turned faces of", ob.name)
            bm.free()


def points():
    return [ob.matrix_world @ v.co for ob in scene.objects if ob.type == "MESH" for v in ob.data.vertices]


# ---------- the live file
root = build()
outwards()
if not A.strip:
    glb = os.path.join(HERE, "chip-fan.glb")
    bpy.ops.export_scene.gltf(filepath=glb, export_format="GLB", export_apply=True, export_animations=False,
                              export_texcoords=False, export_cameras=False, export_lights=False, export_yup=True)
    dg = bpy.context.evaluated_depsgraph_get()
    tris = 0
    for ob in scene.objects:
        if ob.type == "MESH":
            me = ob.evaluated_get(dg).to_mesh()
            me.calc_loop_triangles()
            print("  part", ob.name, len(me.loop_triangles))
            tris += len(me.loop_triangles)
    print("TRIANGLES", tris, "GLB BYTES", os.path.getsize(glb))

# ---------- lamp and camera (guide: warm lamp upper left, weak cool rim behind right, 14 degrees)
pts = points()
centre = Vector([(min(p[i] for p in pts) + max(p[i] for p in pts)) / 2 for i in range(3)])


def area(name, pos, size, watts, colour):
    li = bpy.data.lights.new(name, "AREA")
    li.shape, li.size, li.energy, li.color = "DISK", size, watts, colour
    ob = bpy.data.objects.new(name, li)
    scene.collection.objects.link(ob)
    ob.location = centre + Vector(pos)
    ob.rotation_euler = (-Vector(pos)).to_track_quat("-Z", "Y").to_euler()


area("WarmLamp", (-3.8, -4.8, 3.9), 2.2, 440, (1, .87, .72))
area("CoolRim", (4.2, 1.2, 2.2), 1.8, 380, (.62, .80, 1))
area("Fill", (2.2, -5.0, -1.4), 4.0, 130, (.93, .95, 1))
world = bpy.data.worlds.new("Room")
scene.world = world
world.use_nodes = True
bg = next(n for n in world.node_tree.nodes if n.type == "BACKGROUND")
bg.inputs["Color"].default_value = (.84, .88, 1, 1)
bg.inputs["Strength"].default_value = .52

cam = bpy.data.objects.new("Camera", bpy.data.cameras.new("Camera"))
scene.collection.objects.link(cam)
scene.camera = cam
cam.data.lens, cam.data.sensor_width = 50, 36
el = math.radians(14)
back = Vector((0, -math.cos(el), math.sin(el)))
cam.rotation_euler = (-back).to_track_quat("-Z", "Y").to_euler()
rot = cam.rotation_euler.to_matrix().transposed()
VIEWS = range(-12, 13, 3)
pts = []
for v in VIEWS:                        # one frame that holds every view, so the strip never jumps
    turn(root, v)
    pts += points()
turn(root, 0)
dist, aim = 8.0, centre.copy()
for _ in range(12):                    # fit: larger side = 84 % of the frame, centred
    q = [rot @ (p - (aim + back * dist)) for p in pts]
    xs, ys = [p.x / -p.z for p in q], [p.y / -p.z for p in q]
    aim += rot.transposed() @ Vector(((min(xs) + max(xs)) / 2 * dist, (min(ys) + max(ys)) / 2 * dist, 0))
    dist *= max(max(xs) - min(xs), max(ys) - min(ys)) / (.84 * 36 / 50)
cam.location = aim + back * dist

r = scene.render
r.engine = "CYCLES"
scene.cycles.device = "CPU"
scene.cycles.samples = A.samples
scene.cycles.use_denoising = True
scene.cycles.max_bounces = 6
scene.cycles.seed = 6
r.film_transparent = True
r.resolution_x = r.resolution_y = A.size
r.threads_mode, r.threads = "FIXED", 6
scene.view_settings.view_transform = "Standard"
r.image_settings.file_format = "PNG"
r.image_settings.color_mode = "RGBA"
r.filepath = "//chip-fan.png"
if not A.strip:
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(HERE, "chip-fan.blend"), compress=True)

# ---------- pictures: the same shapes, finer
for ob in [root] + list(root.children_recursive):
    bpy.data.objects.remove(ob)
FINE = 4
root = build()
outwards()


def webp(image, name, quality):
    r.image_settings.file_format = "WEBP"
    r.image_settings.color_mode = "RGBA"
    r.image_settings.quality = quality
    image.save_render(os.path.join(HERE, name), scene=scene)
    r.image_settings.file_format = "PNG"
    print(name, os.path.getsize(os.path.join(HERE, name)), "bytes")


if A.strip:
    import tempfile
    import numpy as np
    views = []
    with tempfile.TemporaryDirectory() as tmp:
        for i, v in enumerate(VIEWS):
            turn(root, v)
            r.filepath = os.path.join(tmp, f"{i}.png")
            bpy.ops.render.render(write_still=True)
            im = bpy.data.images.load(r.filepath)
            views.append(np.array(im.pixels[:], dtype=np.float32).reshape(A.size, A.size, 4))
    strip = np.concatenate(views, 1)
    im = bpy.data.images.new("strip", strip.shape[1], strip.shape[0], alpha=True)
    im.pixels.foreach_set(strip.ravel())
    im.filepath_raw, im.file_format = os.path.join(HERE, "chip-fan-strip.png"), "PNG"
    im.save()
else:
    r.filepath = os.path.join(HERE, "chip-fan.png")
    bpy.ops.render.render(write_still=True)
    webp(bpy.data.images["Render Result"], "chip-fan.webp", 86)
