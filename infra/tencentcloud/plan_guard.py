#!/usr/bin/env python3
"""Reject plans outside the short-lived CVM lab's resource boundary."""

import argparse
import json
import sys


LAB_RESOURCES = {
    "tencentcloud_vpc.lab",
    "tencentcloud_subnet.lab",
    "tencentcloud_security_group.lab",
    "tencentcloud_security_group_rule_set.lab",
    "tencentcloud_instance.lab",
}


def validate_plan(plan, mode):
    """Check managed resource actions; never print private plan values."""
    if not isinstance(plan, dict):
        raise ValueError("Expected a JSON plan object.")
    version = plan.get("format_version")
    if not isinstance(version, str) or version.split(".", 1)[0] != "1":
        raise ValueError("Unsupported plan JSON format.")
    if plan.get("errored") is True or plan.get("applyable") is False:
        raise ValueError("Plan did not complete successfully.")
    if plan.get("complete") is False:
        raise ValueError("Plan contains deferred changes.")

    changes = plan.get("resource_changes")
    if not isinstance(changes, list) or not changes:
        raise ValueError("Expected a nonempty resource change list.")
    expected_action = {"create": "create", "destroy": "delete"}.get(mode)
    if expected_action is None:
        raise ValueError("Invalid plan mode.")

    seen = set()
    for resource in changes:
        if not isinstance(resource, dict):
            raise ValueError("Invalid resource change.")
        address = resource.get("address")
        change = resource.get("change")
        if not isinstance(address, str) or address not in LAB_RESOURCES or address in seen:
            raise ValueError("Unexpected or duplicate resource address.")
        if resource.get("mode") != "managed" or resource.get("deposed") is not None:
            raise ValueError("Expected a current managed resource.")
        if resource.get("previous_address", address) != address:
            raise ValueError("Resource moves are outside this lab.")
        if not isinstance(change, dict) or change.get("actions") != [expected_action]:
            raise ValueError("Unexpected action in the selected plan mode.")
        if "importing" in change and change["importing"] is not None:
            raise ValueError("Resource imports are outside this lab.")
        seen.add(address)

    # A fresh create must include the complete lab; destroy may recover from
    # partial creation using only the resources still present in local state.
    if mode == "create" and seen != LAB_RESOURCES:
        raise ValueError("Create plan must contain exactly the five lab resources.")
    return seen


def validate_state(stream):
    addresses = [line.strip() for line in stream if line.strip()]
    if len(addresses) != len(set(addresses)) or not set(addresses) <= LAB_RESOURCES:
        raise ValueError("State contains resources outside the lab.")
    return set(addresses)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("create", "destroy", "state"))
    args = parser.parse_args()
    try:
        resources = (
            validate_state(sys.stdin)
            if args.mode == "state"
            else validate_plan(json.load(sys.stdin), args.mode)
        )
    except (ValueError, TypeError) as error:
        print(f"Lab guard rejected input: {error}", file=sys.stderr)
        return 1
    print(f"Lab {args.mode} guard passed ({len(resources)} resource addresses).")
    return 0


if __name__ == "__main__":
    sys.exit(main())
