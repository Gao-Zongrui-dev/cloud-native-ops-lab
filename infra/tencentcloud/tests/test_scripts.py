"""Exercise the shell workflow with a fake CLI; never contact Tencent Cloud."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


LAB = Path(__file__).resolve().parents[1]
BASH = os.environ.get("LAB_TEST_BASH") or (shutil.which("bash") if os.name != "nt" else None)
RESOURCES = (
    "tencentcloud_vpc.lab",
    "tencentcloud_subnet.lab",
    "tencentcloud_security_group.lab",
    "tencentcloud_security_group_rule_set.lab",
    "tencentcloud_instance.lab",
)

# The fake CLI only records the command and returns local test fixtures.
MOCK_TOFU = """#!/usr/bin/env bash
set -eu
printf '%s\n' "$*" >> calls
case "$1" in
    init|validate) ;;
    workspace) printf 'default\n' ;;
    state) cat state_fixture ;;
    plan)
        for arg in "$@"; do
            case "$arg" in -out=*) touch "${arg#-out=}";; esac
        done
        ;;
    show) cat plan_fixture ;;
    apply)
        if [[ -f terraform.tfstate ]]; then : > state_fixture; fi
        ;;
    *) exit 80 ;;
esac
"""


@unittest.skipUnless(BASH, "Requires a working Bash (set LAB_TEST_BASH on Windows)")
class CloudScriptTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        for name in ("create.sh", "destroy.sh", "plan_guard.py"):
            shutil.copyfile(LAB / name, self.root / name)
        (self.root / "terraform.tfvars").touch()
        (self.root / "state_fixture").touch()
        todo = self.root / "bin"
        todo.mkdir()
        for name, script in (
            ("tofu", MOCK_TOFU),
            ("python3", '#!/usr/bin/env bash\nexec python "$@"\n'),
        ):
            # Linux runners already supply python3. The shim is only needed
            # when using Git Bash with a Windows Python executable.
            if name == "python3" and os.name != "nt":
                continue
            path = todo / name
            path.write_text(script, encoding="utf-8", newline="\n")
            path.chmod(0o700)
        self.environment = os.environ.copy()
        self.environment["PATH"] = str(todo) + os.pathsep + self.environment["PATH"]

    def plan(self, action, addresses=RESOURCES):
        plan = {
            "format_version": "1.2",
            "resource_changes": [
                {"address": addr, "mode": "managed", "change": {"actions": [action]}}
                for addr in addresses
            ],
        }
        (self.root / "plan_fixture").write_text(json.dumps(plan), encoding="utf-8")

    def run_script(self, *arguments, confirmation=""):
        return subprocess.run(
            [BASH, *arguments], cwd=self.root, env=self.environment,
            # Send LF explicitly; Windows text mode can translate it to CRLF.
            input=confirmation.encode("utf-8"), capture_output=True, timeout=30,
        )

    def calls(self):
        path = self.root / "calls"
        return path.read_text(encoding="utf-8").splitlines() if path.exists() else []

    def assert_no_apply(self):
        self.assertFalse(any(command.startswith("apply ") for command in self.calls()))

    def assert_plan_removed(self):
        self.assertEqual(list(self.root.rglob("*.tfplan")), [])

    def test_default_mode_only_plans(self):
        self.plan("create")
        result = self.run_script("create.sh")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assert_no_apply()
        self.assert_plan_removed()

    def test_valid_create_still_needs_confirmation(self):
        self.plan("create")
        result = self.run_script("create.sh", "apply", confirmation="no\n")
        self.assertNotEqual(result.returncode, 0)
        self.assert_no_apply()
        self.assert_plan_removed()

    def test_confirmed_create_applies_saved_plan(self):
        self.plan("create")
        result = self.run_script("create.sh", "apply", confirmation="CREATE-LAB\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(any(command.startswith("apply -input=false .private/create.") for command in self.calls()))
        self.assert_plan_removed()

    def test_invalid_plan_prevents_apply(self):
        self.plan("update")
        result = self.run_script("create.sh", "apply", confirmation="CREATE-LAB\n")
        self.assertNotEqual(result.returncode, 0)
        self.assert_no_apply()
        self.assert_plan_removed()

    def test_populated_state_prevents_new_plan(self):
        (self.root / "terraform.tfstate").touch()
        (self.root / "state_fixture").write_text(RESOURCES[0] + "\n", encoding="utf-8")
        self.plan("create")
        result = self.run_script("create.sh", "apply", confirmation="CREATE-LAB\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(any(command.startswith("plan ") for command in self.calls()))
        self.assert_no_apply()

    def test_destroy_rejects_unrelated_state(self):
        (self.root / "terraform.tfstate").touch()
        (self.root / "state_fixture").write_text("tencentcloud_instance.other\n", encoding="utf-8")
        self.plan("delete")
        result = self.run_script("destroy.sh", confirmation="DESTROY-LAB\n")
        self.assertNotEqual(result.returncode, 0)
        self.assert_no_apply()

    def test_partial_destroy_retains_backup_and_applies_saved_plan(self):
        (self.root / "terraform.tfstate").write_text("private-state-fixture", encoding="utf-8")
        (self.root / "state_fixture").write_text(RESOURCES[0] + "\n", encoding="utf-8")
        self.plan("delete", RESOURCES[:1])
        result = self.run_script("destroy.sh", confirmation="DESTROY-LAB\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertTrue(any(command.startswith("apply -input=false .private/destroy.") for command in self.calls()))
        backups = list((self.root / ".private").glob("state.*.tfstate"))
        self.assertEqual(len(backups), 1)
        self.assertEqual(backups[0].read_text(encoding="utf-8"), "private-state-fixture")
        self.assert_plan_removed()


if __name__ == "__main__":
    unittest.main()
