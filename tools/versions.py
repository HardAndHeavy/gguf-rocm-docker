#!/usr/bin/env python3
"""Sync or check the pinned defaults from versions.json (no Docker needed)."""

import argparse
import json
from pathlib import Path
import re

ROOT = Path(__file__).resolve().parents[1]


def replace(text, pattern, value):
    text, count = re.subn(pattern, lambda _: value, text, flags=re.MULTILINE)
    if count != 1:
        raise ValueError(f"expected one match for {pattern!r}, found {count}")
    return text


def update(data):
    images = data["images"]
    for key, image in images.items():
        if not re.fullmatch(r"[^\s@]+@sha256:[0-9a-f]{64}", image):
            raise ValueError(f"images.{key} must be pinned by digest")
    release = data["version"]
    colibri = data["colibri"]
    if not re.fullmatch(r"[0-9a-f]{40}", colibri["revision"]):
        raise ValueError("colibri.revision must be a full Git commit SHA")

    image_vars = {
        "OPENWEBUI_IMAGE": images["open_webui"],
        "LLAMA_SERVER_IMAGE": images["llama_server"],
        "STRATA_IMAGE": images["strata"],
        "COLIBRI_ROCM_IMAGE": images["colibri_rocm"],
        "COLIBRI_REF": colibri["revision"],
        "COLIBRI_IMAGE": f"gguf-rocm-colibri:{release}",
        "COLIBRI_VULKAN_IMAGE": f"gguf-rocm-colibri:{release}-vulkan",
    }
    for profile, variables in {
        "bench-webui": ("OPENWEBUI_IMAGE",),
        "colibri": ("OPENWEBUI_IMAGE", "COLIBRI_ROCM_IMAGE", "COLIBRI_REF", "COLIBRI_IMAGE"),
        "colibri-vulkan": ("COLIBRI_VULKAN_IMAGE",),
        "llama": ("OPENWEBUI_IMAGE", "LLAMA_SERVER_IMAGE"),
        "strata": ("OPENWEBUI_IMAGE", "STRATA_IMAGE"),
    }.items():
        path = ROOT / f"compose.{profile}.yaml"
        text = path.read_text(encoding="utf-8")
        for var in variables:
            text = replace(text, rf"\$\{{{var}:-[^}}]+\}}", f"${{{var}:-{image_vars[var]}}}")
        yield path, text

    for backend in ("colibri", "colibri-vulkan"):
        path = ROOT / "docker" / f"{backend}.Dockerfile"
        text = path.read_text(encoding="utf-8")
        text = replace(text, r"^# syntax=.*$", f'# syntax={images["dockerfile"]}')
        args = {"DEBIAN_IMAGE": images["debian"], "COLIBRI_REF": colibri["revision"]}
        if backend == "colibri":
            args["ROCM_IMAGE"] = images["colibri_rocm"]
        for arg, value in args.items():
            text = replace(text, rf"^ARG {arg}=.*$", f"ARG {arg}={value}")
        text = replace(text, r'org\.opencontainers\.image\.version="[^"]+"',
                       f'org.opencontainers.image.version="{release}"')
        yield path, text

    path = ROOT / ".env.example"
    text = path.read_text(encoding="utf-8")
    for key in ("COLIBRI_IMAGE", "COLIBRI_VULKAN_IMAGE", "COLIBRI_ROCM_IMAGE"):
        text = replace(text, rf"^# {key}=.*$", f'# {key}={image_vars[key].split("@", 1)[0]}')
    yield path, text

    # Never rewrite the upstream marker automatically: review the vendored script first.
    strata = images["strata"].split("@", 1)[0].rsplit(":", 1)[1].split("-rocm-")[0]
    entrypoint = ROOT / "docker" / "strata-entrypoint.sh"
    if f"# Upstream: Niko1221/Strata v{strata}," not in entrypoint.read_text(encoding="utf-8"):
        raise ValueError(f"Review docker/strata-entrypoint.sh against Strata v{strata} first")

    path = ROOT / "README.md"
    text = path.read_text(encoding="utf-8")
    rows = [("gguf-rocm-docker", release),
            ("Colibri (HIP и Vulkan)", f'{colibri["version"]} (`{colibri["revision"][:8]}`)')]
    for title, key in (("База Colibri HIP", "colibri_rocm"), ("llama.cpp API", "llama_server"),
                       ("Strata (RDNA4)", "strata"), ("Open WebUI", "open_webui"),
                       ("База Colibri Vulkan", "debian"), ("Dockerfile frontend", "dockerfile")):
        rows.append((title, f'`{images[key].split("@", 1)[0]}`'))
    table = "| Компонент | Версия |\n|---|---|\n" + "".join(f"| {name} | {pin} |\n" for name, pin in rows)
    yield path, replace(text, r"(?s)<!-- versions:begin -->\n.*?<!-- versions:end -->",
                        "<!-- versions:begin -->\n" + table + "<!-- versions:end -->")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("command", choices=("check", "sync"))
    args = parser.parse_args()
    stale = []
    try:
        data = json.loads((ROOT / "versions.json").read_text(encoding="utf-8"))
        files = list(update(data))
    except (OSError, KeyError, ValueError) as error:
        parser.exit(1, f"{error}\n")
    for path, text in files:
        if path.read_text(encoding="utf-8") != text:
            if args.command == "sync":
                path.write_text(text, encoding="utf-8")
            else:
                stale.append(str(path.relative_to(ROOT)))
    if stale:
        parser.exit(1, f"Stale version pins: {', '.join(stale)}. Run make versions.\n")


if __name__ == "__main__":
    main()
