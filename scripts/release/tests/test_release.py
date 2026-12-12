"""Release checks that run locally or in CI without Docker or Kubernetes."""

import hashlib
import io
import json
import os
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest.mock import call, patch

from scripts.release import release


COMMIT = "a" * 40
RUN_ID = "12345"
ATTEMPT = "1"
IMAGE = f"cloud-ops-lab:sha-{COMMIT}-{RUN_ID}-{ATTEMPT}"
QUALIFIED_IMAGE = f"docker.io/library/{IMAGE}"
IMAGE_ID = "sha256:" + "b" * 64


def write_member(bundle, name, content):
    member = tarfile.TarInfo(name)
    member.size = len(content)
    bundle.addfile(member, io.BytesIO(content))


class BundleTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.directory = Path(temporary.name) / "bundle"
        self.directory.mkdir()
        self.archive = self.directory / "image.tar"
        self.release_manifest = self.directory / "release.json"
        self.config = {
            "os": "linux",
            "architecture": "amd64",
            "config": {"Labels": {"org.opencontainers.image.revision": COMMIT}},
        }
        self.entries = [{"Config": "blobs/sha256/config", "RepoTags": [IMAGE], "Layers": ["layer.tar"]}]

    def write_bundle(self, *, extra_name=None, config_member="blobs/sha256/config", link_target=None):
        config_bytes = json.dumps(self.config).encode("utf-8")
        config_id = "sha256:" + hashlib.sha256(config_bytes).hexdigest()
        with tarfile.open(self.archive, "w") as bundle:
            write_member(bundle, "manifest.json", json.dumps(self.entries).encode("utf-8"))
            if link_target is None:
                write_member(bundle, config_member, config_bytes)
            else:
                link = tarfile.TarInfo(config_member)
                link.type = tarfile.SYMTYPE
                link.linkname = link_target
                bundle.addfile(link)
            write_member(bundle, "layer.tar", b"synthetic layer")
            if extra_name is not None:
                write_member(bundle, extra_name, b"unexpected file")
        self.manifest = {
            "commit": COMMIT,
            "run_id": RUN_ID,
            "run_attempt": ATTEMPT,
            "image": IMAGE,
            "image_id": config_id,
            "archive_sha256": release.sha256_file(self.archive),
        }
        self.write_manifest()

    def write_manifest(self):
        self.release_manifest.write_text(json.dumps(self.manifest), encoding="utf-8")

    def verify(self):
        return release.verify_bundle(self.directory, COMMIT, RUN_ID, ATTEMPT)

    def test_valid_bundle_checks_configuration_digest(self):
        self.write_bundle()
        self.assertEqual(self.verify(), self.manifest)

    def test_docker_qualified_tag_is_accepted(self):
        self.entries[0]["RepoTags"] = [QUALIFIED_IMAGE]
        self.write_bundle()
        self.assertEqual(self.verify(), self.manifest)

    def test_corrupted_archive_is_rejected_before_import(self):
        self.write_bundle()
        with self.archive.open("ab") as stream:
            stream.write(b"tampered")
        with self.assertRaisesRegex(ValueError, "checksum mismatch"):
            self.verify()

    def test_wrong_metadata_is_rejected(self):
        self.write_bundle()
        for key, wrong_value in (
            ("commit", "c" * 40),
            ("run_id", "999"),
            ("run_attempt", "2"),
            ("image", "cloud-ops-lab:dev"),
        ):
            with self.subTest(field=key):
                original = self.manifest[key]
                self.manifest[key] = wrong_value
                self.write_manifest()
                with self.assertRaisesRegex(ValueError, "Bundle metadata"):
                    self.verify()
                self.manifest[key] = original

    def test_incorrect_configuration_digest_is_rejected(self):
        self.write_bundle()
        self.manifest["image_id"] = IMAGE_ID
        self.write_manifest()
        with self.assertRaisesRegex(ValueError, "configuration digest"):
            self.verify()

    def test_non_object_manifest_is_rejected(self):
        self.write_bundle()
        self.release_manifest.write_text("[]", encoding="utf-8")
        with self.assertRaisesRegex(ValueError, "JSON object"):
            self.verify()

    def test_archive_label_and_platform_must_match(self):
        for field, value in (("architecture", "arm64"), ("os", "windows")):
            with self.subTest(field=field):
                original = self.config[field]
                self.config[field] = value
                self.write_bundle()
                with self.assertRaisesRegex(ValueError, "linux/amd64"):
                    self.verify()
                self.config[field] = original
        self.config["config"]["Labels"]["org.opencontainers.image.revision"] = "c" * 40
        self.write_bundle()
        with self.assertRaisesRegex(ValueError, "revision label"):
            self.verify()

    def test_archive_cannot_include_a_different_image(self):
        self.entries.append({"Config": "other.json", "RepoTags": ["cloud-ops-lab:dev"]})
        self.write_bundle()
        with self.assertRaisesRegex(ValueError, "only the selected release image"):
            self.verify()

    def test_unsafe_archive_path_is_rejected_without_extracting(self):
        for name in ("../outside.json", "/outside.json", r"C:\outside.json", "./C:/outside.json"):
            with self.subTest(path=name):
                self.write_bundle(extra_name=name)
                with self.assertRaisesRegex(ValueError, "Unsafe archive path"):
                    self.verify()
        self.assertFalse((self.directory.parent / "outside.json").exists())

    def test_archive_configuration_cannot_reference_path_outside_archive(self):
        self.entries[0]["Config"] = "../outside.json"
        self.write_bundle()
        with self.assertRaisesRegex(ValueError, "Unsafe archive path"):
            self.verify()

    def test_configuration_symlink_is_rejected(self):
        self.write_bundle(link_target="../outside.json")
        with self.assertRaisesRegex(ValueError, "Unsafe or duplicate archive entry"):
            self.verify()

    def test_duplicate_archive_entry_is_rejected(self):
        self.write_bundle(extra_name="./manifest.json")
        with self.assertRaisesRegex(ValueError, "Unsafe or duplicate archive entry"):
            self.verify()

    def test_archive_layer_reference_must_stay_in_archive(self):
        self.entries[0]["Layers"] = ["../outside.tar"]
        self.write_bundle()
        with self.assertRaisesRegex(ValueError, "Unsafe archive path"):
            self.verify()
        self.entries[0]["Layers"] = ["missing.tar"]
        self.write_bundle()
        with self.assertRaisesRegex(ValueError, "Missing regular archive member"):
            self.verify()

    def test_package_writes_manifest_from_ci_metadata(self):
        self.write_bundle()
        env = {
            "GITHUB_SHA": COMMIT,
            "GITHUB_RUN_ID": RUN_ID,
            "GITHUB_RUN_ATTEMPT": ATTEMPT,
            "RELEASE_IMAGE": IMAGE,
        }
        with patch.dict(os.environ, env), patch.object(release, "inspect_image", return_value=IMAGE_ID) as inspect:
            release.package(self.directory)
        packaged = self.verify()
        self.assertEqual(packaged["ci_image_id"], IMAGE_ID)
        inspect.assert_called_once_with(IMAGE, COMMIT)

    def test_package_rejects_mismatched_ci_tag(self):
        self.write_bundle()
        env = {
            "GITHUB_SHA": COMMIT,
            "GITHUB_RUN_ID": RUN_ID,
            "GITHUB_RUN_ATTEMPT": ATTEMPT,
            "RELEASE_IMAGE": "cloud-ops-lab:dev",
        }
        with patch.dict(os.environ, env), patch.object(release, "inspect_image") as inspect:
            with self.assertRaisesRegex(ValueError, "CI image reference"):
                release.package(self.directory)
        inspect.assert_not_called()
        self.assertEqual(json.loads(self.release_manifest.read_text(encoding="utf-8")), self.manifest)


