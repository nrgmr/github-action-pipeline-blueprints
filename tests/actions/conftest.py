"""Run the Cloud Run release scripts (.github/actions/**/*.sh) against stub CLIs.

Each test writes rules for the stub `gh` and `gcloud`: the first rule whose regex matches the
joined arguments prints its stdout and exits with its code. Every call is logged, so a test can
check what the script did (a tag created, a status posted, the traffic moved).
"""

import json
import os
import stat
import subprocess
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[2]
ACTIONS = ROOT / ".github" / "actions"

STUB = """#!/usr/bin/env python3
import json, os, re, sys
args = " ".join(sys.argv[1:])
name = os.path.basename(sys.argv[0])
with open(os.environ["STUB_LOG"], "a") as log:
    log.write(json.dumps([name] + sys.argv[1:]) + "\\n")
for rule in json.load(open(os.environ["STUB_RULES"]))[name]:
    if re.search(rule["match"], args):
        sys.stdout.write(rule.get("stdout", ""))
        sys.exit(rule.get("exit", 0))
sys.exit(0)
"""


class Run:
    def __init__(self, result, tmp: Path):
        self.code = result.returncode
        self.stdout = result.stdout
        self.stderr = result.stderr
        self.output = dict(
            line.split("=", 1) for line in (tmp / "output").read_text().splitlines() if "=" in line
        )
        self.summary = (tmp / "summary").read_text()
        self.calls = [json.loads(line) for line in (tmp / "calls").read_text().splitlines()]

    def called(self, *words: str) -> list[list[str]]:
        return [c for c in self.calls if all(any(w in a for a in c) for w in words)]


@pytest.fixture
def run_script(tmp_path: Path):
    bin_dir = tmp_path / "bin"
    bin_dir.mkdir()
    for name in ("gh", "gcloud"):
        path = bin_dir / name
        path.write_text(STUB)
        path.chmod(path.stat().st_mode | stat.S_IEXEC)

    def run(script: str, env: dict[str, str], gh=(), gcloud=()) -> Run:
        for name in ("output", "summary", "calls"):
            (tmp_path / name).write_text("")
        rules = tmp_path / "rules.json"
        rules.write_text(json.dumps({"gh": list(gh), "gcloud": list(gcloud)}))
        full_env = {
            "PATH": f"{bin_dir}:{os.environ['PATH']}",
            "STUB_RULES": str(rules),
            "STUB_LOG": str(tmp_path / "calls"),
            "GITHUB_OUTPUT": str(tmp_path / "output"),
            "GITHUB_STEP_SUMMARY": str(tmp_path / "summary"),
            "REPO": "org/app",
            "RUN_URL": "https://run",
            **env,
        }
        result = subprocess.run(
            ["bash", str(ACTIONS / script)], env=full_env, capture_output=True, text=True
        )
        return Run(result, tmp_path)

    return run
