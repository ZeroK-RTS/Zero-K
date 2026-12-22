#!/usr/bin/env python3
"""
Deterministic orthographic radar-icon generator for Zero-K's 4 playable commanders.

Reads Zero-K's existing 3D models directly from Objects3d/:
  - Strike Commander   (Objects3d/strikecom.dae)    -> icons/commstrike.png
  - Recon Commander    (Objects3d/commrecon.s3o)    -> icons/commrecon.png
  - Guardian Commander (Objects3d/benzcom1.s3o)     -> icons/commassault.png
  - Engineer Commander (Objects3d/commsupport.s3o)  -> icons/commsupport.png

Pure Python 3 standard library (no external dependencies; works on Linux/macOS/Windows).
Usage:
  python3 tools/generate_commander_icons.py
  python3 tools/generate_commander_icons.py --mode height_matched --size 128
  python3 tools/generate_commander_icons.py --mode width_matched  --size 128
  python3 tools/generate_commander_icons.py --mode default        --size 128
"""

import argparse
import math
import pathlib
import struct
import xml.etree.ElementTree as ET
import zlib

# Non-structural muzzle/exhaust/marker pieces hidden by default in scripts/dyn*.lua
HIDDEN_PIECES = {
    "flare", "jx1", "jx2", "grenade", "rcannon_flare", "lnanoflare",
    "ac1", "ac2", "muzzle", "undermuzzle", "rightmuzzle", "nano",
    "eye", "antennatip", "shield",
}

COMMANDERS = [
    ("commstrike",  "Objects3d/strikecom.dae",   "dae"),
    ("commrecon",   "Objects3d/commrecon.s3o",   "s3o"),
    ("commassault", "Objects3d/benzcom1.s3o",    "s3o"),
    ("commsupport", "Objects3d/commsupport.s3o", "s3o"),
]


# ---------------------------------------------------------------------------
# 3D Model Parsers (.s3o and .dae) -> list of ((x0,y0,z0), (x1,y1,z1), (x2,y2,z2))
# Unified coordinate system: Y-up, +Z facing camera
# ---------------------------------------------------------------------------

def parse_s3o(path: pathlib.Path):
    data = path.read_bytes()
    root_off = struct.unpack_from("<I", data, 12 + 4 * 6)[0]

    def read_cstr(off: int) -> str:
        if off == 0:
            return ""
        return data[off:data.index(b"\x00", off)].decode("ascii", errors="replace")

    tris = []

    def walk(off: int, px: float = 0.0, py: float = 0.0, pz: float = 0.0):
        (
            name_off, num_ch, ch_off, num_v, v_off, _v_type,
            prim_type, idx_cnt, idx_off, _col_off, ox, oy, oz,
        ) = struct.unpack_from("<IIIIIIIIIIfff", data, off)
        name = read_cstr(name_off)
        wx, wy, wz = px + ox, py + oy, pz + oz

        if name.lower() not in HIDDEN_PIECES and num_v > 0 and idx_cnt > 0:
            verts = []
            for i in range(num_v):
                vx, vy, vz = struct.unpack_from("<fff", data, v_off + i * 32)
                verts.append((vx + wx, vy + wy, vz + wz))

            idxs = struct.unpack_from(f"<{idx_cnt}I", data, idx_off)
            if prim_type == 0:  # S3O_PRIMTYPE_TRIANGLES
                for i in range(0, idx_cnt - 2, 3):
                    a, b, c = idxs[i], idxs[i + 1], idxs[i + 2]
                    if a < num_v and b < num_v and c < num_v:
                        tris.append((verts[a], verts[b], verts[c]))
            elif prim_type == 2:  # S3O_PRIMTYPE_QUADS
                for i in range(0, idx_cnt - 3, 4):
                    a, b, c, d = idxs[i], idxs[i + 1], idxs[i + 2], idxs[i + 3]
                    if max(a, b, c, d) < num_v:
                        tris.append((verts[a], verts[b], verts[c]))
                        tris.append((verts[a], verts[c], verts[d]))
            elif prim_type == 1:  # S3O_PRIMTYPE_TRIANGLE_STRIP
                strip = []
                for idx in idxs:
                    if idx == 0xFFFFFFFF:
                        strip = []
                        continue
                    strip.append(idx)
                    if len(strip) >= 3:
                        a, b, c = strip[-3], strip[-2], strip[-1]
                        if len(strip) % 2 == 0:
                            b, c = c, b
                        if max(a, b, c) < num_v:
                            tris.append((verts[a], verts[b], verts[c]))

        for i in range(num_ch):
            child_off = struct.unpack_from("<I", data, ch_off + i * 4)[0]
            walk(child_off, wx, wy, wz)

    walk(root_off)
    return tris


