# Gateway API 入口路由实验

## 设计取舍

原来的 ClusterIP 和 NodePort 已用于验证集群内部转发与 node1 本机入口。现在增加 Gateway API，练习 HTTP Host 匹配、后端 Service 引用以及入口故障定位。

选用 kind 官方配套的 cloud-provider-kind v0.12.0。该版本源码依赖 kind v0.33.0 和 Kubernetes v1.37 系列客户端，支持 Gateway API 标准通道。启动控制器后，它会安装相应 CRD、注册 GatewayClass，创建 Gateway 时再生成 Envoy 容器。现有应用、集群配置和 Service 可以继续使用。

访问路径为 node1 上的 curl → Envoy 代理 → HTTPRoute 指定的 ClusterIP Service → FastAPI Pod。

| 对象 | 配置 |
| --- | --- |
| GatewayClass | cloud-provider-kind |
| Gateway | cloud-ops-lab-gateway，HTTP/80，仅接收 cloud-ops 内的路由 |
| 正常入口 | api.cloud-ops-lab.example，转发到 cloud-ops-lab:8000 |
| 故障演练入口 | fault.cloud-ops-lab.example，故意引用不存在的 Service |

这是 kind 实验专用实现。控制器需要挂载 Docker socket，其代理容器也有较高权限，因此实验只在专用 node1 上开启，采用本机 Docker bridge IPv4 地址验证，不为 Windows 或其他网络永久开放端口。两个 Host 名称使用保留的 .example 后缀，通过请求头匹配，不需要 DNS 记录。

## 1. 启动前检查

当前配置适用于 cloud-ops-node1 上唯一的 cloud-ops-lab kind 集群。登录 node1 的 ops 用户，确认原有应用已经 Ready。部署和故障演练应在空闲时段依次执行。

```
hostname -s
free -h
df -h / /var/lib/docker
kind get clusters
kubectl --context kind-cloud-ops-lab -n cloud-ops get deployment,pod,service
docker ps --format 'table {{.Names}}\t{{.Status}}\t{{.Image}}'
```

应能看到原有应用的 Deployment、Running Pod、ClusterIP 和 NodePort Service。若系统内存、磁盘或 Docker 服务异常，先处理基础问题。其他 kind 集群、其他入口组件或不属于本次实验的 Gateway 仍在使用时，不能共用这个控制器的启停脚本。

从仓库同步 k8s/gateway/ 到 node1 的 ~/cloud-ops-lab/k8s/gateway/，同步 scripts/gateway/ 到 ~/cloud-ops-lab/scripts/gateway/。保留两个目录的相对位置。脚本为 Bash，传输时保留 LF 换行。

## 2. 配置入口

在 node1 执行：

```
cd ~/cloud-ops-lab
bash scripts/gateway/entry.sh setup
```

脚本会通过本地 Docker 启动固定版本的控制器，等待 GatewayClass Accepted，按顺序应用 Gateway 和 HTTPRoute，等待 Gateway Programmed 与 Route Accepted、ResolvedRefs，并从实际分配的 IPv4 地址请求 /health 和 /version。

首次执行需要访问 registry.k8s.io 和代理镜像所在的镜像仓库。若镜像拉取失败，保留错误输出后再处理镜像仓库网络；若 Docker socket 访问受限，应核对 ops 的 Docker 权限、控制器日志及 SELinux 日志。不要为了完成这次实验修改 socket 文件权限或关闭 SELinux。

预期结果：

- GatewayClass 为 cloud-provider-kind，Accepted=True。
- Gateway 获得 IPv4 ADDRESS，Programmed=True。
- 正常 HTTPRoute 为 Accepted=True、ResolvedRefs=True。
- /health 返回 HTTP 200 与 {"status":"ok"}，/version 返回当前应用版本。
- 原有 ClusterIP、NodePort Service 仍存在。

可再次执行只读验证：

```
bash scripts/gateway/entry.sh verify
```

也可以直接使用 kubectl 查看状态及发起 HTTP 请求：

```
kubectl --context kind-cloud-ops-lab -n cloud-ops describe gateway cloud-ops-lab-gateway
kubectl --context kind-cloud-ops-lab -n cloud-ops describe httproute cloud-ops-lab-route
GATEWAY_IP=$(kubectl --context kind-cloud-ops-lab -n cloud-ops \
  get gateway cloud-ops-lab-gateway -o jsonpath='{.status.addresses[0].value}')
curl --noproxy '*' -fsS --max-time 5 \
  -H 'Host: api.cloud-ops-lab.example' "http://$GATEWAY_IP/health"
```

## 3. 后端引用错误演练

这次故障只发生在单独的测试 Host 上。主路由、应用 Deployment 和两个 Service 继续运行。

```
cd ~/cloud-ops-lab
bash scripts/gateway/entry.sh drill
```

脚本创建临时 HTTPRoute，并将后端指向不存在的 cloud-ops-lab-missing Service。随后按下列顺序检查：

