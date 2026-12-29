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
import json
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
import time
from dataclasses import dataclass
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
NOTARY_PROFILE = os.environ.get("DOCKY_NOTARY_PROFILE", "docky-notary")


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


@dataclass(frozen=True)
class AppInfo:
    """Signature and version facts a deploy must be able to trust."""

    path: Path
    team: str
    requirement: str
    version: str
    build: str
    git_sha: str | None
    watchdog_version: str


def plist_value(app_path: Path, key: str) -> str | None:
    with (app_path / "Contents" / "Info.plist").open("rb") as fh:
        value = plistlib.load(fh).get(key)
    return None if value is None else str(value)


def designated_requirement(app_path: Path) -> str | None:
    """The code requirement macOS binds TCC grants to.

    Accessibility, Screen Recording and Automation approvals survive a
    rebuild only while this string stays the same.
    """
    proc = subprocess.run(
        ["codesign", "-dr", "-", str(app_path)],
        text=True, capture_output=True, check=False,
    )
    # Requirement text goes to stdout; "Executable=..." goes to stderr.
    for line in (proc.stdout + "\n" + proc.stderr).splitlines():
        line = line.strip()
        if line.startswith("designated =>"):
            return line.split("=>", 1)[1].strip()
    return None


def expected_team() -> str | None:
    match = re.search(r"\(([A-Z0-9]+)\)\s*$", DEFAULT_IDENTITY)
    return match.group(1) if match else None


def head_sha() -> str | None:
    proc = subprocess.run(
        ["git", "-C", str(REPO), "rev-parse", "--short", "HEAD"],
        text=True, capture_output=True, check=False,
    )
    return proc.stdout.strip() or None


def inspect_app(app_path: Path) -> AppInfo:
    """Validate signature, identity and version stamps of one bundle.

    Raises `typer.Exit` for anything a deploy must never accept.
    """
    if not app_path.exists():
        raise typer.Exit(f"No app bundle at {app_path}")

    team = team_identifier(app_path)
    if team is None:
        raise typer.Exit(
            f"{app_path} is not signed with a team identity (ad-hoc or unsigned); "
            "run `build` first."
        )

    verified = subprocess.run(
        ["codesign", "--verify", "--deep", "--strict", str(app_path)],
        text=True, capture_output=True, check=False,
    )
    if verified.returncode != 0:
        raise typer.Exit(
            f"{app_path} fails signature verification; run `build` first.\n"
            + (verified.stderr or verified.stdout).strip()
        )

    requirement = designated_requirement(app_path)
    if requirement is None:
        raise typer.Exit(f"Could not read the designated requirement of {app_path}.")

    version = plist_value(app_path, "CFBundleShortVersionString") or ""
    build_number = plist_value(app_path, "CFBundleVersion") or ""
    if not version:
        raise typer.Exit(f"{app_path} has no CFBundleShortVersionString; build did not finish.")

    watchdog = app_path / "Contents" / "Library" / "LoginItems" / "DockyDockWatchdog.app"
    if not watchdog.exists():
        raise typer.Exit(f"{app_path} has no embedded DockyDockWatchdog.app.")
    watchdog_version = plist_value(watchdog, "CFBundleShortVersionString") or ""
    if watchdog_version != version:
        raise typer.Exit(
            f"Embedded watchdog version {watchdog_version!r} differs from app {version!r}."
        )

    return AppInfo(
        path=app_path,
        team=team,
        requirement=requirement,
        version=version,
        build=build_number,
        git_sha=plist_value(app_path, "DockyGitSHA"),
        watchdog_version=watchdog_version,
    )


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

    # `sign_app` deep-signs the finished app, which includes the embedded
    # watchdog. The next build validates that embedded copy against the
    # app's own (ad-hoc) identity and fails with ValidateEmbeddedBinary.
    # Drop the embedded copy and its sibling product so both are rebuilt
    # with the build's identity; the watchdog target is tiny.
    for stale in (
        built_app(config) / "Contents/Library/LoginItems/DockyDockWatchdog.app",
        BUILD_DIR / "Build" / "Products" / config / "DockyDockWatchdog.app",
    ):
        if stale.exists():
            shutil.rmtree(stale)

    try:
        run([
            "xcodebuild", "build",
            "-project", str(PROJECT), "-scheme", SCHEME, "-configuration", config,
            "-destination", "platform=macOS",
            "-derivedDataPath", str(BUILD_DIR),
            "CODE_SIGN_IDENTITY=-", "CODE_SIGNING_REQUIRED=NO",
            *build_settings,
        ])
    except subprocess.CalledProcessError as error:
        # A failed build can leave a partially written, unsigned bundle in the
        # products directory. Remove it so a later `deploy` cannot pick it up
        # and replace (and de-permission) the installed app.
        partial = built_app(config)
        if partial.exists():
            shutil.rmtree(partial)
            logger.warning("Removed partial build product at {}", partial)
        output = (error.stderr or error.stdout or "").strip()
        if output:
            logger.error("{}", output[-4000:])
        raise typer.Exit(1) from error
    app_path = built_app(config)
    if not app_path.exists():
        raise typer.Exit(f"Build produced no bundle at {app_path}")
    stamp_git_sha(app_path)
    sign_app(app_path, identity)
    logger.info("Build ready at {}", app_path)


