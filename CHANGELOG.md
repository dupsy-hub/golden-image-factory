# Changelog

All notable changes to this project are recorded here. Versions follow
[semantic versioning](https://semver.org). Images have their own version,
`YYYY.MM.DD.<run number>`, set by the build that made them.

## [1.0.0] - 2026-12-17

First stable release.

### Images

- `nginx`, `postgresql` and `docker` on one hardened Ubuntu 24.04 base. The
  nginx image has been built end to end in AWS; the other two have only been
  through the free checks.
- Hardened base: all updates applied, snaps removed, SSH and kernel
  hardening, audit rules, automatic security updates, IMDSv2 only and an
  encrypted root disk.

### Pipeline

- One Packer template and one reusable GitHub Actions workflow for all apps.
  Builds are started by hand.
- goss tests run inside the build server.
- Trivy writes a CycloneDX SBOM, and a release gate blocks any critical or
  high vulnerability that has a fix. Exceptions need a reason and an expiry
  date.
- The SBOM and build record are signed with cosign (keyless) and stored in
  S3.
- Older images of an app are deleted, keeping the newest 2.

### Tooling

- CI on every pull request: linting, Packer and Ansible validation, unit
  tests, Terraform checks and secret scanning.
- Terraform bootstrap for the build role (GitHub OIDC, no stored AWS keys)
  and the evidence bucket.

[1.0.0]: https://github.com/dupsy-hub/golden-image-factory/releases/tag/v1.0.0
