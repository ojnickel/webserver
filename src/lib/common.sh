# shellcheck shell=bash
# Shared helpers for weser scripts. Source this file; do not execute it.
#
# Provides:
#   detect_distro        -> DISTRO (debian|arch|gentoo), DISTRO_ID (raw os-release ID)
#   is_wsl / has_systemd
#   require_root
#   validate_domain / validate_domain_list / validate_path
#   set_vhost_paths      -> VHOST_AVAIL_DIR, VHOST_ENABLED_DIR, VHOST_SUFFIX, VHOST_OFF, LOG_DIR, SERVICE_NAME
#   svc / svc_enable     -> init-system agnostic service control
#   find_php_fpm         -> prints a fastcgi_pass target (unix:/path or host:port)
#   hosts_add / hosts_remove (/etc/hosts only)
#   default_cert_dir     -> ~/.local/certs/ of the invoking (non-sudo) user

die()  { echo "Error: $*" >&2; exit 1; }
warn() { echo "Warning: $*" >&2; }
info() { echo "==> $*"; }

require_root() {
    [[ $EUID -eq 0 ]] || die "please run this command with sudo."
}

# ---------------------------------------------------------------------------
# Distribution detection
# ---------------------------------------------------------------------------
# Maps the os-release ID/ID_LIKE to a family. Derivatives (Mint, Pop!_OS,
# Manjaro, EndeavourOS, ...) are detected through ID_LIKE.
detect_distro() {
    [[ -r /etc/os-release ]] || die "unable to detect distribution (/etc/os-release missing)."
    local id id_like
    # Read in a subshell so os-release variables don't leak into the caller.
    id=$(. /etc/os-release && echo "${ID:-}")
    id_like=$(. /etc/os-release && echo "${ID_LIKE:-}")
    DISTRO_ID="$id"

    local candidate
    for candidate in $id $id_like; do
        case "$candidate" in
            ubuntu|debian) DISTRO="debian"; return 0 ;;
            arch|archarm)  DISTRO="arch";   return 0 ;;
            gentoo)        DISTRO="gentoo"; return 0 ;;
        esac
    done
    die "unsupported distribution: ${id:-unknown} (supported: Ubuntu/Debian, Arch, Gentoo)."
}

is_wsl() {
    [[ -n "${WSL_DISTRO_NAME:-}" ]] || grep -qi microsoft /proc/sys/kernel/osrelease 2>/dev/null
}

has_systemd() {
    [[ -d /run/systemd/system ]]
}

