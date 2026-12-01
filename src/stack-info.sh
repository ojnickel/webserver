#!/usr/bin/env bash

# Show which LAMP/LEMP stack components are installed and their versions.

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

find_bin() {
    local b
    for b in "$@"; do
        if command -v "$b" >/dev/null 2>&1; then
            command -v "$b"
            return 0
        fi
        if [[ -x "/usr/sbin/$b" ]]; then
            echo "/usr/sbin/$b"
            return 0
        fi
    done
    return 1
}

get_version() {
    local out
    out=$("$@" 2>&1)
    # MariaDB client prints its own "Ver 15.1" before the server "Distrib" version
    if [[ "$out" == *Distrib* ]]; then
        echo "$out" | sed 's/.*Distrib \([0-9.]*\).*/\1/'
    else
        echo "$out" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1
    fi
}

print_row() {
    printf "%-10s %-10s %-10s %s\n" "$1" "$2" "$3" "$4"
}

is_running() {
    local p
    for p in $1; do
        if pgrep -x "$p" >/dev/null 2>&1; then
            echo "yes"
            return
        fi
    done
    echo "no"
}

report() {
    local name="$1" version_flag="$2" procs="$3" bin running="-"
    shift 3
    if bin=$(find_bin "$@"); then
        [[ -n "$procs" ]] && running=$(is_running "$procs")
        print_row "$name" "yes" "$running" "$(get_version "$bin" "$version_flag")"
    else
        print_row "$name" "no" "-" "-"
    fi
}

if ( detect_distro ) &>/dev/null; then
    detect_distro
    init="sysv"
    has_systemd && init="systemd"
    [[ "$init" == "sysv" ]] && command -v rc-service &>/dev/null && init="openrc"
    echo "System: $DISTRO_ID ($DISTRO family), init: $init$(is_wsl && echo ', WSL')"
    echo ""
fi

print_row "COMPONENT" "INSTALLED" "RUNNING" "VERSION"
report "nginx"   "-v"        "nginx"            nginx
report "apache"  "-v"        "apache2 httpd"    apache2 httpd
report "mysql"   "--version" "mariadbd mysqld"  mariadb mysql
report "php"     "-v"        ""                 php

# PHP-FPM binaries are versioned on Debian/Ubuntu (php-fpm8.3), plain on Arch/Gentoo
fpm_bin=$(find_bin php-fpm)
if [[ -z "$fpm_bin" ]]; then
    fpm_bin=$(ls /usr/sbin/php-fpm* 2>/dev/null | head -1)
fi
if [[ -n "$fpm_bin" ]]; then
    print_row "php-fpm" "yes" "$(is_running 'php-fpm.*')" "$(get_version "$fpm_bin" "-v")"
else
    print_row "php-fpm" "no" "-" "-"
fi
