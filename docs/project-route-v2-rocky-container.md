# 项目路线 V2：Rocky Linux Docker Engine 主线

## 这次路线调整解决什么问题

Windows Docker Desktop 当前无法作为本项目的容器运行环境。Docker VMM 可以完成镜像构建，但容器创建后保持 `Created`，没有启动进程和日志。切换到 WSL2 时，Docker Desktop 注册自己的 `docker-desktop` 发行版又在 `Wsl/Service/RegisterDistro/CreateVm/0x8007273f` 失败。

这两个错误发生在 Windows 的 WSL、HNS 虚拟网络和 VM 创建层。它们没有涉及 FastAPI 源码、Dockerfile 或镜像内的 Uvicorn 进程。继续重复构建镜像和运行容器不会改变故障层级。

项目主线因此改为在新建的 Rocky Linux `cloud-ops-node1` 上运行 Docker Engine。Windows 主机保留为 Xshell、代码编辑和 SSH 客户端。`cloud-ops-control` 继续作为 Ansible 控制节点。旧的 Rocky 三节点项目不在本路线范围内。

## 新架构

```mermaid
flowchart LR
    W[Windows 主机\n代码与 Xshell] --> C[cloud-ops-control\nAnsible]
    C --> N[cloud-ops-node1\nRocky Linux 9.8]
    N --> D[Docker Engine\ncontainerd / Buildx / Compose]
    D --> A[FastAPI 容器\n8000/tcp]
    N --> K[后续 kind 单节点\n同一 Docker Engine]
```

项目的自动化、容器、网络和健康检查证据仍然完整保留。变化是容器运行时从 Windows Docker Desktop 移到了 Linux 主机上的 Docker Engine。

## 为什么使用虚拟机作为运行环境

最初把 Docker Desktop 放在 Windows 主机上，是因为本地构建 FastAPI 镜像通常比较快，也方便演示本地接口。现在已经有 `cloud-ops-control` 和 `cloud-ops-node1` 两台专用虚拟机，继续依赖 Windows 的 WSL、HNS 和 Docker Desktop 虚拟机管理层会增加主机层故障面。

新路线把职责固定下来：Windows 只负责编辑代码和使用 Xshell，控制节点负责 Ansible，受控节点负责 Docker 和后续 kind。这样大多数变更都发生在可重建的 Linux 虚拟机内，误操作的影响范围集中在项目节点和项目磁盘。VMware NAT 网络仍然保留，用于控制节点和受控节点之间的 SSH、HTTP 与 Ansible 通信。

虚拟机隔离降低了主机系统被项目配置直接影响的范围，但虚拟机仍然会占用 Windows 的 CPU、内存和磁盘。运行多台 VM 时需要控制资源总量，并在进行大范围变更前保存项目虚拟机快照。

## 虚拟机资源建议

当前两台 VM 的 2 vCPU、3 GiB 内存和 25 GiB 磁盘可以先完成 Docker Engine 安装、FastAPI 构建和接口验证，不需要为了 P2 立即扩容。

本项目允许在进入 P3 kind 阶段前临时把 `cloud-ops-node1` 提升到至少 4 GiB 内存。P2 阶段先使用当前 3 GiB 完成 Docker Engine 和 FastAPI 验证。临时扩容属于 VMware 虚拟机配置调整，不改变项目源代码和 Ansible 逻辑；扩容前关闭 node1，完成 kind 阶段后可以恢复原配置。

进入 kind 单节点 Kubernetes 阶段前，建议调整为：

| 虚拟机 | 当前配置 | P2 Docker 应用 | P3 kind 单节点建议 |
| --- | --- | --- | --- |
| `cloud-ops-control` | 2 vCPU / 3 GiB / 25 GiB | 保持 | 保持，最多增加到 4 GiB 内存 |
| `cloud-ops-node1` | 2 vCPU / 3 GiB / 25 GiB | 保持可用 | 4 vCPU / 4–6 GiB / 40–60 GiB |

如果 Windows 主机只有 16 GiB 内存，node1 先调整到 4 GiB，控制节点保持 3 GiB，并在运行 VMware 虚拟机时关闭 Docker Desktop。监控栈和多节点 Kubernetes 暂不放入这台主机。若主机内存达到 32 GiB，再考虑给 node1 6 GiB，并为后续 Prometheus、Grafana 预留资源。

磁盘扩容应在 node1 关机后进行，并在 Rocky 内部完成分区和 XFS 文件系统扩展。扩展前保存快照，扩展后执行 `df -h` 验证容量。25 GiB 磁盘可以完成当前 Docker 应用，但多个 Python 基础镜像、kind 节点镜像和 Kubernetes 日志会逐渐消耗空间。

## 含金量影响

