#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

if [[ -n "${TEST_IMAGE:-}" ]]; then
  IMAGE="${TEST_IMAGE}"
  BUILD=false
else
  IMAGE="${IMAGE:-gephi-lite:test}"
  BUILD=true
fi

for arg in "$@"; do
  case "${arg}" in
    --no-build)
      BUILD=false
      ;;
    -h|--help)
      printf 'Usage: %s [--no-build]\n' "$0"
      printf '  TEST_IMAGE=<tag>  Pre-built Docker image tag to test (implies --no-build)\n'
      printf '  IMAGE=<tag>       Docker image tag to build/test (default: gephi-lite:test)\n'
      exit 0
      ;;
    *)
      printf 'Unknown argument: %s\n' "${arg}" >&2
      exit 2
      ;;
  esac
done

PASSED=0
FAILED=0
CIDS=()

cleanup() {
  local cid
  for cid in "${CIDS[@]}"; do
    docker rm -f "${cid}" >/dev/null 2>&1 || true
  done
}
trap cleanup EXIT

pass() {
  PASSED=$((PASSED + 1))
  printf '  PASS: %s\n' "$1"
}

fail() {
  FAILED=$((FAILED + 1))
  printf '  FAIL: %s\n' "$1" >&2
  if [[ -n "${2:-}" ]]; then
    printf '        %s\n' "$2" >&2
  fi
}

assert_eq() {
  local name="$1" actual="$2" expected="$3"
  if [[ "${actual}" == "${expected}" ]]; then
    pass "${name}"
  else
    fail "${name}" "expected=$(printf '%q' "${expected}") actual=$(printf '%q' "${actual}")"
  fi
}

assert_contains() {
  local name="$1" haystack="$2" needle="$3"
  if [[ "${haystack}" == *"${needle}"* ]]; then
    pass "${name}"
  else
    fail "${name}" "expected output to contain $(printf '%q' "${needle}")"
  fi
}

wait_for_http() {
  local url="$1"
  local _
  for _ in $(seq 1 20); do
    if curl -s -o /dev/null --max-time 2 "${url}" 2>/dev/null; then
      return 0
    fi
    sleep 0.25
  done
  return 1
}

if [[ "${BUILD}" == "true" ]]; then
  printf 'Building test image %s...\n' "${IMAGE}"
  commit_hash="$(git -C "${REPO_ROOT}" rev-parse --short HEAD 2>/dev/null || echo 'unknown')"
  build_date="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  docker build \
    --build-arg COMMIT_REF=test \
    --build-arg COMMIT_HASH="${commit_hash}" \
    --build-arg BUILD_DATE="${build_date}" \
    -t "${IMAGE}" \
    "${REPO_ROOT}"
fi

printf 'Running container tests against %s...\n' "${IMAGE}"

# 1. OCI labels
assert_eq "OCI label title" \
  "$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.title"}}' "${IMAGE}")" \
  "Docker Gephi Lite"
assert_eq "OCI label vendor" \
  "$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.vendor"}}' "${IMAGE}")" \
  "PSA Intelligence"
assert_eq "OCI label licenses" \
  "$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.licenses"}}' "${IMAGE}")" \
  "GPL-3.0"
assert_eq "OCI label source" \
  "$(docker inspect --format '{{index .Config.Labels "org.opencontainers.image.source"}}' "${IMAGE}")" \
  "https://github.com/psaintelligence/docker-gephi-lite"

# 2. Non-root runtime user
uid="$(docker run --rm --entrypoint id "${IMAGE}" -u)"
assert_eq "container runs as non-root uid 101" "${uid}" "101"

# 3. Root mode (default BASE_PATH=/)
root_cid="$(docker run -d -p 127.0.0.1:0:8080 "${IMAGE}")"
CIDS+=("${root_cid}")
root_port="$(docker port "${root_cid}" 8080/tcp | head -n1 | awk -F: '{print $NF}')"

