# 0003. Test with goss in the real build server

- Status: accepted
- Date: 2026-12-17

## Context

Ansible roles are often tested with Molecule in containers. These roles
configure systemd services, kernel settings, SSH and the audit daemon,
which behave differently, or not at all, in a container.

## Decision

Test the image with goss, inside the real EC2 build server, right after
Ansible has run. Lint the roles with ansible-lint (production profile) on
every pull request.

## Reasons

- **Tests what ships**: the same kernel, systemd and cloud image as every
  server started from the AMI.
- **Fast and small**: goss is one binary, installed for the test and
  removed before the snapshot.
- **Checks the effective state**, for example `sshd -T` shows the SSH
  settings sshd will really use after all files are merged.

## Consequences

- Role changes are only tested end to end by a real build (1 to 2 US
  cents), not on every pull request.
