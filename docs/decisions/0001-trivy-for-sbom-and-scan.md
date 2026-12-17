# 0001. Use Trivy for both the SBOM and the vulnerability scan

- Status: accepted
- Date: 2026-12-17

## Context

Every image needs an SBOM and a vulnerability scan. A common pairing is
Syft (SBOM) plus Grype (scan). Trivy can do both.

## Decision

Use Trivy for both: `trivy rootfs --format cyclonedx` inside the build
server writes the SBOM, and `trivy sbom` on the build machine scans it.

## Reasons

- **One tool to pin and update.** Trivy already scans the Terraform in
  this repository and in terraform-aws-platform.
- **The scan reads the SBOM, not the server.** The same file can be
  re-scanned months later to find new CVEs in a published image.
- **The server stays light.** Writing the SBOM needs no vulnerability
  database, so the build server never downloads one.
- **CycloneDX** is an OWASP standard that Trivy, Grype and
  Dependency-Track all read.

## Consequences

- Trivy's package detection decides what the SBOM contains. Syft could be
  added later to cross-check, without changing the gate.
