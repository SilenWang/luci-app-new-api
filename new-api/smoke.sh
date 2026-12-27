#!/bin/sh
# Smoke-test the packaged new-api: unpack the ipk exactly the way opkg lays
# it out on the device, install that tree into an arm64 container, and walk
# the full service lifecycle the way the procd init script drives it.
#
# Same docker path as Stage 1's scripts/smoke-arm64.sh: binfmt/qemu gives the
# arm64 execution, files stream in with `docker cp` (bind mounts are not
# visible to the host daemon).  Alpine 3.20 carries musl 1.2.5; the device
# firmware has musl 1.1.24 -- irrelevant for a fully static binary, but
# override with SMOKE_IMAGE=alpine:3.12 to match the firmware exactly.
#
# Usage: ./smoke.sh [path/to/new-api.ipk]
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)

ipk=${1:-$root/dist/new-api_v1.0.0-rc.53-1_aarch64_cortex-a53.ipk}
[ -f "$ipk" ] || { echo "no such ipk: $ipk" >&2; exit 1; }

IMAGE="${SMOKE_IMAGE:-alpine:3.20}"

# Unpack the ipk member set, then the payload the way opkg would: data.tar.gz
# extracted into / leaves etc/ and opt/ next to the rest of the rootfs.
work="$root/build/smoke-new-api"
rm -rf "$work"
mkdir -p "$work/ipk" "$work/root"
tar xzf "$ipk" -C "$work/ipk"
tar xzf "$work/ipk/data.tar.gz" -C "$work/root"

echo "==> image:  $IMAGE (linux/arm64)"
echo "==> ipk:    $ipk"
echo "==> sha256: $(sha256sum "$ipk" | cut -d' ' -f1)"

cid=$(docker create --platform linux/arm64 --entrypoint /bin/sh "$IMAGE" /smoke-inside.sh)
trap 'docker rm "$cid" >/dev/null 2>&1 || true' EXIT INT TERM

docker cp "$work/root/." "$cid:/"
docker cp "$here/smoke-inside.sh" "$cid:/smoke-inside.sh"

echo "==> starting smoke in container $cid"
docker start -a "$cid"