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

## 5. CI 和项目边界

打开 [Application CI](https://github.com/Gao-Zongrui-dev/cloud-ops-project/actions/workflows/ci.yml)，选择一条已确认成功的运行，展示对应提交、容器构建和三个接口的冒烟测试。展示固定 Action 提交版本时直接查看 [工作流](../.github/workflows/ci.yml)，并核对所展示运行对应的提交。

项目实测范围是两台 Rocky 虚拟机上的 Linux 运维、单节点 kind 应用交付、CI、入口排查和恢复演练。后续扩展包括版本可追溯的发布、Gateway API、完整监控和云资源实验。
