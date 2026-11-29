# 故障演练 001：Nginx 本机可访问，跨节点 HTTP 访问失败

## 环境与现象

在 Rocky Linux 9 实验环境中，通过 Ansible 在受控节点安装并启动 Nginx。Playbook 的本机 HTTP 检查成功，但控制节点访问受控节点 80 端口时，`curl` 返回连接失败并提示没有到主机的路由。

## 定位过程

1. `ss -ltn` 显示受控节点在 IPv4 的 `0.0.0.0:80` 上监听。
2. 控制节点的 `ip route get` 显示到受控节点有直连路由；SSH 管理连接也已建立。
3. 受控节点 `firewall-cmd --get-active-zones` 显示网卡属于 `public` 区域；该区域当时允许 SSH 等服务，但未列出 HTTP。SELinux 状态为 Enforcing。
4. 使用 Ansible 在受控节点 `public` 区域临时允许 HTTP 后，控制节点的 HTTP 请求返回 200。前后对照支持防火墙运行时规则是本次失败的原因。

排查过程中，临时 HTTP 规则曾被误加到控制节点；确认提示符后已从控制节点的运行时规则撤回，再通过 Ansible 明确对受控节点操作。此项经验提醒我们执行多主机命令前核对目标。

## 修复与验证

- 编写 `ansible/playbooks/allow-http.yml`，通过 `ansible.posix.firewalld` 管理实验节点 `public` 区域的 HTTP 服务，同时设置运行时和永久规则。
- 首次执行 Playbook 返回 `changed=1`、`failed=0`。
- 单独查询永久配置返回 `yes`；第二次运行 Playbook 返回 `changed=0`、`failed=0`。
- 放行运行时规则后的跨节点请求返回 HTTP 200。尚未通过实际防火墙 reload 或虚拟机重启测试持久化后的访问。

## 边界与复现说明

该实验只在个人 VMware NAT 环境中进行。`public` 区域会将规则应用于此区域的入站流量；在其他环境使用前应先确认活动区域、接口和允许访问的来源。实验未关闭 firewalld 或 SELinux。HTTP 状态检查成功不代表应用级高可用或生产安全。
