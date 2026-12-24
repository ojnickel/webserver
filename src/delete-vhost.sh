#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

SSL_KEY_DIR="$(default_cert_dir)"
WEB_SERVER="nginx"
ASSUME_YES=false

usage() {
    echo "Usage: sudo $0 -n <domain_name> [-s <nginx|apache>] [-k <ssl_key_dir>] [-y]"
    echo "  -n  Domain name (required)"
    echo "  -s  Web server (optional, default is nginx)"
    echo "  -k  SSL directory (optional, default is ~/.local/certs/)"
    echo "  -y  Do not ask for confirmation"
    exit 1
}

delete_vhost() {
    local http="$VHOST_AVAIL_DIR/${DOMAIN_NAME}_http$VHOST_SUFFIX"
    local https="$VHOST_AVAIL_DIR/${DOMAIN_NAME}_https$VHOST_SUFFIX"
    local cert_dir="$SSL_KEY_DIR$DOMAIN_NAME"
    local -a confs=("$http" "$https")
    [[ -n "$VHOST_OFF" ]] && confs+=("$http$VHOST_OFF" "$https$VHOST_OFF")

    echo "This will delete:"
    local f
    for f in "${confs[@]}" "$cert_dir"; do
        [[ -e "$f" ]] && echo "  $f"
    done
    echo "  hosts entry for: $DOMAIN_NAME"
    if [[ "$ASSUME_YES" != true ]]; then
        read -r -p "Continue? [y/N] " answer
        [[ "$answer" =~ ^[Yy]$ ]] || exit 1
    fi

    if [[ "$DISTRO" == "debian" ]]; then
        if [[ "$WEB_SERVER" == "apache" ]]; then
            a2dissite -q "$(basename "$http")" 2>/dev/null
            a2dissite -q "$(basename "$https")" 2>/dev/null
        else
            rm -f "$VHOST_ENABLED_DIR/$(basename "$http")" "$VHOST_ENABLED_DIR/$(basename "$https")"
        fi
    fi
    rm -f "${confs[@]}"

    if [[ "$WEB_SERVER" == "apache" ]]; then
        apache_reload
    else
        nginx_reload
    fi

    if [[ -d "$cert_dir" ]]; then
        rm -rf -- "$cert_dir"
        echo "Removed cert: $cert_dir"
    fi

    hosts_remove "$DOMAIN_NAME"

    echo "Virtual host $DOMAIN_NAME deleted."
}

while getopts "n:s:k:y" opt; do
    case "$opt" in
        n) DOMAIN_NAME=$OPTARG ;;
        s) WEB_SERVER=$OPTARG ;;
        k) SSL_KEY_DIR=$OPTARG ;;
        y) ASSUME_YES=true ;;
        *) usage ;;
    esac
done

[[ -n "${DOMAIN_NAME:-}" ]] || usage
require_root
# Validation matters here: the name is used in rm -rf and hosts file edits.
validate_domain "$DOMAIN_NAME"
validate_web_server "$WEB_SERVER"
SSL_KEY_DIR="${SSL_KEY_DIR%/}/"
validate_path "$SSL_KEY_DIR"

detect_distro
set_vhost_paths "$WEB_SERVER"
delete_vhost
