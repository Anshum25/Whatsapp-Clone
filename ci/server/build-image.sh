#!/usr/bin/env bash
# Build the production image from the checked out commit. Usage: build-image.sh WORKDIR IMAGE
set -euo pipefail
work=$1 image=$2
# Reviewed revision of Zulip's official Docker setup; the live server uses the same one.
docker_zulip=46db2f810200479a835bc7f2b41beca5c993f71c
git init -q "$work"
git -C "$work" fetch -q --depth 1 https://github.com/zulip/docker-zulip.git "$docker_zulip"
git -C "$work" checkout -q FETCH_HEAD

# Zulip's build expects a repository with the web server at its root.
commit=$(git -c user.name=ci -c user.email=ci@localhost commit-tree \
    "$(git rev-parse HEAD:Zulip/web-server)" -m "NIVASKY $(git rev-parse HEAD)")
git branch -f server-deploy "$commit"
git bundle create "$work/nivasky.bundle" server-deploy
# shellcheck disable=SC2016
sed -i 's|^RUN git clone "\$ZULIP_GIT_URL" zulip|COPY --chown=zulip:zulip nivasky.bundle /tmp/nivasky.bundle\n&|' "$work/Dockerfile"
grep -q '^COPY .*nivasky.bundle' "$work/Dockerfile"

docker build --build-arg ZULIP_GIT_URL=/tmp/nivasky.bundle --build-arg ZULIP_GIT_REF=server-deploy \
    --tag "$image" "$work"
