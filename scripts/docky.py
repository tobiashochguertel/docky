#!/usr/bin/env -S uv run --script
# /// script
# requires-python = ">=3.11"
# dependencies = [
#     "typer>=0.12",
#     "loguru>=0.7",
# ]
# ///
"""Build, sign, and deploy Docky locally with a stable signing identity.

macOS permissions (Accessibility, Screen Recording, Automation, ...) are
bound to the app's TeamIdentifier. Re-signing every build with the same
Developer ID keeps that identifier stable, so permissions survive
rebuilds. An ad-hoc signature would change every build and re-prompt.

Deploys also disable Sparkle's automatic update checks: otherwise the
updater replaces a dev build with the latest official release
(the updater runs as a separate process and wins the race).
Re-enable with `docky.py updates --enable`.
"""

from __future__ import annotations

import hashlib
import os
import plistlib
import shutil
import subprocess
import time
from enum import Enum
from pathlib import Path

import typer
from loguru import logger

app = typer.Typer(no_args_is_help=True)

REPO = Path(__file__).resolve().parent.parent
PROJECT = REPO / "Docky.xcodeproj"
SCHEME = "Docky"
BUNDLE_ID = "gt.quintero.Docky"
INSTALLED_APP = Path("/Applications/Docky.app")
BUILD_DIR = REPO / "build" / "dd-dev"
ENTITLEMENTS_CACHE = BUILD_DIR / "docky-entitlements.plist"
DEFAULT_IDENTITY = os.environ.get(
    "DOCKY_SIGN_IDENTITY",
    "Developer ID Application: Tobias Hochguertel (4ANN77GFL4)",
)


def run(cmd: list[str], **kwargs) -> subprocess.CompletedProcess[str]:
    logger.debug("{}", " ".join(cmd))
    return subprocess.run(cmd, check=True, text=True, capture_output=True, **kwargs)


def built_app(config: str) -> Path:
    return BUILD_DIR / "Build" / "Products" / config / "Docky.app"


def md5_of(path: Path) -> str:
    digest = hashlib.md5()
    with path.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def strip_provenance_xattrs(app_path: Path) -> None:
    """Drop the extended attributes macOS adds when copying into /Applications.

    `codesign --verify --strict` refuses a bundle carrying `com.apple.provenance`
    or `com.apple.ResourceFork` with "resource fork, Finder information, or
    similar detritus not allowed" -- even though the signature itself is valid
    (the codesign output still reports every component as --validated). Copying
    with `ditto` adds those attributes, so they are removed before the
    post-install verification rather than weakening the verify.

    None of these attributes are part of a code signature, so removing them
    cannot invalidate one.
    """
    for name in ("com.apple.provenance", "com.apple.ResourceFork", "com.apple.FinderInfo"):
        subprocess.run(
            ["xattr", "-r", "-d", name, str(app_path)],
            text=True, capture_output=True, check=False,
        )


def team_identifier(app_path: Path) -> str | None:
    try:
        proc = subprocess.run(
            ["codesign", "-dvv", str(app_path)],
            text=True, capture_output=True, check=False,
        )
    except FileNotFoundError:
        return None
    for line in (proc.stderr + proc.stdout).splitlines():
        if line.startswith("TeamIdentifier="):
            value = line.split("=", 1)[1].strip()
            # Ad-hoc signatures report "not set"; unsigned bundles report
            # "not signed". Either way there is no team to preserve across
            # deploys, and installing such a bundle would drop the
            # Accessibility/Screen Recording grants.
            return None if value in {"not signed", "not set"} else value
    return None


def ensure_entitlements() -> Path:
    if ENTITLEMENTS_CACHE.exists():
        return ENTITLEMENTS_CACHE
    if not INSTALLED_APP.exists():
        raise typer.BadParameter(
            f"No cached entitlements at {ENTITLEMENTS_CACHE} and "
            f"{INSTALLED_APP} is missing to extract them from."
        )
    ENTITLEMENTS_CACHE.parent.mkdir(parents=True, exist_ok=True)
    proc = subprocess.run(
        ["codesign", "-d", "--entitlements", ":-", str(INSTALLED_APP)],
        check=True, text=True, capture_output=True,
    )
    ENTITLEMENTS_CACHE.write_text(proc.stdout)
    logger.info("Extracted entitlements from {} to {}", INSTALLED_APP, ENTITLEMENTS_CACHE)
    return ENTITLEMENTS_CACHE


