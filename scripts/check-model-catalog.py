#!/usr/bin/env python3
import argparse
import hashlib
import json
import re
import sys
from pathlib import Path

PATTERN = re.compile(
    r'ModelFile\(\s*'
    r'remotePath:\s*"([^"]*)",\s*'
    r'localPath:\s*"([^"]*)",\s*'
    r'revision:\s*"([^"]*)",\s*'
    r'size:\s*([0-9_]+),\s*'
    r'hashKind:\s*\.(sha256|gitBlobOid),\s*'
    r'hashValue:\s*"([^"]*)",\s*'
    r'gitObjectID:\s*"([^"]*)",\s*'
    r'lfsObjectID:\s*(nil|"[^"]*")\)',
    re.DOTALL,
)


def parse_catalog(path):
    text = path.read_text()
    entries = []
    for match in PATTERN.finditer(text):
        remote, local, revision, size, kind, value, git_oid, lfs = match.groups()
        lfs_oid = None if lfs == "nil" else lfs.strip('"')
        entries.append(
            {
                "remote": remote,
                "local": local,
                "revision": revision,
                "size": int(size.replace("_", "")),
                "kind": kind,
                "value": value,
                "git_oid": git_oid,
                "lfs_oid": lfs_oid,
            }
        )
    return entries


def load_trees(directory):
    trees = {}
    for path in sorted(directory.glob("*.json")):
        stem = path.stem
        if "@" not in stem:
            continue
        revision = stem.rsplit("@", 1)[1]
        items = json.loads(path.read_text())
        trees[revision] = {item["path"]: item for item in items if item.get("type") == "file"}
    return trees


def blob_oid(data):
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def check(entries, trees, kokoro_root, parakeet_root):
    errors = []
    for entry in entries:
        label = f'{entry["revision"][:8]}:{entry["remote"]}'
        tree = trees.get(entry["revision"])
        if tree is None:
            errors.append(f"{label}: missing saved list for revision {entry['revision']}")
            continue
        item = tree.get(entry["remote"])
        if item is None:
            errors.append(f"{label}: path is absent at its revision")
            continue
        if item.get("size") != entry["size"]:
            errors.append(f"{label}: size {entry['size']} != saved {item.get('size')}")
        oid = item.get("oid")
        if oid and entry["git_oid"] != oid:
            errors.append(f"{label}: git oid {entry['git_oid']} != saved {oid}")
        lfs = item.get("lfs")
        if lfs:
            lfs_oid = lfs["oid"]
            if entry["kind"] != "sha256" or entry["value"] != lfs_oid:
                errors.append(f"{label}: hash kind/value does not match LFS sha256 {lfs_oid}")
            if entry["lfs_oid"] != lfs_oid:
                errors.append(f"{label}: lfsObjectID does not match LFS sha256 {lfs_oid}")
        else:
            if entry["lfs_oid"] is not None:
                errors.append(f"{label}: non-LFS file has lfsObjectID")
            if entry["kind"] == "gitBlobOid":
                if entry["value"] != oid:
                    errors.append(f"{label}: git blob oid {entry['value']} != saved {oid}")
            else:
                if not re.fullmatch(r"[0-9a-f]{64}", entry["value"]):
                    errors.append(f"{label}: malformed sha256 {entry['value']}")
                root = kokoro_root if entry["local"].startswith(("kokoro-82m-coreml/", "kokoro/")) else parakeet_root
                file = root / entry["local"]
                if file.is_file():
                    data = file.read_bytes()
                    if blob_oid(data) != oid:
                        errors.append(f"{label}: local copy blob oid does not match saved {oid}")
                    if hashlib.sha256(data).hexdigest() != entry["value"]:
                        errors.append(f"{label}: local sha256 differs from catalog")
    return errors


def main(argv):
    root = Path(__file__).resolve().parents[1]
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--catalog",
        default=str(root / "Sources/AmapoaniSpeech/Models/ModelCatalog.swift"),
    )
    parser.add_argument("--trees", default=str(root / "work/hf-trees"))
    parser.add_argument(
        "--source-kokoro",
        default=str(root / "work/bakeoff/home/.cache/fluidaudio/Models"),
    )
    parser.add_argument(
        "--source-parakeet",
        default=str(root / "work/bakeoff/models/parakeet-ultra"),
    )
    args = parser.parse_args(argv)
    entries = parse_catalog(Path(args.catalog))
    if not entries:
        print("no catalog entries found", file=sys.stderr)
        return 2
    trees = load_trees(Path(args.trees))
    errors = check(
        entries,
        trees,
        Path(args.source_kokoro),
        Path(args.source_parakeet),
    )
    for error in errors:
        print(error, file=sys.stderr)
    if errors:
        return 1
    print(f"{len(entries)} catalog files match the saved lists")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
