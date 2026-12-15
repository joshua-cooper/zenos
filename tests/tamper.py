"""Corrupt one data byte or the detached signature in a test VM."""
import base64
import json
import subprocess
import sys

with open("disk.raw", "r+b") as disk:
    table = json.loads(subprocess.check_output(["sfdisk", "--json", "disk.raw"]))["partitiontable"]
    uuids = [p["uuid"] for p in table["partitions"]]
    if len(set(uuids)) != len(uuids):
        raise ValueError("duplicate partition UUID after update")
    part, = (p for p in table["partitions"] if p.get("name") == sys.argv[1])
    offset = part["start"] * table["sectorsize"]
    if not part["name"].endswith("_verity_sig"):
        # Default to the padding in block zero so blkid still sees EROFS.
        if len(sys.argv) > 2:
            offset += int(sys.argv[2])
        disk.seek(offset)
        byte = disk.read(1)[0]
        disk.seek(offset)
        disk.write(bytes([byte ^ 1]))
        sys.exit()

    # Leave the signature partition's JSON and hash intact.
    disk.seek(offset)
    encoded = disk.read(part["size"] * table["sectorsize"])
    signature = json.loads(encoded.rstrip(b"\0"))["signature"].encode()
    der = bytearray(base64.b64decode(signature, validate=True))
    der[-1] ^= 1
    disk.seek(offset + encoded.index(signature))
    disk.write(base64.b64encode(der))
