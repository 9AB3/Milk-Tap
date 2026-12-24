"""Regression checks for the codesign output used by the archive verifier."""

from datetime import datetime, timedelta
import json
import os
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import textwrap
import unittest
import zipfile
from unittest.mock import patch

import verify_archive as gate
from verify_archive import signed_entitlements, verify_offline


class OfflineBoundaryTests(unittest.TestCase):
    def test_offline_distribution_remains_separate(self):
        root = Path(__file__).resolve().parents[1] / "Config"
        def load(relative):
            return plistlib.loads((root / relative).read_bytes())
        info = load('App/Offline-Info.plist')
        signatures = [load('App/Offline.entitlements'), load('Widget/MilkTapWidget.entitlements')]
        verify_offline(info, signatures)
        self.assertEqual(signatures[0], signatures[1])
        for plist, signed in [
            (load('App/CloudLab-Info.plist'), signatures),
            (load('App/Info.plist'), signatures),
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


# All signing material below is synthetic. No keychain access or Apple account.
TEAM_ID = "TESTONLY01"
LEAF = b"fictional leaf"
BUILD = "101"


def export_options():
    return {
        "method": "app-store",
        "manageAppVersionAndBuildNumber": False,
        "teamID": TEAM_ID,
        "signingCertificate": "Apple Distribution",
        "iCloudContainerEnvironment": "Production",
        "provisioningProfiles": {gate.APP: "Host profile", gate.WIDGET: "Widget profile"},
    }


class ExportTests(unittest.TestCase):
    def test_export_eligible_for_external_testing(self):
        options = export_options()
        gate.verify_export(options, "production")
        gate.verify_export(dict(options, testFlightInternalTestingOnly=False), "production")
        for field, wrong in [
            ("testFlightInternalTestingOnly", True), ("testFlightInternalTestingOnly", "false"),
            ("iCloudContainerEnvironment", "Development"), ("teamID", ""),
            ("manageAppVersionAndBuildNumber", True), ("signingCertificate", "Apple Development"),
            ("destination", "upload"), ("method", "ad-hoc"), ("provisioningProfiles", {gate.APP: "Host"}),
        ]:
            with self.subTest(field=field), self.assertRaises(ValueError):
                gate.verify_export(dict(options, **{field: wrong}), "production")

    def test_release_conditions_on_both_targets(self):
        entries = []
        for name, bundle in [("MilkTap", gate.APP), ("MilkTapWidget", gate.WIDGET)]:
            entries.append({"target": name, "buildSettings": {
                "CONFIGURATION": "Release", "MARKETING_VERSION": gate.marketing_version(),
                "CURRENT_PROJECT_VERSION": BUILD, "PRODUCT_BUNDLE_IDENTIFIER": bundle,
                "MILK_TAP_CLOUD_CONTAINER": gate.CONTAINER, "MILK_TAP_APP_GROUP": gate.GROUP,
                "DEVELOPMENT_TEAM": TEAM_ID,
                "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "MILKTAP_PRODUCTION_CLOUD" + (
                    " MILKTAP_APP" if bundle == gate.APP else ""
                ),
            }})
        gate.verify_settings(entries, export_options(), BUILD)
        for target in entries:
            for field, wrong in [
                ("CONFIGURATION", "Debug"), ("SWIFT_ACTIVE_COMPILATION_CONDITIONS", ""),
                ("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "MILKTAP_PRODUCTION_CLOUD" + (
                    " MILKTAP_APP" if target["target"] == "MilkTapWidget" else ""
                )),
                ("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "MILKTAP_PRODUCTION_CLOUD DEBUG"),
                ("OTHER_SWIFT_FLAGS", "-D MILKTAP_CLOUD_LAB"), ("OTHER_SWIFT_FLAGS", "-DDEBUG"),
                ("DEVELOPMENT_TEAM", "OTHER"), ("MILK_TAP_CLOUD_CONTAINER", "wrong"),
            ]:
                with self.subTest(field=field), patch.dict(target["buildSettings"], {field: wrong}):
                    with self.assertRaises(ValueError):
                        gate.verify_settings(entries, export_options(), BUILD)

    def test_manual_workflow_and_publish_gates(self):
        source = (gate.CONFIG.parents[1] / "codemagic.yaml").read_text()
        self.assertNotIn("triggering:", source)
        self.assertNotIn("beta_groups:", source)
        for required in (
            "ios-testflight:", "name: Milk Tap | TestFlight", "app_store_connect: Codemagic",
            "distribution_type: app_store", "submit_to_testflight: false", "submit_to_app_store: false",
        ):
            self.assertIn(required, source)
        custom = json.loads(source.split("--custom-export-options='")[1].split("'")[0])
        self.assertNotIn("testFlightInternalTestingOnly", custom)
        self.assertEqual(custom["iCloudContainerEnvironment"], "Production")
        guard = textwrap.dedent(source.split("script: |", 1)[1].split("      - name:", 1)[0])
        base = {"PATH": os.environ["PATH"], "CM_BRANCH": "feature/milk-tap-ios", "CM_TRIGGER_SOURCE": "api",
                "CM_PULL_REQUEST": "false", "PROJECT_BUILD_NUMBER": BUILD}
        for changes in ({}, {"CM_TRIGGER_SOURCE": "webhook"}, {"CM_PULL_REQUEST": "true"},
                        {"CM_PULL_REQUEST_NUMBER": "2"}, {"CM_BRANCH": "unknown"}, {"CM_TAG": "v1"},
                        {"PROJECT_BUILD_NUMBER": "0"}):
            result = subprocess.run(["bash", "-c", guard], env={**base, **changes},
                                    cwd=gate.CONFIG, capture_output=True)
            self.assertEqual(result.returncode == 0, not changes, changes)


class DistributionTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.archive = Path(temp.name) / "MilkTap.xcarchive"
        self.root = self.archive / "Products/Applications"
        self.app = self.root / "MilkTap.app"
        self.widget = self.app / "PlugIns/MilkTapWidget.appex"
        self.widget.mkdir(parents=True)
        self.options = export_options()
        self.signatures = {}
        self.profiles = {}
        for bundle, identifier, folder, entitlements in (
            (self.app, gate.APP, "App", "MilkTap.entitlements"),
            (self.widget, gate.WIDGET, "Widget", "MilkTapWidget.entitlements"),
        ):
            def resolved(name):
                xml = (gate.CONFIG / folder / name).read_bytes()
                for variable, value in [("MILK_TAP_APP_GROUP", gate.GROUP), ("MILK_TAP_CLOUD_CONTAINER", gate.CONTAINER),
                                        ("MILK_TAP_PRIVACY_URL", "")]:
                    xml = xml.replace(f"$({variable})".encode(), value.encode())
                return plistlib.loads(xml)

            info = resolved("Info.plist")
            info.update(CFBundleIdentifier=identifier, CFBundleSupportedPlatforms=["iPhoneOS"],
                        UIDeviceFamily=[1], CFBundleVersion=BUILD, CFBundleShortVersionString=gate.marketing_version())
            (bundle / "Info.plist").write_bytes(plistlib.dumps(info))
            (bundle / "PrivacyInfo.xcprivacy").write_bytes(plistlib.dumps(resolved("PrivacyInfo.xcprivacy")))
            signature = resolved(entitlements)
            signature.update({gate.TEAM: TEAM_ID, "application-identifier": f"{TEAM_ID}.{identifier}",
                              "get-task-allow": False})
            self.signatures[bundle.name] = signature
            allowed = {**signature, "beta-reports-active": True}
            if identifier == gate.APP:
                allowed[gate.ENVIRONMENT] = ["Production"]
                allowed[gate.SERVICES] = ["*"]
            self.profiles[bundle.name] = {
                "TeamIdentifier": [TEAM_ID], "TeamName": "Spectatore Pty Ltd",
                "Name": self.options["provisioningProfiles"][identifier], "Entitlements": allowed,
                "ApplicationIdentifierPrefix": [TEAM_ID], "DeveloperCertificates": [LEAF],
                "CreationDate": datetime(2020, 1, 1), "ExpirationDate": datetime.now() + timedelta(days=100),
            }
        for mock in [patch("subprocess.run", side_effect=self.command),
                     patch("subprocess.check_output", side_effect=self.output)]:
            mock.start()
            self.addCleanup(mock.stop)

    def output(self, command):
        if command[0] == "/usr/bin/codesign":
            return plistlib.dumps(self.signatures[Path(command[-1]).name])
        self.assertEqual(command[:4], ["/usr/bin/security", "cms", "-D", "-i"])
        return plistlib.dumps(self.profiles[Path(command[-1]).parent.name])

    def command(self, command, check):
        self.assertTrue(check)
        if command[0] == "/usr/bin/ditto":
            with zipfile.ZipFile(command[-2]) as ipa:
                ipa.extractall(command[-1])
        elif command[0] == "/usr/bin/codesign" and "--display" in command:
            Path(command[2].split("=")[1] + "0").write_bytes(LEAF)
        elif command[0] == "/usr/bin/codesign" and command[3].startswith("-R="):
            self.assertIn("anchor apple generic", command[3])
            self.assertIn("Apple Distribution:", command[3])
            self.assertIn(TEAM_ID, command[3])

    def verify(self, path=None):
        gate.verify(path or self.archive, "production", self.options, BUILD)

    def package(self):
        path = self.archive.parent / "MilkTap.ipa"
        with zipfile.ZipFile(path, "w") as ipa:
            for item in self.root.rglob("*"):
                if item.is_file():
                    ipa.write(item, Path("Payload") / item.relative_to(self.root))
        return path

    def test_previous_sample_release_cannot_pass_as_personal_distribution(self):
        file = self.app / "Info.plist"
        info = gate.read_plist(file)
        self.assertEqual(info["MilkTapCloudMode"], "productionPersonal")
        info["MilkTapCloudMode"] = "productionSamples"
        file.write_bytes(plistlib.dumps(info))
        for artifact in (self.archive, self.package()):
            with self.subTest(artifact=artifact.suffix), self.assertRaisesRegex(ValueError, "personal history"):
                self.verify(artifact)

    def test_archive_and_re_signed_ipa_are_checked_independently(self):
        self.verify()
        path = self.package()
        self.verify(path)
        with patch.dict(self.signatures[self.app.name], {"aps-environment": "development"}):
            with self.assertRaises(ValueError):
                self.verify(path)
        (path.parent / "ExportOptions.plist").write_bytes(plistlib.dumps({"testFlightInternalTestingOnly": True}))
        with self.assertRaises(ValueError):
            self.verify(path)

    def test_both_products_require_native_invitation_handling_in_the_same_container(self):
        path = self.app / "Info.plist"
        host = gate.read_plist(path)
        # Check against the deployed identifier independently of the verifier's constants.
        self.assertEqual(host["MilkTapCloudContainer"], "iCloud.com.spectatore.MilkTap")
        self.assertIs(host["CKSharingSupported"], True)
        for key, value, reason in (
            ("CKSharingSupported", None, "invitation handling missing"),
            ("CKSharingSupported", "true", "invitation handling missing"),
            ("MilkTapCloudContainer", "iCloud.com.spectatore.milktap", "Unexpected CloudKit container"),
        ):
            changed = host.copy()
            if value is None:
                del changed[key]
            else:
                changed[key] = value
            path.write_bytes(plistlib.dumps(changed))
            for artifact in (self.archive, self.package()):
                with self.subTest(artifact=artifact.suffix, key=key, value=value):
                    with self.assertRaisesRegex(ValueError, reason):
                        self.verify(artifact)

    def test_broad_profile_never_relaxes_signed_sharing_entitlements(self):
        # A profile may authorize more than the app actually uses. Both
        # signatures must still select only the production Milk Tap container.
        allowed = self.profiles[self.app.name]["Entitlements"]
        allowed[gate.ENVIRONMENT] = ["Development", "Production"]
        allowed[gate.CONTAINERS] = [gate.CONTAINER, "iCloud.example.extra"]
        for artifact in (self.archive, self.package()):
            self.verify(artifact)
            for key, value in (
                (gate.ENVIRONMENT, "Development"),
                (gate.ENVIRONMENT, ["Production"]),
                (gate.CONTAINERS, allowed[gate.CONTAINERS]),
                (gate.CONTAINERS, ["iCloud.example.extra"]),
            ):
                with self.subTest(artifact=artifact.suffix, key=key, value=value):
                    with patch.dict(self.signatures[self.app.name], {key: value}):
                        with self.assertRaisesRegex(ValueError, "Wrong or missing signed entitlement"):
                            self.verify(artifact)

    def test_explicit_offline_archive(self):
        info = gate.read_plist(self.app / "Info.plist")
        info["MilkTapCloudMode"] = "offline"
        for key in ("MilkTapCloudContainer", "CKSharingSupported", "UIBackgroundModes"):
            del info[key]
        (self.app / "Info.plist").write_bytes(plistlib.dumps(info))
        for key in (gate.CONTAINERS, gate.SERVICES, gate.ENVIRONMENT, "aps-environment"):
            del self.signatures[self.app.name][key]
        gate.verify(self.archive, "offline", None, BUILD)
        with self.assertRaises(ValueError):
            self.verify()

    def test_rejects_wrong_entitlements(self):
        for bundle, field, value in [
            (self.app, gate.ENVIRONMENT, "Development"), (self.app, "aps-environment", "development"),
            (self.app, gate.CONTAINERS, ["iCloud.wrong"]), (self.app, gate.SERVICES, ["CloudDocuments"]),
            (self.app, gate.GROUPS, []), (self.widget, gate.GROUPS, [gate.GROUP, "group.extra"]),
            (self.widget, gate.SERVICES, ["CloudKit"]), (self.widget, "aps-environment", "production"),
            (self.app, "get-task-allow", True), (self.widget, gate.TEAM, "OTHER12345"),
            (self.app, "application-identifier", f"{TEAM_ID}.wrong"),
        ]:
            with self.subTest(field=field), patch.dict(self.signatures[bundle.name], {field: value}):
                with self.assertRaises(ValueError):
                    self.verify()

    def test_rejects_profile_mismatch_and_invalid_distribution(self):
        profile = self.profiles[self.app.name]
        for mapping, field, value in [
            (profile, "DeveloperCertificates", [b"another leaf"]), (profile, "ProvisionedDevices", ["phone"]),
            (profile, "ProvisionsAllDevices", True), (profile, "TeamName", "Another organisation"),
            (profile, "Name", "Old profile"), (profile, "ExpirationDate", datetime(2020, 2, 1)),
            (profile, "TeamIdentifier", ["OTHER12345"]), (profile["Entitlements"], "beta-reports-active", False),
            (profile["Entitlements"], gate.CONTAINERS, []), (profile["Entitlements"], gate.SERVICES, []),
            (profile["Entitlements"], gate.ENVIRONMENT, ["Development"]),
            (profile["Entitlements"], "aps-environment", "development"), (self.options, "teamID", "OTHER12345"),
        ]:
            with self.subTest(field=field), patch.dict(mapping, {field: value}):
                with self.assertRaises(ValueError):
                    self.verify()

    def test_trust_and_distribution_requirement_failures_stop_the_build(self):
        for rejected in ("verify-cert", "anchor apple generic"):
            def reject(command, check):
                if rejected in " ".join(command):
                    raise subprocess.CalledProcessError(1, command)
                self.command(command, check)

            with self.subTest(rejected=rejected), patch("subprocess.run", side_effect=reject):
                with self.assertRaises(subprocess.CalledProcessError):
                    self.verify()

    def test_rejects_wrong_plist_and_build(self):
        for bundle, field, value in [
            (self.app, "CKSharingSupported", False), (self.app, "MilkTapCloudMode", "developmentLab"),
            (self.app, "MilkTapCloudContainer", "iCloud.wrong"), (self.app, "UIBackgroundModes", []),
            (self.app, "NSSupportsLiveActivities", False), (self.widget, "NSExtension", {}),
            (self.widget, "CKSharingSupported", True), (self.app, "UIBackgroundModes", "remote-notification"),
            (self.app, "CFBundleIdentifier", "unexpected"), (self.widget, "CFBundleVersion", "1"),
            (self.widget, "CFBundleIdentifier", "unexpected.Widget"), (self.app, "CFBundleShortVersionString", "0.0.0"),
            (self.app, "MilkTapAPIBaseURL", ""), (self.app, "Other", ["https://obsolete.onrender.com"]),
            (self.app, "Other", {"value": "$(UNRESOLVED)"}), (self.app, "UIDeviceFamily", [1, 2]),
            (self.app, "CFBundleSupportedPlatforms", ["iPhoneSimulator"]),
        ]:
            with self.subTest(field=field):
                file = bundle / "Info.plist"
                data = file.read_bytes()
                file.write_bytes(plistlib.dumps({**plistlib.loads(data), field: value}))
                with self.assertRaises(ValueError):
                    self.verify()
                file.write_bytes(data)
        with self.assertRaises(ValueError):
            gate.verify(self.archive, "production", self.options, "102")

    def test_requires_both_privacy_manifests(self):
        for bundle in (self.app, self.widget):
            file = bundle / "PrivacyInfo.xcprivacy"
            data = file.read_bytes()
            file.unlink()
            with self.assertRaises(FileNotFoundError):
                self.verify()
            file.write_bytes(data)


if __name__ == "__main__":
    unittest.main()
