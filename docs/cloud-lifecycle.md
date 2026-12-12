# 腾讯云 CVM 生命周期实验

目的：用 OpenTofu 管理一台临时云服务器，从计划、创建、状态核对直到销毁。与本地 Kubernetes 实验独立，验证云资源自动化和成本控制。

当前状态（后续扩展）：在 Rocky 控制节点使用 OpenTofu 1.13.11 完成格式检查、Provider 初始化和配置验证，返回 `Success! The configuration is valid.`。尚未使用腾讯云账号执行计划、创建或销毁，未产生云资源费用。本地应用交付项目已独立通过验收，本实验不阻塞本版结项。

## 资源范围与费用

配置在 [infra/tencentcloud](../infra/tencentcloud)。创建独立 VPC、子网、安全组和一台按量计费 Linux CVM，附带一块系统盘。使用已有的区域内 SSH 密钥对。由于只验证资源生命周期，CVM 不分配公网地址，安全组拒绝入站连接，也不创建 EIP、NAT 网关、负载均衡或数据盘。本实验通过控制台检查实例状态，无需从外部登录实例。

开始前登录腾讯云，确认学生资格及其优惠是否适用于按量计费，核对地域、可用区、小规格实例库存、Linux 公共镜像和系统盘组合价格。以账号中实际报价为准，预留创建及销毁时间，按预计总时长计算费用，累计不超过 20 元。可以按 1 小时实验加 1 小时清理缓冲做初始估算；若无法确认总费用或超出预算，只保留设计和计划记录。

价格与释放规则：[CVM 价格总览](https://cloud.tencent.com/document/product/213/2176)、[价格计算器说明](https://cloud.tencent.com/document/product/213/15378)、[销毁及退还说明](https://cloud.tencent.com/document/product/213/4930)。

## 账号与报价准备

1. 使用本人账号完成 [腾讯云注册](https://cloud.tencent.com/document/product/378/17985) 和 [个人实名认证](https://cloud.tencent.com/document/product/378/52700)，启用账号登录保护。符合条件时核对 [云+校园](https://cloud.tencent.com/act/pro/campus2026) 学生资格；校园套餐不等于按量计费折扣，不为了本实验直接购买包年包月套餐。
2. 登录费用中心，根据 [预算管理说明](https://cloud.tencent.com/document/product/555/65784) 为实验设 20 元预算及提前告警（例如 10 元、15 元），核对提醒渠道和余额要求。告警可能延时，不能自动终止计费。记录已登录账号的实际组合报价，包括实例、系统盘、镜像、网络及必要的费用冻结；采用按量计费且无公网地址。报价不明确或超预算时停止，不创建资源。
3. 在选定地域准备专用 SSH 密钥对，通过 CVM 控制台 [导入已有公钥](https://cloud.tencent.com/document/product/213/16691)。私钥保留在本地私有目录；将密钥对 ID 填入变量，而不是私钥内容。实验不需要公网 SSH 登录。
4. 通过 [访问管理](https://cloud.tencent.com/document/api/598/43337) 创建专用子用户或使用临时凭据，按 VPC、子网、安全组及 CVM 的实际创建、查询和释放权限授权，不为实验使用主账号 API 密钥或管理员权限。仅在实验所需时生成 [子账号访问密钥](https://cloud.tencent.com/document/product/598/37140)，不通过聊天、截图、Git 或共享文件传递。

开户后先核对状态、费用和配置，不直接购买。实际执行前由维护者确认账号、地域、规格、完整报价及预计销毁时间；清理时只删除本项目专用资源和专用密钥。

## 初始化和计划

在具备 OpenTofu、Python 3、Git、Bash 和网络访问的 Linux 运维终端取得本仓库。使用项目独立目录、默认 workspace 和本地 state；不复用其他项目的状态。真实密钥不写入仓库或命令历史。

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

如使用临时凭据，还要以相同方式配置 `TENCENTCLOUD_SECURITY_TOKEN`。`create.sh` 默认只执行计划，先完成初始化和配置验证，再显示拟创建的资源。仓库保留实际初始化生成的 `.terraform.lock.hcl`，后续使用只读 lock 初始化，核对现有版本和包校验值。此次安装时 Registry 未提供该 Provider 的 GPG 公钥，OpenTofu 跳过签名验证并生成包校验记录；不将此结果表述为独立签名验证通过。

检查计划应仅包含本项目定义的五个资源对象（包括安全组规则集），确认无公网地址、附加磁盘、已有资源修改及销毁操作。脚本会拒绝非空状态的新建操作，以及包含范围外地址或其他资源动作的计划。计划保存在私有临时目录，使用 `tofu show -json` 进行范围检查，退出后清除计划文件。公开记录只保留脱敏后的资源数量、计费模式与结果；脚本不替代实际报价及安全配置的人工确认。

## 创建、确认及销毁

实际报价通过核对且计划符合预期后，执行：

```bash
bash create.sh apply
tofu output
tofu state list
```

`create.sh apply` 重新生成并显示计划，自动检查五个资源均为创建操作，再要求人工输入 `CREATE-LAB`，仅应用本次保存的计划。创建结束后在腾讯云控制台根据输出的实例 ID 确认 CVM 运行、地域、计费方式、系统盘状态与安全组。若当前实例支持定时销毁，可设置为兜底，时间不得超出费用预算，不替代实验结束后的手动资源核查。

保留独立的本地状态文件，即使创建中途失败也保留状态，核对控制台是否出现部分资源。实验完成后在同一目录、同一账号及地域执行：

```bash
bash destroy.sh
```

脚本先列出状态中的资源，拒绝范围外地址，再保存一份私有状态备份。销毁计划只能包含项目中的删除操作；部分创建失败时允许处理其剩余资源。核对账号、地域和资源 ID 后输入 `DESTROY-LAB`，仅应用本次保存的销毁计划。销毁以后 `tofu state list` 应为空。若计划无可删除对象或销毁不完整，应保留状态和备份，核对实际资源后再处理，不能直接删除本地 state。再次在控制台检查 CVM（包括回收站）、云硬盘、EIP、快照、子网、安全组和 VPC，确认本次实验资源已释放；关机不等同于释放，费用账单也可能延迟，最终以实际账单为准。

确认云资源清理完成后，删除本项目专用 SSH 密钥对、撤销实验子账号的密钥或临时凭据，并清除会话环境：

```bash
unset TENCENTCLOUD_SECRET_ID TENCENTCLOUD_SECRET_KEY TENCENTCLOUD_SECURITY_TOKEN
```

## 验收记录

- 账号资格、报价、预估使用时长：待确认。未注册账号，不记录已配置云端预算或身份权限。
- Provider 初始化及配置验证：Rocky Linux 实测通过；真实账号计划资源：待确认。
- 计划范围检查与流程保护：本机 16 项离线测试通过（9 项计划和状态校验，7 项 Bash 流程模拟）。已使用 OpenTofu 1.13.11 生成内置资源的实际 JSON 计划，验证拒绝非项目资源；未调用腾讯云 API，也未执行实际创建或销毁。
- 创建结果、主机状态、实际销毁与账单：待实测。

参考：[OpenTofu Provider 版本说明](https://search.opentofu.org/provider/opentofu/tencentcloud/v1.83.17)、[OpenTofu 计划 JSON 格式](https://opentofu.org/docs/v1.13/internals/json-format/)、[OpenTofu 保存计划的应用方式](https://opentofu.org/docs/cli/commands/apply/)。
