// Full-resolution, after lighting and before game overlays. p = mode, manual
// distance, aperture strength, sharp band. r.x is the main camera's look-at range.
float invDistance(float d) {
    return (1.0-d) / scene.projection.z + d / scene.projection.w;
}

float probe(ivec2 size, vec2 uv) {
    ivec2 p = clamp(ivec2(uv*vec2(size)),ivec2(0),size-1);
    return invDistance(texelFetch(sceneDepth,p,0).r);
}

float lensDistance(ivec2 size) {
    if (scene.p.x > 1.5) return scene.p.y;
    // The camera tracks the hunter even when a weapon, particle or NPC crosses
    // the reticle. Some event cameras instead store a unit direction as target.
    float target = scene.r.x;
    if (target > max(40.0,scene.projection.z) && target < min(20000.0,scene.projection.w)) return target;
    float a = probe(size,vec2(0.48,0.63));
    float b = probe(size,vec2(0.50,0.60));
    float c = probe(size,vec2(0.52,0.63));
    float median = max(min(a,b),min(max(a,b),c));
    return median > 1.0/12000.0 && median < 1.0/40.0 ? 1.0/median : 500.0;
}

vec4 relink_filter(ivec2 at) {
    int mode = int(scene.q.x);
    if (mode != 0 && mode != 3) return vec4(0.0);
    ivec2 size = textureSize(inputImage,0);
    int mid = size.x/2;
    if (mode == 3 && at.x < mid) return vec4(0.0);
    bool split = mode == 3 || scene.sun.w > 1.5 || (scene.sun.w > 0.5 && scene.q.w > 0.5);

    float raw = texelFetch(sceneDepth,at,0).r;
    if (raw <= 0.0) return vec4(0.0);
    float focus = lensDistance(size);
    float rel = focus * invDistance(raw);
    // Signed circle of confusion in inverse depth, with an adjustable in-focus
    // interval. Keep close foreground blur gentler than background separation.
    float band = clamp(scene.p.w,0.05,0.80);
    float coc = max(0.0,abs(1.0-rel)-band);
    coc = min(1.0,coc * (rel > 1.0 ? 0.80 : 1.0/(1.0-band)));
    float aperture = scene.p.z * (7.0/1080.0) * float(size.y);
    float radius = coc * aperture;
    // A manually defocused foreground should spread past its geometric outline.
    // An in-focus hunter in automatic mode never needs this extra gather.
    bool manual = scene.p.x > 1.5;
    bool foreground = rel > 1.0 + band;
    bool overlap = manual && aperture > 1.0 && (!foreground || radius < 0.40);
    if (!overlap && radius < 0.40) return vec4(0.0);

    vec2 lo = vec2(0.5), hi = vec2(size)-0.5;
    if (split) {
        if (at.x < mid) hi.x = float(mid)-0.5;
        else lo.x = float(mid)+0.5;
    }
    vec2 center = vec2(at)+0.5;
    vec2 pixel = 1.0/vec2(size);
    // Disk gather. Rotate a fixed pattern per pixel, never per frame.
    int count = scene.q.y < 0.5 ? 10 : (scene.q.y < 1.5 ? 20 : 32);
    int taps = radius < 0.40 ? 0 : radius < 2.5 ? min(count,10) : count;
    float phase = 6.2831853*fract(52.982*fract(dot(center,vec2(0.06711056,0.00583715))));
    vec2 dir = vec2(cos(phase),sin(phase));
    const mat2 turn = mat2(-0.73736888,0.67549029,-0.67549029,-0.73736888);
    vec3 sum = texelFetch(inputImage,at,0).rgb;
    float weights = 1.0;
    for (int i=0; i<taps; ++i) {
        float t = (float(i)+0.5)/float(taps);
        vec2 uv = clamp(center + dir*(radius*sqrt(t)),lo,hi)*pixel;
        dir = turn*dir;
        // Check the whole bilinear colour footprint. A distant tap must not
        // pick up a sharp foreground silhouette, even at subpixel boundaries.
        vec4 d = textureGather(sceneDepth,uv,0);
        float nearest = min(min(d.x,d.y),min(d.z,d.w));
        float farthest = max(max(d.x,d.y),max(d.z,d.w));
        float other = focus * invDistance(rel < 1.0 ? nearest : farthest);
        float crossEdge = rel < 1.0 ? other-rel : (rel-other)/rel;
        if (manual && foreground) crossEdge = 0.0;
        float w = (1.0-smoothstep(0.055,0.22,crossEdge))*(1.0-0.30*t);
        sum += textureLod(inputImage,uv,0.0).rgb*w;
        weights += w;
    }
    float blend = smoothstep(0.40,1.45,radius);
    vec4 layer = vec4(sum*(blend/weights),blend);
    if (!overlap) return layer;

    // A near surface contributes only where its own blur disk covers this pixel.
    // Gather in premultiplied colour to preserve thin weapons over distant details.
    vec4 front = vec4(0.0);
    for (int i=0; i<count; ++i) {
        float t = (float(i)+0.5)/float(count);
        vec2 uv = clamp(center + dir*(aperture*sqrt(t)),lo,hi)*pixel;
        dir = turn*dir;
        float depth = textureLod(sceneDepth,uv,0.0).r;
        float c = clamp((focus*invDistance(depth)-1.0-band)*0.80,0.0,1.0);
        float w = depth > 0.0 ? smoothstep(t-0.015,t+0.015,c*c) : 0.0;
        front += vec4(textureLod(inputImage,uv,0.0).rgb,1.0)*w;
    }
    front /= float(count);
    return front + layer*(1.0-front.a);
}
