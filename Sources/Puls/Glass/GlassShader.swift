/// Everything that is drawn by the graphics processor. It is compiled on the Mac when an app is taken for the first time,
/// so that building Puls needs no Metal toolchain.
///
/// The space is in points: zero is on the bottom edge of the screen under the place of the hit, y goes up, z goes to the viewer.
/// The colours are linear, and light may be brighter than white.
enum GlassShader {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

struct Frame {
    float4 eye;      // place; w: how much the pieces shine now
    float4 room;     // origin and size of what is drawn, in points
    float4 time;     // since the hit; the same in the slowed time; how far the cracks have run; how much has dissolved
    float4 slab;     // thickness, depth of the picture, side of the picture, brightest light
    float4 colour;   // the colour of the icon; w: number of this subframe
    float4 hit;      // place of the hit in the icon; force; seed
    float4 more;     // how much of the light the glass shows; how long a subframe is in the slowed time; how much of the lamp the icon had in the hit
};

struct Corner {
    packed_float3 place;   // from the middle of the piece
    packed_float3 normal;
    packed_float2 flat;    // in the whole icon
    packed_float3 edge;    // direction to the nearest edge and the distance to it
    float rim;             // 1: this edge is the border of the icon
    float kind;            // 0 front, 1 back, 2 broken side
    uint piece;
};

struct Pose {
    float4 place;    // w: unused
    float4 turn;
    float4 about;    // chance, unused, when the light at the end comes to it, unused
};

static float3 rotate(float4 q, float3 v) { return v + 2 * cross(q.xyz, cross(q.xyz, v) + q.w * v); }
static float hash(float n) { return fract(sin(n * 12.9898) * 43758.5453); }
static float hash(float2 p) { return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453); }
static float noise(float2 p) {
    float2 i = floor(p), f = fract(p);
    f = f * f * (3 - 2 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), f.x), f.y);
}

/// What is at zero depth stays where it is whatever the eye does, so moving the eye a little blurs everything else like a lens.
static float4 project(float3 p, constant Frame &frame) {
    float w = (frame.eye.z - p.z) / frame.eye.z;
    float2 at = frame.eye.xy * w + p.xy - frame.eye.xy;
    return float4((at - frame.room.xy * w) / frame.room.zw * 2 - w, 24 / frame.eye.z, w);
}

// MARK: Light

static float box(float3 d, float3 to, float2 size, float soft) {
    float3 a = normalize(to), u = normalize(cross(float3(0, 1, 0.01), a)), v = cross(a, u);
    float front = dot(d, a);
    if (front <= 0) return 0;
    float2 p = abs(float2(dot(d, u), dot(d, v)) / front);
    return smoothstep(size.x + soft, size.x - soft, p.x) * smoothstep(size.y + soft, size.y - soft, p.y);
}

/// A photo studio: a large soft lamp above on the left, a tall one on the right, a small hot one, and a cold light from behind.
static float3 studio(float3 d) {
    float3 light = mix(float3(0.035, 0.045, 0.06), float3(0.30, 0.35, 0.42), smoothstep(-0.5, 0.95, d.y));
    light += box(d, float3(-0.62, 0.62, 0.52), float2(0.42, 0.26), 0.05) * float3(5.2, 5.4, 5.8);
    light += box(d, float3(0.88, 0.12, 0.46), float2(0.07, 0.85), 0.03) * float3(4.6, 4.9, 5.4);
    light += box(d, float3(-0.05, 0.86, 0.5), float2(0.075, 0.075), 0.03) * float3(48, 45, 40);
    light += box(d, float3(0.35, 0.25, -0.9), float2(0.5, 0.2), 0.2) * float3(1.2, 1.7, 2.4);
    return light;
}

constant float3 lampAt = float3(-0.4496, 0.7193, 0.5295);

static float fresnel(float c) { return 0.045 + 0.955 * pow(1 - saturate(c), 5); }

// MARK: Pieces

struct Shard {
    float4 at [[position]];
    float3 world, normal, local;
    float2 flat;
    float3 edge;
    float rim, kind;
    float4 turn [[flat]];
    float4 about [[flat]];
};