def _mat4_mul(a, b):
    return [
        a[r * 4] * b[c] + a[r * 4 + 1] * b[4 + c] + a[r * 4 + 2] * b[8 + c] + a[r * 4 + 3] * b[12 + c]
        for r in range(4) for c in range(4)
    ]


def _mat4_pt(m, p):
    x, y, z = p
    return (
        m[0] * x + m[1] * y + m[2] * z + m[3],
        m[4] * x + m[5] * y + m[6] * z + m[7],
        m[8] * x + m[9] * y + m[10] * z + m[11],
    )


def parse_dae(path: pathlib.Path):
    tree = ET.parse(path)
    root = tree.getroot()
    ns = {"c": "http://www.collada.org/2005/11/COLLADASchema"}

    geom_tris = {}
    for geom in root.findall(".//c:library_geometries/c:geometry", ns):
        gid = geom.attrib["id"]
        mesh = geom.find("c:mesh", ns)
        if mesh is None:
            continue
        sources = {}
        for src in mesh.findall("c:source", ns):
            fa = src.find("c:float_array", ns)
            if fa is not None and fa.text:
                sources[src.attrib["id"]] = [float(x) for x in fa.text.split()]

        vert_map = {}
        verts_el = mesh.find("c:vertices", ns)
        if verts_el is not None:
            for inp in verts_el.findall("c:input", ns):
                if inp.attrib.get("semantic") == "POSITION":
                    vert_map[verts_el.attrib["id"]] = inp.attrib["source"].lstrip("#")

        gtris = []
        for tri_el in mesh.findall("c:triangles", ns):
            inputs = tri_el.findall("c:input", ns)
            stride = max(int(inp.attrib["offset"]) for inp in inputs) + 1
            pos_off = None
            pos_arr = None
            for inp in inputs:
                if inp.attrib["semantic"] == "VERTEX":
                    pos_off = int(inp.attrib["offset"])
                    ref = inp.attrib["source"].lstrip("#")
                    pos_arr = sources.get(vert_map.get(ref, ref))
            p_el = tri_el.find("c:p", ns)
            if p_el is None or not p_el.text or pos_arr is None or pos_off is None:
                continue
            pvals = [int(x) for x in p_el.text.split()]
            nverts = len(pvals) // stride
            for i in range(0, nverts - 2, 3):
                pts = []
                for k in range(3):
                    pi = pvals[(i + k) * stride + pos_off] * 3
                    pts.append((pos_arr[pi], pos_arr[pi + 1], pos_arr[pi + 2]))
                gtris.append((pts[0], pts[1], pts[2]))
        geom_tris[gid] = gtris

    tris = []
    ident = [1.0, 0.0, 0.0, 0.0,
             0.0, 1.0, 0.0, 0.0,
             0.0, 0.0, 1.0, 0.0,
             0.0, 0.0, 0.0, 1.0]

    def walk(node, parent_m):
        name = node.attrib.get("name", node.attrib.get("id", ""))
        m_el = node.find("c:matrix", ns)
        local_m = [float(x) for x in m_el.text.split()] if (m_el is not None and m_el.text) else ident
        m = _mat4_mul(parent_m, local_m)
        if name.lower() not in HIDDEN_PIECES:
            for ig in node.findall("c:instance_geometry", ns):
                gid = ig.attrib["url"].lstrip("#")
                for p0, p1, p2 in geom_tris.get(gid, ()):
                    # Convert COLLADA Z-up to Spring Y-up
                    q0 = _mat4_pt(m, p0)
                    q1 = _mat4_pt(m, p1)
                    q2 = _mat4_pt(m, p2)
                    tris.append(((q0[0], q0[2], q0[1]), (q1[0], q1[2], q1[1]), (q2[0], q2[2], q2[1])))
        for ch in node.findall("c:node", ns):
            walk(ch, m)

    for top in root.findall(".//c:library_visual_scenes/c:visual_scene/c:node", ns):
        walk(top, ident)
    return tris


