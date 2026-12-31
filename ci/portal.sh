#!/usr/bin/env bash
set -euo pipefail
umask 077
cd "$HOME/zulip"
source .venv/bin/activate
export NIVASKY_TLS_DIR="$HOME/.config/nivasky/tls" EXTERNAL_HOST=192.168.0.108:9443
root="$HOME/.local/share/nivasky"
mkdir -p "$root/android" "$root/deploy"
exec 9>"$root/deploy/lock"
flock -n 9
base=663b290760b11bdf6ba269b97e4e7e4bd1f42b08
if [[ -f $root/deploy/current ]]; then read -r base < "$root/deploy/current"; fi
if [[ $1 == revision ]]; then echo "$base"; exit; fi
[[ $1 == "$base" && $2 =~ ^[0-9a-f]{40}$ ]]
target=$2
input=$3
patch="$input/portal.patch"
pidfile=var/run/run_dev.pid
health() {
    curl --max-time 6 --cacert "$NIVASKY_TLS_DIR/portal.pem" -fsS "https://$EXTERNAL_HOST/login/" -o /dev/null
}
start() {
    [[ ! -e $pidfile ]] || return 1
    if pgrep -u nivasky -f '^python3 /home/nivasky/zulip/tools/run-dev |[m]anage.py (process_queue|runtornado|rundjangoserver)' >/dev/null; then return 1; fi
    nohup ./tools/run-dev --interface=192.168.0.108 9>&- </dev/null >>var/log/nivasky-tls.log 2>&1 &
    local server=$!
    for i in {1..120}; do
        kill -0 "$server" || return 1
        if health 2>/dev/null; then return 0; fi
        sleep 1
    done
    return 1
}
health
install -m 600 "$input/signed.apk" "$root/android/incoming"
if [[ -s $patch ]]; then
    git apply --check "$patch"
    backup=$(mktemp -d "$root/deploy/backup.XXXXXXXX")
    echo "Backup $backup"
    cp "$patch" "$backup/portal.patch"
    pid=$(cat "$pidfile")
    [[ $pid =~ ^[0-9]+$ ]]
    [[ $(ps -p "$pid" -o args=) == "python3 $HOME/zulip/tools/run-dev --interface=192.168.0.108" ]]
    kill -TERM "$pid"
    for i in {1..120}; do
        if ! kill -0 "$pid" 2>/dev/null; then break; fi
        sleep 1
    done
    if kill -0 "$pid" 2>/dev/null || [[ -e $pidfile ]]; then exit 1; fi
    applied=false
    recover() {
        if $applied; then git apply -R "$backup/portal.patch"; fi
        start
    }
    trap recover EXIT
    pg_dump -Fc zulip -f "$backup/zulip.dump"
    git apply "$backup/portal.patch"
    applied=true
    ./manage.py check
    TZ=UTC node web/tests/lib/index.cjs "$PWD/web/tests/nivasky_channels_data.test.cjs" "$PWD/web/tests/nivasky_meetings_data.test.cjs"
    ./manage.py migrate --plan > "$backup/plan"
    cat "$backup/plan"
    if grep -E '^[[:alnum:]_]+\.[0-9]+' "$backup/plan" | grep -Ev '^zerver\.(0828_stream_is_broadcast|0829_meetings)$'; then
        echo "Review new migrations before deploying" >&2
        exit 1
    fi
    ./manage.py migrate --noinput
    trap - EXIT
    start
fi
health
mv -f "$root/android/incoming" "$root/android/NIVASKY.apk"
echo "$target" > "$root/deploy/next"
mv -f "$root/deploy/next" "$root/deploy/current"
echo "Published $target"
