#!/usr/bin/env python3
"""Package a tested CI image and deploy the selected bundle to the kind lab."""

import argparse
import hashlib
import json
import os
import re
import socket
import subprocess
import sys
import tarfile
import time
from pathlib import Path, PurePosixPath


CLUSTER = "cloud-ops-lab"
CONTEXT = "kind-cloud-ops-lab"
NAMESPACE = "cloud-ops"
DEPLOYMENT = "deployment/cloud-ops-lab"
SERVICE_PROXY = "/api/v1/namespaces/cloud-ops/services/cloud-ops-lab:http/proxy"


def run(*command, timeout=30):
    result = subprocess.run(command, capture_output=True, text=True, timeout=timeout)
    if result.returncode:
        raise RuntimeError(f"{command[0]} failed: {result.stderr.strip() or result.stdout.strip()}")
    return result.stdout.strip()


def image_reference(commit, run_id, attempt):
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("A full 40-character Git commit SHA is required.")
    if not re.fullmatch(r"[1-9][0-9]*", run_id) or not re.fullmatch(r"[1-9][0-9]*", attempt):
        raise ValueError("Run ID and run attempt must be positive integers.")
    return f"cloud-ops-lab:sha-{commit}-{run_id}-{attempt}"


def sha256_file(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def inspect_image(image, commit):
    info = json.loads(run("docker", "image", "inspect", image))[0]
    labels = info["Config"].get("Labels") or {}
    if labels.get("org.opencontainers.image.revision") != commit:
        raise ValueError("Image revision label does not match the selected commit.")
    if (info["Os"], info["Architecture"]) != ("linux", "amd64"):
        raise ValueError("The lab requires a linux/amd64 image.")
    return info["Id"]


def archive_path(name):
    path = PurePosixPath(name)
    if (
        not name
        or path.is_absolute()
        or ".." in path.parts
        or "\\" in name
        or re.match(r"^[A-Za-z]:", path.as_posix())
    ):
        raise ValueError(f"Unsafe archive path: {name!r}")
    return path.as_posix()


def archive_image_id(archive, image, commit):
    # Docker's image store can report an index digest or a configuration
    # digest. The exported configuration digest is stable across both stores.
    with tarfile.open(archive, "r:") as bundle:
        # Check the outer Docker archive before handing it to kind. Layer tar
        # files remain opaque, but their outer entries must be ordinary files.
        members = {}
        for member in bundle:
            name = archive_path(member.name)
            if name in members or not (member.isfile() or member.isdir()):
                raise ValueError(f"Unsafe or duplicate archive entry: {member.name!r}")
            members[name] = member

        def regular_member(name):
            member = members.get(archive_path(name))
            if member is None or not member.isfile():
                raise ValueError(f"Missing regular archive member: {name!r}")
            return member

        def read_member(name):
            member = regular_member(name)
            with bundle.extractfile(member) as stream:
                return stream.read()

        entries = json.loads(read_member("manifest.json"))
        if not isinstance(entries, list) or len(entries) != 1 or not isinstance(entries[0], dict):
            raise ValueError("The archive must contain only the selected release image.")
        tags = entries[0].get("RepoTags")
        if not isinstance(tags, list) or not tags or any(
            tag not in (image, f"docker.io/library/{image}") for tag in tags
        ):
            raise ValueError("The archive must contain only the selected release image.")
        config_name = entries[0].get("Config")
        if not isinstance(config_name, str):
            raise ValueError("Missing image configuration path.")
        layers = entries[0].get("Layers")
        if not isinstance(layers, list) or not layers or not all(isinstance(layer, str) for layer in layers):
            raise ValueError("Invalid image layer paths.")
        for layer in layers:
            regular_member(layer)
        config_bytes = read_member(config_name)
        config = json.loads(config_bytes)
        if config.get("config", {}).get("Labels", {}).get("org.opencontainers.image.revision") != commit:
            raise ValueError("Archive image revision label does not match the selected commit.")
        if (config["os"], config["architecture"]) != ("linux", "amd64"):
            raise ValueError("The archive requires a linux/amd64 image.")
    return "sha256:" + hashlib.sha256(config_bytes).hexdigest()


def package(directory):
    commit = os.environ["GITHUB_SHA"]
    run_id = os.environ["GITHUB_RUN_ID"]
    attempt = os.environ["GITHUB_RUN_ATTEMPT"]
    image = image_reference(commit, run_id, attempt)
    if image != os.environ["RELEASE_IMAGE"]:
        raise ValueError("CI image reference does not match the selected run.")
    archive = directory / "image.tar"
    manifest = {
        "commit": commit,
        "run_id": run_id,
        "run_attempt": attempt,
        "image": image,
        "ci_image_id": inspect_image(image, commit),
        "image_id": archive_image_id(archive, image, commit),
        "archive_sha256": sha256_file(archive),
    }
    (directory / "release.json").write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(manifest, indent=2))


