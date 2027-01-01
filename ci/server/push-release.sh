#!/usr/bin/env bash
# Send the tested image and Android app from GitHub Actions to the live server
# and switch to them. Usage: push-release.sh APPDIR
set -euo pipefail
app=$1
umask 077
for name in SSH_PRIVATE_KEY SSH_KNOWN_HOSTS SSH_HOST SSH_PORT SSH_USER APP_DOMAIN GITHUB_SHA RUNNER_TEMP; do
    [[ -n ${!name:-} ]] || { echo "::error::$name is not set in the repository's Actions settings"; exit 1; }
done
[[ $APP_DOMAIN =~ ^[a-z0-9.-]+$ ]] || { echo "::error::APP_DOMAIN is not a domain"; exit 1; }
here=$(cd "$(dirname "$0")" && pwd)
# The runner is thrown away after the job, and these files with it.
key=$RUNNER_TEMP/deploy-key hosts=$RUNNER_TEMP/known-hosts
tr -d '\r' <<<"$SSH_PRIVATE_KEY" >"$key"
tr -d '\r' <<<"$SSH_KNOWN_HOSTS" >"$hosts"
unset SSH_PRIVATE_KEY
remote() {
    ssh -i "$key" -p "$SSH_PORT" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=20 \
        -o ServerAliveInterval=30 -o StrictHostKeyChecking=yes -o UserKnownHostsFile="$hosts" \
        "$SSH_USER@$SSH_HOST" "$@"
}
remote "bash -s -- check $APP_DOMAIN" <"$here/deploy.sh"
docker save "econncet-zulip:$GITHUB_SHA" | zstd -T0 -q | remote "zstd -dq | docker load"
remote "bash -s -- release $APP_DOMAIN $GITHUB_SHA" <"$here/deploy.sh"
# The app goes last, so that it never expects a newer server than the live one.
for file in NIVASKY.apk apksigner.jar; do
    remote "umask 077 && mkdir -p ~/econncet/apk/incoming && cat > ~/econncet/apk/incoming/$file" <"$app/$file"
done
remote "bash -s -- app $APP_DOMAIN" <"$here/deploy.sh"
curl -fsS --retry 5 --retry-all-errors --max-time 20 -o /dev/null "https://$APP_DOMAIN/login/"
echo "https://$APP_DOMAIN/ is running $GITHUB_SHA"
