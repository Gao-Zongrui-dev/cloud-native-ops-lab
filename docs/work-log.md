# 项目工作记录

本文件记录实际完成的工作、来源与未完成事项；阶段计划中的内容不代表已经部署或验证。公开前需再次检查其中的敏感信息。

## 2026-11-27：P0 初始化和只读预检

- 在独立目录初始化本地 Git 仓库，尚无提交和远端；未连接或推送 GitHub。
- 创建 README、实施计划、公开前检查、预检说明和只读 PowerShell 预检脚本。
- 验证预检脚本可以运行且 PowerShell 语法检查通过。检查到 Git 和 WSL；当前 PATH 中没有发现 Docker、kind、kubectl。
- 只读检查显示内存约 15.7 GiB、C 盘可用约 159.8 GiB、VMware Workstation 已安装；空闲资源会变化。
- 确认 Docker Desktop 已安装，且在自己的 PowerShell 中看到 WSL 没有已安装的发行版；Docker 后端和可运行性尚未验证。
- 安全审查后，CI 使用 GitHub 托管运行器，本机部署由维护者主动执行；不将个人电脑注册为公开仓库的自托管 runner。
- 确定为新项目创建独立虚拟机，不使用原有 Rocky 集群；Linux 发行版可按学习价值和兼容性调整。
- 暂定继续使用 Rocky Linux 9 Minimal，因为它能覆盖本项目需要练习的 systemd、dnf、firewalld 和 SELinux；已编写虚拟机准备说明，尚未选择或下载具体镜像。
- 尚未安装软件、创建新虚拟机、创建 kind 集群或使用腾讯云资源。P0 未完成，环境运行验证待后续进行。

## 2026-11-27：独立虚拟机准备

