# 项目质量基线

这份基线把项目中的工程约定写成可以检查的规则。它服务于个人作品集和实验复现，不把实验环境包装成生产高可用系统。

## Ansible

- 使用完整的 `ansible.builtin` 或集合模块名称，减少模块来源歧义。
- 会修改项目容器或集群的 Playbook 在 `pre_tasks` 中核对清单名和实际主机名；Kubernetes 命令固定 context，核对独立 kind 节点。旧 Rocky 三节点集群不属于本项目清单。
- 读取类任务使用 `changed_when: false`。确实每次执行都会构建或重启的实验步骤明确说明原因。
- 可恢复的破坏性演练必须使用显式确认变量。自愈演练要求 `confirm_recovery_drill=true`。
- 文件同步以控制节点仓库为唯一源，避免 Playbook 内嵌第二份应用源码。
- 任务名称说明意图，注释只解释选择原因、边界或不明显的副作用，不重复任务名称。

## 应用与容器

- 应用代码保持小而明确，函数包含类型标注和必要的 docstring。
- 版本由 `APP_VERSION` 注入，镜像可以在不同环境复用。
- 容器以 UID 10001 的非 root 用户运行，删除 Linux capabilities，并禁止权限提升。
- Dockerfile 先安装依赖再复制源代码，以保留依赖层缓存；健康检查与 Kubernetes 探针使用同一个 `/health` 语义。
- 日志写入标准输出，便于 Docker 和 Kubernetes 直接采集。

## Kubernetes

- Deployment、Service 和 Namespace 分离，资源文件按依赖顺序应用。
- 本地 kind 使用 `imagePullPolicy: Never`，由 Playbook 明确加载本地镜像。
- Deployment 设置资源 requests/limits、readinessProbe、livenessProbe 和非 root 安全上下文。
- 入口层保持可替换。ClusterIP 是应用内部服务，NodePort 和临时 port-forward 用于实验验证。
- 发生滚动更新后重新确认 Pod Ready，再建立新的 port-forward。
- 不能只凭 Deployment rollout 或 Service 对象判定成功；通过服务代理实际检查 HTTP 健康、应用身份和版本。自愈演练还应确认被替换的是项目 Pod，并确认版本没有意外变化。
- Gateway 与监控资源放在独立目录，演练仅操作项目专用集群及资源；有中断风险的操作写明影响及回退方法。
- 监控组件明确资源上限，优先使用 API 代理或本机绑定的转发，不为实验仪表盘开放公共端口。

## CI

- 工作流只申请 `contents: read` 权限。
- 使用完整提交 SHA 固定官方 actions，并在行尾保留对应版本注释；升级时先核对上游发布记录和兼容的 runner 版本。
- 先编译 Python 源码，再构建镜像和启动容器，最后验证 `/`、`/health`、`/version`。
- 健康检查设置明确超时，失败时保留容器日志，结束后清理测试容器。
- 发布制品关联完整提交 SHA、CI run ID 和 attempt；先核对制品来源、归档 SHA-256 和镜像配置摘要，再更新应用。实验保留上一版本及回滚路径。

## 文档与证据

- README 以实际交付成果和验收结果为准，不把未实施方案写成项目成果。
- 工作记录保留命令结果、阶段、失败原因和恢复方式，真实地址和凭据不进入公开仓库。
- 故障记录按现象、判断、操作、验证和清理组织，读者可以复现排查路径。
- 代码注释以你的实际取舍为中心，解释为什么采用某个实现和它的适用边界。
- 注释、函数说明、运维文档和面向操作者的显示文字优先使用中文；保留技术术语、程序标识、机器可读字段和第三方原始输出。历史验收记录按实测内容保存。
- 后续 Git 提交说明使用英文类型前缀与中文摘要（如 `docs: 更新运维说明`），不改写既有提交历史。

## 变更验证

- 提交前使用 `git diff --check` 检查差异，核对变更是否仅涉及预期文件和配置。
- 按变更类型选择验证方式：Python 代码执行编译及单元测试；Shell 脚本执行语法检查；Ansible 和 Kubernetes 配置核对语法与结构；CI 工作流在推送后确认运行结果。
- 文档、注释及展示文字变更不需要重复制造服务中断；涉及镜像、部署或告警规则逻辑变更时，再按 [综合验收清单](acceptance-checklist.md) 选择相关现场检查。
