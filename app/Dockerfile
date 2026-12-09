# syntax=docker/dockerfile:1
# Hardened image: multi-stage, pinned minor base, non-root numeric UID,
# no shell-dependent entrypoint, nothing written outside /tmp at runtime.

FROM python:3.12-slim AS build
WORKDIR /src
COPY main.py .
RUN python -m compileall -q main.py

FROM python:3.12-slim AS runtime
# Numeric UID/GID so runAsNonRoot can be verified by the kubelet.
RUN groupadd --gid 10001 app \
 && useradd --uid 10001 --gid 10001 --no-create-home --shell /usr/sbin/nologin app \
 && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY --from=build --chown=10001:10001 /src/main.py /app/main.py
ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PORT=8080
USER 10001:10001
EXPOSE 8080
HEALTHCHECK --interval=30s --timeout=3s CMD ["python", "-c", "import urllib.request;urllib.request.urlopen('http://127.0.0.1:8080/healthz')"]
ENTRYPOINT ["python", "/app/main.py"]
