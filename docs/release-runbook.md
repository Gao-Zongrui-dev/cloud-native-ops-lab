# 受控发布与回滚

这个实验把 GitHub Actions 中构建并通过冒烟测试的镜像交付到本地 kind。每个制品同时关联 Git commit、CI run ID 和运行次数。即使同一提交重新构建，也会产生不同的镜像标签，避免在节点上重新构建导致同一个标签指向不同内容。

发布由操作员在 node1 主动触发。当前项目使用单副本 Deployment，发布前需要确认资源余量，且同一时间只安排一次应用变更。

## 1. 获取已通过测试的制品

提交代码并推送后，在 GitHub 仓库的 **Actions → Application CI** 打开目标 push 运行。确认整个工作流成功，再从页面底部 Artifacts 下载 `cloud-ops-lab-<commit>-<run-id>-<attempt>`。commit 使用完整的 40 位 SHA。run ID 对应页面 URL 中 `actions/runs/` 后的数字，attempt 对应本次运行次数，首次执行是 `1`。

解压后应包含两个文件：

- `image.tar`：实际通过 CI 测试的 Docker 镜像。
- `release.json`：完整提交 SHA、CI 运行标识、镜像标签、镜像配置摘要、CI 镜像 ID 和 tar 文件 SHA-256。

记录所选 CI 运行的完整提交和 run ID。制品保留 14 天，下载后在仓库外保存；不要提交镜像 tar。检查 `release.json` 的内容是否与所选成功运行一致。SHA-256 校验用于检测下载和传输损坏，制品来源仍需核对 GitHub 运行页面。

也可以在 Windows 项目目录通过已登录的 GitHub CLI 下载指定制品（将示例变量替换为目标运行的信息）：

```powershell
$runId = Read-Host "GitHub Actions run ID"
$attempt = Read-Host "GitHub Actions run attempt"
$runJson = gh run view $runId --json headSha,status,conclusion
if ($LASTEXITCODE -ne 0) { throw "Cannot read the selected run." }
$run = $runJson | ConvertFrom-Json
if ($run.status -ne 'completed' -or $run.conclusion -ne 'success') {
    throw "Select a successful CI run."
}
# Use the selected run's commit, not the current local HEAD.
$commit = $run.headSha
gh run download $runId -n "cloud-ops-lab-$commit-$runId-$attempt" -D "$env:USERPROFILE\Downloads\cloud-ops-release-$runId-$attempt"
if ($LASTEXITCODE -ne 0) { throw "Artifact download failed." }
```

## 2. 发布前检查

将当前版本的 `scripts/release/release.py` 和解压后的两个制品文件通过 SFTP 上传到 `cloud-ops-node1`，建议放在以下位置：

```text
/home/ops/cloud-ops-lab/scripts/release/release.py
/home/ops/cloud-ops-lab/releases/<run-id>-<attempt>/image.tar
/home/ops/cloud-ops-lab/releases/<run-id>-<attempt>/release.json
```

在 node1 的 `ops` 账号下执行以下检查。这里使用现有 Docker Engine 和 kind，脚本需要 Python 3.9 及以上版本：

```bash
hostname
free -h
df -h /
python3 --version
kind get clusters
kubectl --context kind-cloud-ops-lab -n cloud-ops get deployment,service,pod
kubectl --context kind-cloud-ops-lab -n cloud-ops rollout history deployment/cloud-ops-lab
```

目标应为 `cloud-ops-node1`、集群 `cloud-ops-lab`、命名空间 `cloud-ops`，且现有应用 Deployment 有一个可用副本。首次发布以之前验证过的 `cloud-ops-lab:dev` 为基线。在下一步记录旧版本和 revision，待回滚时使用。实验过程中暂停其他部署操作，保留当前及上一个版本相关镜像和制品。

## 3. 执行发布

在 node1 上输入之前记录的提交 SHA、run ID 和运行次数：

```bash
read -rp 'Full commit SHA: ' commit
read -rp 'GitHub Actions run ID: ' run_id
read -rp 'Run attempt: ' attempt

python3 ~/cloud-ops-lab/scripts/release/release.py deploy \
  ~/cloud-ops-lab/releases/"$run_id-$attempt" \
  --commit "$commit" --run-id "$run_id" --run-attempt "$attempt"
```

发布脚本依次校验 tar 文件及镜像配置摘要、检查并保留当前 Deployment revision、将镜像导入 kind 节点、核对节点 CRI 中的配置摘要，再一次性更新 Deployment 的镜像与 `APP_VERSION`。目标 context 固定，保留原有 Service、探针、资源限制和安全上下文。

脚本等待 rollout 成功后，通过 Kubernetes API server 的服务代理验证三个 HTTP 接口，无需开放新的 VMware 端口。预期 `/health` 返回 `{"status":"ok"}`，`/version` 和根接口的版本为所选提交 SHA。日志中还会输出新 Pod、镜像标签、运行时 imageID 与经核对的镜像配置摘要。

记录发布前后的 revision 和实际输出：

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops rollout history deployment/cloud-ops-lab
kubectl --context kind-cloud-ops-lab -n cloud-ops get pods -o wide
```

发布成功后可以原样再次执行发布命令。对于已经部署且健康的同一制品，脚本只执行校验，不应创建新的 revision。

若此次发布后的 rollout 或 HTTP 校验失败，脚本会尝试恢复发布前记录的 revision，重新检查旧镜像、旧版本和服务状态，并以非零状态退出。若 API 连接中断或回滚也失败，应继续使用巡检手册排查，核对 Deployment 当前状态再处理。

## 4. 验证人工回滚

首次发布成功后可进行一次回滚演练。在 node1 查询 revision 历史，确认要恢复的是第 3 节记录的旧 revision，再执行：

```bash
read -rp 'Previous confirmed revision: ' previous_revision
kubectl --context kind-cloud-ops-lab -n cloud-ops rollout undo \
  deployment/cloud-ops-lab --to-revision="$previous_revision"
