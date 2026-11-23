"""Keep Godot test, export and LAN peer logs under the workspace's tmp directory."""

import argparse
import os
from pathlib import Path
import re
import subprocess
from uuid import uuid4


REPO_ROOT = Path(__file__).resolve().parents[2]
COURSE_PROJECT = REPO_ROOT.parent
WORKSPACE = (
    COURSE_PROJECT
    if COURSE_PROJECT.name == "blizzard-warcraft3" and COURSE_PROJECT.parent.name == "projects"
    else REPO_ROOT
)
LOG_CATEGORIES = {
    "test": "godot-tests",
    "package": "windows-packaging",
    "bots": "lan-bots",
}


def new_log_dir(kind: str, run_name: str, role: str | None = None) -> Path:
    root = WORKSPACE / "tmp" / LOG_CATEGORIES[kind] / run_name
    if role:
        root /= role
    logs = root / f"run-{uuid4().hex}"
    logs.mkdir(parents=True)
    return logs


def path_component(value: str) -> str:
    if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]*", value):
        raise argparse.ArgumentTypeError("use letters, digits, hyphens and underscores")
    if re.fullmatch(r"(?i:con|prn|aux|nul|com[1-9]|lpt[1-9])", value):
        raise argparse.ArgumentTypeError("this name is reserved on Windows")
    return value


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    reserve = commands.add_parser("new-test-dir", help="reserve an isolated directory for a test suite")
    reserve.add_argument("suite", type=path_component)
    run = commands.add_parser("run", help="start Godot or an exported game and record both logs")
    run.add_argument("--godot", required=True, help="Godot console executable or exported game.exe")
    run.add_argument("--kind", choices=LOG_CATEGORIES, required=True)
    run.add_argument("--name", type=path_component, required=True)
    run.add_argument("--role", choices=("host", "guest"))
    run.add_argument("arguments", nargs=argparse.REMAINDER)
    args = parser.parse_args()

    if args.command == "new-test-dir":
        print(new_log_dir("test", args.suite))
        return 0

    if (args.kind == "bots") != (args.role is not None):
        parser.error("--role is required for bots and applies only to bots")
    if not args.arguments or args.arguments[0] != "--":
        parser.error("pass the Godot arguments after --")
    godot_args = args.arguments[1:]
    engine_args = godot_args[:godot_args.index("--")] if "--" in godot_args else godot_args
    if any(arg == "--log-file" or arg.startswith("--log-file=") for arg in engine_args):
        parser.error("this launcher sets --log-file automatically")

    logs = new_log_dir(args.kind, args.name, args.role)
    print(f"Godot logs: {logs}", flush=True)
    command = [args.godot, "--log-file", str(logs / "godot.engine.log"), *godot_args]
    with (logs / "godot.console.log").open("xb") as console:
        return subprocess.run(
            command,
            stdout=console,
            stderr=subprocess.STDOUT,
            creationflags=subprocess.CREATE_NO_WINDOW if os.name == "nt" else 0,
        ).returncode


if __name__ == "__main__":
    raise SystemExit(main())
