#define RELINK_FILTER_OPAQUE 1
// Directional horizon integration. All distances below are in GU view space.
// View Z is positive away from the camera. The normal of a front-facing plane is -Z.
float viewZ(float d) {
    float n = scene.projection.z, f = scene.projection.w;
    return n / max(1.0 - d * (1.0 - n / f), 1e-7);
}

vec3 unproject(ivec2 p, vec2 scale, float z) {
    return vec3((vec2(p) + 0.5) * scale - scene.projection.xy, 1.0) * z;
}

vec3 positionAt(ivec2 p, vec2 scale) {
    return unproject(p, scale, viewZ(texelFetch(sceneDepth, p, 0).r));
}

// Only borrow the emitter normal if its half-resolution representative
// belongs to the same surface. Thin details retain the game's shading.
vec3 normalAt(ivec2 p, vec3 center, vec2 scale, ivec2 limit) {
    ivec2 q = min(p|ivec2(1),limit);
    vec4 m = texelFetch(sceneNormals,p>>1,0);
    float dz = abs(positionAt(q,scale).z-center.z)/center.z;
    return m.xyz*(1.0-smoothstep(0.002,0.009,dz))*m.w;
}

float noise(vec2 p) {
    return fract(52.9829189 * fract(dot(p, vec2(0.06711056,0.00583715))));
}

const vec3 Y = vec3(0.2126,0.7152,0.0722);

vec2 projectUV(vec3 p) {
    return 0.5 + 0.5 * p.xy / (p.z * scene.projection.xy);
}
// Only the final reflection hit needs the smooth fade. Marching rays
// just test whether the edge weight is nonzero.
bool outside(vec2 uv) {
    return any(lessThanEqual(uv,vec2(0))) || any(greaterThanEqual(uv,vec2(1)));
}
float edgeWeight(vec2 uv) {
    vec2 d = min(uv,1.0-uv);
    return smoothstep(0.0,0.065,min(d.x,d.y));
}
vec3 keyLight() {
    vec3 k = scene.sun.xyz + scene.up.xyz * (scene.t.x<0.5 || scene.t.x>2.5 ? 0.0 : (scene.t.x<1.5 ? 0.31 : -0.36));
#ifdef RELINK_ENVIRONMENT
    if (localLight()) return zoneSun(k);
#endif
    return normalize(k);
}
vec3 colorAt(ivec2 at) { return clamp(texelFetch(inputImage,at,0).rgb*2.1,0.0,1.55); }

