#!/usr/bin/env python3
"""Check basic project configuration and documentation without the iOS SDK."""
from pathlib import Path
import plistlib
import re

ROOT = Path(__file__).resolve().parents[1]

def main() -> None:
    with (ROOT / "Info.plist").open("rb") as stream:
        plist = plistlib.load(stream)
    assert "audio" in plist["UIBackgroundModes"], "Background audio mode is missing"
    assert isinstance(plist.get("UILaunchScreen"), dict), "iOS launch screen configuration is missing"

    config = (ROOT / "xtool.yml").read_text()
    for key in ("version: 1", "bundleID:", "product: MusicPlayer", "infoPath: Info.plist"):
        assert key in config, f"Missing xtool configuration: {key}"

    icon_path = ROOT / "Resources/AppIcon.png"
    data = icon_path.read_bytes()
    assert "iconPath: Resources/AppIcon.png" in config
    assert data[:8] == b"\x89PNG\r\n\x1a\n" and data[16:24] == (1024).to_bytes(4, "big") * 2
    assert "Resources/PrivacyInfo.xcprivacy" in config
    with (ROOT / "Resources/PrivacyInfo.xcprivacy").open("rb") as stream:
        privacy = plistlib.load(stream)
    assert privacy["NSPrivacyTracking"] is False and not privacy["NSPrivacyCollectedDataTypes"]

    manifest = (ROOT / "Package.swift").read_text()
    assert '.library(name: "MusicPlayer"' in manifest
    assert ".iOS(.v18)" in manifest
    assert not list(ROOT.rglob("*.xcodeproj")), "Unexpected Xcode project"

    for document in [ROOT / "AGENTS.md", ROOT / "README.md", *sorted((ROOT / "docs").glob("*.md"))]:
        content = document.read_text()
        for link in re.findall(r"\[[^\]]+\]\(([^)]+)\)", content):
            if "://" not in link and not link.startswith("#"):
                assert (document.parent / link.split("#")[0]).exists(), f"Broken link: {document.name}: {link}"

    assert {path.name for path in (ROOT / "docs").glob("*.md")} == {"PRODUCT.md", "DESIGN.md", "SECURITY.md"}
    assert (ROOT / "Packages/PlayerCore/Package.swift").exists()
    print("Static project checks passed.")

if __name__ == "__main__":
    main()
