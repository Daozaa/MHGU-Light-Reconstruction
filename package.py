"""Build the Runtime Mod ZIP and, optionally, the Windows compatibility bundle."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

HERE = Path(__file__).resolve().parent
STEM = "MHGUXX_Light_Reconstruction_v0.9.2"
MOD = "runtime_mods/diffuse-gi"
FILES = ("mod.ini", "main.lua", "settings_groups.ini", "shaders/scene.normal.glsl", "shaders/scene.half.glsl",
         "shaders/scene.mix.glsl", "shaders/scene.post.glsl", "shaders/scene.environment.glsl",
         "shaders/scene.air.glsl", "shaders/scene.probes.glsl", "shaders/6451e52f4661b1b0.frag.env.glsl",
         "shaders/2857ac32c348457a.frag.env.glsl", "shaders/b565c7c201acd604.frag.env.glsl")
HOST = (
    "docs/RUNTIME-MOD-SHADERS.md",
    "Makefile",
    "docs/SCENE-NR-033.md",
    "runtime/camera_jitter.h",
    "runtime/hle/camera_jitter.c",
    "runtime/nvn/vulkan/scene_ray_query.h",
    "runtime/nvn/scene_pass.h",
    "runtime/nvn/vulkan/exec.c",
    "runtime/nvn/vulkan/device.c",
    "runtime/nvn/vulkan/vk.h",
    "runtime/nvn/vulkan/fsr.c",
    "runtime/nvn/vulkan/scene_nr.h",
    "runtime/runtime_mod.c",
    "runtime/runtime_mod_lua.c",
    "runtime/nvn/vulkan/mod_shaders.c",
    "runtime/nvn/vulkan/mod_shaders.h",
    "runtime/nvn/vulkan/scene_filter.h",
    "runtime/nvn/vulkan/probe_bake.c",
    "runtime/nvn/vulkan/probe_bake.h",
    "runtime/nvn/vulkan/probe_worker.c",
    "runtime/nvn/vulkan/scene_baked.h",
    "tests/test_probe_bake.c",
    "tests/test_probe_worker.c",
    "runtime/runtime_render_hooks.h",
    "tests/mod-shaders/first/shaders/scene.half.glsl",
    "tests/mod-shaders/first/shaders/scene.environment.glsl",
    "tests/mod-shaders/first/shaders/scene.probes.glsl",
    "tests/mod-shaders/first/shaders/scene.air.glsl",
    "tests/mod-shaders/first/shaders/0011223344556679.frag.env.glsl",
    "tests/test_mod_shaders.c",
    "tests/test_runtime_mod.c",
)
BASE = "a39aa2c580d9a593076ceeb20363c34d21bc59bd"


def archive(path, entries):
    with ZipFile(path, "w", ZIP_DEFLATED, compresslevel=7) as z:
        for name, payload in entries.items():
            z.writestr(name, payload)
    with ZipFile(path) as z:
        assert z.testzip() is None and sorted(z.namelist()) == sorted(entries)
        for name, payload in entries.items():
            assert z.read(name) == payload
    print(path, path.stat().st_size)


def get_host_patch(repo):
    with tempfile.TemporaryDirectory() as scratch:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(scratch) / "index"))

        def git(*args):
            return subprocess.check_output(
                ["git", "-c", "core.autocrlf=false", *args], cwd=repo, env=env
            )

        git("read-tree", BASE)
        git("add", "--", *HOST)
        actual = git("diff", "--cached", "--name-only", BASE).decode().splitlines()
        if set(actual) != set(HOST):
            raise ValueError("The Relink checkout does not have the complete scene filter + NR changes")
        git("diff", "--cached", "--check", BASE)
        patch = git("diff", "--cached", "--binary", BASE)
        git("read-tree", BASE)
        subprocess.run(["git", "apply", "--check", "--cached", "-"], input=patch,
                       cwd=repo, env=env, check=True)
    return patch


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dist", type=Path, required=True)
    parser.add_argument("--repo", type=Path)
    parser.add_argument("--qa", type=Path)
    args = parser.parse_args()
    if (args.repo is None) != (args.qa is None):
        parser.error("--repo and --qa are required together for host and source ZIPs")
    args.dist.mkdir(parents=True, exist_ok=True)

    docs = {name: (HERE / name).read_bytes() for name in ("README.md", "LICENSE")}
    mod = {name: (HERE / MOD / name).read_bytes() for name in FILES}
    groups = mod["settings_groups.ini"].decode("utf-8").splitlines()
    ids = [item.strip() for line in groups if line for item in line.split("|", 1)[1].split(",")]
    expected = {f"scene_{i}" for i in range(46) if i != 5} | {"nr_status", "bake_status", "bake_refresh"}
    if len(ids) != len(expected) or set(ids) != expected:
        raise ValueError("F1 group membership missing or duplicated")
    archive(args.dist / f"{STEM}_RuntimeMod.zip",
            {f"diffuse-gi/{name}": data for name, data in {**mod, **docs}.items()})
    if args.repo is None:
        return

    repo = args.repo.resolve()
    patch = get_host_patch(repo)
    if (repo / "obj/scene_nr.id").read_text().strip() != "1":
        raise ValueError("Rebuild the Win64 host with SCENE_NR=033")
    (HERE / "host.patch").write_bytes(patch)
    upstream = {
        "LICENSE-RELINK": (repo / "LICENSE").read_bytes(),
        "THIRD_PARTY_NOTICES": (repo / "THIRD_PARTY_NOTICES").read_bytes().replace(
            b"MEKCCK; see LICENSE.", b"MEKCCK; see LICENSE-RELINK.", 1
        ),
    }
    for name, data in upstream.items():
        (HERE / name).write_bytes(data)
    archive(args.dist / f"{STEM}_Upgrade_Win64.zip", {
        "mhguxx-relink.exe": (repo / "build/mhguxx-relink.exe").read_bytes(),
        "licenses/Light-Reconstruction-Relink-LICENSE.txt": upstream["LICENSE-RELINK"],
        "licenses/Light-Reconstruction-ThirdParty.txt": upstream["THIRD_PARTY_NOTICES"],
        **{f"{MOD}/{name}": data for name, data in {**mod, **docs}.items()},
    })
    archive(args.dist / f"{STEM}_source.zip", {
        **docs, **upstream,
        **{f"{MOD}/{name}": data for name, data in mod.items()},
        "package.py": Path(__file__).read_bytes(),
        "host.patch": patch,
        "qa/relink_diffuse_gi.py": args.qa.read_bytes(),
    })


if __name__ == "__main__":
    main()
