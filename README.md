# golden-image-factory

[![ci](https://github.com/dupsy-hub/golden-image-factory/actions/workflows/ci.yml/badge.svg)](https://github.com/dupsy-hub/golden-image-factory/actions/workflows/ci.yml)
[![release](https://img.shields.io/github/v/release/dupsy-hub/golden-image-factory)](https://github.com/dupsy-hub/golden-image-factory/releases)
[![licence: MIT](https://img.shields.io/badge/licence-MIT-blue.svg)](LICENSE)

A pipeline that builds hardened, tested and scanned AWS machine images
(AMIs) with Packer and Ansible. An image is only created when its tests pass
and it has no fixable critical or high vulnerabilities. Every image ships
with a software bill of materials (SBOM) and a signed build record.

## Images

| Image | What it adds to the hardened base |
| --- | --- |
| `golden-nginx-<version>` | nginx with security headers, version hidden, `/healthz` endpoint |
| `golden-postgresql-<version>` | PostgreSQL 16, localhost only, SCRAM passwords, connection logging |
| `golden-docker-<version>` | Docker Engine from Docker's signed repository, log rotation, `live-restore`, `no-new-privileges` |

Every image starts from the latest official Ubuntu 24.04 LTS image and gets
the same hardened base (the `common` role): snaps removed (apt cannot update
the libraries they bundle), all updates applied, automatic
security updates, SSH hardening (no root login, no passwords), kernel
network hardening, audit rules, Amazon Time Sync, IMDSv2 only and an
encrypted root disk.

The nginx image has been built end to end in AWS (see
[Build results](#build-results)). The postgresql and docker images pass the
same free checks but have not been built yet.

## How an image is built

```text
 build-<app>.yml  (started by hand: Actions tab, "Run workflow")
        │
        ▼
 reusable-build.yml  (the shared pipeline, written once)
        │
        │  Packer
        ├─ 1. start a temporary server from Ubuntu 24.04
        │     (temporary key and security group, open only to the runner)
        ├─ 2. Ansible: common hardening role + the app's role
        ├─ 3. goss: test the running server (services, ports, settings)
        ├─ 4. Trivy: write a CycloneDX SBOM of everything installed
        ├─ 5. gate: scan the SBOM; any fixable CRITICAL/HIGH stops the build
        ├─ 6. cleanup: SSH host keys, machine ID, logs, build keys, tools
        └─ 7. snapshot the disk into an encrypted, versioned AMI
        │
        │  after the image exists
        ├─ build record (image ID, commit, checksums of the evidence)
        ├─ sign the SBOM and the record with cosign (keyless, Sigstore)
        ├─ upload SBOM, scan report, record and signatures to S3
        └─ delete older images of the app (keeps the newest 2)
```

A failed test or a blocked scan stops Packer before step 7, so a bad image
never exists. Packer removes the temporary server whether the build passes
or fails.

## The release gate

[`scripts/gate.py`](scripts/gate.py) reads the Trivy report and applies
one rule:

| Finding | Result |
| --- | --- |
| CRITICAL or HIGH, fix available | **Blocks the release** |
| CRITICAL or HIGH, no fix yet | Reported, does not block |
| MEDIUM or LOW | Counted only |

A blocking finding can be accepted for a limited time in
[`security/exceptions.yaml`](security/exceptions.yaml), with a reason and
an expiry date. When it expires, the image is blocked again.

Re-scan an old SBOM at any time to see which new CVEs affect an image that
is already published, without rebuilding it:

```bash
make scan DIR=output/nginx/2026.12.17.2
```

## Build results

The first two real builds of the nginx image, on 17 December 2026:

| | [Build 1](https://github.com/dupsy-hub/golden-image-factory/actions/runs/50130486917) | [Build 2](https://github.com/dupsy-hub/golden-image-factory/actions/runs/50133343568) |
| --- | --- | --- |
| goss tests | 44 of 44 passed | 45 of 45 passed |
| SBOM entries | 898 | 652 |
| Fixable critical/high | **92** | **0** |
| Critical/high with no fix yet | 2,806 | 2,806 |
| Exceptions used | 0 | 0 |
| Gate | **Blocked, no image created** | **Passed, image created and signed** |

All 92 blocking findings were in libraries bundled inside Ubuntu's
preinstalled snaps (`snapd`, `core22`, `amazon-ssm-agent`), which apt cannot
update. The fix was to remove snaps from the image
([#2](https://github.com/dupsy-hub/golden-image-factory/pull/2)), not to
loosen the gate. The trade-off is that servers have no SSM agent, so admins
log in with an SSH key.

The findings with no fix yet are all in Linux kernel packages: 660 different
CVEs, each listed once for every kernel package it affects.

After build 2, the evidence checksums and both signatures were verified, and
a modified copy of the SBOM was rejected. The image and the AWS resources
were then deleted to keep the running cost at zero.

Known limit: the tests run on the build server before cleanup. No server has
been started from the finished image yet.

## Evidence for each image

Stored in `s3://<evidence-bucket>/<app>/<version>/` and kept with the
GitHub Actions run. The AMI's `Sbom` tag points to it.

| File | What it is |
| --- | --- |
| `sbom.cdx.json` | CycloneDX SBOM: every package and version in the image |
| `vulnerabilities.json` | Trivy scan of that SBOM |
| `gate-summary.md` | The gate's decision |
| `build-record.json` | Image ID, version, commit, CI run, SHA-256 of each file above |
| `*.sigstore.json` | cosign signature bundles for the SBOM and the build record |

Check that an SBOM really came from this repository's pipeline:

```bash
cosign verify-blob sbom.cdx.json \
  --bundle sbom.cdx.json.sigstore.json \
  --certificate-identity-regexp '^https://github.com/dupsy-hub/golden-image-factory/' \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com
```

## Cost

Builds run in the default VPC with a public IP, so there is no NAT gateway.

| Item | Cost |
| --- | --- |
| One build (t3.small for about 15 minutes) | 1 to 2 US cents |
| One stored image (about 3 GB of snapshot) | About US$0.15 a month |
| 3 apps, 2 images kept each | About US$1 a month |
| Evidence bucket | Less than 1 US cent a month |

## Use it

Requirements: Packer, Ansible, Trivy, and AWS credentials for a sandbox
account.

```bash
make init                # git hooks, Packer and tflint plugins
make check               # every free check: lint, validate, unit tests
make build APP=nginx     # build one image in your account
make prune APP=nginx     # list older images that would be deleted
```

CI setup (OIDC role and evidence bucket): see
[`bootstrap/github-oidc`](bootstrap/github-oidc).

## Repository layout

```text
packer/              build definition (one template, the app is a variable)
ansible/             one playbook per app; roles/common is the hardened base
tests/goss/          tests run inside the server during the build
tests/unit/          unit tests for the gate and build record
scripts/             SBOM, gate, cleanup and prune scripts
security/            accepted vulnerability exceptions
bootstrap/           one-time AWS setup for CI (Terraform)
docs/decisions/      short records of design decisions
.github/workflows/   CI checks, shared build pipeline, one workflow per app
```

## Design decisions

- [0001. Trivy for both the SBOM and the scan](docs/decisions/0001-trivy-for-sbom-and-scan.md)
- [0002. Gate the image before it exists](docs/decisions/0002-gate-before-the-image-exists.md)
- [0003. Test with goss in the real build server](docs/decisions/0003-goss-in-the-build-server.md)

## Licence

[MIT](LICENSE)
