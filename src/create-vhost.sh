#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

# Default values
USE_IPV6=false
SERVER_ALIAS=""
EMAIL="$(env_get WEBMASTER_EMAIL)"
SELF_SIGNED=0
SSL_KEY_DIR="$(default_cert_dir)"
WEB_SERVER="nginx"
PHP=true

usage() {
    echo "Usage: sudo $0 -n <domain_name> [-t <document_root>] [-s <nginx|apache>] [-k <ssl_key_dir>] [-a <server_alias>] [-6] [-l] [-p]"
    echo "  -n  Domain name (required)"
    echo "  -t  Document root (optional, default is /var/www/html/<domain_name>)"
    echo "  -s  Web server (optional, default is nginx)"
    echo "  -k  SSL directory (optional, default is ~/.local/certs/)"
    echo "  -a  Server alias(es), space separated (optional)"
    echo "  -6  Also listen on IPv6"
    echo "  -l  Enable SSL (mkcert if installed, otherwise self-signed)"
    echo "  -p  Disable PHP-FPM (nginx; enabled by default, socket auto-detected)"
    exit 1
}

ensure_ssl_cert() {
    if [[ ! -d "$SSL_KEY_DIR$DOMAIN_NAME" ]]; then
        local cert_type=1
        command -v mkcert &>/dev/null && cert_type=3
        info "No certificate found for $DOMAIN_NAME, generating one (type $cert_type)..."
        # Generate as the invoking user so mkcert uses their CA and the files are theirs, not root's.
        # shortcut: only for the default cert dir, a custom -k dir is still written as root.
        local -a as_user=()
        if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != root && "$SSL_KEY_DIR" == "$(default_cert_dir)" ]]; then
            as_user=(sudo -H -u "$SUDO_USER")
        fi
        "${as_user[@]}" "$SCRIPT_DIR/create-ssl-cert.sh" -d "$DOMAIN_NAME" -a "$SERVER_ALIAS" -t "$cert_type" -o "$SSL_KEY_DIR" \
            || die "certificate generation failed."
    fi

    SSL_KEY="" SSL_CERT=""
    local file
    for file in "$SSL_KEY_DIR$DOMAIN_NAME"/*; do
        case "$file" in
            *.key) SSL_KEY=$file ;;
            *.crt) SSL_CERT=$file ;;
        esac
    done
    [[ -n "$SSL_CERT" && -n "$SSL_KEY" ]] || die "SSL certificate or key not found in $SSL_KEY_DIR$DOMAIN_NAME."
    validate_path "$SSL_CERT"
    validate_path "$SSL_KEY"
}

# ---------------------------------------------------------------------------
# nginx
# ---------------------------------------------------------------------------
nginx_listen() {
    local port="$1" extra="$2"
    echo "    listen $port$extra;"
    [[ "$USE_IPV6" == true ]] && echo "    listen [::]:$port$extra;"
}

nginx_body() {
    local try_last="=404" index="index.html index.htm"
    if [[ "$PHP" == true ]]; then
        try_last="/index.php?\$args"
        index="index.php $index"
    fi
    cat <<EOF
    server_name $DOMAIN_NAME${SERVER_ALIAS:+ $SERVER_ALIAS};

    root $DOC_ROOT;
    index $index;

    location / {
        autoindex on;
        try_files \$uri \$uri/ $try_last;
    }

    # Never serve dotfiles (.git, .env, .htaccess, ...) except ACME challenges
    location ~ /\.(?!well-known/) {
        deny all;
    }
EOF
    if [[ "$PHP" == true ]]; then
        # Gentoo has no fastcgi.conf; its fastcgi_params already sets SCRIPT_FILENAME.
        local params=fastcgi.conf
        [[ -f /etc/nginx/fastcgi.conf ]] || params=fastcgi_params
        # try_files guards against executing uploaded non-PHP files via path info.
        cat <<EOF

    location ~ \.php\$ {
        try_files \$uri =404;
        include $params;
        fastcgi_index index.php;
        fastcgi_pass $PHP_FPM;
    }
EOF
    fi
    cat <<EOF

    access_log $ACCESS_LOG;
    error_log $ERROR_LOG;
EOF
}

create_nginx_vhost() {
    if [[ "$PHP" == true ]]; then
        PHP_FPM=$(find_php_fpm) || die "no PHP-FPM socket found. Is php-fpm running?"
        info "Using PHP-FPM at $PHP_FPM"
    fi
    [[ "$DISTRO" != "debian" ]] && nginx_ensure_confd_include
    mkdir -p "$LOG_DIR" "$VHOST_AVAIL_DIR"

    {
        echo "server {"
        nginx_listen 80 ""
        nginx_body
        echo "}"
    } > "$VHOST_CONF_HTTP"

    if [[ $SELF_SIGNED -eq 1 ]]; then
        ensure_ssl_cert
        {
            echo "server {"
            nginx_listen 443 " ssl"
            echo ""
            echo "    ssl_certificate $SSL_CERT;"
            echo "    ssl_certificate_key $SSL_KEY;"
            echo "    ssl_protocols TLSv1.2 TLSv1.3;"
            echo ""
            nginx_body
            echo "}"
        } > "$VHOST_CONF_HTTPS"
    fi

    hosts_add_all

    if [[ "$DISTRO" == "debian" ]]; then
        ln -sf "$VHOST_CONF_HTTP" "$VHOST_ENABLED_DIR/"
        [[ $SELF_SIGNED -eq 1 ]] && ln -sf "$VHOST_CONF_HTTPS" "$VHOST_ENABLED_DIR/"
    fi
    nginx_reload

    echo "Nginx virtual host created and enabled."
}

# ---------------------------------------------------------------------------
# Apache
# ---------------------------------------------------------------------------
apache_body() {
    echo "    ServerName $DOMAIN_NAME"
    [[ -n "$SERVER_ALIAS" ]] && echo "    ServerAlias $SERVER_ALIAS"
    cat <<EOF
    ServerAdmin ${EMAIL:-webmaster@localhost}
    DocumentRoot $DOC_ROOT

    <Directory $DOC_ROOT>
        Options Indexes FollowSymLinks
        AllowOverride All
        Require all granted
    </Directory>

    # Never serve dotfiles (.git, .env, ...) except ACME challenges
    <LocationMatch "/\.(?!well-known/)">
        Require all denied
    </LocationMatch>

    ErrorLog $ERROR_LOG
    CustomLog $ACCESS_LOG combined
EOF
}

create_apache_vhost() {
    apache_ensure_vhost_include
    mkdir -p "$LOG_DIR" "$VHOST_AVAIL_DIR"

    {
        echo "<VirtualHost *:80>"
        apache_body
        echo "</VirtualHost>"
    } > "$VHOST_CONF_HTTP"

    if [[ $SELF_SIGNED -eq 1 ]]; then
        ensure_ssl_cert
        apache_enable_ssl
        {
            echo "<VirtualHost *:443>"
            apache_body
            echo ""
            echo "    SSLEngine on"
            echo "    SSLCertificateFile $SSL_CERT"
            echo "    SSLCertificateKeyFile $SSL_KEY"
            echo "</VirtualHost>"
        } > "$VHOST_CONF_HTTPS"
    fi

    hosts_add_all

    if [[ "$DISTRO" == "debian" ]]; then
        a2ensite -q "$(basename "$VHOST_CONF_HTTP")"
        [[ $SELF_SIGNED -eq 1 ]] && a2ensite -q "$(basename "$VHOST_CONF_HTTPS")"
    fi
    apache_reload

    echo "Apache virtual host created and enabled."
}

hosts_add_all() {
    hosts_add "$DOMAIN_NAME" "$USE_IPV6"
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
while getopts "t:n:s:k:a:6lp" opt; do
    case "$opt" in
        t) DOC_ROOT=$OPTARG ;;
        n) DOMAIN_NAME=$OPTARG ;;
        s) WEB_SERVER=$OPTARG ;;
        k) SSL_KEY_DIR=$OPTARG ;;
        a) SERVER_ALIAS=$OPTARG ;;
        6) USE_IPV6=true ;;
        l) SELF_SIGNED=1 ;;
        p) PHP=false ;;
        *) usage ;;
    esac
done

[[ -n "${DOMAIN_NAME:-}" ]] || usage
require_root
validate_domain "$DOMAIN_NAME"
# WSL: Windows browsers resolve *.localhost to 127.0.0.1 without a hosts entry (no admin needed).
if is_wsl && [[ "$DOMAIN_NAME" != *.localhost ]]; then
    SERVER_ALIAS="${SERVER_ALIAS:+$SERVER_ALIAS }$DOMAIN_NAME.localhost"
    info "WSL: also serving $DOMAIN_NAME.localhost (open it from Windows browsers)"
fi
validate_domain_list "$SERVER_ALIAS"
[[ -z "$EMAIL" ]] || validate_email "$EMAIL"
validate_web_server "$WEB_SERVER"
SSL_KEY_DIR="${SSL_KEY_DIR%/}/"
validate_path "$SSL_KEY_DIR"
DOC_ROOT="${DOC_ROOT:-/var/www/html/$DOMAIN_NAME}"
DOC_ROOT="${DOC_ROOT%/}"
validate_path "$DOC_ROOT"

detect_distro
set_vhost_paths "$WEB_SERVER"

if [[ ! -d "$DOC_ROOT" ]]; then
    read -r -p "$DOC_ROOT not found. Create it? [y/N] " answer
    [[ "$answer" =~ ^[Yy]$ ]] || exit 1
    mkdir -p "$DOC_ROOT"
    echo "$DOC_ROOT created"
fi

ERROR_LOG="$LOG_DIR/${DOMAIN_NAME}_error.log"
ACCESS_LOG="$LOG_DIR/${DOMAIN_NAME}_access.log"
VHOST_CONF_HTTP="$VHOST_AVAIL_DIR/${DOMAIN_NAME}_http$VHOST_SUFFIX"
VHOST_CONF_HTTPS="$VHOST_AVAIL_DIR/${DOMAIN_NAME}_https$VHOST_SUFFIX"
if [[ -n "$VHOST_OFF" && ( -e "$VHOST_CONF_HTTP$VHOST_OFF" || -e "$VHOST_CONF_HTTPS$VHOST_OFF" ) ]]; then
    die "$DOMAIN_NAME exists but is turned off. Turn it on in 'weser tui' or delete it first."
fi

if [[ "$WEB_SERVER" == "apache" ]]; then
    create_apache_vhost
else
    create_nginx_vhost
fi
