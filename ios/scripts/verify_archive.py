#!/usr/bin/env python3
"""Gate a Release archive and its locally exported IPA before TestFlight upload."""

import argparse
from datetime import datetime, timezone
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys
from tempfile import TemporaryDirectory
from xml.parsers.expat import ExpatError


APP = "com.spectatore.MilkTap"
WIDGET = APP + ".Widget"
GROUP = "group." + APP
CONTAINER = "iCloud." + APP
TEAM = "com.apple.developer.team-identifier"
GROUPS = "com.apple.security.application-groups"
CONTAINERS = "com.apple.developer.icloud-container-identifiers"
ENVIRONMENT = "com.apple.developer.icloud-container-environment"
SERVICES = "com.apple.developer.icloud-services"
CONFIG = Path(__file__).resolve().parents[1] / "Config"


def require(condition, message):
    if not condition:
        raise ValueError(message)


def parse_plist(data, source):
    require(data, f"Empty property list for {source}")
    try:
        contents = plistlib.loads(data)
    except (plistlib.InvalidFileException, ExpatError, ValueError) as exc:
        raise ValueError(f"Invalid property list for {source}: {exc}") from exc
    require(isinstance(contents, dict), f"Expected a dictionary for {source}")
    return contents


def read_plist(path):
    return parse_plist(path.read_bytes(), f"{path.parent.name}/{path.name}")


def marketing_version():
    matches = re.findall(r"^MARKETING_VERSION\s*=\s*(\d+\.\d+\.\d+)\s*$",
                         (CONFIG / "Base.xcconfig").read_text(), re.MULTILINE)
    require(len(matches) == 1, "Check MARKETING_VERSION in Base.xcconfig")
    return matches[0]


def check_values(value):
    """Inspect nested bundle and export metadata without printing its values."""
    if isinstance(value, dict):
        for key, entry in value.items():
            if key.lower() == "testflightinternaltestingonly":
                require(entry is False, "Internal-only TestFlight restriction")
            require(key not in ("MilkTapAPIBaseURL", "MILK_TAP_API_BASE_URL"), "Obsolete API configuration")
            check_values(key)
            check_values(entry)
    elif isinstance(value, list):
        for entry in value:
            check_values(entry)
    elif isinstance(value, str):
        require("$(" not in value and "${" not in value, "Unresolved build setting")
        require(".onrender.com" not in value.lower(), "Obsolete Render endpoint")


def verify_export(options, mode):
    require(options is not None, "Provide --export-options for production distribution")
    check_values(options)
    require(options.get("method") in ("app-store", "app-store-connect"), "App Store export required")
    require(options.get("destination", "export") == "export", "Xcode must export locally")
    require(options.get("manageAppVersionAndBuildNumber") is False, "Keep the Codemagic build number")
    require(options.get("signingCertificate") == "Apple Distribution", "Apple Distribution required")
    require(re.fullmatch(r"[A-Z0-9]{10}", options.get("teamID", "")), "Missing export team")
    profiles = options.get("provisioningProfiles")
    for bundle in (APP, WIDGET):
        require(isinstance(profiles, dict) and profiles.get(bundle), f"Missing App Store profile for {bundle}")
    expected = "Production" if mode == "production" else None
    require(options.get("iCloudContainerEnvironment") == expected, "Wrong iCloud export environment")


