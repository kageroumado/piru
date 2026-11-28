#include <metal_stdlib>
#include <SwiftUI/SwiftUI_Metal.h>

using namespace metal;

// The Kaleidoscope skin's scene: colored light in a folded space, seen
// through a mirror fold.
//
// Each pixel is folded into one wedge of a ring of mirrors, six as the skin
// comes, so the picture has twelve-fold symmetry about `center`. The wedge is
// then a window into a
// space that one fold, repeated, fills with filaments at every scale
// (p = |p| / p.p - c, the Kali set). The eye drifts through it. Nothing is a
// surface: the picture is the light summed along each line of sight, ten
// samples deep, each depth in its own color. The colors are a short arc of
// the hue wheel, so the picture is one family of hues; `KaleidoscopeLight`
// chooses the arc. Where a filament crosses a depth
// it shows as a bead of that depth's color, so the picture is rings of
// colored beads, overlapping like discs of glass, that swell and thin as the
// eye moves.
//
// The volume rendering follows Star Nest by Pablo Roman Andrioli
// (https://www.shadertoy.com/view/XlfGRj), which is under the MIT License.
//
// Nothing here knows the time. Every moving input is reduced on the CPU in
// double precision by `KaleidoscopeMotion` before it gets here: the backdrop's
// clock is seconds since 2001, about 8e8, and a 32-bit float that large steps
// in units of a minute.
//
// It is drawn into a layer smaller than the screen and scaled up (see
// `KaleidoscopeField`), so nothing here may depend on a length in points.

// The most folds a sample may take; the pattern asks for this many or fewer.
static constant int mostFolds = 13;
// Samples along each line of sight, and folds at each sample. Together they
// are the whole cost of a pixel.
// More folds draw finer points and cost in proportion.
static constant int depths = 10;
// How far ahead of the eye the first sample lies. Nearer, and a single
// filament passing the eye covers the screen.
static constant float nearest = 0.25;
// The exposure, and the most light one depth may add. A far depth may add
// enough to burn to a bright core. A near one may not: what is near is large
// on the screen, and a large shape at full brightness is a lump that takes
// the picture over. Held to `nearShare` of the limit at the nearest depth and
// let up to all of it over `nearDepths` depths, a near shape is a soft glow
// with the sharp points of the far depths showing through it, the way a
// light out of focus is dimmer for being wider.
static constant float exposure = 0.036;
static constant float mostFromOneDepth = 6.0;
static constant float nearShare = 0.02;
static constant float nearDepths = 10.0;
// Light fainter than this is not drawn. Between its filaments the fold
// leaves a thin glow everywhere, and summed over the depths that glow is a
// fog the color of the nearest ones. Without it the beads have edges and the
// ground between them is the ground.
static constant float haze = 0.2;
// How small a shape has to be to be drawn. A fold stretches the space it
// folds, and the folds before a filament set its size: one met after little
// stretching is a ball the width of the cell, and from inside the cell that
// is a cloud over a third of the screen, grainy with everything the later
// folds draw inside it. So a jump counts by how far the space had been
// stretched when it happened, as seen from the eye: nothing below `tooLarge`,
// all of it from `smallEnough`. What is left is the beads and the dust.
static constant float tooLarge = 6.0;
static constant float smallEnough = 20.0;
// How much of the hue a bright point keeps as its brightness rolls off. At 1
// every bead is a flat disc of its color; at 0 every bright bead is white.
// Between, a bead is a pale hot core in a halo of its color, which is what
// makes it read as a light. Only the far depths burn pale like this, from
// `coresFrom` on and fully by `coresBy`: a far bead is a point, and a pale
// point is a star, but a near or middling shape is wide, and a wide pale
// shape is a white flood over the page.
static constant float hueKept = 0.5;
static constant float coresFrom = 4.0;
static constant float coresBy = 8.0;

static inline float3 arcColor(float u, float3 g0, float3 g1, float3 g2, float3 g3) {
    // Four stops along the arc of hues on show, nearest depth to farthest.
    float x = clamp(u, 0.0, 1.0) * 3.0;
    int i = min(int(floor(x)), 2);
    float f = x - float(i);
    float3 a = i == 0 ? g0 : (i == 1 ? g1 : g2);
    float3 b = i == 0 ? g1 : (i == 1 ? g2 : g3);
    return mix(a, b, f);
}

