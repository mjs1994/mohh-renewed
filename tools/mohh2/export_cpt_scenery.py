#!/usr/bin/env python3
"""Export authentic MOH Heroes 2 visual scenery from CPT files to glTF/GLB 2.0.

Decodes the PSP GE display list and embedded ELF geometry packets, transforms
vertices using authentic bone and world matrices, unpacks UVs with authentic
tile and EAGL TAR transforms, maps materials to authentic decoded SHPM textures,
and outputs standard textured scenery.glb for Godot 3.5.3 GLES2.
"""

from pathlib import Path
import argparse
import collections
import json
import math
import re
import struct
import sys


def f24(v):
    return struct.unpack("<f", struct.pack("<I", v << 8))[0]


def transform(p, m):
    """Apply 4x3 row-major affine transformation to 3D point."""
    return [
        p[0] * m[0] + p[1] * m[3] + p[2] * m[6] + m[9],
        p[0] * m[1] + p[1] * m[4] + p[2] * m[7] + m[10],
        p[0] * m[2] + p[1] * m[5] + p[2] * m[8] + m[11],
    ]


def attributes(vtype):
    definitions = [
        ('weights', (vtype >> 9) & 3, ((vtype >> 14) & 7) + 1),
        ('uv', vtype & 3, 2),
        ('color', (vtype >> 2) & 7, 1),
        ('normal', (vtype >> 5) & 3, 3),
        ('position', (vtype >> 7) & 3, 3)
    ]
    offset, alignment, result = 0, 1, {}
    for name, kind, count in definitions:
        if not kind:
            continue
        if name == 'color':
            size = 4 if kind == 7 else 2
            fmt = 'I' if kind == 7 else 'H'
        else:
            size = (0, 1, 2, 4)[kind]
            fmt = ('', 'B', 'H', 'f')[kind] if name in ('weights', 'uv') else ('', 'b', 'h', 'f')[kind]
        offset = (offset + size - 1) // size * size
        result[name] = (offset, fmt, count, kind)
        offset += size * count
        alignment = max(alignment, size)
    return result, (offset + alignment - 1) // alignment * alignment


def parse_rtc(rtc_path):
    """Parse EAGL TAR texture tags and UV transforms from RTC file."""
    if not rtc_path.exists():
        return []
    rtc_data = rtc_path.read_bytes()
    tars = [t.decode('latin1', errors='replace') for t in re.findall(rb'__EAGL::TAR:::RUNTIME_ALLOC::([^\x00]+)', rtc_data)]
    
    materials = []
    for tar in tars:
        tag_match = re.search(r'1=([A-Za-z0-9_~]{4})', tar)
        tag = tag_match.group(1) if tag_match else 'default'
        clean_tag = re.sub(r'[^A-Za-z0-9_~-]', '_', tag)
        
        u_off_m = re.search(r'10=([-0-9.]+)', tar)
        v_off_m = re.search(r'11=([-0-9.]+)', tar)
        u_scale_m = re.search(r'12=([-0-9.]+)', tar)
        v_scale_m = re.search(r'13=([-0-9.]+)', tar)
        
        u_off = float(u_off_m.group(1)) if u_off_m else -32.0
        v_off = float(v_off_m.group(1)) if v_off_m else -32.0
        u_scale = float(u_scale_m.group(1)) if u_scale_m else 64.0
        v_scale = float(v_scale_m.group(1)) if v_scale_m else 64.0
        
        materials.append({
            "tag": clean_tag,
            "u_off": u_off,
            "v_off": v_off,
            "u_scale": u_scale,
            "v_scale": v_scale
        })
    return materials


def geometry_packet(data, start):
    """Validate a bounded GE program before interpreting bytes as commands."""
    if start < 12 or start + 4 > len(data):
        return None
    stride, vtype, size = struct.unpack_from('<3I', data, start - 12)
    if not 4 <= stride <= 64 or not 4 <= size <= 65536 or size % 4 or start + size > len(data):
        return None
    try:
        attrs, expected_stride = attributes(vtype)
    except (ValueError, IndexError):
        return None
    if stride != expected_stride or 'position' not in attrs or vtype & 0x1800:
        return None
    if struct.unpack_from('<I', data, start + size - 4)[0] != 0x0b000000:
        return None
    for offset in range(start, min(start + 16, start + size), 4):
        if struct.unpack_from('<I', data, offset)[0] == (0x12000000 | vtype):
            return offset, start + size
    return None


