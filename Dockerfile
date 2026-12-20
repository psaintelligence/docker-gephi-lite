# syntax=docker/dockerfile:1

# https://hub.docker.com/r/alpine/git/tags
FROM docker.io/alpine/git:2.56.1@sha256:af4922c521d27bb75cb34e3c88c763134fec1d454a8e1f857a17558f5ea52fb1 AS clone

# https://github.com/gephi/gephi-lite/tags
# @gephi/gephi-lite@1.0.2 = 2025-12-01
# @gephi/gephi-lite@1.1.2 = 2026-11-18
ARG COMMIT_TAG="@gephi/gephi-lite@1.1.2"
ARG SOURCE_REPO="https://github.com/gephi/gephi-lite.git"

WORKDIR /clone

RUN set -eux && \
    SOURCE_COMMIT_ID="${COMMIT_TAG#*+}" && \
    SOURCE_TAG_BRANCH="${COMMIT_TAG%%+*}" && \
    if [ "${SOURCE_COMMIT_ID}" != "${COMMIT_TAG}" ] && [ -n "${SOURCE_COMMIT_ID}" ]; then \
        git clone --config advice.detachedHead=false --branch "${SOURCE_TAG_BRANCH}" "${SOURCE_REPO}" /clone && \
        git reset --hard "${SOURCE_COMMIT_ID}"; \
    else \
        git clone --config advice.detachedHead=false --depth 1 --branch "${SOURCE_TAG_BRANCH}" "${SOURCE_REPO}" /clone; \
    fi && \
    git log -n 1

# https://hub.docker.com/_/node/tags
FROM docker.io/library/node:26-alpine@sha256:5f34ae846dc28d3666d2929d94301a3cf79ca946c36f467525ee869dfb171e33 AS build

WORKDIR /gephi-lite
COPY --from=clone /clone/ /gephi-lite/
RUN npm install && \
    BASE_URL="./" VITE_GITHUB_PROXY="./_github" npm run build && \
    sed -i 's|"/web-app-manifest-|"./web-app-manifest-|g' /gephi-lite/packages/gephi-lite/build/site.webmanifest

# https://hub.docker.com/r/nginx/nginx-unprivileged/tags
# nginx-unprivileged runs the master process as non-root (uid 101) and listens on 8080.
FROM docker.io/nginx/nginx-unprivileged:1.31-alpine@sha256:49e1d0154e09907c0042c8ac6c48b760c3f1a36d0859bbe29be7738134d794b8 AS production

ENV BASE_PATH="/"

USER root

WORKDIR /usr/share/nginx/html
RUN apk upgrade --no-cache && \
    rm -rf /usr/share/nginx/html/* && \
    rm -f /etc/nginx/conf.d/default.conf

COPY --from=build /gephi-lite/packages/gephi-lite/build/ ./
COPY --chmod=0755 25-base-path.sh /docker-entrypoint.d/25-base-path.sh

USER 101
EXPOSE 8080

# Build metadata for OCI labels (placed late to preserve layer cache)
ARG COMMIT_REF="unknown"
ARG COMMIT_HASH="unknown"
ARG BUILD_DATE="unknown"

LABEL org.opencontainers.image.title="Docker Gephi Lite" \
      org.opencontainers.image.description="Unprivileged nginx container serving Gephi Lite graph visualization at / or any runtime BASE_PATH" \
      org.opencontainers.image.authors="Nicholas de Jong <ndejong@psaintelligence.com>" \
      org.opencontainers.image.vendor="PSA Intelligence" \
      org.opencontainers.image.source="https://github.com/psaintelligence/docker-gephi-lite" \
      org.opencontainers.image.url="https://github.com/psaintelligence/docker-gephi-lite" \
      org.opencontainers.image.documentation="https://github.com/psaintelligence/docker-gephi-lite#readme" \
      org.opencontainers.image.licenses="GPL-3.0" \
      org.opencontainers.image.version="${COMMIT_REF}" \
      org.opencontainers.image.revision="${COMMIT_HASH}" \
      org.opencontainers.image.created="${BUILD_DATE}"

HEALTHCHECK --interval=30s --timeout=5s --start-period=5s --retries=3 \
  CMD ["sh", "-c", "p=\"$(printf '%s' \"${BASE_PATH:-/}\" | sed -e 's|//*|/|g' -e 's|^/||' -e 's|/$||')\"; wget -q --spider \"http://127.0.0.1:8080/${p:+${p}/}\""]

CMD ["nginx", "-g", "daemon off;"]
