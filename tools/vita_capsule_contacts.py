"""Engine patch: a soldier's capsule against the map's triangles, solved directly.

Every collision move asks Bullet up to nine times how deep the body is in the walls around it. For each nearby triangle Bullet
built a collision algorithm and ran its general solver (GJK, then EPA when touching), so one move against a wall or in a corner cost
10 to 50 times one in the open: 47-120 ms in the v27 Vita log. A capsule is a line with a thickness, so the depth is simply the
distance from the line to the triangle minus the radius. When the line itself touches a triangle (the body is deep inside
something) the old solver still answers, because the way out is then its choice.

Compare with the old solver on a PC build: MOHH_OLD_CONTACTS=1 turns the direct test off.
Applied by tools/build_vita_enet_runtime.py."""

MARKER = 'MOHH_CAPSULE_CONTACTS'
FILE = 'modules/bullet/space_bullet.cpp'
ANCHOR = 'bool SpaceBullet::RFP_convex_world_test('

HEADER_FILE = 'thirdparty/bullet/BulletCollision/NarrowPhaseCollision/mohhCapsuleTriangle.h'
SWEEP_FILE = 'thirdparty/bullet/BulletCollision/NarrowPhaseCollision/btRaycastCallback.cpp'

HEADER = '''// MOHH_CAPSULE_CONTACTS
#ifndef MOHH_CAPSULE_TRIANGLE_H
#define MOHH_CAPSULE_TRIANGLE_H

#include "LinearMath/btVector3.h"

// Nearest points of a capsule's line (a to b) and triangles. best_sq starts at the square of the farthest distance of interest.
struct MohhCapsuleLine {
	btVector3 a, b, ab;
	btScalar ab_sq, best_sq;
	btVector3 on_line, on_triangle;
	bool hit;

	void set_line(const btVector3 &p_a, const btVector3 &p_b) {
		a = p_a;
		b = p_b;
		ab = p_b - p_a;
		ab_sq = ab.length2();
	}

	void start(btScalar p_reach) {
		best_sq = p_reach * p_reach;
		hit = false;
	}

	SIMD_FORCE_INLINE void consider(const btVector3 &p_line, const btVector3 &p_triangle) {
		const btScalar d = (p_line - p_triangle).length2();
		if (d < best_sq) {
			best_sq = d;
			on_line = p_line;
			on_triangle = p_triangle;
			hit = true;
		}
	}

	// Nearest points of the line and one edge of the triangle.
	SIMD_FORCE_INLINE void edge(const btVector3 &p, const btVector3 &q) {
		const btVector3 d = q - p, r = a - p;
		const btScalar e = d.length2(), f = d.dot(r), c = ab.dot(r), m = ab.dot(d);
		if (e < btScalar(1e-12)) {
			return; // no length: the end points are covered by the other edges
		}
		const btScalar denominator = ab_sq * e - m * m;
		btScalar s = denominator > btScalar(1e-9) * ab_sq * e ? btClamped((m * f - c * e) / denominator, btScalar(0), btScalar(1)) : btScalar(0);
		btScalar t = (m * s + f) / e;
		if (t < 0) {
			t = 0;
			s = btClamped(-c / ab_sq, btScalar(0), btScalar(1));
		} else if (t > 1) {
			t = 1;
			s = btClamped((m - c) / ab_sq, btScalar(0), btScalar(1));
		}
		consider(a + ab * s, p + d * t);
	}

	void triangle(const btVector3 *v) {
		const btVector3 e0 = v[1] - v[0], e1 = v[2] - v[1], e2 = v[0] - v[2];
		btVector3 n = e0.cross(v[2] - v[0]);
		const btScalar n_sq = n.length2();
		if (n_sq > btScalar(1e-14)) {
			n /= btSqrt(n_sq);
			const btScalar da = n.dot(a - v[0]), db = n.dot(b - v[0]);
			const btScalar near_side = da * db < 0 ? btScalar(0) : btMin(btFabs(da), btFabs(db));
			if (near_side * near_side >= best_sq) {
				return; // the whole line is too far from the triangle's plane
			}
			// Line ends, and the point where the line goes through the plane, straight above the inside of the triangle.
			const btVector3 s0 = e0.cross(n), s1 = e1.cross(n), s2 = e2.cross(n);
			const btVector3 points[3] = { a, b, a + ab * (da * db < 0 ? da / (da - db) : btScalar(0)) };
			const btScalar heights[3] = { da, db, btScalar(0) };
			const int count = da * db < 0 ? 3 : 2;
			for (int i = 0; i < count; i++) {
				if (s0.dot(points[i] - v[0]) <= 0 && s1.dot(points[i] - v[1]) <= 0 && s2.dot(points[i] - v[2]) <= 0) {
					consider(points[i], points[i] - n * heights[i]);
				}
			}
		}
		edge(v[0], v[1]);
		edge(v[1], v[2]);
		edge(v[2], v[0]);
	}

	bool touching() const { return hit && best_sq < btScalar(1e-8); }
};

#endif
'''

