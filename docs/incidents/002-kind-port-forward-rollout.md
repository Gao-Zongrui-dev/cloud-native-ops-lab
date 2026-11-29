# 故障记录 002：滚动更新导致 port-forward 连接中断

## 现象

在 `cloud-ops-node1` 的 kind 集群中，通过下面的命令访问应用 Service：

```bash
kubectl port-forward --namespace cloud-ops service/cloud-ops-lab 18000:8000
```

执行 Deployment 版本更新后，原端口转发窗口出现：

```text
error forwarding port 8000 to pod ... network namespace ... is closed
error: lost connection to pod
```

随后访问 `127.0.0.1:18000` 出现空回复。

## 原因

`kubectl port-forward service/...` 最终连接到当时选中的 Pod。Deployment 滚动更新会终止旧 Pod 并创建新 Pod，旧 Pod 的网络命名空间随之关闭，原 port-forward 会话也会失效。

## 恢复

确认新 Pod 已经就绪后，重新建立唯一的 port-forward 会话：

```bash
kubectl get pods --namespace cloud-ops -o wide
kubectl port-forward --namespace cloud-ops service/cloud-ops-lab 18000:8000
```

在另一个 node1 会话验证：

```bash
curl --noproxy '*' -i http://127.0.0.1:18000/health
curl --noproxy '*' -i http://127.0.0.1:18000/version
```

如果提示本地端口已经占用，先在旧 port-forward 会话中按一次 `Ctrl+C`，再启动新的唯一会话。

## 结果

`APP_VERSION=dev` 更新为 `v2` 后，`/version` 返回 `v2`。执行 `kubectl rollout undo` 后，重新建立 port-forward，`/version` 恢复 `dev`。Deployment、Service、探针和回滚流程均按预期工作。
