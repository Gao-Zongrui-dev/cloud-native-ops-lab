# 故障记录 003：kind Docker bridge 地址无法跨虚拟机访问

## 现象

在 node1 上，NodePort Service 通过 kind 控制面容器地址 `<KIND_NODE_IP>:30080` 请求 `/health` 返回 `{"status":"ok"}`。从控制节点请求同一地址时，curl 返回 `Recv failure: 连接被对方重设`。

## 判断

`<KIND_NODE_IP>` 是 node1 上 Docker 网络中的 kind 节点容器地址。它适合验证 node1 宿主机到 kind 节点的本机路径，不是 VMware 两台虚拟机之间的服务地址。该结果不表示应用 Pod、Service 或 NodePort 配置失败。

## 低风险验证路径

在 node1 上临时允许宿主机端口并绑定 port-forward：

```bash
sudo firewall-cmd --add-port=18000/tcp
kubectl port-forward --address 0.0.0.0 \\
  --namespace cloud-ops \\
  service/cloud-ops-lab \\
  18000:8000
```

保持 port-forward 会话运行，在控制节点使用 node1 当前 VMware 地址请求：

```bash
curl --noproxy '*' -i \\
  --connect-timeout 3 \\
  http://<NODE1_IP>:18000/health
```

验证完成后，在 node1 的 port-forward 会话按 `Ctrl+C`，再撤销临时防火墙规则：

```bash
sudo firewall-cmd --remove-port=18000/tcp
```

该路径用于验证跨虚拟机访问，不把 Docker bridge 地址暴露为固定入口，也不需要重建 kind 集群。port-forward 会话在 Pod 滚动更新时可能中断，需要确认 Pod Ready 后重新建立。

## 实际结果

控制节点通过 `http://<NODE1_IP>:18000/health` 收到 HTTP 200 和 `{"status":"ok"}`。验证结束后 port-forward 已停止，临时防火墙端口移除命令返回成功。
