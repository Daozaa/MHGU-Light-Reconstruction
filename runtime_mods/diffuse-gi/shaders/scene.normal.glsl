// Fit a local plane to projected inverse depth, with independent one-sided
// support on eight spokes. Accumulate one slope per direction. A silhouette
// stops that spoke without forcing the other side back to one triangle.
vec4 relink_filter(ivec2 pixel) {
    ivec2 size = textureSize(sceneDepth,0), limit = size-1;
    ivec2 p = min(pixel*2+1,limit);
    float raw = texelFetch(sceneDepth,p,0).r;
    if (raw>=0.999999 || raw<=0.0) return vec4(0.0);
    float k = 1.0-scene.projection.z/scene.projection.w;
    float invZ = max(1.0-raw*k,1e-7);
    vec2 pitch = 2.0*scene.projection.xy/vec2(size);
    vec2 xy = (vec2(p)+0.5)*pitch-scene.projection.xy;
    vec3 view = normalize(vec3(-xy,-1.0));
    float width = clamp(scene.t.w,0.0,2.0)*float(size.y)/1600.0;
    const ivec2 axes[8] = ivec2[8](ivec2(1,0),ivec2(1,1),ivec2(0,1),ivec2(-1,1),
        ivec2(-1,0),ivec2(-1,-1),ivec2(0,-1),ivec2(1,-1));
    const float rings[5] = float[5](1.0, 3.0, 7.0, 14.0, 25.0);
    const float weights[5] = float[5](0.12,0.24,0.53,0.86,1.0);
    vec3 M = vec3(0.0); // xx, xy, yy
    vec2 B = vec2(0.0);
    int count = scene.q.y<0.5 ? 4 : 8;
    for (int j=0;j<count;j++) {
        ivec2 axis = axes[count==4 ? j*2 : j];
        vec2 delta = vec2(axis)*pitch;
        float pitchLen = length(delta);
        vec2 u = delta/pitchLen;
        float extent = width*inversesqrt(float(dot(vec2(axis),vec2(axis))));
        float prevR = 0.0, prevH = 0.0, slope = 0.0;
        float total = 0.0, support = 0.0, coverage = 1.0;
        for (int i=0;i<5;i++) {
            float r = i==0 ? 1.0 : round(rings[i]*extent);
            if (r<=prevR) continue;
            ivec2 q = p+axis*int(r);
            if (any(lessThan(q,ivec2(0))) || any(greaterThan(q,limit))) break;
            float depth = texelFetch(sceneDepth,q,0).r;
            if (depth>=0.999999 || depth<=0.0) break;
            float h = (depth-raw)*k/invZ;
            float local = (h-prevH)/((r-prevR)*pitchLen);
            // Accept gradual curvature or a continuous grazing plane. Reject
            // sudden jumps in relative depth and folds into another surface.
            if (i==0) {
                coverage = 1.0-smoothstep(5.0,14.0,abs(local));
            } else {
                float bend = abs(local-slope)*inversesqrt(1.0+slope*slope);
                coverage *= 1.0-smoothstep(0.36,1.18,bend);
            }
            coverage *= 1.0-smoothstep(0.035,0.095,abs(h));
            if (coverage<0.01) break;
            slope = h/(r*pitchLen);
            float w = weights[i]*coverage;
            total += w*slope;
            support += w;
            prevR = r;
            prevH = h;
        }
        if (support<=0.0) continue;
        float weight = min(1.0,support*0.82);
        M += weight*u.xxy*u.xyy;
        B += u*(weight*total/support);
    }
    float det = M.x*M.z-M.y*M.y;
    if (det<0.0001) return vec4(view,0.0);
    vec2 g = (M.zx*B-M.y*B.yx)/det;
    vec3 N = normalize(vec3(g,-1.0-dot(g,xy)));
    float support = sqrt(max(det,0.0))*2.0/float(count);
    float valid = smoothstep(0.02,0.43,support/max(0.098,min(1.0,2.8*width)));
    return vec4(N,valid);
}
