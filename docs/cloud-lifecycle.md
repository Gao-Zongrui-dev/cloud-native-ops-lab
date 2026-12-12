# 腾讯云 CVM 生命周期实验

目的：用 OpenTofu 管理一台临时云服务器，从计划、创建、状态核对直到销毁。与本地 Kubernetes 实验独立，验证云资源自动化和成本控制。

当前状态：在 Rocky 控制节点使用 OpenTofu 1.13.11 完成格式检查、Provider 初始化和配置验证，返回 `Success! The configuration is valid.`。尚未使用腾讯云账号执行计划、创建或销毁，未产生云资源费用。

## 资源范围与费用

配置在 [infra/tencentcloud](../infra/tencentcloud)。创建独立 VPC、子网、安全组和一台按量计费 Linux CVM，附带一块系统盘。使用已有的区域内 SSH 密钥对。由于只验证资源生命周期，CVM 不分配公网地址，安全组拒绝入站连接，也不创建 EIP、NAT 网关、负载均衡或数据盘。本实验通过控制台检查实例状态，无需从外部登录实例。

开始前登录腾讯云，确认学生资格及其优惠是否适用于按量计费，核对地域、可用区、小规格实例库存、Linux 公共镜像和系统盘组合价格。以账号中实际报价为准，预留创建及销毁时间，按预计总时长计算费用，累计不超过 20 元。可以按 1 小时实验加 1 小时清理缓冲做初始估算；若无法确认总费用或超出预算，只保留设计和计划记录。

价格与释放规则：[CVM 价格总览](https://cloud.tencent.com/document/product/213/2176)、[价格计算器说明](https://cloud.tencent.com/document/product/213/15378)、[销毁及退还说明](https://cloud.tencent.com/document/product/213/4930)。

## 初始化和计划

在具备 OpenTofu、Git、Bash 和网络访问的 Linux 运维终端取得本仓库。使用专门的腾讯云子账号或临时凭据，权限覆盖本实验涉及的资源及相应查询操作。真实密钥不写入仓库或命令历史。

```bash
cd cloud-ops-project/infra/tencentcloud
umask 077
cp -n terraform.tfvars.example terraform.tfvars
chmod 600 terraform.tfvars
```

按已经核对的报价和资源 ID 编辑本地 `terraform.tfvars`。执行以下命令，把账号凭据读入当前会话环境：

```bash
read -rsp 'SecretId: ' TENCENTCLOUD_SECRET_ID; echo
read -rsp 'SecretKey: ' TENCENTCLOUD_SECRET_KEY; echo
export TENCENTCLOUD_SECRET_ID TENCENTCLOUD_SECRET_KEY
bash create.sh
```

如使用临时凭据，还要以相同方式配置 `TENCENTCLOUD_SECURITY_TOKEN`。`create.sh` 默认只执行计划，先完成初始化和配置验证，再显示拟创建的资源。仓库保留实际初始化生成的 `.terraform.lock.hcl`，后续执行以此版本和包校验值为准。此次安装时 Registry 未提供该 Provider 的 GPG 公钥，OpenTofu 跳过签名验证并生成包校验记录；不将此结果表述为独立签名验证通过。

检查计划应仅包含本项目定义的五个资源对象（包括安全组规则集），确认无公网地址、附加磁盘、已有资源修改及销毁操作。计划输出可能包含 ID 和私有地址，公开记录只保留脱敏后的资源数量、计费模式与结果。

## 创建、确认及销毁

实际报价通过核对且计划符合预期后，执行：

```bash
bash create.sh apply
tofu output
tofu state list
```

`apply` 会重新显示本次计划，需要人工输入 `yes`。创建结束后在腾讯云控制台根据输出的实例 ID 确认 CVM 运行、地域、计费方式、系统盘状态与安全组。此时可在控制台为本次实例设置定时销毁作为兜底，时间不得超出费用预算。

保留独立的本地状态文件，即使创建中途失败也保留状态，核对控制台是否出现部分资源。实验完成后在同一目录、同一账号及地域执行：

```bash
bash destroy.sh
```

脚本先列出状态中的资源，再保存一份私有状态备份，最后由 OpenTofu 显示销毁计划并请求确认。销毁以后 `tofu state list` 应为空。再次在控制台检查 CVM（包括回收站）、云硬盘、EIP、快照、子网、安全组和 VPC，确认本次实验资源已经释放。若销毁不完整，保留私有状态和备份，按实际资源 ID 排查并释放剩余资源。费用账单可能延迟，最终以到账账单为准。

结束后可撤销临时凭据，清除会话环境：

```bash
unset TENCENTCLOUD_SECRET_ID TENCENTCLOUD_SECRET_KEY TENCENTCLOUD_SECURITY_TOKEN
```

## 验收记录

- 账号资格、报价、预估使用时长：待确认。
- Provider 初始化及配置验证：Rocky Linux 实测通过；真实账号计划资源：待确认。
- 创建结果、主机状态、实际销毁与账单：待实测。

参考：[OpenTofu Provider 版本说明](https://search.opentofu.org/provider/opentofu/tencentcloud/v1.83.17)、[OpenTofu 操作流程](https://opentofu.org/docs/cli/run/)。
