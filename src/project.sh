#!/usr/bin/env bash
# DDEV-like local projects: one docker compose per project behind a shared Traefik (nginx + PHP-FPM + MariaDB + Redis).
# Sites are served at https://<name>.localhost (no hosts entry or root needed).

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

PROXY_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/weser/proxy"
CONF=.weser

usage() {
    echo "Usage: weser project <init|up|down|rm|list> [options]"
    echo "  init [-t wp|php|static] [-n name]  Write $CONF/compose.yml in the current directory"
    echo "  up                                 Start proxy + project, print URL"
    echo "  down                               Stop project (keeps database)"
    echo "  rm [-y]                            Stop project and delete its database and cert"
    echo "  list                               Show running weser projects"
    echo "  status                             Exit 0 if this project's web container runs"
    echo "  wp <args>                          Run WP-CLI in this project (wp type, as your uid)"
    exit 1
}

need() { command -v "$1" >/dev/null || die "$1 is required"; }

load() { [[ -f $CONF/.env ]] || die "No $CONF/.env here; run: weser project init"; . "$CONF/.env"; }
dc() { docker compose -p "weser-$NAME" -f "$CONF/compose.yml" --env-file "$CONF/.env" "$@"; }

ensure_proxy() {
    mkdir -p "$PROXY_DIR/certs" "$PROXY_DIR/dynamic"
    docker network inspect weser-proxy >/dev/null 2>&1 || docker network create weser-proxy >/dev/null
    cat > "$PROXY_DIR/compose.yml" <<'YML'
services:
  traefik:
    image: traefik:v3
    restart: unless-stopped
    command:
      - --providers.docker=true
      - --providers.docker.exposedbydefault=false
      - --providers.docker.network=weser-proxy
      - --providers.file.directory=/dynamic
      - --providers.file.watch=true
      - --entrypoints.web.address=:80
      - --entrypoints.websecure.address=:443
      - --entrypoints.web.http.redirections.entrypoint.to=websecure
    ports: ["80:80", "443:443"]
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
      - ./dynamic:/dynamic:ro
      - ./certs:/certs:ro
    networks: [weser-proxy]
networks:
  weser-proxy:
    external: true
YML
    docker compose -p weser-proxy -f "$PROXY_DIR/compose.yml" up -d
}

cmd_init() {
    local type=wp name
    name="$(basename "$PWD" | tr 'A-Z_' 'a-z-')"
    while getopts "t:n:" o; do
        case $o in t) type=$OPTARG ;; n) name=$OPTARG ;; *) usage ;; esac
    done
    [[ $name =~ ^[a-z0-9][a-z0-9-]*$ ]] || die "Invalid name '$name' (use a-z, 0-9, -)"
    [[ $type =~ ^(wp|php|static)$ ]] || die "Unknown type '$type'"
    mkdir -p "$CONF"
    printf 'NAME=%s\nTYPE=%s\nHOST_UID=%s\nHOST_GID=%s\n' "$name" "$type" "$(id -u)" "$(id -g)" > "$CONF/.env"

    local root=/var/www/html
    [[ $type == static ]] && root=/usr/share/nginx/html

    {
        cat <<YML
services:
  web:
    image: nginx:alpine
    restart: unless-stopped
    volumes:
      - ..:$root
YML
        [[ $type != static ]] && echo '      - ./nginx.conf:/etc/nginx/conf.d/default.conf:ro'
        cat <<'YML'
    labels:
      - traefik.enable=true
      - traefik.docker.network=weser-proxy
      - traefik.http.routers.${NAME}.rule=Host(`${NAME}.localhost`)
      - traefik.http.routers.${NAME}.entrypoints=websecure
      - traefik.http.routers.${NAME}.tls=true
    networks: [default, weser-proxy]
YML
        if [[ $type != static ]]; then
            local image=php:fpm entry=docker-php-entrypoint
            [[ $type == wp ]] && image=wordpress:fpm entry=docker-entrypoint.sh
            # Give www-data the host uid/gid so FPM workers (not root) own and edit project files.
            cat <<YML
    depends_on: [php]
  php:
    image: $image
    restart: unless-stopped
    volumes:
      - ..:/var/www/html
    entrypoint: [sh, -c, 'sed -i "s/^www-data:x:33:33:/www-data:x:\$\$HOST_UID:\$\$HOST_GID:/" /etc/passwd; sed -i "s/^www-data:x:33:/www-data:x:\$\$HOST_GID:/" /etc/group; exec $entry "\$\$@"', --]
    command: [php-fpm]
    environment:
      HOST_UID: \${HOST_UID}
      HOST_GID: \${HOST_GID}
YML
            [[ $type == wp ]] && cat <<'YML'
      WORDPRESS_DB_HOST: db
      WORDPRESS_DB_USER: wp
      WORDPRESS_DB_PASSWORD: wp
      WORDPRESS_DB_NAME: wp
      WORDPRESS_CONFIG_EXTRA: "define('WP_REDIS_HOST', 'redis');"
YML
            cat <<'YML'
    depends_on: [db, redis]
  db:
    image: mariadb:11
    restart: unless-stopped
    environment:
      MARIADB_RANDOM_ROOT_PASSWORD: "1"
      MARIADB_DATABASE: wp
      MARIADB_USER: wp
      MARIADB_PASSWORD: wp
    volumes: [dbdata:/var/lib/mysql]
    healthcheck:
      test: [CMD, healthcheck.sh, --connect, --innodb_initialized]
      interval: 2s
      retries: 60
  redis:
    image: redis:alpine
    restart: unless-stopped
YML
            # WP-CLI for `weser project wp ...`; profile keeps it out of `up`.
            [[ $type == wp ]] && cat <<'YML'
  cli:
    image: wordpress:cli
    profiles: [cli]
    user: "${HOST_UID}:${HOST_GID}"
    volumes:
      - ..:/var/www/html
    environment:
      HOME: /tmp
      WORDPRESS_DB_HOST: db
      WORDPRESS_DB_USER: wp
      WORDPRESS_DB_PASSWORD: wp
      WORDPRESS_DB_NAME: wp
    depends_on:
      db: {condition: service_healthy}   # first start: MariaDB needs a few seconds to init
YML
            cat <<'YML'
volumes:
  dbdata:
YML
        fi
        printf 'networks:\n  weser-proxy:\n    external: true\n'
    } > "$CONF/compose.yml"

    # TLS ends at Traefik, so tell PHP the request was HTTPS (avoids WP redirect loops).
    [[ $type != static ]] && cat > "$CONF/nginx.conf" <<'NGX'
