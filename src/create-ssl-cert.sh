#!/usr/bin/env bash

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"

# Default values
CERT_NAME=""
EMAIL="$(env_get WEBMASTER_EMAIL)"
KEY_SIZE=4096
DAYS_VALID=365
BASE_DIR="$(default_cert_dir)"
DIRNAME=""
ALIASES=""
CERT_TYPE=3        # 1 = self-signed, 2 = Let's Encrypt, 3 = mkcert
WEB_SERVER="nginx" # Certbot plugin: nginx, apache or none

usage() {
    echo "Usage: $0 -d <domain_name> [options]"
    echo "Options:"
    echo "  -d  Domain name (required, e.g., example.com)"
    echo "  -a  Extra names for the certificate, space separated (optional)"
    echo "  -c  Certificate file name (optional, default is the domain name)"
    echo "  -m  E-Mail for Let's Encrypt (default: WEBMASTER_EMAIL in .env${EMAIL:+, now $EMAIL})"
    echo "  -k  RSA key size for self-signed certs (optional, default is 4096)"
    echo "  -v  Validity in days for self-signed certs (optional, default is 365)"
    echo "  -o  Output directory (optional, default is ~/.local/certs/)"
    echo "  -n  Sub directory name for the key and cert (optional, default is the domain)"
    echo "  -t  Certificate type (1 = self-signed, 2 = Let's Encrypt, 3 = mkcert; default is 3)"
    echo "  -w  Web server for Certbot (nginx, apache, none; default is nginx)"
    exit 1
}

san_list() {
    local san="DNS:$DOMAIN_NAME" a
    for a in $ALIASES; do san+=",DNS:$a"; done
    echo "$san"
}

generate_self_signed() {
    info "Generating a self-signed certificate (RSA $KEY_SIZE, $DAYS_VALID days)..."
    mkdir -p "$OUT_DIR"
    # Modern browsers ignore the CN and require subjectAltName.
    ( umask 077
      openssl req -x509 -newkey "rsa:$KEY_SIZE" -nodes -sha256 \
          -keyout "$KEY_FILE" -out "$CERT_FILE" -days "$DAYS_VALID" \
          -subj "/CN=$DOMAIN_NAME" -addext "subjectAltName=$(san_list)" ) \
        || die "openssl failed."
    chmod 600 "$KEY_FILE"
    chmod 644 "$CERT_FILE"

    echo "Self-signed certificate and key generated:"
    echo "  Key:  $KEY_FILE"
    echo "  Cert: $CERT_FILE"
}

mkcert_install_hint() {
    case "$DISTRO" in
        debian) echo "sudo apt install mkcert libnss3-tools" ;;
        arch)   echo "sudo pacman -S mkcert nss" ;;
        gentoo) echo "sudo emerge app-crypt/mkcert dev-libs/nss" ;;
        *)      echo "your package manager" ;;
    esac
}

generate_mkcert() {
    command -v mkcert &>/dev/null || die "mkcert is not installed. Install with: $(mkcert_install_hint)"

    local caroot
    caroot=$(mkcert -CAROOT)
    if [[ ! -f "$caroot/rootCA.pem" ]]; then
        info "Installing mkcert local CA..."
        mkcert -install
    fi

    mkdir -p "$OUT_DIR"
    # shellcheck disable=SC2086 # aliases are intentionally word-split
    ( umask 077; mkcert -cert-file "$CERT_FILE" -key-file "$KEY_FILE" "$DOMAIN_NAME" $ALIASES ) \
        || die "mkcert failed."
    chmod 600 "$KEY_FILE"
    chmod 644 "$CERT_FILE"

    echo "mkcert certificate generated:"
    echo "  Key:  $KEY_FILE"
    echo "  Cert: $CERT_FILE"

    if is_wsl; then
        echo ""
        echo "WSL: browsers on Windows do not trust the Linux mkcert CA. Import it once for your"
        echo "Windows user (no admin rights needed) from PowerShell:"
        echo "    certutil -user -addstore -f Root \"$(wslpath -w "$caroot/rootCA.pem" 2>/dev/null || echo "$caroot/rootCA.pem")\""
    fi
}

