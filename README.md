# Docker Gephi Lite

[![Container Build & Publish](https://github.com/psaintelligence/docker-gephi-lite/actions/workflows/docker-publish.yml/badge.svg)](https://github.com/psaintelligence/docker-gephi-lite/actions/workflows/docker-publish.yml)
[![License: GPL-3.0](https://img.shields.io/badge/License-GPL--3.0-blue.svg)](https://github.com/psaintelligence/docker-gephi-lite/blob/main/LICENSE)

Maintained by **[PSA Intelligence](https://github.com/psaintelligence)**.

A Docker container that serves [**Gephi Lite**](https://github.com/gephi/gephi-lite) — the open-source graph exploration and visualization tool — as static assets rooted at **`/`** on port `8080` via unprivileged nginx.

## Features

Gephi Lite runs entirely in the browser — this container ships only the compiled static build with unprivileged nginx (`uid 101`). There is no server-side processing, persistence layer, or graph compute endpoint.

- **Root-served (`/`)** — sits cleanly behind any reverse proxy without path rewriting.
- **Unprivileged static hosting** — runs as non-root `nginx/nginx-unprivileged` (uid `101`) listening on port `8080`.
- **Pinned upstream releases & base digests** — multi-stage build pinned to an explicit `gephi/gephi-lite` release tag and immutable base image digests.

> **Upgrade note (port `80` -> `8080`):** This image runs as non-root (`uid 101`) and listens on container port **`8080`** instead of `80`. Update port mappings from `-p 8080:80` to `-p 8080:8080` and reverse-proxy upstreams to `:8080`.

## Quick Start

**GitHub Container Registry (Primary):** `ghcr.io/psaintelligence/gephi-lite:latest`
**Docker Hub (Secondary Mirror):** `psaintelligence/gephi-lite:latest`

| Registry | Package Page | Pull Command |
| --- | --- | --- |
| **GitHub Container Registry (Primary)** | https://github.com/psaintelligence/docker-gephi-lite/pkgs/container/gephi-lite | `docker pull ghcr.io/psaintelligence/gephi-lite:latest` |
| **Docker Hub (Secondary)** | https://hub.docker.com/r/psaintelligence/gephi-lite | `docker pull psaintelligence/gephi-lite:latest` |

```bash
# Run on http://localhost:8080/
docker run -d \
  --name gephi-lite \
  -p 8080:8080 \
  --restart unless-stopped \
  ghcr.io/psaintelligence/gephi-lite:latest
```

Open <http://localhost:8080/> in your browser.

### Docker Compose

```yaml
services:
  gephi-lite:
    image: ghcr.io/psaintelligence/gephi-lite:latest
    ports:
      - "8080:8080"
    restart: unless-stopped
```

```bash
docker compose up -d
```

### Serving Behind a Reverse Proxy

```nginx
location / {
    proxy_pass http://gephi-lite:8080/;
    proxy_set_header Host              $host;
    proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;
}
```

## Configuration

| Setting | Default | Description |
| --- | --- | --- |
| Port | `8080` | HTTP listener served by `nginx/nginx-unprivileged` |
| Runtime User | `101` (`nginx`) | Non-root user; no elevated Linux capabilities required |
| Nginx Config | `/etc/nginx/conf.d/default.conf` | Mount a custom config file to override routing or headers |

### Related Image — `gephi-lite-path`

Need to serve Gephi Lite under **`/gephi-lite/`** alongside other web apps on the same host? Use [`psaintelligence/docker-gephi-lite-path`](https://github.com/psaintelligence/docker-gephi-lite-path) (`ghcr.io/psaintelligence/gephi-lite-path:latest`).

## Security & Verification

All `v*` release images are scanned with Trivy, signed with keyless Sigstore Cosign (GitHub Actions OIDC), and published with GitHub Artifact Attestations (SLSA provenance and CycloneDX SBOM) on GHCR.

```bash
# Verify GitHub SLSA build provenance (GHCR)
gh attestation verify oci://ghcr.io/psaintelligence/gephi-lite:latest \
  --owner psaintelligence

# Verify GitHub CycloneDX SBOM attestation (GHCR)
gh attestation verify oci://ghcr.io/psaintelligence/gephi-lite:latest \
  --owner psaintelligence \
  --predicate-type https://cyclonedx.org/bom

# Verify Sigstore Cosign keyless signature (GHCR or Docker Hub)
cosign verify ghcr.io/psaintelligence/gephi-lite:latest \
  --certificate-oidc-issuer https://token.actions.githubusercontent.com \
  --certificate-identity-regexp '^https://github\.com/psaintelligence/github-workflows-public/\.github/workflows/container-publish\.yml@'
```

## Building from Source & Local Testing

| Build `ARG` | Default | Description |
| --- | --- | --- |
| `COMMIT_TAG` | `@gephi/gephi-lite@1.1.2` | Upstream `gephi/gephi-lite` tag (optionally `<tag>+<commit>`) |
| `SOURCE_REPO` | `https://github.com/gephi/gephi-lite.git` | Upstream Git repository URL |
| `COMMIT_REF` | `unknown` | OCI `org.opencontainers.image.version` label |
| `COMMIT_HASH` | `unknown` | OCI `org.opencontainers.image.revision` label |
| `BUILD_DATE` | `unknown` | OCI `org.opencontainers.image.created` label |

```bash
docker build -t ghcr.io/psaintelligence/gephi-lite:local .

# Build against a different upstream tag
docker build --build-arg COMMIT_TAG='@gephi/gephi-lite@1.0.2' -t gephi-lite:1.0.2 .

# Run container smoke tests
./tests/run.sh
```

## Credits & License

- **Upstream project** — [`gephi/gephi-lite`](https://github.com/gephi/gephi-lite)
- **License** — GNU General Public License v3.0 — see [LICENSE](LICENSE).