server {
    listen 80;
    root /var/www/html;
    index index.php index.html;
    client_max_body_size 64m;
    location / { try_files $uri $uri/ /index.php?$args; }
    location ~ \.php$ {
        try_files $uri =404;
        fastcgi_pass php:9000;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME $document_root$fastcgi_script_name;
        fastcgi_param HTTPS on;
    }
}
NGX
    info "Wrote $CONF/compose.yml ($type, name: $name). Add '$CONF/' to .gitignore."
}

cmd_up() {
    need docker; need mkcert; load
    docker info >/dev/null 2>&1 || die "Docker daemon is not reachable"
    local host="$NAME.localhost" c="$PROXY_DIR/certs"
    mkdir -p "$c" "$PROXY_DIR/dynamic"
    [[ -f $c/$host.pem ]] || mkcert -cert-file "$c/$host.pem" -key-file "$c/$host-key.pem" "$host" >/dev/null
    printf 'tls:\n  certificates:\n    - certFile: /certs/%s.pem\n      keyFile: /certs/%s-key.pem\n' "$host" "$host" \
        > "$PROXY_DIR/dynamic/$NAME.yml"
    ensure_proxy && dc up -d && info "https://$host"
}

cmd_down() { load; dc down; }

cmd_rm() {
    load
    if [[ ${1:-} != -y ]]; then
        read -r -p "Delete containers, database volume and cert for '$NAME'? [y/N] " a
        [[ $a =~ ^[Yy]$ ]] || exit 1
    fi
    dc down -v
    rm -f "$PROXY_DIR/dynamic/$NAME.yml" "$PROXY_DIR/certs/$NAME.localhost.pem" "$PROXY_DIR/certs/$NAME.localhost-key.pem"
}

cmd_status() { load; [[ -n $(dc ps -q --status running web 2>/dev/null) ]]; }

cmd_wp() { load; [[ $TYPE == wp ]] || die "wp only works for type wp"; dc --progress quiet --profile cli run --rm -T cli wp "$@"; }

cmd_list() {
    docker ps --filter label=com.docker.compose.project --format '{{.Label "com.docker.compose.project"}}\t{{.Names}}\t{{.Status}}' \
        | grep '^weser-' | grep -v '^weser-proxy' | column -t -s $'\t'
}

[[ $# -ge 1 ]] || usage
sub=$1; shift
case $sub in
    init) cmd_init "$@" ;;
    up) cmd_up ;;
    down) cmd_down ;;
    rm) cmd_rm "$@" ;;
    list) cmd_list ;;
    status) cmd_status ;;
    wp) cmd_wp "$@" ;;
    *) usage ;;
esac
