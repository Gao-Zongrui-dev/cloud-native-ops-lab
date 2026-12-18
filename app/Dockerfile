# 使用精简基础镜像；CI 与本地部署共用此 Dockerfile。
FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    APP_VERSION=dev

WORKDIR /app

# 先安装依赖，源码变化时可复用依赖层的构建缓存。
COPY requirements.txt ./
RUN pip install --no-cache-dir --disable-pip-version-check -r requirements.txt \
    && useradd --create-home --uid 10001 appuser

COPY src ./src
RUN chown -R appuser:appuser /app

# 应用运行不需要 root 权限。
USER appuser
EXPOSE 8000

# 容器健康检查与 Kubernetes 探针使用相同的接口。
HEALTHCHECK --interval=10s --timeout=3s --start-period=5s --retries=3 \
  CMD python -c "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=2)"

CMD ["uvicorn", "src.main:app", "--host", "0.0.0.0", "--port", "8000"]
