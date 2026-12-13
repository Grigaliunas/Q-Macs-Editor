"""Check the profile before signing and print the exact usable codesign identity."""

import hashlib
import plistlib
import re
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path


def check_profile(profile, requested, fingerprint, certificate, mode):
    grants = profile["Entitlements"]
    if "OSX" not in profile["Platform"] and "macOS" not in profile["Platform"]:
        raise ValueError("the profile must be for macOS")
    if profile["ExpirationDate"].replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
        raise ValueError("the profile has expired")
    if not any(hashlib.sha1(der).hexdigest().upper() == fingerprint for der in profile["DeveloperCertificates"]):
        raise ValueError("the profile does not include the selected signing certificate")

    if mode == "store":
        if profile.get("ProvisionedDevices") or profile.get("ProvisionsAllDevices") or not certificate.startswith(("Apple Distribution:", "3rd Party Mac Developer Application:")):
            raise ValueError("use a Mac App Store distribution profile and certificate")
    elif not ((profile.get("ProvisionedDevices") and certificate.startswith(("Apple Development:", "Mac Developer:")))
              or (profile.get("ProvisionsAllDevices") and certificate.startswith("Developer ID Application:"))):
        raise ValueError("use a Mac development or Developer ID application profile and certificate")

    for key in ("com.apple.application-identifier", "com.apple.developer.team-identifier"):
        if grants.get(key) != requested[key]:
            raise ValueError(f"the profile does not match {key}")
    for suffix in ("icloud-container-environment", "icloud-services", "icloud-container-identifiers", "ubiquity-container-identifiers"):
        key = "com.apple.developer." + suffix
        allowed = grants.get(key, [])
        needed = requested[key]
        allowed = [allowed] if isinstance(allowed, str) else allowed
        needed = [needed] if isinstance(needed, str) else needed
        if suffix == "icloud-services" and "*" in allowed:
            continue
        if not set(needed).issubset(allowed):
            raise ValueError(f"the profile does not grant {key} for {', '.join(needed)}")


def main(mode, profile_path, identity, entitlements_path):
    profile = plistlib.loads(subprocess.check_output(["security", "cms", "-D", "-i", profile_path]))
    fingerprints = {hashlib.sha1(der).hexdigest().upper() for der in profile["DeveloperCertificates"]}
    listing = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
    identities = re.findall(r'\) ([0-9A-Fa-f]{40}) "([^"]+)"', listing)
    matches = [(sha.upper(), name) for sha, name in identities if sha.upper() in fingerprints
               and (identity.upper() == sha.upper() or identity in name)]
    if len(matches) != 1:
        raise ValueError("APP_SIGN_IDENTITY must identify one valid signing certificate in the profile")
    fingerprint, certificate = matches[0]
    requested = plistlib.loads(Path(entitlements_path).read_bytes())
    check_profile(profile, requested, fingerprint, certificate, mode)
    print(fingerprint)


if __name__ == "__main__":
    try:
        main(*sys.argv[1:])
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f"Mac signing profile: {error}")