vertex Shard shardVertex(uint i [[vertex_id]], const device Corner *corners [[buffer(0)]], const device Pose *poses [[buffer(1)]], constant Frame &frame [[buffer(2)]]) {
    Corner c = corners[i];
    Pose pose = poses[c.piece];
    Shard out;
    // Taken from the panel it is flat, and becomes thick glass on its way.
    float middle = frame.slab.x / 2;
    float3 local = float3(c.place[0], c.place[1], (c.place[2] - middle) * mix(0.04, 1.0, frame.more.x) + middle);
    out.world = pose.place.xyz + rotate(pose.turn, local);
    out.at = project(out.world, frame);
    out.normal = c.normal;
    out.local = c.place;
    out.flat = c.flat;
    out.edge = c.edge;
    (out.rim = c.rim, out.kind = c.kind);
    (out.turn = pose.turn, out.about = pose.about);
    return out;
}

/// The paint of the icon. Outside of it the colour of its border goes on, so that a slanted look through the glass finds no hole.
static float3 paint(texture2d<float> picture, sampler s, float2 at) {
    float4 here = picture.sample(s, at), near = picture.sample(s, at, level(4)), far = picture.sample(s, at, level(5)) * 0.1;
    return here.rgb + (near.rgb + far.rgb) / (near.a + far.a + 0.001) * (1 - here.a);
}

static float3 look(texture2d<float> picture, sampler s, float2 flat, float2 slip, float side) {
    // The colours part a little on the way through.
    float2 at = float2(flat.x, -flat.y) / side + 0.5, by = float2(slip.x, -slip.y) / side;
    float3 middle = paint(picture, s, at + by * 1.10);
    if (dot(slip, slip) < 0.02) return middle;
    return float3(paint(picture, s, at + by).r, middle.g, paint(picture, s, at + by * 1.24).b);
}

fragment float4 shardFragment(Shard in [[stage_in]], constant Frame &frame [[buffer(2)]], texture2d<float> picture [[texture(0)]], sampler s [[sampler(0)]]) {
    float thick = frame.slab.x, side = frame.slab.z;
    // Until the crack has come here, the pieces are one.
    float behind = frame.time.z - distance(in.flat, frame.hit.xy), open = smoothstep(0, 10, behind), broken = open * (1 - in.rim);
    float3 normal = normalize(in.normal);
    if (in.kind > 1.5) {
        // A broken side is not even: it has waves like a shell.
        float wave = sin(in.local.z * 0.8 + in.flat.x * 0.35 + in.about.x * 40) + 0.5 * sin(in.local.z * 2.0 - in.flat.y * 0.6);
        normal += float3(noise(in.flat * 0.4 + in.about.x * 9) - 0.5, noise(in.flat * 0.5 - 7) - 0.5, wave * 0.24) * (1 - in.rim * 0.94) * 0.9;
    } else {
        // The edges are ground a little, and the front is not quite flat any more.
        normal += float3(in.edge.xy, 0) * pow(saturate(1 - in.edge.z / (in.rim > 0.5 ? 3.2 : 1.5)), 1.5) * max(in.rim * frame.more.x, open) * 1.3;
        normal += float3(noise(in.flat * 0.05 + in.about.x * 30) - 0.5, noise(in.flat * 0.05 + 50 + in.about.x * 30) - 0.5, 0) * 0.16 * open;
    }
    normal = normalize(normal);
    float3 n = rotate(in.turn, normal), toEye = normalize(frame.eye.xyz - in.world);
    float facing = dot(n, toEye);
    if (facing < 0) { n = -n; facing = -facing; normal = -normal; }
    float3 inside = refract(rotate(float4(-in.turn.xyz, in.turn.w), -toEye), normal, 1 / 1.5);

    // Where the look through the glass meets the paint.
    float deep = frame.slab.y - in.local.z, along = abs(inside.z) < 0.05 ? thick * 2 : min(abs(deep / inside.z), thick * 2);
    float2 slip = inside.xy * along;
    slip *= min(1.0, thick * 0.9 / max(length(slip), 0.001));
    float3 colour = look(picture, s, in.flat, slip, side);

    float3 light = studio(reflect(-toEye, n));
    float glass = frame.more.x, shine = fresnel(facing) * glass, lamp = saturate(dot(n, lampAt));
    // As bright as it was when it was whole, and then every piece for itself.
    float lit = min((0.34 + 0.90 * lamp) / (0.34 + 0.90 * frame.more.z), 1.3);
    if (in.kind < 0.5) {
        colour *= mix(1.0, lit, open);
        shine = mix(shine * 0.8, max(shine, 0.075), open);
    } else if (in.kind < 1.5) {
        // From behind it is the back of the paint.
        colour = mix(colour, float3(dot(colour, float3(0.3, 0.6, 0.1))), 0.35) * (0.26 + 0.46 * lamp) + float3(0.006, 0.014, 0.016);
        shine = max(shine, 0.08);
    } else {
        // The paint shines through to the broken side, and thick glass is a little green.
        colour = colour * exp(-along * float3(0.050, 0.018, 0.024)) * (0.16 + 0.62 * lamp) + float3(0.010, 0.030, 0.030);
        shine = max(shine, mix(0.09, 0.15, broken));
    }
    float3 glint = light * shine * frame.eye.w;
    // Cracks catch the light while they are fresh, and the edges keep a little of it.
    float fresh = exp(-max(0.0, behind) / 90) * exp(-frame.time.y * 9);
    glint += (exp(-in.edge.z / 0.42) * (0.10 + 1.5 * fresh) + exp(-in.edge.z / 2.6) * 0.16 * fresh) * broken * float3(0.86, 0.97, 1.0);

    // At the end a light comes by: the piece flashes, and holes with a hot rim eat it.
    float since = frame.time.w - in.about.z;
    if (since > -0.12) {
        glint += (colour + 0.35) * exp(-since * since / 0.0022) * 1.6;
        float gone = saturate(since * 3.6);
        if (gone > 0) {
            float grain = noise(in.flat * 0.17 + in.about.x * 20) * 0.72 + noise(in.flat * 0.6) * 0.28, rest = grain - gone * 1.08 + 0.04;
            if (rest < 0) discard_fragment();
            glint += smoothstep(0.12, 0.0, rest) * smoothstep(0.0, 0.08, gone) * (frame.colour.rgb * 3 + 0.7);
        }
    }
    return float4(colour * (1 - shine) + glint, 1);
}