// The view runs, slowly, before the mirrors fold it.
static inline float2 melted(float2 uv, float melt, float4 meltPhases) {
    if (melt <= 0.0) { return uv; }
    uv += melt * float2(
        sin(uv.y * 6.0 + meltPhases.x) * 0.1 + sin(uv.y * 17.0 - meltPhases.y) * 0.03,
        cos(uv.x * 5.0 - meltPhases.z) * 0.1
    );
    uv.y += melt * 0.45 * pow(0.5 + 0.5 * sin(uv.x * 9.0 + sin(uv.x * 23.0) * 1.3 + meltPhases.w), 4.0);
    return uv;
}

// The ring of mirrors: `mirrors` sectors, each reflected about its own axis.
// What comes back lies in one wedge, between the axis and half a sector up
// from it.
static inline float2 ringed(float2 uv, float mirrors, float rotation) {
    const float pi = 3.14159265358979;
    float sector = 2.0 * pi / mirrors;
    float r = length(uv);
    float a = atan2(uv.y, uv.x) + rotation;
    a = fabs(a - sector * floor(a / sector) - 0.5 * sector);
    return r * float2(cos(a), sin(a));
}

// Quieter under the status bar and the screen's title, which are set straight
// on the picture.
static inline float crowned(float2 position, float4 bounds) {
    return 0.45 + 0.55 * smoothstep(0.03, 0.24, (position.y - bounds.y) / bounds.w);
}

// A ring of mirrors shows one wedge of the picture, over and over. So the
// scene is drawn once, for the wedge alone, into a rectangle in the corner of
// a layer (`wedge` is half a sector's angle, and the scene's functions below
// take it), and `kaleidoscopeRing` fills the picture from that rectangle. Six
// mirrors are twelve wedges: the folds are run for a twelfth of the picture.
//
// The wedge lies along the layer's long side (`tall` when that is its
// height), `margin` in from the corner, at `span` to one unit of the scene.
// Whether a point of the wedge's rectangle is outside the wedge by more than
// the margin, where nothing will look.
static inline bool outsideWedge(float2 uv, float wedge, float margin, float span) {
    float slack = margin / span;
    return uv.y < -slack || uv.y * cos(wedge) - uv.x * sin(wedge) > slack;
}

[[ stitchable ]] half4 kaleidoscopeRing(
    float2 position,
    SwiftUI::Layer layer,
    float4 bounds,
    float2 center,
    float rotation,
    float mirrors,
    float flipped,
    float melt,
    float4 meltPhases,
    float margin,
    float tall,
    half4 ground
) {
    float2 size = bounds.zw;
    float unit = 0.5 * max(size.x, size.y);
    float2 uv = (position - bounds.xy - center * size) / unit;
    if (flipped > 0.5) { uv.y = -uv.y; }
    uv = ringed(melted(uv, melt, meltPhases), mirrors, rotation);
    float2 at = (tall > 0.5 ? uv.yx : uv) * unit + margin;
    half4 seen = layer.sample(at);
    return half4(mix(half3(ground.rgb), seen.rgb, half(crowned(position, bounds))), 1.0);
}

