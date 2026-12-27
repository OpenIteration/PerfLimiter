"""Model orbs: one glass orb for a language model, in three sizes.

Original work, built only from the numbers below.
A graphite bowl with a sloping seam and a broken titanium ring carries a glass
dome. Inside lie equal blocks, set down by hand: 1 (small), 3 (medium),
7 (large). One is lit, stands a little proud and lights its neighbours.
The size is a class, not a measurement.

  Blender -b --factory-startup --python-exit-code 1 -P art/orbs.py -- OUT [--draft] [--strips]

--strips draws only the three turning strips for Resources/look: nine views from -12 to 12 degrees, 112 pixels each.
The lit block is amber, as PerfLimiter's one warm detail.
"""
import bpy, math, os, shutil, sys, tempfile
import numpy as np
from mathutils import Matrix, Vector

args = sys.argv[sys.argv.index("--") + 1:]
OUT, DRAFT, STRIPS = os.path.abspath(args[0]), "--draft" in args, "--strips" in args
GLOW, PALE, DEEP = "#e4af65", "#f7cf92", "#c4832c"   # the lit block, its core and its edges
BLOCK, GAP = 0.42, 0.035
LIMIT = 26000  # bytes for one turning strip (GUIDE.md, section 8)
TILT = Matrix.Rotation(math.radians(13), 4, "X") @ Matrix.Rotation(math.radians(9), 4, "Y")
P = BLOCK + GAP
H = P / 2
LIFT, TURN = .045, 11  # the lit block stands proud and is turned (degrees)
YAW = 24               # the whole stack stands at an angle, so each block shows two sides
# radius, blocks as (x, y, layer), index of the lit block
SIZES = {
    "small": (0.56, [(0, 0, 0)], 0),
    "medium": (0.78, [(-H, 0, 0), (H, 0, 0), (-0.05, 0, 1)], 2),
    "large": (1.00, [(-H, -H, 0), (H, -H, 0), (-H, H, 0), (H, H, 0),
                     (-H, -H, 1), (-H, H, 1), (H, H, 1)], 4),
}


def rgb(h):
    c = [int(h[i:i + 2], 16) / 255 for i in (1, 3, 5)]
    return tuple(x / 12.92 if x <= .04045 else ((x + .055) / 1.055) ** 2.4 for x in c) + (1,)


def material(name, colour, rough, metal=0, alpha=1, glow=0, coat=0):
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = next(n for n in m.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    s = b.inputs
    s["Base Color"].default_value = rgb(colour)
    s["Roughness"].default_value = rough
    s["Metallic"].default_value = metal
    s["Alpha"].default_value = alpha
    s["Coat Weight"].default_value = coat
    s["Coat Roughness"].default_value = .12
    if glow:
        s["Emission Color"].default_value = rgb(colour)
        s["Emission Strength"].default_value = glow
    if alpha < 1:
        m.surface_render_method = "BLENDED"
    m.use_backface_culling = True
    return m


def fillet(points, radii, seg):
    """Round the corners of an open outline of (r, z) points."""
    out = []
    for i, p in enumerate(points):
        p, r = Vector(p), radii[i]
        if not r:
            out.append(p)
            continue
        a, b = Vector(points[i - 1]) - p, Vector(points[i + 1]) - p
        r = min(r, a.length * .48, b.length * .48)
        a, b = p + a.normalized() * r, p + b.normalized() * r
        for k in range(seg + 1):
            t = k / seg
            out.append(a * (1 - t) ** 2 + p * 2 * t * (1 - t) + b * t * t)
    return out


def lathe(name, line, mat, steps, start=0, sweep=360, closed=False):
    """Turn an outline round Z. Points on the axis become one vertex."""
    full = sweep == 360
    cols = steps if full else steps + 1
    verts, rings, faces = [], [], []
    for r, z in line:
        if r < 1e-6:
            rings.append([len(verts)] * cols)
            verts.append((0, 0, z))
        else:
            rings.append(list(range(len(verts), len(verts) + cols)))
            for c in range(cols):
                a = math.radians(start + sweep * c / steps)
                verts.append((r * math.cos(a), r * math.sin(a), z))
    n = len(rings)
    for i in range(n if closed else n - 1):
        a, b = rings[i], rings[(i + 1) % n]
        for c in range(steps):
            d = (c + 1) % cols
            f = list(dict.fromkeys((a[c], a[d], b[d], b[c])))
            if len(f) > 2:
                faces.append(f)
    if closed and not full:
        faces += [[r[0] for r in rings], [r[-1] for r in rings][::-1]]
    return finish(name, verts, faces, mat)


def soft_ends(ob, n, k):
    """Round both ends of the broken ring: `k` cuts shrink towards each tip,
    the others are spread evenly over the rest so the ring stays round."""
    v = ob.data.vertices
    cols = len(v) // n
    first = [v[i * cols].co.copy() for i in range(n)]
    last = v[cols - 1].co
    r0 = sum(math.hypot(c.x, c.y) for c in first) / n
    z0 = sum(c.z for c in first) / n
    thick = max(math.hypot(c.x, c.y) for c in first) - r0
    a0 = math.atan2(first[0].y, first[0].x)
    sweep = (math.atan2(last.y, last.x) - a0) % math.tau
    reach = thick * .9 / r0
    for c in range(cols):
        near = min(c, cols - 1 - c)            # cuts from the nearer tip
        t = min(1, near / k) * math.pi / 2
        size = .3 + .7 * math.sin(t)
        a = (1 - math.cos(t)) * reach
        if near >= k:
            a = reach + (sweep - 2 * reach) * (c - k) / (cols - 1 - 2 * k)
        elif c > k:
            a = sweep - a
        for i in range(n):
            f = first[i]
            r = r0 + (math.hypot(f.x, f.y) - r0) * size
            v[i * cols + c].co = (r * math.cos(a0 + a), r * math.sin(a0 + a), z0 + (f.z - z0) * size)
    return ob


def finish(name, verts, faces, mat):
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts, [], faces)
    me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    bpy.context.collection.objects.link(ob)
    return ob


