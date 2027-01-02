// Shared between the probe update, half-resolution lighting and full-res resolve.
// Zone preferences describe existing GU environments, in pre-exposure RGB.
bool localLight() { return env.light.x > 0.5 && (env.stage.x > 0.0 || env.light.x > 1.5); }
bool atNight() { return env.light.x > 2.5 || (env.light.x < 1.5 && env.stage.w > 0.5); }
bool hunt() { return env.stage.x == 1.0; }
bool forest() { return hunt() && env.stage.y == 1.0; }
float canopy() {
    int map = int(env.stage.y), area = int(env.stage.z);
    if (!hunt()) return 0.12;
    if (map == 1) {
        if (area == 2 || area == 5 || area == 9) return 1.0;
        if (area == 6 || area == 1) return 0.08;
        return 0.56;
    }
    if (map == 4 || map == 7 || map == 13 || map == 23) return 0.62;
    if (map == 2 || map == 6 || map == 11 || map == 24) return 0.27;
    return 0.0;
}
bool ash() { return hunt() && (env.stage.y == 8.0 || env.stage.y == 12.0 || env.stage.y == 19.0); }
bool sand() { return hunt() && (env.stage.y == 5.0 || env.stage.y == 22.0); }
bool snow() { return hunt() && (env.stage.y == 3.0 || env.stage.y == 14.0 || env.stage.y == 20.0); }
float outdoors() { return hunt() ? (ash() ? 0.36 : 1.0) : 0.45; }
vec3 skyTint() {
    if (atNight()) return vec3(0.64,0.83,1.18);
    if (ash()) return vec3(1.09,0.86,0.81);
    if (sand()) return vec3(0.98,0.99,1.09);
    if (snow()) return vec3(0.86,0.97,1.11);
    return mix(vec3(0.84,0.98,1.13),vec3(0.74,1.02,1.05),canopy());
}
vec3 keyTint() {
    if (atNight()) return vec3(0.62,0.82,1.06);
    if (ash()) return vec3(1.22,0.82,0.56);
    return mix(vec3(1.09,1.018,0.90),vec3(1.17,1.055,0.82),canopy());
}
vec3 hazeTint() {
    if (atNight()) return vec3(0.145,0.234,0.39);
    if (ash()) return vec3(0.67,0.37,0.31);
    if (sand()) return vec3(0.88,0.74,0.55);
    if (snow()) return vec3(0.74,0.86,0.98);
    return mix(vec3(0.55,0.73,0.90),vec3(0.47,0.68,0.63),canopy());
}
vec3 zoneSun(vec3 light) {
    // Preserve the player's yaw. Change only the height of the key.
    float bias = atNight() ? -0.25 : (0.16*canopy() - (sand() ? 0.10 : 0.0));
    return normalize(light + scene.up.xyz*bias);
}
vec3 worldEye() { return vec3(env.right.w,env.down.w,env.forward.w); }
vec3 viewToWorld(vec3 v) { return env.right.xyz*v.x + env.down.xyz*v.y + env.forward.xyz*v.z; }
vec3 worldToView(vec3 v) { return vec3(dot(env.right.xyz,v),dot(env.down.xyz,v),dot(env.forward.xyz,v)); }

// 64 x 24 x 64 cells. A slice is an xz plane in a grid of 8 x 3 tiles.
const vec3 gridOffset = vec3(32,8,32);
const vec3 gridSize = vec3(64,24,64);
vec3 gridAtEye() { return gridOffset + fract(worldEye()/128.0) - 0.5; }
ivec2 atlasBase(int layer) { return ivec2(layer & 7, layer >> 3)*64; }
vec4 probeAt(vec3 grid) {
    vec3 edge = min(grid,gridSize-1.0-grid);
    float fade = clamp(min(min(edge.x,edge.y),edge.z)*0.65,0.0,1.0);
    if (fade <= 0.0) return vec4(0);
    int layer = int(grid.y);
    vec2 uv = grid.xz + 0.5;
    vec4 a = textureLod(sceneProbes,(uv+vec2(atlasBase(layer)))/vec2(512,192),0.0);
    vec4 b = textureLod(sceneProbes,(uv+vec2(atlasBase(layer+1)))/vec2(512,192),0.0);
    return mix(a,b,fract(grid.y))*fade;
}

#ifdef RELINK_BAKED_PROBES
// Two stacked 64 x 64 x 32 volumes. No sample footprint crosses the join.
// Missing probes have zero validity in the first, local publication.
float terrainLight(vec3 P, vec3 N, out vec4 light, out vec3 moment) {
    light = vec4(0);
    moment = vec3(0);
    if (env.bakeCtrl.x <= 0.0) return 0.0;
    vec3 grid = (worldEye()+viewToWorld(P)-env.baked.xyz)/env.baked.w + viewToWorld(N)*0.55;
    vec3 edge = min(grid,vec3(63,31,63)-grid);
    float weight = smoothstep(0.0,1.5,min(edge.x,min(edge.y,edge.z)));
    if (weight <= 0.0) return 0.0;
    vec3 uv = (grid.xzy+0.5)/64.0;
    vec4 dir = textureLod(sceneBaked,uv+vec3(0,0,0.5),0.0);
    if (dir.a < 0.01) return 0.0;
    light = textureLod(sceneBaked,uv,0.0)/dir.a;
    moment = dir.rgb*(2.0/dir.a)-1.0;
    if (env.bakeCtrl.y < 1.0) {
        vec3 room = vec3(12,6,12)-abs(grid-env.bakeCenter.xyz);
        float nearWeight = smoothstep(0.0,2.0,min(room.x,min(room.y,room.z)));
        weight *= mix(nearWeight,1.0,env.bakeCtrl.y);
    }
    return weight*dir.a*env.bakeCtrl.x;
}
#endif

// Continuous optical depth in world units. Elevation controls the density
// toward the horizon, so even far sky converges to a finite contribution.
vec4 environmentAir(float distance, vec3 dir) {
    float amount = max(scene.s.x,0.0);
    if (amount <= 0.0) return vec4(0.0);
    float elevation = abs(dot(dir,scene.up.xyz));
    float horizon = 1.0-smoothstep(0.04,0.60,elevation);
    float canopyDensity = canopy();
    float range = max(distance-140.0,0.0);
    float opticalDepth = range*(1.0+0.82*canopyDensity)*mix(0.52,1.23,horizon)/4300.0;
    float transmittanceLoss = (1.0-exp2(-opticalDepth))*smoothstep(0.0,380.0,range);
    float opacity = min(0.54,amount*transmittanceLoss*mix(0.68,1.47,horizon)*(1.0+0.25*canopyDensity));
    vec3 L = zoneSun(worldToView(env.key.xyz));
    float alignment = max(0.0,dot(dir,L));
    float l3 = alignment*alignment*alignment;
    vec3 tint = mix(hazeTint(),keyTint()*0.86,0.28*l3*l3);
    if (scene.t.x>=1.5 && scene.t.x<2.5) tint *= vec3(1.22,0.79,0.66);
    return vec4(tint*opacity/2.1,opacity);
}