def stamp_git_sha(app_path: Path) -> None:
    """Write the worktree's short SHA into the bundle for `DockyVersion`.

    Must run before signing: Info.plist is part of the code seal.
    Appends `-dirty` when anything is uncommitted.
    """
    sha = subprocess.run(["git", "-C", str(REPO), "rev-parse", "--short", "HEAD"],
                         text=True, capture_output=True, check=True).stdout.strip()
    dirty = subprocess.run(["git", "-C", str(REPO), "status", "--porcelain"],
                           text=True, capture_output=True, check=False).stdout.strip()
    stamp = sha + ("-dirty" if dirty else "")
    plist = app_path / "Contents" / "Info.plist"
    existing = subprocess.run(["/usr/libexec/PlistBuddy", "-c", "Print :DockyGitSHA", str(plist)],
                              text=True, capture_output=True, check=False)
    if existing.returncode == 0:
        run(["/usr/libexec/PlistBuddy", "-c", f"Set :DockyGitSHA {stamp}", str(plist)])
    else:
        run(["/usr/libexec/PlistBuddy", "-c", f"Add :DockyGitSHA string {stamp}", str(plist)])
    logger.info("Stamped git SHA {}", stamp)


def test_host_entitlements() -> Path:
    """Base entitlements plus the exceptions a signed test host needs.

    Re-signing uses the hardened runtime (--options runtime), under which
    dyld ignores DYLD_INSERT_LIBRARIES — but xcodebuild injects
    libXCTestBundleInject.dylib into the host that way. Without this
    entitlement nothing is injected and the test runner hangs waiting for
    a connection that never comes. get-task-allow covers debugserver,
    which the test daemon attaches for crash reporting. Deploy builds
    keep the stricter base set; this file is only for test signing.
    """
    plist = plistlib.loads(ensure_entitlements().read_bytes())
    plist["com.apple.security.cs.allow-dyld-environment-variables"] = True
    plist["com.apple.security.get-task-allow"] = True
    path = BUILD_DIR / "docky-test-entitlements.plist"
    path.write_bytes(plistlib.dumps(plist))
    return path


def sign_app(app_path: Path, identity: str, entitlements: Path | None = None) -> None:
    identities = subprocess.run(
        ["security", "find-identity", "-v", "-p", "codesigning"],
        text=True, capture_output=True, check=False,
    ).stdout
    if identity not in identities:
        raise typer.BadParameter(
            f"Signing identity '{identity}' not found in keychain.\n{identities}"
        )
    entitlements = entitlements or ensure_entitlements()
    run([
        "codesign", "--deep", "--force", "--options", "runtime",
        "--entitlements", str(entitlements), "--sign", identity, str(app_path),
    ])
    run(["codesign", "--verify", "--deep", "--strict", str(app_path)])
    logger.info("Signed {} as {} (team {})", app_path, identity, team_identifier(app_path))


@app.command()
def build(
    config: str = typer.Option("Debug", help="Xcode build configuration."),
    identity: str = typer.Option(DEFAULT_IDENTITY, help="Codesigning identity for the re-sign step."),
    clean: bool = typer.Option(False, help="Wipe DerivedData first (fixes stale incremental builds)."),
) -> None:
    """Build Docky and re-sign the bundle with the stable identity."""
    if clean and BUILD_DIR.exists():
        logger.info("Removing {}", BUILD_DIR)
        shutil.rmtree(BUILD_DIR)
    # The Release build phase also bumps CFBundleVersion, but Xcode can run
    # ProcessInfoPlistFile after that script and overwrite it with the project
    # default. Pass the timestamp explicitly so the built bundle always gets a
    # fresh, monotonically increasing build number.
    build_settings: list[str] = []
    if config.lower() == "release":
        build_settings.append(f"CURRENT_PROJECT_VERSION={time.strftime('%Y%m%d%H%M')}")
    run([
        "xcodebuild", "build",
        "-project", str(PROJECT), "-scheme", SCHEME, "-configuration", config,
        "-destination", "platform=macOS",
        "-derivedDataPath", str(BUILD_DIR),
        "CODE_SIGN_IDENTITY=-", "CODE_SIGNING_REQUIRED=NO",
        *build_settings,
    ])
    app_path = built_app(config)
    if not app_path.exists():
        raise typer.Exit(f"Build produced no bundle at {app_path}")
    stamp_git_sha(app_path)
    sign_app(app_path, identity)
    logger.info("Build ready at {}", app_path)