[[ stitchable ]] half4 kaleidoscope(
    float2 position,
    half4 color,
    float4 bounds,
    float span,
    float wedge,
    float margin,
    float tall,
    float2 center,
    float rotation,
    float3 origin,
    float2 orbit,
    float3 c,
    float zoom,
    float tile,
    float folds,
    float mirrors,
    float melt,
    float4 meltPhases,
    float gain,
    float strength,
    float day,
    half4 ground,
    half4 g0,
    half4 g1,
    half4 g2,
    half4 g3
) {
    float2 size = bounds.zw;
    // The long side spans the window, so a tall phone is filled top to bottom
    // and the rosette runs off its sides.
    float unit = span > 0.0 ? span : 0.5 * max(size.x, size.y);
    float2 uv;
    if (wedge > 0.0) {
        float2 local = (position - bounds.xy - margin) / unit;
        uv = tall > 0.5 ? local.yx : local;
        if (outsideWedge(uv, wedge, margin, unit)) { return half4(half3(ground.rgb), 1.0); }
    } else {
        uv = melted((position - bounds.xy - center * size) / unit, melt, meltPhases);
        if (mirrors > 1.5) {
            uv = ringed(uv, mirrors, rotation);
        } else {
            // No mirrors, or one down the middle.
            float sr = sin(rotation), cr = cos(rotation);
            uv = float2(cr * uv.x - sr * uv.y, sr * uv.x + cr * uv.y);
            if (mirrors > 0.5) { uv.x = fabs(uv.x); }
        }
    }

    // The line of sight through this pixel, turned by the eye's heading.
    float3 ray = normalize(float3(uv * zoom, 1.0));
    float sy = sin(orbit.y), cy = cos(orbit.y);
    ray.yz = float2(cy * ray.y - sy * ray.z, sy * ray.y + cy * ray.z);
    float sx = sin(orbit.x), cx = cos(orbit.x);
    ray.xz = float2(cx * ray.x - sx * ray.z, sx * ray.x + cx * ray.z);

    // The same depth is covered whatever `depths` is: the steps lengthen and
    // each sample fades and weighs in proportion.
    const float stretch = 17.0 / float(depths);
    const float stride = 0.115 * stretch;
    const float dim = pow(0.78, stretch);

    float s = nearest;
    float fade = 1.0;
    float3 light = float3(0.0);
    float3 farLight = float3(0.0);
    for (int q = 0; q < depths; q++) {
        float3 p = origin + ray * s * 0.5;
        // Mirror the space into one cell.
        p = fabs(tile - (p - 2.0 * tile * floor(p / (2.0 * tile))));
        float last = 0.0;
        float change = 0.0;
        // How many times the folds so far have stretched the space here, and
        // how large that makes a shape look from this far off at this zoom.
        float stretched = 1.0;
        float seen = s * zoom / (smallEnough - tooLarge);
        for (int i = 0; i < mostFolds; i++) {
            if (float(i) >= folds) { break; }
            float inverse = 1.0 / max(dot(p, p), 1e-5);
            p = fabs(p) * inverse - c;
            float l = length(p);
            // A fold through a filament stretches enormously and the next one
            // undoes it, so the lesser of the two is the stretch both jumps
            // of the pair were made at.
            float next = clamp(stretched * inverse, 1e-12, 1e12);
            float fine = clamp(min(stretched, next) * seen - tooLarge / (smallEnough - tooLarge), 0.0, 1.0);
            stretched = next;
            // How far the point jumps from fold to fold: large on the
            // filaments, small in the empty space between them.
            change += fine * fabs(l - last);
            last = l;
        }
        change = min(change, 400.0);
        change *= change * change;
        float3 tint = arcColor(float(q) / float(depths - 1), float3(g0.rgb), float3(g1.rgb), float3(g2.rgb), float3(g3.rgb));
        // Eased toward the limit, not cut off at it: a cut is a hard outline,
        // and hard outlines turn to steps when the layer is scaled up.
        // The gain turns a sparse fold's exposure up, so it is taken before
        // the haze is cut. Without the sizes above it could not be: the
        // large shapes' glow would clear the cut and the picture be a cloud.
        float amount = max(change * 0.0016 * stretch * fade * (0.35 + s) * exposure * gain - haze, 0.0);
        float most = mostFromOneDepth * mix(nearShare, 1.0, smoothstep(0.0, nearDepths, float(q)));
        float3 added = tint * most * (1.0 - exp(-amount / most));
        light += added;
        farLight += added * smoothstep(coresFrom, coresBy, float(q));
        fade *= dim;
        s += stride;
    }
    // A color outside the working space arrives with a channel below zero,
    // and a sum below zero has no logarithm or power.
    light = max(light, 0.0);
    farLight = max(farLight, 0.0);

    // Roll the brightness off instead of clipping it. All three channels
    // together, which keeps the hue; then the far light is also rolled off
    // channel by channel, which burns it toward white, and as much of that
    // difference as `hueKept` leaves is added back as the pale cores.
    float brightest = max(light.r, max(light.g, light.b));
    float3 hued = light / max(brightest, 1e-5) * (1.0 - exp(-brightest));
    hued = mix(hued, float3(1.0), 0.55 * smoothstep(2.5, 9.0, brightest));
    float farBrightest = max(farLight.r, max(farLight.g, farLight.b));
    float3 farHued = farLight / max(farBrightest, 1e-5) * (1.0 - exp(-farBrightest));
    float3 cores = max(1.0 - exp(-farLight) - farHued, 0.0);
    light = pow(clamp(hued + (1.0 - hueKept) * cores, 0.0, 1.0), float3(0.85));

    // A wedge is crowned once the ring has put it in its place.
    float crown = wedge > 0.0 ? 1.0 : crowned(position, bounds);
    float peak = max(light.r, max(light.g, light.b));
    float cover = clamp(peak * strength * crown, 0.0, 1.0);
    // By night it is light on a dark ground. By day there is no dark for
    // light to show against, so the same picture is laid down as ink: its
    // hue at full strength, deepened, as much of it as there was light.
    float3 shown = pow(light / max(peak, 1e-4), float3(1.0 + 1.4 * day));
    // Laid over the ground here, and handed back opaque. As a translucent
    // layer its faint parts would be rounded twice, once as color and once as
    // cover, and the steps show as a mesh when the layer is scaled up.
    return half4(half3(mix(float3(ground.rgb), shown, cover)), 1.0);
}

