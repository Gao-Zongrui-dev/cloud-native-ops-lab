#!/usr/bin/env python3
"""打包通过 CI 测试的镜像，并将选定的发布制品部署到 kind 实验集群。"""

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
        raise RuntimeError(f"{command[0]} 执行失败：{result.stderr.strip() or result.stdout.strip()}")
    return result.stdout.strip()


def image_reference(commit, run_id, attempt):
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("必须提供完整的 40 位 Git 提交 SHA。")
    if not re.fullmatch(r"[1-9][0-9]*", run_id) or not re.fullmatch(r"[1-9][0-9]*", attempt):
        raise ValueError("CI 运行 ID 和运行次数必须为正整数。")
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
        raise ValueError("镜像的提交版本标签与选定的 Git 提交不一致。")
    if (info["Os"], info["Architecture"]) != ("linux", "amd64"):
        raise ValueError("本实验要求使用 linux/amd64 平台的镜像。")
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
        raise ValueError(f"归档路径不安全：{name!r}")
    return path.as_posix()


def archive_image_id(archive, image, commit):
    # Docker 镜像存储可能返回索引摘要或配置摘要，而导出镜像的配置摘要不受存储类型影响。
    with tarfile.open(archive, "r:") as bundle:
        # 将 Docker 镜像归档交给 kind 之前先检查其外层结构。
        # 不解析镜像层 tar 的内部内容，但归档中的镜像层条目必须为普通文件。
        members = {}
        for member in bundle:
            name = archive_path(member.name)
            if name in members or not (member.isfile() or member.isdir()):
                raise ValueError(f"归档条目不安全或重复：{member.name!r}")
            members[name] = member

        def regular_member(name):
            member = members.get(archive_path(name))
            if member is None or not member.isfile():
                raise ValueError(f"归档缺少指定的普通文件：{name!r}")
            return member

        def read_member(name):
            member = regular_member(name)
            with bundle.extractfile(member) as stream:
                return stream.read()

        entries = json.loads(read_member("manifest.json"))
        if not isinstance(entries, list) or len(entries) != 1 or not isinstance(entries[0], dict):
            raise ValueError("归档只能包含选定的发布镜像。")
        tags = entries[0].get("RepoTags")
        if not isinstance(tags, list) or not tags or any(
            tag not in (image, f"docker.io/library/{image}") for tag in tags
        ):
            raise ValueError("归档只能包含选定的发布镜像。")
        config_name = entries[0].get("Config")
        if not isinstance(config_name, str):
            raise ValueError("缺少镜像配置文件路径。")
        layers = entries[0].get("Layers")
        if not isinstance(layers, list) or not layers or not all(isinstance(layer, str) for layer in layers):
            raise ValueError("镜像层路径无效。")
        for layer in layers:
            regular_member(layer)
        config_bytes = read_member(config_name)
        config = json.loads(config_bytes)
        if config.get("config", {}).get("Labels", {}).get("org.opencontainers.image.revision") != commit:
            raise ValueError("归档中的镜像提交版本标签与选定的 Git 提交不一致。")
        if (config["os"], config["architecture"]) != ("linux", "amd64"):
            raise ValueError("归档中的镜像必须属于 linux/amd64 平台。")
    return "sha256:" + hashlib.sha256(config_bytes).hexdigest()


def package(directory):
    commit = os.environ["GITHUB_SHA"]
    run_id = os.environ["GITHUB_RUN_ID"]
    attempt = os.environ["GITHUB_RUN_ATTEMPT"]
    image = image_reference(commit, run_id, attempt)
    if image != os.environ["RELEASE_IMAGE"]:
        raise ValueError("CI 镜像引用与选定的运行记录不一致。")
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
        raise ValueError("发布清单必须是 JSON 对象。")
    expected = {"commit": commit, "run_id": run_id, "run_attempt": attempt, "image": image}
    if any(manifest.get(key) != value for key, value in expected.items()):
        raise ValueError("发布制品元数据与操作者选定的提交和运行记录不一致。")
    image_id = manifest.get("image_id")
    if not isinstance(image_id, str) or not re.fullmatch(r"sha256:[0-9a-f]{64}", image_id):
        raise ValueError("发布清单中的镜像 ID 无效。")
    archive = directory / "image.tar"
    if sha256_file(archive) != manifest.get("archive_sha256"):
        raise ValueError("镜像归档校验和不匹配。")
    if archive_image_id(archive, image, commit) != manifest["image_id"]:
        raise ValueError("归档配置摘要与发布清单不一致。")
    print(f"发布制品完整性校验通过：{image}", flush=True)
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
    # 经已认证的 API Server 服务代理访问应用的 HTTP 接口，无需开放宿主机端口或新增防火墙规则。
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
                print(f"HTTP 接口检查通过：{json.dumps(responses)}", flush=True)
                return
            last_error = f"HTTP 响应不符合预期：{responses!r}"
        except (RuntimeError, subprocess.TimeoutExpired, ValueError) as error:
            last_error = str(error)
        if attempt < 5:
            time.sleep(2)
    raise RuntimeError(f"服务验证失败：{last_error}")


def report_running_image(image):
    pods = json.loads(kubectl("get", "pods", "-l", "app.kubernetes.io/name=cloud-ops-lab", "-o", "json"))
    active = [pod for pod in pods["items"] if not pod["metadata"].get("deletionTimestamp")]
    if len(active) != 1:
        raise RuntimeError("滚动更新完成后，应有一个未处于删除状态的应用 Pod。")
    status = next(item for item in active[0]["status"]["containerStatuses"] if item["name"] == "api")
    if not status["ready"] or status["image"] not in (image, f"docker.io/library/{image}") or not status["imageID"]:
        raise RuntimeError("应用容器尚未就绪，或与选定的镜像不一致。")
    # 不同容器运行时可能在 Kubernetes 的 imageID 字段中返回镜像清单摘要。
    # 将该值与单独校验的镜像配置摘要一并记录，避免混淆摘要口径。
    print(f"Pod：{active[0]['metadata']['name']}；运行时 imageID：{status['imageID']}", flush=True)