@app.command()
def test(
    config: str = typer.Option("Debug", help="Xcode build configuration."),
    identity: str = typer.Option(DEFAULT_IDENTITY, help="Codesigning identity for the test host."),
    ui: bool = typer.Option(
        False,
        "--ui",
        help="Include the UI automation suite (takes over mouse, keyboard and focus).",
    ),
    only_ui: bool = typer.Option(
        False,
        "--only-ui",
        help="Run only the UI automation suite.",
    ),
) -> None:
    """Build Docky and run the test suites in the app host.

    Unit and integration tests run by default. The UI suite is opt-in
    because XCUITest drives the active GUI session and steals the pointer,
    keyboard and focus; run it in a macOS VM or while away from the Mac.

    The host app is re-signed with the stable identity between build and
    test, so Accessibility/Screen Recording permissions granted to the
    installed app carry over — the integration tests make real AX calls.
    """
    if ui and only_ui:
        raise typer.BadParameter("Use either --ui or --only-ui, not both.")
    run([
        "xcodebuild", "build-for-testing",
        "-project", str(PROJECT), "-scheme", SCHEME, "-configuration", config,
        "-destination", "platform=macOS",
        "-derivedDataPath", str(BUILD_DIR),
        "CODE_SIGN_IDENTITY=-", "CODE_SIGNING_REQUIRED=NO",
    ])
    app_path = built_app(config)
    if not app_path.exists():
        raise typer.Exit(f"Build produced no bundle at {app_path}")
    sign_app(app_path, identity, entitlements=test_host_entitlements())
    # The host would otherwise block launch (and the main-thread tests)
    # behind its modal "Move to Applications?" prompt. Pre-seeding the
    # deferral key is the same state "Not Now" writes for this path.
    run([
        "defaults", "write", BUNDLE_ID, "docky.applicationInstallPromptDeferredPath",
        str(app_path),
    ])
    test_args = [
        "xcodebuild", "test-without-building",
        "-project", str(PROJECT), "-scheme", SCHEME, "-configuration", config,
        "-destination", "platform=macOS",
        "-derivedDataPath", str(BUILD_DIR),
    ]
    if only_ui:
        test_args.append("-only-testing:DockyUITests")
    elif not ui:
        test_args.append("-skip-testing:DockyUITests")
    run(test_args)
    logger.info("Tests passed")


def docky_pids() -> list[str]:
    proc = subprocess.run(["pgrep", "-f", "/Applications/Docky.app/Contents/MacOS/Docky"],
                          text=True, capture_output=True, check=False)
    return [pid for pid in proc.stdout.split() if pid]


def quit_docky() -> None:
    subprocess.run(["osascript", "-e", 'tell application "Docky" to quit'],
                   capture_output=True, check=False)
    for _ in range(30):
        if not docky_pids():
            return
        time.sleep(0.5)
    raise typer.Exit("Docky did not quit within 15s; aborting deploy.")


def kill_strays() -> None:
    for pattern in ["mediaremote-adapter.pl", "Sparkle/.*/Updater.app", "Autoupdate"]:
        proc = subprocess.run(["pgrep", "-f", pattern],
                              text=True, capture_output=True, check=False)
        for pid in proc.stdout.split():
            logger.debug("Killing stray process {} ({})", pid, pattern)
            subprocess.run(["kill", pid], capture_output=True, check=False)


def launch_and_confirm() -> None:
    subprocess.run(["open", str(INSTALLED_APP)], check=True)
    for _ in range(20):
        if docky_pids():
            logger.info("Docky relaunched from {}", INSTALLED_APP)
            return
        time.sleep(0.5)
    raise typer.Exit("Docky did not relaunch; check Console.app.")


def restart_app() -> None:
    quit_docky()
    kill_strays()
    launch_and_confirm()


def debug_log_file() -> Path:
    return Path.home() / "Library/Logs/Docky/docky-debug.log"


@app.command()
def deploy(
    config: str = typer.Option("Debug", help="Which local build to install."),
    identity: str = typer.Option(DEFAULT_IDENTITY, help="Expected signing identity."),
) -> None:
    """Install a local build to /Applications and relaunch it."""
    app_path = built_app(config)
    if not app_path.exists():
        raise typer.Exit(f"No local build at {app_path}; run `build` first.")
    previous_team = team_identifier(INSTALLED_APP) if INSTALLED_APP.exists() else None
    new_team = team_identifier(app_path)
    if new_team is None:
        raise typer.Exit(f"{app_path} is not signed; run `build` first.")
    # Verify the source bundle before touching the installed one: a partial
    # or unsigned build must never replace working /Applications/Docky.app.
    verified = subprocess.run(
        ["codesign", "--verify", "--deep", "--strict", str(app_path)],
        text=True, capture_output=True, check=False,
    )
    if verified.returncode != 0:
        raise typer.Exit(
            f"{app_path} fails signature verification; run `build` first.\n"
            + (verified.stderr or verified.stdout).strip()
        )

    quit_docky()
    kill_strays()
    run(["defaults", "write", BUNDLE_ID, "SUEnableAutomaticChecks", "-bool", "NO"])
    logger.info("Disabled Sparkle automatic checks (re-enable with `updates --enable`).")
    # `ditto` merges into an existing bundle, so files from an older build
    # (for example Xcode's Debug `*.debug.dylib` / `__preview.dylib`) survive
    # and make `codesign --verify --strict` fail with "file added". Replace
    # the bundle instead of merging.
    if INSTALLED_APP.exists():
        logger.info("Removing existing {}", INSTALLED_APP)
        shutil.rmtree(INSTALLED_APP)
    run(["ditto", str(app_path), str(INSTALLED_APP)])

    installed_binary = INSTALLED_APP / "Contents/MacOS/Docky"
    if md5_of(installed_binary) != md5_of(app_path / "Contents/MacOS/Docky"):
        raise typer.Exit("Installed binary differs from the built one; deploy failed.")
    # Copying into /Applications attaches com.apple.provenance xattrs, which a
    # strict verify rejects outright. Strip them first so the check runs against
    # the real signature instead of against detritus the OS added on the way.
    strip_provenance_xattrs(INSTALLED_APP)
    run(["codesign", "--verify", "--deep", "--strict", str(INSTALLED_APP)])
    logger.info("Verified signature of {} as team {}", INSTALLED_APP, new_team)

    if previous_team != new_team:
        logger.warning(
            "TeamIdentifier changed {} -> {}. macOS will ask once to re-grant "
            "Accessibility / Screen Recording / Automation permissions; afterwards "
            "they stay granted as long as this identity is reused.",
            previous_team, new_team,
        )

    subprocess.run(["open", str(INSTALLED_APP)], check=True)
    for _ in range(20):
        if docky_pids():
            logger.info("Docky relaunched from {}", INSTALLED_APP)
            return
        time.sleep(0.5)
    raise typer.Exit("Docky did not relaunch; check Console.app.")


