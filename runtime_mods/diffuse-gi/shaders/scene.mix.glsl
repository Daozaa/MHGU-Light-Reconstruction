// Joint bilateral reconstruction. Depth comes from the full-resolution surface.
float rawZ(ivec2 p) { return texelFetch(sceneDepth,p,0).r; }

// Hardware depth is affine on a projected triangle. Compare taps to the local
// plane so a grazing floor can still use the whole kernel without blurring silhouettes.
float gradient(ivec2 p, ivec2 axis, ivec2 limit, float z) {
    float a = z - rawZ(max(p-axis,ivec2(0)));
    float b = rawZ(min(p+axis,limit)) - z;
    return abs(a) < abs(b) ? a : b;
}

const vec3 luma = vec3(0.2126,0.7152,0.0722);
vec3 texel(ivec2 p) { return texelFetch(sceneColor,p,0).rgb*2.1; }

// Compare the pixel to two scales of nearby color on the same surface.
// A bounded log-like difference cannot paint a bright fringe against the sky.
void detailTap(ivec2 q, ivec2 limit, float depth, float nz, float lum,
               inout float total, inout float weight) {
    q = clamp(q,ivec2(0),limit);
    float dz = abs(rawZ(q)-depth)/nz;
    float w = 1.0-smoothstep(0.004,0.022,dz);
    float ref = dot(texel(q),luma);
    float diff = (lum-ref)/(0.10+lum+ref);
    total += w*clamp(diff,-0.34,0.34);
    weight += w;
}

float detailAt(ivec2 p, ivec2 limit, float depth, float nz, float lum) {
    float total = 0.0, weight = 1.0;
    float radius = max(1.0,float(limit.y+1)/1600.0);
    int a = int(round(radius*3.0)), b = int(round(radius*10.0));
#define DETAIL(X,Y) detailTap(p+ivec2(X,Y),limit,depth,nz,lum,total,weight)
    DETAIL(a,0); DETAIL(0,a); DETAIL(-a,0); DETAIL(0,-a);
    DETAIL(b,b); DETAIL(-b,b); DETAIL(-b,-b); DETAIL(b,-b);
#undef DETAIL
    return total/weight;
}

// Use the same optical depth for the scene and its distant background.
// Beyond the local lighting range the transmittance converges monotonically,
// including sky geometry drawn at the far plane.
vec3 atmosphere(vec3 color, float z, vec3 dir) {
#ifdef RELINK_ENVIRONMENT
    if (localLight()) {
        float height = dot(dir,scene.up.xyz);
        float horizon = 1.0-smoothstep(0.03,0.52,abs(height));
        float mist = canopy();
        float density = (1.0+1.18*mist)*mix(0.70,1.22,horizon);
        float range = max(z-475.0,0.0)*density/3650.0;
        float fog = scene.s.x*(1.0-exp2(-range))*(1.17+0.65*mist);
        // Distant sky receives less extinction than terrain. No discontinuity
        // at the far-lighting cut, where we stop evaluating material detail.
        fog *= 1.0-0.65*smoothstep(10500.0,30000.0,z);
        float sun = pow(max(0.0,dot(dir,zoneSun(worldToView(env.key.xyz)))),6.0);
        vec3 tint = mix(hazeTint(),keyTint()*0.86,0.34*sun);
        if (scene.t.x>=1.5 && scene.t.x<2.5) tint *= vec3(1.22,0.79,0.66);
        return mix(color,tint/2.1,clamp(fog,0.0,0.55));
    }
#endif
    float opticalDepth = max(0.0,z-820.0)/4350.0;
    float air = clamp(scene.s.x,0.0,0.35)*(1.0-exp2(-opticalDepth));
    bool dusk = scene.t.x>=1.5 && scene.t.x<2.5;
    vec3 haze = dusk ? vec3(0.94,0.55,0.43) : vec3(0.64,0.75,0.86);
    return mix(color,haze/2.1,air);
}

