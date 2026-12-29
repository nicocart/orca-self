# syntax=docker/dockerfile:1
FROM debian:12-slim

ARG ORCA_VERSION=1.4.290
ARG ORCA_SHA256_AMD64=09c7eaecea04c5959b58fa558957f57f99c3e605e5ca8f4601cc9f1a44613c7b
ARG ORCA_SHA256_ARM64=29b552937190f3e55c51abd40c4e439d5aa2942adc2e35bbc4c13784873ea1a7
ARG TARGETARCH

LABEL org.opencontainers.image.title="orca-docker" \
      org.opencontainers.image.description="Minimal non-root Docker image for Orca headless server (stablyai/orca)" \
      org.opencontainers.image.version="${ORCA_VERSION}" \
      org.opencontainers.image.source="https://github.com/stablyai/orca" \
      org.opencontainers.image.licenses="MIT"

ENV DEBIAN_FRONTEND=noninteractive

RUN set -eux; \
    apt-get -o Acquire::Retries=5 update; \
    apt-get -o Acquire::Retries=5 install -y --no-install-recommends \
        bash \
        bubblewrap \
        ca-certificates \
        curl \
        git \
        jq \
        libatomic1 \
        openssh-client \
        procps \
        python3 \
        tini \
        tzdata \
        util-linux; \
    mkdir -p -m 755 /etc/apt/keyrings; \
    curl -fsSL --retry 3 --retry-delay 2 https://cli.github.com/packages/githubcli-archive-keyring.gpg \
        -o /etc/apt/keyrings/githubcli-archive-keyring.gpg; \
    chmod go+r /etc/apt/keyrings/githubcli-archive-keyring.gpg; \
    echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/githubcli-archive-keyring.gpg] https://cli.github.com/packages stable main" \
        > /etc/apt/sources.list.d/github-cli.list; \
    apt-get -o Acquire::Retries=5 update; \
    apt-get -o Acquire::Retries=5 install -y --no-install-recommends gh; \
    case "${TARGETARCH}" in \
        amd64) arch="x64"; sha="${ORCA_SHA256_AMD64}" ;; \
        arm64) arch="arm64"; sha="${ORCA_SHA256_ARM64}" ;; \
        *) echo "Unsupported TARGETARCH: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    archive="orca-server-linux-${arch}.tar.gz"; \
    base_url="https://github.com/stablyai/orca/releases/download/v${ORCA_VERSION}"; \
    curl -fsSL --retry 3 --retry-delay 2 -o "/tmp/${archive}" "${base_url}/${archive}"; \
    if [ -n "${sha}" ]; then \
        (cd /tmp && echo "${sha}  ${archive}" | sha256sum -c -); \
    else \
        curl -fsSL --retry 3 --retry-delay 2 -o /tmp/orca-server-sha256sums.txt "${base_url}/orca-server-sha256sums.txt"; \
        (cd /tmp && sha256sum --check --ignore-missing orca-server-sha256sums.txt); \
    fi; \
    mkdir -p /opt/orca-server; \
    tar -xzf "/tmp/${archive}" -C /opt/orca-server --strip-components=1; \
    ln -sf /opt/orca-server/bin/orca-ide /usr/local/bin/orca-ide; \
    rm -f /tmp/orca-server-*; \
    rm -rf /var/lib/apt/lists/*; \
    /opt/orca-server/bin/orca-ide --version

COPY --from=ghcr.io/astral-sh/uv:latest /uv /uvx /usr/local/bin/
COPY --from=node:22-bookworm-slim /usr/local/bin/node /usr/local/bin/node
COPY --from=node:22-bookworm-slim /usr/local/lib/node_modules/npm /usr/local/lib/node_modules/npm

RUN ln -sf /usr/local/lib/node_modules/npm/bin/npm-cli.js /usr/local/bin/npm \
    && ln -sf /usr/local/lib/node_modules/npm/bin/npx-cli.js /usr/local/bin/npx \
    && node --version \
    && npm --version \
    && npx --version \
    && gh --version \
    && python3 --version \
    && uv --version \
    && uvx --version \
    && ! command -v codex \
    && ! command -v agy \
    && groupadd --gid 1000 orca \
    && useradd --uid 1000 --gid 1000 --home-dir /home/orca --create-home --shell /bin/bash orca \
    && mkdir -p /home/orca/.config/orca /home/orca/.local/bin /home/orca/.npm-global/bin /home/orca/.cache/npm /workspaces \
    && chown -R 1000:1000 /home/orca /workspaces

COPY --chmod=755 entrypoint.sh /usr/local/bin/entrypoint.sh
COPY --chmod=755 healthcheck.sh /usr/local/bin/healthcheck.sh
COPY --chmod=755 install-agents.sh /usr/local/bin/install-agents.sh
COPY --chmod=644 orca-path.sh /etc/profile.d/orca-path.sh

ENV HOME=/home/orca \
    ORCA_USER_DATA_PATH=/home/orca/.config/orca \
    NPM_CONFIG_PREFIX=/home/orca/.npm-global \
    NPM_CONFIG_CACHE=/home/orca/.cache/npm \
    ORCA_BIND=0.0.0.0 \
    ORCA_PORT=6768 \
    PATH=/home/orca/.local/bin:/home/orca/.npm-global/bin:/opt/orca-server/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

USER 1000:1000
WORKDIR /home/orca
EXPOSE 6768

HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --retries=3 \
    CMD ["/usr/local/bin/healthcheck.sh"]

ENTRYPOINT ["/usr/bin/tini", "--", "/usr/local/bin/entrypoint.sh"]
CMD ["serve"]
