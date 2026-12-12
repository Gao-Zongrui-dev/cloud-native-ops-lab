# 应用监控实验

当前验收：在 Rocky 控制节点用 kubectl v1.37.3 执行 `kubectl kustomize` 成功，生成 5 个 ConfigMap、3 个 Deployment 和 3 个 Service；node1 的镜像启动、指标采集、告警及恢复仍待实测。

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

以下命令在 `cloud-ops-node1` 上以 `ops` 执行。将仓库里的 `k8s/monitoring/` 和 `scripts/monitoring/` 两个目录完整上传到 node1 的 `~/cloud-ops-lab/`，保留目录层级。已有应用应处于 Ready 状态，node1 可访问所需容器镜像仓库。

先查看主机的剩余内存与磁盘空间，建议部署前保留约 1 GiB 可用内存，实际调度结果由 Kubernetes 决定。

```bash
free -h
df -h /
kubectl --context kind-cloud-ops-lab describe node cloud-ops-lab-control-plane
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh deploy
```

脚本检查项目主机名及 kind 节点，创建独立命名空间 `cloud-ops-monitoring`，生成 Grafana 管理员密码及 Kubernetes Secret，然后用 kubectl 内置 Kustomize 部署。普通重复部署保留已有密码。配置更新会触发相应 Pod 重建，因此会影响该 Pod 的临时时序或 Grafana 数据。

预期检查结果（三个组件应为 `1/1 Ready`）：

```text
up{job="cloud-ops-health"} = 1
probe_success{job="cloud-ops-health"} = 1
probe_http_status_code{job="cloud-ops-health"} = 200
Grafana database: ok
```

需要交叉检查配置和查询时，在 node1 执行：

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring exec deployment/prometheus -- \
  promtool check config /etc/prometheus/prometheus.yml
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh verify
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
$node1Address = Read-Host "node1 current IP"
ssh -N -L 13000:127.0.0.1:13000 -L 19090:127.0.0.1:19090 "ops@$node1Address"
```

浏览器访问 `http://127.0.0.1:13000`（Grafana）和 `http://127.0.0.1:19090`（Prometheus）。Grafana 用户名为 `admin`，初始密码由部署脚本随机生成。仅在自己的 node1 终端查询密码，避免录屏或将结果粘贴入仓库。

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops-monitoring \
  get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d
printf '\n'
```

用 Grafana 打开 Dashboards → Cloud Ops → Cloud Ops - Service Health。数据源和面板由配置文件自动加载。

- `probe_success`：HTTP 探测是否成功，1 表示成功，0 表示失败。
- `probe_duration_seconds`：单次探测耗时，包括 DNS、连接与 HTTP 处理。
- `probe_http_status_code`：收到的 HTTP 状态码。
- `up`：Prometheus 能否成功采集 Blackbox 返回的指标。即使应用故障，该值也可能为 1。
- 五分钟探测成功率 `100 * avg_over_time(probe_success{job="cloud-ops-health"}[5m])`：按窗口内实际收到的采样计算。若采集失败或缺少采样，结合 `up` 和告警判断，不能以缺失指标视作成功。

## 故障演练

当前应用只有一个副本，下面的演练会故意将它短时缩容到 0。确认这是允许停机的项目实验集群，暂停其他发布和故障演练后执行。监控组件保持运行。

```bash
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh drill --confirm
```

预期过程为：

1. 缩容前，采集 `up=1`、探测 `probe_success=1`。
2. 缩容到 0 后，Blackbox 采集仍可成功，应用探测变为 `probe_success=0`。
3. 失败持续至少 30 秒后，Prometheus 内的 `CloudOpsHealthDown` 告警进入 firing 状态。可在 Prometheus 的 Alerts 页面观察。
4. 脚本将副本恢复为 1，等待 Deployment rollout 和探测恢复，确认告警解除。
5. 记录实际采样、告警状态及恢复时间。五分钟探测成功率会保留近期故障的影响。

`CloudOpsHealthProbeUnavailable` 用来区分采集目标丢失或 scrape 失败。这两条都是 Prometheus 内部告警状态，尚未连接告警通知渠道。

脚本会在常见错误和终端中断后尝试恢复副本。若遇到虚拟机关机等无法运行恢复逻辑的情况，重新登录 node1 确认副本数，若仍为 0，执行：

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops scale deployment/cloud-ops-lab \
  --current-replicas=0 --replicas=1
kubectl --context kind-cloud-ops-lab -n cloud-ops rollout status deployment/cloud-ops-lab \
  --timeout=120s
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh verify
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

配置已准备，实际镜像拉取、集群部署、资源占用、仪表盘展示及告警演练等待 Rocky 实验环境验证。记录实际结果时附上日期、组件状态和脱敏后的指标或命令输出。

版本与配置参考：

- [Prometheus 3.13 LTS 支持周期](https://prometheus.io/docs/introduction/release-cycle/)
- [Prometheus 3.13.7 发布记录](https://github.com/prometheus/prometheus/releases/tag/v3.13.7) 与 [官方容器镜像](https://github.com/prometheus/prometheus/pkgs/container/prometheus)
- [Blackbox Exporter 0.30.0 发布记录](https://github.com/prometheus/blackbox_exporter/releases/tag/v0.30.0) 与 [官方容器镜像](https://github.com/prometheus/blackbox_exporter/pkgs/container/blackbox-exporter)
- [Prometheus 多目标 exporter 配置](https://prometheus.io/docs/guides/multi-target-exporter/)
- [Grafana 13.0.15 发布记录](https://github.com/grafana/grafana/releases/tag/v13.0.15)、[容器镜像说明](https://grafana.com/docs/grafana/latest/setup-grafana/installation/docker/) 与 [Provisioning 配置](https://grafana.com/docs/grafana/latest/administration/provisioning/)
