# 故障记录 004：删除应用 Pod 后由 Deployment 自动恢复

## 目的

验证 Kubernetes Deployment 能否在应用 Pod 被删除后自动创建替代 Pod，并完成 rollout 恢复。该演练只作用于 `cloud-ops` 命名空间中带有项目标签的应用 Pod。

## 执行

在控制节点运行，必须显式确认演练目标：

```bash
ansible-playbook \
  -i ~/cloud-ops-lab/inventory/inventory.local.yml \
  ~/cloud-ops-lab/playbooks/drill-kind-pod-recovery.yml \
  -e confirm_recovery_drill=true
```

Playbook 会记录演练前 Pod，删除 `app.kubernetes.io/name=cloud-ops-lab` 选择器匹配的 Pod，等待 Deployment rollout，再记录恢复后的 Pod。它不会删除 Deployment、Service、Namespace 或 kind 集群。

## 通过标准

- 删除命令只匹配 `cloud-ops` 命名空间和项目标签。
- Deployment rollout 在 120 秒内成功。
- 恢复后的 Pod 为 `1/1 Running`。
- 应用 Service 和原有配置仍然存在。

## 回退

不需要手动创建 Pod。Deployment 控制器负责恢复副本。如果 rollout 超时，先用轻量巡检 Playbook 读取 Pod、events 和日志，再根据原因处理。

## 实际结果

演练前项目 Pod 为 `1/1 Running`。删除 Pod 后，Deployment 创建了名称不同的新 Pod，rollout 成功。复查时新 Pod 为 `1/1 Running`，重启次数为 0，`AGE` 显示 8 秒。Playbook 结果为 `ok=6 changed=1 unreachable=0 failed=0`。本次没有测量从故障开始到 HTTP 服务恢复的完整时长。
