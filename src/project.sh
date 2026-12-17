#!/usr/bin/env bash
# DDEV-like local projects: one docker compose per project behind a shared Traefik.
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
    echo "  rm                                 Stop project and delete its database and cert"
    echo "  list                               Show running weser projects"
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

    local image="php:apache" entry=docker-php-entrypoint extra="" db=""
    case $type in
        wp)     image="wordpress:apache"; entry=docker-entrypoint.sh ;;
        static) image="nginx:alpine" ;;
    esac
    # Give www-data the host uid/gid so Apache workers (not root) own and edit project files.
    # APACHE_RUN_USER="#uid" does not work: Apache needs a passwd entry and silently stays root.
    local runas='      HOST_UID: ${HOST_UID}
      HOST_GID: ${HOST_GID}'
    local remap="    entrypoint: [sh, -c, 'sed -i \"s/^www-data:x:33:33:/www-data:x:\$\$HOST_UID:\$\$HOST_GID:/\" /etc/passwd; sed -i \"s/^www-data:x:33:/www-data:x:\$\$HOST_GID:/\" /etc/group; exec $entry \"\$\$@\"', --]
    command: [apache2-foreground]"
    case $type in
        wp)  extra="$remap
    environment:
$runas"'
      WORDPRESS_DB_HOST: db
      WORDPRESS_DB_USER: wp
      WORDPRESS_DB_PASSWORD: wp
      WORDPRESS_DB_NAME: wp
    depends_on: [db]'
             db=1 ;;
        php) extra="$remap
    environment:
$runas
    depends_on: [db]"; db=1 ;;
    esac
    local root=/var/www/html
    [[ $type == static ]] && root=/usr/share/nginx/html

    {
        cat <<YML
services:
  web:
    image: $image
    restart: unless-stopped
    volumes:
      - ..:$root
$extra
    labels:
      - traefik.enable=true
      - traefik.docker.network=weser-proxy
      - traefik.http.routers.\${NAME}.rule=Host(\`\${NAME}.localhost\`)
      - traefik.http.routers.\${NAME}.entrypoints=websecure
      - traefik.http.routers.\${NAME}.tls=true
    networks: [default, weser-proxy]
YML
        if [[ $db ]]; then
            cat <<'YML'
  db:
    image: mariadb:11
    restart: unless-stopped
    environment:
      MARIADB_RANDOM_ROOT_PASSWORD: "1"
      MARIADB_DATABASE: wp
      MARIADB_USER: wp
      MARIADB_PASSWORD: wp
    volumes: [dbdata:/var/lib/mysql]
volumes:
  dbdata:
YML
        fi
        printf 'networks:\n  weser-proxy:\n    external: true\n'
    } > "$CONF/compose.yml"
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
    read -r -p "Delete containers, database volume and cert for '$NAME'? [y/N] " a
    [[ $a =~ ^[Yy]$ ]] || exit 1
    dc down -v
    rm -f "$PROXY_DIR/dynamic/$NAME.yml" "$PROXY_DIR/certs/$NAME.localhost.pem" "$PROXY_DIR/certs/$NAME.localhost-key.pem"
}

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
    rm) cmd_rm ;;
    list) cmd_list ;;
    *) usage ;;
esac
