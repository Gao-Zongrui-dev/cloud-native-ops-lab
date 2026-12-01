"""Small HTTP service used to exercise the project's delivery workflow."""

import os

from fastapi import FastAPI


# Keep the version in the environment so the same image can be promoted
# through environments without rebuilding application source code.
APP_VERSION = os.getenv("APP_VERSION", "dev")
app = FastAPI(title="Cloud Ops Lab", version=APP_VERSION)


@app.get("/")
def root() -> dict[str, str]:
    """Return the service identity and the deployed application version."""
    return {"service": "cloud-ops-lab", "version": APP_VERSION}


@app.get("/health")
def health() -> dict[str, str]:
    """Return a lightweight liveness/readiness response."""
    return {"status": "ok"}


@app.get("/version")
def version() -> dict[str, str]:
    """Return the version injected by the deployment environment."""
    return {"version": APP_VERSION}