// Incoming color has baked light and the game applies exposure and bloom
// later. Introduce directional separation around that existing light level.
vec3 relight(ivec2 p, ivec2 limit, float depth, float nz, vec4 fit, vec3 indirect, float ao, float shadow) {
    vec3 original = texelFetch(sceneColor,p,0).rgb;
    float z = scene.projection.z/nz;
    if (depth<=0.0) return original;
    // Only distant, very bright clouds need spare headroom for the game's
    // second exposure. Preserve the hue and leave the rest of the sky alone.
    float distant = smoothstep(6800.0,13500.0,z);
    float cloudLum = dot(original,luma)*2.1;
    const float knee = 0.83;
    float excess = max(0.0,cloudLum-knee);
    float cloud = (knee+excess/(1.0+6.5*excess))/max(knee,cloudLum);
    original *= mix(1.0,cloud,distant*min(1.0,scene.r.x));
    vec2 xy = ((vec2(p)+0.5)*2.0/vec2(limit+1)-1.0)*scene.projection.xy;
    vec3 V = normalize(vec3(-xy,-1.0));
    if (depth>=0.999999 || z>18000.0) return atmosphere(original,z,-V);
    vec3 N = fit.xyz*inversesqrt(max(dot(fit.xyz,fit.xyz),1e-7));
    vec3 up = scene.up.xyz;
    bool warm = scene.t.x<0.5, clear = scene.t.x>=0.5 && scene.t.x<1.5;
    bool dusk = scene.t.x>=1.5 && scene.t.x<2.5;
    vec3 k = scene.sun.xyz + up*(clear ? 0.31 : (dusk ? -0.36 : 0.0));
    vec3 L = normalize(k);
#ifdef RELINK_ENVIRONMENT
    if (localLight()) L = zoneSun(k);
#endif
    vec3 base = original*2.1;
    float lum = dot(base,luma);
    float peak = max(base.r,max(base.g,base.b));
    float surface = 1.0-smoothstep(3400.0,9200.0,z);
    float confidence = fit.w*smoothstep(0.40,0.91,length(fit.xyz));
    float level = clamp(scene.t.y,0.0,1.5)*surface*confidence;
    float contrast = clamp(scene.r.x,0.0,2.0)*surface;
    float detail = scene.t.w>0.0 && surface>0.0 ? scene.t.w*surface*detailAt(p,limit,depth,nz,lum) : 0.0;

    float sky = clamp(dot(N,up),-1.0,1.0);
    float ndl = dot(N,L);
    float key = smoothstep(-0.26,1.0,ndl);
    float vis = 1.0-shadow;
    vec3 sunColor = warm ? vec3(1.08,1.0,0.89) : (dusk ? vec3(1.26,0.79,0.52) : vec3(1.0));
    vec3 skyColor = warm ? vec3(0.94,0.98,1.06) : (dusk ? vec3(0.79,0.76,1.02) :
                    (clear ? vec3(0.93,0.98,1.06) : vec3(1.0)));
#ifdef RELINK_ENVIRONMENT
    if (localLight()) {
        float factor = outdoors()*min(env.light.y,1.45);
        float cool = (1.0-smoothstep(0.07,0.47,lum))*0.50 + (1.0-vis*key)*0.50;
        skyColor *= mix(vec3(1),skyTint(),factor*(0.23+0.77*cool));
        sunColor *= mix(vec3(1),keyTint(),factor*(dusk ? 0.52 : 1.0));
    }
#endif
    // Preserve the game's white point. Lit peaks have less room for added
    // light, and a bright painted material stays legible when facing away.
    float white = smoothstep(0.52,1.05,lum);
    float face = 0.54+0.46*smoothstep(0.035,0.35,lum);
    vec3 ambient = skyColor*(0.72+0.035*sky);
    vec3 gain = (ambient+sunColor*(0.68*key*vis)-1.0)*level*face;
    gain *= 1.0-0.63*white;
    // Broad flat ground already has a strong sky term in GU. Its grazing
    // angle otherwise amplifies the sun, rim and local-contrast boosts together.
    float floorMask = smoothstep(0.72,0.98,sky)*confidence;
    gain -= vec3(shadow*0.15);
    gain -= floorMask*max(gain,vec3(0.0))*0.86;
    float separation = smoothstep(0.12,0.68,lum)-0.54;
    separation -= floorMask*smoothstep(0.27,0.68,lum)*0.69;
    gain += vec3(0.26*contrast*separation+detail);
    // An already dark albedo can still carry color (painted chests,
    // cloth, lacquer). Limit how much secondary lighting can bury it.
    float painted = smoothstep(0.13,0.34,peak-min(base.r,min(base.g,base.b)));
    float shade = (0.62+0.38*smoothstep(0.065,0.44,lum))*(1.0-0.72*painted);
    gain = max(vec3(0.20),1.0+max(gain,vec3(0.0))+shade*min(gain,vec3(0.0)))*(1.0-0.72*ao);

    float ndv = clamp(dot(N,V),0.0,1.0);
    float rim = pow(1.0-ndv,3.5);
    float chroma = (peak-min(base.r,min(base.g,base.b)))/max(peak,0.05);
    float smoothMat = 1.0-smoothstep(0.12,0.55,chroma);
    float exponent = 20.0;
#ifdef RELINK_ENVIRONMENT
    if (localLight() && env.material.x>0.0) {
        float damp = canopy()*(1.0-floorMask)*smoothMat*(1.0-smoothstep(0.14,0.39,lum));
        float textureContrast = min(1.0,abs(detail)*21.0);
        float finish = clamp(0.32 + damp*0.58 - 0.23*textureContrast - 0.18*floorMask,0.0,1.0);
        exponent *= mix(1.0,0.54+1.98*finish,env.material.x);
        smoothMat = clamp(smoothMat + env.material.x*(0.36*damp-0.42*textureContrast),0.0,1.0);
    }
#endif
    float spec = pow(clamp(dot(N,normalize(L+V)),0.0,1.0),exponent);
    vec3 shine = sunColor*(vis*max(ndl,0.0))*(spec*(0.045+0.17*smoothMat)+rim*0.045)
               + skyColor*(rim*max(sky,0.0)*(0.012+0.04*smoothMat));
    shine *= level*(1.0-0.90*floorMask)*(1.0-ao)*smoothstep(0.05,0.34,lum);

    vec3 c = max(vec3(0.0),base*gain+indirect+shine);
    // Only roll off ADDED light. Never force the source below a fixed ceiling.
    float extra = max(0.0,max(c.r,max(c.g,c.b))-peak);
    vec3 delta = c-base;
    float headroom = 1.0-smoothstep(0.52,1.08,peak);
    c = base+min(delta,vec3(0.0))+max(delta,vec3(0.0))*headroom/(1.0+1.35*extra);

    return atmosphere(c/2.1,z,-V);
}

