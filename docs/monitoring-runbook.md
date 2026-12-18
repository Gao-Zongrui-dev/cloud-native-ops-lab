# 应用监控实验

当前验收：已在 Rocky 单节点 kind 中完成 Prometheus、Blackbox Exporter 和 Grafana 的部署及端到端功能检查。应用探测正常，Grafana 数据源与仪表盘已加载，故障演练中确认告警触发及服务恢复后的解除状态。Grafana 使用经过 SHA256 核验的官方 Debian 发布包构建的本地镜像，绕开 Docker Hub 连接故障。

## 范围与资源

监控单节点 kind 中现有 FastAPI Service 的可用性。Prometheus 定期调用 Blackbox Exporter，后者从集群内请求应用的 `/health`；Grafana 从 Prometheus 查询指标。健康探测同时检查 HTTP 200 和响应体中的 `status=ok`。

这个方案无需修改或重新构建 FastAPI 镜像。采样周期 15 秒，探测超时 5 秒。为控制 node1 的资源占用，暂不安装完整 Helm 监控栈、node_exporter、kube-state-metrics 和 Alertmanager。当前采样来自集群内 HTTP 探测，不能据此推算所有用户请求的成功率、P95 延迟和节点级 SLO。

资源配置（每个组件一个副本）：

- Prometheus 3.13.7 LTS：请求 50m CPU、192Mi 内存，上限 300m、384Mi。
- Blackbox Exporter 0.30.0：请求 25m、32Mi，上限 100m、64Mi。
- Grafana OSS 13.0.15：请求 100m、160Mi，上限 500m、384Mi。
- 总请求为 175m CPU、384Mi 内存，总上限为 900m、832Mi。以上为配置值，实际占用需要部署后测量。

监控数据使用 `emptyDir`，Prometheus 保留时间设为 6 小时，时序块保留大小设为 256 MB。Pod 被替换时历史时序和 Grafana UI 中的临时修改会丢失，仪表盘及数据源则能通过版本库中的配置恢复。

## 部署与检查

以下命令在 `cloud-ops-node1` 上以 `ops` 执行。将仓库里的 `k8s/monitoring/`、`k8s/monitoring-local-grafana/` 和 `scripts/monitoring/` 三个目录完整上传到 node1 的 `~/cloud-ops-lab/`，保留目录层级。已有应用应处于 Ready 状态，node1 可访问所需容器镜像仓库。

先查看主机的剩余内存与磁盘空间，建议部署前保留约 1 GiB 可用内存，实际调度结果由 Kubernetes 决定。

```bash
free -h
df -h /
kubectl --context kind-cloud-ops-lab describe node cloud-ops-lab-control-plane
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh deploy
```

脚本检查项目主机名及 kind 节点，创建独立命名空间 `cloud-ops-monitoring`，生成 Grafana 管理员密码及 Kubernetes Secret，然后用 kubectl 内置 Kustomize 部署。普通重复部署保留已有密码；如果当前 Deployment 已选择本地 Grafana 镜像，普通 `deploy` 会继续使用备用 Overlay，避免配置更新时意外切回不可达的镜像仓库。首次部署默认使用官方 OCI 镜像。配置更新会触发相应 Pod 重建，因此会影响该 Pod 的临时时序或 Grafana 数据。

预期检查结果（三个组件应为 `1/1 Ready`）：

```text
up{job="cloud-ops-health"} = 1
probe_success{job="cloud-ops-health"} = 1
probe_http_status_code{job="cloud-ops-health"} = 200
Grafana 数据库状态：ok
```

需要交叉检查配置和查询时，在 node1 执行：

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring exec deployment/prometheus -- \
  promtool check config /etc/prometheus/prometheus.yml
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh verify
```

若 Grafana 因镜像仓库连通性等原因尚未 Ready，先执行探测子集检查（无需 Grafana）：

```bash
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh verify-probes
```

该命令验证两个探测组件及上述三个 Prometheus 指标；它不能代替完整的 `verify`，也不代表 Grafana 仪表盘验收成功。

### Docker Hub 不可达时的 Grafana 本地构建

正常部署使用 Grafana 官方镜像及其固定摘要。如果 node1 无法连接 Docker Hub，但能够访问 Grafana 的官方发布资产、AWS ECR Public 和 Debian 软件包源，可从经过校验的官方 Grafana OSS Debian 包构建项目实验镜像。这个方案没有使用第三方 Grafana 镜像，正常镜像及资源配置仍保持不变。

在 node1 下载发布包（也可以在 Windows 下载，校验后通过 SFTP 上传到 node1；不提交软件包到 Git）：

```bash
curl --fail --location --proto '=https' --retry 3 \
  -o ~/grafana_13.0.15_47869918898_linux_amd64.deb \
  https://github.com/grafana/grafana/releases/download/v13.0.15/grafana_13.0.15_47869918898_linux_amd64.deb
