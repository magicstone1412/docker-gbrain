FROM oven/bun:1.4.4 AS builder
WORKDIR /app

ARG GBRAIN_TAG=latest

RUN apt-get update && apt-get install -y curl git openssh-client gawk coreutils && rm -rf /var/lib/apt/lists/*

RUN set -eu; \
    if [ "${GBRAIN_TAG}" = "latest" ]; then \
        git ls-remote --tags --refs https://github.com/garrytan/gbrain.git 'refs/tags/v*' \
            | awk '{ sub("refs/tags/", "", $2); print $2 }' \
            | sort -V \
            > /tmp/gbrain-tags; \
        RESOLVED_GBRAIN_TAG="$(tail -n 1 /tmp/gbrain-tags)"; \
    else \
        RESOLVED_GBRAIN_TAG="${GBRAIN_TAG}"; \
    fi; \
    if [ -z "${RESOLVED_GBRAIN_TAG}" ]; then \
        echo "Unable to resolve a gbrain version tag from GBRAIN_TAG=${GBRAIN_TAG}" >&2; \
        exit 1; \
    fi; \
    RESOLVED_GBRAIN_COMMIT="$(git ls-remote https://github.com/garrytan/gbrain.git "refs/tags/${RESOLVED_GBRAIN_TAG}^{}" | awk 'NR == 1 { print $1 }')"; \
    if [ -z "${RESOLVED_GBRAIN_COMMIT}" ]; then \
        RESOLVED_GBRAIN_COMMIT="$(git ls-remote https://github.com/garrytan/gbrain.git "refs/tags/${RESOLVED_GBRAIN_TAG}" | awk 'NR == 1 { print $1 }')"; \
    fi; \
    curl --fail --location --silent --show-error "https://github.com/garrytan/gbrain/archive/refs/tags/${RESOLVED_GBRAIN_TAG}.tar.gz" \
        | tar -xz --strip-components=1 -C /app; \
    printf 'tag=%s\ncommit=%s\n' "$RESOLVED_GBRAIN_TAG" "$RESOLVED_GBRAIN_COMMIT" > /app/.gbrain-build-info; \
    echo "Building gbrain source from tag ${RESOLVED_GBRAIN_TAG} (${RESOLVED_GBRAIN_COMMIT})"

RUN bun install --frozen-lockfile --registry https://registry.npmjs.org
RUN bun run build

FROM oven/bun:1.4.4
WORKDIR /app

ARG GBRAIN_TAG=latest
LABEL org.opencontainers.image.source="https://github.com/garrytan/gbrain" \
      org.gbrain.requested-tag="${GBRAIN_TAG}"

ARG S6_OVERLAY_VERSION=3.2.1.0
ARG TARGETARCH

RUN apt-get update && apt-get install -y git openssh-client netcat-openbsd postgresql-client jq util-linux procps xz-utils wget && rm -rf /var/lib/apt/lists/*
RUN set -eu; \
    arch="${TARGETARCH:-$(dpkg --print-architecture)}"; \
    case "$arch" in amd64) s6_arch=x86_64; s6_sha=8bcbc2cada58426f976b159dcc4e06cbb1454d5f39252b3bb0c778ccf71c9435 ;; arm64) s6_arch=aarch64; s6_sha=c8fd6b1f0380d399422fc986a1e6799f6a287e2cfa24813ad0b6a4fb4fa755cc ;; *) echo "unsupported architecture: $arch" >&2; exit 1 ;; esac; \
    noarch_sha=42e038a9a00fc0fef70bf0bc42f625a9c14f8ecdfe77d4ad93281edf717e10c5; \
    base="https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}"; \
    wget -qO /tmp/s6-overlay-noarch.tar.xz "$base/s6-overlay-noarch.tar.xz"; \
    wget -qO "/tmp/s6-overlay-${s6_arch}.tar.xz" "$base/s6-overlay-${s6_arch}.tar.xz"; \
    printf '%s  %s\n' "$noarch_sha" s6-overlay-noarch.tar.xz > /tmp/s6.sha256; \
    printf '%s  %s\n' "$s6_sha" "s6-overlay-${s6_arch}.tar.xz" >> /tmp/s6.sha256; \
    (cd /tmp && sha256sum -c s6.sha256); \
    tar -C / -Jxpf /tmp/s6-overlay-noarch.tar.xz; \
    tar -C / -Jxpf "/tmp/s6-overlay-${s6_arch}.tar.xz"; \
    rm -f /tmp/s6-*

COPY --from=builder /app /app
# No USER instruction: s6 starts as root and its init scripts apply PUID/PGID.
# oven/bun already ships uid 1000 (user "bun"); only create one if it is absent.
# GBRAIN_HOME is a neutral, persistent home shared by every mode (config in
# $GBRAIN_HOME/.gbrain, ssh keys in $GBRAIN_HOME/.ssh). It is pre-owned by uid
# 1000 for the default PUID/PGID service processes.
ENV GBRAIN_HOME=/home/gbrain
# The root-owned, runtime SSH configuration is written by 35-ssh.
RUN mkdir -p /etc/ssh/ssh_config.d
RUN ln -s /app/bin/gbrain /usr/local/bin/gbrain \
    && chmod -R a+rX /app \
    && (getent passwd 1000 >/dev/null || useradd -u 1000 -U -M -d /home/gbrain -s /bin/sh gbrain) \
    && mkdir -p /data/brain /home/gbrain/.gbrain \
    && chown 1000:1000 /data /data/brain /home/gbrain /home/gbrain/.gbrain

COPY entrypoint.sh /entrypoint.legacy.sh
COPY rootfs/ /
RUN find /etc/cont-init.d /etc/services.d /etc/gbrain -type f -exec sed -i 's/\r$//' {} + \
    && find /etc/cont-init.d /etc/services.d -type f -exec chmod +x {} + \
    && sed -i 's/\r$//' /entrypoint.legacy.sh \
    && chmod +x /entrypoint.legacy.sh

VOLUME ["/data/brain"]
EXPOSE 7333

ENV S6_BEHAVIOUR_IF_STAGE2_FAILS=2 \
    S6_CMD_WAIT_FOR_SERVICES_MAXTIME=0 \
    S6_SERVICES_GRACETIME=30000 \
    S6_KILL_GRACETIME=20000

ENTRYPOINT ["/init"]