- 安装镜像目录中实际文件为 Rocky Linux 9.8 x86_64 Minimal ISO；可读取到启动和安装文件。计算的 SHA-256 与第三方索引一致，尚未直接核验官方 CHECKSUM 或签名。
- 在项目仓库以外单独建立 `cloud-ops-vms` 目录，生成 `cloud-ops-control` 与 `cloud-ops-node1` 的 VMware 配置和各自独立的 25 GB 可增长虚拟磁盘。每台规划 2 vCPU、3 GiB 内存、NAT；两台均连接同一个安装镜像。
- 磁盘创建命令返回成功；尚未验证虚拟机启动、系统安装或网络。原有虚拟机未被启动或修改。
- 尝试从当前受限环境打开控制节点图形窗口，未检测到 VMware 可操作窗口；运行列表仍显示 0 台虚拟机，已结束启动命令。需从 VMware 图形界面打开该项目的 VMX 并确认安装界面。
- 启动控制节点时 VMware 报 `0xc0000005`。日志显示启动网卡前提示无可用 PCIe 插槽，随后网卡注册失败并触发异常。为两台新虚拟机补充 PCI/PCIe 虚拟桥配置，并移除控制节点先前自动生成的网卡插槽编号；修复后尚待重新启动验证。未更改宿主机 Hyper-V 或安全设置。
- 重新打开并启动控制节点后，截图显示已进入 Rocky Linux Minimal 9.8 的 GRUB 安装启动菜单，前述启动崩溃未再出现；安装程序和网络尚未验证。受控节点的同样修复尚未单独启动验证。
- 在新控制节点完成 Rocky Linux Minimal 9.8 安装并重启，截图显示已使用 `ops` 登录，提示符显示主机名 `cloud-ops-control`。网络、sudo 和 SSH 尚待验证；受控节点尚未安装。
- 执行 `hostnamectl --static`、`ip -br address` 和 `sudo whoami`：主机名符合规划、网卡处于 UP 并获得 IPv4 地址、sudo 输出 `root`。这确认本机网卡配置与 sudo 权限；外网连通性、SSH 与 Ansible 尚未验证。实际私网地址不写入公开记录，地址由 DHCP 分配可能变化。
- 在受控节点完成 Rocky Linux 9.8 安装并重启，截图显示 `ops` 已登录且主机名为 `cloud-ops-node1`。该节点的管理员权限、重启后 IP、SSH 服务和节点互通尚待检查。
- 在受控节点验证主机名、网卡和 sudo；网卡为 UP 并有 IPv4 地址，`sudo whoami` 为 `root`，`systemctl is-active sshd` 为 `active`。SSH 服务已启动，但控制节点到受控节点的连通性和身份校验尚未验证。
- 通过 Xshell 登录控制节点，并从控制节点使用 SSH 和密码登录受控节点；截图显示远程提示符为 `cloud-ops-node1`，退出后回到 `cloud-ops-control`。连接时显示的 ED25519 指纹与此前受控节点公钥指纹相符。项目专用 SSH 用户密钥及 Ansible 尚未配置。
- 尝试从 Windows 自动化终端连接控制节点 SSH 端口，TCP 连接未成功；Xshell 登录正常。将问题定位到终端之间的网络访问差异，尚未确定具体原因。
- 在控制节点为 Ansible 生成独立的 ED25519 用户密钥对；尚未将公钥部署到受控节点，也尚未验证密钥认证。私钥及口令没有放入仓库。
- 执行 `ssh-copy-id` 后，工具报告向受控节点添加 1 把公钥。公钥登录尚待用禁用密码回退的 SSH 命令验证。
- 在控制节点执行指定项目密钥、禁用密码认证回退的 SSH 命令，输入密钥保护口令后返回受控节点主机名，确认公钥认证成功。
- 在 Windows 项目仓库准备了 Ansible 清单示例，只包含文档用途的占位地址；尚未传输到控制节点，也尚未安装或运行 Ansible。
- 在控制节点检查到 Python 3.9.25，`ansible` 命令未找到；`dnf info ansible-core` 成功获取 Rocky Linux AppStream 软件包信息，显示可安装版本 2.14.18-5.el9。此时尚未执行安装。
- 在控制节点通过 DNF 安装 `ansible-core`；安装输出显示完成，`ansible --version` 返回 core 2.14.18、Python 3.9.25。尚未使用 Ansible 连接受控节点。
- 在控制节点启动 SSH agent 并加载项目密钥，使用临时清单执行 Ansible `ping`，受控节点返回 `SUCCESS`、`changed: false`、`ping: pong`；首次尝试因模块名拼写错误而失败，修正后成功。尚未在控制节点创建项目清单或运行 Playbook。
- 恢复 Windows 自动化终端的网络访问后，可连接控制节点 SSH 端口；扫描到的 ED25519 主机指纹与此前控制节点控制台显示的指纹相符。已在仓库外的工作目录生成专用 SSH 密钥；尚待将专用公钥授权给控制节点并验证登录。
- 将 Windows 自动化终端的专用公钥添加到控制节点。首次登录时服务器接受公钥，但由于 Windows 密钥生成参数导致私钥被意外设置口令，认证未完成；修正该专用私钥口令后，严格核对主机指纹并成功登录，`hostname` 返回控制节点主机名。专用密钥与日常登录密钥独立。
- 在控制节点创建私有实验清单 `~/cloud-ops-lab/inventory/inventory.local.yml`，使用已有受控节点地址、`ops` 用户和 Ansible 专用密钥；创建时防止覆盖同名文件。`ansible-inventory --graph` 已成功解析 `managed` 组和受控节点，尚未用此清单验证远程模块执行。
- 在已加载 SSH 密钥的 Xshell 会话中，使用私有清单对 `managed` 组执行 Ansible `ping`，结果为 `SUCCESS`、`changed: false`、`ping: pong`。
- 在 Windows 项目仓库创建首个 Playbook `ansible/playbooks/inspect.yml`，用于展示受控节点基本系统信息；尚未传输或运行验证。
- 已将 `inspect.yml` 传输到控制节点的独立实验目录，传输时防止覆盖现有文件。`ansible-playbook --syntax-check` 通过；尚未在受控节点实际执行该 Playbook。
- 通过私有清单实际执行 `inspect.yml`；受控节点返回主机名、Rocky 9.8、x86_64、内存信息，最终 `ok=2`、`changed=0`、`unreachable=0`、`failed=0`。
- 在 Windows 仓库准备 `manage-lab-file.yml`：只在受控用户家目录管理项目文件，用于学习重复执行的一致性。尚未传输、检查或执行。
- 已传输 `manage-lab-file.yml` 到控制节点并通过 `ansible-playbook --syntax-check`；实际运行及重复执行结果尚待验证。
- 连续运行 `manage-lab-file.yml` 两次：首次 `ok=3 changed=2 unreachable=0 failed=0`，第二次 `ok=3 changed=0 unreachable=0 failed=0`，证明该实验文件在当时环境下重复执行未再次更改。人为修改后的恢复尚待验证。
- 使用 `lineinfile` 对项目专用实验文件增加一行，再运行 `manage-lab-file.yml`；Ansible 报告 `line added`，后续 Playbook 报告文件任务 `changed=1` 且 `failed=0`。文件具体内容尚需读取核验，不能仅依据 changed 宣称已恢复。
- 通过 Ansible 读取实验文件，输出为预期项目说明和主机名，未包含人为增加的行，确认内容恢复。该次 `command` 模块显示 `CHANGED` 是模块默认结果，不表示读取命令必然更改文件。
- 准备只读服务检查 Playbook，覆盖 sshd、firewalld、SELinux 和 Nginx 软件包/服务状态；尚未传输和运行。
- 已传输 `inspect-services.yml` 到控制节点并通过语法检查；尚未连接受控节点运行，检查结果未知。
- 运行 `inspect-services.yml`，结果显示 sshd 和 firewalld 运行、SELinux 已启用、Nginx 包未安装且服务未找到；`ok=4 changed=0 unreachable=0 failed=0`。此结果不区分 SELinux enforcing 与 permissive。
- 在仓库准备 Nginx Role 和部署 Playbook：从系统软件源安装、启用并启动服务，检查受控节点本地 HTTP；不修改防火墙规则或 SELinux。尚未传输、安装或验证。
- 已把 Nginx Role 与部署 Playbook 传输至控制节点独立实验目录，未覆盖既有文件；`ansible-playbook --syntax-check` 通过。尚未执行部署，受控节点仍未确认安装 Nginx。
- 通过 Ansible 在受控节点首次执行 Nginx 部署：安装和服务任务各报告 changed，本机 HTTP 检查通过，结果 `ok=4 changed=2 unreachable=0 failed=0`。重复执行、跨节点 HTTP 访问及防火墙状态尚待验证。
- 第二次执行 Nginx 部署，结果 `ok=4 changed=0 unreachable=0 failed=0`。随后从控制节点 curl 受控节点 HTTP 端口，返回连接失败及“没有到主机的路由”；尚未确定原因，需核对监听地址、网络路径和防火墙区域，不能仅凭错误推断。
- 排查结果：node1 的 ens160 获得地址，Nginx 监听 IPv4 和 IPv6 的 80 端口，firewalld 的活动区域为 public 且 services 中没有 http，SELinux 为 Enforcing；控制节点 `ip route get` 显示目标使用直连接口。防火墙规则是当前主要可验证假设，尚未通过放行及复测确认。
- HTTP 临时放行命令被误在控制节点执行并返回 success；随后的跨节点 curl 仍失败。该命令未带 --permanent，控制节点运行时新增规则需撤回，然后在受控节点验证；尚未确认最终原因。
- 在控制节点移除了临时 HTTP 规则，但随后又在控制节点添加了该规则，跨节点访问仍失败。需要再次撤回控制节点的运行时规则，再通过 Ansible 在受控节点执行临时放行并验证。
- 再次撤回控制节点临时 HTTP 规则，通过 Ansible 在 node1 的 public 区域临时添加 HTTP 服务后，控制节点 curl 返回 HTTP/1.1 200 OK。该前后对照支持 node1 的防火墙规则是本次访问失败原因；规则仅为运行时，持久配置和 Ansible 幂等管理尚未实现。
- 控制节点的 `ansible-galaxy collection list ansible.posix` 报无可用集合目录；`ansible-doc ansible.posix.firewalld` 提示模块未找到。仓库新增集合依赖，暂定 ansible.posix 1.5.4；根据该版本上游 runtime.yml，其声明要求 Ansible >= 2.9。尚未安装集合或验证防火墙模块。
- 使用专用 SSH 密钥将集合依赖文件传至控制节点，并以 ops 用户安装 ansible.posix 1.5.4；`ansible-galaxy collection list ansible.posix` 已确认版本。新增独立防火墙 Playbook，尚未传输、检查或执行。
- 已将 `allow-http.yml` 传至控制节点并通过 Ansible 语法检查；其目标为受控节点 public 区域的 HTTP 服务，运行时和永久规则均启用。尚未执行 Playbook 或验证永久配置。
- 首次执行 `allow-http.yml`，Ansible 返回 `ok=2 changed=1 unreachable=0 failed=0`；永久规则实际状态及重复运行的幂等性尚待独立核验。
- 查询受控节点 public 区域的永久 HTTP 服务，结果为 `yes`；第二次执行 `allow-http.yml` 为 `changed=0 unreachable=0 failed=0`。已根据实际结果编写 Nginx 跨节点访问故障记录；尚未通过 reload 或重启实测持久化后的访问。
- 准备项目专用静态 Nginx 页面 Playbook，计划写入独立的 cloud-ops-lab.html 并在受控节点本机检查响应；尚未传输或执行。
- 已传输静态页面 Playbook 到控制节点并通过 `--syntax-check`；尚未执行，受控节点页面的实际发布和访问仍待验证。
- 执行静态页面 Playbook，结果 `ok=3 changed=1 unreachable=0 failed=0`，受控节点本机 HTTP 和内容检查通过。通过 SSH 从控制节点请求项目专用页面，成功获取预期 HTML；Playbook 重复执行尚待验证。
- 第二次执行静态页面 Playbook，结果 `ok=3 changed=0 unreachable=0 failed=0`。整理 Linux 与 Ansible 运维手册，记录已验证内容、运行顺序和未覆盖的重启与完整复现验证。
- 通过 Ansible 查询 node1 的 `timedatectl status`，显示时区 Asia/Shanghai、NTP service active、system clock synchronized yes；仅代表检查时该节点报告的状态，控制节点与具体时间源尚未检查，也未修改时间配置。
- 在控制节点运行 `timedatectl status`，控制节点同样显示 Asia/Shanghai、NTP service active、system clock synchronized yes。两次截图在不同时间取得，不能用于计算节点间时差；具体同步服务和时间源尚未验证。
- 分别在控制节点和通过 Ansible 查询受控节点的 chronyd 状态，两边均返回 active；检查时具体时间源、开机启用状态和实际节点时差仍未知。
- 在仓库准备基础 Role 和 Playbook，只确保受控节点 chrony 安装以及 chronyd 启动、开机启用，不改变时间源或时区；尚未传输和执行。
- 已将基础 Role 和 `configure-base.yml` 复制至控制节点并通过 Ansible 语法检查，尚未执行该 Playbook。

