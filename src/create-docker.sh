#!/usr/bin/env bash
# Install Docker and Docker Compose on Ubuntu/Debian, Arch or Gentoo.

SCRIPT_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
# shellcheck source=lib/common.sh
. "$SCRIPT_DIR/lib/common.sh"
# shellcheck source=lib/install.sh
. "$SCRIPT_DIR/lib/install.sh"

[[ "${1:-}" =~ ^(-h|--help)$ ]] && { echo "Usage: sudo $0   (auto-detects Ubuntu/Debian, Arch, Gentoo)"; exit 0; }
require_root
detect_distro
info "Detected $DISTRO_ID ($DISTRO family)$(is_wsl && echo ', running under WSL')"
# The distro packages conflict with docker-ce and Docker Desktop.
command -v docker &>/dev/null && die "Docker is already installed ($(command -v docker))."

install_debian() {
    local compose
    info "Updating package lists..."
    apt-get update || die "apt-get update failed."
    # Ubuntu calls Compose v2 docker-compose-v2, Debian docker-compose.
    for compose in docker-compose-v2 docker-compose; do
        apt-cache show "$compose" 2>/dev/null | grep -q . && break
    done
    apt-get install -y docker.io "$compose" || die "package installation failed."
}

install_gentoo() {
    info "Syncing Portage tree..."
    emerge --sync
    emerge --ask --noreplace app-containers/docker app-containers/docker-cli app-containers/docker-compose \
        || die "emerge failed."
}

case "$DISTRO" in
    debian) install_debian ;;
    arch)   arch_install docker docker-compose ;;
    gentoo) install_gentoo ;;
esac

if ! is_wsl && [[ ! -d "/lib/modules/$(uname -r)" ]]; then
    warn "the kernel was upgraded; reboot if Docker does not start."
fi
svc_enable docker || die "Docker is installed but did not start."

echo "Docker setup complete."
echo "To use docker without sudo: usermod -aG docker <user>, then log in again (this gives that user root-level access)."