@app.command("folder-probe")
def folder_probe(
    config: str = typer.Option("Debug", help="Xcode build configuration."),
    timeout: int = typer.Option(90, help="Seconds to wait for the probe report."),
) -> None:
    """E2E the app-folder popover: drag reorder, live resize, autohide, spring-load."""
    build(config=config, identity=DEFAULT_IDENTITY, clean=False)
    app = built_app(config)
    run([
        "defaults", "write", BUNDLE_ID,
        "docky.applicationInstallPromptDeferredPath", str(app),
    ])
    quit_docky()
    subprocess.run(["pkill", "-f", "Docky.app/Contents/MacOS/Docky"], check=False)
    time.sleep(1)
    report = Path.home() / "Library/Logs/Docky/folder-probe.md"
    report.unlink(missing_ok=True)
    caffeinate = subprocess.Popen(["caffeinate", "-d", "-u", "-t", str(timeout)])
    try:
        subprocess.run(
            [
                "open",
                "-n",
                "--env",
                "DOCKY_FOLDER_PROBE=1",
                "--env",
                "DOCKY_PERF_AREA=folder",
                str(app),
            ],
            check=True,
        )
        deadline = time.time() + timeout
        text = ""
        while time.time() < deadline:
            if report.exists():
                text = report.read_text()
                if "FOLDER_PROBE_RESULT" in text:
                    break
            time.sleep(1)
        else:
            raise typer.Exit("folder probe timed out; see the app log")
        print(text)
        if "FOLDER_PROBE_RESULT: PASS" not in text:
            raise typer.Exit(1)
    finally:
        caffeinate.terminate()
        subprocess.run(["pkill", "-f", f"{app}/Contents/MacOS/Docky"], check=False)
        run([
            "defaults", "write", BUNDLE_ID,
            "docky.applicationInstallPromptDeferredPath", str(INSTALLED_APP),
        ])
        launch_and_confirm()


@app.command("pointer-probe")
def pointer_probe(
    config: str = typer.Option("Debug", help="Xcode build configuration."),
    timeout: int = typer.Option(90, help="Seconds to wait for the probe report."),
) -> None:
    """Automate reveal, hide and hover/magnification on every dock panel.

    Launches the local app with DOCKY_POINTER_PROBE=1; the app posts real mouse
    moves and writes ~/Library/Logs/Docky/pointer-probe.md.
    """
    build(config=config, identity=DEFAULT_IDENTITY, clean=False)
    app = built_app(config)
    run([
        "defaults", "write", BUNDLE_ID,
        "docky.applicationInstallPromptDeferredPath", str(app),
    ])
    quit_docky()
    subprocess.run(["pkill", "-f", "Docky.app/Contents/MacOS/Docky"], check=False)
    time.sleep(1)
    report = Path.home() / "Library/Logs/Docky/pointer-probe.md"
    report.unlink(missing_ok=True)
    caffeinate = subprocess.Popen(["caffeinate", "-d", "-u", "-t", str(timeout)])
    try:
        subprocess.run(
            [
                "open",
                "-n",
                "--env",
                "DOCKY_POINTER_PROBE=1",
                "--env",
                "DOCKY_PERF_AREA=dock",
                str(app),
            ],
            check=True,
        )
        deadline = time.time() + timeout
        text = ""
        while time.time() < deadline:
            if report.exists():
                text = report.read_text()
                if "POINTER_PROBE_RESULT" in text:
                    break
            time.sleep(1)
        else:
            raise typer.Exit("pointer probe timed out; see the app log")
        print(text)
        if "POINTER_PROBE_RESULT: PASS" not in text:
            raise typer.Exit(1)
    finally:
        caffeinate.terminate()
        subprocess.run(["pkill", "-f", f"{app}/Contents/MacOS/Docky"], check=False)
        run([
            "defaults", "write", BUNDLE_ID,
            "docky.applicationInstallPromptDeferredPath", str(INSTALLED_APP),
        ])
        launch_and_confirm()


