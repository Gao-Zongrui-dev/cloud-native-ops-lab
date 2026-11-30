# cloud-ops-project

基于 Rocky Linux、Ansible 和 Kubernetes 的云原生应用交付与运维实践。项目面向个人学习与求职展示，按阶段建设自动化、容器部署、发布回滚和故障排查能力。

> A learning project for Linux automation, container delivery, Kubernetes operations and incident response. It is being built incrementally with reproducible instructions and evidence.

## 当前状态

项目处于 **P4 基线完成、P5 CI 已验证和 P6 轻量巡检已验证阶段**。FastAPI 已在 Rocky `cloud-ops-node1` 的 Docker Engine 上构建并运行，kind 单节点集群已创建并 Ready，应用 Deployment rollout、Pod 健康状态、ClusterIP Service、port-forward、版本升级、回滚和独立 NodePort 入口均已验证。GitHub Actions `Application CI` 已在 `master` 分支成功运行，完成 Python 编译、Docker 构建、容器启动和三个接口冒烟测试。P6 只读巡检已收集节点、Pod、Service、事件、应用日志和 Docker 容器状态。当前 NodePort 已验证 node1 宿主机到 kind 节点容器的路径，Windows 到 node1 的跨主机入口以及 Gateway API 控制器仍待单独验证。Windows Docker Desktop 后端验证受到 WSL/HNS 故障影响。完整监控栈和云资源仍待完成。两台 Rocky Linux 虚拟机、Ansible 连接、Nginx 页面和基础防火墙实验已完成验证。各项的实际状态与限制见工作记录。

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

详见 [项目执行计划](docs/plan.md)、[环境预检](docs/preflight.md)、[Rocky 容器路线 V2](docs/project-route-v2-rocky-container.md) 和 [项目工作记录](docs/work-log.md)。

Ansible 清单模板及当前状态见 [Ansible 实验](ansible/README.md)，操作和排查方法见 [运维手册](docs/operations-runbook.md)。

## 范围与限制

这是个人实验环境。kind 单节点不代表生产集群高可用或多节点故障处理经验。腾讯云资源需事先核对价格和学生额度，累计预算上限为 20 元；如无法满足则记录方案和未实操的原因。旧的 Rocky Linux 三节点项目独立保留。

## 公开前检查

配置使用示例或占位值，真实凭据仅保存在仓库外。提交前按 [公开安全检查](docs/publication-safety.md) 检查文件、历史、截图和日志。GitHub 远端的创建及推送由项目作者手动控制。
