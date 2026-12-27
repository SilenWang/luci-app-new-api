#!/bin/sh
# Download the pinned upstream tarball, verify its sha256, and extract it
# into build/src (fresh every run, so stale files never leak into a build).
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
. "$here/versions.sh"

dl="$root/build/dl"
src="$root/build/src"
tarball="$dl/new-api-$UPSTREAM_TAG.tar.gz"

mkdir -p "$dl"
if [ ! -f "$tarball" ] || ! echo "$TARBALL_SHA256  $tarball" | sha256sum -c - >/dev/null 2>&1; then
	echo "fetching $TARBALL_URL"
	curl -fsSL --retry 3 --retry-delay 2 -o "$tarball.part" "$TARBALL_URL"
	echo "$TARBALL_SHA256  $tarball.part" | sha256sum -c -
	mv "$tarball.part" "$tarball"
else
	echo "tarball cached: $tarball (sha256 verified)"
fi

rm -rf "$src"
mkdir -p "$src"
tar -xzf "$tarball" -C "$src" --strip-components=1

echo "source extracted: $src"
echo "  tag:    $UPSTREAM_TAG"
echo "  commit: $UPSTREAM_COMMIT"
echo "  sha256: $TARBALL_SHA256"