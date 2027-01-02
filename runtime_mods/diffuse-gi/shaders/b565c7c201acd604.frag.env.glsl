// Stock fragment outputs already include GU's shadow map. Keep their alpha.
layout(std140,set=1,binding=24) uniform MaterialView {
    vec4 right,down,forward,stage,viewport,light,material,key,lens;
} ctx;
vec3 toWorld(vec3 p) { return p.x*ctx.right.xyz+p.y*ctx.down.xyz+p.z*ctx.forward.xyz; }
bool night() { return ctx.light.x>2.5 || (ctx.light.x<1.5 && ctx.stage.w>0.5); }
vec3 viewRay() {
    vec2 uv = gl_FragCoord.xy/max(ctx.viewport.xy,vec2(1))-ctx.lens.zw;
    return toWorld(vec3((uv*2.0-1.0)*ctx.lens.xy,1));
}
// Jurassic Frontier 2 has a shallow river material with a baked bed (t3),
// a tangent normal (t2) and an environment cube (t1). Only refract the bed,
// never the foreground hunter, water lilies or screen-space contact shadows.
void relink_shader() {
    if (ctx.light.x<=0.5 || ctx.material.z<=0.0 || ctx.stage.x!=1.0 ||
        ctx.stage.y!=1.0 || ctx.stage.z!=2.0) return;
    vec3 I = normalize(viewRay());
    vec2 uv = v6.xy;
    vec2 slope = texture(t2,uv).rg*2.0-1.0;
    vec3 N = normalize(vec3(slope.x*0.22,1.0,slope.y*0.22));
    float glance = 1.0-clamp(dot(-I,N),0.0,1.0);
    float fresnel = 0.026+0.52*pow(glance,5.0);
    vec3 reflection = textureLod(t1,reflect(I,N),1.5).rgb;
    vec2 offset = slope*(0.00085+0.00165*glance);
    vec3 shifted = texture(t3,uv+offset).rgb;
    vec3 bed = texture(t3,uv).rgb;
    vec3 delta = clamp((shifted-bed)/(bed+0.14),-0.20,0.20);
    float sun = pow(max(0.0,dot(reflect(I,N),normalize(ctx.key.xyz))),90.0);
    if (gl_FragCoord.x<ctx.material.w) return;
    vec3 tint = night() ? vec3(0.31,0.47,0.69) : vec3(0.83,1.0,1.05);
    vec3 reflected = min(reflection*tint,vec3(0.4)) + vec3(0.095)*sun;
    float bright = smoothstep(0.012,0.16,max(c0.g,c0.b));
    vec3 diff = c0.rgb*delta*0.68 + (reflected-c0.rgb)*fresnel*(0.18+0.57*bright);
    c0.rgb = max(vec3(0),c0.rgb+ctx.material.z*clamp(diff,vec3(-0.024),vec3(0.045)));
}
