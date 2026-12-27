#!/bin/sh
# Build dist/new-api: arm64 static binary with the web frontend embedded
# (go:embed web/dist). Mirrors the upstream Dockerfile build stages, with
# CGO_ENABLED=0 throughout (the SQLite driver github.com/glebarez/sqlite is
# pure Go), so the result is a fully static ELF with no PT_INTERP.
#
# Why the frontend build runs in docker (and via `docker build` + `docker cp`,
# not bind mounts): this build host runs inside a container whose root is an
# overlay mount while the workspace is an ext4 bind mount at a path that only
# exists inside this container. The host docker daemon therefore cannot see
# workspace paths (bind mounts resolve host-side and come up empty), and bun
# run natively here fails its cache renames with EXDEV across the two
# filesystems. `docker build` streams the context through the API and
# `docker cp` streams files back, so no host-visible path is ever needed.
# Docker is invoked from pixi tasks only — nothing is installed on the host.
#
# The Go backend cross-compiles natively in the pixi environment.
#
# Usage: pixi run build:new-api
set -eu

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
. "$here/versions.sh"

src="$root/build/src"
dist="$root/dist"

[ -f "$src/go.mod" ] || sh "$here/fetch-source.sh"

# Reproducible-build pin (used by Stage 2 archiving; exported here too so the
# whole pipeline sees one value).
export SOURCE_DATE_EPOCH

# ---- frontend (web/) in the upstream bun image -----------------------------
# Pinned to the exact image digest of the upstream Dockerfile's builder stage
# (oven/bun:1.4.4). This build host cannot reach registry-1.docker.io, so the
# default goes through the daocloud mirror (same digest); on hosts that can
# reach Docker Hub, override with:
#   BUN_IMAGE=oven/bun@sha256:1d22548f... pixi run build:new-api
BUN_IMAGE="${BUN_IMAGE:-docker.m.daocloud.io/oven/bun@sha256:1d22548f177f4ff38e0c15baa3c2c46c6c2060ba2d1bc573bb4720b407548f1d}"
WEB_TAG="${WEB_TAG:-luci-app-new-api-webbuild:latest}"

# docker buildx keeps activity/state under $DOCKER_CONFIG; point it inside the
# workspace so nothing needs writes to $HOME.
export DOCKER_CONFIG="${DOCKER_CONFIG:-$root/build/docker-config}"
mkdir -p "$DOCKER_CONFIG"

echo "==> frontend: bun install + bun run build (docker build: $BUN_IMAGE)"
# The version string differs from the Dockerfile's `cat VERSION`: the in-tree
# VERSION file is empty at this tag, so we pass the tag itself — the value
# upstream release.yml uses.
docker build -t "$WEB_TAG" -f - \
	--build-arg "BUN_IMAGE=$BUN_IMAGE" \
	--build-arg "VITE_REACT_APP_VERSION=$NEW_API_VERSION" \
	--build-arg "HOST_UID=$(id -u)" \
	--build-arg "HOST_GID=$(id -g)" \
	"$src/web" <<'DOCKERFILE'
ARG BUN_IMAGE
FROM ${BUN_IMAGE}
ARG VITE_REACT_APP_VERSION
ARG HOST_UID
ARG HOST_GID
WORKDIR /build
COPY . .
RUN bun install --frozen-lockfile \
	&& DISABLE_ESLINT_PLUGIN=true VITE_REACT_APP_VERSION="${VITE_REACT_APP_VERSION}" bun run build \
	&& chown -R "${HOST_UID}:${HOST_GID}" /build/dist
DOCKERFILE

# Pull web/dist back out through the API (no bind mounts involved).
cid=$(docker create "$WEB_TAG")
rm -rf "$root/build/web-dist"
docker cp "$cid:/build/dist" "$root/build/web-dist"
docker rm "$cid" >/dev/null
[ -f "$root/build/web-dist/index.html" ] || { echo "FAIL: web/dist not produced" >&2; exit 1; }
rm -rf "$src/web/dist"
cp -a "$root/build/web-dist" "$src/web/dist"

# ---- backend (Go, cross-compiled to linux/arm64) ---------------------------
echo "==> backend: go build GOOS=linux GOARCH=arm64 CGO_ENABLED=0"
cd "$src"
export CGO_ENABLED=0
export GOOS=linux
export GOARCH=arm64
# Keep every tool cache inside the workspace (no writes to $HOME).
export XDG_CACHE_HOME="$root/build/cache"
export GOMODCACHE="$root/build/gomodcache"
export GOCACHE="$root/build/gocache"
export GOTMPDIR="$root/build/gotmp"
mkdir -p "$XDG_CACHE_HOME" "$GOMODCACHE" "$GOCACHE" "$GOTMPDIR"
# Never fetch a different toolchain: the pixi go must satisfy go.mod itself.
export GOTOOLCHAIN=local
# No VCS stamping (build/src has no .git by design).
export GOFLAGS="-buildvcs=false"

mkdir -p "$dist"
# -trimpath: keep machine-local build paths out of the shipped binary
# (the one deliberate deviation from the upstream Dockerfile build flags).
go build -trimpath \
	-ldflags "-s -w -X '${GO_MODULE}/common.Version=${NEW_API_VERSION}'" \
	-o "$dist/new-api" .

echo "==> done"
ls -l "$dist/new-api"
sha256sum "$dist/new-api"

# Static-link verification (the host has no `file`; pixi ships binutils, and
# this script runs inside the pixi environment). A PT_INTERP segment or any
# NEEDED entry would mean the binary is not self-contained.
echo "==> verify: static ELF (no PT_INTERP, no NEEDED)"
if readelf -lW "$dist/new-api" | grep -q 'INTERP'; then
	echo "FAIL: PT_INTERP segment present — not static" >&2
	exit 1
fi
if readelf -dW "$dist/new-api" | grep -q 'NEEDED'; then
	echo "FAIL: NEEDED entries present — not static" >&2
	exit 1
fi
echo "  readelf: no PT_INTERP, no dynamic NEEDED — fully static"