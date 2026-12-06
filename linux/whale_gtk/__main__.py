from __future__ import annotations

import argparse
import importlib.util
import json
import sys

from . import __version__
from .paths import resolve_paths


def self_check() -> dict:
    paths = resolve_paths()
    return {
        "ok": importlib.util.find_spec("gi") is not None,
        "version": __version__,
        "appRoot": str(paths.app_root),
        "configHome": str(paths.config_home),
        "dataHome": str(paths.data_home),
        "gtk4": importlib.util.find_spec("gi") is not None,
    }


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description="鲸鲸 Linux GTK4 控制台")
    parser.add_argument("--self-check", action="store_true")
    args = parser.parse_args(argv)
    if args.self_check:
        result = self_check()
        print(json.dumps(result, ensure_ascii=False))
        return 0 if result["ok"] else 2
    from .window import WhaleApplication
    return WhaleApplication().run(sys.argv[:1])


if __name__ == "__main__":
    sys.exit(main())
