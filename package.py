"""Build the Runtime Mod ZIP and, optionally, the Windows compatibility bundle."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

HERE = Path(__file__).resolve().parent
STEM = "MHGUXX_Light_Reconstruction_v0.6.1"
MOD = "runtime_mods/diffuse-gi"
FILES = ("mod.ini", "main.lua", "shaders/scene.normal.glsl", "shaders/scene.half.glsl",
         "shaders/scene.mix.glsl", "shaders/scene.post.glsl")
HOST = (
    "docs/RUNTIME-MOD-SHADERS.md",
    "runtime/camera_jitter.h",
    "runtime/hle/camera_jitter.c",
    "runtime/nvn/vulkan/mod_shaders.c",
    "runtime/nvn/vulkan/mod_shaders.h",
    "runtime/nvn/vulkan/scene_filter.h",
    "runtime/runtime_render_hooks.h",
    "tests/mod-shaders/first/shaders/scene.post.glsl",
    "tests/test_mod_shaders.c",
    "tests/test_runtime_mod.c",
)
BASE = "66b471243f5aa8e4952989712caa118865f586ed"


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
            raise ValueError("The Relink checkout does not have the complete scene post change")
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
    archive(args.dist / f"{STEM}_RuntimeMod.zip",
            {f"diffuse-gi/{name}": data for name, data in {**mod, **docs}.items()})
    if args.repo is None:
        return

    repo = args.repo.resolve()
    patch = get_host_patch(repo)
    (HERE / "host.patch").write_bytes(patch)
    upstream = {
        "LICENSE-RELINK": (repo / "LICENSE").read_bytes(),
        "THIRD_PARTY_NOTICES": (repo / "THIRD_PARTY_NOTICES").read_bytes().replace(
            b"MEKCCK; see LICENSE.", b"MEKCCK; see LICENSE-RELINK.", 1
        ),
    }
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