use_lets_encrypt() {
    info "Using Let's Encrypt certificate with Certbot..."
    [[ -n "$EMAIL" ]] || die "Let's Encrypt needs an e-mail: set WEBMASTER_EMAIL in .env or pass -m."
    command -v certbot &>/dev/null || die "certbot is not installed. Install it with your package manager (plus certbot-nginx/certbot-apache plugin)."

    local -a domains=(-d "$DOMAIN_NAME")
    local a
    for a in $ALIASES; do domains+=(-d "$a"); done

    case "$WEB_SERVER" in
        nginx)  sudo certbot --nginx  "${domains[@]}" --agree-tos --email "$EMAIL" ;;
        apache) sudo certbot --apache "${domains[@]}" --agree-tos --email "$EMAIL" ;;
        none)   sudo certbot certonly --standalone --preferred-challenges http "${domains[@]}" --agree-tos --email "$EMAIL" ;;
        *)      die "unsupported web server '$WEB_SERVER'. Use 'nginx', 'apache', or 'none'." ;;
    esac

    local le_dir="/etc/letsencrypt/live/$DOMAIN_NAME"
    sudo test -d "$le_dir" || die "Let's Encrypt certificates not found for domain $DOMAIN_NAME."
    KEY_FILE="$le_dir/privkey.pem"
    CERT_FILE="$le_dir/fullchain.pem"
    echo "Let's Encrypt certificates found and will be used:"
    echo "  Key:  $KEY_FILE"
    echo "  Cert: $CERT_FILE"
}

while getopts "a:c:d:m:k:v:o:n:t:w:" opt; do
    case "$opt" in
        a) ALIASES=$OPTARG ;;
        c) CERT_NAME=$OPTARG ;;
        d) DOMAIN_NAME=$OPTARG ;;
        m) EMAIL=$OPTARG ;;
        k) KEY_SIZE=$OPTARG ;;
        v) DAYS_VALID=$OPTARG ;;
        o) BASE_DIR=$OPTARG ;;
        n) DIRNAME=$OPTARG ;;
        t) CERT_TYPE=$OPTARG ;;
        w) WEB_SERVER=$OPTARG ;;
        *) usage ;;
    esac
done

[[ -n "${DOMAIN_NAME:-}" ]] || usage
validate_domain "$DOMAIN_NAME"
validate_domain_list "$ALIASES"
[[ -z "$EMAIL" ]] || validate_email "$EMAIL"
[[ "$KEY_SIZE" =~ ^(2048|3072|4096|8192)$ ]] || die "key size must be 2048, 3072, 4096 or 8192."
[[ "$DAYS_VALID" =~ ^[0-9]+$ ]] && (( DAYS_VALID > 0 )) || die "validity must be a positive number of days."
DIRNAME="${DIRNAME:-$DOMAIN_NAME}"
CERT_NAME="${CERT_NAME:-$DOMAIN_NAME}"
[[ "$DIRNAME" =~ ^[A-Za-z0-9._-]+$ && "$DIRNAME" != *..* ]] || die "invalid directory name: '$DIRNAME'"
[[ "$CERT_NAME" =~ ^[A-Za-z0-9._-]+$ && "$CERT_NAME" != *..* ]] || die "invalid certificate name: '$CERT_NAME'"

# Best effort: only used for install hints.
DISTRO=""
( detect_distro ) &>/dev/null && detect_distro

OUT_DIR="${BASE_DIR%/}/$DIRNAME"
KEY_FILE="$OUT_DIR/$CERT_NAME.key"
CERT_FILE="$OUT_DIR/$CERT_NAME.crt"

case "$CERT_TYPE" in
    1) generate_self_signed ;;
    2) use_lets_encrypt ;;
    3) generate_mkcert ;;
    *) echo "Error: invalid certificate type '$CERT_TYPE'."; usage ;;
esac