@app.command("run")
def run_app(
    config: str = typer.Option("Debug", help="Xcode build configuration."),
    identity: str = typer.Option(DEFAULT_IDENTITY, help="Codesigning identity for the re-sign step."),
    build_first: bool = typer.Option(
        True, "--build/--no-build", help="Rebuild before launching."
    ),
    log_level: str = typer.Option(
        "", help="Enable the debug log file at this level before launch (e.g. trace)."
    ),
) -> None:
    """Build and launch the local app without installing it.

    Pre-seeds the install-prompt deferral so a build under build/ does not open
    the modal "Move Docky to Applications?" alert.
    """
    if build_first:
        build(config=config, identity=identity, clean=False)
    app = built_app(config)
    if not app.exists():
        raise typer.Exit(f"Build produced no bundle at {app}")
    run([
        "defaults", "write", BUNDLE_ID,
        "docky.applicationInstallPromptDeferredPath", str(app),
    ])
    if log_level:
        run(["defaults", "write", BUNDLE_ID, "docky.debugLoggingEnabled", "-bool", "YES"])
        run(["defaults", "write", BUNDLE_ID, "docky.logLevel", "-string", log_level])
    quit_docky()
    subprocess.run(
        ["pkill", "-f", "Docky.app/Contents/MacOS/Docky"],
        check=False,
    )
    for _ in range(10):
        if subprocess.run(
            ["pgrep", "-f", "Docky.app/Contents/MacOS/Docky"],
            capture_output=True,
        ).returncode != 0:
            break
        time.sleep(1)
    subprocess.run(["open", "-n", str(app)], check=True)
    for _ in range(20):
        if subprocess.run(
            ["pgrep", "-f", f"{app}/Contents/MacOS/Docky"],
            capture_output=True,
        ).returncode == 0:
            logger.info("Launched {}", app)
            return
        time.sleep(0.5)
    raise typer.Exit("Docky did not launch; check Console.app.")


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
        "--e2e",
        "--only-ui",
        help="Run the opt-in e2e suites: XCUITest UI automation plus the real helper launch.",
    ),
    only_testing: list[str] = typer.Option(
        [],
        "--only-testing",
        help="Limit the run to a test identifier, e.g. DockyTests/WidgetTextSizeMatrixTests. Repeatable.",
    ),
    ) -> None:
    """Build Docky and run the test suites in the app host.

    Unit tests run by default, including the in-process workspace and
    App Icons suites. The e2e suites are opt-in because they drive the
    active GUI session and launch a second app; run them in a macOS VM or
    while away from the Mac.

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
    if only_testing:
        test_args.extend(f"-only-testing:{identifier}" for identifier in only_testing)
    elif only_ui:
        test_args.extend([
            "-only-testing:DockyUITests",
            "-only-testing:DockyTests/IntegrationTests",
        ])
    elif not ui:
        test_args.extend([
            "-skip-testing:DockyUITests",
            "-skip-testing:DockyTests/IntegrationTests",
        ])
    # IntegrationTests launches DockyTestHelper, which LaunchServices
    # occasionally refuses to start. The test host does not inherit the
    # runner's environment, so the opt-in travels through the app's defaults
    # domain and is cleared again even when the run fails.
    helper_flag = ["defaults", "write", BUNDLE_ID, "docky.runHelperIntegration", "-bool"]
    run([*helper_flag, "YES" if (ui or only_ui) else "NO"])
    try:
        run(test_args)
    finally:
        run([*helper_flag, "NO"])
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
def verify(
    config: str = typer.Option("Release", help="Which local build to inspect."),
    installed: bool = typer.Option(
        False,
        "--installed",
        help="Inspect /Applications/Docky.app instead of the local build.",
    ),
    allow_dirty: bool = typer.Option(
        False,
        help="Accept a -dirty stamp or a build from an older commit.",
    ),
) -> None:
    """Check signature, identity, versions and provenance of a build.

    For a local Release build this also requires the bundle stamp to match
    HEAD, which is what stops a stale product left behind by a failed
    rebuild from being deployed.
    """
    info = inspect_app(INSTALLED_APP if installed else built_app(config))
    expected = expected_team()
    if expected and info.team != expected:
        raise typer.Exit(f"Signed by team {info.team}, expected {expected}.")

    strict = config.lower() == "release" and not installed
    if info.git_sha is None:
        if strict:
            raise typer.Exit(
                "Bundle has no DockyGitSHA; the build did not finish. Run `build` again."
            )
        logger.warning("Bundle has no DockyGitSHA stamp.")
    elif strict:
        if info.git_sha.endswith("-dirty") and not allow_dirty:
            raise typer.Exit(
                "Bundle was built from a dirty tree. Commit and rebuild, or pass --allow-dirty."
            )
        head = head_sha()
        if head and info.git_sha != head and not allow_dirty:
            raise typer.Exit(
                f"Bundle was built from {info.git_sha}, HEAD is {head}. "
                "Rebuild, or pass --allow-dirty to accept the older build."
            )

    logger.info(
        "Verified {}: version {} build {} sha {} team {} watchdog {}",
        info.path,
        info.version,
        info.build,
        info.git_sha or "-",
        info.team,
        info.watchdog_version,
    )


TCC_DB = Path("/Library/Application Support/com.apple.TCC/TCC.db")
TCC_SERVICES = {
    "kTCCServiceAccessibility": ("Accessibility", True),
    "kTCCServiceScreenCapture": ("Screen Recording", True),
    "kTCCServiceListenEvent": ("Input Monitoring", True),
    "kTCCServiceSystemPolicyAllFiles": ("Full Disk Access", False),
    "kTCCServiceDeveloperTool": ("Developer Tool", False),
    "kTCCServiceAppleEvents": ("Automation", False),
}


def tcc_rows(use_sudo: bool) -> list[tuple[str, str, str, int, bytes]] | None:
    """Read Docky's TCC rows; None when the database cannot be opened."""
    query = (
        "select service, client, datetime(last_modified,'unixepoch','localtime'), "
        "auth_value, hex(csreq) from access where client like 'gt.quintero.Docky%' "
        "order by client, service;"
    )
    cmd = ["sqlite3", "-separator", "\t", str(TCC_DB), query]
    if use_sudo:
        cmd = ["sudo", *cmd]
    proc = subprocess.run(cmd, text=True, capture_output=True, check=False)
    if proc.returncode != 0:
        return None

    rows: list[tuple[str, str, str, int, bytes]] = []
    for line in proc.stdout.splitlines():
        parts = line.split("\t")
        if len(parts) < 5:
            continue
        service, client, modified, auth, blob_hex = parts[:5]
        try:
            blob = bytes.fromhex(blob_hex) if blob_hex.strip() else b""
        except ValueError:
            blob = b""
        try:
            auth_value = int(auth)
        except ValueError:
            auth_value = -1
        rows.append((service, client, modified, auth_value, blob))
    return rows


