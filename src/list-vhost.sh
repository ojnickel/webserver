#!/usr/bin/env bash

SSL_KEY_DIR="$HOME/.local/certs/"
WEB_SERVER="nginx"
DISTRO=""

auto_detect_distro() {
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        case "$ID" in
            ubuntu) DISTRO="ubuntu" ;;
            gentoo) DISTRO="gentoo" ;;
            *) echo "Error: Unsupported distribution: $ID"; exit 1 ;;
        esac
    else
        echo "Error: Unable to detect distribution."
        exit 1
    fi
}

usage() {
    echo "Usage: $0 [-s <nginx|apache>] [-k <ssl_key_dir>]"
    echo "  -s  Web server (optional, default is nginx)"
    echo "  -k  SSL directory (optional, default is ~/.local/certs/)"
    exit 1
}

list_vhosts() {
    local avail_dir enabled_dir suffix=""

    if [[ "$WEB_SERVER" == "apache" ]]; then
        suffix=".conf"
        if [[ "$DISTRO" == "ubuntu" ]]; then
            avail_dir="/etc/apache2/sites-available"
            enabled_dir="/etc/apache2/sites-enabled"
        else
            avail_dir="/etc/apache2/vhosts.d"
            enabled_dir="$avail_dir"
        fi
    else
        if [[ "$DISTRO" == "ubuntu" ]]; then
            avail_dir="/etc/nginx/sites-available"
            enabled_dir="/etc/nginx/sites-enabled"
        else
            avail_dir="/etc/nginx/conf.d"
            enabled_dir="$avail_dir"
        fi
    fi

    if [[ ! -d "$avail_dir" ]]; then
        echo "Error: $avail_dir not found. Is $WEB_SERVER installed?"
        exit 1
    fi

    local domains
    domains=$(find "$avail_dir" -maxdepth 1 \( -name "*_http${suffix}" -o -name "*_https${suffix}" \) 2>/dev/null \
        | sed -e 's|.*/||' -e 's|\.conf$||' -e 's|_https\?$||' | sort -u)

    if [[ -z "$domains" ]]; then
        echo "No virtual hosts found in $avail_dir."
        exit 0
    fi

    printf "%-40s %-6s %-6s %-8s %s\n" "DOMAIN" "HTTP" "HTTPS" "ENABLED" "CERT"
    local domain http https enabled cert
    for domain in $domains; do
        http="-"; https="-"; enabled="-"; cert="-"
        [[ -f "$avail_dir/${domain}_http${suffix}" ]] && http="yes"
        [[ -f "$avail_dir/${domain}_https${suffix}" ]] && https="yes"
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

auto_detect_distro
list_vhosts
