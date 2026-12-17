#!/usr/bin/env python3
"""Release gate for golden images.

Reads a Trivy JSON vulnerability report and decides whether the image may be
released.

Policy:
  * A CRITICAL or HIGH vulnerability that has a fix available blocks the
    release. Updating the package would fix it, so there is no reason to ship
    it.
  * A CRITICAL or HIGH vulnerability with no fix yet is reported but does not
    block: nothing in the build could remove it.
  * A blocking vulnerability can be accepted for a limited time through
    security/exceptions.yaml, with a reason and an expiry date. An expired
    exception no longer counts.

Exit code 0 means release, 1 means blocked, 2 means the input is invalid.
"""

from __future__ import annotations

import argparse
import datetime as dt
import json
import sys
from collections import Counter
from dataclasses import dataclass
from pathlib import Path

import yaml

BLOCKING_SEVERITIES = ("CRITICAL", "HIGH")
MAX_UNFIXED_PACKAGES = 10
SEVERITY_ORDER = {"CRITICAL": 0, "HIGH": 1, "MEDIUM": 2, "LOW": 3}


@dataclass(frozen=True)
class Finding:
    vuln_id: str
    package: str
    installed: str
    fixed: str
    severity: str
    title: str

    @property
    def fixable(self) -> bool:
        return bool(self.fixed)


@dataclass(frozen=True)
class ExceptionEntry:
    """One accepted risk from security/exceptions.yaml."""

    vuln_id: str
    package: str | None
    reason: str
    expires: dt.date

    def matches(self, finding: Finding) -> bool:
        if self.vuln_id != finding.vuln_id:
            return False
        return self.package is None or self.package == finding.package

    def active(self, today: dt.date) -> bool:
        return today <= self.expires


class InputError(Exception):
    """The report or the exceptions file is not usable."""


def load_findings(report: dict) -> list[Finding]:
    """Returns one Finding per (vulnerability, package) in a Trivy report."""
    if not isinstance(report, dict) or "Results" not in report:
        raise InputError("report has no 'Results': is it a Trivy JSON report?")

    findings = set()
    for result in report.get("Results") or []:
        for vuln in result.get("Vulnerabilities") or []:
            findings.add(
                Finding(
                    vuln_id=vuln["VulnerabilityID"],
                    package=vuln.get("PkgName", ""),
                    installed=vuln.get("InstalledVersion", ""),
                    fixed=vuln.get("FixedVersion", "") or "",
                    severity=vuln.get("Severity", "UNKNOWN").upper(),
                    title=vuln.get("Title", "") or "",
                )
            )
    return sorted(findings, key=lambda f: (SEVERITY_ORDER.get(f.severity, 4), f.vuln_id, f.package))


def load_exceptions(data: dict | None) -> list[ExceptionEntry]:
    """Parses security/exceptions.yaml. Every entry needs id, reason, expires."""
    entries = (data or {}).get("exceptions") or []
    if not isinstance(entries, list):
        raise InputError("'exceptions' must be a list")

    parsed = []
    for i, entry in enumerate(entries):
        missing = [k for k in ("id", "reason", "expires") if not entry.get(k)]
        if missing:
            raise InputError(f"exception #{i + 1} is missing: {', '.join(missing)}")
        expires = entry["expires"]
        if isinstance(expires, str):
            try:
                expires = dt.date.fromisoformat(expires)
            except ValueError as err:
                raise InputError(f"exception {entry['id']}: expires must be YYYY-MM-DD") from err
        if not isinstance(expires, dt.date):
            raise InputError(f"exception {entry['id']}: expires must be YYYY-MM-DD")
        parsed.append(
            ExceptionEntry(
                vuln_id=str(entry["id"]),
                package=entry.get("package"),
                reason=str(entry["reason"]).strip(),
                expires=expires,
            )
        )
    return parsed


