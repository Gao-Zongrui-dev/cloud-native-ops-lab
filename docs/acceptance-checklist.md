# 项目综合验收清单

目的：确认此前各阶段的实际结果可复查，并区分现有环境的验收与全新环境重建。操作仅限本项目的 `cloud-ops-control`、`cloud-ops-node1` 及 kind 集群 `cloud-ops-lab`；不删除旧集群或无关虚拟机。

## 1. 环境与目录

- Windows：Git 仓库为项目源，提交前核对 `git status --short --branch` 和 `git diff --check`。
- 控制节点：将仓库 `ansible/playbooks/`、`ansible/roles/`、`ansible/collections/`、`ansible/scripts/` 分别同步到 `~/cloud-ops-lab/` 下的同名目录，并同步 `app/`、`k8s/`；私有 `inventory/inventory.local.yml` 由本地示例配置生成，包含当前实验节点的地址，不能提交。`ansible/scripts/healthcheck.sh` 与顶层 `scripts/` 中的发布、监控、入口工具互不冲突，按原目录层级合并。
- node1：应用部署由 Playbook 同步；Gateway、监控与发布实验需要按对应手册同步 `scripts/gateway/`、`scripts/monitoring/`、`scripts/release/` 及 `k8s/` 的相关子目录，保留相对路径，不提交下载的镜像、发布制品和密钥。

## 2. 无破坏性复查

Windows 项目目录：

```powershell
git status --short --branch
git diff HEAD --check
python -m unittest discover -s scripts/release/tests -v
```

在控制节点核对 SSH 身份和受控节点后执行：

```bash
ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -m ping
```

node1（先核对 `hostname`，确认是 `cloud-ops-node1`）：

```bash
docker version
kind version
kubectl version --client
kind get clusters
kubectl --context kind-cloud-ops-lab get nodes
kubectl --context kind-cloud-ops-lab -n cloud-ops get deployment,pods,services
kubectl --context kind-cloud-ops-lab -n cloud-ops rollout history deployment/cloud-ops-lab
kubectl --context kind-cloud-ops-lab get --raw '/api/v1/namespaces/cloud-ops/services/cloud-ops-lab:http/proxy/'
kubectl --context kind-cloud-ops-lab get --raw '/api/v1/namespaces/cloud-ops/services/cloud-ops-lab:http/proxy/health'
kubectl --context kind-cloud-ops-lab get --raw '/api/v1/namespaces/cloud-ops/services/cloud-ops-lab:http/proxy/version'
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh verify
```

合格条件：Ansible 返回 `pong`，kind 节点 Ready，项目应用 1/1，三接口成功且版本与 Deployment 中的 `APP_VERSION` 一致；监控探测成功、Grafana 数据库健康。Gateway 实验结束后允许已清理入口，按 [Gateway 手册](gateway-runbook.md) 重新启动即可，不在验收时重复制造故障。

## 3. 发布和作品集证据

- [发布手册](release-runbook.md)：保存成功 Actions run 链接、完整提交 SHA、run ID、attempt、制品摘要、实际发布后的镜像与版本，以及回滚前后的 revision 与健康验证。
- [演示手册](demo-runbook.md)：沿着基础设施、应用部署、入口、发布、监控和故障恢复的路径演示。已有故障记录用于解释定位与修复，不必重复停机。
- [公开安全检查](publication-safety.md)：截图、日志和任何本地清单先脱敏。公开仓库不包含实际凭据、云状态、私有 IP、镜像归档和访问口令。
- [腾讯云实验](cloud-lifecycle.md)：OpenTofu 配置验证与实际资源生命周期分开记录；未核对账号费用和额度前不创建付费资源。

