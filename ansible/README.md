# Ansible 实验

Ansible 在 `cloud-ops-control` 上运行，通过 SSH 管理 `cloud-ops-node1`。`inventory/hosts.example.yml` 是可公开的清单示例，地址为文档用途的占位地址，不代表真实机器。

将来在控制节点准备环境时，复制示例为本地清单，填入受控节点当前地址；本地清单中的实际地址不提交仓库。不要把密码、私钥或密钥口令写入清单。已完成主机指纹核对和首次 SSH 登录，公钥认证已在禁止密码回退的条件下验证。

控制节点已通过 Rocky Linux AppStream 安装 Ansible Core 2.14.18。实验环境的私有清单位于控制节点 `~/cloud-ops-lab/inventory/inventory.local.yml`，其中的地址可能随 DHCP 变化，不应提交公开仓库。该清单已通过解析和 `ansible -m ping` 连接检查。

从仓库同步时，控制节点目录须包含 `playbooks/`、`roles/`、`collections/`、`scripts/healthcheck.sh`（来自 `ansible/scripts/`）和根目录的 `app/`、`k8s/`。本项目的 Kubernetes Playbook 使用固定 context `kind-cloud-ops-lab`，验证受控主机实际名称及独立单节点集群，不操作其他集群。

## 常用运维入口

| 场景 | Playbook | 操作性质 |
| --- | --- | --- |
| 主机信息检查 | `inspect.yml` | 只读 |
| 服务依赖排查 | `inspect-services.yml` | 只读 |
| Kubernetes 应用巡检 | `inspect-kind-app.yml` | 只读 |
| Kubernetes 应用部署 | `deploy-app-on-kind.yml` | 变更 |
| Pod 自愈演练 | `drill-kind-pod-recovery.yml` | 需显式确认，可能短暂中断 |

排障时优先选择只读任务。执行变更前，先核对 inventory、目标主机和集群，并使用 `ansible-playbook --syntax-check` 检查对应 Playbook。

## 实验操作记录

在控制节点的交互式会话中，加载受保护的项目密钥（如果当前会话已加载则无需重复）：

```bash
eval "$(ssh-agent -s)"
ssh-add ~/.ssh/cloud_ops_ansible
ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -m ping
```

`ssh-add` 可能提示输入私钥口令；不要将口令写入文件。`ping` 检查 SSH 和受控主机模块执行，并非 ICMP ping。关闭会话后如需再次运行，可能需要重新启动或连接密钥代理并加载密钥。

`playbooks/inspect.yml` 是首个项目 Playbook，收集并展示主机名、系统版本、架构和内存，不使用 sudo 修改系统配置。该文件已复制到实验控制节点的 `~/cloud-ops-lab/playbooks/inspect.yml`，并通过语法检查和实际执行。已加载密钥的交互式会话可用下面的命令执行：

```bash
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/inspect.yml
```

`playbooks/manage-lab-file.yml` 在受控用户家目录的 `.local/share/cloud-ops-lab/` 中创建并维护项目文件。实验中首次运行 `changed=2`，第二次运行 `changed=0`；人为添加一行后再次运行，文件任务发生更改，并经读取确认内容恢复。实际结果取决于受控节点已有状态。

`playbooks/inspect-services.yml` 是 Nginx 实验前的只读检查，汇总 SSH、防火墙、SELinux 和 Nginx 状态；实验结果是 sshd、firewalld 运行，SELinux 启用，Nginx 尚未安装。

`playbooks/deploy-nginx.yml` 调用 `roles/nginx` 安装并启动 Nginx，随后从受控节点本机请求默认页面。该操作需要 sudo，不改变 firewalld 或 SELinux 配置。实验中首次运行安装并启动成功、本机 HTTP 检查通过，第二次运行 `changed=0`；跨节点 HTTP 访问问题已通过防火墙规则排查。

实验中在受控节点的活动防火墙区域临时放行 HTTP 后，控制节点请求返回 HTTP 200。控制节点已安装 `collections/requirements.yml` 中指定的 `ansible.posix` 1.5.4；`playbooks/allow-http.yml` 管理实验节点 public 区域的运行时和永久 HTTP 规则。首次执行 `changed=1`，永久规则查询返回 `yes`，第二次执行 `changed=0`；尚未通过 reload 或重启实测持久化后的访问。其他环境应先确认活动区域与访问范围。详见 [故障记录](../docs/incidents/001-nginx-http-unreachable.md)。

`playbooks/publish-nginx-lab.yml` 用 Ansible 管理 Nginx 文档根目录下的项目专用静态页面，并从受控节点本机检查响应和内容。首次运行成功，控制节点已获取预期页面；第二次运行 `changed=0`、`failed=0`。

`playbooks/configure-base.yml` 调用基础 Role，确保受控节点 chrony 安装和 chronyd 服务启用、启动，不变更时区或时间源。两台实验节点曾分别报告 chronyd active；该 Role 已在受控节点执行，返回 `changed=0`、`failed=0`。

