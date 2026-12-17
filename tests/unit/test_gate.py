"""Unit tests for scripts/gate.py. Run with: python3 -m unittest discover -s tests/unit"""

import datetime as dt
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "scripts"))

import gate  # noqa: E402

TODAY = dt.date(2026, 12, 17)


def vuln(vuln_id, severity, fixed="1.2", package="openssl"):
    return {
        "VulnerabilityID": vuln_id,
        "PkgName": package,
        "InstalledVersion": "1.0",
        "FixedVersion": fixed,
        "Severity": severity,
        "Title": "test",
    }


def report(*vulns):
    return {"Results": [{"Target": "ubuntu", "Vulnerabilities": list(vulns)}]}


def run(report_data, exceptions_data):
    findings = gate.load_findings(report_data)
    exceptions = gate.load_exceptions(exceptions_data)
    return gate.decide(findings, exceptions, TODAY)


class GateTest(unittest.TestCase):
    def test_clean_report_passes(self):
        decision = run({"Results": [{"Target": "ubuntu"}]}, {"exceptions": []})
        self.assertTrue(decision.passed)
        self.assertEqual(decision.total, 0)

    def test_fixable_critical_blocks(self):
        decision = run(report(vuln("CVE-1", "CRITICAL")), {"exceptions": []})
        self.assertFalse(decision.passed)
        self.assertEqual([f.vuln_id for f in decision.blocked], ["CVE-1"])

    def test_fixable_high_blocks(self):
        self.assertFalse(run(report(vuln("CVE-1", "HIGH")), None).passed)

    def test_medium_and_low_never_block(self):
        decision = run(report(vuln("CVE-1", "MEDIUM"), vuln("CVE-2", "LOW")), None)
        self.assertTrue(decision.passed)
        self.assertEqual(decision.total, 2)

    def test_unfixed_critical_is_reported_not_blocking(self):
        decision = run(report(vuln("CVE-1", "CRITICAL", fixed="")), None)
        self.assertTrue(decision.passed)
        self.assertEqual([f.vuln_id for f in decision.unfixed], ["CVE-1"])

    def test_active_exception_accepts(self):
        exceptions = {"exceptions": [{"id": "CVE-1", "reason": "not reachable", "expires": "2027-01-31"}]}
        decision = run(report(vuln("CVE-1", "CRITICAL")), exceptions)
        self.assertTrue(decision.passed)
        self.assertEqual(len(decision.accepted), 1)

    def test_expired_exception_blocks_again(self):
        exceptions = {"exceptions": [{"id": "CVE-1", "reason": "old", "expires": dt.date(2026, 12, 1)}]}
        decision = run(report(vuln("CVE-1", "CRITICAL")), exceptions)
        self.assertFalse(decision.passed)
        self.assertEqual([e.vuln_id for e in decision.expired], ["CVE-1"])

    def test_exception_limited_to_package(self):
        exceptions = {
            "exceptions": [{"id": "CVE-1", "package": "curl", "reason": "x", "expires": "2027-01-31"}]
        }
        decision = run(report(vuln("CVE-1", "HIGH", package="openssl")), exceptions)
        self.assertFalse(decision.passed)

    def test_exception_requires_reason_and_expiry(self):
        with self.assertRaises(gate.InputError):
            gate.load_exceptions({"exceptions": [{"id": "CVE-1"}]})

    def test_exception_rejects_bad_date(self):
        with self.assertRaises(gate.InputError):
            gate.load_exceptions({"exceptions": [{"id": "CVE-1", "reason": "x", "expires": "next week"}]})

    def test_not_a_trivy_report(self):
        with self.assertRaises(gate.InputError):
            gate.load_findings({"something": "else"})

    def test_same_vulnerability_in_two_results_counted_once(self):
        data = {"Results": [{"Vulnerabilities": [vuln("CVE-1", "HIGH")]}, {"Vulnerabilities": [vuln("CVE-1", "HIGH")]}]}
        self.assertEqual(run(data, None).total, 1)

    def test_summary_groups_unfixed_by_package_but_lists_blocking(self):
        unfixed = [vuln(f"CVE-{n}", "HIGH", fixed="", package=f"linux-{n % 12}") for n in range(60)]
        summary = gate.render_summary(run(report(vuln("CVE-BLOCK", "HIGH"), *unfixed), None))
        self.assertIn("| HIGH | CVE-BLOCK | openssl | 1.0 | 1.2 |", summary)
        self.assertIn("| linux-0 | 5 |", summary)
        self.assertIn("| 2 more packages |", summary)
        self.assertNotIn("CVE-59", summary)

    def test_main_exit_codes_and_summary(self):
        with tempfile.TemporaryDirectory() as tmp:
            tmp = Path(tmp)
            (tmp / "report.json").write_text(json.dumps(report(vuln("CVE-1", "CRITICAL"))))
            (tmp / "exceptions.yaml").write_text("exceptions: []\n")
            args = [
                "--report", str(tmp / "report.json"),
                "--exceptions", str(tmp / "exceptions.yaml"),
                "--summary", str(tmp / "summary.md"),
                "--today", "2026-12-17",
            ]
            self.assertEqual(gate.main(args), 1)
            self.assertIn("BLOCKED", (tmp / "summary.md").read_text())

            (tmp / "report.json").write_text("not json")
            self.assertEqual(gate.main(args), 2)


if __name__ == "__main__":
    unittest.main()