wait_for_http "http://127.0.0.1:${root_port}/" || true
root_status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${root_port}/")"
root_body="$(curl -fsS --max-time 2 "http://127.0.0.1:${root_port}/" 2>/dev/null || true)"
assert_eq "root mode: GET / returns 200" "${root_status}" "200"
assert_contains "root mode: GET / serves HTML" "${root_body,,}" "<html"
assert_contains "root mode: index.html uses relative ./assets/index- path" "${root_body}" "./assets/index-"

root_js="$(printf '%s' "${root_body}" | grep -oE 'assets/index-[A-Za-z0-9_-]+\.js' | head -n1 || true)"
if [[ -n "${root_js}" ]]; then
  js_status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${root_port}/${root_js}")"
  assert_eq "root mode: GET /${root_js} returns 200" "${js_status}" "200"
else
  fail "root mode: extract JS bundle path from index.html" "no assets/index-*.js found"
fi

root_manifest_status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${root_port}/site.webmanifest")"
root_manifest="$(curl -fsS --max-time 2 "http://127.0.0.1:${root_port}/site.webmanifest" 2>/dev/null || true)"
assert_eq "root mode: GET /site.webmanifest returns 200" "${root_manifest_status}" "200"
assert_contains "root mode: site.webmanifest uses relative icon path" "${root_manifest}" "./web-app-manifest-192x192.png"

docker rm -f "${root_cid}" >/dev/null 2>&1 || true

# 4. Subpath mode (BASE_PATH=/gephi-lite)
sub_cid="$(docker run -d -e BASE_PATH=/gephi-lite -p 127.0.0.1:0:8080 "${IMAGE}")"
CIDS+=("${sub_cid}")
sub_port="$(docker port "${sub_cid}" 8080/tcp | head -n1 | awk -F: '{print $NF}')"

wait_for_http "http://127.0.0.1:${sub_port}/gephi-lite/" || true

redir_headers="$(curl -s -D - -o /dev/null --max-time 2 "http://127.0.0.1:${sub_port}/gephi-lite" | tr -d '\r')"
redir_status="$(printf '%s\n' "${redir_headers}" | awk 'NR==1 {print $2}')"
redir_loc="$(printf '%s\n' "${redir_headers}" | awk 'tolower($1)=="location:" {print $2}')"
assert_eq "subpath mode: GET /gephi-lite returns 301" "${redir_status}" "301"
assert_eq "subpath mode: Location header is relative /gephi-lite/" "${redir_loc}" "/gephi-lite/"

sub_status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${sub_port}/gephi-lite/")"
sub_body="$(curl -fsS --max-time 2 "http://127.0.0.1:${sub_port}/gephi-lite/" 2>/dev/null || true)"
assert_eq "subpath mode: GET /gephi-lite/ returns 200" "${sub_status}" "200"
assert_contains "subpath mode: GET /gephi-lite/ serves HTML" "${sub_body,,}" "<html"

sub_js="$(printf '%s' "${sub_body}" | grep -oE 'assets/index-[A-Za-z0-9_-]+\.js' | head -n1 || true)"
if [[ -n "${sub_js}" ]]; then
  sub_js_status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${sub_port}/gephi-lite/${sub_js}")"
  assert_eq "subpath mode: GET /gephi-lite/${sub_js} returns 200" "${sub_js_status}" "200"
else
  fail "subpath mode: extract JS bundle path from index.html" "no assets/index-*.js found"
fi

sub_manifest_status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${sub_port}/gephi-lite/site.webmanifest")"
sub_manifest="$(curl -fsS --max-time 2 "http://127.0.0.1:${sub_port}/gephi-lite/site.webmanifest" 2>/dev/null || true)"
assert_eq "subpath mode: GET /gephi-lite/site.webmanifest returns 200" "${sub_manifest_status}" "200"
assert_contains "subpath mode: site.webmanifest uses relative icon path" "${sub_manifest}" "./web-app-manifest-192x192.png"

sub_root_status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${sub_port}/")"
assert_eq "subpath mode: GET / returns 404" "${sub_root_status}" "404"

docker rm -f "${sub_cid}" >/dev/null 2>&1 || true

