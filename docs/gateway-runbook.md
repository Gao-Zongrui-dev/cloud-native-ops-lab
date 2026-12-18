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

默认控制器镜像来自 Kubernetes 官方 registry.k8s.io，以 [上游晋级清单](https://github.com/kubernetes/k8s.io/blob/main/registry.k8s.io/images/k8s-staging-cloud-provider-kind/images.yaml) 中 v0.12.0 的 digest 固定版本。首次执行需要访问官方 registry 和 Envoy 代理镜像所在的 Docker Hub。若 Docker socket 访问受限，应核对 ops 的 Docker 权限、控制器日志及 SELinux 日志。不要为了完成这次实验修改 socket 文件权限或关闭 SELinux。

### 官方镜像仓库不可达时的本地回退

registry.k8s.io 会把镜像下载重定向到区域镜像后端。如果多个官方后端均无法连接，可以采用下面的回退，而不修改 Docker daemon、信任未知镜像站或关闭 TLS 校验。

1. 从 [v0.12.0 官方发布资产](https://github.com/kubernetes-sigs/cloud-provider-kind/releases/expanded_assets/v0.12.0) 下载 `cloud-provider-kind_0.12.0_linux_amd64.tar.gz`（约 19.7 MB）。node1 无法下载时可以使用网络正常的控制节点或 Windows 主机下载，再通过 SFTP/SSH 上传到 node1 的 ops 用户目录。不要把二进制归档或镜像提交到 GitHub 仓库。
2. 在 node1 验证归档 SHA256，构建本地镜像。构建脚本默认通过官方 Docker Hub 的 `docker:29-cli` 取得镜像 digest，并使用该固定 digest 构建；后续重现时可把输出的完整 digest 引用作为脚本的第二个参数。脚本内也会再次校验归档，并通过 Python 标准库提取唯一的可执行文件，不允许未通过校验的二进制进入镜像。

```bash
cd ~/cloud-ops-lab
sha256sum ~/cloud-provider-kind_0.12.0_linux_amd64.tar.gz
# 预期 SHA-256：5716aca8f01a85172c12f3b6329c70f151bec02c91b6f600c9f230845ee138e6
bash scripts/gateway/build-local-controller.sh \
  ~/cloud-provider-kind_0.12.0_linux_amd64.tar.gz
GATEWAY_CONTROLLER_SOURCE=local bash scripts/gateway/entry.sh setup
```

若 Docker Hub 不可访问，可将第二个参数指定为 [Docker 官方 ECR Public 镜像](https://gallery.ecr.aws/docker/library/docker) 的相同 runtime tag，脚本会解析并固定该官方仓库的 digest：

```bash
bash scripts/gateway/build-local-controller.sh \
  ~/cloud-provider-kind_0.12.0_linux_amd64.tar.gz \
  public.ecr.aws/docker/library/docker:29-cli
GATEWAY_CONTROLLER_SOURCE=local bash scripts/gateway/entry.sh setup
```

该镜像参照 [v0.12.0 上游 Dockerfile](https://github.com/kubernetes-sigs/cloud-provider-kind/blob/v0.12.0/Dockerfile) 的运行时阶段，将官方发布的 Linux amd64 二进制放入 Docker CLI 基础镜像，而不是自行修改控制器源码。镜像使用独立的 `cloud-ops-project/cloud-provider-kind:v0.12.0-local` 标签，与官方发布镜像的 digest 不同，不能把两者混称。构建输出中记录的发布归档 SHA256、基础镜像 digest 和本地镜像 ID 是本地回退的验收依据。`verify`、`drill`、`cleanup` 的命令保持不变；若需要在清理前重启控制器，则使用原先相同的镜像来源。

代理默认仍为该控制器版本指定的 `docker.io/envoyproxy/envoy:v1.33.2`。如 Docker Hub 也不可访问，优先从可信网络环境获取原始镜像并离线导入。如果无法获取原始镜像，则可使用下方严格限定版本的本地代理回退。

### Envoy 官方代理镜像不可达时的本地回退

控制器能够注册 GatewayClass 不代表代理已启动。当 Gateway 长时间没有 Programmed=True 时，应查看控制器日志。只有确认故障来自 Envoy 镜像拉取，才执行这一回退（无需修改原有应用或集群配置）。

1. 从 [Envoy 官方 v1.33.2 发布资产](https://github.com/envoyproxy/envoy/releases/expanded_assets/v1.33.2) 获取 `envoy-1.33.2-linux-x86_64` 和 `checksums.txt.asc`。从 [同版本源码中的 releases.asc](https://github.com/envoyproxy/envoy/blob/v1.33.2/releases.asc) 取得维护者公钥。首次核验使用独立 GPG keyring，核对签名的主密钥指纹并校验二进制 SHA256。以下命令可在具有 GPG 的 Linux 主机上执行，不要求在 node1 安装 GPG：

```bash
VERIFY_HOME=$(mktemp -d)
gpg --homedir "$VERIFY_HOME" --batch --import releases.asc
gpg --homedir "$VERIFY_HOME" --batch --status-fd 1 \
  --output checksums.txt --decrypt checksums.txt.asc >signature-status.txt
grep -F '[GNUPG:] VALIDSIG 0AFCE836BA4D1D35763C8523D8CDC3750181F31F' signature-status.txt
grep 'envoy-1.33.2-linux-x86_64$' checksums.txt | sha256sum -c -
```

已通过上述上游维护者签名校验得到的 Linux amd64 二进制 SHA256 为 `bd2ff87c5efc95fd7880d710915f573c1aab4d9c55d8da886dcd91df43fad741`。若签名指纹或 SHA256 不符，应停止构建。

2. 将二进制上传到 node1 的 ops 用户目录，构建本地 Envoy 镜像：

```bash
cd ~/cloud-ops-lab
bash scripts/gateway/build-local-envoy.sh ~/envoy-1.33.2-linux-x86_64
```

脚本使用 Docker 官方 ECR Public 的 Debian trixie-slim 基础镜像（也允许官方 Debian bookworm-slim 或 Ubuntu 22.04），固定其实际 digest、校验发布二进制 SHA256、安装运行时依赖并检查版本。源发布镜像使用 Ubuntu 22.04，本地回退不是同一容器镜像，必须记录实际基础镜像 digest 和构建镜像 ID。参照 [cloud-provider-kind v0.12.0 Gateway 启动逻辑](https://github.com/kubernetes-sigs/cloud-provider-kind/blob/v0.12.0/pkg/gateway/envoy.go)，本地镜像提供 Bash、可写 `/home/envoy` 和 Envoy 二进制，启动时降权为 envoy 用户，并通过网络关闭的容器做启动兼容性检查。该镜像不声明 admin 端口，避免控制器的 `--publish-all` 将 admin 暴露到 VM。

3. 如果此前已创建 Gateway 或启动控制器，在切换代理来源前先执行项目专用清理，保留原有 Deployment、Service 和集群：

```bash
bash scripts/gateway/entry.sh cleanup
GATEWAY_CONTROLLER_SOURCE=local GATEWAY_ENVOY_SOURCE=local \
  bash scripts/gateway/entry.sh setup
```

若控制器原版官方镜像已可用，仅设置 `GATEWAY_ENVOY_SOURCE=local` 即可。该参数只通过控制器容器的 `CLOUD_PROVIDER_KIND_REGISTRY_URL=localhost/cloud-ops-project` 选择同名、同版本的本地代理镜像 `localhost/cloud-ops-project/envoyproxy/envoy:v1.33.2`；不修改 Docker daemon、不替换官方镜像标签。后续 `verify` 会检查实际代理容器的镜像引用，并输出其镜像 ID。`drill`、`cleanup` 均无需再设置环境变量。切回官方代理同样应先执行项目专用清理再启动。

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

node1 实测采用控制器与代理的本地镜像备用路线：

- cloud-provider-kind v0.12.0 本地镜像 ID `sha256:cb97ba40f31831366491f000c04679df9fe41cabb6eccc5aab3b5f3134da1e38`，Docker CLI 基础镜像 `public.ecr.aws/docker/library/docker@sha256:eade43d42d61395f3378ab33afb671f8f31cdc1429a525341911346348173c35`。
- Envoy v1.33.2 本地镜像 ID `sha256:d6ccdddb03170b91744e5ba645ad13f41e6b85ab7b0516155609fdc3b5636fa2`，Ubuntu 基础镜像 `public.ecr.aws/docker/library/ubuntu@sha256:b000e69a50ff940390233025e7a337fb8469b509e2334fa4d018ac30f3e18cdb`。构建自检通过非 root 与 TTY 日志写入检查。
- Gateway `Programmed=True`，正常路由 `Accepted=True`、`ResolvedRefs=True`；`/health` 返回 HTTP 200 和 `{"status":"ok"}`，`/version` 返回 HTTP 200 和 `{"version":"dev"}`。
- 容器内 `ps -eo user,comm` 确认 Envoy 进程用户为 `envoy`；未发现代理对 VM 发布的端口。再次启动入口，从控制节点通过 SSH 本机端口转发请求正常 Host，返回 HTTP 200；停止转发后清理 Gateway。
- 故障路由的 `ResolvedRefs=False`、`BackendNotFound` 和 HTTP 500 已验证，正常路由保持 HTTP 200；修正引用后故障路由恢复 HTTP 200 并删除。
- 清理时确认代理容器移除、控制器停止、原 ClusterIP 和 NodePort Service 仍存在，监控探测成功。

连接故障及 Envoy 日志权限定位见 [镜像仓库连接故障复盘](incidents/005-image-registry-connectivity.md)。公开证据中用 `<GATEWAY_IP>` 和 `<NODE1_IP>` 代替实验环境的实际地址。

参考资料：

- [Kubernetes：使用 kind 体验 Gateway API](https://kubernetes.io/blog/2026/01/28/experimenting-gateway-api-with-kind/)
- [cloud-provider-kind v0.12.0 发布记录](https://github.com/kubernetes-sigs/cloud-provider-kind/releases/tag/v0.12.0)
- [cloud-provider-kind v0.12.0 源码依赖](https://github.com/kubernetes-sigs/cloud-provider-kind/blob/v0.12.0/go.mod)
- [Gateway API 状态和后端异常处理](https://gateway-api.sigs.k8s.io/geps/gep-1364/)
