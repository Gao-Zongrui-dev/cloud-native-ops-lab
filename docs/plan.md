# 项目实施与验收

## 目标

在两台独立的 Rocky Linux 虚拟机上完成云原生应用交付与运维实验：从环境配置、镜像构建、集群部署到持续集成、受控发布、监控、故障处理及恢复，形成可复查的操作链路。项目已按此范围完成。

## 实施阶段

| 阶段 | 实施内容 | 验收依据 |
| --- | --- | --- |
| 1. 环境准备 | 检查 Windows、VMware、Linux 运行资源和仓库安全基线；使用两台独立 Rocky 主机 | 节点身份、SSH 及实际版本记录 |
| 2. 主机自动化 | Ansible 管理 SSH 连通、chronyd、Nginx、firewalld、文件配置和巡检 | 多次执行、配置恢复和跨节点 HTTP 访问 |
| 3. 容器交付 | 从唯一应用源码构建 FastAPI 镜像，部署非 root 容器 | 三接口、健康状态及 UID 10001 |
| 4. Kubernetes | 创建单节点 kind，加载镜像，部署 Deployment、Service、探针和资源限制 | 节点 Ready、应用运行、版本升级及回滚 |
| 5. 入口与网络 | ClusterIP、port-forward、NodePort、Gateway API | 入口访问、跨节点转发、错误后端恢复 |
| 6. CI 与受控发布 | 构建测试、正式镜像制品、摘要校验、发布和回滚 | [成功运行 #6](https://github.com/Gao-Zongrui-dev/cloud-native-ops-lab/actions/runs/48933193028)；revision 5→6→6→7 |
| 7. 监控与恢复 | 只读巡检、事件和日志、Pod 自愈、Prometheus HTTP 探测及 Grafana | 服务中断告警触发、恢复，探测返回 200 |
| 8. 交付验收 | 操作手册、故障复盘、Git 记录及既有环境现场复查 | [综合验收清单](acceptance-checklist.md) |

## 工程取舍

- 采用 Rocky Linux 自带的 systemd、dnf、firewalld 和 SELinux 完成 Linux 运维实践。Windows 容器运行后端发生故障时，容器及 kind 实验迁移至 Rocky 受控节点。
- 使用单节点 kind 和单一 FastAPI 应用承载实验，避免引入与目标无关的中间件。应用镜像使用非 root 用户，并配置明确的运行资源边界。
- GitHub 托管运行器负责 CI；维护者下载已通过测试的制品并受控发布。镜像关联提交和运行标识，保留可核对的回滚路径。
- Gateway 路由和监控使用项目独立资源；镜像仓库连接异常时使用可校验的官方发布制品作为本地构建备用路线。

## 验收标准

- 主机与集群目标明确，操作过程中不修改无关主机或集群。
- 从代码、镜像到部署版本均可追溯，三个应用接口的实际响应符合预期。
- 服务监控、故障定位和恢复存在真实结果；变更前后均可核对状态。
- 操作手册包含启动、检查、停止、恢复及清理步骤，真实凭据与私有配置保留在仓库外。

现场验收以既有本地实验环境为对象。各阶段实际版本、问题处理和复查数据见 [工作日志](work-log.md)；交付标准及最终结果见 [综合验收清单](acceptance-checklist.md)。
