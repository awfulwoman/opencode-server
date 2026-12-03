# syntax=docker/dockerfile:1

# The opencode server image. The container is the boundary: read-only root
# filesystem, all capabilities dropped, no-new-privileges, and only the mounted
# project directories and /app writable at run time (see the README for the
# expected mounts).
#
# Nothing personal is baked in. The toolchain that the agent uses for everyday
# work is installed on first start by mise, into /app, so it lives on the
# persistent volume and not in the image.

FROM debian:13-slim AS builder

ARG OPENCODE_VERSION=2.3.2
ARG MISE_VERSION=2026.11.14
ARG TARGETARCH

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

RUN apt-get update \
    && apt-get install --no-install-recommends -y \
         bash ca-certificates curl gzip openssl tar unzip xz-utils \
    && rm -rf /var/lib/apt/lists/*

# mise: the release asset is immutable and is checked against the release's own
# SHASUMS256.txt.
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) platform=linux-x64 ;; \
      arm64) platform=linux-arm64 ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    cd /tmp; \
    asset="mise-v${MISE_VERSION}-${platform}"; \
    curl -fsSL -o "$asset" \
      "https://github.com/jdx/mise/releases/download/v${MISE_VERSION}/${asset}"; \
    curl -fsSL -o SHASUMS256.txt \
      "https://github.com/jdx/mise/releases/download/v${MISE_VERSION}/SHASUMS256.txt"; \
    grep -E "[[:space:]]\./${asset}\$" SHASUMS256.txt | sha256sum -c -; \
    install -m 0755 "$asset" /usr/local/bin/mise

# opencode: v2 publishes a standalone binary per platform as an npm tarball.
# The registry URL and the sha512 integrity are read from that version's own
# manifest, so the pin is verified rather than trusted.
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) platform=linux-x64 ;; \
      arm64) platform=linux-arm64 ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    meta=/tmp/opencode-manifest.json; \
    curl -fsSL -o "$meta" \
      "https://registry.npmjs.org/@opencode/cli-${platform}/${OPENCODE_VERSION}"; \
    url=$(sed -n 's/.*"tarball":"\([^"]*\)".*/\1/p' "$meta" | head -1); \
    integrity=$(sed -n 's/.*"integrity":"\([^"]*\)".*/\1/p' "$meta" | head -1); \
    [ -n "$url" ] && [ -n "$integrity" ]; \
    curl -fsSL -o /tmp/cli.tgz "$url"; \
    printf '%s' "${integrity#sha512-}" | base64 -d > /tmp/expected.sha512; \
    openssl dgst -sha512 -binary /tmp/cli.tgz | cmp -s - /tmp/expected.sha512; \
    mkdir -p /tmp/extract; \
    tar xzf /tmp/cli.tgz -C /tmp/extract; \
    install -m 0755 /tmp/extract/package/bin/opencode /usr/local/bin/opencode

FROM debian:13-slim

ARG TARGETARCH
# renovate: datasource=node depName=node
ARG NODE_VERSION=26.13.1
# renovate: datasource=github-releases depName=cli/cli
ARG GH_CLI_VERSION=2.105.0
# Not on download.docker.com's static channel with a Renovate datasource.
ARG DOCKER_VERSION=29.10.1
# renovate: datasource=github-releases depName=docker/compose
ARG COMPOSE_VERSION=5.8.1
# renovate: datasource=npm depName=@agentmemory/mcp
ARG AGENTMEMORY_VERSION=0.9.33

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ENV DEBIAN_FRONTEND=noninteractive

# Runtime dependencies of mise (curl, tar, xz, unzip, git) and the shell the
# agent uses, plus sqlite3 for inspecting the session database. libatomic and
# libgcc are needed by prebuilt toolchains (Node 24+), which mise installs at
# run time into /app. procps provides ps, which agents reach for constantly.
RUN apt-get update \
    && apt-get install --no-install-recommends -y \
         bash ca-certificates curl git gzip less libatomic1 libstdc++6 \
         openssl procps sqlite3 tar tini unzip xz-utils \
    && rm -rf /var/lib/apt/lists/*

COPY --from=builder /usr/local/bin/mise /usr/local/bin/mise
COPY --from=builder /usr/local/bin/opencode /usr/local/bin/opencode

# Node is part of the contract, not the convenience toolchain: the shared
# opencode config runs `agentmemory-mcp`, so it must resolve before any seed
# has run. npm installs globally under /usr/local, which is on PATH.
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) arch=x64 ;; \
      arm64) arch=arm64 ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    cd /tmp; \
    file="node-v${NODE_VERSION}-linux-${arch}.tar.xz"; \
    curl -fsSL -o "$file" "https://nodejs.org/dist/v${NODE_VERSION}/${file}"; \
    curl -fsSL -o SHASUMS256.txt "https://nodejs.org/dist/v${NODE_VERSION}/SHASUMS256.txt"; \
    grep -E "[[:space:]]${file}\$" SHASUMS256.txt | sha256sum -c -; \
    mkdir -p /usr/local/lib/nodejs; \
    tar -xJf "$file" -C /usr/local/lib/nodejs --strip-components=1; \
    ln -sf /usr/local/lib/nodejs/bin/node /usr/local/bin/node; \
    ln -sf /usr/local/lib/nodejs/bin/npm /usr/local/bin/npm; \
    ln -sf /usr/local/lib/nodejs/bin/npx /usr/local/bin/npx; \
    npm install -g --prefix /usr/local \
      --allow-scripts=onnxruntime-node,protobufjs \
      "@agentmemory/mcp@${AGENTMEMORY_VERSION}" \
      --no-audit --no-fund

# gh CLI. The real binary lives outside PATH and the wrapper below is what runs:
# it injects the rotating token from the mounted file, then execs the real one.
# The wrapper sits in its own directory, placed ahead of the mise shims on PATH,
# because mise can install its own gh and a shim would otherwise shadow this and
# leave gh unauthenticated.
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) arch=amd64 ;; \
      arm64) arch=arm64 ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    cd /tmp; \
    file="gh_${GH_CLI_VERSION}_linux_${arch}.tar.gz"; \
    curl -fsSL -o "$file" \
      "https://github.com/cli/cli/releases/download/v${GH_CLI_VERSION}/${file}"; \
    curl -fsSL -o checksums.txt \
      "https://github.com/cli/cli/releases/download/v${GH_CLI_VERSION}/gh_${GH_CLI_VERSION}_checksums.txt"; \
    grep -E "[[:space:]]${file}\$" checksums.txt | sha256sum -c -; \
    tar -xzf "$file"; \
    install -d /usr/local/libexec/opencode; \
    install -m 0755 "$(find . -path "*/bin/gh" -type f | head -1)" \
      /usr/local/libexec/opencode/gh-real

# The docker CLI and compose plugin, without a daemon. `docker compose config`
# validates a compose file without contacting one; anything that needs the
# engine fails, by design. See the README.
RUN set -eu; \
    case "${TARGETARCH:-amd64}" in \
      amd64) arch=x86_64 ;; \
      arm64) arch=aarch64 ;; \
      *) echo "unsupported architecture: ${TARGETARCH}" >&2; exit 1 ;; \
    esac; \
    cd /tmp; \
    file="docker-${DOCKER_VERSION}.tgz"; \
    curl -fsSL -o "$file" \
      "https://download.docker.com/linux/static/stable/${arch}/${file}"; \
    curl -fsSL -o "$file.sha256" \
      "https://download.docker.com/linux/static/stable/${arch}/${file}.sha256"; \
    sha256sum -c "$file.sha256"; \
    tar -xzf "$file"; \
    install -m 0755 docker/docker /usr/local/bin/docker; \
    install -d /usr/local/lib/docker/cli-plugins; \
    compose="docker-compose-linux-${arch}"; \
    curl -fsSL -o "$compose" \
      "https://github.com/docker/compose/releases/download/v${COMPOSE_VERSION}/${compose}"; \
    curl -fsSL -o "$compose.sha256" \
      "https://github.com/docker/compose/releases/download/v${COMPOSE_VERSION}/${compose}.sha256"; \
    sha256sum -c "$compose.sha256"; \
    install -m 0755 "$compose" /usr/local/lib/docker/cli-plugins/docker-compose

