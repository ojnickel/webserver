# weser project + ww docker: complete guide

Everything from this session in one place: what was built, where it lives, how to install it, how to use it, and what is still open.

---

## 1. What was built

| Repo | Branch | What it is |
|------|--------|------------|
| `~/git/webserver` | `try-traefik-nginx` | **Recommended.** `weser project`: one Docker stack per site with **nginx + PHP-FPM + MariaDB + Redis**, behind one shared **Traefik** proxy. Includes `weser project wp` (WP-CLI) and `status`, which ww-wpms needs. |
| `~/git/webserver` | `try-traefik-apache` | Same proxy, but one **Apache** container per site. `.htaccess` works. No `wp`/`status` subcommands. |
| `~/git/webserver` | `try-caddy` | **Caddy** proxy instead of Traefik, with Apache. Supports `-d <domain>` with Let's Encrypt for a **VPS**. No `wp`/`status` subcommands. |
| `~/git/ww-wpms` | `docker-mode` | New mode `ww … docker` (install/update/set/get/remove). It uses `weser project` from the `try-traefik-nginx` branch. |

All branches are pushed to origin. `main` was not touched in either repo.

How the pieces fit together:

```
Browser ──https──► Traefik (shared, ports 80/443, one for all sites)
                     │  routes by hostname: <name>.localhost
                     ▼
               ┌─ project "blog" ───────────────────────────────┐
               │  web   nginx:alpine   (gets the Traefik route) │
               │  php   wordpress:fpm  (runs as YOUR uid)       │
               │  db    mariadb:11     (volume: dbdata)         │
               │  redis redis:alpine                            │
               │  cli   wordpress:cli  (only for 'weser project wp') │
               └────────────────────────────────────────────────┘
```

- **webserver** = the runtime layer: containers, proxy and certificates.
- **ww-wpms** = the WordPress layer: install, git `wp-content`, licenses and updates. It only calls `weser`.

---

## 2. One-time setup (local PC: Arch / WSL2 / Gentoo)

### 2.1 Docker

```bash
# Arch
sudo pacman -S docker docker-compose

# Gentoo
sudo emerge app-containers/docker app-containers/docker-compose

# Ubuntu / Debian
sudo apt install docker.io docker-compose-v2

# Start the daemon:
sudo systemctl enable --now docker      # systemd
sudo rc-update add docker default && sudo rc-service docker start   # OpenRC (Gentoo)

# Use docker without sudo (log out and back in afterwards):
sudo usermod -aG docker "$USER"

# Check:
docker info >/dev/null && echo "docker OK"
docker compose version
```

### 2.2 mkcert (trusted local HTTPS, Traefik branches only)

```bash
sudo pacman -S mkcert            # Arch
# sudo emerge app-crypt/mkcert   # Gentoo
# sudo apt install mkcert        # Ubuntu

mkcert -install                  # creates a local CA and trusts it (Linux side)
```

**WSL2 note:** Windows browsers do not trust the Linux mkcert CA by themselves. Import the root certificate into Windows once:

```bash
mkcert -CAROOT                   # shows the folder containing rootCA.pem
# In Windows: double-click rootCA.pem → Install certificate →
#   "Local Machine" → "Trusted Root Certification Authorities"
```

### 2.3 Put `weser` on your PATH

```bash
cd ~/git/webserver
git switch try-traefik-nginx      # the branch ww-wpms needs
./install.sh                      # symlinks weser into ~/.local/bin

# If ~/.local/bin is not on your PATH yet:
#   fish:  fish_add_path ~/.local/bin
#   bash:  echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc

which weser                       # should print ~/.local/bin/weser
```

The alternative to PATH is to point ww-wpms at weser directly:

```bash
export WESER=~/git/webserver/weser          # bash
set -Ux WESER ~/git/webserver/weser         # fish (persists)
```

### 2.4 Ports 80 and 443 must be free

Traefik binds 80 and 443. A host nginx or Apache (for example from `weser lemp`/`weser lamp`) blocks it:

```bash
sudo ss -ltnp | grep -E ':(80|443)\s'   # who is using the ports?
sudo systemctl stop nginx apache2 httpd 2>/dev/null
```

---

## 3. `weser project` (without ww-wpms)