// Find the first front-to-back crossing. Reject discontinuities wider than the
// estimated thickness, then refine in view space instead of interpolating depth.
vec4 reflection(vec3 P, vec3 N, vec3 base, ivec2 size, float phase) {
    if (scene.s.w < 0.5 || scene.q.z <= 0.0) return vec4(0.0);
    vec3 V = normalize(P), R = reflect(V,N);
    float grazing = 1.0 - clamp(-dot(V,N),0.0,1.0);
    float rough = clamp(scene.r.y,0.0,1.0);
    float saturation = max(base.r,max(base.g,base.b)) - min(base.r,min(base.g,base.b));
    float gloss = 1.0 - 0.79*smoothstep(0.08,0.44,saturation);
#ifdef RELINK_ENVIRONMENT
    if (localLight() && env.material.x > 0.0) {
        // Matte ground, foliage and damp dim rock. These broad priors never
        // grant a pixel a water or leaf shader, only modify specular width.
        float levelGround = smoothstep(0.65,0.96,dot(N,scene.up.xyz));
        float damp = canopy()*(1.0-levelGround)*(1.0-smoothstep(0.11,0.41,dot(base,Y)))*gloss;
        float dry = (0.26*levelGround+0.12*(1.0-gloss))*(1.0-damp);
        rough = clamp(rough+env.material.x*(dry-0.13*damp),0.01,1.0);
    }
#endif
    float fresnel = 0.095 + 0.72*pow(grazing,3.5);
    float gain = scene.q.z * fresnel * gloss * (1.0-0.84*rough) * smoothstep(-0.2,0.26,R.z);
    if (gain < 0.007) return vec4(0.0);
    int steps = scene.q.y < 0.5 ? 12 : (scene.q.y < 1.5 ? 22 : 34);
    float range = min(1700.0,1.65*P.z);
    float bias = max(0.75,0.003*P.z);
    vec3 origin = P + N*bias;
    float prev = 0.0;
    for (int i=0; i<steps; ++i) {
        float stepT = (float(i)+0.6+0.4*phase)/float(steps);
        float t = 2.0*bias + range*stepT*stepT;
        vec3 Q = origin + R*t;
        vec2 uv = projectUV(Q);
        if (outside(uv) || Q.z <= scene.projection.z) break;
        float gap = Q.z - viewZ(texelFetch(sceneDepth,ivec2(uv*vec2(size)),0).r);
        if (gap < 0.0) { prev = t; continue; }
        if (prev == 0.0) break;
        for (int k=0; k<5; ++k) {
            float mid = 0.5*(prev+t);
            Q = origin + R*mid;
            ivec2 p = clamp(ivec2(projectUV(Q)*vec2(size)),ivec2(0),size-1);
            if (Q.z > viewZ(texelFetch(sceneDepth,p,0).r)) t = mid; else prev = mid;
        }
        Q = origin + R*t;
        uv = projectUV(Q);
        ivec2 hit = clamp(ivec2(uv*vec2(size)),ivec2(0),size-1);
        vec2 scale = 2.0*scene.projection.xy/vec2(size);
        vec3 S = positionAt(hit,scale);
        float thickness = max(3.0,0.021*Q.z);
        float confidence = 1.0-smoothstep(0.12*thickness,thickness,abs(S.z-Q.z));
        confidence *= smoothstep(3.0*bias,12.0*bias,t) * (1.0-smoothstep(0.55,1.0,t/range));
        confidence *= smoothstep(-0.05,0.22,-dot(normalAt(hit,S,scale,size-1),R)) * edgeWeight(uv);
        if (confidence == 0.0) return vec4(0.0);
        vec3 c = colorAt(hit)*2.0;
        float blur = min(0.018,0.06*rough*rough*t/Q.z)*float(size.y);
        float a = phase*6.283185;
        vec2 axis = vec2(cos(a),sin(a))*blur;
        for (int k=0; k<4; ++k) {
            c += colorAt(clamp(hit+ivec2(round(axis)),ivec2(0),size-1));
            axis = vec2(-axis.y,axis.x);
        }
        float weight = min(0.65,gain*confidence);
        return vec4(c*(weight/6.0),weight);
    }
    return vec4(0.0);
}

// A short screen-space shadow ray toward a light fixed in world space.
float contactShadow(vec3 P, vec3 N, ivec2 size, float phase) {
    vec3 L = keyLight();
    float facing = smoothstep(0.12,0.65,dot(N,L));
    if (scene.r.w <= 0.0 || facing == 0.0) return 0.0;
    float reach = min(126.0,0.17*P.z);
    int count = scene.q.y < 0.5 ? 5 : 9;
    float shade = 0.0;
    for (int i=0; i<count; ++i) {
        float t = (float(i)+0.4+0.6*phase)/float(count);
        vec3 Q = P + N*(0.002*P.z) + L*(reach*t);
        vec2 uv = projectUV(Q);
        if (outside(uv)) break;
        float dz = Q.z-viewZ(texelFetch(sceneDepth,ivec2(uv*vec2(size)),0).r);
        float block = smoothstep(0.001*P.z,0.005*P.z,dz)*(1.0-smoothstep(0.26,0.72,dz/reach));
        shade = max(shade,block*(1.0-t*t));
    }
    return shade*facing*scene.r.w;
}

vec3 glow(ivec2 at, ivec2 size, float phase) {
    vec3 sum = vec3(0.0);
    float a = 6.283185*phase;
    vec2 v = vec2(cos(a),sin(a));
    int count = scene.q.y < 0.5 ? 6 : 12;
    for (int i=0; i<count; ++i) {
        float r = (float(i)+0.5)/float(count);
        ivec2 offset = ivec2(round(v*(0.036*float(size.y)*r*r+1.0)));
        vec3 src = colorAt(clamp(at+offset,ivec2(0),size-1));
        sum += src*smoothstep(0.84,1.22,dot(src,Y));
        v = vec2(-0.73737*v.x-0.67549*v.y,0.67549*v.x-0.73737*v.y);
    }
    return sum*(scene.r.z/float(count));
}

