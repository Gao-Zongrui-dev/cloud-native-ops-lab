# 初始环境预检记录

本文件保留项目启动阶段的预检结果。最终容器运行环境采用 Rocky Linux，项目现有环境的验收结果见 [综合验收清单](acceptance-checklist.md)。

## 目的

确认本机能承担 Linux 自动化与 kind 实验，并在安装或运行前识别缺项。P0 的只读脚本不会安装软件、启动容器、创建集群或修改 VMware 配置。

## 初始记录

- 宿主机：Windows 11 build 22631；检测到 VMware Workstation 26.0.0 已安装。
- 计划：两台 Rocky Linux 9 虚拟机，每台 2 vCPU、3 GB 内存、25 GB 磁盘；kind 使用单节点。
- 2026-11-27 的只读预检：Git 2.55.0、WSL 命令可用；Docker、kind、kubectl 未在当前 PATH 中发现。已确认安装 Docker Desktop；安装位置、运行状态和后端尚待核对。
- CPU 为 AMD Ryzen 9 7945HX，32 个逻辑处理器；总内存约 15.7 GiB；当时 C 盘可用约 159.8 GiB。空闲资源会随时间变化。
- WSL 可执行文件版本为 3.0.5.0；当前进程查询发行版时收到访问拒绝。在 PowerShell 中运行 `wsl -l -v`，结果为没有已安装的发行版。是否需要安装发行版应依据最终选择的容器运行方式判断。

## 只读预检

在 PowerShell 中从仓库根目录运行：

```powershell
./scripts/preflight/check.ps1
```

脚本只输出工具是否在当前 PATH 中、版本和本机资源概要；它不会读取或显示凭据。若输出显示工具缺失，可能是尚未安装，也可能是当前 PATH 不包含其位置。

## 预检结论

Windows 保留为代码编辑、Git 与 SSH 客户端；容器及 kind 运行在专用 Rocky Linux 受控节点。迁移原因见 [历史技术决策](project-route-v2-rocky-container.md)，实际安装版本、主机资源与运行结果均已列入 [综合验收清单](acceptance-checklist.md)。