The commands are run **inside the site folder**. The folder name becomes the project name: `My_Site` turns into `my-site`.

```bash
mkdir -p ~/sites/blog && cd ~/sites/blog

weser project init -t wp      # type: wp | php | static   (default: wp)
                              # -n NAME  sets a different name (a-z, 0-9, -)
                              # writes .weser/compose.yml, .weser/.env, .weser/nginx.conf

weser project up              # starts the proxy (if needed) and the project
                              # → prints https://blog.localhost

weser project status          # exit code 0 = running (meant for scripts)
weser project list            # all running weser projects
weser project wp plugin list  # WP-CLI inside the project (wp type only, runs as you)
weser project down            # stop, database is kept
weser project rm              # stop + DELETE the database volume (asks first)
weser project rm -y           # same without asking
```

Notes:
- Put `.weser/` in your `.gitignore`.
- `https://<name>.localhost` needs **no** `/etc/hosts` entry. Browsers resolve `*.localhost` themselves.
- From the command line, curl needs a hint: `curl --resolve blog.localhost:443:127.0.0.1 https://blog.localhost/`

### 3.1 Types

| Type | Containers | Notes |
|------|------------|-------|
| `wp` | nginx + `wordpress:fpm` + MariaDB + Redis (+ `cli` on demand) | DB user, password and name: `wp`. On first start the container copies WordPress in by itself. `WP_REDIS_HOST=redis` is set. |
| `php` | nginx + `php:fpm` + MariaDB + Redis | `php:fpm` has **no** `mysqli`/`pdo_mysql`/`redis` extension, so it needs your own image for those. |
| `static` | nginx | Plain files only. |

### 3.2 Things to know

- **File ownership:** inside the container, `www-data` is remapped to your uid/gid, so every file PHP or WordPress creates belongs to you and stays editable.
- **The nginx config** is `.weser/nginx.conf`. You can edit it, then run `weser project down && weser project up`.
- **`.htaccess` is ignored** with nginx. Rules from plugins like Wordfence or W3TC must be ported to `.weser/nginx.conf`.
- **Redis** is only used by WordPress after you install the *Redis Object Cache* plugin:
  ```bash
  weser project wp plugin install redis-cache --activate
  weser project wp redis enable
  ```
- **The first start is slow.** MariaDB needs a few seconds to initialise. `weser project wp …` waits for it automatically (health check).

---

## 4. ww-wpms docker mode

Requirements: section 2 is done, `webserver` is on `try-traefik-nginx`, and `ww-wpms` is on `docker-mode`.

```bash
cd ~/git/ww-wpms && git switch docker-mode
cd ~/git/webserver && git switch try-traefik-nginx
```

### 4.1 Install a site

```bash
mkdir -p ~/sites/kunde1 && cd ~/sites/kunde1

ww install docker                     # git profile as usual (default profile)
ww install docker -G arbeit           # with the 'arbeit' git profile
ww install docker -r git@host:x.git   # one-off repo URL for wp-content
ww install docker -v                  # show all output (otherwise a progress display)
```

What happens, step by step:
1. `weser project init -t wp -n kunde1`, unless `.weser/` already exists.
2. `weser project up` starts Traefik and the 4 containers.
3. It waits until the container has copied WordPress in (`wp-config.php` exists).
4. `wp core download` installs WordPress in your locale (default `de_DE`).
5. `wp config create` writes a new `wp-config.php` and sets `WP_REDIS_HOST=redis`.
6. `wp core install` creates the admin. **The password is printed at the end and written to `webwerk-install.log`.**
7. Search engines are blocked (`blog_public=0`).
8. Your git repo is cloned as `wp-content`, and all its plugins are activated.
9. License keys from `~/.keys` are set up, if present.

URL: `https://kunde1.localhost`

### 4.2 Day-to-day commands (inside the site folder)

```bash
ww get docker status          # core and plugin overview
ww get docker plugins
ww update docker              # core + plugins + themes
ww update docker core         # core only
ww set docker config debug on # WP_DEBUG on
ww set docker -h              # all set options
ww remove docker              # containers + DB volume, FILES ARE KEPT (asks first)
ww remove docker -y           # without asking
```