## 2026-11-28：基础服务与巡检准备

- 执行 `configure-base.yml`，结果为 `ok=3 changed=0 unreachable=0 failed=0`，说明受控节点的 chrony 包和 chronyd 服务符合当次任务目标；未改动时间源和时区。
- 在仓库准备项目主机巡检脚本及无 sudo 的部署 Playbook，计划检查根分区、内存、负载、sshd/chronyd/nginx 和 SELinux 状态；尚未传输或验证。
- 首次传输巡检脚本时发现 Windows CRLF 换行导致 Linux Bash 语法错误；转换为 LF 后重新传输，`bash -n` 和 Playbook `--syntax-check` 均通过。尚未执行部署或脚本。
- 执行巡检部署，结果 `ok=3 changed=2 unreachable=0 failed=0`；随后通过 Ansible 运行脚本，输出根分区 9%、内存估算 14.2%、负载 0、sshd/chronyd/nginx active、SELinux Enforcing、Overall OK。通用 command 模块显示 `CHANGED`，脚本本身返回 rc=0。
- 第二次执行巡检部署时第一次遇到 SSH 连接被远端关闭，重试后成功；最终 `ok=3 changed=0 unreachable=0 failed=0`。记录为可恢复的瞬态 SSH 异常，Playbook 幂等性已验证。