这次调整不会降低项目的含金量。对 Linux 运维、云平台运维、DevOps 和初级 SRE 岗位，Rocky Linux 上的 Docker Engine 更接近服务器上的实际工作环境。新路线可以展示下面这些能力：

- 使用 DNF、Docker CE 仓库和 systemd 安装并管理 Docker Engine。
- 理解 Docker Engine、containerd、Buildx 和 Compose 的关系。
- 使用 Ansible 通过 SSH 进行幂等安装、配置、构建和发布。
- 管理 firewalld、SELinux、服务状态和跨节点访问。
- 使用非 root 容器、健康检查、版本端点和标准输出日志。
- 在 Windows 后端故障时分析错误边界，做出可解释的运行环境取舍。

Windows WSL/Docker Desktop 故障也会保留为一份真实故障记录。面试时可以说明 Windows 11 家庭版的 WSL/HNS `CreateVm` 错误如何影响 Docker VMM 和 WSL2 后端，以及为什么将项目运行时迁移到 Rocky Linux。这个过程体现了诊断、风险控制和替代方案设计。

需要如实说明的限制包括：项目使用单节点 Docker Engine，后续 kind 是单节点 Kubernetes，不代表生产高可用集群；Windows WSL2 和 Docker Desktop 集成不作为已完成能力；云资源仍按预算条件决定是否实操。

## 与原路线的差异

| 项目 | 原路线 | 新路线 |
| --- | --- | --- |
| 容器运行位置 | Windows Docker Desktop | Rocky `cloud-ops-node1` |
| Linux 容器后端 | Docker VMM 或 WSL2 | 原生 Linux Docker Engine |
| 构建镜像位置 | Windows PowerShell | Rocky node1，通过 Ansible 触发 |
| Ansible 角色 | 主要管理 Nginx 和基础服务 | 继续管理基础服务，并安装 Docker、构建和运行应用 |
| Kubernetes 计划 | 依赖 Windows Docker Desktop | 后续在 node1 的 Docker Engine 上运行 kind |
| Windows WSL2 | 项目运行前置 | 独立故障排查支线 |
| 旧 Rocky 三节点 | 保持独立 | 继续保持独立，不使用、不修改 |

## 全部实施流程

### 0. 冻结和确认目标

先保留当前 Windows Docker Desktop 的镜像和数据，不选择 Clean up data 或 Reset to factory defaults。项目源代码位于 Windows 工作区，运行时迁移不会丢失源码。

目标节点必须确认是新建的 `cloud-ops-node1`。在控制节点执行：

```bash
hostname
ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -m ping
```

预期只有 `cloud-ops-node1` 返回 `pong`。如果清单出现旧 Rocky 三节点地址，先停止操作并修正私有清单。

两个新 Playbook 还带有 `inventory_hostname == cloud-ops-node1` 的保护断言。即使误用了包含其他主机的清单，任务也会在修改系统前失败。这个保护不能替代执行前检查，但可以降低误操作旧集群的风险。

### 1. 将新 Playbook 同步到控制节点

需要把仓库中的下面两个文件复制到控制节点：

```text
ansible/playbooks/install-docker-engine.yml
ansible/playbooks/deploy-app-on-docker.yml
```

目标目录为：

```text
~/cloud-ops-lab/playbooks/
```

可以使用 Xshell 的 SFTP，也可以从 Windows PowerShell 使用 OpenSSH `scp`。同步后在控制节点执行：

```powershell
$repo = (Get-Location).Path  # Run from the local repository root.
$key = Read-Host 'Path to the dedicated SSH private key'
$known = Read-Host 'Path to the verified known_hosts file'
$control = Read-Host 'Current control node IP'

scp -i $key -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=$known `
  "$repo\ansible\playbooks\install-docker-engine.yml" `
  "$repo\ansible\playbooks\deploy-app-on-docker.yml" `
  "ops@${control}:~/cloud-ops-lab/playbooks/"
```

如果当前 Windows 到控制节点的 SSH 连接被防火墙重置，使用 Xshell 的 SFTP 面板把两个文件放入同一目录。这个同步动作只覆盖新项目 Playbook，不会传输或修改旧 Rocky 集群文件。

```bash
ansible-playbook --syntax-check \
  -i ~/cloud-ops-lab/inventory/inventory.local.yml \
  ~/cloud-ops-lab/playbooks/install-docker-engine.yml

ansible-playbook --syntax-check \
  -i ~/cloud-ops-lab/inventory/inventory.local.yml \
  ~/cloud-ops-lab/playbooks/deploy-app-on-docker.yml
