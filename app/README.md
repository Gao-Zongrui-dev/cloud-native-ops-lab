# FastAPI 示例应用

这是项目的最小运维对象，只提供 `/`、`/health` 和 `/version` 三个接口。版本通过 `APP_VERSION` 环境变量注入，日志写到标准输出，容器以非 root 用户运行。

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

实际构建结果、镜像版本和故障记录由实验环境补充；文档中的命令本身不表示已经运行。
