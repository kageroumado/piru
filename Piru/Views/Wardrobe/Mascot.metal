#include <metal_stdlib>
using namespace metal;

// Piru and what they wear. The light is the prototype's (three.js r149): a sky and
// ground, a key light and a rim light on a GGX surface, no environment map.

struct MascotVertex {
    packed_short4 at;   // inside the mesh's own box; w is the place along a bend
    uint normal;        // 10 bits an axis
    uint outward;       // the same, averaged across edges: which way the outline grows
};

struct MascotJoint {
    float4x4 place;
    float3x3 turn;
};

struct MascotFrame {
    float4x4 viewProjection;
    float3 eye;
    float sky;          // strength of the sky light
    float key;          // strength of the key light
};

struct MascotShape {
    float3 middle;
    float3 extent;
    float outline;      // how far the shell stands off, 0 for the piece itself
    int joints;         // 0 for a rigid part
};

struct MascotPaint {
    float4 color;       // linear Display P3, with opacity
    float3 glow;
    float rough;
    float metal;
    int faceted;
    int unlit;
};

struct MascotFragment {
    float4 position [[position]];
    float3 world;
    float3 normal;
};

static float3 unpackDirection(uint packed) {
    int3 axis = int3(int(packed << 22), int(packed << 12), int(packed << 2)) >> 22;
    return float3(axis) / 511.0;
}

vertex MascotFragment mascotVertex(uint id [[vertex_id]],
                                   const device MascotVertex *vertices [[buffer(0)]],
                                   constant MascotFrame &frame [[buffer(1)]],
                                   constant MascotShape &shape [[buffer(2)]],
                                   constant MascotJoint *joints [[buffer(3)]]) {
    MascotVertex v = vertices[id];
    float4 local = float4(short4(v.at)) / 32767.0;
    float3 at = shape.middle + local.xyz * shape.extent;
    if (shape.outline > 0) { at += normalize(unpackDirection(v.outward)) * shape.outline; }
    float3 normal = unpackDirection(v.normal);

    int first = 0;
    float blend = 0;
    if (shape.joints > 0) {
        float along = clamp(local.w * shape.joints - 0.5, 0.0, float(shape.joints - 1));
        first = min(int(along), shape.joints - 1);
        blend = first >= shape.joints - 1 ? 0 : smoothstep(0.0, 1.0, along - first);
    }
    float3 world = (joints[first].place * float4(at, 1)).xyz;
    float3 turned = joints[first].turn * normal;
    if (blend > 0) {
        world = mix(world, (joints[first + 1].place * float4(at, 1)).xyz, blend);
        turned = mix(turned, joints[first + 1].turn * normal, blend);
    }
    MascotFragment out;
    out.position = frame.viewProjection * float4(world, 1);
    out.world = world;
    out.normal = turned;
    return out;
}

static float3 shine(float3 n, float3 v, float3 l, float3 f0, float alpha) {
    float3 h = normalize(l + v);
    float nl = saturate(dot(n, l)), nv = saturate(dot(n, v)), nh = saturate(dot(n, h)), vh = saturate(dot(v, h));
    float a2 = alpha * alpha;
    float gv = nl * sqrt(a2 + (1 - a2) * nv * nv), gl = nv * sqrt(a2 + (1 - a2) * nl * nl);
    float visible = 0.5 / max(gv + gl, 1e-6);
    float d = nh * nh * (a2 - 1) + 1;
    float spread = a2 / (M_PI_F * d * d);
    float fresnel = exp2((-5.55473 * vh - 6.98316) * vh);
    return (f0 * (1 - fresnel) + fresnel) * visible * spread;
}

fragment float4 mascotFragment(MascotFragment in [[stage_in]],
                               bool front [[front_facing]],
                               constant MascotFrame &frame [[buffer(1)]],
                               constant MascotPaint &paint [[buffer(2)]]) {
    float opacity = paint.color.a;
    if (paint.unlit != 0) { return float4(paint.color.rgb * opacity, opacity); }

    float3 v = normalize(frame.eye - in.world);
    float3 n = normalize(in.normal);
    if (paint.faceted != 0) {
        n = normalize(cross(dfdx(in.world), dfdy(in.world)));
        if (dot(n, v) < 0) { n = -n; }
    } else if (!front) {
        n = -n;
    }
    // Rounder where the surface turns fast, so small highlights do not crawl.
    float3 bend = max(abs(dfdx(n)), abs(dfdy(n)));
    float rough = min(max(paint.rough, 0.0525) + max(max(bend.x, bend.y), bend.z), 1.0);
    float alpha = rough * rough;

    float3 body = paint.color.rgb * (1 - paint.metal);
    float3 f0 = mix(float3(0.04), paint.color.rgb, paint.metal);

    // Linear Display P3, like every color here.
    const float3 skyColor = float3(0.99234, 0.95829, 0.97188), groundColor = float3(0.64325, 0.55659, 0.62266);
    const float3 rimColor = float3(0.96797, 0.8256, 0.88697) * 0.45;
    const float3 keyWay = normalize(float3(2.5, 4, 5)), rimWay = normalize(float3(-4, 2, -3));

    float3 light = body * mix(groundColor, skyColor, 0.5 * n.y + 0.5) * frame.sky;
    float keyFall = saturate(dot(n, keyWay)), rimFall = saturate(dot(n, rimWay));
    light += keyFall * frame.key * (body + M_PI_F * shine(n, v, keyWay, f0, alpha));
    light += rimFall * rimColor * (body + M_PI_F * shine(n, v, rimWay, f0, alpha));
    light = saturate(light + paint.glow);
    return float4(light * opacity, opacity);
}

// The soft shadow under Piru.
struct MascotShadow {
    float4 position [[position]];
    float2 at;
};

vertex MascotShadow mascotShadowVertex(uint id [[vertex_id]],
                                       constant MascotFrame &frame [[buffer(1)]],
                                       constant float4 &shadow [[buffer(2)]]) {
    float2 corner = float2(id & 1 ? 1 : -1, id & 2 ? 1 : -1);
    MascotShadow out;
    out.position = frame.viewProjection * float4(corner.x * shadow.x, shadow.y, corner.y * shadow.z, 1);
    out.at = corner;
    return out;
}

fragment float4 mascotShadowFragment(MascotShadow in [[stage_in]], constant float4 &shadow [[buffer(2)]]) {
    float strength = saturate(1 - length(in.at)) * shadow.w;
    return float4(float3(0.05189, 0.0114, 0.03079) * strength, strength);
}