# 5. HEALTHCHECK metadata is present
hc="$(docker inspect --format '{{if .Config.Healthcheck}}{{.Config.Healthcheck.Test}}{{else}}none{{end}}' "${IMAGE}")"
if [[ "${hc}" != "none" ]]; then
  pass "HEALTHCHECK is configured"
else
  fail "HEALTHCHECK is configured" "expected Healthcheck to be set"
fi

# 6. Generated nginx config includes proxy_ssl_server_name and gzip; JS bundle is gzipped
nested_cid="$(docker run -d -e BASE_PATH=/tools/graph -p 127.0.0.1:0:8080 "${IMAGE}")"
CIDS+=("${nested_cid}")
nested_port="$(docker port "${nested_cid}" 8080/tcp | head -n1 | awk -F: '{print $NF}')"

wait_for_http "http://127.0.0.1:${nested_port}/tools/graph/" || true
gen_conf="$(docker exec "${nested_cid}" cat /etc/nginx/conf.d/default.conf)"
assert_contains "generated nginx config enables proxy_ssl_server_name" "${gen_conf}" "proxy_ssl_server_name on;"
assert_contains "generated nginx config enables gzip" "${gen_conf}" "gzip on;"

nested_redir_headers="$(curl -s -D - -o /dev/null --max-time 2 "http://127.0.0.1:${nested_port}/tools/graph" | tr -d '\r')"
nested_redir_status="$(printf '%s\n' "${nested_redir_headers}" | awk 'NR==1 {print $2}')"
nested_redir_loc="$(printf '%s\n' "${nested_redir_headers}" | awk 'tolower($1)=="location:" {print $2}')"
assert_eq "nested path: GET /tools/graph returns 301" "${nested_redir_status}" "301"
assert_eq "nested path: Location header is /tools/graph/" "${nested_redir_loc}" "/tools/graph/"

nested_status="$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:${nested_port}/tools/graph/")"
nested_body="$(curl -fsS --max-time 2 "http://127.0.0.1:${nested_port}/tools/graph/" 2>/dev/null || true)"
assert_eq "nested path: GET /tools/graph/ returns 200" "${nested_status}" "200"

nested_js="$(printf '%s' "${nested_body}" | grep -oE 'assets/index-[A-Za-z0-9_-]+\.js' | head -n1 || true)"
if [[ -n "${nested_js}" ]]; then
  enc_hdr="$(curl -fsSI -H 'Accept-Encoding: gzip' --max-time 2 "http://127.0.0.1:${nested_port}/tools/graph/${nested_js}" | tr -d '\r' | awk 'tolower($1)=="content-encoding:" {print tolower($2)}')"
  assert_eq "nested path: JS bundle served with gzip encoding" "${enc_hdr}" "gzip"
else
  fail "nested path: extract JS bundle path" "no assets/index-*.js found"
fi
docker rm -f "${nested_cid}" >/dev/null 2>&1 || true

# 7. Invalid BASE_PATH values are rejected
for bad_path in "../evil" "foo;bar"; do
  set +e
  docker run --rm -e "BASE_PATH=${bad_path}" --entrypoint /docker-entrypoint.d/25-base-path.sh "${IMAGE}" >/dev/null 2>&1
  bad_rc=$?
  set -e
  assert_eq "invalid BASE_PATH '${bad_path}' exits 1" "${bad_rc}" "1"
done

# 8. Read-only custom /etc/nginx/conf.d/default.conf is preserved untouched
custom_conf="$(mktemp)"
printf '# custom-ro-config\nserver { listen 8080; }\n' > "${custom_conf}"
chmod 644 "${custom_conf}"
ro_out="$(docker run --rm -e BASE_PATH=/gephi-lite -v "${custom_conf}:/etc/nginx/conf.d/default.conf:ro" --entrypoint sh "${IMAGE}" -c '/docker-entrypoint.d/25-base-path.sh >/dev/null 2>&1 && cat /etc/nginx/conf.d/default.conf')"
rm -f "${custom_conf}"
assert_contains "read-only custom nginx config is preserved" "${ro_out}" "# custom-ro-config"

printf '\nContainer tests: %d passed, %d failed\n' "${PASSED}" "${FAILED}"
[[ "${FAILED}" -eq 0 ]]
