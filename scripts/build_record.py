#!/usr/bin/env python3
"""Writes build-record.json: what was built, from what, and the checksums of
its evidence. The record and the SBOM are then signed in CI, so anyone can
check that an image, its SBOM and its scan belong together and came from
this repository's pipeline.

Usage: scripts/build_record.py OUTPUT_DIR
  OUTPUT_DIR holds packer-manifest.json, sbom.cdx.json and
  vulnerabilities.json from one build.
"""

from __future__ import annotations

import datetime as dt
import hashlib
import json
import sys
from pathlib import Path

EVIDENCE_FILES = ("sbom.cdx.json", "vulnerabilities.json", "gate-summary.md")


def sha256(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def build_record(output_dir: Path) -> dict:
    manifest = json.loads((output_dir / "packer-manifest.json").read_text())
    build = manifest["builds"][-1]
    region, ami_id = build["artifact_id"].split(":", 1)
    data = build.get("custom_data", {})

    return {
        "schema": "golden-image-factory/build-record/v1",
        "app": data.get("app"),
        "version": data.get("version"),
        "image": {"id": ami_id, "region": region},
        "source": {"git_commit": data.get("git_commit"), "build_url": data.get("build_url")},
        "built_at": dt.datetime.fromtimestamp(build["build_time"], dt.UTC).isoformat(),
        "evidence_location": data.get("evidence"),
        "evidence_sha256": {
            name: sha256(output_dir / name) for name in EVIDENCE_FILES if (output_dir / name).exists()
        },
    }


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    output_dir = Path(argv[1])
    record = build_record(output_dir)
    (output_dir / "build-record.json").write_text(json.dumps(record, indent=2) + "\n")
    print(json.dumps(record, indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