For direct WP-CLI use, `weser project wp …` works too (see section 3).

### 4.3 Abbreviations: what changed

`d` used to mean `ddev`. Now that `docker` exists too, `d` is ambiguous and is rejected.

```bash
ww i dd     # = ww install ddev
ww i do     # = ww install docker
```

---

## 5. VPS (Ubuntu 24.04): use the `try-caddy` branch

The Traefik branches only serve `<name>.localhost`, which is useless on a VPS. The Caddy branch can use a real domain and fetches its Let's Encrypt certificate by itself.

```bash
# On the VPS (Docker installed as in 2.1):
git clone <your-webserver-repo> ~/webserver
cd ~/webserver && git switch try-caddy && ./install.sh

# DNS: an A record for site.example.com → the VPS IP
# Firewall:
sudo ufw allow 80,443/tcp      # also open them in your provider's panel

mkdir -p ~/sites/site && cd ~/sites/site
weser project init -t wp -d site.example.com
weser project up               # the first request takes a few seconds (certificate)
```

**Before using it in production:**
- Change the DB password `wp` in `.weser/compose.yml` (fixed default).
- Caddy mounts the Docker socket, so it must not be reachable from outside except on 80/443.
- There are **no** backups, updates or hardening. For ~45 public sites the setup from your original note (Traefik + nginx/PHP-FPM per site, prepared properly for production) is the better target.
- ww-wpms `docker` mode does **not** work with `try-caddy`, because `weser project wp`/`status` are missing there.

---

## 6. Troubleshooting

| Problem | Cause / fix |
|---------|-------------|
| `Docker daemon is not reachable` | Docker isn't running (`sudo systemctl start docker`), or you aren't in the `docker` group (log in again). |
| `Bind for 0.0.0.0:80 failed` | Port 80/443 is taken, see 2.4. |
| Browser shows a certificate warning | mkcert CA not trusted: `mkcert -install`; on WSL also import it into Windows (2.2). For Caddy, trust `/data/caddy/pki/authorities/local/root.crt` from the proxy container. |
| `No running weser project here` (ww) | Run `weser project up` in the site folder, and check you are in the right folder. |
| `weser: command not found` (ww) | Section 2.3: run `install.sh`, or set `WESER=~/git/webserver/weser`. |
| `Error establishing a database connection` right after `up` | MariaDB is still initialising. Wait 5–10 s and reload. |
| Files owned by `http`/`www-data`/uid 33 | The project was created before the fix. Run `weser project rm -y`, then `sudo chown -R $USER: .`, then `weser project up`. |
| Container logs | `docker logs weser-<name>-php-1`, `-web-1`, `-db-1`; proxy: `docker logs weser-proxy-traefik-1` |
| Proxy won't start / is broken | `docker compose -p weser-proxy -f ~/.local/share/weser/proxy/compose.yml down`, then `weser project up` again. |

Where things are stored:
- Per site: `.weser/` (compose.yml, .env, nginx.conf)
- Proxy and certificates: `~/.local/share/weser/proxy/` (compose.yml, certs/, dynamic/)
- Database: Docker volume `weser-<name>_dbdata` (deleted by `rm`)

---

## 7. What was tested, and what wasn't

**Tested** (Arch Linux under WSL2):
- `static`, `php` and `wp` on all three branches, including file ownership and the PHP workers' uid.
- `try-traefik-nginx`: DB and Redis reachable, `HTTPS=on` reaches PHP, `WP_REDIS_HOST` set.
- `weser project wp` (core install, plugin install), `status`, `rm -y`.
- `ww install docker` with a test repo, then `get status/plugins`, `update core`, `set config debug on` and `remove docker -y`.

**Not tested:**
- Gentoo and Ubuntu (they should work; only Docker is required).
- A real VPS with Let's Encrypt (`try-caddy -d`).
- The *Redis Object Cache* plugin itself.
- `ww install docker` with `-a`/`-A` (batch), and `ww install ddev` after the change (only its argument parsing was checked).
- shellcheck (not installed).

**Known limits:**
- The default DB password is `wp`.
- `php:fpm` has no MySQL extension.
- `.htaccess` doesn't apply with nginx.
- The ww abbreviation `d` no longer works.
