from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CHECK_PHASE = [sys.executable, "-m", "unittest", "discover", "-s", "tests", "-v"]
SCHEMA_CHECK = [sys.executable, "-m", "unittest", "tests.test_schemas", "-v"]
IGNORE = shutil.ignore_patterns(
    ".git",
    "__pycache__",
    "result",
    "build",
    "dist",
    "*.egg-info",
    ".direnv",
)


def flake_text() -> str:
    return (ROOT / "flake.nix").read_text(encoding="utf-8")


def check_block(marker: str) -> str:
    text = flake_text()
    start = text.index(marker)
    return text[start : start + 400]


def copy_tree(destination: Path) -> None:
    shutil.copytree(ROOT, destination, ignore=IGNORE, dirs_exist_ok=True)
    for path in destination.rglob("*"):
        if path.is_symlink():
            path.unlink()
        elif path.is_dir():
            path.chmod(0o755)
        else:
            path.chmod(0o644)


def run(
    command, cwd: Path, pythonpath: str | None = None
) -> subprocess.CompletedProcess:
    env = dict(os.environ)
    env.pop("OJUNY_CI_MANIFEST", None)
    env["PYTHONNOUSERSITE"] = "1"
    if pythonpath is None:
        env.pop("PYTHONPATH", None)
    else:
        env["PYTHONPATH"] = pythonpath
    return subprocess.run(
        command,
        cwd=cwd,
        text=True,
        capture_output=True,
        env=env,
    )


def combined(result: subprocess.CompletedProcess) -> str:
    return result.stdout + result.stderr


def break_test(path: Path, assertion: str) -> None:
    source = path.read_text(encoding="utf-8")
    path.write_text(
        source.replace(assertion, "self.assertEqual(1, 2)"),
        encoding="utf-8",
    )


def drop_schema_title(path: Path) -> None:
    data = json.loads(path.read_text(encoding="utf-8"))
    del data["title"]
    path.write_text(json.dumps(data), encoding="utf-8")


class CompilerBuilderTests(unittest.TestCase):
    # INVENTORY: flake.2.1
    def test_package_declares_the_console_script(self):
        pyproject = (ROOT / "pyproject.toml").read_text(encoding="utf-8")
        self.assertIn('ojuny-ci = "ojuny_ci.cli:main"', pyproject)
        body = flake_text()
        self.assertIn('pname = "ojuny-ci"', body)
        self.assertIn("/bin/ojuny-ci", body)

    # INVENTORY: flake.2.4
    def test_package_build_fails_on_a_failing_unit_test(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            copy_tree(root)
            break_test(
                root / "tests" / "test_manifest.py",
                'self.assertEqual(manifest.names(), ("alpha", "beta"))',
            )
            result = run(CHECK_PHASE, root, str(root / "src"))
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("FAIL: test_load_valid", combined(result))

    # INVENTORY: flake.5.1
    def test_runner_check_phase_succeeds(self):
        result = run(CHECK_PHASE, ROOT, str(ROOT / "src"))
        self.assertEqual(result.returncode, 0, combined(result))

    # INVENTORY: flake.5.3
    def test_aggregate_fails_when_the_runner_check_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            copy_tree(root)
            break_test(
                root / "tests" / "test_cli.py",
                'self.assertIn("checks.x86_64-linux.alpha", stream.getvalue())',
            )
            result = run(CHECK_PHASE, root, str(root / "src"))
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("FAIL: test_dry_run", combined(result))
            self.assertIn(".runner", check_block('runCommand "check-ojuny-ci"'))

    # INVENTORY: flake.6.1
    def test_schemas_check_succeeds_and_touches_out(self):
        result = run(SCHEMA_CHECK, ROOT)
        self.assertEqual(result.returncode, 0, combined(result))
        self.assertIn("test_schemas", combined(result))
        block = check_block('runCommand "check-schemas"')
        self.assertIn("touch $out", block)

    # INVENTORY: flake.6.2
    def test_schemas_check_runs_only_schema_tests(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            copy_tree(root)
            break_test(
                root / "tests" / "test_cli.py",
                'self.assertIn("checks.x86_64-linux.alpha", stream.getvalue())',
            )
            result = run(SCHEMA_CHECK, root)
            self.assertEqual(result.returncode, 0, combined(result))
            log = combined(result)
            self.assertIn("test_schemas", log)
            self.assertNotIn("test_cli", log)

    # INVENTORY: flake.6.3
    def test_schemas_check_fails_when_a_schema_loses_its_title(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            copy_tree(root)
            drop_schema_title(root / "schemas" / "runner-result.schema.json")
            result = run(SCHEMA_CHECK, root)
            self.assertNotEqual(result.returncode, 0)
            log = combined(result)
            self.assertIn("test_schemas_are_json_objects", log)
            self.assertIn("AssertionError", log)

    # INVENTORY: flake.7.1
    def test_aggregate_succeeds_when_both_checks_succeed(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            copy_tree(root)
            schema_result = run(SCHEMA_CHECK, root)
            self.assertEqual(schema_result.returncode, 0, combined(schema_result))
            runner_result = run(CHECK_PHASE, root, str(root / "src"))
            self.assertEqual(runner_result.returncode, 0, combined(runner_result))
            block = check_block('runCommand "check-ojuny-ci"')
            self.assertIn(".runner", block)
            self.assertIn(".schemas", block)
            self.assertIn("touch $out", block)

    # INVENTORY: flake.7.2
    def test_aggregate_fails_when_a_referenced_check_fails(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            copy_tree(root)
            drop_schema_title(root / "schemas" / "runner-result.schema.json")
            result = run(SCHEMA_CHECK, root)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(".schemas", check_block('runCommand "check-ojuny-ci"'))

    # INVENTORY: flake.10.1
    def test_check_phase_needs_the_precheck_export(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            copy_tree(root)
            flake = root / "flake.nix"
            text = flake.read_text(encoding="utf-8")
            precheck = (
                "            preCheck = ''\n"
                '              export PYTHONPATH="$PWD/src"\n'
                "            '';\n"
            )
            self.assertIn(precheck, text)
            flake.write_text(text.replace(precheck, ""), encoding="utf-8")
            result = run(CHECK_PHASE, root)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("ModuleNotFoundError", combined(result))

    # INVENTORY: flake.10.3
    def test_check_phase_discovers_every_test_module(self):
        result = run(CHECK_PHASE, ROOT, str(ROOT / "src"))
        self.assertEqual(result.returncode, 0, combined(result))
        log = combined(result)
        for module in (
            "test_cli",
            "test_manifest",
            "test_output",
            "test_runner",
            "test_schemas",
        ):
            self.assertIn(module, log)

    # INVENTORY: covmatrix.17.3
    def test_schemas_check_runs_the_schema_test_in_ci(self):
        result = run(SCHEMA_CHECK, ROOT)
        self.assertEqual(result.returncode, 0, combined(result))
        log = combined(result)
        self.assertIn("test_schemas", log)
        self.assertNotIn("test_cli", log)


if __name__ == "__main__":
    unittest.main()