## 2026-11-28：FastAPI 应用准备

- 创建极简 FastAPI 应用，提供 `/`、`/health`、`/version`；版本由 `APP_VERSION` 注入。
- 创建非 root Dockerfile、健康检查和容器运行说明；尚未在本机验证 Docker 构建或接口。
- 在 Windows PowerShell 运行 `docker version`：Docker Client 29.9.2 可用，context 为 `desktop-linux`；Docker Desktop Linux 引擎命名管道不存在，服务端未启动，因此尚未构建镜像。
- Docker Desktop 启动时报告 WSL `RegisterDistro/CreateVm/0x8007273f`，涉及 Docker 自己的 `main/ext4.vhdx`，因此当前 Docker Server 未启动。尚未重置、删除或格式化 Docker/WSL 数据。

## 2026-11-29：Windows 容器后端故障与 Rocky 备用路线

- 确认 Windows 11 家庭中文版 23H2、Build 22631，已完整重启；WSL 3.0.5.0、Linux 内核 6.18.58.1-1、默认版本 2，当前没有已注册发行版。
- Docker Desktop 在 Docker VMM 下可以构建 `cloud-ops-lab:dev` 镜像，但 `docker run` 创建的容器保持 `Created`，没有进程输出和日志。将 CPU 限制调整为 8、内存约 8 GiB、Swap 2 GiB 后仍复现。
- 切换到 WSL 2 时，Docker Desktop 注册自身 `docker-desktop` 发行版的 `main/ext4.vhdx` 失败，错误为 `Wsl/Service/RegisterDistro/CreateVm/0x8007273f`。该错误发生在 Windows WSL/HNS 虚拟网络和 VM 创建层，未涉及 Ubuntu 应用或项目镜像；过滤 WSL、Hyper-V、vEthernet 网卡时没有返回适配器。
- Windows Docker Desktop 后端继续排查不会改变 Rocky 项目节点的状态。新增 `ansible/playbooks/install-docker-engine.yml`，在新 `cloud-ops-node1` 安装 Docker Engine、containerd、Buildx 和 Compose 插件；新增 `ansible/playbooks/deploy-app-on-docker.yml`，在该节点构建和运行 FastAPI 应用，并验证健康端点、版本端点和非 root 用户。
- 当前 Rocky 备用 Playbook 已在本地通过 YAML 解析检查，尚未传输到控制节点或在 `cloud-ops-node1` 执行。旧 Rocky 三节点项目不在目标范围内。
- 已确认新路线的实施决策：P2 先使用 node1 当前 3 GiB；进入 P3 kind 前允许临时提升至至少 4 GiB；Docker Engine 是唯一容器运行时主线，Podman只作为独立扩展；kind、kubectl 和 kind 集群直接运行在 node1，Windows 通过 Xshell SSH 访问；P2 首次验证暂时接受 Playbook 内嵌应用内容，稳定后改为同步仓库 `app/` 单一源代码。
- 更新控制节点和受控节点地址后，私有清单改为 `cloud-ops-node1` 的当前地址；公开记录使用 `<NODE1_IP>` 和 `<CONTROL_IP>` 占位符。新 node1 主机密钥与旧地址记录匹配，控制节点已恢复 Ansible 公钥认证。
- 在控制节点执行 `install-docker-engine.yml`，结果为 `ok=9 changed=4 unreachable=0 failed=0`。Docker Engine 29.10.1、containerd 2.2.4、Buildx 0.19.0 和 Docker 服务已安装并启动，`ops` 已加入 docker 组。
- 在控制节点执行 `deploy-app-on-docker.yml`，结果为 `ok=13 changed=7 unreachable=0 failed=0`。FastAPI 镜像构建和容器启动成功，node1 本机 `/health` 返回 `status=ok`，`/version` 返回 `version=dev`，容器用户为 UID 10001 的 `appuser`。跨节点 8000/tcp 访问、重复部署、应用源代码同步重构和 kind 尚未验证。
- 从控制节点访问 node1 的 8000/tcp，`/health` 和 `/version` 均返回 HTTP 200，P2 跨节点访问验证完成。随后将 `deploy-app-on-docker.yml` 从内嵌应用内容改为同步控制节点 `~/cloud-ops-lab/app/` 的仓库源文件；该新版 Playbook 尚未在控制节点执行，需先上传 `app/` 目录并重新验证。
- 重新执行单一源代码版本的 `deploy-app-on-docker.yml`，源文件同步、Dockerfile 同步、镜像构建、容器重启和接口验证均成功。健康检查第一次出现瞬态重试，随后成功；最终为 `ok=13 changed=4 unreachable=0 failed=0`，`/health` 返回 `status=ok`，`/version` 返回 `version=dev`，容器用户为 UID 10001 的 `appuser`。P2 容器化应用阶段完成。
- 准备 P3 kind 工具和集群 Playbook：`install-kind-kubectl.yml` 只安装 kind 与当前稳定 kubectl，`create-kind-cluster.yml` 以 ops 用户在 node1 创建并验证 `cloud-ops-lab` 集群。尚未传输或执行，等待 node1 临时扩容到至少 4 GiB。
- 执行 kind 集群创建，node1 控制面最终为 `Ready`，CoreDNS、etcd、apiserver、controller-manager、scheduler、kube-proxy 和 local-path-provisioner 均为 `Running`。kind 节点容器使用 containerd，集群版本为 Kubernetes v1.37.0。新增 `k8s/` 清单和 `deploy-app-on-kind.yml`，尚未同步或执行应用部署。
- 执行 `deploy-app-on-kind.yml`，修正 Namespace 先后顺序后成功。Deployment rollout 完成，Pod 为 `1/1 Running`，ClusterIP Service `cloud-ops-lab` 暴露 `8000/TCP`；结果为 `ok=11 changed=3 unreachable=0 failed=0`。Service port-forward、版本升级和回滚尚未验证。
- 通过 node1 的 `kubectl port-forward` 验证 Service，`/health` 返回 HTTP 200。将 Deployment 的 `APP_VERSION` 从 `dev` 更新为 `v2` 后 rollout 成功，`/version` 返回 `v2`；执行 `kubectl rollout undo` 后再次 rollout 成功，重新建立 port-forward 后 `/version` 恢复 `dev`。滚动更新替换 Pod 时旧 port-forward 出现 `lost connection to pod`，重新建立转发即可恢复，这是端口转发会话绑定旧 Pod 的预期现象。P3 单节点 Kubernetes 应用验证完成。
- 新增 `.github/workflows/ci.yml`，在 GitHub 托管运行器上执行 Python 源码编译、Docker 镜像构建、容器启动和 `/`、`/health`、`/version` 冒烟验证；尚未创建 GitHub 远端或推送，因此 CI 尚未取得远端运行结果。
- 推送 CI 分支触发修正提交后，GitHub Actions `Application CI` 在 `master` 分支运行成功，耗时约 25 秒。远端首次验证通过 Python 编译、Docker 构建、容器启动和三个接口冒烟测试。
- 在控制节点恢复 node1 的 Ansible 公钥认证后，执行 `expose-app-on-nodeport.yml`。Playbook 语法检查通过，NodePort Service `cloud-ops-lab-nodeport` 创建成功，固定端口为 TCP 30080；Playbook 从 kind 控制面容器读取到 node1 Docker 网络地址 `<KIND_NODE_IP>`，请求 `http://<KIND_NODE_IP>:30080/health` 返回 `{"status":"ok"}`，结果为 `ok=8 changed=2 unreachable=0 failed=0`。这完成了 node1 宿主机到 kind 节点容器的 P4 入口基线验证。该 Docker bridge 地址不能直接视为 Windows 或控制节点可达地址，跨主机访问和 Gateway API 控制器仍未验证。
- 新增只读 `inspect-kind-app.yml`，收集 kind 节点、`cloud-ops` 命名空间中的 Pod 和 Service、最近事件、应用日志以及 node1 上的 Docker 容器状态。该 Playbook 作为 P6 的轻量故障定位起点，尚未在控制节点执行，未安装 Prometheus 或 Grafana。
- 将 `inspect-kind-app.yml` 上传到控制节点并执行语法检查和实际巡检。输出显示应用 `/health` 请求持续返回 HTTP 200，kind 控制面容器处于 `Up`，历史 Docker 版 FastAPI 容器为 `Exited (0)`，Kubernetes 应用运行正常；结果为 `ok=8 changed=0 unreachable=0 failed=0`。P6 轻量只读巡检完成，完整 Prometheus/Grafana 监控栈仍未安装。
- 从控制节点访问 kind 节点 Docker bridge 地址 `<KIND_NODE_IP>:30080`，curl 返回 `Recv failure: 连接被对方重设`。node1 本机 NodePort 验证仍然成功，因此将该结果记录为 Docker bridge 地址的跨虚拟机不可达边界。后续采用 node1 宿主机临时端口加 `kubectl port-forward --address 0.0.0.0` 验证跨主机路径，不重建当前 kind 集群。
- 在 node1 临时放行 TCP 18000，并执行 `kubectl port-forward --address 0.0.0.0 --namespace cloud-ops service/cloud-ops-lab 18000:8000`。控制节点通过 node1 当前地址访问 `http://<NODE1_IP>:18000/health` 返回 HTTP 200 和 `{"status":"ok"}`。停止 port-forward 并执行临时防火墙规则移除，输出为 success。P4 的跨虚拟机宿主机端口转发路径验证完成，未重建 kind 集群。
- 在控制节点执行 `drill-kind-pod-recovery.yml -e confirm_recovery_drill=true`。演练前项目 Pod 为 `1/1 Running`；删除项目 Pod 后，Deployment 创建了新的 Pod，rollout 成功。复查时新 Pod 为 `1/1 Running`、重启次数为 0、AGE 为 8 秒。结果为 `ok=6 changed=1 unreachable=0 failed=0`。未单独测量 HTTP 服务恢复时长。

