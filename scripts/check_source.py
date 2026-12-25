#!/usr/bin/env python3
"""Check project configuration, an xtool app bundle, or simulator previews."""
import argparse
import csv
from pathlib import Path
import plistlib
import re
import struct
import subprocess

from build_native_import import IMPORT_SOURCES, ROOT, player_core_sources


def source_versions() -> dict[str, str]:
    with (ROOT / "Info.plist").open("rb") as stream:
        plist = plistlib.load(stream)
    versions = {
        "CFBundleShortVersionString": plist["CFBundleShortVersionString"],
        "CFBundleVersion": plist["CFBundleVersion"],
    }
    for key, pattern in (("CFBundleShortVersionString", r"[0-9]+\.[0-9]+\.[0-9]+"),
                         ("CFBundleVersion", r"[0-9]+(?:\.[0-9]+){0,2}")):
        if not isinstance(versions[key], str) or not re.fullmatch(pattern, versions[key]):
            raise ValueError(f"Invalid {key}: use numeric version components")
    return versions


def version_tuple(value: int) -> tuple[int, int, int]:
    return value >> 16, (value >> 8) & 255, value & 255


def check_app_sdk(app: Path, expected_sdk: str, simulator: bool) -> None:
    """Read, never rewrite, the load commands of xtool's thin arm64 executable."""
    with (app / "Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    for key, expected in source_versions().items():
        if info.get(key) != expected:
            raise ValueError(f"Bundle {key} differs from the source version")
    executable = info["CFBundleExecutable"]
    if not isinstance(executable, str) or Path(executable).name != executable:
        raise ValueError("Invalid bundle executable name")
    with (app / executable).open("rb") as stream:
        header = stream.read(32)
        if len(header) != 32:
            raise ValueError("Truncated Mach-O header")
        magic, cpu, _, kind, count, size, _, _ = struct.unpack("<8I", header)
        if (magic, cpu, kind) != (0xFEEDFACF, 0x0100000C, 2):
            raise ValueError("Expected a thin arm64 Mach-O executable")
        if size > 1024 * 1024 or count > size // 8:
            raise ValueError("Invalid Mach-O load command size")
        commands = stream.read(size)
    if len(commands) != size:
        raise ValueError("Truncated Mach-O load commands")

    versions = []
    offset = 0
    for _ in range(count):
        if offset + 8 > size:
            raise ValueError("Truncated Mach-O load command")
        command, length = struct.unpack_from("<2I", commands, offset)
        if length < 8 or offset + length > size:
            raise ValueError("Invalid Mach-O load command")
        if command == 0x32:  # LC_BUILD_VERSION
            if length < 24:
                raise ValueError("Truncated LC_BUILD_VERSION")
            platform, minimum, sdk = struct.unpack_from("<3I", commands, offset + 8)
            versions.append((platform, version_tuple(minimum), version_tuple(sdk)))
        offset += length
    if offset != size or len(versions) != 1:
        raise ValueError("Expected exactly one LC_BUILD_VERSION")
    platform, minimum, sdk = versions[0]
    target = 7 if simulator else 2  # Mach-O platform IDs for iOS simulator and iOS.
    expected = tuple(int(part) for part in expected_sdk.split("."))
    if len(expected) > 3 or not expected:
        raise ValueError("SDK version must have one to three numeric components")
    expected += (0,) * (3 - len(expected))
    minimum_text = ".".join(map(str, minimum))
    sdk_text = ".".join(map(str, sdk))
    if platform != target or minimum != (18, 0, 0) or sdk != expected:
        raise ValueError(
            f"Expected platform {target}, minimum iOS 18.0, SDK {expected_sdk}; "
            f"got platform {platform}, minimum {minimum_text}, SDK {sdk_text}"
        )
    if sdk < (27, 0, 0):
        raise ValueError("iOS 27 or newer SDK required for the target UI")
    print(f"Verified Mach-O platform {platform}, minimum {minimum_text}, SDK {sdk_text}.")
    print(f"Verified bundle version {info['CFBundleShortVersionString']} (build {info['CFBundleVersion']}).")


def check_preview(image: Path) -> None:
    """Check the uncluttered Library header, pinned collection and paused mini player."""
    output = subprocess.check_output(
        ["tesseract", str(image), "stdout", "-l", "eng", "--psm", "11", "tsv"],
        text=True, timeout=30,
    )
    rows = list(csv.DictReader(output.splitlines(), delimiter="\t"))
    if not rows or rows[0]["level"] != "1":
        raise ValueError(f"No recognized image geometry in {image.name}")
    bottom = int(rows[0]["height"]) * 0.75
    words = [
        row["text"] for row in rows
        if row["level"] == "5" and int(row["top"]) >= bottom
    ]
    # The selected fixture sorts first, outside the region occupied by the mini player.
    if "a quiet orbit" not in " ".join(words).casefold():
        raise ValueError(f"Missing mini player title in bottom quarter of {image.name}")
    upper_rows = [
        row for row in rows
        if row["level"] == "5" and int(row["top"]) < int(rows[0]["height"]) / 2
    ]
    upper = " ".join(row["text"] for row in upper_rows).casefold()
    for action in ("play", "shuffle"):
        if re.search(rf"\b{action}\s+all\b", upper):
            raise ValueError(f"{action.title()} All belongs in Library options, not the Library header of {image.name}")
    # The search placeholder contains the same words. Require the actual three
    # title-case category labels in one left-to-right horizontal row.
    categories = []
    for label in ("Songs", "Albums", "Artists"):
        category = next((row for row in upper_rows if row["text"] == label), None)
        if category is None:
            raise ValueError(f"Missing {label} category in Library header of {image.name}")
        categories.append(category)
    tops = [int(row["top"]) for row in categories]
    lefts = [int(row["left"]) for row in categories]
    if max(tops) - min(tops) > max(int(row["height"]) for row in categories) or not lefts[0] < lefts[1] < lefts[2]:
        raise ValueError(f"Library categories are not a horizontal row in {image.name}")
    if not re.search(r"\bpins\b", upper) or "quiet studies" not in upper:
        raise ValueError(f"Missing pinned collection in Library header of {image.name}")
    if has_global_search_prompt(upper):
        raise ValueError(f"Global Search field must not appear in the Library header of {image.name}")
    print(f"Verified uncluttered Library categories, pinned collection and paused mini player in {image.name}.")


def has_global_search_prompt(text: str) -> bool:
    # The actual category strip has no commas; the global field prompt does.
    return re.search(r"\bsongs\s*,\s*albums\s*,?\s*artists\b", text.casefold()) is not None


def check_empty_preview(image: Path) -> None:
    text = subprocess.check_output(
        ["tesseract", str(image), "stdout", "-l", "eng", "--psm", "11"],
        text=True, timeout=30,
    ).casefold()
    text = " ".join(text.split())
    if "your library is empty" not in text or "import music from files" not in text:
        raise ValueError(f"Missing empty-library import instructions in {image.name}")
    if has_global_search_prompt(text):
        raise ValueError(f"Global Search field must not appear in the empty Library: {image.name}")
    if any(label in text for label in ("play all", "shuffle all", "a quiet orbit")):
        raise ValueError(f"Unexpected playback controls or fixture in empty Library: {image.name}")
    print(f"Verified empty-library guidance without populated playback controls in {image.name}.")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--app", type=Path, help="Check an unsigned xtool app bundle")
    modes.add_argument("--previews", nargs=3, type=Path, help="Check light, dark, and empty simulator screenshots")
    parser.add_argument("--sdk", help="Expected version of the selected iOS SDK")
    parser.add_argument("--simulator", action="store_true", help="Check the simulator platform")
    args = parser.parse_args()
    if args.app is not None:
        if not args.sdk:
            parser.error("--app requires --sdk")
        try:
            check_app_sdk(args.app, args.sdk, args.simulator)
        except (OSError, ValueError, KeyError) as error:
            parser.exit(1, f"SDK verification failed: {error}\n")
        return
    if args.sdk or args.simulator:
        parser.error("--sdk and --simulator require --app")

    if args.previews:
        try:
            for image in args.previews[:2]:
                check_preview(image)
            check_empty_preview(args.previews[2])
        except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
            parser.exit(1, f"Preview verification failed: {error}\n")
        return

    with (ROOT / "Info.plist").open("rb") as stream:
        plist = plistlib.load(stream)
    source_versions()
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

    for document in [ROOT / "AGENTS.md", ROOT / "README.md", ROOT / "CHANGELOG.md", *sorted((ROOT / "docs").rglob("*.md"))]:
        content = document.read_text()
        for link in re.findall(r"\[[^\]]+\]\(([^)]+)\)", content):
            if "://" not in link and not link.startswith("#"):
                assert (document.parent / link.split("#")[0]).exists(), f"Broken link: {document.name}: {link}"

    assert {path.name for path in (ROOT / "docs").glob("*.md")} == {"PRODUCT.md", "DESIGN.md", "SECURITY.md"}
    assert (ROOT / "Packages/PlayerCore/Package.swift").exists()
    assert (ROOT / "Packages/PlayerCore/Sources/CSQLite/module.modulemap").exists()
    assert (ROOT / "Packages/PlayerCore/Sources/CSQLite/shim.h").exists()
    assert player_core_sources(), "No PlayerCore sources found for native import verification"
    for path in IMPORT_SOURCES:
        assert path.is_file(), f"Missing native import source: {path.relative_to(ROOT)}"
    print("Static project checks passed.")

if __name__ == "__main__":
    main()
