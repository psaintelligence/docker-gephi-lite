#!/usr/bin/env sh

set -eu

CONF_PATH="/etc/nginx/conf.d/default.conf"

# Respect a read-only custom nginx config mounted by the user.
if [ -e "${CONF_PATH}" ] && [ ! -w "${CONF_PATH}" ]; then
  echo "25-base-path.sh: ${CONF_PATH} is not writable; keeping custom config." >&2
  exit 0
fi

raw_path="${BASE_PATH:-/}"

# Validate against allowed URL path characters and reject traversal segments.
case "${raw_path}" in
  *..*)
    echo "25-base-path.sh: invalid BASE_PATH '${raw_path}' (must not contain '..')." >&2
    exit 1
    ;;
  *[!A-Za-z0-9/_.-]*)
    echo "25-base-path.sh: invalid BASE_PATH '${raw_path}' (allowed: A-Z a-z 0-9 / _ . -)." >&2
    exit 1
    ;;
esac

# Collapse repeated slashes and strip leading/trailing slashes.
clean_path="$(printf '%s' "${raw_path}" | sed -e 's|//*|/|g' -e 's|^/||' -e 's|/$||')"

emit_github_proxy() {
  loc="$1"
  cat <<EOF
  location ${loc} {
    add_header Access-Control-Allow-Origin "*";
    add_header Access-Control-Allow-Methods "GET, POST, OPTIONS";
    add_header Access-Control-Allow-Headers "Origin, X-Requested-With, Content-Type, Accept, user-agent";
    if (\$request_method = OPTIONS) {
      return 204;
    }
    proxy_ssl_server_name on;
    proxy_pass https://github.com/login;
  }
EOF
}

{
  cat <<'EOF'
server {
  listen 8080 default_server;
  listen [::]:8080 default_server;

  server_tokens off;
  absolute_redirect off;
  port_in_redirect off;

  gzip on;
  gzip_vary on;
  gzip_min_length 1024;
  gzip_proxied any;
  gzip_comp_level 5;
  gzip_types
    text/plain
    text/css
    text/javascript
    application/javascript
    application/json
    image/svg+xml;

  server_name _;
  index index.html;
EOF

  if [ -z "${clean_path}" ]; then
    printf '\n  root /usr/share/nginx/html;\n\n'
    emit_github_proxy "/_github/login"
    cat <<'EOF'

  location / {
    try_files $uri $uri/ =404;
  }
}
EOF
  else
    printf '\n  location = /%s {\n    return 301 /%s/;\n  }\n\n' "${clean_path}" "${clean_path}"
    emit_github_proxy "/${clean_path}/_github/login"
    printf '\n'
    emit_github_proxy "/_github/login"
    cat <<EOF

  location /${clean_path}/ {
    alias /usr/share/nginx/html/;
    try_files \$uri \$uri/ =404;
  }

  location / {
    return 404;
  }
}
EOF
  fi
} > "${CONF_PATH}"