def settle(ob):
    """Outward faces, soft shading with even flats."""
    bpy.ops.object.select_all(action="DESELECT")
    ob.select_set(True)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.shade_smooth_by_angle(angle=math.radians(50))
    ob.modifiers.new("flats", "WEIGHTED_NORMAL").keep_sharp = True
    for m in list(ob.modifiers):
        bpy.ops.object.modifier_apply(modifier=m.name)


def block(name, at, turn, mat, seg):
    bpy.ops.mesh.primitive_cube_add(size=BLOCK, location=at, rotation=(0, 0, math.radians(turn)))
    ob = bpy.context.object
    ob.name = name
    ob.data.materials.append(mat)
    b = ob.modifiers.new("soft", "BEVEL")
    b.width, b.segments, b.limit_method = BLOCK * .14, seg, "NONE"
    bpy.ops.object.transform_apply(location=True, rotation=True)
    return ob


def arc(radius, z0, z1, n):
    a0, a1 = math.asin(z0 / radius), math.asin(z1 / radius)
    pts = [(radius * math.cos(a0 + (a1 - a0) * i / n), radius * math.sin(a0 + (a1 - a0) * i / n)) for i in range(n + 1)]
    return [(0 if abs(r) < 1e-5 else r, z) for r, z in pts]


def orb(key, fine, mats):
    R, places, lit = SIZES[key]
    q = 3 if fine else 1
    zc, deck, lip = -.20 * R, -.30 * R - .03, .075
    steps = (36 if key == "large" else 28 if key == "medium" else 24) * q
    parts = []
    # bowl: outside, soft lip, short wall, flat deck
    out = arc(R, -R, zc, 7 * q)
    edge = out[-1][0]
    line = out + [(edge - lip, zc), (edge - lip, deck), (0, deck)]
    radii = [0] * (len(out) - 1) + [.03, .025, .03, 0]
    parts.append(lathe("bowl", fillet(line, radii, 2 * q), mats["graphite"], steps))
    # ring on the seam, broken once, right of the front
    k = R ** .5                            # a lighter ring on a smaller orb
    a, b, h = edge - .064 * k, edge + .012 * k, .045 * k
    sq = [(a, zc - .012), (b, zc - .012), (b, zc + h), (a, zc + h)]
    ring = [p for i in range(4) for p in fillet([sq[i - 1], sq[i], sq[(i + 1) % 4]], [0, .018 * k, 0], q + 1)[1:-1]]
    parts.append(soft_ends(lathe("ring", ring, mats["titanium"], steps, -48, 334, True), len(ring), 2 * q))
    # glass dome, single wall
    g = edge - .03
    G = math.hypot(g, zc)
    parts.append(lathe("glass", arc(G, zc + .02, G, 8 * q), mats["glass"], steps))
    parts.append(shine("shine", G * 1.004, mats["shine"], 10 * q, 2 * q))
    for i, (x, y, layer) in enumerate(places):
        on = i == lit
        z = deck + BLOCK / 2 + layer * (BLOCK + .008) + (LIFT if on and layer else 0)
        turn = YAW + (TURN if on else (1.6, -2.2, 1.2, -1.4, 2.4, -1.8, 1.5)[i])
        x, y = Matrix.Rotation(math.radians(YAW), 2) @ Vector((x, y))
        parts.append(block("block%d" % i, (x, y, z), turn, mats["glow" if on else "ivory"], 6 if fine else 3))
    for p in parts:
        if p.name.startswith("block"):         # nothing may touch the glass
            room = G - max(v.co.length for v in p.data.vertices)
            assert room > .012, (key, p.name, room)
        settle(p)
        if p.name[:5] != "shine":
            p.data.transform(TILT)
    # one mesh for each orb and material: six draws at most
    root = bpy.data.objects.new("orb-" + key, None)
    bpy.context.collection.objects.link(root)
    groups = {}
    for p in parts:
        groups.setdefault(p.data.materials[0].name, []).append(p)
    for name, obs in groups.items():
        bpy.ops.object.select_all(action="DESELECT")
        for o in obs:
            o.select_set(True)
        bpy.context.view_layer.objects.active = obs[0]
        if len(obs) > 1:
            bpy.ops.object.join()
        o = obs[0]
        o.name = o.data.name = key + "-" + name
        o.parent = root
    return root


