"""Unit tests for scripts/build_record.py."""

import hashlib
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))

import build_record  # noqa: E402


class BuildRecordTest(unittest.TestCase):
    def test_record_from_manifest(self):
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp)
            manifest = {
                "builds": [
                    {
                        "artifact_id": "us-east-1:ami-0123456789abcdef0",
                        "build_time": 1797500000,
                        "custom_data": {
                            "app": "nginx",
                            "version": "2026.12.17.1",
                            "git_commit": "abc123",
                            "build_url": "https://example.invalid/run/1",
                            "evidence": "s3://bucket/nginx/2026.12.17.1",
                        },
                    }
                ]
            }
            (out / "packer-manifest.json").write_text(json.dumps(manifest))
            (out / "sbom.cdx.json").write_text("{}")

            record = build_record.build_record(out)

            self.assertEqual(record["image"], {"id": "ami-0123456789abcdef0", "region": "us-east-1"})
            self.assertEqual(record["app"], "nginx")
            self.assertEqual(record["source"]["git_commit"], "abc123")
            self.assertEqual(record["evidence_sha256"], {"sbom.cdx.json": hashlib.sha256(b"{}").hexdigest()})
            self.assertTrue(record["built_at"].startswith("2026-"))


if __name__ == "__main__":
    unittest.main()