# ---------------------------------------------------------------------------
# Exact Felzenszwalb 2D Euclidean Distance Transform
# ---------------------------------------------------------------------------

def _edt_1d(f, n: int):
    inf = 1e18
    v = [0] * n
    z = [0.0] * (n + 1)
    d = [0.0] * n
    k = 0
    v[0] = 0
    z[0] = -inf
    z[1] = inf
    for q in range(1, n):
        fq = f[q] + q * q
        while True:
            r = v[k]
            s = (fq - (f[r] + r * r)) / (2.0 * (q - r))
            if s > z[k]:
                break
            k -= 1
        k += 1
        v[k] = q
        z[k] = s
        z[k + 1] = inf
    k = 0
    for q in range(n):
        while z[k + 1] < q:
            k += 1
        r = v[k]
        diff = q - r
        d[q] = diff * diff + f[r]
    return d


def compute_edt(mask, s: int):
    inf = 1e18
    dt = [0.0 if m else inf for m in mask]
    for x in range(s):
        col = [dt[y * s + x] for y in range(s)]
        res = _edt_1d(col, s)
        for y in range(s):
            dt[y * s + x] = res[y]
    for y in range(s):
        base = y * s
        res = _edt_1d(dt[base:base + s], s)
        dt[base:base + s] = [math.sqrt(v) for v in res]
    return dt


# ---------------------------------------------------------------------------
# Stdlib RGBA PNG Writer
# ---------------------------------------------------------------------------

