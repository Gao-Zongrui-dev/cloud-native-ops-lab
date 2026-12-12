# 历史技术决策：容器运行环境迁移至 Rocky Linux

## 背景

项目初期尝试在 Windows Docker Desktop 上运行 Linux 容器，但遇到了两个宿主机层的问题：

- 使用 Docker VMM 时镜像能构建，容器创建后停留在 `Created`，没有进程输出、应用日志或可访问端口。
- 切换至 WSL 2 后，Docker Desktop 注册 `docker-desktop` 发行版时报告 `Wsl/Service/RegisterDistro/CreateVm/0x8007273f`。

两种现象均出现在虚拟化和运行时层，而非 FastAPI 源码、Dockerfile 或应用健康探针。已有两台独立 Rocky Linux 虚拟机，因此无需继续依赖 Windows 容器后端。

## 决策

将 Docker Engine 和 kind 部署到专用 Rocky Linux 受控节点，Windows 保留为代码编辑、Git 与 SSH 客户端。

| 主机 | 职责 |
| --- | --- |
| Windows | 项目仓库、Git、Xshell |
| `cloud-ops-control` | Ansible 控制节点 |
| `cloud-ops-node1` | Docker Engine、kind、应用与监控 |

- 使用 Docker CE 作为容器主线，保留 systemd 管理、SELinux 与 firewalld；不自动切换容器运行时。
- 项目应用以仓库 `app/` 为唯一源码。通过 Ansible 同步文件、构建镜像并验证非 root 运行和 HTTP 接口。
- kind 使用单节点和明确的资源限制，避免宿主机内存压力。Windows 不直接持有集群访问入口，日常通过受控节点及临时转发操作。
- 两台虚拟机独立于其他实验环境，不更改旧集群或 Windows Docker Desktop 数据。

## 实施结果

迁移后的 Docker Engine 安装及 FastAPI 容器验证通过；随后在同一节点完成 kind 应用部署、Service 访问、GitHub Actions 制品发布与回滚、Gateway 入口以及监控恢复演练。完整版本和实际结果已记录在 [项目工作日志](work-log.md) 与 [综合验收清单](acceptance-checklist.md)。

操作入口：[Ansible 实验手册](../ansible/README.md) · [基础运维与排障](operations-runbook.md) · [发布与回滚](release-runbook.md)。

## 决策复盘

通过日志和错误发生的位置识别故障层级，比反复重建应用镜像更有效。更换运行环境后仍保留原项目目标和源码，降低了宿主机故障对实验的影响。

参考：[Docker Desktop Windows 后端](https://docs.docker.com/desktop/setup/install/windows-install/) · [WSL 基本命令](https://learn.microsoft.com/en-us/windows/wsl/basic-commands)。
