#!/usr/bin/env python3
"""Render the current Rice Matugen templates in scratch, without desktop IPC."""
import argparse
import configparser
import json
import os
from pathlib import Path
import shutil
import tempfile
import tomllib
from unittest.mock import patch

from test_matugen_cache import ROOT, theme

SEEDS = ("101010", "f4f4f4", "4675ac", "b0404d", "3c8e56", "d2a32d",
         "8d58b2", "25a3a3", "ff8000", "777777", "1a263a", "f4b5cf")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--no-desktop", action="store_true", help="Always isolated; retained for documented usage")
    parser.parse_args()
    if not shutil.which("matugen"):
        parser.error("Matugen is required; template source is not a standalone config")
    with tempfile.TemporaryDirectory(prefix="rice-palette-matrix-") as directory:
        scratch = Path(directory)
        config = scratch / "config"
        shutil.copytree(ROOT / "config/matugen", config / "matugen")
        with patch.dict(os.environ, XDG_CACHE_HOME=str(scratch / "cache")):
            for seed in SEEDS:
                image = scratch / (seed + ".ppm")
                image.write_bytes(b"P6\n16 16\n255\n" + bytes.fromhex(seed) * 256)
                for mode in ("dark", "light"):
                    theme.render_matugen(image, config, mode)
                    outputs = theme.configured_matugen_outputs(config)
                    for name in outputs:
                        path = config / name
                        source = path.read_text()
                        if not source.strip() or "{{" in source or "<*" in source:
                            raise ValueError(f"{seed}/{mode}: unrendered or empty template {name}")
                        if path.suffix == ".toml":
                            tomllib.loads(source)
                        elif path.suffix == ".json":
                            json.loads(source)
                        elif name.startswith(("qt5ct/", "qt6ct/")):
                            palette = configparser.ConfigParser()
                            palette.read_string(source)
                            for state in ("active_colors", "disabled_colors", "inactive_colors"):
                                colors = palette["ColorScheme"][state].split(",")
                                if len(colors) != 21 or any(not c.strip().startswith("#") for c in colors):
                                    raise ValueError(f"{name}: invalid {state}")
                    tokens = json.loads(theme.stage_adaptive_theme(image, config, mode)[0])
                    if not tokens["contrast"]["satisfied"]:
                        raise ValueError(f"{seed}/{mode}: unsatisfied contrast {tokens['contrast']}")
                    print(f"PASS {seed} {mode}: {len(outputs)} outputs", flush=True)
    print(f"PASS {len(SEEDS) * 2} palette cases")


if __name__ == "__main__":
    main()
