"""Regression checks for the codesign output used by the archive verifier."""

from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from verify_archive import signed_entitlements, verify_offline


class OfflineBoundaryTests(unittest.TestCase):
    def test_only_the_offline_app_can_ship(self):
        root = Path(__file__).resolve().parents[1] / "Config"
        def load(relative):
            return plistlib.loads((root / relative).read_bytes())
        info = load('App/Info.plist')
        signatures = [load('App/MilkTap.entitlements'), load('Widget/MilkTapWidget.entitlements')]
        verify_offline(info, signatures)
        self.assertEqual(signatures[0], signatures[1])
        for plist, signed in [
            (load('App/CloudLab-Info.plist'), signatures),
            (info, [signatures[0], load('App/CloudLab.entitlements')]),
            (info, [{"get-task-allow": True}]),
            (info, [{"aps-environment": "production"}]),
            ({}, signatures),
        ]:
            with self.assertRaises(ValueError):
                verify_offline(plist, signed)


class SignedEntitlementsTests(unittest.TestCase):
    def test_requests_machine_readable_entitlements(self):
        def display(command):
            if "--xml" in command:
                return plistlib.dumps({"application-identifier": "TEAM.example.app"})
            return b"[Dict]\n  [Key] application-identifier\n  [String] TEAM.example.app\n"

        with patch("subprocess.run") as verify, patch("subprocess.check_output", side_effect=display):
            self.assertEqual(signed_entitlements(Path("MilkTap.app"))["application-identifier"],
                             "TEAM.example.app")
            verify.assert_called_once_with(
                ["/usr/bin/codesign", "--verify", "--strict", "MilkTap.app"], check=True
            )

    def test_signature_verification_failure_stops_extraction(self):
        error = subprocess.CalledProcessError(1, "codesign")
        with patch("subprocess.run", side_effect=error), patch("subprocess.check_output") as display:
            with self.assertRaises(subprocess.CalledProcessError):
                signed_entitlements(Path("MilkTap.app"))
            display.assert_not_called()

    def test_reports_the_affected_bundle_for_unreadable_entitlements(self):
        for data in (b"", b"not a plist", b"<plist>", plistlib.dumps([])):
            with self.subTest(data=data), patch("subprocess.run"), patch("subprocess.check_output", return_value=data):
                with self.assertRaisesRegex(ValueError, r"entitlements.*MilkTapWidget\.appex"):
                    signed_entitlements(Path("MilkTapWidget.appex"))

    @unittest.skipUnless(sys.platform == "darwin", "requires Apple's codesign")
    def test_macos_codesign_round_trip(self):
        # Sign a disposable local executable ad hoc, without distribution credentials.
        with tempfile.TemporaryDirectory() as directory:
            executable = Path(directory) / "probe"
            source = Path(directory) / "probe.entitlements"
            expected = {"com.apple.security.app-sandbox": True}
            source.write_bytes(plistlib.dumps(expected))
            subprocess.run(["xcrun", "--sdk", "macosx", "clang", "-x", "c", "-", "-o", str(executable)],
                           input=b"int main(void) { return 0; }", check=True)
            subprocess.run(["/usr/bin/codesign", "--force", "--sign", "-", "--entitlements",
                            str(source), str(executable)], check=True)
            self.assertIs(signed_entitlements(executable)["com.apple.security.app-sandbox"], True)


if __name__ == "__main__":
    unittest.main()