def shine(name, radius, mat, n, m):
    """The lamp mirrored in the dome: a streak that follows the outline at the
    upper left, and one drop below it. Placed as the camera sees it."""
    up = math.radians(14)
    front = Vector((0, -math.cos(up), math.sin(up)))
    side, top = Vector((1, 0, 0)), Vector((0, math.sin(up), math.cos(up)))
    verts, faces = [], []
    for mid, half, thick, away in ((126, 21, 3.0, 57), (156, 2.9, 2.6, 57), (24, 15, .9, 68)):
        o = len(verts)
        for i in range(n + 1):
            t = math.sin((-1 + 2 * i / n) * math.pi / 2)
            # round ends for the streak, a circle for the drop
            w = thick * max(0, 1 - abs(t) ** (3 if half > 5 else 2)) ** .5 * (1 - .35 * t if half > 5 else 1)
            roll = math.radians(mid + t * half)
            out = side * math.cos(roll) + top * math.sin(roll)
            for j in range(m + 1):
                off = math.radians(away + w * (2 * j / m - 1))
                verts.append(tuple((front * math.cos(off) + out * math.sin(off)) * radius))
        faces += [(o + i * (m + 1) + j, o + i * (m + 1) + j + 1, o + (i + 1) * (m + 1) + j + 1, o + (i + 1) * (m + 1) + j)
                  for i in range(n) for j in range(m)]
    ob = finish(name, verts, faces, mat)
    bpy.context.view_layer.objects.active = ob
    ob.select_set(True)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.mesh.remove_doubles(threshold=1e-5)
    bpy.ops.object.mode_set(mode="OBJECT")
    return ob


def tris(root):
    n = 0
    for o in root.children:
        o.data.calc_loop_triangles()
        n += len(o.data.loop_triangles)
    return n


def aim(ob, at):
    ob.rotation_euler = (Vector(at) - ob.location).to_track_quat("-Z", "Y").to_euler()


def lamp(name, place, size, power, colour, at=(0, 0, 0)):
    d = bpy.data.lights.new(name, "AREA")
    d.shape, d.size, d.energy, d.color = "DISK", size, power, rgb(colour)[:3]
    o = bpy.data.objects.new(name, d)
    bpy.context.collection.objects.link(o)
    o.location = place
    aim(o, at)


def stage():
    s = bpy.context.scene
    lamp("lamp", (-4.2, -4.0, 5.0), 2.2, 620, "#ffe3b8")
    lamp("rim", (4.0, 4.2, 2.4), 2.6, 340, "#a9d4ff")
    lamp("edge right", (3.6, 3.0, -2.6), 3, 150, "#a9d4ff")
    lamp("edge left", (-4.2, 2.6, -2.2), 3, 130, "#a9d4ff")
    lamp("fill", (2.5, -6.0, .5), 5, 90, "#fff4e2")
    w = bpy.data.worlds.new("room")
    s.world = w
    w.use_nodes = True
    bg = next(n for n in w.node_tree.nodes if n.type == "BACKGROUND")
    N, L = w.node_tree.nodes.new, w.node_tree.links.new
    where, part, ramp = N("ShaderNodeTexCoord"), N("ShaderNodeSeparateXYZ"), N("ShaderNodeValToRGB")
    e = ramp.color_ramp.elements
    e[0].position, e[0].color = .30, (.10, .12, .16, 1)
    e[1].position, e[1].color = .95, (.95, .93, .88, 1)
    for at, c in ((.47, (.22, .25, .31, 1)), (.56, (.62, .68, .78, 1))):
        e.new(at).color = c
    up = N("ShaderNodeMapRange")
    up.inputs["From Min"].default_value = -1
    L(where.outputs["Generated"], part.inputs[0])
    L(part.outputs["Z"], up.inputs["Value"])
    L(up.outputs[0], ramp.inputs[0])
    L(ramp.outputs[0], bg.inputs[0])
    bg.inputs[1].default_value = .55
    cam = bpy.data.objects.new("camera", bpy.data.cameras.new("camera"))
    bpy.context.collection.objects.link(cam)
    cam.data.lens = 50
    s.camera = cam
    s.render.engine = "CYCLES"
    s.cycles.device = "CPU"
    s.cycles.samples = 48 if DRAFT else 192
    s.cycles.use_denoising = True
    s.cycles.transparent_max_bounces = 12
    s.render.film_transparent = True
    s.render.threads_mode, s.render.threads = "FIXED", 6
    s.view_settings.view_transform = "Standard"
    s.render.image_settings.color_mode = "RGBA"
    return cam


