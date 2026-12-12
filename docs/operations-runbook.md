# Linux 与 Ansible 实验运维手册

## 范围与状态

本手册描述已在两台新建 Rocky Linux 9.8 虚拟机上运行过的基础实验。控制节点安装 Ansible Core 2.14.18，通过 SSH 管理一台受控节点；当前不是生产高可用环境。Windows Docker Desktop 受到主机 WSL/HNS 虚拟网络故障影响，容器运行备用流程放在新建的 `cloud-ops-node1` 上。Kubernetes 单节点 kind 集群、FastAPI Deployment、ClusterIP Service、NodePort 入口和 CI 已完成验证，云资源尚未部署。

实验已验证 SSH 公钥认证、Ansible 连通性、只读事实采集、用户目录文件的幂等管理和内容恢复、Nginx 本机和跨节点访问、HTTP 防火墙永久规则查询及重复执行。尚未验证防火墙重载或虚拟机重启后的访问，也尚未从空环境完整复现全部步骤。

## 环境准备

1. 准备两台独立 Linux 主机，确认节点职责、网络地址、SSH 服务和 sudo 权限。核对首次连接时的 SSH 主机指纹。
2. 在控制节点安装 Ansible，并为受控节点配置单独的 SSH 用户公钥。私钥和口令只保存在受保护环境中。
3. 将仓库 `ansible/` 下的 `playbooks/`、`roles/`、`collections/` 和 `scripts/` 复制到控制节点 `~/cloud-ops-lab/` 下的同名目录，再同步仓库根目录的 `app/` 和 `k8s/`；传输前检查目标文件，避免覆盖已有修改。
4. 复制 `ansible/inventory/hosts.example.yml` 为控制节点上的私有清单 `~/cloud-ops-lab/inventory/inventory.local.yml`，替换示例地址及适用的用户名、密钥路径。清单不要提交公开仓库。
5. 在控制节点运行 `ansible-galaxy collection install -r ~/cloud-ops-lab/collections/requirements.yml`，安装项目指定的集合。安装前应确认网络和版本兼容性。
6. 在控制节点当前终端会话启动或连接 SSH 密钥代理，并加载受控节点所需私钥。首次运行前应确认 `ansible-inventory` 能解析清单。

## 已验证的执行顺序

命令在控制节点执行，使用私有清单和已加载的受控节点 SSH 密钥：

```bash
ansible -i ~/cloud-ops-lab/inventory/inventory.local.yml managed -m ping
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/inspect.yml
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/manage-lab-file.yml
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/inspect-services.yml
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/deploy-nginx.yml --ask-become-pass
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/allow-http.yml --ask-become-pass
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/publish-nginx-lab.yml --ask-become-pass
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/install-docker-engine.yml --ask-become-pass
ansible-playbook -i ~/cloud-ops-lab/inventory/inventory.local.yml ~/cloud-ops-lab/playbooks/deploy-app-on-docker.yml --ask-become-pass
```

最后五项需要受控节点的 sudo 密码。`allow-http.yml` 会在指定 firewalld 区域放行 HTTP；执行前必须确认区域、接口和可访问范围适合自己的实验环境。页面 Playbook 管理 `/usr/share/nginx/html/cloud-ops-lab.html`，若该路径已有同名文件，可能覆盖它。`install-docker-engine.yml` 和 `deploy-app-on-docker.yml` 只面向新项目的 `cloud-ops-node1`，不要将这些命令直接用于未经确认的生产主机或旧 Rocky 集群。

Docker 备用流程会在受控节点安装 Docker CE、启动 Docker 服务，并在 `/home/ops/.local/share/cloud-ops-lab/app` 构建和运行 FastAPI 应用。它会验证 `/health`、`/version` 以及容器内的非 root 用户。安装 Playbook 会把 `ops` 加入 `docker` 组；重新登录 SSH 会话后，该用户才会在交互式命令中读取新的组成员关系。

