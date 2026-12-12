# 项目演示手册

这份手册用于 10–15 分钟的面试或录屏。用 `cloud-ops-control` 跑 Ansible，用 `cloud-ops-node1` 操作 kind。开场前确认两台虚拟机在线、控制节点上的私有清单指向当前 node1、`ops` 可以访问项目集群，并准备好已脱敏的故障记录。公开录屏时隐藏私有清单、真实地址和终端里的凭据信息。

## 1. 环境选择和健康基线

我在 Windows 上遇到 Docker Desktop 无法启动 Linux 容器的问题。为了继续验证容器交付，我把运行环境迁到了两台 Rocky Linux 虚拟机。`cloud-ops-control` 通过 SSH 执行 Ansible，`cloud-ops-node1` 运行 Docker Engine 和单节点 kind，FastAPI 作为集群中的应用负载。

在 `cloud-ops-control` 执行下面两条命令。先看 `pong`，再看巡检输出里的 Pod、Service、事件和应用日志。此前实测巡检的结果是 `ok=8 changed=0 unreachable=0 failed=0`。

```bash
ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -m ping
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml \
  ~/cloud-ops-lab/playbooks/inspect-kind-app.yml
```

展示 [Dockerfile](../app/Dockerfile) 和 [Deployment](../k8s/deployment.yml)。应用以 UID 10001 运行，Docker 和 Kubernetes 都用 `/health` 做检查。应用镜像在 node1 上构建，再由 `kind load docker-image` 放入 kind。`imagePullPolicy: Never` 对应这条本地镜像交付路径。

## 2. 应用访问与入口排查

在 `cloud-ops-node1` 的第一个会话启动临时转发，保留这个终端。`kind-cloud-ops-lab` 是项目集群的 kubectl context。

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops port-forward \
  --address 127.0.0.1 service/cloud-ops-lab 18000:8000
```

在 node1 的第二个会话请求应用：

```bash
curl --noproxy '*' -fsS --max-time 5 http://127.0.0.1:18000/health
curl --noproxy '*' -fsS --max-time 5 http://127.0.0.1:18000/version
```

默认部署下，这两个接口分别返回 `{"status":"ok"}` 和 `{"version":"dev"}`。如果演示机上的版本不同，先保留实际基线再决定是否演示变更。

我从 node1 验证了 kind 的 NodePort，又从控制节点测试了同一个 Docker bridge 地址。第一次成功，第二次连接被重置。我把入口临时移到 node1 的 VMware 网络地址，由控制节点请求 `/health` 收到 HTTP 200，随后停止转发并撤销临时防火墙规则。现场讲解可以直接展示 [跨虚拟机访问记录](incidents/003-kind-bridge-cross-host.md)。

## 3. 版本变更和回滚

在 `cloud-ops-node1` 确认 `/version` 返回 `dev` 后，先停止当前转发，再执行以下命令：

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops set env \
  deployment/cloud-ops-lab APP_VERSION=v2
kubectl --context kind-cloud-ops-lab -n cloud-ops rollout status \
  deployment/cloud-ops-lab --timeout=120s
```

用第 2 节的命令重新建立转发，确认 `/version` 返回 `v2`，再停止转发并回滚：

```bash
kubectl --context kind-cloud-ops-lab -n cloud-ops rollout undo deployment/cloud-ops-lab
kubectl --context kind-cloud-ops-lab -n cloud-ops rollout status \
  deployment/cloud-ops-lab --timeout=120s
```

重新建立转发，确认 `/version` 恢复为 `dev`，最后结束临时转发。这个实验通过环境变量修改 Pod 模板，展示 Deployment 的发布和回滚行为。之前旧转发随旧 Pod 退出的现象见 [端口转发故障记录](incidents/002-kind-port-forward-rollout.md)。

## 4. Pod 自愈

我在实验集群里删除了一个应用 Pod，观察 Deployment 的可用副本从 `0/1` 恢复，新 Pod 为 `1/1 Running`，名称与删除前不同。Playbook 记录为 `ok=6 changed=1 unreachable=0 failed=0`。

现场可以展示 [自愈演练记录](incidents/004-kind-pod-self-healing.md)。如需实操，先按记录里的步骤核对集群、命名空间和应用 Pod。当前 Deployment 只有一个副本，替换 Pod 期间服务可能短暂不可用。可接受中断时，再从控制节点运行演练。

## 5. Gateway API 与监控

原有集群不用重建即可验证 Gateway API。node1 的官方镜像拉取一度失败，最终使用可校验的官方发布二进制构建本地控制器与 Envoy。已保留这两个本地镜像，可在 node1 执行：

```bash
cd ~/cloud-ops-lab
GATEWAY_CONTROLLER_SOURCE=local GATEWAY_ENVOY_SOURCE=local \
  bash scripts/gateway/entry.sh setup
bash scripts/gateway/entry.sh drill
bash scripts/gateway/entry.sh cleanup
```

结合 [入口实验手册](gateway-runbook.md)，展示 Gateway Programmed、Route 条件、错误后端 HTTP 500 和修正后 HTTP 200。正常路由在演练期间保持健康。

监控实验已部署 Prometheus、Blackbox Exporter 与 Grafana。检查三个组件及探测状态：

```bash
bash ~/cloud-ops-lab/scripts/monitoring/monitoring.sh verify
```

按 [监控运维手册](monitoring-runbook.md) 的 SSH 隧道步骤访问仪表盘，展示健康探测状态与响应码。此次实测将应用副本降为 0，观察 `CloudOpsHealthDown` firing，恢复后探测变回 1、告警消除。现场演示可直接讲解这份记录，不一定再次制造服务中断。

## 6. CI 和项目边界

打开 [Application CI #6](https://github.com/Gao-Zongrui-dev/cloud-ops-project/actions/runs/48933193028)，展示对应提交、19 项发布脚本测试、容器构建、三个接口的冒烟测试及镜像制品。展示固定 Action 提交版本时直接查看 [工作流](../.github/workflows/ci.yml)，并核对所展示运行对应的提交。

接着展示 [正式制品发布记录](release-runbook.md#5-验收情况)：同一个 CI 镜像经过校验后直接导入 kind，而不是在 node1 再构建。Deployment 从 revision 5 更新至 6，应用版本为 CI 的完整提交 SHA；重复发布保持 revision 6，指定 revision 5 回滚后生成 revision 7，应用恢复为 `dev`。现场可查看 rollout 历史及当前健康状态，不必再次变更运行中的应用。

项目实测范围是两台 Rocky 虚拟机上的 Linux 运维、单节点 kind 应用交付、CI 与受控发布、Gateway API、监控和恢复演练，现有环境已通过本版结项验收。OpenTofu 配置已完成验证和离线测试；实际公有云操作、全新 VM 重建和演示录屏为后续扩展，尚未完成。单节点、单副本和临时监控数据的限制须如实说明。