#ifdef RELINK_RAY_QUERY
// Soft key-light visibility over the reconstructed mesh, much longer than
// the screen-space contact trace. A finite cone gives a widening penumbra.
float rayShadow(vec3 P, vec3 N, vec3 L, float seed, float phase) {
    float bias = max(0.80, P.z*0.0025);
    float reach = min(1350.0, 0.92*P.z+240.0);
    if (dot(N,L)<0.015 || bias>=reach || scene.t.z<=0.0) return 0.0;
    vec3 x = normalize(cross(L,scene.up.xyz)), y = cross(x,L);
    int count = scene.q.y < 0.5 ? 1 : (scene.q.y < 1.5 ? 3 : 5);
    float sum = 0.0;
    for (int i=0; i<count; ++i) {
        float a = 6.2831853*(seed+float(i)*0.381966);
        float r = 0.060*sqrt((float(i)+phase)/float(count));
        vec3 dir = normalize(L+r*(x*cos(a)+y*sin(a)));
        rayQueryEXT ray;
        rayQueryInitializeEXT(ray, sceneAS, gl_RayFlagsOpaqueEXT, 255u, P+N*bias, bias, dir, reach);
        while (rayQueryProceedEXT(ray)) {}
        if (rayQueryGetIntersectionTypeEXT(ray,true)==gl_RayQueryCommittedIntersectionTriangleEXT) {
            float t = rayQueryGetIntersectionTEXT(ray,true);
            sum += (1.0-smoothstep(0.50,1.0,t/reach))*smoothstep(bias,bias*3.0,t);
        }
    }
    return sum/float(count);
}
// Integrate direct in-scattering in the air between the eye and surface.
// Trace a jittered sample in each stratum towards the world-space key.
// Erode contrast in lit air and keep the volume behind occluders cool.
vec3 volumeLight(vec3 P, vec3 base, float phase) {
    float strength = clamp(scene.up.w,0.0,1.5)
        *smoothstep(160.0,520.0,P.z)*(1.0-smoothstep(5300.0,14500.0,P.z));
    if (strength<=0.0) return vec3(0.0);
    vec3 L = keyLight();
    vec3 dir = normalize(P);
    float end = min(length(P),4200.0);
    int count = scene.q.y < 0.5 ? 3 : (scene.q.y < 1.5 ? 6 : 10);
    float sun = 0.0;
    for (int i=0; i<count; ++i) {
        float u = (float(i)+phase)/float(count);
        vec3 Q = dir*mix(160.0,end,u);
        rayQueryEXT ray;
        rayQueryInitializeEXT(ray, sceneAS, gl_RayFlagsOpaqueEXT|gl_RayFlagsTerminateOnFirstHitEXT,
                              255u, Q, 1.0, L, 2250.0);
        while (rayQueryProceedEXT(ray)) {}
        if (rayQueryGetIntersectionTypeEXT(ray,true)==gl_RayQueryCommittedIntersectionNoneEXT) sun+=1.0;
    }
    float visibility = sun/float(count);
    float phaseFn = 0.60+0.95*pow(max(dot(dir,L),0.0),3.0);
    float extinction = strength*(1.0-exp2(-0.00019*(end-160.0)));
    vec3 color = scene.t.x>2.5 ? vec3(1.02,1.0,0.96) : scene.t.x>1.5 ? vec3(1.20,0.56,0.26) :
                 scene.t.x>0.5 ? vec3(0.98,1.00,1.04) : vec3(1.06,0.88,0.62);
#ifdef RELINK_ENVIRONMENT
    if (localLight()) color *= keyTint()*mix(0.65,1.05,outdoors())*(atNight() ? 0.45 : 1.0);
#endif
    float scatter = 0.12+0.88*smoothstep(0.04,0.45,dot(base,Y));
    return extinction*(color*phaseFn*visibility*scatter-0.36*base);
}