def requirement_matches(blob: bytes, app_path: Path) -> bool | None:
    """Whether macOS would still apply a stored grant to this bundle."""
    if not blob:
        return None
    with tempfile.NamedTemporaryFile(suffix=".csreq", delete=False) as fh:
        fh.write(blob)
        path = Path(fh.name)
    try:
        proc = subprocess.run(
            ["csreq", "-r", str(path), "-t", str(app_path)],
            text=True, capture_output=True, check=False,
        )
        return proc.returncode == 0
    finally:
        path.unlink(missing_ok=True)


TCC_STATE = Path.home() / "Library" / "Application Support" / "Docky" / "tcc-state.json"


def read_grants(app_path: Path, use_sudo: bool = False) -> list[dict] | None:
    """TCC rows with their decision and whether they still match `app_path`."""
    rows = tcc_rows(use_sudo)
    if rows is None:
        return None

    grants: list[dict] = []
    for service, client, modified, auth_value, blob in rows:
        label, core = TCC_SERVICES.get(service, (service, False))
        grants.append(
            {
                "service": service,
                "label": label,
                "client": client,
                "modified": modified,
                "auth": auth_value,
                "core": core,
                "matches": requirement_matches(blob, app_path),
            }
        )
    return grants


def grant_problems(grants: list[dict]) -> list[str]:
    """Core grants that are denied or no longer match the app."""
    problems: list[str] = []
    for grant in grants:
        if not grant["core"]:
            continue
        if grant["auth"] != 2:
            problems.append(f"{grant['label']} denied")
        elif grant["matches"] is False:
            problems.append(f"{grant['label']} requirement stale")
    return problems


def load_tcc_state() -> dict | None:
    try:
        return json.loads(TCC_STATE.read_text())
    except (OSError, ValueError):
        return None


def save_tcc_state(info: AppInfo, grants: list[dict]) -> None:
    TCC_STATE.parent.mkdir(parents=True, exist_ok=True)
    state = {
        "updated": time.strftime("%Y-%m-%d %H:%M:%S"),
        "version": info.version,
        "requirement": info.requirement,
        "grants": {
            grant["service"]: {"label": grant["label"], "auth": grant["auth"]}
            for grant in grants
        },
    }
    TCC_STATE.write_text(json.dumps(state, indent=2, sort_keys=True) + "\n")