def verify_settings(entries, options, build):
    """Check the resolved compilation conditions of both signed Release targets."""
    verify_export(options, "production")
    targets = {entry["target"]: entry["buildSettings"] for entry in entries}
    for target, identifier in (("MilkTap", APP), ("MilkTapWidget", WIDGET)):
        require(target in targets, f"No build settings for {target}")
        settings = targets[target]
        for key, value in {
            "CONFIGURATION": "Release", "PRODUCT_BUNDLE_IDENTIFIER": identifier,
            "CURRENT_PROJECT_VERSION": build, "MARKETING_VERSION": marketing_version(),
            "DEVELOPMENT_TEAM": options["teamID"], "MILK_TAP_APP_GROUP": GROUP,
            "MILK_TAP_CLOUD_CONTAINER": CONTAINER,
        }.items():
            require(settings.get(key) == value, f"Incorrect {key} on {target}")
        flags = settings.get("SWIFT_ACTIVE_COMPILATION_CONDITIONS", "").split()
        require("MILKTAP_PRODUCTION_CLOUD" in flags, f"Production flag missing from {target}")
        require(("MILKTAP_APP" in flags) == (identifier == APP),
                f"App-only intent handling configured incorrectly on {target}")
        all_flags = " ".join(flags) + " " + settings.get("OTHER_SWIFT_FLAGS", "")
        require(not re.search(r"(?:^|\s)(?:-D\s*)?(?:DEBUG|MILKTAP_CLOUD_LAB)\b", all_flags),
                f"Debug/lab compilation flag on {target}")


def signed_entitlements(bundle):
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(bundle)], check=True)
    # By default codesign renders entitlements for humans. Request a plist (Apple TN3125).
    data = subprocess.check_output(
        ["/usr/bin/codesign", "--display", "--entitlements", "-", "--xml", str(bundle)]
    )
    return parse_plist(data, f"signed entitlements of {bundle.name}")


def signing_certificate(bundle):
    # Check the signer of this exact binary against the system trust store at the
    # current time. Compare the leaf DER with the embedded profile separately.
    with TemporaryDirectory() as directory:
        prefix = Path(directory) / "cert"
        subprocess.run(["/usr/bin/codesign", "--display", f"--extract-certificates={prefix}",
                        str(bundle)], check=True)
        certs = sorted(prefix.parent.glob("cert*"))
        require(certs and certs[0].name == "cert0", f"Missing signing certificate on {bundle.name}")
        chain = [part for cert in certs for part in ("-c", str(cert))]
        subprocess.run(["/usr/bin/security", "verify-cert", "-p", "codeSign", *chain], check=True)
        return certs[0].read_bytes()


def verify_profile(bundle, signature, profile, certificate, options, production_host):
    """The profile is a permission allowlist. The signed entitlements are actual claims."""
    team = signature.get(TEAM, "")
    require(re.fullmatch(r"[A-Z0-9]{10}", team) and profile.get("TeamIdentifier") == [team],
            f"Wrong Apple team for {bundle}")
    require(profile.get("TeamName", "").casefold().replace(".", "") == "spectatore pty ltd",
            f"Expected Spectatore Pty Ltd profile for {bundle}")
    if options:
        require(team == options["teamID"], "Export team and signature disagree")
        selected = options["provisioningProfiles"][bundle]
        require(selected in (profile.get("Name"), profile.get("UUID")), f"Unexpected profile for {bundle}")
    now = datetime.now(timezone.utc).replace(tzinfo=None)  # plistlib returns naive UTC.
    require(profile.get("CreationDate", datetime.max) <= now < profile.get("ExpirationDate", datetime.min),
            f"Expired or invalid provisioning profile for {bundle}")
    require("ProvisionedDevices" not in profile and not profile.get("ProvisionsAllDevices"),
            f"App Store profile required for {bundle}")
    require(certificate in profile.get("DeveloperCertificates", []),
            f"Profile does not authorize the signing certificate for {bundle}")
    allowed = profile.get("Entitlements", {})
    require(allowed.get("beta-reports-active") is True and allowed.get("get-task-allow") is False,
            f"Expected an App Store distribution profile for {bundle}")
    require(allowed.get(TEAM) == team, f"Team entitlement mismatch on {bundle}")
    # Older App IDs can have a prefix different from the Team ID.
    app_id = signature.get("application-identifier")
    require(app_id == allowed.get("application-identifier") and
            app_id in [f"{prefix}.{bundle}" for prefix in profile.get("ApplicationIdentifierPrefix", [])],
            f"Incorrect App ID for {bundle}")
    require(GROUP in allowed.get(GROUPS, []), f"Profile lacks App Group for {bundle}")
    if production_host:
        require(allowed.get("aps-environment") == "production", "Profile lacks production push")
        require(CONTAINER in allowed.get(CONTAINERS, []), "Profile lacks Milk Tap iCloud container")
        # Apple can grant several values or a wildcard in the provisioning profile.
        for field, required in ((SERVICES, "CloudKit"), (ENVIRONMENT, "Production")):
            values = allowed.get(field, [])
            if isinstance(values, str):
                values = [values]
            require(required in values or "*" in values, f"Profile does not permit {required}")