// Cosine-weighted, stratified hemisphere. Only a committed hardware hit can
// supply radiance. Check the projected depth again at full image resolution.
void traceDiffuse(vec3 P, vec3 N, ivec2 size, float radius, float aoRadius,
                  float seed, float phase, out vec3 light, out float ao) {
    light = vec3(0.0);
    ao = 0.0;
    float bias = max(0.78,P.z*0.0028);
    vec3 origin = P+N*bias;
    vec3 tangent = normalize(cross(abs(N.z)<0.97 ? vec3(0,0,1) : vec3(0,1,0),N));
    vec3 bitangent = cross(N,tangent);
    int count = scene.q.y < 0.5 ? 2 : (scene.q.y < 1.5 ? 4 : 6);
    float reach = max(2.3*radius,2.6*aoRadius);
    if (bias >= reach || dot(N,N)<0.9) return;
    for (int i=0; i<count; ++i) {
        float a = 6.2831853*(seed+float(i)*0.618034);
        float u = (phase+float(i))/float(count);
        vec3 dir = (cos(a)*tangent+sin(a)*bitangent)*sqrt(u)+N*sqrt(1.0-u);
        rayQueryEXT ray;
        rayQueryInitializeEXT(ray,sceneAS,gl_RayFlagsOpaqueEXT,255u,origin,bias,dir,reach);
        while (rayQueryProceedEXT(ray)) {}
        if (rayQueryGetIntersectionTypeEXT(ray,true) != gl_RayQueryCommittedIntersectionTriangleEXT) continue;
        float t = rayQueryGetIntersectionTEXT(ray,true);
        vec3 hit = origin+t*dir;
        if (hit.z <= scene.projection.z) continue;
        vec2 uv = projectUV(hit);
        if (outside(uv)) continue;
        ivec2 at = ivec2(uv*vec2(size));
        float z = viewZ(texelFetch(sceneDepth,at,0).r);
        float confidence = 1.0-smoothstep(0.004,0.023,abs(hit.z-z)/hit.z);
        float d2 = t*t;
        float w = 1.0/(1.0+1.15*d2/(radius*radius));
        if (confidence <= 0.0) continue;
        vec3 src = colorAt(at);
        light += src*src*(w*w*confidence);
        float wide = 1.0-smoothstep(0.14,1.0,t/reach);
        ao += confidence*mix(max(0.0,1.0-d2/(aoRadius*aoRadius)),wide,0.67);
    }
    light /= float(count);
    ao /= float(count);
}
#endif

#ifdef RELINK_ENVIRONMENT
// Use recorded light up to a few metres outside the visible receiver.
// Separate sky occlusion from contact AO and from directional shadow.
vec3 localTransport(vec3 P, vec3 N, vec3 base, vec3 L, float fade, bool bounce,
                    inout float shadow, out float cover) {
    cover = 0.0;
    if (env.light.w <= 0.0 || fade <= 0.0 || P.z >= 5200.0) return vec3(0);
    vec3 n = viewToWorld(N);
    vec3 g = gridAtEye()+viewToWorld(P)/128.0 + n*0.88;
    vec3 sun = viewToWorld(L);

    vec4 upper = probeAt(g + vec3(0,2.15,0));
    vec4 high = probeAt(g + vec3(0,5.5,0));
    vec4 direct = probeAt(g + sun*2.45);
    vec4 farLight = probeAt(g + sun*5.35);
    float weight = fade*env.light.w*(1.0-smoothstep(2550.0,5200.0,P.z));
    float occ = clamp(0.70*upper.a+0.55*high.a,0.0,1.0);
    cover = weight*occ*env.key.w;
    float blockage = clamp(0.75*direct.a+0.52*farLight.a,0.0,1.0);
    shadow = max(shadow,blockage*weight*env.key.w*0.52*smoothstep(-0.08,0.56,dot(N,L)));
    if (!bounce) return vec3(0);
    vec4 nearLight = probeAt(g + n*0.75);
    vec3 energy = nearLight.rgb*0.52 + upper.rgb*0.27 + direct.rgb*0.21;
    energy = max(vec3(0),mix(vec3(dot(energy,Y)),energy,scene.p.z));
    return min(vec3(0.08),sqrt(energy*base)*weight*(0.078*scene.p.x));
}

