"""Validate the supplied profile and the exported IPA without exposing devices or keys."""

from datetime import datetime, timezone
from pathlib import Path
import hashlib
import json
import plistlib
import re
import sys
import zipfile

BUNDLE_ID = "cn.storyatelier.plotCalculator"
TEAM_ID = "A5SMN35LH4"
PROFILE_UUID = "07567343-c7bd-4d9d-af9d-1db9347f54b9"
CERTIFICATE_SHA1 = "2AA36057B9E05F4BEBC63F20A8C0454015480B54"


def read_profile(data):
    start = data.index(b"<?xml")
    end = data.index(b"</plist>", start) + len(b"</plist>")
    return plistlib.loads(data[start:end])


def validate_profile(profile):
    entitlements = profile["Entitlements"]
    assert profile["UUID"] == PROFILE_UUID, "Unexpected provisioning profile"
    assert entitlements["application-identifier"] == f"{TEAM_ID}.{BUNDLE_ID}", "Bundle ID mismatch"
    assert TEAM_ID in profile["TeamIdentifier"], "Signing team mismatch"
    assert entitlements.get("get-task-allow") is False, "Distribution profile required"
    assert profile.get("ProvisionedDevices"), "Ad Hoc device list is missing"
    expiry = profile["ExpirationDate"].replace(tzinfo=timezone.utc)
    assert expiry > datetime.now(timezone.utc), "Provisioning profile has expired"
    fingerprints = [hashlib.sha1(cert).hexdigest().upper() for cert in profile["DeveloperCertificates"]]
    assert CERTIFICATE_SHA1 in fingerprints, "Signing certificate does not match the profile"
    return {"bundleId": BUNDLE_ID, "teamId": TEAM_ID, "profileUuid": PROFILE_UUID,
            "expiresUtc": expiry.isoformat(), "registeredDevices": len(profile["ProvisionedDevices"])}


def validate_ipa(directory):
    packages = sorted(directory.glob("*.ipa"))
    assert len(packages) == 1, "Expected exactly one exported IPA"
    package = packages[0]
    with zipfile.ZipFile(package) as archive:
        assert archive.testzip() is None, "IPA archive is damaged"
        manifests = [name for name in archive.namelist()
                     if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
        assert len(manifests) == 1, "Expected exactly one main application"
        manifest = manifests[0]
        info = plistlib.loads(archive.read(manifest))
        assert info["CFBundleIdentifier"] == BUNDLE_ID, "Exported Bundle ID mismatch"
        embedded = manifest.removesuffix("Info.plist") + "embedded.mobileprovision"
        result = validate_profile(read_profile(archive.read(embedded)))
    pubspec = Path(__file__).resolve().parents[1] / "pubspec.yaml"
    expected = re.search(r"^version:\s*([^\s+]+)\+(\d+)", pubspec.read_text(encoding="utf-8"), re.M)
    assert expected, "Application version is missing"
    assert info["CFBundleShortVersionString"] == expected[1], "Exported app version mismatch"
    assert info["CFBundleVersion"] == expected[2], "Exported build number mismatch"
    result.update({"ipa": package.name, "version": expected[1], "build": expected[2],
                   "sha256": hashlib.sha256(package.read_bytes()).hexdigest()})
    package.with_suffix(".verification.json").write_text(
        json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
    return result


def main():
    if len(sys.argv) != 3 or sys.argv[1] not in {"profile", "ipa"}:
        raise SystemExit("Usage: verify_ios_signing.py profile FILE | ipa DIRECTORY")
    target = Path(sys.argv[2])
    if sys.argv[1] == "profile":
        result = validate_profile(read_profile(target.read_bytes()))
    else:
        result = validate_ipa(target)
    print(json.dumps(result, ensure_ascii=False))


if __name__ == "__main__":
    main()