@dataclass
class Decision:
    blocked: list[Finding]
    accepted: list[tuple[Finding, ExceptionEntry]]
    unfixed: list[Finding]
    expired: list[ExceptionEntry]
    total: int

    @property
    def passed(self) -> bool:
        return not self.blocked


def decide(findings: list[Finding], exceptions: list[ExceptionEntry], today: dt.date) -> Decision:
    blocked, accepted, unfixed = [], [], []
    for finding in findings:
        if finding.severity not in BLOCKING_SEVERITIES:
            continue
        if not finding.fixable:
            unfixed.append(finding)
            continue
        exception = next((e for e in exceptions if e.matches(finding) and e.active(today)), None)
        if exception:
            accepted.append((finding, exception))
        else:
            blocked.append(finding)

    expired = [e for e in exceptions if not e.active(today)]
    return Decision(blocked, accepted, unfixed, expired, total=len(findings))


def render_summary(decision: Decision) -> str:
    def row(f: Finding) -> str:
        return f"| {f.severity} | {f.vuln_id} | {f.package} | {f.installed} | {f.fixed or 'none yet'} |"

    header = "| Severity | ID | Package | Installed | Fixed in |\n| --- | --- | --- | --- | --- |"
    lines = [
        f"## Release gate: {'PASSED' if decision.passed else 'BLOCKED'}",
        "",
        f"- Vulnerabilities found (all severities): {decision.total}",
        f"- Blocking (critical/high, fix available): {len(decision.blocked)}",
        f"- Accepted through exceptions: {len(decision.accepted)}",
        f"- Critical/high with no fix yet (not blocking): {len(decision.unfixed)}",
    ]
    if decision.blocked:
        lines += ["", "### Blocking", "", header, *map(row, decision.blocked)]
    if decision.accepted:
        lines += ["", "### Accepted", "", "| ID | Package | Reason | Expires |", "| --- | --- | --- | --- |"]
        lines += [f"| {f.vuln_id} | {f.package} | {e.reason} | {e.expires} |" for f, e in decision.accepted]
    if decision.unfixed:
        # One line per package: a kernel alone can have thousands of these, and
        # a full list would bury the findings that block. Every finding is
        # still in vulnerabilities.json.
        per_package = Counter(f.package for f in decision.unfixed).most_common()
        lines += ["", "### No fix yet (not blocking)", "", "| Package | Critical/high |", "| --- | --- |"]
        lines += [f"| {package} | {count} |" for package, count in per_package[:MAX_UNFIXED_PACKAGES]]
        if len(per_package) > MAX_UNFIXED_PACKAGES:
            lines.append(f"| {len(per_package) - MAX_UNFIXED_PACKAGES} more packages | see vulnerabilities.json |")
    if decision.expired:
        lines += ["", "### Expired exceptions (remove them or renew with a new reason)", ""]
        lines += [f"- {e.vuln_id} (expired {e.expires})" for e in decision.expired]
    return "\n".join(lines) + "\n"


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--report", required=True, type=Path, help="Trivy JSON report")
    parser.add_argument("--exceptions", required=True, type=Path, help="security/exceptions.yaml")
    parser.add_argument("--summary", type=Path, help="write a Markdown summary here")
    parser.add_argument("--today", type=dt.date.fromisoformat, default=dt.date.today(), help=argparse.SUPPRESS)
    args = parser.parse_args(argv)

    try:
        findings = load_findings(json.loads(args.report.read_text()))
        exceptions = load_exceptions(yaml.safe_load(args.exceptions.read_text()))
    except (OSError, json.JSONDecodeError, yaml.YAMLError, KeyError, InputError) as err:
        print(f"gate: invalid input: {err}", file=sys.stderr)
        return 2

    decision = decide(findings, exceptions, args.today)
    summary = render_summary(decision)
    print(summary)
    if args.summary:
        args.summary.write_text(summary)
    return 0 if decision.passed else 1


if __name__ == "__main__":
    sys.exit(main())
