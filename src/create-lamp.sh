#!/usr/bin/env bash
# Install Linux + Apache + MariaDB + PHP (mod_php) on Ubuntu/Debian, Arch or Gentoo.

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/install.sh
. "$SCRIPT_DIR/lib/install.sh"

[[ "${1:-}" =~ ^(-h|--help)$ ]] && { echo "Usage: sudo $0   (auto-detects Ubuntu/Debian, Arch, Gentoo)"; exit 0; }
require_root
detect_distro
info "Detected $DISTRO_ID ($DISTRO family)$(is_wsl && echo ', running under WSL')"

install_debian() {
    debian_prepare_php

    info "Installing Apache, MariaDB, PHP $PHP_VERSION and phpMyAdmin..."
    mapfile -t php_pkgs < <(debian_php_packages)
    apt-get install -y apache2 mariadb-server "libapache2-mod-php${PHP_VERSION}" "${php_pkgs[@]}" phpmyadmin \
        || die "package installation failed."

    info "Enabling PHP $PHP_VERSION for Apache..."
    local mod
    for mod in /etc/apache2/mods-enabled/php*.load; do
        [[ -e "$mod" ]] || continue
        mod=$(basename "$mod" .load)
        [[ "$mod" == "php${PHP_VERSION}" ]] || a2dismod -q "$mod"
    done
    a2enmod -q "php${PHP_VERSION}"

    svc_enable mariadb
    svc_enable apache2
    SERVICE_NAME=apache2 apache_reload
    update-alternatives --set php "/usr/bin/php${PHP_VERSION}" 2>/dev/null || true
}

install_arch() {
    arch_install apache mariadb php php-apache php-intl
    arch_enable_php_extensions

    local conf=/etc/httpd/conf/httpd.conf
    info "Configuring Apache for mod_php (prefork MPM)..."
    # mod_php is not thread safe: switch from the event MPM to prefork.
    sed -i -E 's/^(LoadModule mpm_event_module .*)/#\1/; s/^#(LoadModule mpm_prefork_module .*)/\1/' "$conf"
    grep -q '^LoadModule php_module' "$conf" || cat >> "$conf" <<'EOF'

# Added by weser: PHP
LoadModule php_module modules/libphp.so
AddHandler php-script .php
Include conf/extra/php_module.conf
EOF

    SERVICE_NAME=httpd
    apache_ensure_vhost_include
    arch_init_mariadb
    svc_enable httpd
    apache_reload
}

install_gentoo() {
    info "Syncing Portage tree..."
    emerge --sync

    gentoo_detect_php
    gentoo_php_use apache2

    info "Installing Apache, MariaDB, PHP $PHP_VERSION and phpMyAdmin..."
    emerge --ask --noreplace www-servers/apache dev-db/mariadb "dev-lang/php:${PHP_VERSION}" dev-db/phpmyadmin \
        || die "emerge failed."

    eselect php set apache2 "php${PHP_VERSION}"
    eselect php set cli "php${PHP_VERSION}"
    if ! grep -q -- '-D PHP' /etc/conf.d/apache2 2>/dev/null; then
        warn "add '-D PHP' to APACHE2_OPTS in /etc/conf.d/apache2 to load mod_php."
    fi

    gentoo_init_mariadb
    svc_enable apache2
    SERVICE_NAME=apache2 apache_reload
}

case "$DISTRO" in
    debian) install_debian ;;
    arch)   install_arch ;;
    gentoo) install_gentoo ;;
esac

finish_mariadb

echo "LAMP server setup complete with PHP $PHP_VERSION."
[[ "$DISTRO" != "arch" ]] && echo "Access phpMyAdmin at http://localhost/phpmyadmin."
