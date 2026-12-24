#!/usr/bin/env bash
# Checks the TUI's stack logic with a fake init system. Run: ./tests/tui-test.sh

. "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../src/tui.sh"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
SVC[php-fpm]="php-fpm"

draw() { :; }
svc() { echo "$1:$2" >> "$TMP/calls"; [[ "$1:$2" != "${FAIL:-}" ]]; }

check() {   # check <description> <expected> <actual>
    [[ "$2" == "$3" ]] && { echo "ok   $1"; return; }
    echo "FAIL $1: expected '$2', got '$3'"; FAILED=1
}
calls() { xargs < "$TMP/calls"; : > "$TMP/calls"; }
set_state() { STATE=([apache]=$1 [nginx]=$2 [mariadb]=$3 [php-fpm]=$4); : > "$TMP/calls"; }

set_state down down down down
stack_up lemp;           check "LEMP starts database first" "start:mariadb start:php-fpm start:nginx" "$(calls)"
FAIL=start:mariadb
stack_up lemp;           check "stops at the first failure" "start:mariadb" "$(calls)"
FAIL=""

set_state down up up up
check "all parts running is up" up "$(stack_state lemp)"
check "web server down is down" down "$(stack_state lamp)"
stack_down lemp;         check "LEMP down stops everything" "stop:nginx stop:php-fpm stop:mariadb" "$(calls)"
stack_down lemp keep-db; check "switching keeps the database" "stop:nginx stop:php-fpm" "$(calls)"

set_state up up up down
check "missing part is partial" partial "$(stack_state lemp)"
stack_down lamp;         check "shared database survives" "stop:apache2" "$(calls)"

printf '    listen 8080 ssl;\n' > "$TMP/nginx"; printf '<VirtualHost *:8443>\n' > "$TMP/apache"
check "nginx port"  8080 "$(vhost_port "$TMP/nginx")"
check "apache port" 8443 "$(vhost_port "$TMP/apache")"

# Installing: answers and installer are faked
ask() { MSG="$1"; ANSWER="$REPLY_WITH"; }
run_installer() { echo "install:$1" >> "$TMP/calls"; return "$INSTALL_RC"; }
INSTALL_RC=0
set_state missing missing missing missing
REPLY_WITH=n; install_stack lemp; check "declined install does nothing" "" "$(calls)"
REPLY_WITH=y; install_stack lemp; check "install without conflict" "install:lemp" "$(calls)"
set_state up missing up missing
install_stack lemp; check "install stops the other web server first" "stop:apache2 install:lemp" "$(calls)"
INSTALL_RC=1; svc() { echo "$1:$2" >> "$TMP/calls"; STATE[apache]=down; }
set_state up missing up missing
install_stack lemp; check "failed install restarts the other web server" "stop:apache2 install:lemp start:apache2" "$(calls)"
svc() { echo "$1:$2" >> "$TMP/calls"; }

# Websites on/off, for both config layouts
nginx() { [[ -z "${BAD:-}" ]] || { echo "nginx: [emerg] broken"; return 1; }; }
apachectl() { :; }
VHOSTS="$TMP/vhosts"
set_vhost_paths() {
    VHOST_AVAIL_DIR="$VHOSTS/avail"; VHOST_ENABLED_DIR="$VHOSTS/avail"; VHOST_SUFFIX=.conf; VHOST_OFF=.disabled
    SERVICE_NAME=$1
    [[ "$DISTRO" == debian ]] && { VHOST_ENABLED_DIR="$VHOSTS/enabled"; VHOST_OFF=""; }
}
files() { (cd "$VHOSTS" && find . ! -type d | sort | xargs); }
for DISTRO in debian arch; do
    for server in nginx apache; do
        rm -rf "$VHOSTS"; mkdir -p "$VHOSTS/avail" "$VHOSTS/enabled"
        set_vhost_paths "$server"
        for f in a.test_http.conf a.test_https.conf b.test_http.conf; do
            echo x > "$VHOSTS/avail/$f"
            [[ "$DISTRO" == debian ]] && ln -s "../avail/$f" "$VHOSTS/enabled/$f"
        done
        before=$(files)
        off="./avail/a.test_http.conf.disabled ./avail/a.test_https.conf.disabled ./avail/b.test_http.conf"
        [[ "$DISTRO" == debian ]] && off="./avail/a.test_http.conf ./avail/a.test_https.conf ./avail/b.test_http.conf ./enabled/b.test_http.conf"
        set_state up up up up
        if [[ "$server" == nginx ]]; then
            BAD=1 set_site off nginx a.test 2>/dev/null
            check "$DISTRO: bad config undoes off" "$before" "$(files)"
            check "$DISTRO: bad config is not reloaded" "" "$(calls)"
        fi
        set_site off "$server" a.test; check "$DISTRO $server: off" "$off" "$(files)"
        check "$DISTRO $server: only reloads" "reload:$server" "$(calls)"
        if [[ "$server" == nginx ]]; then
            BAD=1 set_site on nginx a.test 2>/dev/null
            check "$DISTRO: bad config undoes on" "$off" "$(files)"
        fi
        set_site on "$server" a.test;  check "$DISTRO $server: on" "$before" "$(files)"
    done
done

exit "${FAILED:-0}"