def grant_regressions(info: AppInfo, grants: list[dict]) -> list[str]:
    """Grants recorded as granted that no longer apply.

    The snapshot is only replaced when nothing regressed, so a reset stays
    visible on every later check until it is fixed instead of being
    silently accepted as the new baseline.
    """
    previous = load_tcc_state()
    regressions: list[str] = []
    if previous:
        by_service = {grant["service"]: grant for grant in grants}
        for service, entry in (previous.get("grants") or {}).items():
            if entry.get("auth") != 2:
                continue
            label = entry.get("label") or TCC_SERVICES.get(service, (service, False))[0]
            current = by_service.get(service)
            if current is None:
                regressions.append(f"{label} no longer present")
            elif current["auth"] != 2:
                regressions.append(f"{label} was granted, now denied")
            elif current["matches"] is False:
                regressions.append(f"{label} was granted, now requirement-stale")
        if previous.get("requirement") and previous["requirement"] != info.requirement:
            regressions.append(
                "code requirement changed since the last check, so earlier approvals "
                "may not apply"
            )
    if not regressions:
        save_tcc_state(info, grants)
    return regressions


@app.command()
def permissions(
    sudo: bool = typer.Option(
        False,
        "--sudo",
        help="Read the system TCC database with sudo (Touch ID prompt).",
    ),
    strict: bool = typer.Option(
        False,
        help="Exit non-zero when a core grant is missing or no longer matches.",
    ),
) -> None:
    """Report Docky's TCC grants and whether they still match the installed app.

    A grant survives a rebuild only while the app's designated requirement
    stays the same. This prints each stored grant, its decision, and whether
    the current app still satisfies the stored requirement.
    """
    info = inspect_app(INSTALLED_APP)
    logger.info("Installed {}: version {} team {}", INSTALLED_APP, info.version, info.team)
    logger.info("Designated requirement: {}", info.requirement)

    grants = read_grants(INSTALLED_APP, use_sudo=sudo)
    if grants is None:
        logger.warning("Cannot read {}", TCC_DB)
        logger.info(
            "Manual query: sudo sqlite3 \"{}\" \"select service, client, auth_value, "
            "datetime(last_modified,'unixepoch','localtime') from access where "
            "client like 'gt.quintero.Docky%';\"",
            TCC_DB,
        )
        raise typer.Exit(0)

    for grant in grants:
        decision = {2: "granted", 0: "denied"}.get(grant["auth"], f"auth={grant['auth']}")
        match_text = (
            "matches current app"
            if grant["matches"]
            else ("STALE requirement" if grant["matches"] is False else "no requirement stored")
        )
        logger.info(
            "{:16} {:34} {:8} {} (last modified {})",
            grant["label"],
            grant["client"],
            decision,
            match_text,
            grant["modified"],
        )

    logger.info(
        "Core grants for previews and window control: Accessibility, Screen Recording, "
        "Input Monitoring. Full Disk Access covers user folders."
    )
    # AppleEvents grants live in the per-user TCC database, which SIP hides from
    # scripts; Docky records the outcome of its own Automation requests instead.
    for key, label in (
        ("docky.finderAutomationStatus", "Finder automation"),
        ("docky.systemEventsAutomationStatus", "System Events automation"),
    ):
        proc = subprocess.run(
            ["defaults", "read", BUNDLE_ID, key],
            text=True, capture_output=True, check=False,
        )
        status = proc.stdout.strip() if proc.returncode == 0 else "not determined"
        logger.info("{:28} {}", label, status)

    problems = grant_problems(grants)
    regressions = grant_regressions(info, grants)
    if regressions:
        logger.warning("TCC grant regression: {}", "; ".join(regressions))
        logger.warning(
            "Open System Settings → Privacy & Security and re-enable the affected "
            "entry(ies); granting them again is the only fix."
        )
    else:
        logger.info("Grant snapshot stored in {} for future comparisons.", TCC_STATE)
    if strict and (problems or regressions):
        raise typer.Exit(
            "Missing or stale grants: " + "; ".join(dict.fromkeys(problems + regressions))
        )


def notarize_app(app_path: Path, profile: str = NOTARY_PROFILE) -> None:
    """Submit the signed bundle to Apple's notary service and staple it."""
    logger.info("Notarizing {}", app_path)
    with tempfile.TemporaryDirectory() as tmp:
        zip_path = Path(tmp) / f"{app_path.stem}.zip"
        run(["ditto", "-c", "-k", "--keepParent", str(app_path), str(zip_path)])
        run([
            "xcrun", "notarytool", "submit", str(zip_path),
            "--keychain-profile", profile, "--wait",
        ])
    run(["xcrun", "stapler", "staple", str(app_path)])
    run(["xcrun", "stapler", "validate", str(app_path)])
    run(["spctl", "--assess", "--type", "execute", "-vv", str(app_path)])
    logger.info("Notarized and stapled {}", app_path)