```

语法检查通过后才执行安装。实际密码不写入 Playbook、清单或仓库。

### 2. 预检新节点

```bash
ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -m setup \
  -a 'filter=ansible_distribution,ansible_distribution_version,ansible_memtotal_mb,ansible_processor_vcpus,ansible_mounts'

ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'getenforce'

ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'firewall-cmd --get-active-zones'
```

预期节点为 Rocky Linux 9.8，内存约 3 GiB，CPU 和磁盘空间满足单节点练习。SELinux 可以保持 Enforcing。Docker Engine 安装不要求关闭 SELinux。

### 3. 安装 Docker Engine

```bash
ansible-playbook \
  -i ~/cloud-ops-lab/inventory/inventory.local.yml \
  ~/cloud-ops-lab/playbooks/install-docker-engine.yml \
  --ask-become-pass
```

Playbook 会执行以下动作：

1. 安装 `dnf-plugins-core`。
2. 写入 Docker CE CentOS/RHEL 仓库配置。
3. 安装 `docker-ce`、`docker-ce-cli`、`containerd.io`、Buildx 和 Compose 插件。
4. 通过 systemd 启用并启动 Docker 服务。
5. 将项目用户 `ops` 加入 `docker` 组。
6. 输出 Docker 服务端版本。

安装后验证：

```bash
ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'systemctl is-enabled docker'

ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'systemctl is-active docker'

ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'docker version'

ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'docker buildx version'

ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'docker compose version'
```

由于 `ops` 的新组成员关系需要新的登录会话才能生效，交互式 Docker 命令应在重新连接 SSH 后执行。部署 Playbook 使用 sudo 执行 Docker 命令，因此首次部署不依赖当前会话是否已经刷新组关系。

Docker CE 是本项目容器运行时的唯一主线。如果 Docker CE 外部仓库暂时无法访问，先记录仓库访问错误并解决网络、DNS 或仓库访问问题。Podman 不会自动替代 Docker Engine，也不作为本路线的无提示兜底。以后如果需要比较 Podman，可以单独建立扩展实验并独立记录运行时、命令和验证结果。

### 4. 部署 FastAPI 应用

```bash
ansible-playbook \
  -i ~/cloud-ops-lab/inventory/inventory.local.yml \
  ~/cloud-ops-lab/playbooks/deploy-app-on-docker.yml \
  --ask-become-pass
```

Playbook 会在 node1 的以下目录写入应用构建内容：

```text
/home/ops/.local/share/cloud-ops-lab/app/
```

它会构建镜像 `cloud-ops-lab:dev`，删除同名旧容器，启动：

```text
cloud-ops-lab
0.0.0.0:8000 -> 8000/tcp
APP_VERSION=dev
```

容器中的应用用户为 UID 10001，健康检查访问容器内的 `/health`。

### 5. 验证应用和容器安全属性

Playbook 已经会在 node1 本机检查 `/health` 和 `/version`。完成后再执行以下证据采集：

```bash
ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'docker ps --all --filter name=cloud-ops-lab'

ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'docker logs --tail 50 cloud-ops-lab'

ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a "docker inspect --format '{{.Config.User}}|{{.State.Status}}|{{.State.Health.Status}}' cloud-ops-lab"

ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'docker exec cloud-ops-lab id'
```

预期结果包括 `running`、`healthy` 和 UID 10001。日志应能看到 Uvicorn 启动信息和请求记录。应用端点为：

```bash
curl --noproxy '*' -i http://<NODE1_IP>:8000/
curl --noproxy '*' -i http://<NODE1_IP>:8000/health
curl --noproxy '*' -i http://<NODE1_IP>:8000/version
```

如果 8000/tcp 未放行，只先使用 node1 本机检查。跨节点访问需要单独增加 firewalld 规则，并记录访问范围。

### 6. 验证幂等性和恢复

再次运行部署 Playbook，记录镜像构建任务和容器启动任务的实际状态。应用部署本身允许更新容器，因此第二次运行可能会重建或重启，这是发布动作的预期行为。安装 Docker Playbook 第二次运行应主要返回 `ok`。

随后进行可控故障演练：

```bash
ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'docker stop cloud-ops-lab'

ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -b -K \
  -m command -a 'docker start cloud-ops-lab'