## 2026-12-01：规范化整改

- 根据项目后续维护要求，复核既有应用、Dockerfile、Kubernetes 清单、Ansible Playbook、CI 工作流和公开文档。保留已验证行为，不以格式化改写掩盖实际运行边界。
- 为 FastAPI 入口函数、容器运行约束、Kubernetes 本地镜像与探针、Ansible 目标保护和只读巡检补充必要注释；注释解释设计取舍和副作用，不重复代码本身。
- 将 GitHub Actions 的官方运行时动作更新到当前受支持的 Node 24 版本线，并加强健康检查超时失败时的明确报错和临时文件清理。
- 将 CI 使用的官方 Actions 固定到完整提交 SHA，并在工作流中保留版本注释，减少供应链和可复现性风险。
- 新增 [项目质量基线](quality-baseline.md)，统一记录 Ansible 幂等性、显式破坏性确认、非 root 容器、Kubernetes 安全上下文、CI 最小权限和文档证据要求。
- 本地校验通过：24 个 Ansible/Kubernetes YAML 文件可解析，GitHub Actions 工作流也已单独检查，Python 源码编译通过，`git diff --check` 无空白错误。Docker 构建仍以 Rocky node1 和 GitHub Actions 的实际结果为准。
- 新增项目演示脚本，把架构取舍、Ansible 入口、Docker Engine、kind、入口网络、升级回滚、自愈演练、CI 和项目边界按作者实际操作顺序串联，避免 README 只有组件清单而缺少现场叙事。

