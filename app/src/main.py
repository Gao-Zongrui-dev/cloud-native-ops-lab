import os

from fastapi import FastAPI


APP_VERSION = os.getenv("APP_VERSION", "dev")
app = FastAPI(title="Cloud Ops Lab", version=APP_VERSION)


@app.get("/")
def root() -> dict[str, str]:
    return {"service": "cloud-ops-lab", "version": APP_VERSION}


@app.get("/health")
def health() -> dict[str, str]:
    return {"status": "ok"}


@app.get("/version")
def version() -> dict[str, str]:
    return {"version": APP_VERSION}
