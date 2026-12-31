"""Assemble a Win64 preview plus a portable source patch, using only explicit inputs."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile

HERE = Path(__file__).resolve().parent
STEM = "MHGUXX_Light_Reconstruction_v0.6.0_Relink_Win64"
MOD = "runtime_mods/diffuse-gi/"
FILES = [MOD + x for x in ("mod.ini", "main.lua", "shaders/scene.normal.glsl", "shaders/scene.half.glsl", "shaders/scene.mix.glsl", "shaders/scene.post.glsl")]
HOST = [
    "docs/RUNTIME-MOD-SHADERS.md", "runtime/camera_jitter.h", "runtime/hle/camera_jitter.c",
    "runtime/settings_panel.cpp", "tests/test_settings_panel.cpp", "runtime/runtime_mod_ui.h",
    "runtime/main.c", "runtime/nvn/scene_pass.h", "runtime/nvn/vulkan/exec.c",
    "runtime/nvn/vulkan/mod_shaders.c", "runtime/nvn/vulkan/mod_shaders.h",
    "runtime/nvn/vulkan/scene_ray_query.h", "runtime/nvn/vulkan/device.c", "runtime/nvn/vulkan/shaders.c",
    "runtime/nvn/vulkan/vk.h", "runtime/runtime_mod_internal.h", "runtime/runtime_mod_lua.c",
    "runtime/nvn/vulkan/scene_filter.h", "runtime/runtime_mod.c", "runtime/runtime_render_hooks.h",
    "tests/mod-shaders/first/shaders/scene.normal.glsl", "tests/mod-shaders/first/shaders/scene.post.glsl",
    "tests/mod-shaders/first/shaders/scene.half.glsl", "tests/mod-shaders/first/shaders/scene.mix.glsl",
    "tests/mod-shaders/second/shaders/scene.mix.glsl", "tests/test_mod_shaders.c", "tests/test_runtime_mod.c",
]
BASE = "5cbe6218446a758b0c383a8d90f38dbd4646f66c"


def archive(path, entries):
    with ZipFile(path, "w", ZIP_DEFLATED, compresslevel=7) as z:
        for name, payload in entries.items():
            z.writestr(name, payload)
    with ZipFile(path) as z:
        assert z.testzip() is None and sorted(z.namelist()) == sorted(entries)
        for name, payload in entries.items():
            assert z.read(name) == payload
    print(path, path.stat().st_size)


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--repo", type=Path, required=True)
    p.add_argument("--dist", type=Path, required=True)
    p.add_argument("--qa", type=Path, required=True)
    args = p.parse_args()
    repo = args.repo.resolve()
    args.dist.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as scratch:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(scratch) / "index"))

        def git(*a):
            return subprocess.check_output(["git", "-c", "core.whitespace=cr-at-eol", *a], cwd=repo, env=env)

        git("read-tree", BASE)
        git("add", "--", *HOST)
        git("diff", "--cached", "--check", BASE)
        patch = git("diff", "--cached", "--binary", BASE, "--", *HOST)
        assert patch.count(b"diff --git ") == len(HOST)
        (HERE / "host.patch").write_bytes(patch)
        git("read-tree", BASE)
        git("apply", "--check", "--cached", str(HERE / "host.patch"))
    mod = {name: (HERE / name).read_bytes() for name in FILES}
    cmd = (HERE / "Play-DiffuseGI.cmd").read_text(encoding="ascii").replace("\n", "\r\n").encode("ascii")
    relink_notices = (repo / "THIRD_PARTY_NOTICES").read_bytes()
    relink_notices = relink_notices.replace(b"MEKCCK; see LICENSE.", b"MEKCCK; see LICENSE-RELINK.", 1)
    common = {
        "README.md": (HERE / "README.md").read_bytes(),
        "LICENSE": (HERE / "LICENSE").read_bytes(),
        "LICENSE-RELINK": (repo / "LICENSE").read_bytes(),
        "THIRD_PARTY_NOTICES": relink_notices,
    }
    prefix = "DiffuseGI-Preview/"
    preview = {prefix + name: data for name, data in {**common, **mod}.items()}
    preview[prefix + "mhguxx-relink.exe"] = (repo / "build/mhguxx-relink.exe").read_bytes()
    preview["Play-DiffuseGI.cmd"] = cmd
    archive(args.dist / (STEM + ".zip"), preview)
    src = {**common, **mod, "Play-DiffuseGI.cmd": cmd, "package.py": Path(__file__).read_bytes(),
           "host.patch": patch, "qa/relink_diffuse_gi.py": args.qa.read_bytes()}
    archive(args.dist / (STEM + "_source.zip"), src)


if __name__ == "__main__":
    main()