@app.command()
def release(
    config: str = typer.Option("Release", help="Build configuration to release."),
    identity: str = typer.Option(DEFAULT_IDENTITY, help="Signing identity."),
    allow_dirty: bool = typer.Option(
        False,
        help="Accept a build from an uncommitted tree or an older commit.",
    ),
    allow_requirement_change: bool = typer.Option(
        False,
        help="Install a build whose code requirement differs from the installed app.",
    ),
    notarize: bool = typer.Option(
        True,
        "--notarize/--no-notarize",
        help="Notarize and staple the signed build before deploying.",
    ),
) -> None:
    """Build, verify, notarize, deploy and re-verify in one guarded step."""
    build(config=config, identity=identity, clean=False)
    verify(config=config, installed=False, allow_dirty=allow_dirty)
    if notarize:
        notarize_app(built_app(config))
    deploy(
        config=config,
        identity=identity,
        allow_dirty=allow_dirty,
        allow_requirement_change=allow_requirement_change,
    )
    installed = inspect_app(INSTALLED_APP)
    logger.info(
        "Release ready: {} build {} sha {} (watchdog {}). Run `docky.py permissions` "
        "to confirm TCC grants.",
        installed.version,
        installed.build,
        installed.git_sha or "-",
        installed.watchdog_version,
    )


