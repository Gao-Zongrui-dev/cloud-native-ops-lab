# FastAPI 示例应用

这是项目的最小运维对象，只提供 `/`、`/health` 和 `/version` 三个接口。版本通过 `APP_VERSION` 环境变量注入，日志写到标准输出，容器以非 root 用户运行。

## 接口约定

| 接口 | `APP_VERSION=dev` 时的预期响应 | 用途 |
| --- | --- | --- |
| `GET /` | `{"service":"cloud-ops-lab","version":"dev"}` | 核对服务身份及应用版本 |
| `GET /health` | `{"status":"ok"}` | 容器健康检查及 Kubernetes 探针 |
| `GET /version` | `{"version":"dev"}` | 核对发布或回滚后的版本 |

正常请求返回 HTTP 200。`/health` 是轻量应用探测，不代表主机、网络或集群整体健康。

## 本地运行

```bash
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
APP_VERSION=dev uvicorn src.main:app --host 127.0.0.1 --port 8000
```

## 容器运行

```bash
docker build --tag cloud-ops-lab:dev .
docker run --rm --name cloud-ops-lab -p 8000:8000 -e APP_VERSION=dev cloud-ops-lab:dev
```

验证接口：

```bash
curl http://127.0.0.1:8000/
curl http://127.0.0.1:8000/health
curl http://127.0.0.1:8000/version
```

容器启动后，可在另一终端核对运行用户和健康状态：

```bash
docker exec cloud-ops-lab id -u
docker inspect --format '{{.State.Health.Status}}' cloud-ops-lab
```

预期 UID 为 `10001`，健康检查正常后显示 `healthy`。

实际构建结果、镜像版本和故障记录由实验环境补充；文档中的命令本身不表示已经运行。