def verify_bundle(directory, commit, run_id, attempt):
    image = image_reference(commit, run_id, attempt)
    manifest = json.loads((directory / "release.json").read_text(encoding="utf-8"))
    if not isinstance(manifest, dict):
        raise ValueError("A release manifest must be a JSON object.")
    expected = {"commit": commit, "run_id": run_id, "run_attempt": attempt, "image": image}
    if any(manifest.get(key) != value for key, value in expected.items()):
        raise ValueError("Bundle metadata does not match the commit and run selected by the operator.")
    image_id = manifest.get("image_id")
    if not isinstance(image_id, str) or not re.fullmatch(r"sha256:[0-9a-f]{64}", image_id):
        raise ValueError("Invalid image ID in the release manifest.")
    archive = directory / "image.tar"
    if sha256_file(archive) != manifest.get("archive_sha256"):
        raise ValueError("Image archive checksum mismatch.")
    if archive_image_id(archive, image, commit) != manifest["image_id"]:
        raise ValueError("Archive configuration digest does not match the release manifest.")
    print(f"Bundle integrity verified: {image}", flush=True)
    return manifest


def kubectl(*arguments, timeout=30):
    return run("kubectl", "--context", CONTEXT, "--namespace", NAMESPACE, *arguments, timeout=timeout)


def deployment():
    return json.loads(kubectl("get", DEPLOYMENT, "-o", "json"))


def application_state(resource):
    containers = resource["spec"]["template"]["spec"]["containers"]
    container = next(item for item in containers if item["name"] == "api")
    version = next(item["value"] for item in container.get("env", []) if item["name"] == "APP_VERSION")
    return container["image"], version


def wait_rollout():
    print(kubectl("rollout", "status", DEPLOYMENT, "--timeout=120s", timeout=140), flush=True)


def verify_service(expected_version):
    # Use the authenticated API server proxy. No new host port or firewall rule
    # is required, and the checks still reach the application's HTTP endpoints.
    last_error = ""
    for attempt in range(6):
        try:
            responses = [
                json.loads(kubectl("get", "--raw", f"{SERVICE_PROXY}/{path}", "--request-timeout=5s"))
                for path in ("health", "", "version")
            ]
            expected = [
                {"status": "ok"},
                {"service": "cloud-ops-lab", "version": expected_version},
                {"version": expected_version},
            ]
            if responses == expected:
                print(f"HTTP checks passed: {json.dumps(responses)}", flush=True)
                return
            last_error = f"unexpected HTTP response: {responses!r}"
        except (RuntimeError, subprocess.TimeoutExpired, ValueError) as error:
            last_error = str(error)
        if attempt < 5:
            time.sleep(2)
    raise RuntimeError(f"Service verification failed: {last_error}")


def report_running_image(image):
    pods = json.loads(kubectl("get", "pods", "-l", "app.kubernetes.io/name=cloud-ops-lab", "-o", "json"))
    active = [pod for pod in pods["items"] if not pod["metadata"].get("deletionTimestamp")]
    if len(active) != 1:
        raise RuntimeError("Expected one active app Pod after rollout.")
    status = next(item for item in active[0]["status"]["containerStatuses"] if item["name"] == "api")
    if not status["ready"] or status["image"] not in (image, f"docker.io/library/{image}") or not status["imageID"]:
        raise RuntimeError("The app container is not Ready on the selected image.")
    # Kubernetes may expose a manifest digest in imageID, depending on the
    # runtime. Keep it alongside the separately verified configuration digest.
    print(f"Pod: {active[0]['metadata']['name']}; runtime imageID: {status['imageID']}", flush=True)