def write_png_rgba(path: pathlib.Path, width: int, height: int, rgba_bytes: bytes):
    def chunk(tag: bytes, payload: bytes) -> bytes:
        crc = zlib.crc32(tag + payload) & 0xFFFFFFFF
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", crc)

    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)  # filter type 0 (None)
        raw.extend(rgba_bytes[y * stride:(y + 1) * stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=9)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")
    path.write_bytes(png)


# ---------------------------------------------------------------------------
# Orthographic Supersampled Z-Buffer Rasterizer -> Crisp BAR-Style RGBA PNG
# ---------------------------------------------------------------------------

def render_icon(tris, out_path: pathlib.Path, size: int = 128, mode: str = "height_matched"):
    ss = 4 if size <= 128 else 2
    s = size * ss  # 512x512 internal render for 128x128 (4x4 = 16-sample AA)
    scale_ref = s / 512.0

    xs = [p[0] for t in tris for p in t]
    ys = [p[1] for t in tris for p in t]
    min_x, max_x = min(xs), max(xs)
    min_y, max_y = min(ys), max(ys)
    span_x = max(1e-3, max_x - min_x)
    span_y = max(1e-3, max_y - min_y)
    cx = (min_x + max_x) * 0.5
    cy = (min_y + max_y) * 0.5

    outline_r = 18.0 * scale_ref    # 4.5 px crisp outline at 128x128
    fill_expand = 2.0 * scale_ref   # +0.5 px at 128x128 prevents thin cables breaking up

    if mode == "default":
        target_h = s * 0.82 - fill_expand * 2.0
        scale_x = scale_y = target_h / max(span_x, span_y)
    elif mode == "height_matched":
        # Natural 1:1 3D aspect ratio scaled to match legacy armcommander's 100% outer height
        target_h = s - (outline_r + fill_expand + 1.0 * scale_ref) * 2.0
        scale_x = scale_y = target_h / span_y
    elif mode == "width_matched":
        # Matched to legacy armcommander's 84.4% fill width and ~91% fill height
        target_w = s * 0.844 - fill_expand * 2.0
        target_h = s * 0.910 - fill_expand * 2.0
        scale_x = target_w / span_x
        scale_y = target_h / span_y
    else:
        raise ValueError(f"Unknown mode: {mode}")

    zbuf = [-1e18] * (s * s)
    mask = bytearray(s * s)
    half_s = s * 0.5

    # Rasterize all 3D triangles orthographically (front view, +Z towards camera)
    for p0, p1, p2 in tris:
        sx0 = half_s - (p0[0] - cx) * scale_x
        sy0 = half_s - (p0[1] - cy) * scale_y
        sx1 = half_s - (p1[0] - cx) * scale_x
        sy1 = half_s - (p1[1] - cy) * scale_y
        sx2 = half_s - (p2[0] - cx) * scale_x
        sy2 = half_s - (p2[1] - cy) * scale_y

        denom = (sy1 - sy2) * (sx0 - sx2) + (sx2 - sx1) * (sy0 - sy2)
        if abs(denom) < 1e-6:
            continue
        inv_d = 1.0 / denom

        bx0 = max(0, int(math.floor(min(sx0, sx1, sx2))))
        bx1 = min(s - 1, int(math.ceil(max(sx0, sx1, sx2))))
        by0 = max(0, int(math.floor(min(sy0, sy1, sy2))))
        by1 = min(s - 1, int(math.ceil(max(sy0, sy1, sy2))))

        dy12 = (sy1 - sy2) * inv_d
        dx21 = (sx2 - sx1) * inv_d
        dy20 = (sy2 - sy0) * inv_d
        dx02 = (sx0 - sx2) * inv_d
        z0, z1, z2 = p0[2], p1[2], p2[2]

        for py in range(by0, by1 + 1):
            fy = py + 0.5 - sy2
            w0_base = dx21 * fy
            w1_base = dx02 * fy
            row_off = py * s
            for px in range(bx0, bx1 + 1):
                fx = px + 0.5 - sx2
                w0 = dy12 * fx + w0_base
                if w0 < -1e-4:
                    continue
                w1 = dy20 * fx + w1_base
                if w1 < -1e-4 or (w0 + w1) > 1.0001:
                    continue
                z = w0 * z0 + w1 * z1 + (1.0 - w0 - w1) * z2
                idx = row_off + px
                if z > zbuf[idx]:
                    zbuf[idx] = z
                    mask[idx] = 1

    dt = compute_edt(mask, s)

    # Subtle downward overhang occlusion inside the white silhouette
    occ_max_dy = max(2, int(round(18 * scale_ref)))
    occ_min_dy = max(1, int(round(2 * scale_ref)))
    occ_span = float(max(1, occ_max_dy - occ_min_dy + 1))

    rgba_hi = [0.0] * (s * s * 4)
    outline_col = 24.0 / 255.0
    outer_edge = fill_expand + outline_r
    aa_w = 2.0 * scale_ref

    for y in range(s):
        row_off = y * s
        for x in range(s):
            idx = row_off + x
            if mask[idx]:
                zc = zbuf[idx]
                occ = 0.0
                for dy in range(occ_min_dy, occ_max_dy + 1):
                    ny = y - dy
                    if ny < 0:
                        break
                    nidx = ny * s + x
                    if mask[nidx] and zbuf[nidx] > zc + 1.8:
                        w = 1.0 - (dy - occ_min_dy) / occ_span
                        if w > occ:
                            occ = w

                max_dz = 0.0
                if x > 0 and mask[idx - 1]:
                    d = abs(zc - zbuf[idx - 1])
                    if d > max_dz:
                        max_dz = d
                if x < s - 1 and mask[idx + 1]:
                    d = abs(zc - zbuf[idx + 1])
                    if d > max_dz:
                        max_dz = d
                if y > 0 and mask[idx - s]:
                    d = abs(zc - zbuf[idx - s])
                    if d > max_dz:
                        max_dz = d
                if y < s - 1 and mask[idx + s]:
                    d = abs(zc - zbuf[idx + s])
                    if d > max_dz:
                        max_dz = d

                crease = max(0.0, min(1.0, (max_dz - 3.5) / 5.5))
                bv = max(0.76, min(1.0, 1.0 - 0.22 * occ - 0.14 * crease))
                o4 = idx * 4
                rgba_hi[o4] = bv
                rgba_hi[o4 + 1] = bv
                rgba_hi[o4 + 2] = bv
                rgba_hi[o4 + 3] = 1.0
            else:
                d = dt[idx]
                if d <= outer_edge + aa_w:
                    fill_blend = max(0.0, min(1.0, (fill_expand + aa_w * 0.5 - d) / aa_w))
                    out_alpha = max(0.0, min(1.0, (outer_edge + aa_w * 0.5 - d) / aa_w))
                    if out_alpha > 0.0:
                        v = outline_col + (1.0 - outline_col) * fill_blend
                        o4 = idx * 4
                        rgba_hi[o4] = v
                        rgba_hi[o4 + 1] = v
                        rgba_hi[o4 + 2] = v
                        rgba_hi[o4 + 3] = out_alpha

    # Premultiplied area downsample ss x ss -> size x size
    out = bytearray(size * size * 4)
    inv_n = 1.0 / (ss * ss)
    for y in range(size):
        for x in range(size):
            r = g = b = a = 0.0
            for dy in range(ss):
                row_base = (y * ss + dy) * s
                for dx in range(ss):
                    o4 = (row_base + x * ss + dx) * 4
                    pa = rgba_hi[o4 + 3]
                    if pa > 0.0:
                        r += rgba_hi[o4] * pa
                        g += rgba_hi[o4 + 1] * pa
                        b += rgba_hi[o4 + 2] * pa
                        a += pa
            a *= inv_n
            if a > 1e-4:
                oi = (y * size + x) * 4
                out[oi] = max(0, min(255, int(round((r * inv_n) / a * 255.0))))
                out[oi + 1] = max(0, min(255, int(round((g * inv_n) / a * 255.0))))
                out[oi + 2] = max(0, min(255, int(round((b * inv_n) / a * 255.0))))
                out[oi + 3] = max(0, min(255, int(round(a * 255.0))))

    write_png_rgba(out_path, size, size, bytes(out))


def main():
    repo_root = pathlib.Path(__file__).resolve().parent.parent
    parser = argparse.ArgumentParser(description="Generate Zero-K per-chassis commander radar icons from 3D models.")
    parser.add_argument(
        "--mode",
        choices=("height_matched", "width_matched", "default"),
        default="height_matched",
        help="Framing mode inside the icon canvas (default: height_matched).",
    )
    parser.add_argument("--size", type=int, default=128, help="Output PNG size in pixels (default: 128).")
    parser.add_argument(
        "--out-dir",
        type=pathlib.Path,
        default=repo_root / "icons",
        help="Output directory (default: icons/).",
    )
    args = parser.parse_args()
    args.out_dir.mkdir(parents=True, exist_ok=True)

    for stem, rel_model, kind in COMMANDERS:
        model_path = repo_root / rel_model
        tris = parse_dae(model_path) if kind == "dae" else parse_s3o(model_path)
        out_path = args.out_dir / f"{stem}.png"
        render_icon(tris, out_path, size=args.size, mode=args.mode)
        print(f"Generated {out_path.relative_to(repo_root)} ({args.size}x{args.size}, {args.mode}, {len(tris)} tris)")


if __name__ == "__main__":
    main()
