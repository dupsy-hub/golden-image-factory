# 0002. Gate the image before it exists

- Status: accepted
- Date: 2026-12-17

## Context

A vulnerability scan can run before the image is saved (inside the Packer
build) or after (on the finished AMI). If it runs after, a failing image
already exists and must be deleted, and something could pick it up in the
meantime.

## Decision

Run the tests and the scan gate as Packer provisioners, before the cleanup
step and the snapshot. Any failure stops Packer, which then deletes the
temporary server. No AMI is created.

The gate blocks only CRITICAL and HIGH findings that have a fix. Findings
with no fix are reported but do not block, and exceptions must have a
reason and an expiry date.

## Reasons

- **No bad image ever exists**, so nothing can launch one by mistake.
- **Fixable only**: blocking on unfixed CVEs would stop every build until
  the vendor ships a fix, which the pipeline cannot change. That trains
  people to ignore the gate.
- **Expiring exceptions** make every accepted risk come back for review.

## Consequences

- The SBOM is written before the cleanup step, which only removes files
  (keys, logs, tools in /tmp), so it still describes the final image.
- A build takes a few minutes longer, because the scan runs inside it.