def deploy(directory, manifest):
    image = manifest["image"]
    commit = manifest["commit"]
    image_id = manifest["image_id"]
    kubectl("get", "node", f"{CLUSTER}-control-plane")
    wait_rollout()
    before = deployment()
    if before["spec"].get("replicas", 1) != 1:
        raise RuntimeError("This release script expects the single-replica project Deployment.")
    previous_image, previous_version = application_state(before)
    revision = before["metadata"]["annotations"]["deployment.kubernetes.io/revision"]
    if before["spec"].get("revisionHistoryLimit", 10) < 1:
        raise RuntimeError("Retain at least one Kubernetes revision before releasing.")
    print(f"Previous revision: {revision}; image: {previous_image}; APP_VERSION: {previous_version}", flush=True)
    verify_service(previous_version)

    # Load the CI archive directly into kind, without duplicating it in the
    # host image store. Reusing a tag is allowed only for the same image ID.
    node = f"{CLUSTER}-control-plane"
    qualified_image = f"docker.io/library/{image}"
    image_list = json.loads(run("docker", "exec", node, "crictl", "images", "-o", "json"))
    previous_ids = [
        item["id"]
        for item in image_list["images"]
        if qualified_image in (item.get("repoTags") or [])
    ]
    if previous_ids and previous_ids != [image_id]:
        raise ValueError("The selected tag already refers to a different image on the kind node.")
    if not previous_ids:
        print(run("kind", "load", "image-archive", str(directory / "image.tar"), "--name", CLUSTER, timeout=180))
    loaded = json.loads(run("docker", "exec", node, "crictl", "inspecti", qualified_image))
    if loaded["status"]["id"] != image_id:
        raise ValueError("The loaded image does not match the tested CI image configuration digest.")
    print(f"Kind image verified: {image_id}", flush=True)

    current = deployment()
    if current["spec"]["template"] != before["spec"]["template"]:
        raise RuntimeError("Deployment template changed during preparation. Stop and review the live revision.")
    desired = (image, commit)
    if application_state(current) == desired:
        verify_service(commit)
        report_running_image(image)
        print("Selected release is already deployed.")
        return

    # Change the image and APP_VERSION together to create one Deployment revision.
    # resourceVersion prevents overwriting a Deployment that changed meanwhile.
    patch = {
        "metadata": {"resourceVersion": current["metadata"]["resourceVersion"]},
        "spec": {"template": {
            "metadata": {"annotations": {"cloud-ops-project/image-id": image_id}},
            "spec": {"containers": [{
                "name": "api",
                "image": image,
                "imagePullPolicy": "Never",
                "env": [{"name": "APP_VERSION", "value": commit}],
            }]},
        }},
    }
    try:
        print(kubectl("patch", DEPLOYMENT, "--type=strategic", "-p", json.dumps(patch)))
        wait_rollout()
        if application_state(deployment()) != desired:
            raise RuntimeError("Deployment changed before the verification completed.")
        verify_service(commit)
        report_running_image(image)
    except (Exception, KeyboardInterrupt):
        # Roll back only our own attempted release. A failed API request may
        # have been accepted by the server before the connection was lost.
        try:
            if application_state(deployment()) == desired:
                print(f"Release failed; restoring revision {revision}.", file=sys.stderr, flush=True)
                print(kubectl("rollout", "undo", DEPLOYMENT, f"--to-revision={revision}"))
                wait_rollout()
                if application_state(deployment()) != (previous_image, previous_version):
                    raise RuntimeError("Rollback did not restore the previous image and version.")
                verify_service(previous_version)
                print("Previous release restored.", file=sys.stderr)
            else:
                print("Release was not applied or another change occurred; review the live Deployment.", file=sys.stderr)
        except (Exception, KeyboardInterrupt) as rollback_error:
            print(f"Rollback could not be verified: {rollback_error}. Inspect the live Deployment.", file=sys.stderr)
        raise

    print(f"Release verified: {image}; APP_VERSION={commit}; image ID={image_id}", flush=True)


def deploy_on_node(directory, commit, run_id, attempt):
    if socket.gethostname().split(".")[0] != "cloud-ops-node1":
        raise RuntimeError("Run this command on cloud-ops-node1 as the project operator.")
    import fcntl

    lock = Path.home() / "cloud-ops-lab" / ".release.lock"
    with lock.open("a", encoding="utf-8") as stream:
        try:
            fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise RuntimeError("A release is already running on this host.") from error
        if CLUSTER not in run("kind", "get", "clusters").splitlines():
            raise RuntimeError(f"Project kind cluster {CLUSTER!r} was not found.")
        manifest = verify_bundle(directory, commit, run_id, attempt)
        deploy(directory, manifest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    package_parser = commands.add_parser("package", help="write the manifest for a tested CI image")
    package_parser.add_argument("directory", type=Path)
    deploy_parser = commands.add_parser("deploy", help="verify and deploy a selected CI bundle")
    deploy_parser.add_argument("directory", type=Path)
    deploy_parser.add_argument("--commit", required=True, help="full Git commit SHA")
    deploy_parser.add_argument("--run-id", required=True, help="GitHub Actions run ID")
    deploy_parser.add_argument("--run-attempt", required=True, help="attempt number of the successful run")
    args = parser.parse_args()
    try:
        if args.command == "package":
            package(args.directory)
        else:
            deploy_on_node(args.directory, args.commit, args.run_id, args.run_attempt)
    except (Exception, KeyboardInterrupt) as error:
        print(f"Release error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