```

重新检查 `/health`、容器健康状态和日志，形成一份容器启动故障记录。不要在故障演练中删除镜像，除非清理步骤已经单独确认。

### 7. 继续 Kubernetes 阶段

Docker Engine 验证完成后，P3 仍按原计划进行。kind、kubectl 和 kind 单节点集群都直接运行在 `cloud-ops-node1` 的 Docker Engine 上。Windows 通过 Xshell SSH 登录 node1 使用 kubectl，后续再由 Ansible 封装创建、部署和销毁命令：

1. 在 node1 安装 kind 和 kubectl。
2. 创建单节点 kind 集群。
3. 使用同一 Docker Engine 构建应用镜像。
4. 使用 `kind load docker-image` 将镜像加载到集群节点。
5. 部署 Deployment、Service 和探针；ConfigMap 与 Secret 在应用出现对应配置需求后再加入。
6. 通过 `kubectl rollout status`、`kubectl get pods`、`kubectl logs` 和端口转发验证。
7. 做一次版本升级和回滚。

访问路径为 `Windows → Xshell/SSH → cloud-ops-node1 → kubectl port-forward → Service → Pod`。先用该路径完成验证，再考虑从控制节点通过 Ansible 远程封装操作，避免一开始同时引入 kubeconfig、远程端口和权限管理复杂度。

node1 当前约 3 GiB 内存，因此 P2 保持单容器。进入 P3 前允许临时提升到至少 4 GiB，再创建 kind 单节点集群。即使临时扩容，也保持单节点、单应用和有限资源请求，不在该节点同时运行大型监控栈或多节点 Kubernetes。

应用 Service 验证可以在 node1 上开一个临时端口转发会话：

```bash
kubectl port-forward --namespace cloud-ops service/cloud-ops-lab 18000:8000
```

再从 node1 的另一个会话请求：

```bash
curl --noproxy '*' -i http://127.0.0.1:18000/health
curl --noproxy '*' -i http://127.0.0.1:18000/version
```

版本演练可以使用 Deployment 环境变量触发滚动更新，再使用 rollout undo 回滚：

```bash
kubectl set env --namespace cloud-ops deployment/cloud-ops-lab APP_VERSION=v2
kubectl rollout status --namespace cloud-ops deployment/cloud-ops-lab --timeout=120s
kubectl rollout history --namespace cloud-ops deployment/cloud-ops-lab
kubectl rollout undo --namespace cloud-ops deployment/cloud-ops-lab
kubectl rollout status --namespace cloud-ops deployment/cloud-ops-lab --timeout=120s
```

### 8. 后续 CI 和云实验

CI 仍然可以在 GitHub 托管运行器上执行 lint、构建和安全检查。部署由维护者手动执行脚本或 Ansible，不把个人电脑注册为公开仓库的自托管 runner。

腾讯云阶段的预算、学生资格和资源销毁要求不变。Docker 运行时迁移到 Rocky 不会改变云资源阶段的预算限制。

## 文件修改和影响

当前已经新增或修改：

- `ansible/playbooks/install-docker-engine.yml`，新增 Docker Engine 安装和 systemd 管理。
- `ansible/playbooks/deploy-app-on-docker.yml`，新增 FastAPI 镜像构建、容器启动、健康检查和非 root 验证。
- `ansible/README.md`，增加 Docker 安装和应用部署说明。
- `docs/operations-runbook.md`，增加 Rocky Docker 运行顺序。
- `docs/work-log.md`，记录 Windows 后端故障和备用路线的当前状态。
- `README.md`，将项目状态更新为已进入 FastAPI 容器化验证，并说明 Rocky 备用运行环境。

当前没有修改：

- `app/src/main.py` 的接口行为。
- `app/Dockerfile` 的非 root、端口和健康检查设计。
- 已验证的 Nginx、firewalld、SELinux 和 chrony 配置。
- 旧 Rocky 三节点项目和其虚拟机文件。
- Windows Docker Desktop 的镜像和 VMM 数据。

第一次 P2 验证曾临时使用 Playbook 内嵌内容，优先证明 Docker Engine、容器启动和接口健康检查。P2 验证成功后，部署 Playbook 已改为从控制节点的 `~/cloud-ops-lab/app/` 同步仓库源文件，公开仓库最终只保留 `app/` 这一份应用源代码。重新执行前需要先通过 SFTP 或 `scp` 上传整个 `app/` 目录，并重新做语法检查。

## 完成标准

新路线完成后，项目应具备以下可复核证据：

- `cloud-ops-node1` 上 Docker 服务已启用并运行。
- `docker version`、Buildx 和 Compose 插件可用。
- `cloud-ops-lab:dev` 构建成功。
- 容器状态为 `running`，健康状态为 `healthy`。
- `/`、`/health` 和 `/version` 返回预期 JSON。
- 容器用户不是 root。
- Ansible 重复执行结果和变化原因已记录。
- 至少一份容器停止、恢复或健康检查失败的故障记录已完成。
- 后续 kind 单节点部署明确标注资源限制和非生产属性。

## 参考资料

- [Docker Desktop Windows 安装与后端](https://docs.docker.com/desktop/setup/install/windows-install/)
- [Docker Desktop Virtual Machine Manager](https://docs.docker.com/desktop/features/vmm/)
- [Microsoft WSL 基本命令](https://learn.microsoft.com/en-us/windows/wsl/basic-commands)