// MARK: Splinters

struct Splinter {
    float4 at [[position]];
    float4 colour;
    float2 place;
};

struct Grain { float3 place; float rest; };

static Grain grain(float t, float a, float b, float c, float d, float e, float force) {
    // Most of it is thrown low and wide, some of it at the viewer.
    float angle = mix(0.06, 3.08, mix(a, smoothstep(0.0, 1.0, a), 0.4)), push = force * (0.10 + 1.05 * b * b), drag = mix(1.3, 3.4, d), slow = (1 - exp(-drag * t)) / drag;
    float3 p = float3((e - 0.5) * 26, a * 10, (c - 0.5) * 12) + float3(cos(angle) * push * 1.15, sin(angle) * push * 0.95, (c - 0.35) * force * 0.75) * slow;
    p.y -= 2300 / drag * (t - slow);
    float rest = 1;
    if (p.y < 1 && p.z < 60) {
        // Jumps once and stays on the edge.
        float over = -p.y;
        p.y = 1 + abs(sin(over * 0.012)) * 22 * exp(-over * 0.006) * d;
        rest = exp(-over * 0.0022);
    }
    return { p, rest };
}

vertex Splinter dustVertex(uint corner [[vertex_id]], uint i [[instance_id]], constant Frame &frame [[buffer(2)]], texture2d<float> picture [[texture(0)]], sampler s [[sampler(0)]]) {
    float id = float(i) + frame.hit.w * 1000, t = frame.time.y, a = hash(id), b = hash(id + 0.31), c = hash(id + 0.62), d = hash(id + 0.77), e = hash(id + 0.13);
    Grain now = grain(t, a, b, c, d, e, frame.hit.z), next = grain(t + frame.more.y, a, b, c, d, e, frame.hit.z);
    float size = mix(0.45, 2.0, pow(e, 3.0)) * (1 + frame.hit.z * 0.00012), spin = t * mix(6, 34, c) + a * 6.28;
    float4 q = float4(normalize(float3(b - 0.5, d - 0.5, e - 0.5) + 0.001) * sin(spin / 2), cos(spin / 2));
    float2 shape = float2(corner == 0 ? -1.0 : corner == 1 ? 1.0 : (a - 0.5), corner == 2 ? 1.3 : -0.7);
    // The tip is already where the next subframe begins, so what flies fast is a line and not a row of dots.
    float3 p = corner == 2 ? next.place : now.place, n = rotate(q, float3(0, 0, 1)), look = normalize(p - frame.eye.xyz);
    float life = saturate(1 - t / mix(0.55, 2.1, d)) * smoothstep(0.0, 0.004, t);
    float3 colour = picture.sample(s, float2(0.3 + 0.4 * b, 0.3 + 0.4 * c), level(3)).rgb, light = studio(reflect(look, dot(n, look) > 0 ? -n : n)) * 0.22 * frame.eye.w;
    float solid = 0.6 * life * now.rest;
    Splinter out;
    out.at = life > 0 ? project(p + rotate(q, float3(shape * size, 0)), frame) : float4(0, 0, -1, 1);
    out.colour = float4(mix(float3(0.45, 0.56, 0.60), colour, step(0.5, a)) * solid + light * life * mix(0.4, 1.0, now.rest), solid);
    out.place = shape;
    return out;
}

