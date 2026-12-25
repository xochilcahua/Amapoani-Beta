#!/usr/bin/env python3
import hashlib
import json
import sys
from pathlib import Path

KOKORO_ROOT = "kokoro-82m-coreml/ANE-v3/8707eee7982d47e7d8010b20af482dff78ef3ca4/en"
KOKORO_ENTRIES = [
    f"{KOKORO_ROOT}/manifest.json",
    f"{KOKORO_ROOT}/vocab.json",
    f"{KOKORO_ROOT}/base-index-v3.json",
    f"{KOKORO_ROOT}/vocoder-v2-index-v3.json",
    f"{KOKORO_ROOT}/base/KokoroAlbert.mlmodelc",
    f"{KOKORO_ROOT}/base/KokoroPostAlbert.mlmodelc",
    f"{KOKORO_ROOT}/base/KokoroProsody_v2.mlmodelc",
    f"{KOKORO_ROOT}/base/KokoroTail_v2.mlmodelc",
    f"{KOKORO_ROOT}/base/KokoroNoise_v2.mlmodelc",
    f"{KOKORO_ROOT}/base/KokoroVocoder.mlmodelc",
    f"{KOKORO_ROOT}/base/KokoroVocoder_v2.mlmodelc",
    f"{KOKORO_ROOT}/fast/KokoroAlbert_32.mlmodelc",
    f"{KOKORO_ROOT}/fast/KokoroAlbert_64.mlmodelc",
    f"{KOKORO_ROOT}/fast/KokoroAlbert_128.mlmodelc",
    "kokoro/G2PEncoder.mlmodelc",
    "kokoro/G2PDecoder.mlmodelc",
    "kokoro/g2p_vocab.json",
    "kokoro/us_lexicon_cache.json",
    "kokoro/es_lexicon_cache.json",
    f"{KOKORO_ROOT}/voices/af_heart.bin",
    f"{KOKORO_ROOT}/voices/ef_dora.bin",
    f"{KOKORO_ROOT}/voices/em_alex.bin",
]
PARAKEET_ENTRIES = [
    "Preprocessor.mlmodelc",
    "Encoder.mlmodelc",
    "Decoder.mlmodelc",
    "JointDecisionv3.mlmodelc",
    "parakeet_vocab.json",
]


def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as handle:
        while True:
            chunk = handle.read(1024 * 1024)
            if not chunk:
                break
            h.update(chunk)
    return h.hexdigest()


def expand(root, entries):
    files = []
    for entry in entries:
        path = root / entry
        if entry.endswith(".mlmodelc"):
            if not path.is_dir():
                raise SystemExit(f"missing compiled bundle: {path}")
            for child in sorted(p for p in path.rglob("*") if p.is_file()):
                files.append(child.relative_to(root).as_posix())
        else:
            if not path.is_file():
                raise SystemExit(f"missing file: {path}")
            files.append(entry)
    return sorted(set(files))


def manifest(root, entries, asset_set, root_label):
    records = []
    total = 0
    for relative in expand(root, entries):
        path = root / relative
        size = path.stat().st_size
        total += size
        records.append({"path": relative, "size": size, "sha256": digest(path)})
    return {
        "assetSet": asset_set,
        "root": root_label,
        "fileCount": len(records),
        "totalBytes": total,
        "files": records,
    }


def write(path, data):
    path.write_text(json.dumps(data, indent=1, sort_keys=True) + "\n")


def main():
    if len(sys.argv) != 4:
        raise SystemExit("usage: asset-manifests.py <kokoro-folder> <parakeet-folder> <out-folder>")
    kokoro = Path(sys.argv[1])
    parakeet = Path(sys.argv[2])
    out = Path(sys.argv[3])
    out.mkdir(parents=True, exist_ok=True)
    kokoro_data = manifest(
        kokoro, KOKORO_ENTRIES, "kokoro-base", "Kokoro assets folder containing kokoro-82m-coreml and kokoro"
    )
    parakeet_data = manifest(parakeet, PARAKEET_ENTRIES, "parakeet-ultra", "Parakeet Ultra asset folder")
    write(out / "kokoro-base-files.json", kokoro_data)
    write(out / "parakeet-ultra-files.json", parakeet_data)
    print(
        f"kokoro-base: {kokoro_data['fileCount']} files, {kokoro_data['totalBytes']} bytes; "
        f"parakeet-ultra: {parakeet_data['fileCount']} files, {parakeet_data['totalBytes']} bytes"
    )


if __name__ == "__main__":
    main()
