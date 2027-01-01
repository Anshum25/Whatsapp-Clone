#!/usr/bin/env bash
# Runs on the live server, sent there by GitHub Actions:
#   deploy.sh check DOMAIN          is there room, and is NIVASKY healthy?
#   deploy.sh release DOMAIN SHA    switch to the loaded image econncet-zulip:SHA
#   deploy.sh app DOMAIN            sign the uploaded Android app and offer it for download
# Touches only the NIVASKY container. Other sites, nginx and the chat keys are left alone.
set -euo pipefail
umask 077

image=econncet-zulip
home=$HOME/econncet
backups=$home/nivasky-backups

# Phones only accept an update signed with the same key as the installed app.
app_signer=0a7944f2b324ac18ef10fb960e6663e098f0b7d60f99aee80cc823184e0d740b
# Java, only used to sign: eclipse-temurin:17-jre-alpine
java_image=eclipse-temurin@sha256:2b4113ae80e31f103b284dd3bc3e008add670cf8555417b5b289fa1128f2f0a3

fail() { echo "STOP: $*" >&2; exit 1; }

healthy() {
    local page
    page=$(curl -fsS --max-time 20 -H "Host: $domain" -H 'X-Forwarded-Proto: https' \
        http://127.0.0.1:8095/login/) && grep -q '<title>[^<]*NIVASKY' <<<"$page"
}

encrypted() {
    docker compose exec -T -u zulip zulip /home/zulip/deployments/current/manage.py encrypt_chats --check
}

start() {
    # Only the app is replaced. The database and the other services keep running.
    docker compose up -d --no-deps --no-build --pull never --wait --wait-timeout 900 zulip
}

go_back() {
    trap - EXIT
    echo "The new version failed. Starting the previous one again." >&2
    docker compose logs --no-log-prefix --tail 80 zulip >&2 || true
    docker tag "$old" "$image:latest" || true
    if start && healthy; then
        echo "The previous version is running. Database backup from before this release: $backup" >&2
    else
        echo "THE PREVIOUS VERSION DID NOT START. NIVASKY IS DOWN. Database backup: $backup" >&2
    fi
    exit 1
}

check() {
    local free
    free=$(df -Pm "$(docker info -f '{{.DockerRootDir}}')" | awk 'NR==2{print $4}')
    [[ $free -ge 12000 ]] || fail "only $free MB of disk is free, 12000 MB is needed"
    healthy || fail "the live version is not healthy; fix it before releasing"
    echo "Ready. $free MB free."
}

release() {
    local sha=$1 tag name
    [[ $sha =~ ^[0-9a-f]{40}$ ]] || fail "invalid commit"
    docker image inspect "$image:$sha" >/dev/null || fail "the new image is missing"
    healthy || fail "the live version is not healthy; fix it before releasing"
    old=$(docker inspect --format '{{.Image}}' "$(docker compose ps -q zulip)")
    [[ $old == sha256:* ]] || fail "cannot tell which version is running"

    mkdir -p "$backups"
    backup=$backups/$(date -u +%Y%m%d-%H%M%S)-${sha:0:7}.dump
    docker compose exec -T database pg_dump -U zulip -Fc zulip >"$backup.part"
    docker compose exec -T database pg_restore --list <"$backup.part" >/dev/null || fail "the backup is unreadable"
    mv "$backup.part" "$backup"
    echo "Database backup: $backup"

    docker tag "$old" "$image:previous"
    trap go_back EXIT
    docker tag "$image:$sha" "$image:latest"
    start
    healthy
    encrypted
    trap - EXIT
    echo "$sha" >"$home/deployed-commit"
    echo "Released $sha"

    # Keep this version and the one before it, and the ten newest backups.
    docker images "$image" --format '{{.Tag}}' | while read -r tag; do
        if [[ $tag =~ ^[0-9a-f]{40}$ && $tag != "$sha" ]]; then
            docker rmi "$image:$tag" >/dev/null || true
        fi
    done
    find "$backups" -maxdepth 1 -name '*.dump' -printf '%f\n' | sort -r | tail -n +11 |
        while read -r name; do rm -f -- "${backups:?}/${name:?}"; done
}

app() {
    local work=$home/apk/incoming signer
    [[ -s $work/NIVASKY.apk && -s $work/apksigner.jar ]] || fail "the Android app was not uploaded"
    # No network, and the passwords never appear in a command line.
    signer=$(docker run --rm --network none --user "$(id -u):$(id -g)" \
        -v "$home/apk/signing:/signing:ro" -v "$work:/work" --entrypoint sh "$java_image" -euc '
            value() { sed -n "s/^$1=//p" /signing/release-keystore.properties; }
            STORE_PASS=$(value storePassword) KEY_PASS=$(value keyPassword)
            export STORE_PASS KEY_PASS
            java -jar /work/apksigner.jar sign --ks /signing/release.keystore \
                --ks-key-alias "$(value keyAlias)" --ks-pass env:STORE_PASS --key-pass env:KEY_PASS \
                --out /work/signed.apk /work/NIVASKY.apk
            java -jar /work/apksigner.jar verify --print-certs /work/signed.apk')
    grep -q "certificate SHA-256 digest: $app_signer" <<<"$signer" || fail "the app has the wrong signature"

    docker compose exec -T zulip install -d -o zulip -g zulip -m 755 /data/nivasky-android
    docker compose exec -T zulip sh -euc '
        cat > /data/nivasky-android/new.apk
        chown zulip:zulip /data/nivasky-android/new.apk
        chmod 644 /data/nivasky-android/new.apk
        mv /data/nivasky-android/new.apk /data/nivasky-android/NIVASKY.apk' <"$work/signed.apk"
    rm -f -- "${work:?}/NIVASKY.apk" "${work:?}/signed.apk" "${work:?}/signed.apk.idsig" "${work:?}/apksigner.jar"
    echo "The Android app is ready at https://$domain/downloads/android/"
}

main() {
    cd "$home/docker"
    domain=$2
    [[ $domain =~ ^[a-z0-9.-]+$ ]] || fail "invalid domain"
    exec 9>"$home/.deploy-lock"
    flock -n 9 || fail "another release is running"
    case $1 in
        check) check ;;
        release) release "$3" ;;
        app) app ;;
        *) fail "unknown command" ;;
    esac
}

# Bash reads this script from standard input, so nothing in it may read from there.
main "$@" </dev/null