def deployment_state(image="cloud-ops-lab:dev", version="dev"):
    return {
        "metadata": {
            "annotations": {"deployment.kubernetes.io/revision": "7"},
            "resourceVersion": "123",
        },
        "spec": {
            "replicas": 1,
            "revisionHistoryLimit": 10,
            "template": {"spec": {"containers": [
                {"name": "api", "image": image, "env": [{"name": "APP_VERSION", "value": version}]}
            ]}},
        },
    }


class DeploymentTests(unittest.TestCase):
    def setUp(self):
        self.manifest = {"image": IMAGE, "commit": COMMIT, "image_id": IMAGE_ID}
        self.before = deployment_state()
        self.after = deployment_state(IMAGE, COMMIT)
        self.directory = Path("unused-release-directory")
        for name in ("run", "kubectl", "deployment", "wait_rollout", "verify_service", "report_running_image"):
            patcher = patch.object(release, name)
            setattr(self, name, patcher.start())
            self.addCleanup(patcher.stop)
        self.run.side_effect = self.fake_cri
        self.kubectl.return_value = "ok"

    def fake_cri(self, *args, **kwargs):
        if "images" in args:
            return json.dumps({"images": [{"id": IMAGE_ID, "repoTags": [QUALIFIED_IMAGE]}]})
        if "inspecti" in args:
            return json.dumps({"status": {"id": IMAGE_ID}})
        if args[:3] == ("kind", "load", "image-archive"):
            return "image loaded"
        self.fail(f"Unexpected external command: {args}")

    def test_image_and_version_are_updated_in_one_patch(self):
        self.deployment.side_effect = [self.before, self.before, self.after]
        release.deploy(self.directory, self.manifest)
        patch_args = next(entry.args for entry in self.kubectl.call_args_list if entry.args[0] == "patch")
        changes = json.loads(patch_args[-1])
        container = changes["spec"]["template"]["spec"]["containers"][0]
        self.assertEqual(changes["metadata"]["resourceVersion"], "123")
        self.assertEqual(container["image"], IMAGE)
        self.assertEqual(container["env"], [{"name": "APP_VERSION", "value": COMMIT}])
        self.verify_service.assert_has_calls([call("dev"), call(COMMIT)])
        self.report_running_image.assert_called_once_with(IMAGE)

    def test_rollout_failure_restores_prior_revision(self):
        self.deployment.side_effect = [self.before, self.before, self.after, self.before]
        self.wait_rollout.side_effect = [None, RuntimeError("simulated rollout failure"), None]
        with self.assertRaisesRegex(RuntimeError, "simulated rollout failure"):
            release.deploy(self.directory, self.manifest)
        self.kubectl.assert_any_call("rollout", "undo", release.DEPLOYMENT, "--to-revision=7")
        self.assertEqual(self.verify_service.call_args_list, [call("dev"), call("dev")])

    def test_already_deployed_release_does_not_patch(self):
        self.deployment.side_effect = [self.after, self.after]
        release.deploy(self.directory, self.manifest)
        self.assertFalse(any(entry.args[0] == "patch" for entry in self.kubectl.call_args_list))
        self.verify_service.assert_has_calls([call(COMMIT), call(COMMIT)])

    def test_wrong_existing_kind_image_stops_before_patch(self):
        self.deployment.return_value = self.before
        self.run.side_effect = None
        self.run.return_value = json.dumps({
            "images": [{"id": "sha256:" + "c" * 64, "repoTags": [QUALIFIED_IMAGE]}]
        })
        with self.assertRaisesRegex(ValueError, "different image"):
            release.deploy(self.directory, self.manifest)
        self.assertFalse(any(entry.args[0] == "patch" for entry in self.kubectl.call_args_list))


if __name__ == "__main__":
    unittest.main()
