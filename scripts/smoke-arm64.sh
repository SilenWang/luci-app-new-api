#!/bin/sh
# Smoke-test dist/new-api in an arm64 musl userspace.
#
# The host has no qemu-aarch64-static, so the arm64 execution comes from
# docker: binfmt/qemu on the container side runs the aarch64 binary (the host
# docker daemon has a local arm64 alpine image; `docker run --platform
# linux/arm64 alpine:3.20 uname -m` returns aarch64).
#
# Files get into the container with `docker cp` (streamed through the daemon
# API), NOT bind mounts: this build host's workspace path is not visible to
# the host docker daemon (it is a bind mount that only exists inside this
# runtime container), so -v mounts would come up empty.
#
# Alpine 3.20 aarch64 carries musl 1.2.5; the target firmware (OpenWrt 21.02
# aarch64_cortex-a53) has musl 1.1.24. The difference is irrelevant for a
# fully static binary, which links no libc at all (asserted via readelf in
# build:new-api). Override SMOKE_IMAGE=alpine:3.12 to match the firmware's
# musl 1.1.24 exactly (that image is also present locally).
#
# Usage: pixi run smoke-new-api   (or: scripts/smoke-arm64.sh)
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
. "$here/versions.sh"

bin="$root/dist/new-api"
[ -f "$bin" ] || { echo "no dist/new-api — run: pixi run build:new-api" >&2; exit 1; }

IMAGE="${SMOKE_IMAGE:-alpine:3.20}"

echo "==> image: $IMAGE (linux/arm64)"
echo "==> binary: $(sha256sum "$bin")"

cid=$(docker create --platform linux/arm64 --entrypoint /bin/sh "$IMAGE" /smoke-inside.sh)
trap 'docker rm "$cid" >/dev/null 2>&1 || true' EXIT

docker cp "$bin" "$cid:/usr/local/bin/new-api"
docker cp "$here/smoke-inside.sh" "$cid:/smoke-inside.sh"

echo "==> starting smoke in container $cid"
docker start -a "$cid"