HELPER = '''#include <BulletCollision/NarrowPhaseCollision/mohhCapsuleTriangle.h>

// MOHH_CAPSULE_CONTACTS: deepest contact between a capsule and a triangle mesh.
extern const char mohh_capsule_contacts_tag[];
const char mohh_capsule_contacts_tag[] __attribute__((used)) = "mohh_capsule_contacts_v1";

struct MohhCapsuleContact : public btTriangleCallback {
	MohhCapsuleLine line;

	virtual void processTriangle(btVector3 *p_triangle, int p_part, int p_index) {
		if (!line.touching()) {
			line.triangle(p_triangle);
		}
	}
};

// Returns 1 for a contact, 0 for none, -1 when the general solver must decide.
static int mohh_capsule_contact(const btConvexShape *p_shape, const btCollisionShape *p_mesh, const btTransform &p_shape_transform, const btTransform &p_mesh_transform, btVector3 &r_normal, btVector3 &r_point, btScalar &r_depth) {
	const int kind = p_mesh->getShapeType();
	if (p_shape->getShapeType() != CAPSULE_SHAPE_PROXYTYPE || (kind != TRIANGLE_MESH_SHAPE_PROXYTYPE && kind != SCALED_TRIANGLE_MESH_SHAPE_PROXYTYPE) || p_mesh->getMargin() != 0) {
		return -1;
	}
#ifndef __vita__
	static const bool old_contacts = getenv("MOHH_OLD_CONTACTS") != nullptr;
	if (old_contacts) {
		return -1;
	}
#endif
	const btCapsuleShape *capsule = static_cast<const btCapsuleShape *>(p_shape);
	const btTransform local = p_mesh_transform.inverseTimes(p_shape_transform);
	const btVector3 half = local.getBasis().getColumn(capsule->getUpAxis()) * capsule->getHalfHeight();
	MohhCapsuleContact contact;
	contact.line.set_line(local.getOrigin() - half, local.getOrigin() + half);
	contact.line.start(capsule->getRadius());
	if (contact.line.ab_sq < btScalar(1e-8)) {
		return -1;
	}
	btVector3 low, high;
	capsule->getAabb(local, low, high);
	static_cast<const btConcaveShape *>(p_mesh)->processAllTriangles(&contact, low, high);
	if (contact.line.touching()) {
		return -1;
	}
	if (!contact.line.hit) {
		return 0;
	}
	const btScalar distance = btSqrt(contact.line.best_sq);
	r_normal = p_mesh_transform.getBasis() * ((contact.line.on_line - contact.line.on_triangle) / distance);
	r_point = p_mesh_transform * contact.line.on_triangle;
	r_depth = distance - capsule->getRadius();
	return r_depth < 0 ? 1 : 0;
}

'''

OLD = '''	btCollisionObjectWrapper obA(nullptr, p_shapeA, p_objectA, tA, -1, p_shapeId_A);
	btCollisionObjectWrapper obB(nullptr, p_shapeB, p_objectB, p_transformB, -1, p_shapeId_B);

	btCollisionAlgorithm *algorithm'''
NEW = '''	{ // MOHH_CAPSULE_CONTACTS
		btVector3 normal, point;
		btScalar depth;
		const int found = mohh_capsule_contact(p_shapeA, p_shapeB, tA, p_transformB, normal, point, depth);
		if (found == 0) {
			return false;
		}
		if (found == 1) {
			r_delta_recover_movement += normal * (depth * -1 * p_recover_movement_scale);
			if (r_recover_result && depth < r_recover_result->penetration_distance) {
				r_recover_result->hasPenetration = true;
				r_recover_result->local_shape_most_recovered = p_shapeId_A;
				r_recover_result->other_collision_object = p_objectB;
				r_recover_result->other_compound_shape_index = p_shapeId_B;
				r_recover_result->penetration_distance = depth;
				r_recover_result->pointWorld = point;
				r_recover_result->normal = normal;
			}
			return true;
		}
	}

''' + OLD


