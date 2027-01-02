// Gather opaque surface light once per cell. No mesh extraction or geometry
// synthesis. A moving object cannot leave persistent light in empty space.
vec4 relink_filter(ivec2 pixel) {
    ivec3 cell = ivec3(pixel.x & 63,(pixel.y >> 6)*8 + (pixel.x >> 6),pixel.y & 63);
    ivec3 prev = cell + ivec3(env.delta.xyz);
    bool valid = env.delta.w > 0.5 && all(greaterThanEqual(prev,ivec3(0))) && all(lessThan(prev,ivec3(gridSize)));
    vec4 old = valid ? texelFetch(sceneProbes,atlasBase(prev.y)+prev.xz,0) : vec4(0);
    vec3 P = worldToView((vec3(cell)-gridAtEye())*128.0);
    vec4 retained = old.a > 0.004 ? old*0.982 : vec4(0);
    if (P.z < max(160.0,scene.projection.z)) return retained;
    vec2 uv = 0.5 + env.lens.zw + P.xy/(2.0*P.z*scene.projection.xy);
    if (any(lessThanEqual(uv,vec2(0))) || any(greaterThanEqual(uv,vec2(1)))) return retained;
    ivec2 size = textureSize(sceneDepth,0);
    ivec2 q = min(ivec2(uv*vec2(size)),size-1);
    float d = texelFetch(sceneDepth,q,0).r;
    float z = scene.projection.z/max(1e-7,1.0-d*(1.0-scene.projection.z/scene.projection.w));
    float gap = z-P.z;
    if (gap < -126.0) return retained; // occluded, no new evidence
    if (gap > 126.0 || d <= 0.0 || d >= 0.999999) return vec4(0);
    float coverage = (1.0-smoothstep(26.0,126.0,abs(gap)))*smoothstep(225.0,530.0,z);
    vec3 color = min(vec3(1.0),texelFetch(inputImage,q,0).rgb*2.1);
    vec4 observed = vec4(color*color,1.0)*coverage;
    return mix(old,observed,valid ? 0.26 : 1.0);
}