def picture(cam, path, x, width, w, h, fmt="PNG"):
    """`width` is what the picture shows from side to side, in scene units."""
    s = bpy.context.scene
    fov = cam.data.sensor_width / cam.data.lens * (1 if w >= h else w / h)
    d, up = width / fov, math.radians(14)
    cam.location = (x, -d * math.cos(up), d * math.sin(up))
    aim(cam, (x, 0, 0))
    s.render.resolution_x, s.render.resolution_y = w, h
    f = s.render.image_settings
    f.file_format, f.quality = fmt, 82
    s.render.filepath = path
    bpy.ops.render.render(write_still=True)


def calm_glass(px, steps=18):
    """WebP stores alpha without loss, so grain in the glass is most of the
    file. Average it inside the glass only, then keep `steps` levels."""
    a = px[..., 3]
    near = np.stack([np.roll(a, (y, x), (0, 1)) for y in (-2, -1, 0, 1, 2) for x in (-2, -1, 0, 1, 2)])
    glass = (near.min(0) > .03) & (near.max(0) < .9) & (near.max(0) - near.min(0) < .2)
    a = np.where(glass, near.mean(0), a)
    px[..., 3] = np.where(glass, np.round(a * steps) / steps, np.round(a * 16) / 16)
    return px


def strip(cam, root, path, radius, size=192):
    """Nine views from -12 to 12 degrees side by side; the lamp stays put."""
    s, tmp, views = bpy.context.scene, tempfile.mkdtemp(), []
    s.cycles.samples = 256
    streak = next(o for o in root.children if o.name.endswith("shine"))
    for i in range(9):
        a = math.radians(-12 + 3 * i)
        root.rotation_euler.z, streak.rotation_euler.z = a, -a
        one = os.path.join(tmp, "%d.png" % i)
        picture(cam, one, 0, 2 * radius / .82, size, size)
        im = bpy.data.images.load(one)
        px = np.empty(size * size * 4, "f")
        im.pixels.foreach_get(px)
        views.append(px.reshape(size, size, 4))
        bpy.data.images.remove(im)
    root.rotation_euler.z = streak.rotation_euler.z = 0
    im = bpy.data.images.new("strip", size * 9, size, alpha=True)
    im.pixels.foreach_set(calm_glass(np.concatenate(views, axis=1)).ravel())
    im.file_format = "WEBP"
    for quality in range(74, 30, -4):
        im.save(filepath=path, quality=quality)
        if os.path.getsize(path) <= LIMIT:
            break
    shutil.rmtree(tmp)
    print("GLB strip", path, os.path.getsize(path), "bytes")


def materials():
    return {
        "graphite": material("graphite", "#2c3036", .5, coat=.2),
        "titanium": material("titanium", "#c9c2b6", .3, metal=.85),
        "ivory": material("ivory", "#f3ecdd", .42, coat=.3),
        "glow": material("glow", GLOW, .4, glow=.4),
        "glass": material("glass", "#8fa9b8", .12, alpha=.14),
        "shine": material("shine", "#fff6e4", .5, alpha=.72, glow=.6),
    }


