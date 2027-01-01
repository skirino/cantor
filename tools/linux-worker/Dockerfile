# Linux worker image, for linux-arm64 and linux-x86_64. The base is pinned by digest: its id is
# the base environment of the worker (docs/spec/execution/platform.md#base-environment). Tools that
# Actions use from the host, such as the C toolchain, belong in this image: what is added on top of it
# (the worker image) is not part of Action keys.
FROM debian@sha256:8aa5a7bf5a1955bddbe7d74fcdd0b91ab30e74362a8b73af672b0481b35b44a0 AS host
RUN apt-get update \
 && apt-get install -y --no-install-recommends bubblewrap ca-certificates curl git procps gcc g++ libc6-dev make \
 && rm -rf /var/lib/apt/lists/*
# build.sh puts a self-built UCM on the stage above instead, so that the image has no layer with the release.
FROM host
# The Linux runtime has its own identity: never inherit CANTOR_UCM_RELEASE from a macOS build host.
ARG UCM_RELEASE=release/2.0.2
ARG TARGETARCH
RUN case "$TARGETARCH" in arm64) ucm_arch=arm64 ;; amd64) ucm_arch=x64 ;; *) echo "no UCM for $TARGETARCH" >&2; exit 1 ;; esac \
 && mkdir -p /opt/ucm && curl -fsSL "https://github.com/unisonweb/unison/releases/download/release%2F2.0.2/ucm-linux-$ucm_arch.tar.gz" | tar -xz -C /opt/ucm \
 && ln -s /opt/ucm/ucm /usr/local/bin/ucm \
 && test "$(ucm version | sed -n 's/^ucm version: \([^ ]*\).*/\1/p')" = "$UCM_RELEASE"
ENV CANTOR_UCM_RELEASE=${UCM_RELEASE}