@app.command()
def logs(
    tail: int = typer.Option(0, help="Print the last N lines instead of just the path."),
    clear: bool = typer.Option(False, help="Clear the log file."),
) -> None:
    """Show the debug log file, optionally its tail."""
    path = debug_log_file()
    if clear:
        if path.exists():
            path.unlink()
        logger.info("Cleared {}", path)
        return
    if tail > 0:
        if not path.exists():
            logger.info("No log file yet at {}", path)
            return
        proc = subprocess.run(["tail", f"-{tail}", str(path)],
                              text=True, capture_output=True, check=False)
        print(proc.stdout, end="")
        return
    print(path)


@app.command()
def restart() -> None:
    """Quit and relaunch the installed app (no rebuild)."""
    restart_app()


class LogLevel(str, Enum):
    off = "off"
    error = "error"
    info = "info"
    debug = "debug"
    trace = "trace"


@app.command()
def debug(
    enable: bool | None = typer.Option(None, "--enable/--disable", help="Write the debug log file (layout and diagnostics)."),
    log_level: LogLevel | None = typer.Option(None, "--log-level", help="Timing and event log level. Build default: info in Debug, off in Release."),
) -> None:
    """Set the debug log file and log level. Takes effect immediately, no restart."""
    if log_level is None or enable is not None:
        enabled = True if enable is None else enable
        run(["defaults", "write", BUNDLE_ID, "docky.debugLoggingEnabled",
             "-bool", "YES" if enabled else "NO"])
        logger.info("Debug logging {}", "enabled" if enabled else "disabled")
    if log_level is not None:
        run(["defaults", "write", BUNDLE_ID, "docky.logLevel", "-string", log_level.value])
        logger.info("Log level set to {}", log_level.value)


@app.command()
def layout() -> None:
    """Print the latest machine-readable layout snapshot as JSON."""
    path = debug_log_file().parent / "docky-layout.json"
    if not path.exists():
        raise typer.Exit(f"No snapshot yet at {path}; enable debug logging first.")
    print(path.read_text(), end="")


@app.command()
def overlay(
    enable: bool = typer.Option(True, "--enable/--disable", help="Paint the technical overlay over dock tiles."),
) -> None:
    """Toggle the layout overlay. Restarts the app to apply."""
    run(["defaults", "write", BUNDLE_ID, "docky.showsLayoutOverlay",
         "-bool", "YES" if enable else "NO"])
    restart_app()


@app.command()
def redeploy(
    config: str = typer.Option("Debug", help="Xcode build configuration."),
    identity: str = typer.Option(DEFAULT_IDENTITY, help="Codesigning identity."),
    clean: bool = typer.Option(False, help="Wipe DerivedData first (fixes stale incremental builds)."),
) -> None:
    """Build, sign, and deploy in one step."""
    build(config=config, identity=identity, clean=clean)
    deploy(config=config, identity=identity)


@app.command()
def updates(enable: bool = typer.Option(False, help="Re-enable Sparkle automatic checks.")) -> None:
    """Toggle Sparkle automatic update checks for the installed app."""
    run(["defaults", "write", BUNDLE_ID, "SUEnableAutomaticChecks",
         "-bool", "YES" if enable else "NO"])
    logger.info("Sparkle automatic checks {}", "enabled" if enable else "disabled")


if __name__ == "__main__":
    app()