# ---------------------------------------------------------------------------
# Input validation (all values end up inside config files, sed patterns or rm)
# ---------------------------------------------------------------------------
validate_domain() {
    local d="$1"
    [[ -n "$d" ]] || die "domain name is empty."
    (( ${#d} <= 253 )) || die "domain name too long: $d"
    [[ "$d" =~ ^([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)*[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?$ ]] \
        || die "invalid domain name: '$d'"
    [[ "$d" != "localhost" ]] || die "'localhost' cannot be used as a vhost name."
}

# Space separated list of domains (server aliases); may be empty.
validate_domain_list() {
    local d
    for d in $1; do validate_domain "$d"; done
}

# Absolute path without characters that could break out of a config directive.
validate_path() {
    local p="$1"
    [[ "$p" == /* ]] || die "path must be absolute: '$p'"
    [[ "$p" =~ ^[A-Za-z0-9._/@+-]+$ ]] || die "path contains unsupported characters: '$p'"
    [[ "$p" != *..* ]] || die "path must not contain '..': '$p'"
}

validate_email() {
    [[ "$1" =~ ^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || die "invalid e-mail address: '$1'"
}

validate_web_server() {
    [[ "$1" == "nginx" || "$1" == "apache" ]] || die "web server must be 'nginx' or 'apache', got '$1'."
}

# ---------------------------------------------------------------------------
# Per distro / web server layout
# ---------------------------------------------------------------------------
# Debian keeps the sites-available/sites-enabled split. Arch and Gentoo use a
# single include directory where every *.conf file is active.
set_vhost_paths() {
    local server="$1"
    # Extra suffix of a turned-off vhost; Debian drops the sites-enabled link instead.
    VHOST_OFF=".disabled"
    [[ "$DISTRO" == "debian" ]] && VHOST_OFF=""
    if [[ "$server" == "apache" ]]; then
        VHOST_SUFFIX=".conf"
        case "$DISTRO" in
            debian)
                VHOST_AVAIL_DIR="/etc/apache2/sites-available"
                VHOST_ENABLED_DIR="/etc/apache2/sites-enabled"
                LOG_DIR="/var/log/apache2"; SERVICE_NAME="apache2" ;;
            gentoo)
                VHOST_AVAIL_DIR="/etc/apache2/vhosts.d"
                VHOST_ENABLED_DIR="$VHOST_AVAIL_DIR"
                LOG_DIR="/var/log/apache2"; SERVICE_NAME="apache2" ;;
            arch)
                VHOST_AVAIL_DIR="/etc/httpd/conf/vhosts.d"
                VHOST_ENABLED_DIR="$VHOST_AVAIL_DIR"
                LOG_DIR="/var/log/httpd"; SERVICE_NAME="httpd" ;;
        esac
    else
        LOG_DIR="/var/log/nginx"; SERVICE_NAME="nginx"
        if [[ "$DISTRO" == "debian" ]]; then
            VHOST_SUFFIX=""
            VHOST_AVAIL_DIR="/etc/nginx/sites-available"
            VHOST_ENABLED_DIR="/etc/nginx/sites-enabled"
        else
            VHOST_SUFFIX=".conf"
            VHOST_AVAIL_DIR="/etc/nginx/conf.d"
            VHOST_ENABLED_DIR="$VHOST_AVAIL_DIR"
        fi
    fi
}

# Make sure nginx.conf loads /etc/nginx/conf.d/*.conf (Arch/Gentoo don't by default).
nginx_ensure_confd_include() {
    local conf="/etc/nginx/nginx.conf"
    mkdir -p /etc/nginx/conf.d
    [[ -f "$conf" ]] || die "$conf not found. Is nginx installed?"
    if ! grep -qE '^[[:space:]]*include[[:space:]]+(/etc/nginx/)?conf\.d/\*\.conf;' "$conf"; then
        cp -n "$conf" "$conf.weser.bak"
        # Insert right after the opening of the http block.
        sed -i -E '0,/^[[:space:]]*http[[:space:]]*\{/s||&\n    include /etc/nginx/conf.d/*.conf;|' "$conf"
        grep -q 'include /etc/nginx/conf.d/\*.conf;' "$conf" \
            || die "could not add conf.d include to $conf; add 'include /etc/nginx/conf.d/*.conf;' to the http block manually."
        info "Added 'include /etc/nginx/conf.d/*.conf;' to $conf (backup: $conf.weser.bak)"
    fi
}

# Arch: load vhosts.d/*.conf from httpd.conf.
apache_ensure_vhost_include() {
    [[ "$DISTRO" == "arch" ]] || return 0
    local conf="/etc/httpd/conf/httpd.conf"
    mkdir -p /etc/httpd/conf/vhosts.d
    if ! grep -q '^IncludeOptional conf/vhosts.d/\*.conf' "$conf"; then
        printf '\n# Added by weser\nIncludeOptional conf/vhosts.d/*.conf\n' >> "$conf"
        info "Added 'IncludeOptional conf/vhosts.d/*.conf' to $conf"
    fi
}

# Enable mod_ssl so that SSLEngine directives are accepted.
apache_enable_ssl() {
    case "$DISTRO" in
        debian)
            a2enmod -q ssl >/dev/null ;;
        arch)
            local conf="/etc/httpd/conf/httpd.conf"
            sed -i -E 's/^#(LoadModule (ssl_module|socache_shmcb_module) .*)/\1/' "$conf"
            grep -qE '^Listen[[:space:]]+443' "$conf" || printf 'Listen 443\n' >> "$conf" ;;
        gentoo)
            if ! grep -q -- '-D SSL' /etc/conf.d/apache2 2>/dev/null; then
                warn "add '-D SSL' to APACHE2_OPTS in /etc/conf.d/apache2 to enable mod_ssl."
            fi ;;
    esac
}

# ---------------------------------------------------------------------------
# Service control (systemd, OpenRC, or SysV 'service' as a fallback,
# e.g. WSL without systemd enabled)
# ---------------------------------------------------------------------------
_svc_exists() {
    local name="$1"
    if has_systemd; then
        systemctl cat "$name.service" &>/dev/null
    elif command -v rc-service &>/dev/null; then
        [[ -x "/etc/init.d/$name" ]]
    else
        [[ -x "/etc/init.d/$name" ]]
    fi
}

# svc <action> <candidate-name>...   (first existing service name wins)
svc() {
    local action="$1" name; shift
    for name in "$@"; do
        _svc_exists "$name" || continue
        if has_systemd; then
            systemctl "$action" "$name"
        elif command -v rc-service &>/dev/null; then
            rc-service "$name" "$action"
        elif command -v service &>/dev/null; then
            service "$name" "$action"
        else
            "/etc/init.d/$name" "$action"
        fi
        return
    done
    warn "no service found among: $* (skipping '$action')."
    if is_wsl && ! has_systemd; then
        warn "WSL without systemd: enable it with '[boot] systemd=true' in /etc/wsl.conf, then run 'wsl --shutdown' from Windows."
    fi
    return 1
}

# Enable at boot and start now.
svc_enable() {
    local name
    for name in "$@"; do
        _svc_exists "$name" || continue
        if has_systemd; then
            systemctl enable --now "$name"
        elif command -v rc-update &>/dev/null; then
            rc-update add "$name" default && rc-service "$name" start
        else
            svc start "$name"
        fi
        return
    done
    warn "no service found among: $* (cannot enable)."
    return 1
}

# Test nginx config and reload it.
nginx_reload() {
    nginx -t || die "nginx configuration test failed; not reloading."
    svc reload nginx || svc restart nginx
}

apache_reload() {
    local ctl
    ctl=$(command -v apachectl || command -v apache2ctl || true)
    if [[ -n "$ctl" ]]; then
        "$ctl" configtest || die "apache configuration test failed; not restarting."
    fi
    svc restart "$SERVICE_NAME"
}

# ---------------------------------------------------------------------------
# PHP-FPM
# ---------------------------------------------------------------------------
# Prints the fastcgi_pass target of the newest PHP-FPM found.
#   Debian/Ubuntu: /run/php/php8.x-fpm.sock
#   Arch:          /run/php-fpm/php-fpm.sock
#   Gentoo:        127.0.0.1:9000 (default php-fpm.conf)
find_php_fpm() {
    local sock
    sock=$(ls /run/php/php*-fpm.sock /var/run/php/php*-fpm.sock \
              /run/php-fpm/*.sock /var/run/php-fpm/*.sock 2>/dev/null | sort -rV | head -1)
    if [[ -n "$sock" ]]; then
        echo "unix:$sock"
        return 0
    fi
    if command -v ss &>/dev/null && ss -ltnH 2>/dev/null | awk '{print $4}' | grep -qx '127.0.0.1:9000'; then
        echo "127.0.0.1:9000"
        return 0
    fi
    return 1
}

php_fpm_service_candidates() {
    local v="${1:-}"
    [[ -n "$v" ]] && echo "php${v}-fpm php-fpm@${v} php-fpm-php${v}"
    echo "php-fpm"
}

# MariaDB >= 11 dropped the mysql_* compatibility names.
secure_mariadb() {
    if command -v mariadb-secure-installation &>/dev/null; then
        mariadb-secure-installation
    elif command -v mysql_secure_installation &>/dev/null; then
        mysql_secure_installation
    else
        warn "mariadb-secure-installation not found; secure the database manually."
    fi
}

# ---------------------------------------------------------------------------
# Settings from .env next to weser (KEY=value). Parsed, not sourced: we run as root.
# ---------------------------------------------------------------------------
env_get() {
    sed -n "s/^$1=//p" "$SCRIPT_DIR/../.env" 2>/dev/null | tail -1 | tr -d "\"'\r"
}

# ---------------------------------------------------------------------------
# Certificates
# ---------------------------------------------------------------------------
# Certs live in the invoking user's home, even when the script runs via sudo,
# so 'weser vhost list' (no sudo) and 'sudo weser vhost' agree on the location.
default_cert_dir() {
    local user="${SUDO_USER:-$(id -un)}" home
    home=$(getent passwd "$user" | cut -d: -f6)
    echo "${home:-$HOME}/.local/certs/"
}

# ---------------------------------------------------------------------------
# hosts file
# ---------------------------------------------------------------------------
_hosts_has() {
    # Exact hostname match (not a substring/regex match).
    awk -v h="$2" '!/^[[:space:]]*#/ { for (i = 2; i <= NF; i++) if ($i == h) found = 1 } END { exit !found }' "$1"
}

_hosts_remove_from() {
    local file="$1" name="$2" tmp
    tmp=$(mktemp)
    # Drop only lines that map exactly this hostname to a loopback address.
    awk -v h="$name" '
        ($1 == "127.0.0.1" || $1 == "::1") && $2 == h && (NF == 2 || $3 ~ /^#/) { next }
        { print }' "$file" > "$tmp"
    cat "$tmp" > "$file"   # keep owner/permissions/inode (WSL bind-mounts, etc.)
    rm -f "$tmp"
}

# hosts_add <name> [ipv6:true|false]
hosts_add() {
    local name="$1" ipv6="${2:-false}"
    if _hosts_has /etc/hosts "$name"; then
        echo "$name already exists in /etc/hosts."
    else
        echo "127.0.0.1 $name" >> /etc/hosts
        [[ "$ipv6" == true ]] && echo "::1 $name" >> /etc/hosts
        echo "Added $name to /etc/hosts."
    fi

    if is_wsl && ! grep -qiE '^[[:space:]]*generateHosts[[:space:]]*=[[:space:]]*false' /etc/wsl.conf 2>/dev/null; then
        warn "WSL regenerates /etc/hosts on start. Set 'generateHosts = false' under [network] in /etc/wsl.conf to keep entries."
    fi
}

hosts_remove() {
    local name="$1"
    if _hosts_has /etc/hosts "$name"; then
        _hosts_remove_from /etc/hosts "$name"
        echo "Removed $name from /etc/hosts."
    fi
}