1. 临时路由匹配 Gateway，但后端引用解析失败。预期 ResolvedRefs=False，Reason 为 BackendNotFound。
2. 请求故障 Host 的 /health 应返回 HTTP 500，正常 Host 的 /health 仍为 HTTP 200。
3. 修正临时路由的 backendRefs 为现有 cloud-ops-lab:8000，等待当前配置的 ResolvedRefs=True。
4. 再次访问临时 Host 和正常 Host，两边均应返回 HTTP 200 与 {"status":"ok"}。脚本结束时删除临时路由。

故障 Host 走的是独立 HTTPRoute。500 说明入口路由已匹配但后端配置无效，这时应先检查 Route 的状态和引用对象，再检查 Pod 日志。若意外中断后临时路由残留，先检查对象标签，再按清理步骤处理。

常用诊断命令：

```
kubectl --context kind-cloud-ops-lab -n cloud-ops get gateway,httproute
kubectl --context kind-cloud-ops-lab -n cloud-ops describe httproute cloud-ops-lab-route
kubectl --context kind-cloud-ops-lab -n cloud-ops get endpointslice \
  -l kubernetes.io/service-name=cloud-ops-lab
docker logs --tail 100 cloud-ops-lab-gateway-controller
```

先确认 GatewayClass、Gateway 和 HTTPRoute 状态，再确认 ClusterIP Service 与 EndpointSlice。如需确认后端应用自身是否正常，也可通过此前的 NodePort 或临时 port-forward 验证。

## 4. 从控制节点验证（可选）

node1 上的 Gateway 地址属于其内部 Docker 网络。需要从控制节点验证 Gateway 路由时，优先在控制节点使用 SSH 本地端口转发。这样可以经过同一个 Envoy 入口，同时保持转发端口只绑定控制节点本机。

在控制节点使用两个 SSH 会话。第一个会话输入两个实际 IPv4 地址，再启动转发：

```
read -r -p 'node1 IPv4: ' NODE1_IP
read -r -p 'Gateway IPv4: ' GATEWAY_IP
ssh -i ~/.ssh/cloud_ops_ansible -N \
  -L "127.0.0.1:18080:$GATEWAY_IP:80" -o ExitOnForwardFailure=yes \
  "ops@$NODE1_IP"
```

第二个控制节点终端发起请求：

```
curl --noproxy '*' -fsS --max-time 5 \
  -H 'Host: api.cloud-ops-lab.example' http://127.0.0.1:18080/health
```

验证结束，在第一个会话按 Ctrl+C 关闭 SSH 转发。这个步骤不需要修改 node1 防火墙规则。

## 5. 清理与验收

完成验证后在 node1 执行：

```
cd ~/cloud-ops-lab
bash scripts/gateway/entry.sh cleanup
kubectl --context kind-cloud-ops-lab -n cloud-ops get pod,service
```

脚本删除本次实验的两个 HTTPRoute（临时路由如有残留）和 Gateway，等待控制器回收对应 Envoy 容器，最后停止控制器。GatewayClass 和 CRD 属于集群级公共资源，保留以便下次使用。原有 Namespace、Deployment、Service、kind 集群和防火墙配置均保留。若清理时控制器已停止且 Gateway 仍存在，可先恢复同一版本的控制器，使它有机会完成资源回收。如果出现其他依赖该控制器的入口对象，先核对它们的归属。

清理结果可通过以下命令检查，预期没有本项目的 Gateway、HTTPRoute 和相关容器，原有应用的 Service 仍存在。

```
kubectl --context kind-cloud-ops-lab -n cloud-ops get gateway,httproute
docker ps -a --filter name=cloud-ops-lab-gateway-controller
docker ps -a --filter \
  label=io.x-k8s.cloud-provider-kind.gateway.name=cloud-ops-lab/cloud-ops/cloud-ops-lab-gateway
```

## 实验状态

清单与启停、检查、演练脚本已准备，尚未在 Rocky node1 执行。第 2 至 5 节中的结果是验收预期，需保存实际 Gateway/HTTPRoute 状态、HTTP 返回码、镜像摘要、内存情况以及清理结果，再补入工作记录。公开证据中用 `<GATEWAY_IP>` 和 `<NODE1_IP>` 代替实验环境的实际地址。

参考资料：

- [Kubernetes：使用 kind 体验 Gateway API](https://kubernetes.io/blog/2026/01/28/experimenting-gateway-api-with-kind/)
- [cloud-provider-kind v0.12.0 发布记录](https://github.com/kubernetes-sigs/cloud-provider-kind/releases/tag/v0.12.0)
- [cloud-provider-kind v0.12.0 源码依赖](https://github.com/kubernetes-sigs/cloud-provider-kind/blob/v0.12.0/go.mod)
- [Gateway API 状态和后端异常处理](https://gateway-api.sigs.k8s.io/geps/gep-1364/)
