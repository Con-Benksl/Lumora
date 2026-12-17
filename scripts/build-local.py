#!/usr/bin/env python3
"""Compile pure-Swift Lumora locally with Apple Command Line Tools (no Xcode.app required).

Usage:
  python3 scripts/build-local.py            # Compile release-optimized binary into build/local/Lumora
  python3 scripts/build-local.py --install  # Compile, update /Applications/Lumora.app, ad-hoc sign, verify, and relaunch
"""

from __future__ import annotations

import argparse
import os
import shutil
import subprocess
import sys
from pathlib import Path

REPO_ROOT = Path(__file__).resolve().parent.parent
BUILD_DIR = REPO_ROOT / "build" / "local"
BINARY_OUT = BUILD_DIR / "Lumora"
APP_INSTALL_PATH = Path("/Applications/Lumora.app")


def detect_sdk(explicit_sdk: str | None = None) -> str:
    if explicit_sdk:
        if not Path(explicit_sdk).exists():
            raise RuntimeError(f"Specified SDK does not exist: {explicit_sdk}")
        return explicit_sdk
    env_sdk = os.environ.get("LUMORA_SDK")
    if env_sdk and Path(env_sdk).exists():
        return env_sdk

    sdk = Path(subprocess.check_output(["xcrun", "--sdk", "macosx", "--show-sdk-path"], text=True).strip())
    resolved = sdk.resolve()
    # macOS 27 Command Line Tools omit the SwiftUIMacros compiler plugin required by MacOSX27.x.sdk;
    # prefer sibling MacOSX26.sdk when compiling with standalone CLT.
    if "CommandLineTools" in str(resolved) and resolved.name.startswith("MacOSX27"):
        clt_sdks = resolved.parent
        preferred = clt_sdks / "MacOSX26.sdk"
        if preferred.exists():
            return str(preferred.resolve())
        for candidate in sorted(clt_sdks.glob("MacOSX26*.sdk"), reverse=True):
            if candidate.is_dir():
                return str(candidate.resolve())
    if not sdk.exists():
        raise RuntimeError(f"Could not locate macOS SDK via xcrun (got: {sdk})")
    return str(resolved)


def detect_arch() -> str:
    machine = os.uname().machine
    return "arm64" if machine == "arm64" else "x86_64"


def compile_binary(warnings_as_errors: bool = False, explicit_sdk: str | None = None) -> Path:
    BUILD_DIR.mkdir(parents=True, exist_ok=True)
    swift_files = sorted((REPO_ROOT / "Lumora").rglob("*.swift"))
    if not swift_files:
        raise RuntimeError("No Swift source files found under Lumora/")

    sdk = detect_sdk(explicit_sdk)
    arch = detect_arch()
    cmd = [
        "xcrun", "swiftc",
        "-parse-as-library",
        "-module-name", "Lumora",
        "-swift-version", "5",
        "-target", f"{arch}-apple-macosx15.6",
        "-sdk", sdk,
        "-O",
        "-whole-module-optimization",
        "-default-isolation", "MainActor",
        "-enable-upcoming-feature", "NonisolatedNonsendingByDefault",
        "-enable-upcoming-feature", "InferIsolatedConformances",
        "-enable-upcoming-feature", "MemberImportVisibility",
        "-enable-upcoming-feature", "DisableOutwardActorInference",
        "-enable-upcoming-feature", "InferSendableFromCaptures",
        "-enable-upcoming-feature", "GlobalActorIsolatedTypesUsability",
        "-o", str(BINARY_OUT),
        *[str(p) for p in swift_files],
    ]
    if warnings_as_errors:
        cmd.insert(cmd.index("-o"), "-warnings-as-errors")

    print(f"Compiling {len(swift_files)} Swift files ({arch}, SDK: {Path(sdk).name})...")
    result = subprocess.run(cmd, cwd=REPO_ROOT, text=True, capture_output=True)
    if result.stdout:
        print(result.stdout, end="")
    if result.stderr:
        print(result.stderr, end="", file=sys.stderr)
    if result.returncode != 0:
        sys.exit(result.returncode)
    print(f"Build succeeded: {BINARY_OUT}")
    return BINARY_OUT


def install_and_relaunch() -> None:
    if not APP_INSTALL_PATH.exists():
        raise RuntimeError(
            f"{APP_INSTALL_PATH} does not exist yet. Install Lumora.app once from a GitHub Release DMG "
            "or Xcode build before using --install hot-update."
        )

    subprocess.run(["killall", "Lumora"], check=False, stderr=subprocess.DEVNULL)

    target_bin = APP_INSTALL_PATH / "Contents" / "MacOS" / "Lumora"
    shutil.copy2(BINARY_OUT, target_bin)
    target_bin.chmod(0o755)

    # Clear extended attributes so ad-hoc codesign never fails on FinderInfo/quarantine metadata
    subprocess.run(["xattr", "-cr", str(APP_INSTALL_PATH)], check=True)

    entitlements = REPO_ROOT / "Lumora" / "Resources" / "Lumora.entitlements"
    sign_cmd = ["codesign", "--force", "--deep", "--sign", "-"]
    if entitlements.exists():
        sign_cmd += ["--entitlements", str(entitlements)]
    sign_cmd.append(str(APP_INSTALL_PATH))
    subprocess.run(sign_cmd, check=True)

    subprocess.run(["codesign", "--verify", "--deep", "--strict", str(APP_INSTALL_PATH)], check=True)
    subprocess.run(
        [sys.executable, str(REPO_ROOT / "scripts" / "check-branding.py"), "--app", str(APP_INSTALL_PATH)],
        check=True,
    )
    subprocess.run(["open", str(APP_INSTALL_PATH)], check=True)
    print(f"Installed, signed, verified, and launched: {APP_INSTALL_PATH}")


def main() -> None:
    parser = argparse.ArgumentParser(description="Build Lumora locally using macOS CLT swiftc.")
    parser.add_argument("--install", action="store_true", help="Update, ad-hoc sign, verify, and relaunch /Applications/Lumora.app")
    parser.add_argument("--warnings-as-errors", action="store_true", help="Treat Swift compiler warnings as errors")
    parser.add_argument("--sdk", default=None, help="Explicit macOS SDK path override")
    args = parser.parse_args()

    compile_binary(warnings_as_errors=args.warnings_as_errors, explicit_sdk=args.sdk)
    if args.install:
        install_and_relaunch()


if __name__ == "__main__":
    main()