## 2026-12-11：入口、发布及监控扩展

- 保留此前已验证的 Ansible、Docker、kind 和 NodePort 基线。新增 Gateway API 路由、独立错误后端演练及清理脚本，测试目标为项目专用 kind 集群。
- 调整 CI：tag 包含 Git commit、run ID 和 attempt，验证三个接口及 UID 10001 后保存实际镜像与校验清单。新增 release 脚本，按所选运行信息核对归档与镜像、导入 kind、更新 Deployment 并验证接口；失败时尝试恢复发布前的 revision。
- 新增 Prometheus、Blackbox Exporter、Grafana 的轻量监控清单及部署、巡检、告警恢复演练和清理脚本。组件的总内存请求为 384 MiB、限制为 832 MiB；Grafana 管理员密码在集群侧生成，不提交仓库。
- 新增腾讯云按量 CVM 生命周期配置与私有状态备份、销毁脚本。尚未核对实际报价或创建资源。
- 更新 README 架构与状态、各操作手册和质量基线；区分此前实际验收、待执行步骤与预期结果。修正文档中的私有路径、命令续行及自愈时间表述。
- 本地检查：38 个 YAML 文件、5 个 Bash 脚本、2 个 Python 源文件、1 个 JSON 文件可解析，文档内部链接均存在；发布脚本通过模拟制品校验、篡改拒绝和模拟发布/回退检查。远端 Gateway、CI 制品发布、监控及云资源流程仍须实际验收。
- Rocky 控制节点恢复在线，新扩展文件已同步到该节点；Bash 语法及 Python 编译通过。使用 OpenTofu 1.13.11 核对腾讯云配置：Provider 1.83.17 安装成功、`fmt -check` 及 `validate` 通过，保留实际生成的 Provider lock 文件。Registry 未提供该 Provider 的 GPG 公钥，未执行签名验证。尚未使用云账号，不产生云资源费用。
- 在控制节点用 kubectl v1.37.3（Kustomize v5.8.1）渲染监控目录，生成 5 个 ConfigMap、3 个 Deployment 和 3 个 Service；该检查尚未部署集群资源。

### 实际集群验收（续）

- 恢复控制节点至 node1 的 SSH agent 认证，确认主机名、固定集群 context、节点 Ready、应用 1/1 和磁盘余量。将已提交的扩展归档同步至 node1，未修改旧 Rocky 三节点环境。
- P4/P6 部署遇到官方镜像仓库 TCP 连接失败，GHCR 与 Docker 官方 ECR Public 可用。在保留标准入口的前提下，使用带校验信息的官方 cloud-provider-kind v0.12.0、Envoy v1.33.2 与 Grafana 13.0.15 发布制品构建独立的本地镜像。Envoy 的上游签名由项目发布公钥指纹确认；其二进制 SHA-256 与清单一致。详细定位见 [镜像仓库连接故障复盘](incidents/005-image-registry-connectivity.md)。
- P4 实测：首次本地 Envoy 启动遇到终端日志权限问题，追加容器内 tty 补充组而不修改宿主机设备权限；重新构建自检通过。Gateway `Programmed=True`，HTTPRoute `Accepted=True`、`ResolvedRefs=True`，两个正常端点 HTTP 200。错误后端演练返回 `BackendNotFound` 和 HTTP 500，修正后恢复 HTTP 200，正常入口始终为 HTTP 200。从控制节点经临时 SSH 隧道访问正常入口成功；Envoy 进程用户为 `envoy`。清理 Gateway、路由、代理及控制器后 ClusterIP 和 NodePort 保留。
- P6 实测：Prometheus、Blackbox Exporter 均正常启动，Grafana 官方镜像拉取失败后使用已校验的 OSS 软件包构建镜像并导入 kind，修复 Kustomize overlay 循环引用。三组件均为 `1/1 Running`。`up=1`、`probe_success=1`、HTTP 状态码 200，Grafana 数据库健康；认证 API 核对 5 个仪表盘面板、数据源及探测指标。模拟单副本中断时 `probe_success=0`，告警 firing；恢复副本后探测为 1、告警 resolved。重复执行本地监控部署时现有资源均为 unchanged，验证再次通过。监控保留运行，Gateway 已清理，node1 可用内存约 1.8 GiB、根分区剩余约 9.7 GiB（现场快照，非峰值测量）。
- 发布脚本补充 19 项标准库单元测试及归档安全校验，Windows 与 Rocky node1 实测均通过。使用明确标记的本地测试镜像构造实际 Docker 归档（全零提交 SHA、模拟运行标识），打包校验与 kind 导入成功，CRI 配置摘要匹配。一次原子更新镜像和版本后 rollout 及三个 HTTP 接口验证通过；重复发布被识别为已部署，没有再修改 Deployment；显式回滚至旧 revision 后恢复 `cloud-ops-lab:dev` 与 `APP_VERSION=dev`，三个接口再次通过。该归档仅用于本地验证，不是 GitHub Actions 产物；新版 CI 真实制品发布仍需推送后验收。
- 最终复查：Ansible ping 返回 `pong`，kind 节点 `Ready`，应用为 `1/1 Running`，原 ClusterIP/NodePort 均存在，项目 Gateway/HTTPRoute 已清理；Prometheus、Blackbox Exporter、Grafana 都为 `1/1 Running` 且没有重启。监控查询为 HTTP 200，`probe_success=1`，Grafana 数据库 `ok`，Prometheus 当前告警列表为空。Windows 本地通过 39 个 YAML、9 个 Bash、3 个 Python 和 1 个 JSON 文件解析、19 项单元测试及文档链接检查。

