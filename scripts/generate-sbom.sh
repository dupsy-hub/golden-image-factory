#!/usr/bin/env bash
# Runs inside the build server, as root, after configuration and tests.
# Writes a CycloneDX SBOM of everything installed on the server to
# /tmp/evidence/sbom.cdx.json. Only the inventory happens here: the
# vulnerability scan runs on the build machine (scripts/scan-sbom.sh), so
# the server never downloads the vulnerability database.
set -euo pipefail

: "${TRIVY_VERSION:?TRIVY_VERSION is required}"
: "${TRIVY_SHA256:?TRIVY_SHA256 is required}"

work=/tmp/trivy-bin
out=/tmp/evidence
mkdir -p "$work" "$out"

curl -fsSL -o "$work/trivy.tar.gz" \
  "https://github.com/aquasecurity/trivy/releases/download/${TRIVY_VERSION}/trivy_${TRIVY_VERSION#v}_Linux-64bit.tar.gz"
echo "${TRIVY_SHA256}  $work/trivy.tar.gz" | sha256sum --check --quiet
tar -xzf "$work/trivy.tar.gz" -C "$work" trivy

# /tmp holds the build tools (removed before the snapshot), so it is left
# out. The others are virtual filesystems.
"$work/trivy" rootfs \
  --format cyclonedx \
  --output "$out/sbom.cdx.json" \
  --cache-dir "$work/cache" \
  --skip-dirs /tmp --skip-dirs /proc --skip-dirs /sys --skip-dirs /dev --skip-dirs /run \
  --quiet \
  /

chmod 0644 "$out/sbom.cdx.json"
echo "SBOM written: $(grep -o '"bom-ref"' "$out/sbom.cdx.json" | wc -l) entries"

rm -rf "$work"
