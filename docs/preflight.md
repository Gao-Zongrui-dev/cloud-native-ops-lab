# 环境预检

## 目的

确认本机能承担 Linux 自动化与 kind 实验，并在安装或运行前识别缺项。P0 的只读脚本不会安装软件、启动容器、创建集群或修改 VMware 配置。

## 当前记录

- 宿主机：Windows 11 build 22631；检测到 VMware Workstation 26.0.0 已安装。
- 计划：两台 Rocky Linux 9 虚拟机，每台 2 vCPU、3 GB 内存、25 GB 磁盘；kind 使用单节点。
- 2026-11-27 的只读预检：Git 2.55.0、WSL 命令可用；Docker、kind、kubectl 未在当前 PATH 中发现。用户确认已安装 Docker Desktop；安装位置、运行状态和后端尚待核对。
- CPU 为 AMD Ryzen 9 7945HX，32 个逻辑处理器；总内存约 15.7 GiB；当时 C 盘可用约 159.8 GiB。空闲资源会随时间变化。
- WSL 可执行文件版本为 3.0.5.0；当前进程查询发行版时收到访问拒绝。用户在自己的 PowerShell 中运行 `wsl -l -v`，结果为没有已安装的发行版。是否需要安装发行版应依据最终选择的容器运行方式判断。

## 只读预检

在 PowerShell 中从仓库根目录运行：

```powershell
./scripts/preflight/check.ps1
```

脚本只输出工具是否在当前 PATH 中、版本和本机资源概要；它不会读取或显示凭据。若输出显示工具缺失，可能是尚未安装，也可能是当前 PATH 不包含其位置。

## 后续功能验证

安装与环境准备完成后，在确认 Docker 守护进程和 Linux containers 模式可用的前提下，依次验证容器运行、kind 集群创建、节点 Ready 和指定集群删除。创建、删除集群会修改本地容器环境；执行前先确认目标名称不存在，不要删除其他集群。记录使用的版本、日期、结果和失败信息。

Windows 上 Docker Desktop 通常使用 WSL 2 后端，kind 需要 Linux 容器。预检通过并不保证 VMware 与 WSL 同时运行时性能足够，应按实际可用内存分时运行。
