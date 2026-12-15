"""Stream the store and a materialized /usr into mkfs.erofs."""

import json
import os
import sys
import tarfile
from pathlib import Path


def link(name, target, kind=tarfile.SYMTYPE):
    entry = tarfile.TarInfo(str(name))
    entry.type = kind
    entry.linkname = str(target)
    entry.mode = 0o777
    archive.addfile(entry)


def materialize(name, source, mode="symlink", tree=None):
    if mode == "direct-symlink" or not source.is_relative_to("/nix/store"):
        link(name, source)
    elif source.name == "*":
        materialize(name, source.parent)
    elif source.is_symlink():
        # Preserve relative aliases (including *.wants/) when their
        # destination exists in the merged tree at the same location.
        target = source.readlink()
        if tree and not target.is_absolute():
            base, directory = tree
            dest = Path(os.path.normpath(name.parent / target))
            if dest.is_relative_to(base) and (directory / dest.relative_to(base)).exists():
                return link(name, target)
        path = Path(os.path.normpath(source.parent.resolve() / target))
        materialize(name, path, mode, tree)
    elif source.is_dir():
        archive.add(source, str(name), recursive=False)
        for child in sorted(source.iterdir()):
            materialize(name / child.name, child, tree=tree or (name, source))
    elif mode == "symlink":
        link(name, source.resolve(strict=True).relative_to("/"), tarfile.LNKTYPE)
    else:
        entry = tarfile.TarInfo(str(name))
        entry.size = source.stat().st_size
        entry.mode = int(mode, 8)
        with source.open("rb") as data:
            archive.addfile(entry, data)


paths, layout = map(Path, sys.argv[1:])
with tarfile.open(fileobj=sys.stdout.buffer, mode="w|", format=tarfile.GNU_FORMAT) as archive:
    for path in paths.read_text().splitlines():
        archive.add(path)
    for name, entry in json.loads(layout.read_text()).items():
        materialize(Path(name), Path(entry["source"]), entry.get("mode", "symlink"))
