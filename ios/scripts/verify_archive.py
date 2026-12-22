#!/usr/bin/env python3
"""Check a signed iPhone archive on macOS before uploading it to TestFlight."""

import argparse
import plistlib
from pathlib import Path
import subprocess
import sys
from xml.parsers.expat import ExpatError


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


def signed_entitlements(bundle):
    subprocess.run(["/usr/bin/codesign", "--verify", "--strict", str(bundle)], check=True)
    # By default codesign renders entitlements for humans. Request a plist (Apple TN3125).
    data = subprocess.check_output(
        ["/usr/bin/codesign", "--display", "--entitlements", "-", "--xml", str(bundle)]
    )
    return parse_plist(data, f"signed entitlements of {bundle.name}")


def verify_bundle(bundle, group):
    info = read_plist(bundle / "Info.plist")
    read_plist(bundle / "PrivacyInfo.xcprivacy")
    require(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"],
            f"{bundle.name} must be built for a real device")
    require(info.get("MilkTapAppGroup") == group, f"Different App Group in {bundle.name}")
    for key in ("CFBundleIdentifier", "CFBundleVersion", "CFBundleShortVersionString"):
        require(info.get(key) and "$(" not in info[key], f"Missing or unresolved {key} in {bundle.name}")
    entitlements = signed_entitlements(bundle)
    require(group in entitlements.get("com.apple.security.application-groups", []),
            f"App Group missing from the signature on {bundle.name}")
    require(entitlements.get("application-identifier", "").endswith("." + info["CFBundleIdentifier"]),
            f"Signed App ID does not match {bundle.name}")
    return info, entitlements


def verify_offline(host, signatures):
    require(host.get("NSSupportsLiveActivities") is True, "Live Activities missing")
    require(not host.get("CKSharingSupported") and not host.get("MilkTapCloudContainer"),
            "Distribution must not enable the fictional sharing lab")
    require("remote-notification" not in host.get("UIBackgroundModes", []),
            "Unexpected cloud notification mode")
    for signature in signatures:
        require(not signature.get("get-task-allow"), "Debug signature in distribution archive")
        require(not any(key.startswith("com.apple.developer.icloud") for key in signature),
                "Unexpected iCloud entitlement in the offline archive")
        require("aps-environment" not in signature, "Unexpected push entitlement")


def verify(archive):
    app = archive / "Products/Applications/MilkTap.app"
    widget = app / "PlugIns/MilkTapWidget.appex"
    group = read_plist(app / "Info.plist").get("MilkTapAppGroup", "")
    require(group.startswith("group.") and "$(" not in group, "Missing or unresolved App Group")
    host, host_signature = verify_bundle(app, group)
    extension, widget_signature = verify_bundle(widget, group)
    require(host.get("UIDeviceFamily") == [1], "The app must target iPhone only")
    require(extension["CFBundleIdentifier"] == host["CFBundleIdentifier"] + ".Widget",
            "Unexpected widget bundle identifier")
    require(extension.get("NSExtension", {}).get("NSExtensionPointIdentifier") == "com.apple.widgetkit-extension",
            "Missing WidgetKit extension declaration")
    for key in ("CFBundleVersion", "CFBundleShortVersionString"):
        require(host[key] == extension[key], f"App and widget disagree on {key}")
    team = host_signature.get("com.apple.developer.team-identifier")
    require(team and team == widget_signature.get("com.apple.developer.team-identifier"),
            "App and widget must share a signing team")
    verify_offline(host, [host_signature, widget_signature])
    print(f"Verified Milk Tap {host['CFBundleShortVersionString']} build {host['CFBundleVersion']} and widget.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="Path to MilkTap.xcarchive")
    args = parser.parse_args()
    try:
        verify(args.archive)
    except (ValueError, plistlib.InvalidFileException, OSError, subprocess.CalledProcessError) as exc:
        sys.exit(f"Archive verification failed. {exc}")


if __name__ == "__main__":
    main()
