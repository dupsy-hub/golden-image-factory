#!/usr/bin/env bash
# Runs inside the build server, as root. Installs goss from a pinned,
# checksum-verified release, checks the server against the common tests and
# the app's tests, then removes goss again.
set -euo pipefail

: "${APP:?APP is required}"
: "${GOSS_VERSION:?GOSS_VERSION is required}"
: "${GOSS_SHA256:?GOSS_SHA256 is required}"

work=/tmp/goss-bin
mkdir -p "$work"

curl -fsSL -o "$work/goss.tar.gz" \
  "https://github.com/goss-org/goss/releases/download/${GOSS_VERSION}/goss_${GOSS_VERSION#v}_linux_x86_64.tar.gz"
echo "${GOSS_SHA256}  $work/goss.tar.gz" | sha256sum --check --quiet
tar -xzf "$work/goss.tar.gz" -C "$work" goss

for suite in common "$APP"; do
  echo "==> goss: $suite"
  # Services may still be starting: retry for up to 2 minutes.
  "$work/goss" --gossfile "/tmp/goss/${suite}.yaml" validate \
    --format documentation --no-color --retry-timeout 120s --sleep 5s
done

rm -rf "$work"