def decode_cpt(cpt_path, known_tags=None, tbp_map=None):
    """Decode a CPT scenery file into world-transformed textured draws."""
    b = cpt_path.read_bytes()
    if len(b) < 0x200:
        return []
        
    elf_offsets = [m.start() for m in re.finditer(b'\x7fELF', b)]
    if not elf_offsets:
        return []

    # 1. Parse material descriptors (.rtc if prop, or embedded strings in ELFs)
    rtc_path = cpt_path.with_suffix('.rtc')
    tars = parse_rtc(rtc_path)
    
    elf_tags = []
    for i in range(len(elf_offsets)):
        e1 = elf_offsets[i]
        e2 = elf_offsets[i+1] if i+1 < len(elf_offsets) else len(b)
        tags = []
        for sm in re.finditer(rb'([A-Za-z0-9_~]{4})\x00', b[e1:e2]):
            t = sm.group(1).decode('ascii', errors='ignore')
            if known_tags is not None:
                if t in known_tags and t not in tags:
                    tags.append(t)
            else:
                if any(c.isupper() for c in t) and t != 'ure1' and t not in tags:
                    tags.append(t)
        elf_tags.append(tags)

    # 2. Collect display list streams across all models in CPT header
    n_models = struct.unpack_from('<I', b, 0x94)[0] if len(b) > 0x98 else 1
    model_headers = []
    for mi in range(n_models):
        h = struct.unpack_from('<I', b, 0x98 + mi * 8)[0] if len(b) > 0x98 + mi * 8 else (0x100 if mi == 0 else 0)
        if h > 0 and h + 0x80 < len(b):
            model_headers.append(h)
    if not model_headers:
        model_headers = [0x100]

    # 3. Disassemble primary display list (Stream 1) for each model
    calls = []
    for h in model_headers:
        s1_len = struct.unpack_from('<I', b, h + 8)[0] if h + 12 <= len(b) else 0
        dl_start = h + 0x80
        end_dl = dl_start + s1_len if s1_len > 0 else (elf_offsets[0] if elf_offsets else len(b))

        p = dl_start
        bone = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0]
        world = [1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0]
        bone_idx = 0
        world_idx = 0
        tbp = 0
        # Some model streams inherit UV state from a preceding stream. Retain
        # the existing EAGL default unless explicit GE state overrides it.
        uv_transform = [64.0, 64.0, -32.0, -32.0]
        state = {}

        while p < end_dl:
            w = struct.unpack_from('<I', b, p)[0]
            cmd = w >> 24
            val = w & 0xFFFFFF
            if cmd == 0x0B:
                break
            if cmd in (0x21, 0x22, 0x27, 0xC5, 0xC6, 0xC9, 0xDB, 0xDF, 0xE0, 0xE1, 0xE7):
                state[hex(cmd)] = val
            if cmd == 0x2A:
                bone_idx = val
            elif cmd == 0x2B:
                if bone_idx < 12:
                    bone[bone_idx] = f24(val)
                    bone_idx += 1
            elif cmd == 0x3A:
                world_idx = val
            elif cmd == 0x3B:
                if world_idx < 12:
                    world[world_idx] = f24(val)
                    world_idx += 1
            elif cmd == 0xB0:
                tbp = val
            elif 0x48 <= cmd <= 0x4B:
                uv_transform[cmd - 0x48] = f24(val)
            elif cmd == 0x0A:
                # CALL operands are relative to this model header, not the
                # first header at 0x100. Multi-model CPTs otherwise read vertex
                # bytes as commands and manufacture out-of-range triangles.
                calls.append((h + val, list(bone), list(world), tbp, list(uv_transform), dict(state)))
            p += 4

    # 4. Group calls by target ELF for clean texture mapping
    calls_by_elf = collections.defaultdict(list)
    for c in calls:
        target = c[0]
        matching = [i for i, eo in enumerate(elf_offsets) if eo <= target]
        ei = matching[-1] if matching else 0
        calls_by_elf[ei].append(c)

    draws = []
    for ei, elf_calls in calls_by_elf.items():
        tbps_order = []
        for c in elf_calls:
            if c[3] not in tbps_order:
                tbps_order.append(c[3])
        tags = elf_tags[ei] if ei < len(elf_tags) else []

        for call_i, (target, c_bone, c_world, c_tbp, c_uv, c_state) in enumerate(elf_calls):
            # Resolve a bounded GE geometry packet, allowing leading commands.
            geom = None
            program_end = None
            for cand in (target,):
                packet = geometry_packet(b, cand)
                if packet:
                    geom, program_end = packet
                    break

            # 2. Sub-call within target routine (e.g. detailed props/sub-draws)
            if geom is None:
                for q in range(target, min(target + 0x60, len(b) - 4), 4):
                    if (struct.unpack_from('<I', b, q)[0] >> 24) == 0x0A:
                        # Nested calls share the owning model's relative base.
                        owner_header = max(h for h in model_headers if h <= target)
                        sub_t = owner_header + (struct.unpack_from('<I', b, q)[0] & 0xFFFFFF)
                        for cand in (sub_t,):
                            packet = geometry_packet(b, cand)
                            if packet:
                                geom, program_end = packet
                                break
                    if geom is not None:
                        break

            # 3. Forward scan for a validated packet header, never a bare VTYPE
            if geom is None:
                for q in range(target, min(target + 0x2000, len(b) - 4), 4):
                    packet = geometry_packet(b, q)
                    if packet:
                        geom, program_end = packet
                        break

            if geom is None or geom + 12 > len(b):
                continue
                
            gw = struct.unpack_from('<I', b, geom)[0]
            vtype = gw & 0xFFFFFF
            prims = []
            vbuf = None
            has_bbox = False

            for q in range(geom + 4, program_end, 4):
                qw = struct.unpack_from('<I', b, q)[0]
                qcmd = qw >> 24
                qval = qw & 0xFFFFFF
                if qcmd == 0x07:
                    has_bbox = True
                elif qcmd == 0x04:
                    prims.append((qval >> 16, qval & 0xFFFF))
                elif qcmd == 0x0B and prims:
                    vbuf = q + 4
                    break

            if not prims or not vbuf:
                continue

            try:
                attrs, stride = attributes(vtype)
            except Exception:
                continue

            if 'position' not in attrs:
                continue

            po, pfmt, pn, pkind = attrs['position']
            denom = 32768.0 if pkind == 2 else (128.0 if pkind == 1 else 1.0)
            skip = 8 if has_bbox else 0
            pkt_verts = sum(cnt for _, cnt in prims)
            if vbuf + (pkt_verts + skip) * stride > len(b):
                raise ValueError('Vertex buffer exceeds CPT: %s at %#x' % (cpt_path, geom))

            # Assign authentic texture tag directly from TBP0 register
            u_scale, v_scale, u_off, v_off = c_uv
            if tbp_map and (str(c_tbp) in tbp_map or hex(c_tbp) in tbp_map or c_tbp in tbp_map):
                tag = tbp_map.get(str(c_tbp)) or tbp_map.get(hex(c_tbp)) or tbp_map.get(c_tbp)
                binding_method = 'tbp_catalog'
            elif tars:
                binding_method = 'rtc_order_guess'
                tar = tars[call_i % len(tars)]
                tag = tar['tag']
            else:
                binding_method = 'elf_tag_order_guess' if tags else 'unresolved'
                t_idx = tbps_order.index(c_tbp) % len(tags) if tags else 0
                tag = tags[t_idx] if tags else 'default'

            packet_vertices = []
            for vi in range(skip, pkt_verts + skip):
                vo = vbuf + vi * stride
                if vo + stride > len(b):
                    break
                    
                raw_pos = struct.unpack_from(f"<{pn}{pfmt}", b, vo + po)
                nx = raw_pos[0] / denom
                ny = raw_pos[1] / denom
                nz = raw_pos[2] / denom

                # Transform by bone matrix (if weighted) and world matrix
                p_bone = transform([nx, ny, nz], c_bone) if 'weights' in attrs else [nx, ny, nz]
                p_world = transform(p_bone, c_world)

                # Godot coordinate conversion: (X, Z, -Y)
                gx = p_world[0]
                gy = p_world[2]
                gz = -p_world[1]

                # UV coordinates
                if 'uv' in attrs:
                    uo, ufmt, un, ukind = attrs['uv']
                    raw_uv = struct.unpack_from(f"<{un}{ufmt}", b, vo + uo)
                    u_norm = raw_uv[0] / (32768.0 if ukind == 2 else (128.0 if ukind == 1 else 1.0))
                    v_norm = raw_uv[1] / (32768.0 if ukind == 2 else (128.0 if ukind == 1 else 1.0))
                    gu = u_norm * u_scale + u_off
                    gv = v_norm * v_scale + v_off
                else:
                    gu, gv = 0.0, 0.0

                # Vertex Color (RGBA)
                cr, cg, cb, ca = 1.0, 1.0, 1.0, 1.0
                if 'color' in attrs:
                    co, cfmt, cn, ckind = attrs['color']
                    raw_c = struct.unpack_from(f"<{cn}{cfmt}", b, vo + co)[0]
                    if ckind == 7:
                        cr = (raw_c & 0xFF) / 255.0
                        cg = ((raw_c >> 8) & 0xFF) / 255.0
                        cb = ((raw_c >> 16) & 0xFF) / 255.0
                        ca = ((raw_c >> 24) & 0xFF) / 255.0
                    elif ckind == 5:
                        cr = (raw_c & 0x1F) / 31.0
                        cg = ((raw_c >> 5) & 0x1F) / 31.0
                        cb = ((raw_c >> 10) & 0x1F) / 31.0
                        ca = 1.0 if (raw_c >> 15) else 0.0
                    elif ckind == 6:
                        cr, cg, cb, ca = [(raw_c >> (4 * i) & 15) / 15.0 for i in range(4)]
                    elif ckind == 4:
                        cr, cg, cb, ca = (raw_c & 31) / 31.0, ((raw_c >> 5) & 63) / 63.0, ((raw_c >> 11) & 31) / 31.0, 1.0

                packet_vertices.append({
                    "position": [gx, gy, gz],
                    "uv": [gu, gv],
                    "color": [cr, cg, cb, ca]
                })

            faces = []
            v_cursor = 0
            for pmode, pcount in prims:
                if pmode == 4: # Triangle Strip
                    for fi in range(pcount - 2):
                        if fi % 2 == 0:
                            faces.append([v_cursor + fi, v_cursor + fi + 1, v_cursor + fi + 2])
                        else:
                            faces.append([v_cursor + fi + 1, v_cursor + fi, v_cursor + fi + 2])
                elif pmode == 3: # Triangle List
                    for fi in range(0, pcount - 2, 3):
                        faces.append([v_cursor + fi, v_cursor + fi + 1, v_cursor + fi + 2])
                v_cursor += pcount

            draws.append({
                "cpt": cpt_path.name,
                "source_target": target,
                "geometry_offset": geom,
                "tbp0": c_tbp,
                "binding_method": binding_method,
                "render_state": c_state,
                "uv_transform": [u_scale, v_scale, u_off, v_off],
                "tag": tag,
                "vertices": packet_vertices,
                "faces": faces
            })

    return draws


