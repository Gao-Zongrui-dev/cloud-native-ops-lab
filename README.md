# cloud-ops-project

基于 Rocky Linux、Ansible 和 Kubernetes 的云原生应用交付与运维实践。以一个 FastAPI 服务为运维对象，在两台本地虚拟机上完成环境配置、容器化、应用交付、监控、故障排查及恢复。

> A hands-on lab for Linux automation, container delivery, Kubernetes operations and incident recovery.

## 当前状态

**第一版已结项（本地实验范围）。** 核心交付与运维闭环通过实际验收，操作手册、故障复盘和发布记录已整理。验收边界见 [综合验收清单](docs/acceptance-checklist.md)。

**已验证：** 两台 Rocky Linux 虚拟机、Ansible 基础运维、Nginx、Docker Engine 上的非 root FastAPI 容器、kind 单节点集群、应用 Deployment 与 Service、NodePort 本机访问、跨虚拟机临时端口转发、Gateway API 路由及故障恢复、GitHub Actions CI 与受控发布、只读巡检及 Pod 自愈、Prometheus/Grafana 监控与告警恢复。

**发布验收：** [GitHub Actions #6](https://github.com/Gao-Zongrui-dev/cloud-ops-project/actions/runs/48933193028) 生成的镜像通过摘要校验后导入 kind，完成发布、三接口检查、重复发布及回滚。Deployment revision 从 5 更新至 6，重复发布保持 6，回滚后 revision 为 7，应用恢复为健康的 `dev` 版本。详见 [发布与回滚记录](docs/release-runbook.md#5-验收情况)。

**后续扩展：** 腾讯云/OpenTofu 仅保留 [生命周期方案](docs/cloud-lifecycle.md)；此前离线验证过的实现可从 Git 历史恢复，不是本版运行依赖。实际云资源创建和销毁、全新虚拟机重建及演示录像尚未实测。具体结果见 [工作记录](docs/work-log.md)。Gateway 与监控的官方制品本地构建备用路线见 [镜像仓库连接故障复盘](docs/incidents/005-image-registry-connectivity.md)。

## 实验架构

```mermaid
flowchart LR
    Win[Windows / Git / Xshell] -->|SSH| Control[Rocky control / Ansible]
    Control -->|SSH| Node[Rocky node1 / Docker Engine]
    Node --> Kind[kind / Kubernetes]
    Kind --> App[FastAPI Deployment / Service]
    Win --> Repo[GitHub repository]
    Repo --> CI[GitHub Actions / build and smoke tests]
    CI -->|operator-selected verified image artifact| Node
    Kind --> Gateway[Gateway API]
    Kind --> Monitoring[Prometheus / Grafana]
```

图中各路径均已在实验环境验证。CI 使用 GitHub 托管运行器，发布由维护者选择并下载制品后触发，不是自动部署到私有集群。Windows Docker Desktop 后端受 WSL/HNS 故障影响，因此容器和 Kubernetes 实验迁到 Rocky Linux。Gateway 为按需启停的实验入口，监控保留运行；云资源实验与本地集群独立。

## 项目路线

1. 环境预检与公开仓库安全基线。
2. Rocky Linux 与 Ansible 自动化运维。
3. FastAPI 示例应用与容器化。
4. kind 单节点 Kubernetes 应用部署、升级、回滚和排障。
5. 入口路由与网络排障。
6. CI 构建与受控的本地发布。
7. 监控、日志和故障演练。
8. 作品集整理与现有环境综合验收。

腾讯云短生命周期资源实验仅保留独立方案，不是本地交付闭环的依赖。

详见 [项目执行计划](docs/plan.md)、[环境预检](docs/preflight.md)、[Rocky 容器路线 V2](docs/project-route-v2-rocky-container.md)、[项目质量基线](docs/quality-baseline.md)、[项目演示脚本](docs/demo-runbook.md) 和 [项目工作记录](docs/work-log.md)。

## 操作手册

- [Ansible 实验与清单模板](ansible/README.md)、[基础运维与排查](docs/operations-runbook.md)
- [Gateway API 路由及故障演练](docs/gateway-runbook.md)
- [CI 镜像制品发布及回滚](docs/release-runbook.md)
- [Prometheus/Grafana 监控与恢复演练](docs/monitoring-runbook.md)
- [腾讯云 CVM 生命周期与成本控制（后续方案）](docs/cloud-lifecycle.md)
- [项目综合演示](docs/demo-runbook.md)、[综合验收清单](docs/acceptance-checklist.md)

## 范围与限制

这是个人实验环境。kind 单节点不代表生产集群高可用或多节点故障处理经验。腾讯云资源需事先核对价格和学生额度，累计预算上限为 20 元；如无法满足则记录方案和未实操的原因。旧的 Rocky Linux 三节点项目独立保留。

## 公开前检查

配置使用示例或占位值，真实凭据仅保存在仓库外。提交前按 [公开安全检查](docs/publication-safety.md) 检查文件、历史、截图和日志。GitHub 远端的创建及推送由项目作者手动控制。