// Sample projected daylight along a finite view segment. Only visible, bright
// openings are emitters. The surface depth limits the path, including at banks.
vec3 shafts(vec3 P, vec3 L, float phase, ivec2 size, float cover) {
    float strength = env.light.z*outdoors()*min(1.0,scene.t.y);
    if (strength <= 0.0 || P.z <= 320.0) return vec3(0);
    vec3 ray = normalize(P);
    float mu = dot(ray,L);
    float angular = smoothstep(-0.55,0.95,mu);
    if (angular <= 0.0) return vec3(0);
    float reach = min(length(P),4700.0);
    int count = scene.q.y < 0.5 ? 4 : (scene.q.y < 1.5 ? 7 : 10);
    // Q(t) = t*ray + offset. Solve the four frustum inequalities once.
    // The receiver ray is inside the frustum, so all valid t form a suffix.
    vec3 offset = L*min(1450.0,0.33*reach);
    vec2 lens = scene.projection.xy;
    vec2 a = (-offset.xy-offset.z*lens)/max(ray.z*lens+ray.xy,vec2(1e-6));
    vec2 b = ( offset.xy-offset.z*lens)/max(ray.z*lens-ray.xy,vec2(1e-6));
    vec2 enter = max(a,b);
    float start = max(240.0,max((scene.projection.z-offset.z)/ray.z,max(enter.x,enter.y)));
    if (start >= reach) return vec3(0);
    float sum = 0.0;
    for (int j=0;j<count;++j) {
        float u = (float(j)+phase)/float(count);
        vec3 Q = ray*mix(start,reach,u)+offset;
        vec2 uv = clamp(projectUV(Q),0.0,1.0);
        ivec2 q = min(ivec2(uv*vec2(size)),size-1);
        float d = texelFetch(sceneDepth,q,0).r;
        float gap = viewZ(d)-Q.z;
        float visible = smoothstep(0.0,590.0,gap)*edgeWeight(uv);
        if (visible > 0.0) {
            float lum = dot(colorAt(q),Y);
            sum += visible*smoothstep(0.27,0.87,lum);
        }
    }
    float optical = 1.0-exp2(-0.00042*(reach-start));
    float amount = strength*angular*optical*sum/float(count);
    amount *= (0.26+0.74*canopy())*(atNight() ? 0.20 : 1.0);
    return keyTint()*amount*(1.0-0.58*clamp(cover,0.0,1.0));
}
#endif

