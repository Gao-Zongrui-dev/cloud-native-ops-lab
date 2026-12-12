"""Exercise the lab guard without OpenTofu, cloud credentials or API calls."""

import json
import subprocess
import sys
import unittest
from pathlib import Path


GUARD = Path(__file__).resolve().parents[1] / "plan_guard.py"
ADDRESSES = (
    "tencentcloud_vpc.lab",
    "tencentcloud_subnet.lab",
    "tencentcloud_security_group.lab",
    "tencentcloud_security_group_rule_set.lab",
    "tencentcloud_instance.lab",
)


def resource(address, action):
    return {"address": address, "mode": "managed", "change": {"actions": [action]}}


def plan(action, addresses=ADDRESSES):
    return {
        "format_version": "1.2",
        "applyable": True,
        "complete": True,
        "errored": False,
        "resource_changes": [resource(address, action) for address in addresses],
    }


def invoke(mode, payload):
    return subprocess.run(
        [sys.executable, str(GUARD), mode],
        input=payload,
        text=True,
        capture_output=True,
        timeout=10,
    )


class PlanGuardTests(unittest.TestCase):
    def assert_plan_accepted(self, mode, value, count):
        result = invoke(mode, json.dumps(value))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"{count} resource addresses", result.stdout)

    def assert_plan_rejected(self, mode, value):
        result = invoke(mode, json.dumps(value))
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Lab guard rejected input:", result.stderr)

    def test_fresh_create_requires_exactly_all_five_resources(self):
        self.assert_plan_accepted("create", plan("create", ADDRESSES[::-1]), 5)
        self.assert_plan_rejected("create", plan("create", ADDRESSES[:-1]))
        self.assert_plan_rejected("create", plan("create", ()))

    def test_destroy_accepts_complete_or_partial_lab(self):
        # A failed create may leave only some of the resources in state.
        self.assert_plan_accepted("destroy", plan("delete"), 5)
        self.assert_plan_accepted("destroy", plan("delete", ADDRESSES[:2]), 2)
        self.assert_plan_rejected("destroy", plan("delete", ()))

    def test_extra_or_duplicate_addresses_are_not_allowed(self):
        for mode, action in (("create", "create"), ("destroy", "delete")):
            for extra in ("tencentcloud_instance.other", ADDRESSES[0]):
                with self.subTest(mode=mode, extra=extra):
                    self.assert_plan_rejected(mode, plan(action, (*ADDRESSES, extra)))

    def test_updates_replacements_and_wrong_actions_are_not_allowed(self):
        for mode, action in (("create", "create"), ("destroy", "delete")):
            for invalid in (["update"], ["delete", "create"], ["create", "delete"],
                            ["no-op"], ["read"], ["delete" if action == "create" else "create"]):
                with self.subTest(mode=mode, actions=invalid):
                    value = plan(action)
                    value["resource_changes"][0]["change"]["actions"] = invalid
                    self.assert_plan_rejected(mode, value)

    def test_data_deposed_moved_and_imported_resources_are_rejected(self):
        for extra in ({"mode": "data"}, {"deposed": "prior-instance"},
                      {"previous_address": "tencentcloud_vpc.other"},
                      {"change": {"actions": ["create"], "importing": {"id": "fixture"}}}):
            with self.subTest(extra=extra):
                value = plan("create")
                value["resource_changes"][0].update(extra)
                self.assert_plan_rejected("create", value)

    def test_missing_or_invalid_plan_metadata_is_rejected(self):
        for extra in ({"format_version": None}, {"format_version": "2.0"},
                      {"errored": True}, {"applyable": False}, {"complete": False},
                      {"resource_changes": None}, {"resource_changes": [None]}):
            with self.subTest(extra=extra):
                value = plan("create")
                value.update(extra)
                self.assert_plan_rejected("create", value)
        self.assert_plan_rejected("create", [])
        self.assert_plan_rejected("destroy", {})
        result = invoke("create", '{"resource_changes":')
        self.assertNotEqual(result.returncode, 0)

    def test_guard_output_does_not_expose_plan_values(self):
        value = plan("create")
        marker = "example-private-plan-value"
        value["resource_changes"][0]["change"]["after"] = {"private_value": marker}
        accepted = invoke("create", json.dumps(value))
        self.assertEqual(accepted.returncode, 0, accepted.stderr)
        self.assertNotIn(marker, accepted.stdout + accepted.stderr)
        value["resource_changes"][0]["change"]["actions"] = ["update"]
        rejected = invoke("create", json.dumps(value))
        self.assertNotEqual(rejected.returncode, 0)
        self.assertNotIn(marker, rejected.stdout + rejected.stderr)


class StateGuardTests(unittest.TestCase):
    def test_empty_and_partial_lab_state_are_accepted(self):
        for addresses in ((), ADDRESSES[:2], ADDRESSES):
            with self.subTest(addresses=addresses):
                result = invoke("state", "\n".join(addresses) + "\n")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn(f"{len(addresses)} resource addresses", result.stdout)

    def test_extra_or_duplicate_state_address_is_rejected(self):
        for extra in ("module.other.tencentcloud_instance.lab", ADDRESSES[0]):
            with self.subTest(extra=extra):
                result = invoke("state", "\n".join((*ADDRESSES, extra)))
                self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
