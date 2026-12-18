"""用于验证项目应用交付流程的轻量 HTTP 服务。"""

import os

from fastapi import FastAPI


# 通过环境变量注入版本，同一镜像可在不同环境中使用，无需重新构建源码。
APP_VERSION = os.getenv("APP_VERSION", "dev")
app = FastAPI(title="Cloud Ops Lab", version=APP_VERSION)


@app.get("/")
def root() -> dict[str, str]:
    """返回服务标识和当前部署的应用版本。"""
    return {"service": "cloud-ops-lab", "version": APP_VERSION}


@app.get("/health")
def health() -> dict[str, str]:
    """提供轻量的存活与就绪探测响应。"""
    return {"status": "ok"}


@app.get("/version")
def version() -> dict[str, str]:
    """返回部署环境注入的版本。"""
    return {"version": APP_VERSION}
