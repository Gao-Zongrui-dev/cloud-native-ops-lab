# cloud-native-ops-lab

基于 Ansible 与 Kubernetes 的云原生应用自动化交付与运维实践。

在两台本地 Rocky Linux 虚拟机上，以一个 FastAPI 服务为运维对象，完成主机配置、容器化、应用部署、版本发布与回滚、服务监控及故障恢复。项目按上述目标完成实施并通过现场验收。

## 项目架构

```mermaid
flowchart LR
    Win[Windows / Git / Xshell] -->|SSH| Control[Rocky Linux / Ansible]
    Control -->|SSH| Node[Rocky Linux / Docker Engine]
    Node --> Kind[kind / Kubernetes]
    Kind --> App[FastAPI Deployment / Service]
    Win --> Repo[GitHub]
    Repo --> CI[GitHub Actions]
    CI -->|经过校验的镜像制品| Node
    Kind --> Gateway[Gateway API]
    Gateway --> App
    Kind --> Monitoring[Prometheus / Grafana]
    Monitoring -->|健康探测| App
```

控制节点使用 Ansible 管理受控节点；Docker Engine 与 kind 运行在受控节点。GitHub Actions 完成镜像构建、自动化测试和制品归档，由维护者选择通过测试的制品并发布至集群。Gateway 为按需启停的实验入口，监控组件保留运行。

## 实施成果

| 模块 | 完成内容 |
| --- | --- |
| Linux 与网络 | SSH 公钥认证、systemd、Nginx、firewalld、SELinux、主机巡检与跨节点访问排障 |
| Ansible | 主机环境配置、应用部署、幂等性验证及只读巡检 |
| Docker | FastAPI 镜像构建、非 root 运行、健康检查和版本接口 |
| Kubernetes | Deployment、Service、资源限制、探针、NodePort、Gateway API、滚动更新及 Pod 自愈 |
| CI 与发布 | GitHub Actions 测试和构建、镜像摘要校验、受控发布、重复发布及指定 revision 回滚 |
| 监控与故障恢复 | Prometheus、Blackbox Exporter、Grafana、服务健康探测及告警恢复演练 |

详细实施与验收结果见 [项目实施记录](docs/plan.md)。

## 验收结果

- Ansible 连接返回 `pong`，最终只读巡检 `ok=11 changed=0 failed=0`。
- Kubernetes 节点 Ready，应用 Deployment 1/1、Pod 1/1 Running，重启次数为 0。三个 HTTP 接口均通过验证。
- [GitHub Actions #6](https://github.com/Gao-Zongrui-dev/cloud-native-ops-lab/actions/runs/48933193028) 生成的正式镜像制品经过摘要校验后导入 kind。发布 revision 由 5 更新至 6，重复发布保持 6，指定 revision 5 回滚后生成 revision 7，应用恢复为健康的 `dev` 版本。
- Prometheus、Blackbox Exporter、Grafana 均正常运行；`probe_success=1`，HTTP 状态码 200，Grafana 数据库健康。已验证服务中断告警与恢复。
- 16 个 Ansible Playbook 通过语法检查，19 项发布脚本单元测试通过。

完整环境及验证记录见 [综合验收清单](docs/acceptance-checklist.md) 和 [工作日志](docs/work-log.md)。

## 操作手册

- [主机与 Ansible 部署](ansible/README.md) · [Linux 基础运维与排障](docs/operations-runbook.md)
- [应用 Dockerfile 与接口](app/README.md)
- [Kubernetes 入口与 Gateway API](docs/gateway-runbook.md)
- [CI 镜像制品发布与回滚](docs/release-runbook.md)
- [Prometheus/Grafana 监控与恢复](docs/monitoring-runbook.md)
- [项目综合演示](docs/demo-runbook.md) · [项目质量基线](docs/quality-baseline.md)

## 故障复盘

| 记录 | 实际问题 |
| --- | --- |
| [001](docs/incidents/001-nginx-http-unreachable.md) | Nginx 本机可访问、跨节点 HTTP 不通 |
| [002](docs/incidents/002-kind-port-forward-rollout.md) | 滚动更新替换 Pod 后端口转发中断 |
| [003](docs/incidents/003-kind-bridge-cross-host.md) | kind Docker bridge 地址的跨主机访问限制 |
| [004](docs/incidents/004-kind-pod-self-healing.md) | Pod 自愈及恢复验证 |
| [005](docs/incidents/005-image-registry-connectivity.md) | 镜像仓库连接故障及可校验的本地构建备用路线 |

## 项目目录

| 目录 | 内容 |
| --- | --- |
| [`ansible/`](ansible/) | 主机配置与自动化部署 |
| [`app/`](app/) | FastAPI 服务及 Dockerfile |
| [`k8s/`](k8s/) | Kubernetes 应用、入口与监控清单 |
| [`scripts/`](scripts/) | [发布、监控、Gateway 和预检工具索引](scripts/README.md) |
| [`.github/workflows/`](.github/workflows/) | GitHub Actions 工作流 |
| [`docs/`](docs/) | 实施记录、操作手册与故障复盘 |

## 实验范围

本项目是两台本地虚拟机上的独立实验，不作为生产高可用集群使用。单节点、单副本应用在故障演练时可能出现短暂中断；CI 制品采用人工受控发布。凭据、私有清单、镜像归档均不进入 Git 仓库，详见 [公开安全检查](docs/publication-safety.md)。
