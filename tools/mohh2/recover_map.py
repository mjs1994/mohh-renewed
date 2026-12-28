"""Recover original CDB triangles for an inspectable, collision-backed Godot level.

This intentionally does not substitute collision geometry for the missing render art.
The preview uses diagnostic colors keyed by the original collision material IDs.
"""
from pathlib import Path
import argparse
import hashlib
import json
import math
import struct
import collections
import xml.etree.ElementTree as ET


def recover(source, destination):
    data = source.read_bytes()
    version, size, nv, vo, nt, to = struct.unpack_from('<6I', data)
    if version != 18 or size != len(data) or vo != 64 or to != (vo + nv * 12 + 15)//16*16:
        raise ValueError('Unexpected CDB header/layout')
    if to + nt * 8 > len(data):
        raise ValueError('Triangle table exceeds file')
    original = list(struct.iter_unpack('<3f', data[vo:vo+nv*12]))
    if not all(math.isfinite(x) for p in original for x in p):
        raise ValueError('Non-finite vertex')
    vertices = [(x, z, -y) for x, y, z in original]
    triangles = list(struct.iter_unpack('<4H', data[to:to + nt * 8]))
    if any(max(t[:3]) >= nv for t in triangles):
        raise ValueError('Invalid vertex index')
    # Sample horizontal surfaces inside the stream manifest bounds. Pick a broad,
    # low outdoor surface with two metres of clearance; preserve all CDB geometry.
    xml=ET.parse(source.parent.parent/'comp_stream_data.xml').getroot().find('.//boundingbox').attrib
    xmin,xmax=float(xml['minx']),float(xml['maxx'])
    zmin,zmax=-float(xml['maxy']),-float(xml['miny'])
    ymin,ymax=float(xml['minz']),float(xml['maxz'])
    floor_areas=collections.defaultdict(float)
    for ia,ib,ic,_ in triangles:
        a,b,c=[vertices[i] for i in (ia,ib,ic)]
        center=[(a[i]+b[i]+c[i])/3 for i in range(3)]
        area=abs((b[0]-a[0])*(c[2]-a[2])-(b[2]-a[2])*(c[0]-a[0]))/2
        if xmin<center[0]<xmax and zmin<center[2]<zmax and ymin+1<center[1]<ymax and max(a[1],b[1],c[1])-min(a[1],b[1],c[1])<0.2:
            floor_areas[round(center[1])]+=area
    preferred=max(floor_areas,key=floor_areas.get)
    cx,cz=(xmin+xmax)/2,(zmin+zmax)/2
    candidates = []
    for x in range(math.ceil(xmin+5),math.floor(xmax-5),5):
        for z in range(math.ceil(zmin+5),math.floor(zmax-5),5):
            heights = []
            for ia, ib, ic, _ in triangles:
                a, b, c = vertices[ia], vertices[ib], vertices[ic]
                den = (b[2]-c[2])*(a[0]-c[0]) + (c[0]-b[0])*(a[2]-c[2])
                if abs(den) < 0.00001:
                    continue
                u = ((b[2]-c[2])*(x-c[0]) + (c[0]-b[0])*(z-c[2]))/den
                v = ((c[2]-a[2])*(x-c[0]) + (a[0]-c[0])*(z-c[2]))/den
                if min(u, v, 1-u-v) < -0.00001:
                    continue
                y = u*a[1] + v*b[1] + (1-u-v)*c[1]
                # Gradient bound excludes steep slopes from spawn selection.
                gradient = max(abs(a[1]-b[1]), abs(a[1]-c[1]))
                span = max(math.dist(a, b), math.dist(a, c), 0.001)
                heights.append((y, gradient/span))
            for y, slope in heights:
                if ymin+0.1 < y < ymax and slope < 0.10 and not any(y+0.15 < h < y+2.5 for h, _ in heights):
                    candidates.append((abs(y-preferred)*8 + math.hypot(x-cx, z-cz)*0.35, [x, y+1.05, z]))
    if not candidates:
        raise ValueError('No suitable spawn surface found')
    candidates.sort()
    # Reject starts that are inside or alongside a wall. Intersect triangles
    # with a head-height plane and measure clearance to the resulting segments.
    safe = []
    for score, position in candidates[:160]:
        x, center_y, z = position
        clearance = 100.0
        for ia, ib, ic, _ in triangles:
            points = [vertices[i] for i in (ia, ib, ic)]
            level = center_y + 0.45
            if not min(p[1] for p in points) < level < max(p[1] for p in points):
                continue
            cut = []
            for a, b in zip(points, points[1:]+points[:1]):
                if (a[1]-level)*(b[1]-level) < 0:
                    t = (level-a[1])/(b[1]-a[1])
                    cut.append((a[0]+t*(b[0]-a[0]),a[2]+t*(b[2]-a[2])))
            if len(cut) != 2:
                continue
            a,b = cut;dx,dz=b[0]-a[0],b[1]-a[1]
            t=max(0,min(1,((x-a[0])*dx+(z-a[1])*dz)/(dx*dx+dz*dz+1e-15)))
            clearance=min(clearance,math.hypot(x-a[0]-t*dx,z-a[1]-t*dz))
        if clearance > 2:
            safe.append((score-min(clearance,8)*1.5,position))
    if not safe:
        raise ValueError('Spawn candidates have inadequate wall clearance')
    safe.sort()
    destination.mkdir(parents=True, exist_ok=True)
    binary = bytearray(struct.pack('<4s3I', b'MHCM', 1, nv, nt))
    for p in vertices:
        binary.extend(struct.pack('<3f', *p))
    binary.extend(data[to:to+nt*8])
    (destination / 'collision.bin').write_bytes(binary)
    materials = sorted(set(t[3] for t in triangles))
    map_id=destination.name
    info = {'id': map_id, 'label': 'HOLLAND BRIDGE' if map_id=='2_285' else map_id+' / RECOVERED MAP',
            'source': source.name, 'source_sha256': hashlib.sha256(data).hexdigest(),
            'vertices': nv, 'triangles': nt, 'materials': materials,
            'axis_conversion': '(x,y,z) -> (x,z,-y)', 'spawn': safe[0][1],
            'bounds': [[min(p[i] for p in vertices) for i in range(3)], [max(p[i] for p in vertices) for i in range(3)]],
            'visual_status': 'CDB collision exported; original CPT render scenery is not decoded. Collision material colors are diagnostic only.'}
    info['spawn_yaw']=-0.65 if map_id=='1_101' else 0
    info['fall_limit']=min(p[1] for p in vertices)-15
    (destination / 'map.json').write_text(json.dumps(info, indent=2))
    print(json.dumps(info, indent=2))


if __name__ == '__main__':
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('source', type=Path)
    p.add_argument('destination', type=Path)
    args = p.parse_args()
    recover(args.source, args.destination)
