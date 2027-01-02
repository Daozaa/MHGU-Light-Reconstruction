"""Run a hidden, offline Relink session with a disposable save and explicit mod list."""
import argparse
import os
import re
import shutil
import statistics
import subprocess
import time
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "src/MHGU_Diffuse_GI/mhguxx-relink/runtime_mods/diffuse-gi"
if not SOURCE.is_dir():
    SOURCE = ROOT / "runtime_mods/diffuse-gi"
BASE = ROOT / "build/relink-gi7/build"
FIXTURE = ROOT / "qa/runs/wardrobe-picker-20261227-150550"
GAME = Path("D:/MHGU/Windows-MHGUXX-Relink")


def run(a):
    out = ROOT / "qa/runs" / ("gi-" + a.tag + "-" + datetime.now().strftime("%Y%m%d-%H%M%S-%f"))
    print(out, flush=True)
    out.mkdir(parents=True)
    for folder in ("save/save_0", "runtime_mods", "mods", "engine_modules"):
        (out / folder).mkdir(parents=True)
    if a.snapshot:
        shutil.copytree(a.fixture / "save/save_0", out / "save/save_0", dirs_exist_ok=True)
    else:
        shutil.copy2(a.fixture / "save/save_0/system", out / "save/save_0/system")
    if a.bake_cache:
        dest = out / "cache/light-reconstruction"
        dest.mkdir(parents=True)
        for entry in a.bake_cache.glob("*.lrp"):
            shutil.copy2(entry, dest / entry.name)
    if a.cache:
        shutil.copytree(a.cache / "spirv", out / "cache/spirv")
    ini = (a.fixture / "mhguxx-relink.ini").read_bytes().replace(b"BackgroundInput = On", b"BackgroundInput = Off")
    (out / "mhguxx-relink.ini").write_bytes(ini)
    target = out / "runtime_mods/diffuse-gi"
    ids = []
    if a.snapshot:
        for line in (a.fixture / "runtime_mods/enabled.txt").read_text(encoding="utf-8-sig").splitlines():
            if line and not line.startswith("#") and line != "diffuse-gi" and Path(line).name == line:
                shutil.copytree(a.fixture / "runtime_mods" / line, target.parent / line)
                ids.append(line)
    if a.compat:
        for name in ("anime-toon", "better-camera", "hunter-wardrobe", "yukumo-hall"):
            src = a.game / "runtime_mods" / name
            dest = target.parent / name
            dest.mkdir()
            for f in src.iterdir():
                if f.name == "mod.ini" or f.suffix in (".dll", ".arc", ".gmd"):
                    shutil.copy2(f, dest)
                if f.name == "defaults":
                    shutil.copytree(f, dest / "defaults")
            ids.append(name)
    if not a.stock:
        shutil.copytree(a.source, target)
        ids.append("diffuse-gi")
        if a.config:
            (target / "config.ini").write_text("\n".join(a.config) + "\n", encoding="utf-8")
        config = target / "config.ini"
        opts = {}
        if config.is_file():
            for line in config.read_text(encoding="utf-8-sig").splitlines():
                key, sep, value = line.partition("=")
                if sep:
                    opts[key.strip()] = value.strip()
        if a.reset:
            # Instrument only this run's Lua copy. Exercise the actual F1 callback in a running scene.
            lua = target / "main.lua"
            source = lua.read_text(encoding="utf-8")
            source = source.replace("rm.setting_action { id='restore'", "local restore = { id='restore'", 1)
            source += """
rm.setting_action(restore)
rm.event('host.frame',function()
    if rm.input_pressed('Pad X') then
        restore.fn()
        assert(not rm.config_get_bool('scene_7'))
        assert(not rm.config_get_bool('scene_25'))
        assert(math.abs(rm.config_get_float('scene_0') - 1.85) < 0.001)
        assert(math.abs(rm.config_get_float('scene_12') - 0.10) < 0.001)
        assert(rm.config_get_choice('scene_4') == '合成')
        assert(rm.config_get_choice('scene_16') == '自然')
        assert(rm.config_get_choice('scene_26') == '关闭')
        assert(rm.config_get_choice('scene_30') == '关闭')
        if type(rm.scene_environment_version) == 'function' then
            assert(rm.config_get_choice('scene_35') == '跟随地图')
            assert(math.abs(rm.config_get_float('scene_38') - 0.85) < 0.001)
        end
        if type(rm.scene_bake_status) == 'function' then
            assert(rm.config_get_bool('scene_43'))
            assert(rm.config_get_choice('scene_45') == '正常')
            assert(math.abs(rm.config_get_float('scene_44') - 0.85) < 0.001)
        end
        assert(math.abs(rm.config_get_float('scene_31') - 0.75) < 0.001)
        assert(math.abs(rm.config_get_float('scene_27') - 600) < 0.001)
        assert(math.abs(rm.config_get_float('scene_28') - 0.90) < 0.001)
        assert(math.abs(rm.config_get_float('scene_29') - 0.30) < 0.001)
        assert(math.abs(rm.config_get_float('scene_23') - 1.2) < 0.001)
        assert(math.abs(rm.config_get_float('scene_24') - 1.0) < 0.001)
        assert(rm.config_get_bool('scene_14') and rm.config_get_bool('scene_15'))
        rm.log('info','Scene defaults restored')
    end
end)
"""
            lua.write_text(source, encoding="utf-8")
        if a.invalid_air:
            (target / "shaders" / "scene.air.glsl").write_text("invalid;\n")
        if a.invalid_probes:
            (target / "shaders" / "scene.probes.glsl").write_text("invalid;\n")
        if a.invalid or a.invalid_normal or a.invalid_post:
            bad = "scene.post.glsl" if a.invalid_post else ("scene.normal.glsl" if a.invalid_normal else "scene.mix.glsl")
            (target / "shaders" / bad).write_text("vec4 relink_filter(ivec2 p){return bad_code;}\n")
    (target.parent / "enabled.txt").write_text("\n".join(ids) + "\n")
    ctrl = out / "control.txt"
    ctrl.touch()
    log = out / "log.txt"
    env = {k: v for k, v in os.environ.items() if not k.upper().startswith("MHGU_")}
    env.update(MHGU_HOME=str(out), MHGU_SAVE_DIR=str(out / "save"), MHGU_DATA_DIR=str(a.game / "data"),
               MHGU_MODS_DIR=str(out / "mods"), MHGU_RUNTIME_MODS_DIR=str(out / "runtime_mods"),
               MHGU_ENGINE_MODULES_DIR=str(out / "engine_modules"), MHGU_CONTROL=str(ctrl),
               MHGU_PAD="__script_only_controller__", MHGU_HIDDEN="1", MHGU_NO_AUDIO="1",
               MHGU_LDN_SERVER="Off", MHGU_WINDOW=a.size, MHGU_RENDER=a.size, MHGU_MSAA=str(a.msaa),
               MHGU_NO_PREWARM="1", MHGU_QUICKHUNT=a.scene, MHGU_SYNC_SHADERS="1", MHGU_VK_STATS="1")
    if a.trace or a.walk_hub or a.opaque_toggle or a.expect_late_air:
        env["MHGU_SCENE_FILTER_TRACE"] = "1"
    if a.camera_log:
        env["MHGU_SCENE_CAMERA_LOG"] = "1"
    if a.no_ray_query:
        env["MHGU_VK_NO_RAY_QUERY"] = "1"
    if a.area:
        env["MHGU_START_AREA"] = a.area

    def read():
        return log.read_text(encoding="utf-8", errors="replace") if log.is_file() else ""

    def wait(line, limit=80):
        end = time.monotonic() + limit
        while time.monotonic() < end:
            s = read()
            if proc.poll() is not None or "FATAL:" in s or "[crash]" in s:
                raise RuntimeError(f"Exit {proc.returncode}\n" + s[-900:])
            if line in s:
                return
            time.sleep(.1)
        raise TimeoutError(line + "\n" + read()[-600:])

    def send(cmd):
        with ctrl.open("a", encoding="ascii") as stream:
            stream.write(cmd + "\n")

    def shot(name):
        send("shot " + name)
        wait(f"saved shots/{name}.png", 15)

    with (out / "stdout.txt").open("wb") as stream:
        proc = subprocess.Popen([a.host / "mhguxx-relink.exe"], cwd=out, env=env,
                                stdout=stream, stderr=subprocess.STDOUT, creationflags=subprocess.CREATE_NO_WINDOW)
        try:
            wait("[quickhunt] in town" if a.scene == "town" else "[prompts] context: hunt")
            time.sleep(a.delay)
            if a.visit:
                # World Map in the disposable save. Use the offline Hub row.
                wait("[discord] town ", 8)
                town = int(re.findall(r"\[discord\] town (\d+)", read())[-1])
                if town != a.visit_id:
                    cols = {4: 3, 1: 0, 0: 1}
                    if town not in cols:
                        raise ValueError("Start in Bherna, Yukumo or the Hub")
                    send("X 6")
                    time.sleep(.65)
                    steps = cols[a.visit_id]-cols[town]
                    for _ in range(abs(steps)):
                        send("RIGHT 6" if steps>0 else "LEFT 6")
                        time.sleep(.24)
                    send("A 6")
                    time.sleep(.53)
                    if a.visit == "hub":
                        send("DOWN 6")
                        time.sleep(.27)
                    send("A 6")
                    time.sleep(3.1)
                    shot("arrival")
                    wait("[discord] town " + str(a.visit_id), 6)
            def profile():
                profile_start = len(read())
                for _ in range(a.profile_pairs):
                    send("gpuprof")
                    time.sleep(.45)
                profile_log = read()[profile_start:]
                samples = [float(t) for t in re.findall(
                    r"\[gpuprof\]\s+([\d.]+) ms\s+Runtime Mod scene filter\b", profile_log)]
                if samples:
                    print(f"Scene filter GPU time over {len(samples)} frames "
                          f"(median {statistics.median(samples):.4f} ms, "
                          f"range {min(samples):.3f} to {max(samples):.3f} ms)")
                return samples
            if a.profile:
                samples = profile()
            shot("scene")
            if a.expect_bake:
                states = re.findall(r"\[scene-bake\] (\w+) ", read())
                print("Bake states", states)
                if opts.get("scene_45") in ("烘焙天光", "烘焙反弹光"):
                    view = 8 if opts["scene_45"] == "烘焙天光" else 9
                    assert f" view={view} " in read()
                assert "scene filter applied" in read() and "scene filter unavailable" not in read()
                if a.expect_bake == "off":
                    assert not states or states[-1] == "off", states
                else:
                    assert states and states[-1] == a.expect_bake, states
            if a.expect_late_air:
                text = read()
                assert "scene filter applied" in text and "scene filter unavailable" not in text
                combined = text.split("saved shots/scene.png")[-2].split("[prompts] context:")[-1]
                draws = {int(f) for f in re.findall(r"\[scene-trace\] applied f=(\d+) .*?early=1", combined)}
                fog = [int(f) for f in re.findall(r"\[scene-trace\] atmosphere f=(\d+) ", combined)]
                if a.expect_late_air == "on":
                    assert len(fog) == len(set(fog)) and len(fog) >= 20
                    assert set(fog) == draws, (draws-set(fog), set(fog)-draws)
                    print(f"Late atmosphere on {len(fog)} world frames")
                else:
                    assert draws and not fog
                    failed = "late atmosphere unavailable, using the scene composite" in text
                    assert failed == (a.expect_late_air == "fallback")
            if a.expect_zone:
                zone = "environment " + a.expect_zone.replace(",", " ")
                assert zone in read(), zone
                assert "rejected, using stock stage" not in read()
                assert "scene filter unavailable" not in read()
            if a.invalid_probes:
                assert "scene probes unavailable" in read()
                assert "scene filter applied" in read()
            if a.neural:
                log_text = read()
                if a.neural == "on":
                    assert "[scene-nr] DLSSNR evaluated " + a.size in log_text
                    assert "evaluate failed" not in log_text
                if a.neural == "fallback":
                    assert "[scene-nr] unavailable" in log_text and "DLSSNR evaluated" not in log_text
                if a.neural == "off":
                    assert "[scene-nr]" not in log_text
            if a.talk:
                # From the village entrance in the reference save.
                send("STICK_UP 265")
                time.sleep(4.9)
                send("A 6")
                time.sleep(2.0)
                shot("talk")
            if a.f1 or a.opaque_toggle or a.environment_menu or a.bake_menu or a.bake_toggle:
                def key(name):
                    send(f"keyev {name} 1")
                    time.sleep(.08)
                    send(f"keyev {name} 0")
                    time.sleep(.23)

                def pad(name, count=1):
                    for _ in range(count):
                        send(name + " 4")
                        time.sleep(.22)

                key("F1")
                time.sleep(.6)
                pad("L", 4)
                pad("DOWN")
                key("Return")
                pad("DOWN", ids.index("diffuse-gi"))
                key("Return")
                pad("DOWN")
                key("Return")
                shot("groups")
                if a.opaque_toggle:
                    # The first row is the global scene switch. Keep the live F1
                    # panel open so a single toggle updates the same scene.
                    def scan(name, enabled):
                        time.sleep(.30)
                        shot(name + "-start")
                        time.sleep(.85)
                        shot(name + "-end")
                        block = read().split("saved shots/" + name + "-start.png", 1)[1]
                        block = block.split("saved shots/" + name + "-end.png", 1)[0]
                        splits = re.findall(r"opaque split f=(\d+) pair=(\d+)", block)
                        applied = re.findall(r"applied f=(\d+) pair=(\d+) .*?early=1", block)
                        if enabled:
                            # Take both boundaries away from the capture markers.
                            # Every inner frame splits exactly once and draws early.
                            frames = [int(frame) for frame, pair in splits][1:-1]
                            assert len(frames) >= 10, (name, len(frames))
                            assert frames == list(range(frames[0], frames[-1] + 1)), (name, frames)
                            targets = [event for event in splits if frames[0] <= int(event[0]) <= frames[-1]]
                            draws = [event for event in applied if frames[0] <= int(event[0]) <= frames[-1]]
                            assert targets == draws, (name, targets, draws)
                            return len(frames)
                        assert not splits and "applied f=" not in block, block
                        return 0

                    initial = scan("lighting-on", True)
                    pad("LEFT")
                    scan("lighting-off", False)
                    pad("RIGHT")
                    restored = scan("lighting-restored", True)
                    print(f"F1 off/on: {initial} initial and {restored} restored early split/draws, 0 splits while off")
                if a.bake_toggle:
                    pad("DOWN", 11)
                    key("Return")
                    pad("DOWN")
                    for label, key_name, marker in (("enabled", None, None), ("disabled", "LEFT", "off"),
                                                     ("restored", "RIGHT", "hit")):
                        if key_name:
                            begin = len(read())
                            pad(key_name)
                            time.sleep(0.85)
                            assert f"[scene-bake] {marker} " in read()[begin:]
                        shot("bake-" + label)
                        print("Baking " + label, flush=True)
                        assert profile()
                elif a.bake_menu:
                    pad("DOWN", 11)
                    key("Return")
                    shot("baking")
                    pad("DOWN", 3)
                    key("Return")
                    shot("bake-status")
                    start = len(read())
                    pad("DOWN")
                    key("Return")
                    time.sleep(2.0)
                    shot("refreshed")
                    assert "[scene-bake] baked " in read()[start:], read()[start:][-900:]
                elif a.environment_menu:
                    pad("DOWN", 10)
                    key("Return")
                    shot("environment")
                elif a.f1:
                    pad("DOWN", 9)
                    key("Return")
                    shot("neural")
                    pad("DOWN", 6)
                    key("Return")
                    shot("status")
                key("F1")
            if a.walk_hub:
                # At the entrance translucent draws are always present. Walk deep
                # into the plaza and across the counter where they disappear.
                path = ("STICK_UP 487", "STICK_UP 405", "STICK_UPLEFT 440", "STICK_LEFT 502",
                        "STICK_RIGHT 436", "STICK_RIGHT 525", "STICK_DOWN 430", "STICK_DOWNLEFT 432",
                        "STICK_UPRIGHT 554", "RSTICK_RIGHT 441", "STICK_UP 540", "STICK_DOWN 510")
                for i, action in enumerate(path):
                    send(action)
                    time.sleep(2.2)
                    shot("walk"+str(i))
                time.sleep(.3)
            if a.reset:
                send("X 8")
                wait("Scene defaults restored", 8)
                wait("scene ray query off", 8)
                time.sleep(.35)
                shot("restored")
            if a.dump:
                send("dump")
                wait("[dump] frame 0 done", 35)
            if a.move:
                send("STICK_UP 50")
                time.sleep(1.5)
                shot("move")
                send("PLUS 4")
                time.sleep(1.0)
                shot("menu")
            s = read()
            print("\n".join(x for x in s.splitlines() if any(k in x for k in
                  ("[shader-mod]", "[scene-bake]", "[rm:diffuse-gi]", "Runtime Mods summary", "[crash]", "shader error", "failed to load"))))
            if not a.stock:
                assert "registered scene filter" in s
                expect = not (a.invalid or a.invalid_normal or a.msaa > 1 or opts.get("scene_enabled") == "false")
                assert ("scene filter applied" in s) == expect
                if a.profile:
                    assert bool(samples) == expect, "Verify the current scene, not only the first village"
                if a.invalid or a.invalid_normal:
                    assert "scene filter unavailable" in s
                if expect and (target / "shaders/scene.normal.glsl").exists():
                    assert "normals 1" in s
                if expect and a.legacy:
                    assert "normals 0" in s
                debug = (opts.get("scene_45", "正常") != "正常" and opts.get("scene_43") != "false"
                         and float(opts.get("scene_44", "0.85")) > 0 and opts.get("scene_35") != "关闭"
                         and "[scene-bake]" in s)
                wants_rt = opts.get("scene_7") == "true" and expect and not debug
                if expect and (target / "shaders/scene.post.glsl").exists():
                    mode = {"关闭": 0, "自动": 1, "手动": 2}[opts.get("scene_26", "关闭")]
                    enabled = not debug and bool(mode) and float(opts.get("scene_28", "0.90")) > 0
                    before = s.split("Scene defaults restored")[0]
                    assert ("scene post unavailable" in before) == (a.invalid_post and enabled)
                    assert ("scene post active" in before) == (enabled and not a.invalid_post)
                    if enabled and not a.invalid_post:
                        assert f"scene post active mode {mode} " in before
                    if a.reset:
                        after = s.split("Scene defaults restored", 1)[1]
                        assert "scene post active" not in after
                        if enabled and not a.invalid_post:
                            assert "scene post off mode 0 " in after
                elif not expect:
                    assert "scene post active" not in s
                assert ("scene ray query active" in s) == (wants_rt and not a.no_ray_query)
                if wants_rt and a.no_ray_query:
                    assert "ray query unavailable, using screen-space lighting" in s
                if a.walk_hub and expect:
                    section = s.split("saved shots/scene.png")[-1]
                    events = re.findall(r"\[scene-trace\] applied f=(\d+) .*?opaque=(\d)", section)
                    frames = [int(f) for f, _ in events]
                    opaque = sum(int(o) for _, o in events)
                    assert frames and opaque > 0, "Exercise the opaque-only Hub view"
                    assert frames == list(range(frames[0], frames[-1]+1)), "Skipped or repeated lighting pass"
                    print(f"Hub: {len(frames)} consecutive frames, {opaque} opaque-only frames")
                assert "[crash]" not in s and "FATAL:" not in s
        finally:
            if proc.poll() is None:
                proc.terminate()
            proc.wait(timeout=12)


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("tag")
    p.add_argument("--scene", default="town")
    p.add_argument("--area")
    p.add_argument("--cache", type=Path)
    p.add_argument("--size", default="1280x720")
    p.add_argument("--msaa", type=int, default=1)
    p.add_argument("--delay", type=float, default=2.0)
    p.add_argument("--profile-pairs", type=int, default=3, help="Number of two-frame GPU profiles to request with --profile")
    p.add_argument("--config", action="append", default=[])
    p.add_argument("--visit", choices=("hub","bherna"))
    p.add_argument("--walk-hub", action="store_true")
    p.add_argument("--talk", action="store_true", help="Capture village dialogue from the Bherna reference position")
    p.add_argument("--expect-late-air", choices=("on", "off", "fallback"))
    p.add_argument("--invalid-air", action="store_true", help="Test the early composite fallback on Scene FX 11")
    p.add_argument("--bake-cache", type=Path, help="Seed the test directory with baked .lrp files")
    p.add_argument("--expect-bake", choices=("baked", "hit", "off", "failed", "absent", "volatile"))
    p.add_argument("--bake-toggle", action="store_true", help="Profile the same scene with F1 baking on/off/on")
    p.add_argument("--bake-menu", action="store_true", help="Test F1 bake status and manual refresh")
    p.add_argument("--expect-zone", help="Check location, e.g. kind=1,map=1,area=6,night=1,probes=1")
    p.add_argument("--environment-menu", action="store_true", help="Open the environment section (Scene FX 9 with NR)")
    p.add_argument("--invalid-probes", action="store_true", help="Check optional cache failure on Scene FX 9")
    p.add_argument("--f1", action="store_true", help="Capture F1 groups, DLSSNR controls and renderer status")
    p.add_argument("--opaque-toggle", action="store_true",
                   help="Verify the actual opaque split, snapshot invalidation and early draw across F1 off/on")
    p.add_argument("--neural", choices=("on", "off", "fallback"), help="Assert the observed NR backend state")
    p.add_argument("--trace", action="store_true")
    p.add_argument("--camera-log", action="store_true")
    p.add_argument("--no-ray-query", action="store_true")
    p.add_argument("--legacy", action="store_true", help="Check a legacy two-pass source with the new host")
    p.add_argument("--invalid-post", action="store_true", help="Check lighting survives optional post shader failure")
    p.add_argument("--invalid-normal", action="store_true", help="Verify normal prepass failure handling")
    p.add_argument("--reset", action="store_true", help="Test the Lua reset callback with --config scene_7=true")
    for k in ("dump", "stock", "invalid", "move", "compat", "profile", "snapshot"):
        p.add_argument("--" + k, action="store_true")
    for k, default in (("game", GAME), ("source", SOURCE), ("host", BASE), ("fixture", FIXTURE)):
        p.add_argument("--" + k, type=lambda v: Path(v).resolve(), default=default)
    args = p.parse_args()
    if args.profile_pairs < 1:
        p.error("--profile-pairs must be positive")
    if args.walk_hub:
        args.visit = "hub"
    args.visit_id = 0 if args.visit == "hub" else 1
    run(args)
