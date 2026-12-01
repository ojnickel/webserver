#!/usr/bin/env bash
# Install Linux + Nginx + MariaDB + PHP-FPM on Ubuntu/Debian, Arch or Gentoo.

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

    info "Installing Nginx, MariaDB and PHP $PHP_VERSION..."
    mapfile -t php_pkgs < <(debian_php_packages)
    apt-get install -y nginx mariadb-server "php${PHP_VERSION}-fpm" "${php_pkgs[@]}" \
        || die "package installation failed."

    info "Configuring the default Nginx site for PHP..."
    local site=/etc/nginx/sites-available/default
    [[ -f "$site" && ! -f "$site.weser.bak" ]] && cp "$site" "$site.weser.bak"
    cat > "$site" <<EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;

    root /var/www/html;
    index index.php index.html index.htm;

    location / {
        try_files \$uri \$uri/ =404;
    }

    location ~ \.php\$ {
        try_files \$uri =404;
        include fastcgi.conf;
        fastcgi_pass unix:/run/php/php${PHP_VERSION}-fpm.sock;
    }

    location ~ /\.(?!well-known/) {
        deny all;
    }
}
EOF

    svc_enable "php${PHP_VERSION}-fpm"
    svc_enable mariadb
    svc_enable nginx
    nginx_reload
    update-alternatives --set php "/usr/bin/php${PHP_VERSION}" 2>/dev/null || true
}

install_arch() {
    arch_install nginx mariadb php php-fpm php-intl
    arch_enable_php_extensions
    nginx_ensure_confd_include
    arch_init_mariadb
    svc_enable php-fpm
    svc_enable nginx
    nginx_reload
}

install_gentoo() {
    info "Syncing Portage tree..."
    emerge --sync

    gentoo_detect_php
    gentoo_php_use fpm

    info "Installing Nginx, MariaDB and PHP $PHP_VERSION..."
    emerge --ask --noreplace www-servers/nginx dev-db/mariadb "dev-lang/php:${PHP_VERSION}" \
        || die "emerge failed."

    eselect php set fpm "php${PHP_VERSION}"
    eselect php set cli "php${PHP_VERSION}"

    gentoo_init_mariadb
    nginx_ensure_confd_include
    # shellcheck disable=SC2046 # candidate list is intentionally split
    svc_enable $(php_fpm_service_candidates "$PHP_VERSION")
    svc_enable nginx
    nginx_reload
}

case "$DISTRO" in
    debian) install_debian ;;
    arch)   install_arch ;;
    gentoo) install_gentoo ;;
esac

finish_mariadb

echo "LEMP server setup complete with PHP $PHP_VERSION. Access your site at http://localhost."
echo "Create a site with: sudo weser vhost -n example.test -l"