@app.command()
def deploy(
    config: str = typer.Option("Debug", help="Which local build to install."),
    identity: str = typer.Option(DEFAULT_IDENTITY, help="Expected signing identity."),
    allow_dirty: bool = typer.Option(
        False,
        help="Accept a Release build from an uncommitted tree or an older commit.",
    ),
    allow_requirement_change: bool = typer.Option(
        False,
        help="Install a build whose code requirement differs from the installed app.",
    ),
) -> None:
    """Install a local build to /Applications and relaunch it."""
    app_path = built_app(config)
    if not app_path.exists():
        raise typer.Exit(f"No local build at {app_path}; run `build` first.")

    # Refuse anything we would not want to own the TCC grants: unsigned,
    # ad-hoc, version-skewed or (for Release) stale relative to HEAD.
    verify(config=config, installed=False, allow_dirty=allow_dirty)
    info = inspect_app(app_path)

    previous_info: AppInfo | None = None
    if INSTALLED_APP.exists():
        try:
            previous_info = inspect_app(INSTALLED_APP)
        except typer.Exit:
            # A broken installation must not block installing a good build.
            logger.warning("Installed app fails inspection; it will be replaced.")

    # Installing a bundle whose designated requirement differs from the
    # installed one silently invalidates every TCC grant for this bundle id
    # (Accessibility, Screen Recording, Input Monitoring, Full Disk Access).
    # Make that a deliberate act rather than a side effect of, say, pointing
    # the deploy at a build signed by another identity.
    if (
        previous_info
        and previous_info.requirement != info.requirement
        and not allow_requirement_change
    ):
        raise typer.Exit(
            "Refusing to install: the built app's code requirement differs from the "
            "installed app, which would reset Accessibility / Screen Recording / Input "
            "Monitoring / Full Disk Access.\n"
            f"  installed: {previous_info.requirement}\n"
            f"  built:     {info.requirement}\n"
            "Pass --allow-requirement-change only when that reset is intended."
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
    installed_info = inspect_app(INSTALLED_APP)
    if (
        installed_info.version,
        installed_info.build,
        installed_info.git_sha,
    ) != (info.version, info.build, info.git_sha):
        raise typer.Exit(
            "Installed bundle metadata differs from the built one "
            f"({installed_info.version}/{installed_info.build}/{installed_info.git_sha} vs "
            f"{info.version}/{info.build}/{info.git_sha})."
        )

    # TCC matches grants by designated requirement, not by team alone: report
    # the precise thing that decides whether the user must approve again.
    if previous_info and previous_info.requirement != installed_info.requirement:
        logger.warning(
            "Code requirement changed, so macOS will ask once to re-grant "
            "Accessibility / Screen Recording / Automation.\n  before: {}\n  after:  {}",
            previous_info.requirement,
            installed_info.requirement,
        )
    elif previous_info and previous_info.team != installed_info.team:
        logger.warning(
            "TeamIdentifier changed {} -> {}.",
            previous_info.team,
            installed_info.team,
        )
    else:
        logger.info(
            "Installed {} as team {} (requirement unchanged)",
            installed_info.version,
            installed_info.team,
        )

    grants = read_grants(INSTALLED_APP)
    if grants is None:
        logger.debug("TCC database not readable; skipping grant check.")
    else:
        problems = grant_problems(grants)
        regressions = grant_regressions(installed_info, grants)
        if regressions:
            logger.warning(
                "TCC grant regression after deploy: {}. Re-enable the affected entry in "
                "System Settings → Privacy & Security.",
                "; ".join(regressions),
            )
        if problems:
            logger.warning(
                "TCC needs attention: {}. Run `mise run docky:permissions` for details.",
                ", ".join(dict.fromkeys(problems)),
            )
        elif not regressions:
            logger.info(
                "Core TCC grants (Accessibility, Screen Recording, Input Monitoring) still apply."
            )

    launch_and_confirm()


def build_settings_report(log_text: str) -> str:
    """Turn the probe's `settings` log lines into a Markdown report."""
    events: list[str] = []
    for line in log_text.splitlines():
        for marker in ("[settings] ", "[discovery] "):
            if marker in line:
                events.append(line.split(marker, 1)[1])
                break

    def last(prefix: str) -> str | None:
        return next((message for message in reversed(events) if prefix in message), None)

    requested: list[str] = []
    appeared: dict[str, float] = {}
    for message in events:
        requested_match = re.match(r"pane requested (\S+)", message)
        if requested_match and requested_match.group(1) not in requested:
            requested.append(requested_match.group(1))

        appeared_match = re.match(r"(?:SLOW )?pane (\S+) appeared ([\d.]+) ms", message)
        if appeared_match:
            appeared[appeared_match.group(1)] = float(appeared_match.group(2))

    lines = [
        "# Settings timing probe",
        "",
        f"- Generated: {time.strftime('%Y-%m-%d %H:%M:%S')}",
        f"- First window shown: {next((m for m in events if 'window shown created=' in m), 'not captured')}",
        f"- Window prewarmed: {last('window prewarmed') or 'not captured'}",
        f"- Window became key: {last('window became key') or 'not captured'}",
        "",
        "| Pane | Appear |",
        "| --- | --- |",
    ]
    if any("pane profiles appeared" in message for message in events) and "profiles" not in requested:
        lines.append("| profiles | initial (window open) |")

    for pane in requested:
        milliseconds = appeared.get(pane)
        if milliseconds is None:
            lines.append(f"| {pane} | not captured |")
        else:
            flag = " (SLOW)" if milliseconds >= 50 else ""
            lines.append(f"| {pane} | {milliseconds:.2f} ms{flag} |")

    lines += [
        "",
        "## App Icons data",
        "",
        f"- Entries: {last('app icons build entries') or 'not captured'}",
        f"- Theme map: {last('app icons theme map') or 'not captured'}",
        f"- Folder entries: {last('app icons folder entries') or 'not captured'}",
        f"- Snapshot: {last('app icons snapshot') or 'not captured'}",
        f"- Background refresh: {last('background refresh') or 'not captured'}",
        f"- Task total: {last('app icons task total') or 'not captured'}",
        "",
    ]
    return "\n".join(lines)


@app.command()
def settings_probe(
    timeout: int = typer.Option(120, help="Seconds to wait for the probe to finish."),
    keep_logging: bool = typer.Option(
        False,
        help="Leave debug logging enabled after the probe.",
    ),
) -> None:
    """Run the DEBUG Settings probe and write a pane timing report.

    The probe opens Settings, switches through every pane (giving App Icons
    time to finish its catalog load), then quits. Its DockyLog events are
    parsed into ~/Library/Logs/Docky/settings-perf-report.md.
    """
    build(config="Debug", identity=DEFAULT_IDENTITY, clean=False)

    run(["defaults", "write", BUNDLE_ID, "docky.debugLoggingEnabled", "-bool", "YES"])
    run(["defaults", "write", BUNDLE_ID, "docky.logLevel", "-string", "debug"])

    app = built_app("Debug")
    run(["defaults", "write", BUNDLE_ID, "docky.applicationInstallPromptDeferredPath", str(app)])

    log = debug_log_file()
    log.parent.mkdir(parents=True, exist_ok=True)
    log.write_text("")

    quit_docky()
    kill_strays()

    stdout_path = BUILD_DIR / "settings-probe.stdout.log"
    stderr_path = BUILD_DIR / "settings-probe.stderr.log"
    # Launch through LaunchServices, like a real user: a directly executed
    # binary never becomes the active app reliably, so activation timings are
    # meaningless. `open --env` carries the probe flag.
    subprocess.run(
        ["open", "-n", "--env", "DOCKY_SETTINGS_PROBE=1", str(app)],
        check=True,
    )

    probe_pid_pattern = str(app / "Contents/MacOS/Docky")
    deadline = time.monotonic() + timeout
    completed = False
    while time.monotonic() < deadline:
        if "probe complete" in log.read_text(errors="ignore"):
            completed = True
            break
        probe_running = subprocess.run(
            ["pgrep", "-f", probe_pid_pattern],
            text=True, capture_output=True, check=False,
        ).stdout.strip()
        if not probe_running:
            break
        time.sleep(0.5)

    if completed:
        # The probe terminates itself after logging completion; give it a beat.
        time.sleep(1.0)
    subprocess.run(["pkill", "-f", probe_pid_pattern], check=False)

    if not completed:
        logger.warning(
            "Probe did not report completion within {}s; the report may be partial. "
            "See {}",
            timeout,
            stderr_path,
        )

    report_path = log.parent / "settings-perf-report.md"
    report_path.write_text(build_settings_report(log.read_text(errors="ignore")))
    logger.info("Settings timing report: {}", report_path)

    subprocess.run(
        ["defaults", "delete", BUNDLE_ID, "docky.applicationInstallPromptDeferredPath"],
        text=True, capture_output=True, check=False,
    )
    if not keep_logging:
        run(["defaults", "write", BUNDLE_ID, "docky.debugLoggingEnabled", "-bool", "NO"])
        run(["defaults", "write", BUNDLE_ID, "docky.logLevel", "-string", "off"])
    launch_and_confirm()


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
    path_level: list[str] = typer.Option(
        [],
        "--path-level",
        help="Per-component log level override, e.g. compositor=debug or workspace=off. Repeatable.",
    ),
    clear_path_levels: bool = typer.Option(
        False,
        "--clear-path-levels",
        help="Remove all per-component path level overrides.",
    ),
) -> None:
    """Set the debug log file, global level and per-path overrides. Takes effect immediately, no restart."""
    if log_level is None or enable is not None:
        enabled = True if enable is None else enable
        run(["defaults", "write", BUNDLE_ID, "docky.debugLoggingEnabled",
             "-bool", "YES" if enabled else "NO"])
        logger.info("Debug logging {}", "enabled" if enabled else "disabled")
    if log_level is not None:
        run(["defaults", "write", BUNDLE_ID, "docky.logLevel", "-string", log_level.value])
        logger.info("Log level set to {}", log_level.value)
    if clear_path_levels:
        subprocess.run(
            ["defaults", "delete", BUNDLE_ID, "docky.logPathLevels"],
            text=True, capture_output=True, check=False,
        )
        logger.info("Cleared per-path log levels")
    if path_level:
        levels = {level.value for level in LogLevel}
        normalized: list[str] = []
        for raw in path_level:
            text = raw.strip()
            separator = next((i for i, ch in enumerate(text) if ch in "=:"), -1)
            if separator <= 0:
                raise typer.BadParameter(
                    f"Expected path=level, got {raw!r}. Example: compositor=debug"
                )
            path = text[:separator].strip().replace("/", ".")
            level = text[separator + 1 :].strip().lower()
            if not path or level not in levels:
                raise typer.BadParameter(
                    f"Invalid path level {raw!r}. Level must be one of: {', '.join(sorted(levels))}"
                )
            normalized.append(f"{path}={level}")
        value = ",".join(normalized)
        run(["defaults", "write", BUNDLE_ID, "docky.logPathLevels", "-string", value])
        logger.info("Log path levels set to {}", value)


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
    allow_requirement_change: bool = typer.Option(
        False,
        help="Install a build whose code requirement differs from the installed app.",
    ),
) -> None:
    """Build, sign, and deploy in one step."""
    build(config=config, identity=identity, clean=clean)
    deploy(
        config=config,
        identity=identity,
        allow_requirement_change=allow_requirement_change,
    )


UPSTREAM_FEED = "https://getdocky.com/releases/appcast.xml"


@app.command()
def updates(
    enable: bool = typer.Option(False, help="Re-enable Sparkle automatic checks."),
    force: bool = typer.Option(
        False,
        "--force",
        help="Enable checks against the upstream feed even though it would replace this build.",
    ),
) -> None:
    """Toggle Sparkle automatic update checks for the installed app."""
    if enable and not force:
        raise typer.Exit(
            "Refusing to enable automatic updates. The configured feed is "
            f"{UPSTREAM_FEED}, which serves upstream Docky signed by another team. "
            "Installing it changes this app's code requirement and resets Accessibility, "
            "Screen Recording, Input Monitoring and Full Disk Access. Pass --force only "
            "if replacing this build with upstream is intended."
        )
    run(["defaults", "write", BUNDLE_ID, "SUEnableAutomaticChecks",
         "-bool", "YES" if enable else "NO"])
    logger.info("Sparkle automatic checks {}", "enabled" if enable else "disabled")


if __name__ == "__main__":
    app()
