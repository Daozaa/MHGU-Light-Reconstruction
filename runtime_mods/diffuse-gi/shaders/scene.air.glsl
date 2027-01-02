// Premultiplied atmospheric scattering against the completed world depth.
vec4 relink_filter(ivec2 p) {
    ivec2 size = textureSize(sceneDepth,0);
    if (scene.q.x == 3.0 && p.x < size.x/2) return vec4(0.0);
    float d = texelFetch(sceneDepth,p,0).r;
    if (d <= 0.0) return vec4(0.0);
    vec2 xy = ((vec2(p)+0.5)*2.0/vec2(size)-1.0)*scene.projection.xy;
    float nz = max(1.0-d*(1.0-scene.projection.z/scene.projection.w),1e-7);
    vec3 ray = vec3(xy,1.0);
    float lengthScale = length(ray);
    float distance = (scene.projection.z/nz)*lengthScale;
#ifdef RELINK_ENVIRONMENT
    if (localLight()) return environmentAir(distance,ray/lengthScale);
#endif
    float tau = max(0.0,distance-820.0)/4350.0;
    float opacity = clamp(scene.s.x,0.0,0.35)*(1.0-exp2(-tau));
    bool dusk = scene.t.x>=1.5 && scene.t.x<2.5;
    vec3 tint = dusk ? vec3(0.94,0.55,0.43) : vec3(0.64,0.75,0.86);
    return vec4(tint*opacity/2.1,opacity);
}
