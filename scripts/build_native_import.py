#!/usr/bin/env python3
"""Compile the headless importer smoke test on the Apple runner."""
from pathlib import Path
import platform
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
APP_CORE = ROOT / "Sources/MusicPlayer/Core"
# Only these adapters also build on macOS. The app entry point and UI target iOS.
IMPORT_SOURCES = (
    APP_CORE / "Library/LocalLyrics.swift",
    APP_CORE / "Import/AudioImport.swift",
    APP_CORE / "Import/SelectedFileRead.swift",
    APP_CORE / "Library/PlaylistFiles.swift",
    APP_CORE / "Playback/NowPlayingArtwork.swift",
    APP_CORE / "Library/BackupFiles.swift",
    ROOT / "scripts/check_native_import.swift",
)


def player_core_sources() -> list[Path]:
    return sorted((ROOT / "Packages/PlayerCore/Sources/PlayerCore").rglob("*.swift"))


def build(directory: Path) -> None:
    directory.mkdir()
    swiftc = ["swiftc", "-swift-version", "6", "-target", f"{platform.machine()}-apple-macos15.0"]
    subprocess.run([
        *swiftc, "-emit-module", "-emit-library", "-module-name", "PlayerCore",
        *player_core_sources(), "-emit-module-path", directory / "PlayerCore.swiftmodule",
        "-lsqlite3", "-o", directory / "libPlayerCore.dylib",
    ], check=True)
    subprocess.run([
        *swiftc, "-parse-as-library", "-I", directory, "-L", directory, "-lPlayerCore",
        *IMPORT_SOURCES, "-lsqlite3", "-o", directory / "check-import",
    ], check=True)


if __name__ == "__main__":
    build(Path(sys.argv[1]))