fragment float4 dustFragment(Splinter in [[stage_in]]) { return in.colour; }

// MARK: Sparks

/// What the light at the end throws up: `place` has the moment too, `about` is three chances and the side it goes to.
struct Spark { float4 place; float4 about; };

vertex Splinter sparkVertex(uint corner [[vertex_id]], uint i [[instance_id]], const device Spark *sparks [[buffer(0)]], constant Frame &frame [[buffer(2)]]) {
    Spark spark = sparks[i];
    float t = frame.time.y - spark.place.w, a = spark.about.x, b = spark.about.y, life = mix(0.22, 0.62, spark.about.z), slow = (1 - exp(-3.2 * t)) / 3.2;
    float3 p = spark.place.xyz + float3(spark.about.w * mix(40, 260, a), mix(60, 330, b * b), 0) * slow;
    float glow = t < 0 || t > life ? 0 : smoothstep(0.0, 0.03, t) * pow(1 - t / life, 1.3) * (0.6 + 0.4 * sin(t * 46 + a * 90));
    float2 shape = float2(corner & 1 ? 1 : -1, corner & 2 ? 1 : -1);
    Splinter out;
    out.at = glow > 0 ? project(p + float3(shape * mix(0.9, 2.0, a), 0), frame) : float4(0, 0, -1, 1);
    out.colour = float4((frame.colour.rgb * 4 + 1.6) * glow, 0);
    out.place = shape;
    return out;
}

fragment float4 sparkFragment(Splinter in [[stage_in]]) {
    float d = length(in.place);
    return in.colour * (smoothstep(1.0, 0.0, d) * 0.5 + smoothstep(0.35, 0.0, d) * 1.6);
}

// MARK: Putting together

struct Flat { float4 at [[position]]; float2 uv; };

vertex Flat wholeVertex(uint i [[vertex_id]]) {
    float2 p = float2((i << 1) & 2, i & 2);
    return { float4(p * 2 - 1, 0, 1), float2(p.x, 1 - p.y) };
}

fragment float4 addFragment(Flat in [[stage_in]], texture2d<float> part [[texture(0)]], constant float &share [[buffer(0)]]) {
    return part.read(uint2(in.at.xy)) * share;
}

/// Only the light that is brighter than the picture spreads.
fragment float4 brightFragment(Flat in [[stage_in]], texture2d<float> whole [[texture(0)]], sampler s [[sampler(0)]]) {
    float2 d = 1 / float2(whole.get_width(), whole.get_height());
    float4 sum = 0;
    for (int x = -1; x <= 1; x += 2) for (int y = -1; y <= 1; y += 2) {
        float4 c = whole.sample(s, in.uv + float2(x, y) * d);
        float4 light = float4(min(max(c.rgb - 1.15 * c.a, 0), 10), c.a);
        sum += light * 0.25;
    }
    return sum;
}

fragment float4 downFragment(Flat in [[stage_in]], texture2d<float> from [[texture(0)]], sampler s [[sampler(0)]]) {
    float2 d = 0.5 / float2(from.get_width(), from.get_height());
    float4 sum = from.sample(s, in.uv) * 4;
    for (int x = -1; x <= 1; x += 2) for (int y = -1; y <= 1; y += 2) sum += from.sample(s, in.uv + float2(x, y) * d * 2);
    return sum / 8;
}