def painted_glass(m):
    """Pictures only: clear in the middle, tinted in a thin band at the edge."""
    t = m.node_tree
    t.nodes.clear()
    N, L = t.nodes.new, t.links.new
    out, mix, clear = N("ShaderNodeOutputMaterial"), N("ShaderNodeMixShader"), N("ShaderNodeBsdfTransparent")
    edge, body, curve, add = N("ShaderNodeLayerWeight"), N("ShaderNodeEmission"), N("ShaderNodeMath"), N("ShaderNodeMapRange")
    edge.inputs[0].default_value = .5
    curve.operation = "POWER"
    curve.inputs[1].default_value = 3.2
    body.inputs["Color"].default_value = rgb("#8fb0c2")
    add.inputs["To Min"].default_value, add.inputs["To Max"].default_value = .05, .85
    L(edge.outputs["Facing"], curve.inputs[0])
    L(curve.outputs[0], add.inputs["Value"])
    L(add.outputs[0], mix.inputs[0])
    L(clear.outputs[0], mix.inputs[1])
    L(body.outputs[0], mix.inputs[2])
    L(mix.outputs[0], out.inputs["Surface"])


def painted_glow(m):
    """Pictures only: a pale core, deep amber edges, and real light on the
    neighbours. The camera sees a calm block, the room gets a lamp."""
    t = m.node_tree
    N, L = t.nodes.new, t.links.new
    b = next(n for n in t.nodes if n.type == "BSDF_PRINCIPLED")
    edge, ramp = N("ShaderNodeLayerWeight"), N("ShaderNodeValToRGB")
    path, power = N("ShaderNodeLightPath"), N("ShaderNodeMapRange")
    edge.inputs[0].default_value = .45
    e = ramp.color_ramp.elements
    e[0].position, e[0].color = .0, rgb(PALE)
    e[1].position, e[1].color = .85, rgb(DEEP)
    b.inputs["Base Color"].default_value = rgb(GLOW)
    power.inputs["To Min"].default_value, power.inputs["To Max"].default_value = 3.6, .27
    L(edge.outputs["Facing"], ramp.inputs[0])
    L(ramp.outputs[0], b.inputs["Emission Color"])
    L(path.outputs["Is Camera Ray"], power.inputs["Value"])
    L(power.outputs[0], b.inputs["Emission Strength"])


def main():
    os.makedirs(OUT, exist_ok=True)
    s = bpy.context.scene
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o)
    mats = materials()
    if STRIPS:
        painted_glass(mats["glass"])
        painted_glow(mats["glow"])
        cam = stage()
        for key in SIZES:
            r = orb(key, True, mats)
            strip(cam, r, os.path.join(OUT, "orb-%s.webp" % key), SIZES[key][0], 112)
            for o in [*r.children, r]:
                bpy.data.objects.remove(o)
        return
    # live models: low, every orb round its own middle
    for key in SIZES:
        r = orb(key, False, mats)
        print("LIVE", key, tris(r), "triangles")
        r.select_set(True)
    def export(name, roots):
        bpy.ops.object.select_all(action="DESELECT")
        for r in roots:
            for o in [r, *r.children]:
                o.select_set(True)
        bpy.ops.export_scene.gltf(filepath=os.path.join(OUT, name + ".glb"), export_format="GLB",
                                  use_selection=True, export_texcoords=False, export_animations=False,
                                  export_cameras=False, export_lights=False, export_yup=True)
        print("GLB", name, os.path.getsize(os.path.join(OUT, name + ".glb")), "bytes")
    roots = [bpy.data.objects["orb-" + k] for k in SIZES]
    export("orbs", roots)
    for r in roots:
        export(r.name, [r])
    for r in roots:
        for o in [*r.children, r]:
            bpy.data.objects.remove(o)
    # the picture: same shapes, finer
    painted_glass(mats["glass"])
    painted_glow(mats["glow"])
    cam = stage()
    place = {"small": -1.72, "medium": -.24, "large": 1.68}
    fine = {}
    for key, (R, *_r) in SIZES.items():
        fine[key] = orb(key, True, mats)
        fine[key].location = (place[key], 0, R - 1)
    k = .5 if DRAFT else 1
    s.render.resolution_percentage = int(100 * k)
    picture(cam, os.path.join(OUT, "orbs.png"), .23, 5.45, 1600, 800)
    bpy.context.preferences.filepaths.save_version = 0
    bpy.ops.wm.save_as_mainfile(filepath=os.path.join(OUT, "orbs.blend"), compress=True)
    if DRAFT:
        return
    # one picture for each size, orb at 82 % of the frame
    for key, r in fine.items():
        for other in fine.values():
            for o in other.children:
                o.hide_render = other is not r
        r.location = (0, 0, 0)
        picture(cam, os.path.join(OUT, "orb-%s.png" % key), 0, 2 * SIZES[key][0] / .82, 640, 640)
        strip(cam, r, os.path.join(OUT, "orb-%s-turn.webp" % key), SIZES[key][0])
        s.cycles.samples = 192


main()