接下来按 [Ansible 实验说明](../ansible/README.md) 完成 kind 工具安装、集群初始化及应用部署。只针对独立项目节点，确认实际主机名和固定 context `kind-cloud-ops-lab`；先验证节点 Ready，再确认应用的三个 HTTP 接口，最后进入正式 CI 制品发布与监控环节。

## 日常检查

- 运行 `inspect.yml` 检查受控主机系统信息；运行 `inspect-services.yml` 汇总 SSH、防火墙、SELinux 和 Nginx 状态。
- 在控制节点对受控节点地址请求 `/cloud-ops-lab.html`，核对 HTTP 200 和预期内容。地址由 DHCP 提供时需要先确认最新地址。
- 如重新登录控制节点后密钥不可用，在当前会话启动或连接 `ssh-agent`，再通过 `ssh-add ~/.ssh/cloud_ops_ansible` 由本人输入密钥口令。
- 读取命令使用 Ansible 通用 `command` 模块时可能显示 `CHANGED`；应根据命令行为和实际输出判断是否修改，不能只看该标签。

## 故障排查

- SSH 不通：确认目标地址、主机指纹、受控节点 sshd、网络和公钥授权；不要关闭主机密钥校验。
- Ansible 模块找不到：核对集合安装位置、版本和当前用户；防火墙模块依赖 `ansible.posix`。
- Nginx 本机成功但跨节点失败：依次检查监听地址、网络路由、活动 firewalld 区域及规则；参见 [故障演练 001](incidents/001-nginx-http-unreachable.md)。
- kind 滚动更新后 port-forward 中断：旧端口转发绑定的 Pod 已被替换，重新确认 Pod Ready 后建立唯一的 port-forward；参见 [故障记录 002](incidents/002-kind-port-forward-rollout.md)。
- 需要验证集群入口时，先用 NodePort Playbook 创建独立的 `cloud-ops-lab-nodeport` Service，避免改变现有 ClusterIP Service。入口验证在 node1 上使用 kind 节点容器 IP 和 TCP 30080，确认返回 `/health` 后再考虑增加 Ingress 或 Gateway 控制器。
- 当前 NodePort 验证结果为 kind 节点容器地址 `<KIND_NODE_IP>:30080` 返回 `{"status":"ok"}`。该地址属于 node1 的 Docker 网络，只证明 node1 宿主机到 kind 节点的路径可用。Windows 或控制节点跨主机访问需要后续增加 kind 端口映射或使用明确的宿主机转发，不应把 `<KIND_NODE_IP>` 写成公开固定地址。
- 如果控制节点访问 kind Docker bridge 地址被重置，使用 [故障记录 003](incidents/003-kind-bridge-cross-host.md) 中的临时 node1 宿主机端口和 `kubectl port-forward --address 0.0.0.0` 验证跨虚拟机路径。验证结束后撤销临时 firewalld 端口，避免把实验端口长期暴露。
- 资源有限时先执行 `inspect-kind-app.yml` 收集节点、Pod、Service、事件、应用日志和 Docker 容器快照；这一步只读，不安装完整监控栈。根据快照定位问题后，再决定是否需要额外的指标组件。
- 需要验证 Kubernetes 自愈时，使用 `drill-kind-pod-recovery.yml -e confirm_recovery_drill=true`。它固定项目 context，通过 Deployment、ReplicaSet、Pod 的所有权关系确认一个具体 Pod 后才删除，等待替换 Pod 并确认健康和版本；单副本实验会短暂中断应用。演练前必须核对当前集群并暂停其他应用变更。
- 如果看到主机密钥变化警告，不要直接接受或删除旧记录；先在虚拟机控制台确认目标主机和新指纹。

## 清理与权限

页面、Nginx 软件包和防火墙永久规则目前没有自动卸载流程。需要清理时先核对具体目标和是否由其他服务使用，再单独制定并验证清理步骤。

独立的 Windows 运维终端 SSH 公钥曾授权给控制节点 ops，私钥存放在仓库外。撤销临时访问时，从 ops 的 `authorized_keys` 中仅移除先前核对过的专用公钥，并安全处理该专用私钥。不要删除其他授权密钥。