# What the agent needs to know about this container, and the toolchain the
# first start installs with mise.
COPY rules/container.md /usr/local/share/opencode/rules/container.md
COPY tools.txt /usr/local/share/opencode/tools.txt
COPY bin/seed.sh /usr/local/bin/mise-seed
COPY bin/gh /usr/local/libexec/opencode/bin/gh
COPY bin/git-credential-github /usr/local/libexec/opencode/git-credential-github
# System git config: credential helper and the SSH-to-HTTPS rewrite. Read-only
# at run time like the rest of the root filesystem.
COPY etc/gitconfig /etc/gitconfig

ARG USER_UID=1000
ARG USER_GID=1000

# -m: the UID exists in the image. It confers no privilege; the launcher drops
# all capabilities and the root filesystem stays read-only.
RUN groupadd --gid "${USER_GID}" opencode \
    && useradd --uid "${USER_UID}" --gid "${USER_GID}" --create-home \
         --home-dir /app --shell /bin/bash opencode \
    && chmod 0755 /usr/local/libexec/opencode/bin/gh /usr/local/bin/mise-seed \
         /usr/local/libexec/opencode/git-credential-github

# Everything mise writes is under /app, the only persistent writable path.
ENV HOME=/app \
    XDG_CONFIG_HOME=/app/.config \
    XDG_DATA_HOME=/app/.local/share \
    XDG_STATE_HOME=/app/.local/state \
    XDG_CACHE_HOME=/app/.cache \
    MISE_DATA_DIR=/app/.local/share/mise \
    MISE_CONFIG_DIR=/app/.config/mise \
    MISE_CACHE_DIR=/app/.cache/mise \
    MISE_STATE_DIR=/app/.local/state/mise \
    MISE_TMP_DIR=/app/.cache/mise/tmp \
    MISE_YES=1 \
    PATH=/usr/local/libexec/opencode/bin:/app/.local/share/mise/shims:/usr/local/bin:/usr/bin:/bin

COPY entrypoint.sh /usr/local/bin/entrypoint

USER ${USER_UID}:${USER_GID}
# No WORKDIR: the composition sets `working_dir` to the primary project mount,
# so the image does not presume a path.

# tini -g: the first-start seed runs in the background, so PID 1 must forward
# SIGTERM to the whole process group. Without it, `docker stop` sends SIGTERM to
# the server only, the seed keeps running as an orphan, and the container can
# take minutes to disappear.
ENTRYPOINT ["/usr/bin/tini", "-g", "--", "/usr/local/bin/entrypoint"]