def verify_signature(bundle, identifier, options, production_host):
    signature = signed_entitlements(bundle)
    check_values(signature)
    require(signature.get("get-task-allow", False) is False, f"Debug signature on {bundle.name}")
    require(signature.get(GROUPS) == [GROUP], f"Incorrect App Group on {bundle.name}")
    profile = parse_plist(subprocess.check_output([
        "/usr/bin/security", "cms", "-D", "-i", str(bundle / "embedded.mobileprovision")
    ]), f"profile for {bundle.name}")
    certificate = signing_certificate(bundle)
    verify_profile(identifier, signature, profile, certificate, options, production_host)
    # Ask codesign to match the Apple chain, certificate type and team independently
    # of the strings in the profile and the generated ExportOptions.plist.
    requirement = ('anchor apple generic and certificate leaf[subject.CN] = "Apple Distribution:"* '
                   f'and certificate leaf[subject.OU] = "{signature[TEAM]}"')
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", "-R=" + requirement, str(bundle)],
                   check=True)
    return signature


def no_cloud(signature):
    require(signature.get("get-task-allow", False) is False, "Debug signature in distribution")
    require(not any(key.startswith(("com.apple.developer.icloud", "com.apple.developer.ubiquity"))
                    for key in signature), "Unexpected iCloud entitlement")
    require("aps-environment" not in signature, "Unexpected push entitlement")


def verify_offline(host, signatures):
    require(host.get("NSSupportsLiveActivities") is True, "Live Activities missing")
    require(host.get("MilkTapCloudMode") == "offline" and not host.get("CKSharingSupported")
            and not host.get("MilkTapCloudContainer"), "Expected offline host")
    require("remote-notification" not in host.get("UIBackgroundModes", []), "Unexpected background mode")
    for signature in signatures:
        no_cloud(signature)


def verify_production(host, signature):
    require(host.get("NSSupportsLiveActivities") is True, "Live Activities missing")
    require(host.get("MilkTapCloudMode") == "productionPersonal", "Expected production personal history mode")
    require(host.get("MilkTapCloudContainer") == CONTAINER, "Unexpected CloudKit container")
    require(host.get("CKSharingSupported") is True, "CloudKit invitation handling missing")
    modes = host.get("UIBackgroundModes")
    require(isinstance(modes, list) and "remote-notification" in modes, "Missing remote notification mode")
    require(signature.get("get-task-allow", False) is False, "Debug signature in distribution")
    for field, expected in {
        CONTAINERS: [CONTAINER], SERVICES: ["CloudKit"], ENVIRONMENT: "Production",
        "aps-environment": "production",
    }.items():
        require(signature.get(field) == expected, f"Wrong or missing signed entitlement {field}")


