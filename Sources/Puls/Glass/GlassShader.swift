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
    float4 more;     // how much of the light the glass shows; how long a subframe is in the slowed time; how much of the lamp the icon had in the hit; where the narrow light is
};

struct Corner {
    packed_float3 place;   // from the middle of the piece
    packed_float3 normal;
    packed_float2 flat;    // in the whole icon
    packed_float3 edge;    // direction to the nearest edge and the distance to it
    float crack;           // how bright the crack along this edge is, 0: it is the border of the icon
    float kind;            // 0 front, 1 back, 2 side
    uint piece;
};

struct Pose {
    float4 place;    // w: how far its corners are from its middle
    float4 turn;
    float4 about;    // chance; how loose it is; when the light at the end comes to it; unused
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

/// While the pieces hang in the air, a thin strip of light goes by. `narrow` is where it stands, from left to right.
static float3 strip(float3 d, float narrow) {
    float past = atan2(d.x, max(d.z, 0.001)) - narrow - d.y * 0.35;
    return exp(-past * past / 0.006) * smoothstep(0.0, 0.25, d.z) * float3(15, 16, 17);
}

constant float3 lampAt = float3(-0.4496, 0.7193, 0.5295);

static float fresnel(float c) { return 0.045 + 0.955 * pow(1 - saturate(c), 5); }

// MARK: Pieces

struct Shard {
    float4 at [[position]];
    float3 world, normal, local;
    float2 flat;
    float3 edge;
    float crack [[flat]], kind [[flat]];
    float4 turn [[flat]], place [[flat]], about [[flat]];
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
    (out.crack = c.crack, out.kind = c.kind);
    (out.turn = pose.turn, out.place = pose.place, out.about = pose.about);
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

/// A piece is clear glass with the paint of the icon on its back. Along a broken edge the paint has come off, and there one looks through.
fragment float4 shardFragment(Shard in [[stage_in]], constant Frame &frame [[buffer(2)]], texture2d<float> picture [[texture(0)]], sampler s [[sampler(0)]]) {
    float thick = frame.slab.x, side = frame.slab.z, chance = in.about.x, loose = in.about.y, broken = in.crack > 0 ? 1 : 0, edge = max(in.edge.z, 0.0), wide = in.place.w;
    // The long cracks run ahead, and none of them runs evenly.
    float2 from = in.flat - frame.hit.xy;
    float behind = frame.time.z - length(from) * (0.88 + 0.24 * noise(normalize(from + 0.001) * 5 + frame.hit.w)) - (1 - in.crack) * 26, open = broken * smoothstep(0, 7, behind);
    float3 normal = normalize(in.normal);
    if (in.kind > 1.5) {
        // A broken side is not even: it has waves like a shell.
        float wave = sin(in.local.z * 0.9 + in.flat.x * 0.30 + chance * 40) + 0.5 * sin(in.local.z * 2.1 - in.flat.y * 0.5 + chance * 17);
        normal += float3(noise(in.flat * 0.35 + chance * 9) - 0.5, noise(in.flat * 0.4 - 7) - 0.5, wave * 0.26) * broken * 0.9;
    } else {
        // The edges are ground a little. As soon as a piece is loose, it reflects something else than the piece beside it.
        normal += float3(in.edge.xy, 0) * pow(saturate(1 - edge / (broken > 0 ? 1.4 : 3.2)), 1.5) * (broken > 0 ? open : frame.more.x) * 1.3;
        normal += float3(cos(chance * 44), sin(chance * 44), 0) * 0.075 * loose;
        normal += float3(noise(in.flat * 0.05 + chance * 30) - 0.5, noise(in.flat * 0.05 + 50 + chance * 30) - 0.5, 0) * 0.10 * loose;
    }
    normal = normalize(normal);
    float3 toEye = normalize(frame.eye.xyz - in.world), n = rotate(in.turn, normal);
    // What is turned away is seen through the piece, from its inside.
    bool isFar = dot(rotate(in.turn, in.normal), toEye) < 0;
    if (dot(n, toEye) < 0) { n = -n; normal = -normal; }
    float facing = saturate(dot(n, toEye));
    float3 inside = refract(rotate(float4(-in.turn.xyz, in.turn.w), -toEye), normal, 1 / 1.5);

    // Where the look through the glass meets the paint, and how far from the broken edge that is.
    float deep = in.local.z - frame.slab.y;
    if (in.kind > 1.5 && inside.z > 0) deep = thick - in.local.z - frame.slab.y;   // first it is thrown back by the front
    float along = min(abs(deep) / max(abs(inside.z), 0.05), in.kind > 1.5 ? wide * 2 : thick * 2);
    float2 slip = inside.xy * along;
    if (in.kind < 1.5) slip *= min(1.0, thick * 0.9 / max(length(slip), 0.001));
    if (in.kind > 0.5 && in.kind < 1.5) slip = 0;
    float left = in.kind > 1.5 ? length(slip) : abs(edge - dot(slip, in.edge.xy));
    float torn = mix(0.5, 2.3, noise(in.flat * 0.28 + chance * 17)) * smoothstep(0.0, 0.06, frame.time.y) * smoothstep(1.0, 9.0, wide);
    float clear = broken * open * smoothstep(torn + 0.35, torn - 0.35, left);
    if (in.kind > 1.5) clear = max(clear, broken * smoothstep(wide * 1.1, wide * 1.7, along));
    float3 colour = look(picture, s, in.flat, slip, side);

    // The faces are a little round for the passing light, so it runs over them and does not just flash.
    float3 domed = normalize(n + rotate(in.turn, float3(in.local.xy / max(wide, 1.0), 0)) * (in.kind < 1.5 ? 0.15 : 0.0));
    float3 light = studio(reflect(-toEye, n)) + strip(reflect(-toEye, domed), frame.more.w);
    float glass = frame.more.x, shine = fresnel(facing) * glass, lamp = saturate(dot(n, lampAt)), solid = 1;
    // As bright as it was when it was whole, and then every piece for itself.
    float lit = min((0.34 + 0.90 * lamp) / (0.34 + 0.90 * frame.more.z), 1.3);
    if (in.kind < 0.5) {
        colour *= mix(1.0, lit, loose);
        shine = mix(shine * 0.8, max(shine, 0.075), loose);
    } else if (in.kind < 1.5) {
        // From behind it is the back of the paint.
        if (!isFar) colour = mix(colour, float3(dot(colour, float3(0.3, 0.6, 0.1))), 0.22) * (0.30 + 0.50 * lamp) + float3(0.006, 0.014, 0.016);
        shine = isFar ? 0 : max(shine, 0.08);
    } else {
        // The paint shines through to the side, and thick glass is a little green.
        colour = colour * exp(-along * float3(0.050, 0.016, 0.022)) * (0.30 + 0.70 * lamp) + float3(0.008, 0.024, 0.024);
        shine = max(shine, 0.10 + 0.06 * broken);
        solid = mix(1.0, 0.86, broken);
    }
    if (isFar && in.kind != 1) {
        solid = in.kind < 0.5 ? 0.0 : 0.30 * broken + (1 - broken);
        shine *= 0.6;
    }
    // Clear glass: a little of the colder light from behind it.
    float3 through = float3(0.05, 0.085, 0.09) + studio(refract(-toEye, n, 1 / 1.25)) * 0.07;
    colour = mix(colour * solid, through, clear);
    solid = mix(solid, 0.26, clear);

    float3 glint = light * shine * frame.eye.w;
    // Cracks catch the light while they are fresh, and broken edges keep some of it: the ones that are turned to the lamp more than the others.
    float fresh = exp(-max(0.0, behind) / 80) * exp(-frame.time.y * 9) * mix(0.16, 1.0, smoothstep(0.35, 1.0, in.crack)), caught = 0.25 + 0.95 * saturate(dot(rotate(in.turn, float3(in.edge.xy, 0)), float3(-0.55, 0.83, 0)));
    float line = exp(-edge / max(mix(0.28, 0.42, in.crack), fwidth(edge) * 0.6)), beside = exp(-(edge - 1.1) * (edge - 1.1) / 0.35);
    glint += (line * (0.34 * caught * loose + 1.7 * fresh) + exp(-edge / 2.4) * 0.15 * fresh) * open * float3(0.86, 0.97, 1.0) * (isFar ? 0.45 : 1.0);
    if (in.kind < 0.5) colour *= 1 - beside * open * 0.38;

    // At the end a light comes by and takes the piece along, from one side to the other.
    float since = frame.time.w - in.about.z;
    if (since > -0.05) {
        float way = in.place.x < 0 ? -1 : 1, across = (in.world.x - in.place.x) * way / max(wide, 1.0) + (noise(in.flat * 0.22 + chance * 20) - 0.5) * 0.7;
        float rest = across - mix(-1.5, 1.5, saturate(since / 0.12));
        if (since > 0 && rest < 0) discard_fragment();
        glint += exp(-max(rest, 0.0) * 5) * smoothstep(-0.05, 0.02, since) * (frame.colour.rgb * 1.4 + 0.35);
    }
    return float4(colour * (1 - shine) + glint, solid);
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
    float size = mix(0.35, 1.6, pow(e, 3.0)) * (1 + frame.hit.z * 0.00012), spin = t * mix(6, 34, c) + a * 6.28;
    float4 q = float4(normalize(float3(b - 0.5, d - 0.5, e - 0.5) + 0.001) * sin(spin / 2), cos(spin / 2));
    float2 shape = float2(corner == 0 ? -1.0 : corner == 1 ? 1.0 : (a - 0.5), corner == 2 ? 1.3 : -0.7);
    // The tip is already where the next subframe begins, so what flies fast is a line and not a row of dots.
    float3 p = corner == 2 ? next.place : now.place, n = rotate(q, float3(0, 0, 1)), look = normalize(p - frame.eye.xyz);
    float life = saturate(1 - t / mix(0.55, 2.1, d)) * smoothstep(0.0, 0.004, t);
    float3 colour = picture.sample(s, float2(0.3 + 0.4 * b, 0.3 + 0.4 * c), level(3)).rgb, light = studio(reflect(look, dot(n, look) > 0 ? -n : n)) * 0.32 * frame.eye.w;
    float solid = 0.6 * life * now.rest;
    Splinter out;
    out.at = life > 0 ? project(p + rotate(q, float3(shape * size, 0)), frame) : float4(0, 0, -1, 1);
    out.colour = float4(mix(float3(0.45, 0.56, 0.60), colour, step(0.5, a)) * solid + light * life * mix(0.4, 1.0, now.rest), solid);
    out.place = shape;
    return out;
}

fragment float4 dustFragment(Splinter in [[stage_in]]) { return in.colour; }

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
    float2 from = at * float2(1, 1.2);
    light += last.light.rgb * last.light.w * (exp(-dot(from, from) / 330) * 1.3 + exp(-dot(from, from) / 3600) * 0.32);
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