vec4 relink_filter(ivec2 pixel) {
    ivec2 size = textureSize(sceneDepth,0), limit = size-1;
    ivec2 at = min(2*pixel+1,limit);
    // Original-vs-lit comparison only reads half-res light on the right.
    // Keep the three columns the largest reconstruction kernel can reach.
    if (scene.q.x==3.0 && pixel.x+3<(size.x>>2)) return vec4(0.0);
    float depth = texelFetch(sceneDepth,at,0).r;
    if (depth >= 0.999999 || depth <= 0.0) return vec4(0.0);
    vec2 scale = (2.0*scene.projection.xy)/vec2(size);
    vec3 P = unproject(at,scale,viewZ(depth));
    vec4 fitted = texelFetch(sceneNormals,pixel,0);
    vec3 N = fitted.xyz;
    int mode = scene.q.x==0.0 && scene.sun.w>1.5 ? 10 : int(scene.q.x);
    if (mode == 4) return vec4(N*0.5+0.5,0.0);
    if (fitted.w<0.01) return vec4(0.0);
#ifdef RELINK_BAKED_PROBES
    if (mode == 8 || mode == 9) {
        vec4 light;
        vec3 moment;
        float valid = terrainLight(P,N,light,moment);
        // GU applies exposure and bloom after this pass. Keep the
        // diagnostic midtones below its highlight shoulder.
        vec3 view = mode == 8 ? vec3(light.a*light.a*0.24) : light.rgb*0.72;
        return vec4(valid > 0.0 ? view : vec3(0),0.0);
    }
#endif
    float radius = clamp(scene.p.y,30.0,800.0);
    float aoRadius = clamp(scene.r.x,20.0,360.0);
    bool useAO = scene.s.z > 0.5 && scene.p.w > 0.0;
    // Keep the contact samples dense. A second stratum reaches bright
    // ground, sunlit walls and awnings beyond the contact radius.
    float pixelsPerUnit = 1.0/(P.z*scale.y);
    float rPixels = min(max(aoRadius,min(radius,300.0))*pixelsPerUnit,0.22*float(size.y));
    float outer = min(radius*pixelsPerUnit,0.48*float(size.y));
    float fade = smoothstep(2.0,9.0,rPixels)*fitted.w;
    float seed = noise(vec2(pixel));
    float phase = noise(vec2(pixel.yx)+27.0);
    vec3 base = colorAt(at);
    vec4 reflected = vec4(0.0);
    float shadow = 0.0;
    bool composite = mode == 0 || mode == 3 || mode == 10;
    bool wantShadow = composite || mode == 7;
    // Keep diagnostic views from paying for effects they never display.
    if (fade > 0.0) {
        if (composite || mode == 5) reflected = reflection(P,N,base,size,phase)*fade;
        if (wantShadow && scene.r.w > 0.0) shadow = contactShadow(P,N,size,seed)*fade;
    }
    if (mode == 5) return vec4(reflected.rgb*0.5,0.0);
#ifdef RELINK_RAY_QUERY
    bool rtPixel = scene.sun.w<0.5 || mode!=0 || at.x>=size.x/2;
    if (wantShadow && rtPixel && fade>0.0 && P.z<7400.0) {
        float occluded = rayShadow(P,N,keyLight(),seed,phase);
        shadow = max(shadow,occluded*clamp(scene.t.z,0.0,1.0)*(1.0-smoothstep(4300.0,7400.0,P.z)));
    }
#endif
    // Bright, nearly neutral level ground (snow in particular) already has
    // hard character shadows. Keep the contact term and avoid a second cast.
    float spread = max(max(base.r,base.g),base.b)-min(min(base.r,base.g),base.b);
    float pale = (1.0-smoothstep(0.045,0.20,spread))*smoothstep(0.26,0.54,dot(base,Y));
    float ground = smoothstep(0.82,0.985,dot(N,scene.up.xyz))*(1.0-smoothstep(820.0,1250.0,P.z));
    shadow *= 1.0-ground*mix(0.24,0.975,pale);
#ifdef RELINK_ENVIRONMENT
    float cover = 0.0;
    vec3 cached = vec3(0);
#ifdef RELINK_BAKED_PROBES
    float bakedSkyContrast = 0.0;
#endif
    bool envOn = localLight() && (wantShadow || mode == 1);
    if (envOn) {
        vec3 L = keyLight();
        cached = localTransport(P,N,base,L,fade,scene.p.x>0.0 && mode!=7,shadow,cover);
#ifdef RELINK_BAKED_PROBES
        vec4 terrain;
        vec3 moment;
        // Baked lighting has its own world-space reach. The screen-space
        // AO radius should not decide where static sky lighting stops.
        float terrainFade = (1.0-smoothstep(4200.0,9800.0,P.z))*fitted.w;
        float w = terrainFade > 0.0 ? terrainLight(P,N,terrain,moment)*terrainFade : 0.0;
        if (w > 0.0) {
            float skyVisibility = clamp(terrain.a,0.0,1.0);
            float skyExposure = smoothstep(0.30,0.96,skyVisibility);
            float occlusion = w*env.key.w;
            // A covered surface loses part of its ambient light. Open sky
            // also adds light, so an open village still responds to baking.
            bakedSkyContrast = (skyExposure-0.53)*occlusion;
            float key = clamp(0.27*(1.0-skyVisibility)+1.75*dot(moment,viewToWorld(L)),0.0,1.0);
            shadow = max(shadow,key*occlusion*0.84*smoothstep(-0.1,0.60,dot(N,L)));
            if (mode != 7 && scene.p.x > 0.0) {
                vec3 radiance = max(vec3(0),mix(vec3(dot(terrain.rgb,Y)),terrain.rgb,scene.p.z));
                vec3 diffuse = radiance*sqrt(base)*mix(skyTint(),keyTint(),0.42);
                float gain = w*scene.p.x*mix(0.38,1.0,skyExposure)*(atNight() ? 0.125 : 0.228);
                cached += min(vec3(0.082),diffuse*gain);
            }
        }
#endif
    }
#endif
    if (mode == 7) return vec4(0.0,0.0,0.0,shadow);
    int dirs = scene.q.y < 0.5 ? 5 : (scene.q.y < 1.5 ? 8 : 12);
    int steps = scene.q.y < 0.5 ? 4 : (scene.q.y < 1.5 ? 6 : 8);
    bool needBounce = scene.p.x>0.0 && mode!=2 && mode!=6 && (mode!=10 || at.x>=size.x/2);
    // Preserve the same angular phases and contact spacing in AO-only pixels.
    int wideSteps = needBounce && outer>rPixels ? int(scene.q.y)+2 : 0;
    float angle = 6.2831853/float(dirs);
    vec2 turn = vec2(cos(angle),sin(angle));
    vec2 axis = vec2(cos(angle*seed),sin(angle*seed));
    vec3 light = vec3(0.0);
    float obscurance = 0.0;
    bool needScreen = mode!=6 && (needBounce || useAO);
#ifdef RELINK_RAY_QUERY
    if (rtPixel && scene.s.y>=1.0) needScreen = false;
#endif
    if (fade>0.0 && needScreen) {
        for (int i=0; i<dirs; ++i) {
            float horizon = 0.032, closeAO = 0.0, wideAO = 0.0;
            phase = fract(phase+0.61803399);
            for (int j=0; j<steps+wideSteps; ++j) {
                float t = (float(j)+0.3+0.7*phase)/float(steps);
                float distancePx = 1.5+t*t*rPixels;
                if (j>=steps) {
                    float u = (float(j-steps)+phase)/float(wideSteps);
                    distancePx = 1.5+mix(rPixels,outer,u);
                }
                ivec2 q = at+ivec2(round(axis*distancePx));
                // A negative coordinate also exceeds the limit as an unsigned value.
                if (any(greaterThan(uvec2(q),uvec2(limit)))) break;
                float z = texelFetch(sceneDepth,q,0).r;
                if (z >= 0.999999 || z <= 0.0) continue;
                vec3 Q = unproject(q,scale,viewZ(z));
                vec3 v = Q-P;
                float d2 = dot(v,v);
                vec3 L = v*inversesqrt(max(d2,1e-8));
                float cosine = dot(N,L);
                if (useAO && j<steps) {
                    // Two horizons per direction. A distant sample cannot erase
                    // a nearer occluder, even on a sloped receiving surface.
                    float angular = max(0.0,cosine-0.065);
                    float u = d2/(aoRadius*aoRadius);
                    closeAO = max(closeAO,angular*max(0.0,1.0-8.0*u));
                    wideAO = max(wideAO,angular*max(0.0,1.0-u));
                }
                // Update even sub-threshold increments, but branch only for
                // emitters that actually require normal and colour samples.
                float next = needBounce && d2<=radius*radius ? max(cosine,horizon) : horizon;
                float delta = next-horizon;
                horizon = next;
                if (delta < 0.002) continue;
                float falloff = 1.0-smoothstep(0.12,1.0,d2/(radius*radius));
                vec3 emitterN = normalAt(q,Q,scale,limit);
                float exitCos = clamp(dot(emitterN,-L),0.0,1.0);
                // The horizon increment already contains projected area.
                // Allow diffuse transmission from thin foliage at a grazing angle.
                float emitting = mix(0.20,1.0,sqrt(exitCos));
                vec3 src = colorAt(q);
                light += src*src*(delta*falloff*emitting);
            }
            obscurance += mix(wideAO,closeAO,0.32);
            axis = axis*turn.x+vec2(-axis.y,axis.x)*turn.y;
        }
    }
    light *= fade/float(dirs);
    obscurance *= fade/float(dirs);
    vec3 rtLight = vec3(0.0);
#ifdef RELINK_RAY_QUERY
    if (rtPixel && fade > 0.0 && ((scene.s.y > 0.0 && (needBounce || useAO)) || mode == 6)) {
        float rtAO = 0.0;
        // Shift the sampling sequence between 4x4 blocks. Avoid feeding the
        // horizon sampler's correlated azimuth and radial jitter to the rays.
        vec2 block = floor(vec2(pixel)*0.25);
        float spin = fract(seed + noise(block)*0.81);
        float stratum = fract(dot(vec2(pixel),vec2(0.75487767,0.56984029)) + noise(block.yx+19.0));
        traceDiffuse(P,N,size,radius,aoRadius,spin,stratum,rtLight,rtAO);
        rtLight *= fade;
        float amount = clamp(scene.s.y,0.0,1.0);
        light = mix(light,rtLight,amount);
        obscurance = mix(obscurance,rtAO*fade,amount);
    }
#endif
    if (mode == 6) return vec4(rtLight*0.25,0.0);
    float ao = useAO ? min(0.78,obscurance*clamp(scene.p.w,0.0,1.5)) : 0.0;
    if (mode == 2) return vec4(0.0,0.0,0.0,ao);
    light = max(mix(vec3(dot(light,Y)),light,clamp(scene.p.z,0.0,2.0)),vec3(0.0));
    // Estimate unlit reflectance from the already shaded scene. Scale the
    // radiance BEFORE the square root, then compress with one luminance
    // curve so a saturated emitter can tint a neutral surface in shade.
    float lum = dot(base,Y);
    float strength = clamp(scene.p.x,0.0,4.0);
    vec3 reflectance = sqrt(clamp(base,0.0,1.0));
    vec3 flux = light*(0.12+0.88*reflectance)*(3.6*strength);
    vec3 bounce = sqrt(base*base+flux)-base;
    float ceiling = 0.012+0.24*smoothstep(0.035,0.33,lum);
    float energy = dot(bounce,Y);
    bounce *= ceiling/(ceiling+energy);
    // Preserve black material and the contact core, including when a
    // bright neighbour contributes to a bilateral tap at full resolution.
    bounce *= (1.0-0.75*smoothstep(0.34,0.86,lum))*(1.0-0.88*ao);
    bounce *= 1.0-0.38*smoothstep(0.80,0.99,dot(N,scene.up.xyz));
#ifdef RELINK_ENVIRONMENT
    if (envOn) bounce += cached*(1.0-ao)*(1.0-smoothstep(0.28,0.82,lum));
#endif
    if (mode == 10 && at.x<size.x/2) bounce = vec3(0.0);
    if (mode == 1) return vec4(bounce*0.5,0.0);
    vec3 bloom = scene.r.z > 0.0 ? glow(at,size,seed)*max(vec3(0.0),1.0-base) : vec3(0.0);
    vec3 incident = bounce+(reflected.rgb-base*reflected.a)*(1.0-ao)+bloom;
#ifdef RELINK_RAY_QUERY
    if (rtPixel) incident += volumeLight(P,base,seed);
#endif
#ifdef RELINK_ENVIRONMENT
    if (envOn) {
        vec3 L = keyLight();
        float upness = clamp(dot(N,scene.up.xyz),0.0,1.0);
        float openness = clamp(1.0-cover,0.0,1.0);
        float shade = 1.0-smoothstep(0.065,0.44,lum);
        float sky = env.light.y*fade*openness*shade*(0.32+0.68*upness)*(1.0-ao);
        incident += skyTint()*sqrt(base)*(sky*0.117)*(atNight() ? 0.57 : 1.0);
        incident -= base*(0.115*cover);
#ifdef RELINK_BAKED_PROBES
        if (bakedSkyContrast != 0.0) {
            float dayScale = atNight() ? 0.52 : 1.0;
            float irradiance = min(env.light.y,1.5)*(0.50+0.50*upness)*(1.0-0.70*ao);
            float headroom = 1.0-smoothstep(0.32,0.92,lum);
            vec3 openSky = skyTint()*reflectance*(max(bakedSkyContrast,0.0)*0.36*dayScale*headroom);
            // Preserve the darkest texels and soften shade already represented
            // by the live probes. Keep the game's paint and contact shadow detail.
            vec3 terrainShade = base*(max(-bakedSkyContrast,0.0)*0.62*(1.0-0.50*cover));
            incident += irradiance*(openSky-terrainShade);
        }
#endif
        float scale = 1.0;
#ifdef RELINK_RAY_QUERY
        if (rtPixel) scale = 1.0-smoothstep(0.0,0.30,scene.up.w)*0.72;
#endif
        incident += scale*shafts(P,L,seed,size,cover)*fade;
    }
#endif
    // Every integer through 2047 is exact in FP16. Keep sky and key
    // visibility separate until after decoding each nearest-filtered tap.
    float masks = round(ao*31.0)*64.0+round(clamp(shadow,0.0,1.0)*63.0);
    return vec4(incident,masks);
}
