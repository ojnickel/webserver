# shellcheck shell=bash
# Package installation helpers shared by the create-lamp/lemp/docker scripts.
# Requires lib/common.sh to be sourced first.

PHP_VERSION=""

# ---------------------------------------------------------------------------
# Debian / Ubuntu
# ---------------------------------------------------------------------------
# Ubuntu: Ondrej PPA for current PHP releases.
# Debian: distro packages (the Ondrej PPA is Ubuntu-only).
debian_prepare_php() {
    info "Updating package lists..."
    apt-get update || die "apt-get update failed."

    if [[ "$DISTRO_ID" == "ubuntu" ]]; then
        info "Adding Ondrej PHP repository..."
        apt-get install -y software-properties-common || die "could not install software-properties-common."
        add-apt-repository -y ppa:ondrej/php || die "could not add ppa:ondrej/php."
        apt-get update || die "apt-get update failed."
    fi

    info "Detecting latest PHP version..."
    PHP_VERSION=$(apt-cache search --names-only '^php[0-9]+\.[0-9]+-cli$' \
        | sed -n 's/^php\([0-9]\+\.[0-9]\+\)-cli .*/\1/p' | sort -rV | head -1)
    [[ -n "$PHP_VERSION" ]] || die "could not detect an installable PHP version."
    info "Using PHP $PHP_VERSION"
}

debian_php_packages() {
    local v="$PHP_VERSION" ext
    printf 'php%s-cli\n' "$v"
    for ext in bz2 curl intl mysql readline xml mbstring zip; do
        printf 'php%s-%s\n' "$v" "$ext"
    done
}

# ---------------------------------------------------------------------------
# Arch Linux (single, current PHP version from the official repos)
# ---------------------------------------------------------------------------
arch_install() {
    info "Upgrading system and installing: $*"
    # Arch does not support partial upgrades, so always -Syu.
    pacman -Syu --needed "$@" || die "pacman failed."
}

arch_enable_php_extensions() {
    local ini="/etc/php/php.ini"
    [[ -f "$ini" ]] || return 0
    sed -i -E 's/^;(extension=(bz2|curl|iconv|intl|mysqli|pdo_mysql|zip))$/\1/' "$ini"
    PHP_VERSION=$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null)
    info "Using PHP $PHP_VERSION (enabled mysqli, pdo_mysql, intl, bz2, curl, iconv, zip in $ini)"
}

arch_init_mariadb() {
    if [[ ! -d /var/lib/mysql/mysql ]]; then
        info "Initialising MariaDB data directory..."
        mariadb-install-db --user=mysql --basedir=/usr --datadir=/var/lib/mysql \
            || die "mariadb-install-db failed."
    fi
    svc_enable mariadb
}

# ---------------------------------------------------------------------------
# Gentoo
# ---------------------------------------------------------------------------
gentoo_detect_php() {
    local best
    best=$(portageq best_visible / dev-lang/php 2>/dev/null)          # dev-lang/php-8.3.14
    PHP_VERSION=$(sed -n 's|^dev-lang/php-\([0-9]\+\.[0-9]\+\).*|\1|p' <<<"$best")
    if [[ -z "$PHP_VERSION" ]]; then
        PHP_VERSION=$(find /var/db/repos/gentoo/dev-lang/php -name 'php-*.ebuild' -printf '%f\n' 2>/dev/null \
            | sed -n 's/^php-\([0-9]\+\.[0-9]\+\).*/\1/p' | sort -rV | head -1)
    fi
    [[ -n "$PHP_VERSION" ]] || die "could not detect a PHP version in the Gentoo repository."
    info "Using PHP $PHP_VERSION"
}

# gentoo_php_use <sapi-flag>   (apache2 or fpm)
gentoo_php_use() {
    local sapi="$1" file="/etc/portage/package.use/weser-php-$1"
    mkdir -p /etc/portage/package.use
    cat > "$file" <<EOF
# Managed by weser
dev-lang/php $sapi bzip2 curl intl mysql mysqli pdo xml zip
app-eselect/eselect-php $sapi
EOF
    info "Wrote PHP USE flags to $file"
}

gentoo_init_mariadb() {
    if [[ ! -d /var/lib/mysql/mysql ]]; then
        info "Initialising MariaDB (emerge --config)..."
        emerge --config dev-db/mariadb || die "emerge --config dev-db/mariadb failed."
    fi
    svc_enable mariadb mysql
}

finish_mariadb() {
    info "Securing MariaDB installation..."
    secure_mariadb
}
