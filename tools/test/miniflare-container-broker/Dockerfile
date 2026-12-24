# The local Miniflare spike runs the real Unison TCP broker, not the TypeScript broker.
# Both stages are linux/amd64 because that is the Cloudflare Containers image architecture.
FROM debian@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS bundle
RUN apt-get update \
 && apt-get install -y --no-install-recommends ca-certificates curl libgmp10 \
 && rm -rf /var/lib/apt/lists/*
ARG UCM_RELEASE=release/2.0.2
ARG UCM_URL=https://github.com/unisonweb/unison/releases/download/release%2F2.0.2/ucm-linux-x64.tar.gz
RUN mkdir -p /opt/ucm && curl -fsSL "$UCM_URL" | tar -xz -C /opt/ucm \
 && ln -s /opt/ucm/ucm /usr/local/bin/ucm \
 && test "$(ucm version | sed -n 's/^ucm version: \([^ ]*\).*/\1/p')" = "$UCM_RELEASE"
COPY codebase /tmp/codebase
RUN ucm -C /tmp/codebase bundle cantor/main:cantor.internal.broker.main /tmp/cantor-broker

FROM debian@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0
RUN apt-get update \
 && apt-get install -y --no-install-recommends libgmp10 python3 \
 && rm -rf /var/lib/apt/lists/*
COPY --from=bundle /tmp/cantor-broker /cantor/cantor-broker
COPY entrypoint.py /cantor/entrypoint.py
EXPOSE 8080
ENTRYPOINT ["python3", "/cantor/entrypoint.py"]