`playbooks/install-docker-engine.yml` 在新项目受控节点上安装 Docker Engine、containerd、Buildx 和 Compose 插件，并启用 Docker 服务。它只面向 `cloud-ops-node1` 这套新实验节点，不用于旧 Rocky 集群。执行需要受控用户的 sudo 口令：

```bash
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/install-docker-engine.yml --ask-become-pass
```

该 Playbook 会把 `ops` 加入 `docker` 组；重新登录控制节点到受控节点的 SSH 会话后，非 sudo 的 Docker 命令才会读取新的组成员关系。部署 Playbook 使用 sudo 执行 Docker 命令，因此首次部署不依赖当前会话是否已经刷新组关系。

`playbooks/deploy-app-on-docker.yml` 从控制节点项目目录 `~/cloud-ops-lab/app/` 同步项目 FastAPI 服务，写入受控节点的项目目录，构建 `cloud-ops-lab:dev`，启动 8000 端口容器，并验证 `/health`、`/version` 和非 root 运行用户：

```bash
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/deploy-app-on-docker.yml --ask-become-pass
```

Docker Engine 是本项目的唯一容器运行时主线。Docker CE 仓库访问失败时先记录并解决仓库访问问题，不自动用 Podman 替代。仓库 `app/` 是应用唯一源代码，控制节点需要先同步该目录，再运行部署 Playbook。

进入 P3 前先临时将 `cloud-ops-node1` 提升到至少 4 GiB 内存，再同步并执行 `playbooks/install-kind-kubectl.yml`。该 Playbook 只安装工具，不创建集群。重新登录 node1 使 `docker` 组成员关系生效后，执行 `playbooks/create-kind-cluster.yml`，由 `ops` 用户在 node1 创建 kind 集群并保留自己的 kubeconfig：

```bash
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/install-kind-kubectl.yml --ask-become-pass
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/create-kind-cluster.yml
```

`playbooks/deploy-app-on-kind.yml` 会把仓库 `k8s/` 目录同步到 node1，加载已经构建的 `cloud-ops-lab:dev` 镜像，创建 `cloud-ops` 命名空间、Deployment 和 ClusterIP Service，并等待 Deployment rollout：

```bash
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/deploy-app-on-kind.yml
```

部署检查以实际 Service 的 `/health`、`/` 和 `/version` 响应为准。由 Docker 单容器阶段转入 Kubernetes 后，可在 node1 核实同名容器确实使用项目镜像再停止它，避免同时用两条路径运行应用；保留 `cloud-ops-lab:dev` 镜像作为 kind 的基线，不执行全局镜像清理。

`playbooks/expose-app-on-nodeport.yml` 会创建独立的 `cloud-ops-lab-nodeport` Service，使用固定 TCP 30080 入口。它保留现有 ClusterIP Service 不变，并在 node1 上通过 kind 节点容器地址请求 `/health`，用于低资源环境下的入口路径验证。当前验证覆盖 node1 宿主机到 kind 节点容器的路径，Docker bridge 地址不能直接作为 Windows 或控制节点的跨主机访问地址：

```bash
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/expose-app-on-nodeport.yml
```

`playbooks/inspect-kind-app.yml` 只读收集 kind 节点、应用 Pod、Service、最近事件、应用日志和 node1 上的 Docker 容器状态，作为低资源环境下的第一层故障定位入口，不安装 Prometheus 或 Grafana：

```bash
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/inspect-kind-app.yml
```

`playbooks/drill-kind-pod-recovery.yml` 用显式确认变量执行一次自愈演练。通过项目 Deployment 的 UID 核对 ReplicaSet 与单个 Pod 的所有权，删除已确认的 Pod，等待 Deployment 自动恢复并检查健康和版本，不删除 Deployment 或 Service；单副本演练可能短暂中断：

```bash
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/drill-kind-pod-recovery.yml -e confirm_recovery_drill=true
```

`playbooks/deploy-healthcheck.yml` 部署项目自有的只读巡检脚本，检查受控节点的根分区、内存、负载、`sshd`、`chronyd`、`nginx` 和 SELinux 状态。输出中提示注意时脚本返回非零；默认磁盘使用率阈值为 80%，可以通过脚本的第一个参数调整。脚本部署和运行已在实验环境验证，曾返回 `Overall: OK`；首次传输时发现的 Windows CRLF 换行问题已改为 LF。该检查依赖受控节点提供 Bash、`systemctl`、`df`、`awk` 和 `/proc`，不执行修改系统的命令。

部署后可以在控制节点通过 Ansible 运行已安装的检查脚本：

```bash
ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed \
  -m command \
  -a '/home/ops/.local/share/cloud-ops-lab/bin/cloud-ops-healthcheck'
```
