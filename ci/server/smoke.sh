#!/usr/bin/env bash
# Install the built image from scratch on the CI machine and check that it works.
# Usage: smoke.sh WORKDIR IMAGE
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
cp "$here/compose.ci.yaml" "$1/compose.override.yaml"
cd "$1"
export CI_IMAGE=$2 COMPOSE_PROJECT_NAME=nivasky-ci
CI_SECRET=$(openssl rand -hex 32)
export CI_SECRET
finish() {
    status=$?
    if [[ $status != 0 ]]; then docker compose logs --tail 150 || true; fi
    docker compose down --volumes || true
    exit "$status"
}
trap finish EXIT
manage() {
    docker compose exec -T -u zulip zulip /home/zulip/deployments/current/manage.py "$@"
}
docker compose run --rm -T zulip app:init
docker compose up -d --wait --wait-timeout 600 zulip
docker compose exec -T zulip install -d -o zulip -g zulip -m 700 /data/nivasky-keys
manage encrypt_chats
docker compose restart zulip
docker compose up -d --wait --wait-timeout 600 zulip
manage create_realm NIVASKY admin@nivasky.test Admin
manage secure_realm -r '' --name NIVASKY
manage encrypt_chats --check
page=$(curl -fsS -H 'Host: nivasky.test' -H 'X-Forwarded-Proto: https' http://127.0.0.1:8095/login/)
grep -q '<title>[^<]*NIVASKY' <<<"$page"
echo "Trial installation works"