// MARK: - Halls

// The skin's second engine: an endless building, drawn in its edges only.
//
// One block with a cross cut out of it through every face, then the same cut
// in each of the pieces left, smaller, and again (the Menger sponge), repeated
// without end in every direction. The first cut leaves a square tunnel
// through the whole of it, and the eye drifts down that tunnel, rolling. The
// seed sets how much smaller each cut is than the last and how far each is
// turned from the one before, so one word gives a hall of plain boxes and
// another one of leaning beams.
//
// Nothing is filled in. A point is lit where the building's face turns a
// corner under it, and where the line of sight grazed an edge on its way to
// something farther: what is seen is the drawing of the building and not the
// building. On ely.pink the same hall is drawn in two passes, the second
// comparing each point with its neighbors; here there is one pass, so the
// corner is found by asking the building twice, close in and a line's width
// out.

// Steps a line of sight may take, and how far it looks. Together with the
// cuts they are the cost of a pixel.
static constant int hallSteps = 64;
static constant float hallReach = 14.0;

static inline float hallMap(float3 p, float cut, float turn1, float turn2, float cuts, float seen, float melt, float4 meltPhases) {
    float3 p0 = p;
    // Melting: the walls wave, and are eaten away in places.
    p += melt * float3(
        sin(p.y * 2.3 + meltPhases.x) * 0.07 + sin(p.z * 5.1 - meltPhases.y) * 0.02,
        sin(p.z * 1.7 + p.x * 2.1 + meltPhases.z) * 0.09,
        0.0
    );
    float c1 = cos(turn1), s1 = sin(turn1), c2 = cos(turn2), s2 = sin(turn2);
    float d = -10.0;
    float s = 1.0;
    for (int m = 0; m < 5; m++) {
        // A cut too small to see from where the line of sight has got to is
        // not made.
        if (float(m) >= cuts || (m > 0 && 1.0 / s < seen * 0.024)) { break; }
        float3 a = p * s - 2.0 * floor(p * s / 2.0) - 1.0;
        s *= cut;
        float3 q = fabs(1.0 - cut * fabs(a));
        d = max(d, (min(max(q.x, q.y), min(max(q.y, q.z), max(q.z, q.x))) - 1.0) / s);
        // The next cut, turned.
        p.xy = float2(c1 * p.x - s1 * p.y, s1 * p.x + c1 * p.y);
        p.yz = float2(c2 * p.y - s2 * p.z, s2 * p.y + c2 * p.z);
    }
    float eaten = sin(p0.x * 4.3 + meltPhases.w) * sin(p0.y * 4.9 - meltPhases.w) * sin(p0.z * 3.7) - (1.05 - melt * 1.25);
    return max(d, eaten * 0.14);
}

static inline float3 hallNormal(float3 pos, float e, float cut, float turn1, float turn2, float cuts, float seen, float melt, float4 meltPhases) {
    const float2 k = float2(1.0, -1.0);
    return normalize(
        k.xyy * hallMap(pos + k.xyy * e, cut, turn1, turn2, cuts, seen, melt, meltPhases)
        + k.yyx * hallMap(pos + k.yyx * e, cut, turn1, turn2, cuts, seen, melt, meltPhases)
        + k.yxy * hallMap(pos + k.yxy * e, cut, turn1, turn2, cuts, seen, melt, meltPhases)
        + k.xxx * hallMap(pos + k.xxx * e, cut, turn1, turn2, cuts, seen, melt, meltPhases)
    );
}

