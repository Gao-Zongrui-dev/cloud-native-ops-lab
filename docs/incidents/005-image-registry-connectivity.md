# 容器镜像仓库连接故障

## 现象

在 Rocky node1 的 kind 集群扩展入口和监控时，原有 FastAPI Deployment、ClusterIP 与 NodePort 仍正常。新组件出现拉取失败：

- `registry.k8s.io` 重定向到区域镜像仓库后，连接 TCP 443 被拒绝，cloud-provider-kind 无法启动。
- Prometheus 和 Blackbox Exporter 均正常运行；Grafana Pod 为 `ImagePullBackOff`，事件显示无法连接 `registry-1.docker.io:443`。

## 定位

1. 检查 `kubectl get nodes` 及应用 Deployment，节点为 `Ready`，应用为 `1/1`。
2. 查看 Pod 事件、Docker 拉取错误和控制器日志。镜像拉取失败发生在 TCP 连接阶段，并非应用探针失败。
3. 对比官方仓库的可达性：GHCR 和 Docker 官方 ECR Public 仓库可用，而多个 `registry.k8s.io` 区域后端及 Docker Hub 无法连接。GitHub Release 网页下载不稳定，GitHub API 制品接口可用。
4. 保留既有集群和所有主机网络配置，不关闭证书校验、不修改全局 DNS 或 Docker 镜像源。

## 处理

- 保留正常部署路径，增加显式的本地镜像构建选择。使用上游正式发行制品、公开 SHA-256 以及 Docker 官方 ECR 基础镜像的实际 digest。
- cloud-provider-kind v0.12.0 的官方 release 归档校验通过，本地构建镜像启动并注册 GatewayClass。其固定依赖的 Envoy v1.33.2 镜像也不可达，通过上游发布的 PGP 签名校验清单及 SHA-256 取得正式二进制，使用官方 Ubuntu 22.04 基础镜像构建独立本地代理镜像。控制器仅配置本项目的本地镜像前缀。
- 代理首次启动时 Gateway 已为 `Programmed=True`，但 HTTP 连接仍被拒绝。Envoy 日志提示 `/dev/stdout` 权限不足；复核容器终端设备为 `root:tty 620`。在本地镜像中为 envoy 用户追加 `tty` 补充组，保留非 root 启动，不更改宿主机或设备权限。构建自检模拟 TTY 启动，确认可重新打开 stdout/stderr 后重新验证路由。
- Grafana 13.0.15 官方 OSS 软件包 SHA-256 验证通过，采用 Docker 官方 Debian 基础镜像本地构建；通过 `kind load docker-image` 导入测试集群，以独立 Kustomize overlay 指定本地镜像和 `imagePullPolicy: Never`。不替换默认的上游镜像引用。
- 首次将 Grafana overlay 放在基础目录内部时，Kustomize 检测到循环引用；将 overlay 移到与 `monitoring/` 同级的独立目录后，清单渲染及应用成功。

## 恢复验证

- Prometheus 及 Blackbox Exporter 为 `1/1 Running`，健康探测结果 `probe_success=1`、`probe_http_status_code=200`。
- 在单副本可接受中断的实验环境中，暂时停止 FastAPI 副本，确认 `probe_success=0`、`CloudOpsHealthDown` 进入 `firing`；恢复副本且 rollout 成功后，探测恢复为 `1`，告警消除。未单独测量恢复时长。
- Grafana Deployment rollout 成功，`/api/health` 返回数据库状态 `ok`。通过临时本机端口转发和认证 API 核对 `Cloud Ops - Service Health` 仪表盘包含 5 个面板，`Cloud Ops Prometheus` 数据源正常，数据源查询 `probe_success=1`。验证完成后停止临时转发。
- Gateway 为 `Programmed=True`，正常 HTTPRoute 为 `Accepted=True`、`ResolvedRefs=True`。正常入口 `/health` 和 `/version` 都返回 HTTP 200。故障路由的错误后端产生 `BackendNotFound` 与 HTTP 500，修正后返回 HTTP 200，正常路由始终为 HTTP 200。
- 复查 Envoy 实际进程用户为 `envoy`，代理未映射 VM 端口；从控制节点经临时 SSH 隧道请求正常路由返回 HTTP 200。
- 删除临时故障路由、项目 Gateway 和正常路由，确认代理容器被回收，控制器停止。原应用 ClusterIP、NodePort 与监控均正常。

## 复盘

单个镜像仓库连接失败不等于 Kubernetes 集群故障。优先根据事件确定失败阶段，采用可追溯的官方制品及显式备用配置，避免引入来源不明的镜像。备用镜像与上游发布镜像的构建环境不同，不能宣称两者 digest 相同。

复现和清理步骤见 [Gateway 入口实验](../gateway-runbook.md) 与 [监控运维手册](../monitoring-runbook.md)。
