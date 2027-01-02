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
void relink_shader() {
    if (ctx.light.x<=0.5 || ctx.stage.x!=1.0 || ctx.material.y<=0.0) return;
    vec3 P = viewRay()/max(gl_FragCoord.w,1e-7);
    vec3 crossN = cross(dFdx(P),dFdy(P));
    if (gl_FragCoord.x<ctx.material.w) return;
    vec3 V = -normalize(P);
    vec3 N = crossN*inversesqrt(max(dot(crossN,crossN),1e-12));
    if (dot(N,V)<0.0) N = -N;
    vec3 L = normalize(ctx.key.xyz);
    float trans = smoothstep(-0.28,0.94,-dot(L,V));
    float back = smoothstep(-0.32,0.80,-dot(N,L));
    float thin = 1.0-abs(dot(N,V));
    float lum = dot(c0.rgb,vec3(0.2126,0.7152,0.0722));
    float leaf = smoothstep(0.015,0.20,(c0.g-max(0.75*c0.r,c0.b))/max(0.02,lum)) *
                 smoothstep(0.24,0.73,texture(t1,v6.xy).a);
    float scale = ctx.material.y*leaf*(0.08+0.68*trans+0.24*back)*(0.58+0.42*thin);
    scale *= smoothstep(0.003,0.064,lum)*(1.0-smoothstep(0.19,0.44,lum));
    vec3 tint = night() ? vec3(0.10,0.21,0.24) : vec3(0.80,0.70,0.21);
    c0.rgb += min(c0.rgb*1.18,vec3(0.12))*tint*scale;
}