kubectl --context kind-cloud-ops-lab -n cloud-ops rollout status \
  deployment/cloud-ops-lab --timeout=120s
kubectl --context kind-cloud-ops-lab get --raw \
  '/api/v1/namespaces/cloud-ops/services/cloud-ops-lab:http/proxy/health'
kubectl --context kind-cloud-ops-lab get --raw \
  '/api/v1/namespaces/cloud-ops/services/cloud-ops-lab:http/proxy/'
kubectl --context kind-cloud-ops-lab get --raw \
  '/api/v1/namespaces/cloud-ops/services/cloud-ops-lab:http/proxy/version'
kubectl --context kind-cloud-ops-lab -n cloud-ops get deployment/cloud-ops-lab \
  -o jsonpath='{.spec.template.spec.containers[?(@.name=="api")].image}'
echo
```

确认恢复的是发布前的镜像标签、版本值和健康状态；回滚后 Deployment 会记录新的 revision，编号不等于被恢复的旧 revision。还需检查 rollout 历史及 Pod 状态。发布后的版本变更继续走发布脚本入口；`deploy-app-on-kind.yml` 中的首次开发环境部署仍使用 `:dev`，重新执行会把版本恢复为开发清单。

## 5. 验收情况

- Windows 和 Rocky node1 均通过 `python -m unittest discover -s scripts/release/tests -v` 的 19 项测试，覆盖制品校验、归档路径限制、重复发布和模拟失败回滚。
- node1 使用原有 `cloud-ops-lab:dev` 镜像构建了明确标记为 `local-validation` 的测试镜像。采用全零提交 SHA 和模拟运行标识生成测试归档，以验证本机 Docker 导出的实际文件格式；它不是 GitHub Actions 制品。
- 本地测试归档打包及 SHA-256 校验通过，导入 kind 后 CRI 镜像配置摘要匹配。更新镜像及版本后 rollout 成功，三个应用接口检查通过。第二次发布同一测试制品不再更新 Deployment；执行显式旧 revision 回滚，三个接口恢复 `dev`。
- GitHub 托管运行器 [Application CI #6](https://github.com/Gao-Zongrui-dev/cloud-native-ops-lab/actions/runs/48933193028)（`2fbf39512f311325cb4dbbde4e8102a28975d2d9`，run ID `48933193028`，attempt `1`）因 push 触发，状态 Success，耗时 36 秒。成功生成正式镜像制品（53.1 MB），GitHub 页面所示 ZIP 摘要为 `sha256:ea41f34fd4bddd49b1db50c87b91acfe820a4c75b219c2f0de7dffe8ea08c0cf`。
- 正式制品已下载，ZIP SHA-256 与 GitHub 页面一致；同步至控制节点及 node1 后分别复核 ZIP 摘要。镜像归档 SHA-256 为 `fc6573e29d0f1bdf8dccf8649c01aa48def43e30cdfe20a297206667b9270b19`，镜像配置摘要为 `sha256:9fe563c66599819c3bc350e2a53ac34d60088b4026456b30d47defa19b2e654a`，与导入后的 kind CRI 镜像配置摘要一致。

### 正式制品发布结果

| 操作 | Deployment revision | 镜像 / 应用版本 | 实际检查 |
| --- | --- | --- | --- |
| 发布前 | 5 | `cloud-ops-lab:dev` / `dev` | 三接口正常 |
| 发布 run #6 | 6 | 正式 SHA 标签 / 完整提交 SHA | rollout 成功，三个接口响应符合预期 |
| 重复发布 run #6 | 6 | 同一镜像 / 同一版本 | 已部署，不产生新 revision |
| 指定 revision 5 回滚 | 7 | `cloud-ops-lab:dev` / `dev` | rollout 成功，三个接口恢复正常 |

正式发布使用的镜像为：

```text
cloud-ops-lab:sha-2fbf39512f311325cb4dbbde4e8102a28975d2d9-48933193028-1
```

运行时报告的 imageID 摘要为 `sha256:fc8d09edb233a0d95a49005fcfeed0509511fe6d2891792c2a07d1fc1211d4f9`，与上面的镜像配置摘要属于不同的摘要口径，不能直接互换。发布后的接口验证结果：

```text
/health  {"status":"ok"}
/        {"service":"cloud-ops-lab","version":"2fbf39512f311325cb4dbbde4e8102a28975d2d9"}
/version {"version":"2fbf39512f311325cb4dbbde4e8102a28975d2d9"}
```

回滚后再次检查：Deployment 1/1、新 Pod 1/1 Running 且重启次数为 0，`/health` 正常，根接口及 `/version` 的版本均为 `dev`。kubectl 提醒 `rollout undo` 不会更新上次 `apply` 配置注解；本次演练仅恢复 Pod 模板，后续仍应以预期清单和发布流程为准。当前保留开发版本作为演练基线；结项时已清理本地测试制品，正式 ZIP 及 node1 的正式解包制品仍在仓库外保留，可按原 run 信息重新发布。

关联资料见 [GitHub workflow artifacts](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts)、[kind 镜像导入](https://kind.sigs.k8s.io/docs/user/quick-start/#loading-an-image-into-your-cluster) 和 [Kubernetes 服务代理](https://kubernetes.io/docs/tasks/access-application-cluster/access-cluster-services/)。