### GitHub 正式 CI 运行（续）

- 将本地四个提交推送至 `master`，最新提交 `2fbf39512f311325cb4dbbde4e8102a28975d2d9`。在已登录的 GitHub Actions 页面核对 [Application CI #6](https://github.com/Gao-Zongrui-dev/cloud-ops-project/actions/runs/48933193028)，状态 Success，总耗时 36 秒，生成一份 53.1 MB 制品 `cloud-ops-lab-2fbf39512f311325cb4dbbde4e8102a28975d2d9-48933193028-1`，ZIP SHA-256 `ea41f34fd4bddd49b1db50c87b91acfe820a4c75b219c2f0de7dffe8ea08c0cf`。下载速度受网络限制，需在制品完整下载并校验后才进行正式发布。
- 补充 [综合验收清单](acceptance-checklist.md)，核对复现目录布局、既有环境只读检查、发布证据和公开边界；修正 Ansible 运行手册中的提权参数与命令续行。
- 正式 ZIP 制品完整下载（55,717,635 字节）并与 GitHub 页面摘要一致，解包后仅包含 `image.tar` 和 `release.json`。本地发布脚本的 `verify_bundle` 通过；将 ZIP 同步至控制节点并再次核对摘要，等待受控节点的 SSH 私钥解锁后继续发布。
- 恢复 SSH agent 认证，通过控制节点向 node1 同步正式 ZIP；目标节点 SHA-256 与 GitHub 页面一致，镜像归档及配置摘要检查通过。使用 run `48933193028`、attempt `1` 的正式制品发布，kind CRI 镜像配置摘要匹配。基线为 revision 5、`cloud-ops-lab:dev`；发布后 revision 6，三个 HTTP 接口验证通过，根接口和 `/version` 返回完整提交 SHA `2fbf39512f311325cb4dbbde4e8102a28975d2d9`。再次执行相同发布命令保持 revision 6，未替换 Pod。指定 revision 5 回滚后产生 revision 7，三接口恢复 `dev` 基线。制品摘要和详细结果见 [发布手册](release-runbook.md#5-验收情况)。此次验证的是实际发布、重复发布及显式回滚；自动失败回滚仍由单元测试覆盖。

### 现有环境综合验收

- 控制节点 Ansible core 2.14.18，inventory 中的受控节点返回 `pong`，`changed=false`。
- node1：Rocky Linux 9.8，Docker Engine 客户端/服务端 29.10.1，kind v0.33.0，Kubernetes 服务端 v1.37.0，kubectl v1.37.3，Kustomize v5.8.1，Python 3.9.25。
- 项目 kind 节点为 Ready，Deployment 1/1，应用 Pod 1/1 Running、重启次数 0；ClusterIP 与 NodePort Service 保留。三个接口复查均通过，当前版本为 `dev`。Gateway/HTTPRoute 已清理。
- Prometheus、Blackbox Exporter、Grafana 均为 1/1 Running、重启次数 0。探测指标 `up=1`、`probe_success=1`、HTTP 200，Grafana 数据库为 `ok`，Prometheus 当前告警列表为空。
- 验收时 node1 总内存 3.6 GiB、可用内存 1.8 GiB、根分区剩余 9.4 GiB（现场快照，非压力测试）。正式制品及本地测试制品保存在仓库之外，没有修改旧实验集群。
- 更新项目文档中的制品选择、上传路径、重复发布和回滚说明；Windows 复跑发布脚本 19 项单元测试通过，48 个 Markdown 相对文件链接有效，`git diff --check` 通过。
- 现有本地环境通过综合验收，P5 正式制品交付完成。全新 VM 重建、演示录屏及腾讯云真实资源生命周期尚未实测。

## 2026-12-12：腾讯云实验前置准备

- 当前尚未注册腾讯云账号，先核对个人实名、校园权益及真实报价，不创建收费资源。腾讯云实验与现有 Rocky 环境独立。
- 按独立实验的风险边界调整 OpenTofu 入口：只读 Provider lock、默认 workspace、非空状态阻止新建、创建与销毁计划地址和动作校验、执行同一份已确认的计划、私有状态备份及销毁后检查。费用及账号仍需人工核对。
- 更新 [云资源生命周期手册](cloud-lifecycle.md) 与质量基线，记录账号注册、预算管理、子账号与专用 SSH 密钥准备、销毁和账单复核。补充 CI 的计划检查测试。
- 本机测试：9 项计划/状态校验、7 项 Bash 模拟流程、原有 19 项发布测试均通过。OpenTofu 1.13.11 的内置资源离线计划可解析，范围检查正确拒绝非实验资源。腾讯云 Provider 曾在 Rocky 控制节点完成初始化及配置验证；本次没有重新执行云 API 请求，实际计划、创建、销毁和费用待账号准备完成后核验。

## 本版结项

- 将交付范围收束到已验收的本地云原生运维闭环，不再增加技术组件。保留现有健康的开发版本与监控，不重新部署、销毁或重建现有集群。
- 腾讯云配置与离线测试作为后续扩展保留，不开通云资源；全新 VM 重建和录屏也留作后续学习实践。实际验收证据见 [综合验收清单](acceptance-checklist.md) 和 [发布手册](release-runbook.md)。
- 结项文档更新后复跑 19 项发布测试与 16 项云计划离线测试，全部通过；52 个 Markdown 相对文件链接及 Git 差异检查通过。

### 结项复审与清理

- 复核主线证据：Ansible 配置与 Docker 构建、kind Deployment/Service、正式 CI #6 制品的发布与回滚、对同一 Service 的 Blackbox 探测及告警恢复、Pod 自愈和入口故障均已在既有实验中实测。核对 Deployment selector、Service 端口、探针及 Prometheus 目标一致，未把未实施的公有云或完整重建计入闭环。
- 修正九个项目 Playbook 的目标主机保护、固定 context、独立 kind 节点检查及服务级健康验收；Pod 演练增加所有权与版本恢复检查。补齐控制节点的文件同步、操作顺序与范围说明。Windows 解析 39 个 YAML、检查 7 个 Bash 脚本、Python/JSON、58 个 Markdown 相对链接；19 项发布单元测试通过。控制节点修订后的九个 Playbook 及全部 16 个项目 Playbook 均通过 Ansible `--syntax-check`，修订文件已同步。未为结项重新执行创建、删除、部署或故障注入；node1 本轮只读复查仍需 SSH agent 认证。
- 移除未被流程使用的环境模板以及未实操的公有云实现和对应 CI 测试步骤；保留 [公有云生命周期方案](cloud-lifecycle.md) 与过去实际的离线验证证据，代码可从历史提交恢复。真实入口、监控、CI 发布和故障复盘保留。
- 清理工作区历史传输包、临时工具、缓存、重复解包副本，约 199.21 MiB；控制节点清理校验工具、云配置验证沙箱、历史传输包及已核对 SHA-256 的转存副本，逻辑大小约 970.85 MiB。保留正式 CI ZIP、网络故障备用构建的上游制品、虚拟机数据和必要的私有认证材料；未使用全局 Docker 清理、未删除集群。

### 最终现场复查

- 恢复控制节点至 node1 的临时认证后，Ansible ping 返回 `pong`。修订后的只读巡检实测 `ok=11 changed=0 unreachable=0 failed=0`，实际主机名、独立 kind 集群及固定 context 断言通过。
- 复跑既有集群检查，确认创建任务跳过，结果 `ok=10 changed=0 skipped=1 failed=0`。仅执行应用部署 Playbook 的只读验收末段，三接口及版本断言通过，`ok=7 changed=0 failed=0`。单独执行修订后自愈演练的只读前置任务，目标 Deployment/ReplicaSet/Pod 所有权检查及版本读取通过，`ok=14 changed=0 failed=0`；未删除 Pod 或再次制造中断。node1 经 NodePort 请求健康接口返回 `{"status":"ok"}`。
- 清理 node1 上已退出、无任何挂载的旧单机 Docker 实验容器，以及全零提交的本地验证制品、重复正式 ZIP、历史传输包和 Python 缓存，共 111,856,365 字节（约 106.67 MiB，不计容器空间）。保留正式发布解包制品、基线镜像、kind 集群和经校验的上游构建资料，没有删除集群镜像或在运行中的资源。三处清理文件逻辑大小合计约 1.25 GiB。
- 清理后复核：kind 节点 Ready，Deployment 1/1，应用 Pod 1/1 Running 且重启 0，ClusterIP/NodePort 正常。仍在上次回滚的 revision 7，三个接口通过、版本为 `dev`；Prometheus、Blackbox Exporter、Grafana 均为 1/1 Running，探测 `up=1`、`probe_success=1`、HTTP 200，Grafana 数据库 `ok`，当前告警列表为空。未重建集群或重新发布。本版现场复查通过。

## 后续记录格式

每次增加日期、目标、变更文件或操作、实际结果、遇到的问题和下一步。敏感输出不写入仓库；演练数据需脱敏。