SWEEP_ANCHOR = '#include "btRaycastCallback.h"\n'
SWEEP_HELPER = '''// MOHH_CAPSULE_CONTACTS: btContinuousConvexCollision's own steps for a capsule that moves without turning, with the distance
// worked out directly. Returns 1 for a hit, 0 for none, -1 when the general solver must decide.
#include "BulletCollision/CollisionShapes/btCapsuleShape.h"
#include "mohhCapsuleTriangle.h"
#include <stdlib.h>

static int mohh_capsule_sweep(const btConvexShape* shape, const btTransform& from, const btTransform& to, const btTransform& triangle_to_world, const btVector3* triangle, btScalar triangle_margin, btScalar limit, btConvexCast::CastResult& result)
{
	if (shape->getShapeType() != CAPSULE_SHAPE_PROXYTYPE || triangle_margin != 0 || !(from.getBasis() == to.getBasis()))
		return -1;
#ifndef __vita__
	static const bool old_contacts = getenv("MOHH_OLD_CONTACTS") != 0;
	if (old_contacts)
		return -1;
#endif
	const btCapsuleShape* capsule = static_cast<const btCapsuleShape*>(shape);
	const btVector3 motion = to.getOrigin() - from.getOrigin();
	const btVector3 half = from.getBasis().getColumn(capsule->getUpAxis()) * capsule->getHalfHeight();
	const btVector3 v[3] = {triangle_to_world * triangle[0], triangle_to_world * triangle[1], triangle_to_world * triangle[2]};
	const btScalar rest = capsule->getRadius() - result.m_allowedPenetration;  // distance at which it counts as stopped
	const btScalar reach = rest + btScalar(0.001) + motion.length();
	MohhCapsuleLine line;
	line.set_line(from.getOrigin() - half, from.getOrigin() + half);
	if (line.ab_sq < btScalar(1e-8) || rest < btScalar(0.01))
		return -1;
	btScalar lambda = 0, last = 0;
	btVector3 moved(0, 0, 0);
	for (int i = 0; i <= 64; i++)
	{
		line.start(reach);
		line.triangle(v);
		if (!line.hit)
			return 0;  // farther away than the whole move
		if (line.touching())
			return -1;
		const btScalar distance = btSqrt(line.best_sq);
		const btVector3 n = (line.on_line - line.on_triangle) / distance;
		const btScalar gap = distance - rest;
		const btScalar speed = -motion.dot(n);
		if ((i == 0 || gap > btScalar(0.001)) && speed <= SIMD_EPSILON)
			return 0;
		if (gap <= btScalar(0.001))
		{
			result.m_fraction = lambda;
			result.m_normal = n;
			result.m_hitPoint = line.on_triangle;
			return 1;
		}
		lambda += gap / speed;
		if (lambda > btScalar(1.) || lambda >= limit || lambda <= last)
			return 0;
		last = lambda;
		const btVector3 step = motion * lambda - moved;
		moved += step;
		line.a += step;
		line.b += step;
	}
	return 0;
}

'''
SWEEP_OLD = '	if (convexCaster.calcTimeOfImpact(m_convexShapeFrom, m_convexShapeTo, m_triangleToWorld, m_triangleToWorld, castResult))\n'
SWEEP_NEW = '''	const int mohh_found = mohh_capsule_sweep(m_convexShape, m_convexShapeFrom, m_convexShapeTo, m_triangleToWorld, triangle, m_triangleCollisionMargin, m_hitFraction, castResult);
	if (mohh_found == 1 || (mohh_found == -1 && convexCaster.calcTimeOfImpact(m_convexShapeFrom, m_convexShapeTo, m_triangleToWorld, m_triangleToWorld, castResult)))
'''


def patch(path, helper, anchor, old, new, after):
    text = path.read_text(encoding='utf-8')
    if helper in text and new in text:
        return
    if MARKER in text:
        raise ValueError('%s already holds another version of this patch; restore the original first' % path)
    for part in (anchor, old):
        if text.count(part) != 1:
            raise ValueError('Unexpected engine source for capsule contacts patch in %s (found %d): %r' % (path, text.count(part), part))
    text = text.replace(anchor, anchor + helper if after else helper + anchor, 1).replace(old, new, 1)
    path.write_text(text, encoding='utf-8', newline='\n')


def apply(source):
    header = source / HEADER_FILE
    if not header.exists() or header.read_text(encoding='utf-8') != HEADER:
        header.write_text(HEADER, encoding='utf-8', newline='\n')
    patch(source / FILE, HELPER, ANCHOR, OLD, NEW, False)
    patch(source / SWEEP_FILE, SWEEP_HELPER, SWEEP_ANCHOR, SWEEP_OLD, SWEEP_NEW, True)
