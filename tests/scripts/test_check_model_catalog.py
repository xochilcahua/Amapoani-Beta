import hashlib
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SCRIPT = ROOT / "scripts" / "check-model-catalog.py"


def blob_oid(data):
    return hashlib.sha1(b"blob %d\0" % len(data) + data).hexdigest()


def entry_line(remote, local, revision, size, kind, value, git_oid, lfs):
    lfs_text = "nil" if lfs is None else f'"{lfs}"'
    return (
        f'ModelFile(remotePath: "{remote}", localPath: "{local}", revision: "{revision}", '
        f'size: {size}, hashKind: .{kind}, hashValue: "{value}", '
        f'gitObjectID: "{git_oid}", lfsObjectID: {lfs_text}),\n'
    )


class ModelCatalogCheckTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        self.trees = self.root / "trees"
        self.trees.mkdir()
        self.kokoro = self.root / "kokoro"
        self.parakeet = self.root / "parakeet"
        self.kokoro.mkdir()
        self.parakeet.mkdir()
        self.local_data = b"hello"
        local_blob = blob_oid(self.local_data)
        local_sha = hashlib.sha256(self.local_data).hexdigest()
        (self.kokoro / "kokoro").mkdir()
        (self.kokoro / "kokoro/local.json").write_bytes(self.local_data)
        self.items = [
            {
                "type": "file",
                "path": "a/lfs.bin",
                "size": 4,
                "oid": "a" * 40,
                "lfs": {"oid": "1" * 64},
            },
            {
                "type": "file",
                "path": "a/blob.json",
                "size": 3,
                "oid": "b" * 40,
            },
            {
                "type": "file",
                "path": "kokoro/local.json",
                "size": len(self.local_data),
                "oid": local_blob,
            },
        ]
        (self.trees / "sample-repo@rev-a.json").write_text(json.dumps(self.items))
        self.lines = [
            entry_line("a/lfs.bin", "kokoro/a/lfs.bin", "rev-a", 4, "sha256", "1" * 64, "a" * 40, "1" * 64),
            entry_line("a/blob.json", "a/blob.json", "rev-a", 3, "gitBlobOid", "b" * 40, "b" * 40, None),
            entry_line("kokoro/local.json", "kokoro/local.json", "rev-a", len(self.local_data), "sha256", local_sha, local_blob, None),
        ]
        self.catalog = self.root / "ModelCatalog.swift"

    def tearDown(self):
        self.tmp.cleanup()

    def run_check(self, lines):
        self.catalog.write_text("public enum ModelCatalog {\n" + "".join(lines) + "}\n")
        return subprocess.run(
            [
                sys.executable,
                str(SCRIPT),
                "--catalog",
                str(self.catalog),
                "--trees",
                str(self.trees),
                "--source-kokoro",
                str(self.kokoro),
                "--source-parakeet",
                str(self.parakeet),
            ],
            capture_output=True,
            text=True,
        )

    def test_valid_catalog_passes(self):
        result = self.run_check(self.lines)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("3 catalog files match", result.stdout)

    def test_wrong_path_fails(self):
        lines = list(self.lines)
        lines[0] = lines[0].replace("a/lfs.bin", "a/missing.bin")
        result = self.run_check(lines)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("absent", result.stderr)

    def test_wrong_revision_fails(self):
        lines = list(self.lines)
        lines[0] = lines[0].replace('revision: "rev-a"', 'revision: "rev-b"')
        result = self.run_check(lines)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing saved list for revision rev-b", result.stderr)

    def test_wrong_lfs_hash_fails(self):
        lines = list(self.lines)
        lines[0] = lines[0].replace("1" * 64, "2" * 64)
        result = self.run_check(lines)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("hash kind/value does not match LFS", result.stderr)

    def test_wrong_size_fails(self):
        lines = list(self.lines)
        lines[0] = lines[0].replace("size: 4", "size: 5")
        result = self.run_check(lines)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("size 5 != saved 4", result.stderr)

    def test_wrong_local_hash_fails(self):
        lines = list(self.lines)
        lines[2] = lines[2].replace(
            hashlib.sha256(self.local_data).hexdigest(), "f" * 64
        )
        result = self.run_check(lines)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("local sha256 differs", result.stderr)

    def test_actual_catalog_matches_saved_trees(self):
        if not (ROOT / "work/hf-trees").is_dir():
            self.skipTest("work/hf-trees not present")
        result = subprocess.run(
            [sys.executable, str(SCRIPT)],
            cwd=ROOT,
            capture_output=True,
            text=True,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("99 catalog files match", result.stdout)


if __name__ == "__main__":
    unittest.main()