void accumulateTap(ivec2 at, ivec2 tap, ivec2 p, float z, float nz, float sigma, vec2 slope,
                   float spatial, bool composite, inout vec4 sum, inout vec4 normals,
                   inout float weights, inout float visibilityLoss) {
    vec2 dp = vec2(p-at);
    float dz = (rawZ(p)-z-clamp(dot(slope,dp),-0.06*nz,0.06*nz))/sigma;
    float w = exp2(-spatial*dot(dp,dp) - 0.8*dz*dz);
    vec4 sampleGI = texelFetch(inputImage,tap,0);
    if (composite) {
        normals += texelFetch(sceneNormals,tap,0)*w;
        float ao = floor(sampleGI.a/64.0);
        visibilityLoss += (sampleGI.a - 64.0*ao)*(w/63.0);
        sampleGI.a = ao/31.0;
    }
    sum += sampleGI*w;
    weights += w;
}

vec4 relink_filter(ivec2 at) {
    ivec2 limit = textureSize(sceneDepth,0)-1;
    int mode = scene.q.x==0.0 && scene.sun.w>1.5 ? 10 : int(scene.q.x);
    if (mode == 3 && at.x < (limit.x+1)/2) return vec4(0);
    float z = rawZ(at);
    float nz = max(1.0 - z*(1.0 - scene.projection.z/scene.projection.w), 1e-7);
    // Empty and distant background needs no bilateral lighting reconstruction.
    if ((mode==0 || mode==3 || mode==10) && (z<=0.0 || z>=0.999999 || scene.projection.z>18000.0*nz))
        return vec4(relight(at,limit,z,nz,vec4(0.0),vec3(0.0),0.0,0.0),1.0);
    vec2 slope = vec2(gradient(at,ivec2(1,0),limit,z),gradient(at,ivec2(0,1),limit,z));
    float sigma = max(4e-7,nz * max(0.0025, 6.0*scene.projection.y/float(limit.y+1)));
    vec4 sum = vec4(0.0);
    vec4 normals = vec4(0.0);
    float weights = 0.0;
    float visibilityLoss = 0.0;
    bool composite = mode==0 || mode==3 || mode==10;
    ivec2 end = textureSize(inputImage,0)-1;
    bool rtSplit = scene.q.w>0.5 && scene.sun.w>0.5 && mode==0;
    bool split = rtSplit || mode==10;
    int center = (limit.x+1)/2;
    bool denoise = (!rtSplit || at.x>=center) && scene.q.w > 0.5 && (mode == 6 || mode == 7 || mode == 10 || mode <= 3);
    int r = (scene.q.y < 0.5 ? 1 : 2) + (denoise ? 1 : 0);
    float spatial = denoise ? 0.061 : 0.105;
    // Even in split mode the interior is safe when the entire footprint
    // is on one side. hi and the split are full-res, lo is half-res.
    ivec2 anchor = at>>1;
    ivec2 lo = anchor-r, hi = (anchor+r)*2+1;
    bool interior = all(greaterThanEqual(lo,ivec2(0))) && all(lessThanEqual(hi,limit)) &&
                    (!split || (at.x<center ? hi.x<center : lo.x*2+1>=center));
    // Keep the per-tap order while choosing the kernel just once per pixel.
    if (interior && composite) {
#define COL(X) accumulateTap(at,row+ivec2(X,0),row*2+ivec2(2*(X)+1,1),z,nz,sigma,slope,spatial,true,sum,normals,weights,visibilityLoss)
#define ROW3 COL(-1); COL(0); COL(1)
#define ROW5 COL(-2); ROW3; COL(2)
        if (r==2) {
            for (int y=-2;y<=2;y++) {
                ivec2 row = anchor+ivec2(0,y);
                ROW5;
            }
        } else if (r==3) {
            for (int y=-3;y<=3;y++) {
                ivec2 row = anchor+ivec2(0,y);
                COL(-3); ROW5; COL(3);
            }
        } else {
            for (int y=-1;y<=1;y++) {
                ivec2 row = anchor+ivec2(0,y);
                ROW3;
            }
        }
#undef ROW5
#undef ROW3
#undef COL
    } else {
        for (int y=-r; y<=r; y++) {
            for (int x=-r; x<=r; x++) {
                ivec2 tap = anchor+ivec2(x,y);
                tap = clamp(tap,ivec2(0),end);
                ivec2 p = min(tap*2+1,limit);
                if (split && (p.x<center)!=(at.x<center)) continue;
                accumulateTap(at,tap,p,z,nz,sigma,slope,spatial,composite,sum,normals,weights,visibilityLoss);
            }
        }
    }
    vec4 gi = sum / max(weights,0.12);
#ifdef RELINK_BAKED_PROBES
    if (mode == 8 || mode == 9) return vec4(gi.rgb,1.0);
#endif
    if (mode == 1) return vec4(gi.rgb*4.0,1.0);
    if (mode == 2) return vec4(vec3(min(0.42,1.10*gi.a)),1.0);
    if (mode == 4) return vec4(gi.rgb*0.35,1.0);
    if (mode == 5) return vec4(gi.rgb*6.0,1.0);
    if (mode == 6) return vec4(sqrt(max(gi.rgb,vec3(0.0)))*1.8,1.0);
    if (mode == 7) return vec4(vec3(min(0.42,0.48*gi.a)),1.0);
    float shadow = visibilityLoss/max(weights,0.12);
    return vec4(relight(at,limit,z,nz,normals/max(weights,0.12),gi.rgb,gi.a,shadow),1.0);
}