def write_glb(draws, texture_dir, output_path):
    from PIL import Image
    is_sewers = any(d.get('cpt', '').startswith('2_381_') for d in draws)
    manifest_file = texture_dir / "manifest.json"
    by_tag = {}
    if manifest_file.exists():
        manifest = json.loads(manifest_file.read_text(encoding="utf8"))
        for e in manifest:
            tag_name = e.get("clean_tag") or e.get("tag")
            file_name = e.get("file")
            if tag_name and file_name:
                p = texture_dir / file_name
                if p.exists():
                    by_tag[tag_name] = p
                    if "tag" in e:
                        by_tag[e["tag"]] = p

    # Fallback to other MOHH2 texture manifests
    if texture_dir and texture_dir.parent.exists():
        for other_mf in texture_dir.parent.glob("*/manifest.json"):
            if other_mf == manifest_file:
                continue
            try:
                m = json.loads(other_mf.read_text(encoding="utf8"))
                for e in m:
                    tag_name = e.get("clean_tag") or e.get("tag")
                    file_name = e.get("file")
                    if tag_name and file_name and tag_name not in by_tag:
                        p = other_mf.parent / file_name
                        if p.exists():
                            by_tag[tag_name] = p
                            if "tag" in e:
                                by_tag[e["tag"]] = p
            except Exception:
                pass
    blob = bytearray()
    views, accessors, images, textures, materials, primitives = [], [], [], [], [], []

    def store(data_bytes):
        data_bytes += b'\0' * ((-len(data_bytes)) % 4)
        offset = len(blob)
        blob.extend(data_bytes)
        views.append({"buffer": 0, "byteOffset": offset, "byteLength": len(data_bytes)})
        return len(views) - 1

    def accessor(values, fmt, comp_type, kind):
        packed = b''.join(struct.pack('<' + fmt, *v) for v in values)
        view_idx = store(packed)
        entry = {
            "bufferView": view_idx,
            "componentType": comp_type,
            "count": len(values),
            "type": kind
        }
        if kind == 'VEC3':
            entry["min"] = [min(p[i] for p in values) for i in range(3)]
            entry["max"] = [max(p[i] for p in values) for i in range(3)]
        accessors.append(entry)
        return len(accessors) - 1

    groups = collections.defaultdict(list)
    for d in draws:
        tag = d.get("tag", "default")
        state = d.get('render_state', {})
        alpha = state.get('0xdb', 0xff1006)
        cutoff = (alpha >> 8) & 255 if state.get('0x22', 1) and alpha & 255 == 6 else 0
        vertex_blend = any(0.0 < v['color'][3] < 1.0 for v in d['vertices'])
        upward, nondegenerate = 0, 0
        for face in d['faces']:
            a, b, c = [d['vertices'][i]['position'] for i in face]
            u, v = [b[i] - a[i] for i in range(3)], [c[i] - a[i] for i in range(3)]
            normal = [u[1]*v[2]-u[2]*v[1], u[2]*v[0]-u[0]*v[2], u[0]*v[1]-u[1]*v[0]]
            length = math.sqrt(sum(n*n for n in normal))
            if length > 1e-6:
                nondegenerate += 1
                upward += abs(normal[1]) / length >= 0.707
        ground = nondegenerate > 0 and upward / nondegenerate >= 0.8
        groups[(tag, cutoff, vertex_blend, ground)].append(d)

    seen_triangles = set()
    sewers_coplanar_faces = set()
    blend_layer = 0
    for (tag, cutoff, vertex_blend, ground), group in groups.items():
        texture_blend = False
        texture_cutout = False
        mat_name = f"Mat_{tag}"
        mat = {
            "name": mat_name,
            "doubleSided": True,
            "pbrMetallicRoughness": {"metallicFactor": 0.0, "roughnessFactor": 1.0},
            "extensions": {"KHR_materials_unlit": {}}
        }

        if tag and tag in by_tag and by_tag[tag].exists():
            png_bytes = by_tag[tag].read_bytes()
            img_view = store(png_bytes)
            images.append({"bufferView": img_view, "mimeType": "image/png"})
            textures.append({"source": len(images) - 1, "sampler": 0})
            mat["pbrMetallicRoughness"]["baseColorTexture"] = {"index": len(textures) - 1}
            # Only use MASK alpha mode if image actually has transparent pixels
            try:
                with Image.open(by_tag[tag]) as im:
                    rgba = im.convert('RGBA')
                    ranges = rgba.getextrema()
                    texture_cutout = ranges[3][0] < 255
                    # Black, soft-alpha masks are shadows. Partial edge alpha
                    # on coloured door/leaf textures does not make them glass.
                    texture_blend = max(ranges[i][1] for i in range(3)) <= 1 and any(cutoff < value < 255 and count for count, value in rgba.getchannel('A').getcolors(256))
                    if im.mode in ('RGBA', 'LA') or (im.mode == 'P' and 'transparency' in im.info):
                        extrema = im.getextrema()
                        if isinstance(extrema, tuple) and len(extrema) == 4 and extrema[3][0] < 250:
                            mat["alphaMode"] = "MASK"
                            mat["alphaCutoff"] = 0.5
            except Exception:
                pass

        # The source uses vertex alpha for coplanar terrain transitions as well
        # as texture alpha for leaves. OPAQUE ignored vertex alpha completely.
        if (is_sewers and tag == 'yKN7') or (vertex_blend and not texture_cutout) or texture_blend or (ground and texture_cutout):
            mat['alphaMode'] = 'BLEND'
            mat['name'] += '__GE_BLEND_' + str(cutoff) + '__LAYER_' + str(min(blend_layer, 127))
            blend_layer += 1
        else:
            mat['alphaMode'] = 'MASK'
            mat['alphaCutoff'] = (cutoff + 0.5) / 255.0
        materials.append(mat)
        mat_idx = len(materials) - 1

        all_vs, all_uvs, all_colors = [], [], []
        for d in group:
            verts = d["vertices"]
            for face in d["faces"]:
                pts = [verts[idx] for idx in face if idx < len(verts)]
                if len(pts) < 3:
                    continue
                # Sewers metal has repeated opaque faces at identical positions
                # and winding, sometimes with slightly different seam UVs. Keep
                # the first source face instead of drawing both at equal depth.
                # Collision/CDB data is not edited by this visual export.
                if is_sewers and tag == 'suAj':
                    face_key = tuple(sorted(tuple(round(x, 6) for x in pt['position']) for pt in pts))
                    if face_key in sewers_coplanar_faces:
                        continue
                    sewers_coplanar_faces.add(face_key)
                identity = (tag, cutoff, tuple(sorted(tuple(pt['position'] + pt['uv'] + pt['color']) for pt in pts)))
                if identity in seen_triangles:
                    continue
                seen_triangles.add(identity)
                # Validate coordinates and UVs are finite and within reasonable bounds
                valid = True
                for pt in pts:
                    pos = pt["position"]
                    uv = pt["uv"]
                    if not (math.isfinite(pos[0]) and math.isfinite(pos[1]) and math.isfinite(pos[2])):
                        valid = False
                        break
                    if max(abs(pos[0]), abs(pos[1]), abs(pos[2])) > 20000.0:
                        valid = False
                        break
                    if not (math.isfinite(uv[0]) and math.isfinite(uv[1])) or max(abs(uv[0]), abs(uv[1])) > 5000.0:
                        valid = False
                        break
                if not valid:
                    continue

                # Discard degenerate zero-area triangles
                p0, p1, p2 = pts[0]["position"], pts[1]["position"], pts[2]["position"]
                d1 = [p1[i] - p0[i] for i in range(3)]
                d2 = [p2[i] - p0[i] for i in range(3)]
                cross = [
                    d1[1] * d2[2] - d1[2] * d2[1],
                    d1[2] * d2[0] - d1[0] * d2[2],
                    d1[0] * d2[1] - d1[1] * d2[0]
                ]
                if sum(c * c for c in cross) < 1e-12:
                    continue
                for pt in pts:
                    all_vs.append(pt["position"])
                    all_uvs.append(pt["uv"])
                    all_colors.append(pt["color"])

        if all_vs:
            prim = {
                "attributes": {
                    "POSITION": accessor(all_vs, "3f", 5126, "VEC3"),
                    "TEXCOORD_0": accessor(all_uvs, "2f", 5126, "VEC2"),
                    "COLOR_0": accessor(all_colors, "4f", 5126, "VEC4")
                },
                "material": mat_idx,
                "mode": 4 # TRIANGLES
            }
            primitives.append(prim)

    if not primitives:
        raise ValueError("No valid primitives generated")

    doc = {
        "asset": {"version": "2.0", "generator": "MOH Heroes 2 CPT Scenery Exporter"},
        "extensionsUsed": ["KHR_materials_unlit"],
        "buffers": [{"byteLength": len(blob)}],
        "bufferViews": views,
        "accessors": accessors,
        "images": images,
        "textures": textures,
        "samplers": [{
            "magFilter": 9729, # LINEAR
            "minFilter": 9987, # LINEAR_MIPMAP_LINEAR
            "wrapS": 10497,    # REPEAT
            "wrapT": 10497     # REPEAT
        }],
        "materials": materials,
        "meshes": [{"primitives": primitives}],
        "nodes": [{"mesh": 0, "name": output_path.stem}],
        "scenes": [{"nodes": [0]}],
        "scene": 0
    }

    json_bytes = json.dumps(doc, separators=(',', ':')).encode('utf8')
    json_bytes += b' ' * ((-len(json_bytes)) % 4)
    blob += b'\0' * ((-len(blob)) % 4)

    header = struct.pack("<3I", 0x46546C67, 2, 12 + 8 + len(json_bytes) + 8 + len(blob))
    json_chunk = struct.pack("<2I", len(json_bytes), 0x4E4F534A) + json_bytes
    bin_chunk = struct.pack("<2I", len(blob), 0x004E4942) + blob

    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_bytes(header + json_chunk + bin_chunk)
    print(f"Exported {output_path} ({output_path.stat().st_size:,} bytes, {len(primitives)} surface primitives).")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cpt-dir", type=Path, help="Directory containing CPT files (e.g. assets/mohh2/maps/2_181/resources)")
    parser.add_argument("--textures", type=Path, help="Directory containing extracted PNG textures")
    parser.add_argument("--output", type=Path, help="Path to output scenery.glb")
    parser.add_argument("--level", type=str, help="Level ID (e.g. 2_181)")
    args = parser.parse_args()

    project_root = Path(__file__).resolve().parents[2]
    if args.level:
        cpt_dir = project_root / "assets" / "mohh2" / "maps" / args.level / "resources"
        textures_dir = project_root / "assets" / "mohh2" / "textures" / args.level
        output_glb = project_root / "assets" / "maps" / f"h2_{args.level}" / "scenery.glb"
    else:
        cpt_dir = args.cpt_dir
        textures_dir = args.textures
        output_glb = args.output

    if not cpt_dir or not cpt_dir.exists():
        print(f"Error: CPT directory '{cpt_dir}' does not exist.")
        sys.exit(1)

    # Collect known authentic texture tags from local and global manifests
    known_tags = set()
    if textures_dir and textures_dir.exists():
        for mf in textures_dir.parent.glob("*/manifest.json"):
            try:
                m = json.loads(mf.read_text(encoding="utf8"))
                for entry in m:
                    if entry.get("tag"):
                        known_tags.add(entry["tag"])
                    if entry.get("clean_tag"):
                        known_tags.add(entry["clean_tag"])
            except Exception:
                pass

    # Load authentic TBP-to-tag mapping
    tbp_map = {}
    tbp_catalog_file = cpt_dir.parent / "tbp_catalog.json"
    if tbp_catalog_file.exists():
        tbp_map = json.loads(tbp_catalog_file.read_text(encoding="utf8"))
    else:
        level_id = args.level or cpt_dir.parts[-2]
        str_candidate = Path(f"D:/Emulation/PSP/MOH_HEROES_2/PSP_GAME/USRDIR/data/2/{level_id}/level_a.str")
        if str_candidate.exists():
            d = str_candidate.read_bytes()
            for m in re.finditer(b"SHPM", d):
                size, count, magic = struct.unpack_from("<II4s", d, m.start() + 4)
                if count > 1 and magic == b"G359":
                    dict_start = m.start()
                    table_off = dict_start + 16
                    for i in range(count):
                        sub_tag_bytes, rel_off = struct.unpack_from("<4sI", d, table_off + i * 8)
                        sub_tag = sub_tag_bytes.decode("latin1").strip("\x00")
                        chunk = d[dict_start + rel_off : dict_start + rel_off + 4]
                        word = struct.unpack_from("<I", chunk, 0)[0]
                        image_size = word >> 8
                        tbp = rel_off + image_size + 16
                        tbp_map[str(tbp)] = sub_tag
                        tbp_map[hex(tbp)] = sub_tag

    cpt_files = sorted(cpt_dir.rglob("*.cpt"))
    print(f"Decoding {len(cpt_files)} CPT scenery file(s) from {cpt_dir} (TBP mapping entries: {len(tbp_map)})...")
    all_draws = []
    for cpt in cpt_files:
        d = decode_cpt(cpt, known_tags=known_tags, tbp_map=tbp_map)
        all_draws.extend(d)

    print(f"Decoded {len(all_draws)} total draw calls. Building textured glTF {output_glb}...")
    write_glb(all_draws, textures_dir, output_glb)


if __name__ == "__main__":
    main()
