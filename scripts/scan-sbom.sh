#!/usr/bin/env bash
# Runs on the build machine (CI runner or laptop). Scans an SBOM for known
# vulnerabilities and applies the release gate. Exits non-zero when the
# image must not be released.
#
# Usage: scripts/scan-sbom.sh OUTPUT_DIR
#   OUTPUT_DIR must contain sbom.cdx.json. Writes vulnerabilities.json and
#   gate-summary.md next to it.
#
# Also works on an old SBOM: re-scan it to see which new CVEs affect an
# image that is already published.
set -euo pipefail

dir=${1:?usage: scan-sbom.sh OUTPUT_DIR}
repo_root=$(cd "$(dirname "$0")/.." && pwd)

trivy sbom \
  --scanners vuln \
  --format json \
  --output "$dir/vulnerabilities.json" \
  --quiet \
  "$dir/sbom.cdx.json"

"${PYTHON:-python3}" "$repo_root/scripts/gate.py" \
  --report "$dir/vulnerabilities.json" \
  --exceptions "$repo_root/security/exceptions.yaml" \
  --summary "$dir/gate-summary.md"