fragment float4 upFragment(Flat in [[stage_in]], texture2d<float> from [[texture(0)]], sampler s [[sampler(0)]]) {
    float2 d = 0.5 / float2(from.get_width(), from.get_height());
    float4 sum = 0;
    sum += from.sample(s, in.uv + float2(-d.x * 2, 0)) + from.sample(s, in.uv + float2(d.x * 2, 0)) + from.sample(s, in.uv + float2(0, d.y * 2)) + from.sample(s, in.uv + float2(0, -d.y * 2));
    sum += 2 * (from.sample(s, in.uv + float2(-d.x, d.y)) + from.sample(s, in.uv + d) + from.sample(s, in.uv + float2(d.x, -d.y)) + from.sample(s, in.uv - d));
    return sum / 12;
}

struct Last {
    float4 room;     // the part of the screen, in points
    float4 light;    // colour of the light of the hit; w: its strength around the place
    float4 more;     // brightest light; strength of the shadow; where bright colours begin to bend; unused
    float4 wave;     // how far the light has run along the edge of the screen, how long its tail is, its strength, unused
};

static float3 encode(float3 c) { return select(1.055 * pow(max(c, 0.0031308), 1 / 2.4) - 0.055, c * 12.92, c <= 0.0031308); }

/// Brighter than the screen can show is bent, so that it does not turn into flat spots.
static float3 bend(float3 c, float knee, float most) {
    float room = max(most - knee, 0.001);
    return min(c, knee) + room * (1 - exp(-max(c - knee, 0) / room));
}

fragment float4 lastFragment(Flat in [[stage_in]], texture2d<float> whole [[texture(0)]], texture2d<float> glow [[texture(1)]], texture2d<float> wide [[texture(2)]], constant Last &last [[buffer(0)]], sampler s [[sampler(0)]]) {
    float4 c = whole.sample(s, in.uv);
    float2 at = last.room.xy + float2(in.uv.x, 1 - in.uv.y) * last.room.zw;
    // The light fades before what is drawn ends, only the edge of the screen may cut it.
    float2 end = last.room.xy + last.room.zw;
    float border = smoothstep(0, 60, min(at.x - last.room.x, end.x - at.x)) * smoothstep(0, 60, end.y - at.y) * (last.room.y > 0.5 ? smoothstep(0, 60, at.y - last.room.y) : 1);
    float most = last.more.x;
    // Light in the air: from what shines, from the place of the hit, and the one that runs along the edge.
    float3 light = glow.sample(s, in.uv).rgb * 0.28 + wide.sample(s, in.uv).rgb * 0.15;
    light += last.light.rgb * last.light.w * exp(-dot(at * float2(1, 1.2), at * float2(1, 1.2)) / 3600);
    float ahead = abs(at.x) - last.wave.x, run = ahead > 0 ? exp(-ahead * ahead / 60) : 0.16 + 0.84 * exp(ahead / last.wave.y);
    light += last.light.rgb * last.wave.z * (run * 2.4 * exp(-at.y * at.y / 3.0) + (ahead > 0 ? exp(-ahead * ahead / 500) : exp(ahead / last.wave.y)) * 0.16 * exp(-at.y / 13));
    light *= border;
    // Over the pieces it is added as light, over the rest of the screen, that nobody knows here, as a colour.
    float3 solid = c.a > 0.002 ? encode(bend(c.rgb / c.a + light, last.more.z, most)) : 0, air = encode(bend(light, 0.6, most)) * 0.85;
    float shadow = wide.sample(s, in.uv - float2(0.0, 9 / last.room.w)).a * last.more.y, veil = saturate(max(air.r, max(air.g, air.b)));
    float3 out = solid * c.a + air * (1 - c.a);
    // No steps in the soft light.
    out += (hash(in.at.xy) - 0.5) / 255 * step(0.0005, max(out.r, max(out.g, out.b)));
    // The light covers a little of what is under it, or it would be a flat white spot on a bright screen.
    return float4(out, 1 - (1 - c.a) * (1 - shadow) * (1 - veil));
}
"""#
}
