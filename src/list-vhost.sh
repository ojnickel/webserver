#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

SSL_KEY_DIR="$(default_cert_dir)"
WEB_SERVER="nginx"

usage() {
    echo "Usage: $0 [-s <nginx|apache>] [-k <ssl_key_dir>]"
    echo "  -s  Web server (optional, default is nginx)"
    echo "  -k  SSL directory (optional, default is ~/.local/certs/)"
    exit 1
}

list_vhosts() {
    local avail_dir="$VHOST_AVAIL_DIR" enabled_dir="$VHOST_ENABLED_DIR" suffix="$VHOST_SUFFIX"

    [[ -d "$avail_dir" ]] || die "$avail_dir not found. Is $WEB_SERVER installed?"

    local domains
    domains=$(find "$avail_dir" -maxdepth 1 \( -name "*_http${suffix}" -o -name "*_https${suffix}" \
        -o -name "*_http${suffix}${VHOST_OFF}" -o -name "*_https${suffix}${VHOST_OFF}" \) 2>/dev/null \
        | sed -e 's|.*/||' -e 's|\.disabled$||' -e 's|\.conf$||' -e 's|_https\?$||' | sort -u)

    if [[ -z "$domains" ]]; then
        echo "No virtual hosts found in $avail_dir."
        exit 0
    fi

    printf "%-40s %-6s %-6s %-8s %s\n" "DOMAIN" "HTTP" "HTTPS" "ENABLED" "CERT"
    local domain http https enabled cert
    for domain in $domains; do
        http="-"; https="-"; enabled="-"; cert="-"
        [[ -f "$avail_dir/${domain}_http${suffix}" || -f "$avail_dir/${domain}_http${suffix}${VHOST_OFF}" ]] && http="yes"
        [[ -f "$avail_dir/${domain}_https${suffix}" || -f "$avail_dir/${domain}_https${suffix}${VHOST_OFF}" ]] && https="yes"
        [[ -e "$enabled_dir/${domain}_http${suffix}" || -e "$enabled_dir/${domain}_https${suffix}" ]] && enabled="yes"
        [[ -d "${SSL_KEY_DIR}${domain}" ]] && cert="yes"
        printf "%-40s %-6s %-6s %-8s %s\n" "$domain" "$http" "$https" "$enabled" "$cert"
    done
}

while getopts "s:k:" opt; do
    case "$opt" in
        s) WEB_SERVER=$OPTARG ;;
        k) SSL_KEY_DIR=$OPTARG ;;
        *) usage ;;
    esac
done

validate_web_server "$WEB_SERVER"
SSL_KEY_DIR="${SSL_KEY_DIR%/}/"
detect_distro
set_vhost_paths "$WEB_SERVER"
list_vhosts
