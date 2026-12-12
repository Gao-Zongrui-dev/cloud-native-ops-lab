# cloud-ops-project

基于 Rocky Linux、Ansible 和 Kubernetes 的云原生应用交付与运维实践。项目面向个人学习与求职展示，按阶段建设自动化、容器部署、发布回滚和故障排查能力。

> A learning project for Linux automation, container delivery, Kubernetes operations and incident response. It is being built incrementally with reproducible instructions and evidence.

## 当前状态

**已验证：** 两台 Rocky Linux 虚拟机、Ansible 基础运维、Nginx、Docker Engine 上的非 root FastAPI 容器、kind 单节点集群、应用 Deployment 与 Service、环境变量版本变更及回滚、NodePort 本机访问、跨虚拟机临时端口转发、Gateway API 路由及故障恢复、GitHub Actions 基础 CI、只读巡检及 Pod 自愈、Prometheus/Grafana 监控与告警恢复。腾讯云 OpenTofu 配置已完成初始化和验证。

**待实测：** 新版 GitHub Actions [运行 #6](https://github.com/Gao-Zongrui-dev/cloud-ops-project/actions/runs/48933193028) 已成功生成正式镜像制品，其在 node1 上的发布与回滚待验收（本地测试制品已验证发布、重复发布和回滚）。腾讯云真实资源生命周期及完整环境复现也待实测。具体结果见 [工作记录](docs/work-log.md)。Gateway 与监控的官方制品本地构建备用路线见 [镜像仓库连接故障复盘](docs/incidents/005-image-registry-connectivity.md)。

## 实验架构

```mermaid
flowchart LR
    Win[Windows / Git / Xshell] -->|SSH| Control[Rocky control / Ansible]
    Control -->|SSH| Node[Rocky node1 / Docker Engine]
    Node --> Kind[kind / Kubernetes]
    Kind --> App[FastAPI Deployment / Service]
    Win --> Repo[GitHub repository]
    Repo --> CI[GitHub Actions / build and smoke tests]
    CI -.->|verified image artifact| Node
    Kind --> Gateway[Gateway API]
    Kind --> Monitoring[Prometheus / Grafana]
```

实线表示已验证的组件关系，虚线表示本阶段新增、等待验收的路径。Windows Docker Desktop 后端受 WSL/HNS 故障影响，因此容器和 Kubernetes 实验迁到 Rocky Linux。云资源实验与本地集群独立。

## 项目路线

1. 环境预检与公开仓库安全基线。
2. Rocky Linux 与 Ansible 自动化运维。
3. FastAPI 示例应用与容器化。
4. kind 单节点 Kubernetes 应用部署、升级、回滚和排障。
5. 入口路由与网络排障。
6. CI 构建与受控的本地发布。
7. 监控、日志和故障演练。
8. 腾讯云短生命周期资源实验，视资格和预算决定是否实操。
9. GitHub 作品集整理与综合演示。

详见 [项目执行计划](docs/plan.md)、[环境预检](docs/preflight.md)、[Rocky 容器路线 V2](docs/project-route-v2-rocky-container.md)、[项目质量基线](docs/quality-baseline.md)、[项目演示脚本](docs/demo-runbook.md) 和 [项目工作记录](docs/work-log.md)。

## 操作手册

- [Ansible 实验与清单模板](ansible/README.md)、[基础运维与排查](docs/operations-runbook.md)
- [Gateway API 路由及故障演练](docs/gateway-runbook.md)
- [CI 镜像制品发布及回滚](docs/release-runbook.md)
- [Prometheus/Grafana 监控与恢复演练](docs/monitoring-runbook.md)
- [腾讯云 CVM 生命周期与成本控制](docs/cloud-lifecycle.md)
- [项目综合演示](docs/demo-runbook.md)、[综合验收清单](docs/acceptance-checklist.md)

## 范围与限制

这是个人实验环境。kind 单节点不代表生产集群高可用或多节点故障处理经验。腾讯云资源需事先核对价格和学生额度，累计预算上限为 20 元；如无法满足则记录方案和未实操的原因。旧的 Rocky Linux 三节点项目独立保留。

## 公开前检查

配置使用示例或占位值，真实凭据仅保存在仓库外。提交前按 [公开安全检查](docs/publication-safety.md) 检查文件、历史、截图和日志。GitHub 远端的创建及推送由项目作者手动控制。
