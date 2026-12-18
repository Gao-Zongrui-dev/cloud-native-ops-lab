# 运维脚本索引

各脚本以项目专用环境为操作范围。执行前先核对实际主机与目标集群；需要修改资源的操作按对应手册进行。

| 脚本 | 主要用途 | 操作手册 |
| --- | --- | --- |
| [`preflight/check.ps1`](preflight/check.ps1) | Windows 本机环境只读预检 | [环境预检](../docs/preflight.md) |
| [`release/release.py`](release/release.py) | CI 制品校验、受控发布与版本回滚 | [发布与回滚](../docs/release-runbook.md) |
| [`gateway/entry.sh`](gateway/entry.sh) | Gateway 部署、入口验证、故障演练及清理 | [入口路由](../docs/gateway-runbook.md) |
| [`monitoring/monitoring.sh`](monitoring/monitoring.sh) | 监控部署、健康验证、告警恢复及清理 | [监控运维](../docs/monitoring-runbook.md) |

`gateway/` 与 `monitoring/` 下的 `build-local-*.sh` 仅在官方镜像仓库连接故障时使用，构建前按手册核对官方制品及摘要。发布脚本的单元测试位于 [`release/tests/`](release/tests/)。