def deploy(directory, manifest):
    image = manifest["image"]
    commit = manifest["commit"]
    image_id = manifest["image_id"]
    kubectl("get", "node", f"{CLUSTER}-control-plane")
    wait_rollout()
    before = deployment()
    if before["spec"].get("replicas", 1) != 1:
        raise RuntimeError("本发布脚本要求项目 Deployment 为单副本。")
    previous_image, previous_version = application_state(before)
    revision = before["metadata"]["annotations"]["deployment.kubernetes.io/revision"]
    if before["spec"].get("revisionHistoryLimit", 10) < 1:
        raise RuntimeError("发布前必须至少保留一个 Kubernetes 历史版本。")
    print(f"发布前 revision：{revision}；镜像：{previous_image}；APP_VERSION：{previous_version}", flush=True)
    verify_service(previous_version)

    # 将 CI 镜像归档直接导入 kind，无需在宿主机镜像存储中再保留一份镜像。
    # 仅当镜像 ID 一致时才复用现有镜像标签。
    node = f"{CLUSTER}-control-plane"
    qualified_image = f"docker.io/library/{image}"
    image_list = json.loads(run("docker", "exec", node, "crictl", "images", "-o", "json"))
    previous_ids = [
        item["id"]
        for item in image_list["images"]
        if qualified_image in (item.get("repoTags") or [])
    ]
    if previous_ids and previous_ids != [image_id]:
        raise ValueError("选定的镜像标签已在 kind 节点上指向其他镜像。")
    if not previous_ids:
        print(run("kind", "load", "image-archive", str(directory / "image.tar"), "--name", CLUSTER, timeout=180))
    loaded = json.loads(run("docker", "exec", node, "crictl", "inspecti", qualified_image))
    if loaded["status"]["id"] != image_id:
        raise ValueError("导入的镜像与通过 CI 测试的镜像配置摘要不一致。")
    print(f"kind 节点镜像校验通过：{image_id}", flush=True)

    current = deployment()
    if current["spec"]["template"] != before["spec"]["template"]:
        raise RuntimeError("准备发布期间 Deployment 模板发生变更，请停止操作并检查当前 revision。")
    desired = (image, commit)
    if application_state(current) == desired:
        verify_service(commit)
        report_running_image(image)
        print("选定的发布版本已部署，无需重复更新。")
        return

    # 一次性更新镜像与 APP_VERSION，只创建一个新的 Deployment revision。
    # 使用 resourceVersion 防止覆盖准备发布期间其他操作对 Deployment 的修改。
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
            raise RuntimeError("Deployment 在发布验证完成前发生变更。")
        verify_service(commit)
        report_running_image(image)
    except (Exception, KeyboardInterrupt):
        # 仅回滚本次尝试发布的变更。API 请求报错时，服务端仍可能已在连接中断前接受请求。
        try:
            if application_state(deployment()) == desired:
                print(f"发布失败，正在恢复 revision {revision}。", file=sys.stderr, flush=True)
                print(kubectl("rollout", "undo", DEPLOYMENT, f"--to-revision={revision}"))
                wait_rollout()
                if application_state(deployment()) != (previous_image, previous_version):
                    raise RuntimeError("回滚未恢复原镜像和应用版本。")
                verify_service(previous_version)
                print("已恢复发布前的版本。", file=sys.stderr)
            else:
                print("发布变更未生效，或存在其他变更；请检查当前 Deployment。", file=sys.stderr)
        except (Exception, KeyboardInterrupt) as rollback_error:
            print(f"无法确认回滚结果：{rollback_error}。请检查当前 Deployment。", file=sys.stderr)
        raise

    print(f"发布验证通过：{image}；APP_VERSION={commit}；镜像 ID={image_id}", flush=True)


def deploy_on_node(directory, commit, run_id, attempt):
    if socket.gethostname().split(".")[0] != "cloud-ops-node1":
        raise RuntimeError("请以项目操作员身份在 cloud-ops-node1 上执行此命令。")
    import fcntl

    lock = Path.home() / "cloud-ops-lab" / ".release.lock"
    with lock.open("a", encoding="utf-8") as stream:
        try:
            fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError as error:
            raise RuntimeError("本机已有发布任务正在执行。") from error
        if CLUSTER not in run("kind", "get", "clusters").splitlines():
            raise RuntimeError(f"未找到项目 kind 集群 {CLUSTER!r}。")
        manifest = verify_bundle(directory, commit, run_id, attempt)
        deploy(directory, manifest)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    package_parser = commands.add_parser("package", help="为通过 CI 测试的镜像生成发布清单")
    package_parser.add_argument("directory", type=Path)
    deploy_parser = commands.add_parser("deploy", help="校验并部署选定的 CI 发布制品")
    deploy_parser.add_argument("directory", type=Path)
    deploy_parser.add_argument("--commit", required=True, help="完整的 Git 提交 SHA")
    deploy_parser.add_argument("--run-id", required=True, help="GitHub Actions 运行 ID")
    deploy_parser.add_argument("--run-attempt", required=True, help="CI 成功运行时对应的运行次数")
    args = parser.parse_args()
    try:
        if args.command == "package":
            package(args.directory)
        else:
            deploy_on_node(args.directory, args.commit, args.run_id, args.run_attempt)
    except (Exception, KeyboardInterrupt) as error:
        print(f"发布操作失败：{error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