[[ stitchable ]] half4 kaleidoscopeHalls(
    float2 position,
    half4 color,
    float4 bounds,
    float span,
    float wedge,
    float margin,
    float tall,
    float2 center,
    float rotation,
    float3 eye,
    float2 look,
    float roll,
    float view,
    float cut,
    float turn1,
    float turn2,
    float cuts,
    float lineWidth,
    float mirrors,
    float melt,
    float4 meltPhases,
    float strength,
    float day,
    half4 ground,
    half4 g0,
    half4 g1,
    half4 g2,
    half4 g3
) {
    float2 size = bounds.zw;
    float unit = span > 0.0 ? span : 0.5 * max(size.x, size.y);
    float2 uv;
    if (wedge > 0.0) {
        float2 local = (position - bounds.xy - margin) / unit;
        uv = tall > 0.5 ? local.yx : local;
        if (outsideWedge(uv, wedge, margin, unit)) { return half4(half3(ground.rgb), 1.0); }
    } else {
        uv = (position - bounds.xy - center * size) / unit;
        uv.y = -uv.y;
        if (mirrors > 1.5) {
            uv = ringed(uv, mirrors, rotation);
        } else if (mirrors > 0.5) {
            uv.x = fabs(uv.x);
        }
    }

    float3 forward = normalize(float3(look, 1.0));
    float3 up0 = float3(sin(roll), cos(roll), 0.0);
    float3 right = normalize(cross(up0, forward));
    float3 up = cross(forward, right);
    float3 ray = normalize(forward + (right * uv.x + up * uv.y) * view);

    // How wide one shaded pixel is at a distance of one, which is how wide a
    // line is drawn there.
    float pixel = view / unit;

    float t = 0.02;
    float hit = 0.0;
    // The nearest the line of sight came to the building before going on
    // past it, as a share of the distance it had come.
    float grazed = 1.0;
    float before = 1e9;
    float beforeShare = 1.0;
    for (int i = 0; i < hallSteps; i++) {
        float d = hallMap(eye + ray * t, cut, turn1, turn2, cuts, t, melt, meltPhases);
        if (d < 0.0004 * t) { hit = 1.0; break; }
        if (d > before) { grazed = min(grazed, beforeShare); }
        before = d;
        beforeShare = d / t;
        t += d * (0.88 - 0.22 * melt);
        if (t > hallReach) { break; }
    }

    float line = 1.0 - smoothstep(0.4, 1.0, grazed / (pixel * lineWidth));
    if (hit > 0.5) {
        float3 pos = eye + ray * t;
        float near = 0.0016 * t + 0.0003;
        float wide = max(0.6 * pixel * lineWidth * t, near * 2.0);
        float3 n1 = hallNormal(pos, near, cut, turn1, turn2, cuts, t, melt, meltPhases);
        float3 n2 = hallNormal(pos, wide, cut, turn1, turn2, cuts, t, melt, meltPhases);
        line = max(line, smoothstep(0.08, 0.30, 1.0 - dot(n1, n2)));
    }

    float nearness = hit > 0.5 || line > 0.0 ? max(exp(-t * 0.3), 0.012) : 0.0;
    float3 tint = arcColor(0.3 + 0.7 * nearness, float3(g0.rgb), float3(g1.rgb), float3(g2.rgb), float3(g3.rgb));
    float3 light = max(tint, 0.0) * line * (0.04 + 1.1 * nearness * nearness);
    light = pow(clamp(light, 0.0, 1.0), float3(0.85));

    float crown = wedge > 0.0 ? 1.0 : crowned(position, bounds);
    float peak = max(light.r, max(light.g, light.b));
    float cover = clamp(peak * strength * crown, 0.0, 1.0);
    float3 shown = pow(light / max(peak, 1e-4), float3(1.0 + 1.4 * day));
    return half4(half3(mix(float3(ground.rgb), shown, cover)), 1.0);
}
