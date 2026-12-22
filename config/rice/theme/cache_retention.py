"""Evict only owned hash-named palette cache records after a successful write."""

import re


def prune(directory, limit):
    try:
        records = []
        for path in directory.iterdir():
            if not re.fullmatch(r"[0-9a-f]{64}\.json", path.name) or path.is_symlink():
                continue
            try:
                if path.is_file():
                    records.append((path.stat().st_mtime_ns, path))
            except FileNotFoundError:
                pass
        for _modified, path in sorted(records, reverse=True)[limit:]:
            path.unlink(missing_ok=True)
    except OSError:
        pass
