"""Stream the store and a materialized /usr into mkfs.erofs."""

import json
import os
import sys
import tarfile
from pathlib import Path


def link(name, target, kind=tarfile.SYMTYPE):
    entry = tarfile.TarInfo(name)
    entry.type = kind
    entry.linkname = str(target)
    entry.mode = 0o777
    archive.addfile(entry)


def materialize(name, source, mode="symlink", root=None):
    if mode == "direct-symlink" or not source.is_relative_to("/nix/store"):
        link(name, source)
    elif source.name == "*":
        materialize(name, source.parent)
    elif source.is_symlink():
        # Preserve aliases within a tree (e.g. *.wants/). A relative link
        # escaping its package subtree would break after relocation.
        target = source.readlink()
        path = Path(os.path.normpath(source.parent.resolve() / target))
        if root and not target.is_absolute() and path.is_relative_to(root):
            link(name, target)
        else:
            materialize(name, path, mode)
    elif source.is_dir():
        archive.add(source, name, recursive=False)
        for child in sorted(source.iterdir()):
            materialize(f"{name}/{child.name}", child, root=root or source)
    elif mode == "symlink":
        link(name, source.resolve(strict=True).relative_to("/"), tarfile.LNKTYPE)
    else:
        entry = tarfile.TarInfo(name)
        entry.size = source.stat().st_size
        entry.mode = int(mode, 8)
        with source.open("rb") as data:
            archive.addfile(entry, data)


paths, layout = map(Path, sys.argv[1:])
with tarfile.open(fileobj=sys.stdout.buffer, mode="w|", format=tarfile.GNU_FORMAT) as archive:
    for path in paths.read_text().splitlines():
        archive.add(path)
    for name, entry in json.loads(layout.read_text()).items():
        materialize(name, Path(entry["source"]), entry.get("mode", "symlink"))