```

先确认磁盘空间能够容纳软件包、构建缓存及 kind 内的镜像副本，然后执行：

```bash
bash ~/cloud-ops-lab/scripts/monitoring/build-local-grafana.sh \
  ~/grafana_13.0.15_47869918898_linux_amd64.deb \
  sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0
kubectl --context kind-cloud-ops-lab kustomize ~/cloud-ops-lab/k8s/monitoring-local-grafana
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh deploy --local-grafana
```

构建脚本核对官方下载包的 SHA256（两次检查），使用 ECR Public 中 Docker 官方发布的 Debian 基础镜像。可以指定上述实际使用的摘要，若省略则从官方 `trixie-slim` 标签解析并记录当前摘要。通过 Debian 软件包源安装运行依赖，软件包源后续更新可能导致构建结果不同。最终镜像以 uid/gid 472 运行，显式导入本机 rootful Docker 上的项目 kind 集群。

`deploy --local-grafana` 复用命名空间、已有管理员 Secret 及现有监控配置，只覆盖 Grafana 镜像与拉取策略。该本地构建镜像不是 Grafana 官方 OCI 镜像，不应将其标签用于生产发布。确认 Docker Hub 恢复后，可显式切回官方 OCI 镜像：

```bash
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh deploy --official-grafana
```

## 查看指标与仪表盘

Prometheus 和 Grafana 的 Service 均为 ClusterIP。以临时本地转发和 SSH 隧道访问页面，无需开放防火墙端口。

在 node1 的两个终端分别运行：

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring port-forward \
  --address 127.0.0.1 service/grafana 13000:3000
```

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring port-forward \
  --address 127.0.0.1 service/prometheus 19090:9090
```

Windows PowerShell 中启动 SSH 本地隧道：

```powershell
$node1Address = Read-Host "请输入 node1 当前 IP 地址"
ssh -N -L 13000:127.0.0.1:13000 -L 19090:127.0.0.1:19090 "ops@$node1Address"
```

浏览器访问 `http://127.0.0.1:13000`（Grafana）和 `http://127.0.0.1:19090`（Prometheus）。Grafana 用户名为 `admin`，初始密码由部署脚本随机生成。仅在自己的 node1 终端查询密码，避免录屏或将结果粘贴入仓库。

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring \
  get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
printf '\n'
```

用 Grafana 打开 Dashboards（仪表盘）→ Cloud Ops → 云原生运维 - 服务健康监控。数据源和面板由配置文件自动加载；尚未应用中文展示配置的既有部署仍显示原仪表盘名称 `Cloud Ops - Service Health`，其 UID 与监控查询保持不变。

- `probe_success`：HTTP 探测是否成功，1 表示成功，0 表示失败。
- `probe_duration_seconds`：单次探测耗时，包括 DNS、连接与 HTTP 处理。
- `probe_http_status_code`：收到的 HTTP 状态码。
- `up`：Prometheus 能否成功采集 Blackbox 返回的指标。即使应用故障，该值也可能为 1。
- 五分钟探测成功率 `100 * avg_over_time(probe_success{job="cloud-ops-health"}[5m])`：按窗口内实际收到的采样计算。若采集失败或缺少采样，结合 `up` 和告警判断，不能以缺失指标视作成功。

## 故障演练

当前应用只有一个副本，下面的演练会故意将它短时缩容到 0。确认这是允许停机的项目实验集群，暂停其他发布和故障演练后执行。Prometheus 与 Blackbox Exporter 保持运行；Grafana 不参与告警规则计算，因此不是演练的前置条件。

```bash
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh drill --confirm
```

预期过程为：

1. 缩容前，采集 `up=1`、探测 `probe_success=1`。
2. 缩容到 0 后，Blackbox 采集仍可成功，应用探测变为 `probe_success=0`。
3. 失败持续至少 30 秒后，Prometheus 内的 `CloudOpsHealthDown` 告警进入 firing 状态。可在 Prometheus 的 Alerts 页面观察。
4. 脚本将副本恢复为 1，等待 Deployment rollout 和探测恢复，确认告警解除。
5. 记录实际采样、告警状态及恢复时间。五分钟探测成功率会保留近期故障的影响。

`CloudOpsHealthProbeUnavailable` 用来区分采集目标丢失或 scrape 失败。这两条均为 Prometheus 内部告警，本实验通过 Prometheus API 和 Grafana 核对触发与恢复状态。

脚本会在常见错误和终端中断后尝试恢复副本。若遇到虚拟机关机等无法运行恢复逻辑的情况，重新登录 node1 确认副本数，若仍为 0，执行：

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops scale deployment/cloud-ops-lab \
  --current-replicas=0 --replicas=1
kubectl --context kind-cloud-ops-lab -n cloud-ops rollout status deployment/cloud-ops-lab \
  --timeout=120s
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh verify-probes
```