def verify_bundle(bundle, identifier, options, production_host):
    info = read_plist(bundle / "Info.plist")
    privacy = read_plist(bundle / "PrivacyInfo.xcprivacy")
    check_values(info)
    check_values(privacy)
    require(privacy.get("NSPrivacyTracking") is False, f"Missing no-tracking declaration in {bundle.name}")
    require(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"], f"Device build required for {bundle.name}")
    require(info.get("CFBundleIdentifier") == identifier, f"Unexpected identifier in {bundle.name}")
    require(info.get("MilkTapAppGroup") == GROUP, f"Different App Group in {bundle.name}")
    require(info.get("CFBundleShortVersionString") == marketing_version(), f"Wrong version in {bundle.name}")
    require(re.fullmatch(r"[1-9][0-9]*", info.get("CFBundleVersion", "")), f"Wrong build in {bundle.name}")
    signature = verify_signature(bundle, identifier, options, production_host)
    return info, signature


def verify_payload(root, mode, options, build):
    app = root / "MilkTap.app"
    widget = app / "PlugIns/MilkTapWidget.appex"
    require(list(root.glob("*.app")) == [app], "Expected just MilkTap.app")
    require(list(widget.parent.glob("*.appex")) == [widget], "Expected embedded MilkTapWidget.appex")
    host, host_signature = verify_bundle(app, APP, options, mode == "production")
    extension, widget_signature = verify_bundle(widget, WIDGET, options, False)
    require(host.get("UIDeviceFamily") == [1], "The app must target iPhone only")
    require(extension.get("NSExtension", {}).get("NSExtensionPointIdentifier") == "com.apple.widgetkit-extension",
            "Missing WidgetKit extension declaration")
    require(not extension.get("CKSharingSupported") and not extension.get("MilkTapCloudContainer")
            and "remote-notification" not in extension.get("UIBackgroundModes", []),
            "CloudKit must be managed by the host app")
    require(host["CFBundleVersion"] == extension["CFBundleVersion"], "App and widget build numbers differ")
    require(build is None or host["CFBundleVersion"] == build, "Unexpected Codemagic project build number")
    require(host_signature[TEAM] == widget_signature[TEAM], "App and widget must share a signing team")
    if mode == "production":
        verify_production(host, host_signature)
        no_cloud(widget_signature)
    else:
        verify_offline(host, [host_signature, widget_signature])
    print(f"Verified {mode} Milk Tap {host['CFBundleShortVersionString']} build {host['CFBundleVersion']} and widget.")


def verify(artifact, mode, options, build=None):
    if mode == "production" or options is not None:
        verify_export(options, mode)
    if artifact.suffix == ".ipa":
        # Inspect Xcode's own effective options when it writes a copy beside the IPA.
        generated = artifact.parent / "ExportOptions.plist"
        if generated.exists():
            check_values(read_plist(generated))
        with TemporaryDirectory() as directory:
            # Preserve executable modes, nested signatures and links in Xcode's IPA.
            subprocess.run(["/usr/bin/ditto", "-x", "-k", str(artifact), directory], check=True)
            verify_payload(Path(directory) / "Payload", mode, options, build)
    else:
        require(artifact.suffix == ".xcarchive", "Expected a .xcarchive or .ipa")
        verify_payload(artifact / "Products/Applications", mode, options, build)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifact", nargs="?", type=Path, help="Path to .xcarchive or .ipa")
    parser.add_argument("--mode", choices=("production", "offline"), default="production")
    parser.add_argument("--export-options", type=Path, help="Generated App Store export options")
    parser.add_argument("--build", help="Expected Codemagic project build number")
    parser.add_argument("--preflight", action="store_true", help="Check xcodebuild settings JSON on stdin")
    args = parser.parse_args()
    try:
        options = read_plist(args.export_options) if args.export_options else None
        if args.preflight:
            require(args.mode == "production" and args.build and not args.artifact,
                    "Preflight needs production mode and --build without an artifact")
            verify_settings(json.load(sys.stdin), options, args.build)
        else:
            require(args.artifact, "Provide a signed .xcarchive or .ipa")
            verify(args.artifact, args.mode, options, args.build)
    except (ValueError, OSError, TypeError, KeyError, subprocess.CalledProcessError) as exc:
        sys.exit(f"Distribution verification failed. {exc}")


if __name__ == "__main__":
    main()