核心复现顺序：从 [主机与 Ansible](operations-runbook.md) 开始，依照 [Ansible 实验说明](../ansible/README.md) 构建开发镜像、初始化 kind、部署并验收 Service；再按 [发布手册](release-runbook.md) 选择真实 CI 制品变更当前应用，验证发布及回滚；最后使用 [监控手册](monitoring-runbook.md) 核对同一应用的健康和告警恢复。Gateway 是已经验证的入口扩展，按需启动，不是核心链路的运行前置条件。

当前环境中的重放不能替代全新 VM 从零重建。Docker 与部分安装版本、应用基础依赖仍可能随仓库更新；实际版本与镜像摘要应记录在工作日志。如需验收全新环境，另建隔离虚拟机，使用对应版本与步骤复现，不删除现有可用集群。

## 4. 现有环境验收结果

验收日期：2026-12-11。项目仍使用此前建立的两台 Rocky Linux 虚拟机。

| 验收项 | 实际结果 |
| --- | --- |
| Ansible 连接 | 受控节点返回 `pong`，未变更配置 |
| Kubernetes | 节点 Ready，应用 Deployment 1/1、Pod 1/1 Running，ClusterIP 和 NodePort 保留 |
| HTTP 验证 | `/health`、`/`、`/version` 响应均符合预期，回滚后版本为 `dev` |
| CI 制品发布 | 正式 run #6；校验、发布、重复发布与指定 revision 回滚均通过 |
| 入口 | Gateway 实验已验证并清理，现有两个 Service 保留 |
| 监控 | 三组件均正常，探测指标为 1、HTTP 200，Grafana 数据库正常，当前告警列表为空 |

现有环境验收通过。版本快照见 [工作记录](work-log.md)，正式镜像及 revision 证据见 [发布手册](release-runbook.md#5-验收情况)。本次验收不包含从全新 VM 重建、外部告警通知、生产级高可用或真实云资源创建和销毁；演示录像尚未录制。

## 5. 结项结论

本版以本地云原生应用的交付与运维闭环为目标，现有环境已达到交付条件：

- Ansible 配置 Linux 环境，部署非 root Docker 应用并验证访问。
- 将应用交付至 Kubernetes，验证 Service、入口及升级。
- GitHub Actions 构建并测试镜像，维护者选择实际 CI 制品，验证部署、重复发布与回滚。
- 巡检、监控、Pod 自愈、入口故障及服务中断告警均有真实恢复记录。
- 保留操作手册、版本记录和脱敏的故障复盘，支持后续学习和演示。

结项时保持上次验收的健康开发版本及监控配置，不为结项重复制造中断。公有云实操、全新虚拟机重建、外部告警通知和录像均不作为本版完成条件。没有将这些尚未进行的工作标记为已完成，也未承诺生产级高可用。

结项复审补充：核对 Service、Deployment、健康探针及监控目标的静态配置一致性，发布脚本 19 项测试通过；控制节点全部 16 个 Playbook 通过 Ansible 语法检查。

## 6. 最终现场复查

复查在此前真实验收的同一套项目虚拟机进行，不重新部署、不制造中断。

| 检查 | 实际结果 |
| --- | --- |
| Ansible 连接及更新后的只读巡检 | `pong`，`ok=11 changed=0 failed=0` |
| 既有 kind 集群 | 节点 Ready，创建任务跳过，`ok=10 changed=0 skipped=1 failed=0` |
| 更新后的应用验收末段 | 三接口及版本断言通过，`ok=7 changed=0 failed=0` |
| 更新后的自愈演练前置检查 | 所有权及版本检查通过，`ok=14 changed=0 failed=0`；未执行删除操作 |
| 服务及历史 | ClusterIP、NodePort 正常，revision 7、版本 `dev` |
| 清理后健康状态 | 应用 1/1 Running、重启 0；三监控组件正常，健康探测 HTTP 200，Grafana 数据库 `ok`，无当前告警 |

本版实际交付、故障恢复及监控闭环通过复查；全新环境重建、公有云资源创建和新一轮故障演练仍未执行。完整过程见 [工作记录](work-log.md)。