## 排查与清理

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring get pods -o wide
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring get events --sort-by=.lastTimestamp
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring logs deployment/prometheus --tail=50
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring logs deployment/blackbox-exporter --tail=50
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring logs deployment/grafana --tail=50
docker stats --no-stream cloud-ops-lab-control-plane
```

如果 Pod 为 Pending，先检查节点 Allocatable、资源请求和事件；若出现 OOMKilled，确认哪个容器达到内存上限。ImagePullBackOff 时核对 node1/kind 的镜像仓库连通性和镜像引用。应用探测失败但采集正常时，结合原有应用 Deployment、Service、EndpointSlice 和日志定位原因。

实验结束后先停止临时转发及 SSH 隧道，再清理监控命名空间。清理会删除该命名空间内的监控数据和 Grafana 密码，已存在的应用命名空间 `cloud-ops` 保留。

```bash
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh cleanup --confirm
kubectl --context kind-cloud-ops-lab -n cloud-ops get deployment,service,pods
```

## 运行记录

2026-12-11，Rocky 节点 cloud-ops-node1，项目 kind 集群：

- Prometheus 与 Blackbox Exporter 已运行，应用探测返回 `up=1`、`probe_success=1`、HTTP 200。
- Grafana 官方 OCI 镜像因 Docker Hub 连通性问题未能拉取。使用通过 SHA256 核验的 Grafana OSS 13.0.15 Debian 发布包完成本地镜像构建与 kind 导入，二进制版本检查为 13.0.15，部署 rollout 成功，`Grafana database: ok`。
- 经 Grafana 认证 API 检查，仪表盘 `Cloud Ops - Service Health` 包含 5 个面板；Prometheus 数据源 `Cloud Ops Prometheus` 已加载，从数据源代理查询得到 `probe_success=1`。
- 在恢复演练中，缩容前 `probe_success=1`，缩容到 0 后 `probe_success=0`，`CloudOpsHealthDown` 进入 firing；将应用副本恢复为 1 并等待 rollout 成功后，`probe_success=1`，告警解除。

本次构建记录：

- 基础镜像：`public.ecr.aws/docker/library/debian@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0`。
- 本地镜像 ID：`sha256:23a6fe5cec060ed5a479591c62e944b2944dc4fc1a3e6bfb7cc2581e49013a31`。

上述记录验证了监控链路、数据源和告警恢复；未单独测量精确恢复耗时或长时间资源峰值，不作为生产 SLO 或容量评估。

版本与配置参考：

- [Prometheus 3.13 LTS 支持周期](https://prometheus.io/docs/introduction/release-cycle/)
- [Prometheus 3.13.7 发布记录](https://github.com/prometheus/prometheus/releases/tag/v3.13.7) 与 [官方容器镜像](https://github.com/prometheus/prometheus/pkgs/container/prometheus)
- [Blackbox Exporter 0.30.0 发布记录](https://github.com/prometheus/blackbox_exporter/releases/tag/v0.30.0) 与 [官方容器镜像](https://github.com/prometheus/blackbox_exporter/pkgs/container/blackbox-exporter)
- [Prometheus 多目标 exporter 配置](https://prometheus.io/docs/guides/multi-target-exporter/)
- [Grafana 13.0.15 发布记录](https://github.com/grafana/grafana/releases/tag/v13.0.15)、[官方发布资产及 SHA256](https://github.com/grafana/grafana/releases/expanded_assets/v13.0.15)、[官方容器镜像及摘要](https://hub.docker.com/layers/grafana/grafana/13.0.15/images/sha256-c906208d618b7836db82288182edd8fbbfc1b0c524bb07e2eeecc1e3160db4d9)、[容器镜像说明](https://grafana.com/docs/grafana/latest/setup-grafana/installation/docker/) 与 [Provisioning 配置](https://grafana.com/docs/grafana/latest/administration/provisioning/)
- [AWS ECR Public 中 Docker 的官方镜像发布者](https://gallery.ecr.aws/docker/)
