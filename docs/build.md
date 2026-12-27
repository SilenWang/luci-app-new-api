# Building new-api for OpenWrt (arm64 / musl)

The pixi-first pipeline of the OpenWrt port: it turns the pinned upstream
`QuantumNous/new-api` release into a **fully static, arm64 ELF with the web
frontend embedded** (Stage 1, SIL-1399), packages it into a service ipk for
OpenWrt 21.02 / `aarch64_cortex-a53` (musl 1.1.24, photonicat; Stage 2,
SIL-1401), and builds the dual-stack LuCI shell ipk on top (Stage 3,
SIL-1400, see below).

Everything below is reproducible from a clean checkout with only `pixi` and a
docker daemon installed on the host. Nothing is installed globally.

## Upstream pin

Single source of truth: `scripts/versions.sh`.

| item | value |
| --- | --- |
| repo | `QuantumNous/new-api` |
| tag | `v1.0.0-rc.53` |
| commit | `0143253591179419b6a1a374ee8e350018dd6c66` |
| tarball sha256 | `313db893ea5a43d42d155f765c466ac3b66a5d2e503fe550b1fbb67cae64304b` |
| `SOURCE_DATE_EPOCH` | `1797521644` (committer date of the pin commit, 2026-12-17T15:34:04Z) |

`scripts/fetch-source.sh` downloads the tag tarball, verifies it against
`TARBALL_SHA256`, and extracts it fresh into `build/src` every run, so stale
files can never leak into a build. `SOURCE_DATE_EPOCH` is fixed so downstream
archiving (Stage 2 ipk) is reproducible; it is exported by the build script.

The version string baked into the binary (`-X common.Version`) and passed to
the frontend as `VITE_REACT_APP_VERSION` is the tag itself: the in-tree
`VERSION` file is empty at this tag, and the tag value is what upstream's own
`release.yml` uses.

## Toolchain (all via pixi)

Declared in `pixi.toml`; resolved in `pixi.lock` (committed):

- `go >=1.26.12,<2` (conda-forge) — must satisfy the upstream `go.mod`
  directive (`go 1.26.12`). The build sets `GOTOOLCHAIN=local`, so no other
  toolchain is ever downloaded.
- `bun >=1.4.4,<2` — declared for completeness; the actual frontend build runs
  inside the upstream-pinned bun docker image (below).
- `binutils` — `readelf`, used to verify the static-link claim (no
  `PT_INTERP`, no `NEEDED`).
- `make 4.*` — drives the per-package ipk builds and the top-level
  `verify`/`smoke` loops, mirroring the `luci-app-uptimekuma` layout; the
  vendored `scripts/opkg-build` itself is pure sh.
- `nodejs >=20,<25` (Stage 3) — `verify.sh` parses menu.d/acl.d with
  `JSON.parse`, runs `node --check` on the JS view, and asserts the rpcd ACL
  scopes with a node script.
- `python >=3.10,<3.15` (Stage 3) — `tools/po2lmo.py` compiles and
  validates the zh-cn catalog.
- `lua 5.4.*` (Stage 3) — `tools/render-lua-view.lua` renders the legacy Lua
  view offline (mini luci.template engine + stubs); the host image has no lua
  at all, so it is declared here rather than assumed.
- docker — host daemon, invoked from pixi tasks only.

## pixi tasks

| task | what it does |
| --- | --- |
| `pixi run fetch-source` | download + sha256-verify + extract pinned source into `build/src` |
| `pixi run build:new-api` | frontend (bun in docker) + backend (go cross-compile) → `dist/new-api` |
| `pixi run build` | `make`: the binary above + **both** ipks (`new-api/`, `luci-app-new-api/`) → `dist/` |
| `pixi run verify` | `make verify`: per-package ipk structure/control/payload checks; for `luci-app-new-api` also menu/acl JSON, JS syntax, shell `sh -n`, po/lmo/msgid consistency, Lua view render harness |
| `pixi run smoke` | `make smoke`: Stage 1 binary smoke, then the per-package smokes (new-api ipk lifecycle in an arm64 container; luci-app-new-api is text-only → no-op) |
| `pixi run smoke-new-api` | Stage 1 binary-only smoke test in a docker alpine container |
| `pixi run clean` | `chmod -R u+w build 2>/dev/null; rm -rf build dist` — the chmod first because the go module cache lands 0555 dirs under `build/gomodcache` and `rm` cannot empty a read-only directory (Stage 2 audit finding; without it `clean` exited 1 after a successful build) |

The top-level `Makefile` mirrors these tasks (`make`, `make verify`,
`make smoke`, `make clean`, `make distclean`) and loops over
`PACKAGES := new-api luci-app-new-api`; each package directory has its own
`Makefile` with `all`/`verify`/`smoke`/`clean` targets.

## Why the frontend build goes through docker — and through the daocloud mirror

Two environment quirks of the build host shape `scripts/build-new-api.sh`:

1. **Why docker at all, and why `docker build` + `docker cp` instead of bind
   mounts:** this build host itself runs inside a container whose root is an
   overlay mount, while the workspace is an ext4 bind mount at a path that only
   exists inside this container. The *host* docker daemon therefore cannot see
   workspace paths — a `-v` bind mount resolves host-side and comes up empty —
   and running bun natively here fails its cache renames with `EXDEV` across
   the two filesystems. `docker build` streams the build context through the
   daemon API and `docker cp` streams files back, so no host-visible path is
   ever needed. The same reasoning applies to the smoke test
   (`scripts/smoke-arm64.sh` copies the binary in with `docker cp`).
2. **Why the daocloud mirror:** the host cannot reach `registry-1.docker.io`.
   The default `BUN_IMAGE` is therefore
   `docker.m.daocloud.io/oven/bun@sha256:1d22548f177f4ff38e0c15baa3c2c46c6c2060ba2d1bc573bb4720b407548f1d`
   — the *same image digest* as the builder stage of the upstream Dockerfile
   (`oven/bun:1.4.4`), just fetched through a mirror the host can reach. On a
   host that can reach Docker Hub directly, override it:
   `BUN_IMAGE=oven/bun@sha256:1d22548f... pixi run build:new-api`.

## What `build:new-api` does

1. `fetch-source.sh` unless `build/src` is already there.
2. **Frontend (`web/`)** in the pinned bun image: `bun install
   --frozen-lockfile` then
   `DISABLE_ESLINT_PLUGIN=true VITE_REACT_APP_VERSION=<tag> bun run build`
   (same env the upstream Dockerfile uses); `web/dist` is copied back out to
   `build/web-dist` and into the source tree for embedding.
3. **Backend** cross-compiles natively in the pixi environment:
   `CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go build -trimpath
   -ldflags "-s -w -X github.com/QuantumNous/new-api/common.Version=<tag>"`.
   The SQLite driver (`github.com/glebarez/sqlite`) is pure Go, so `CGO_ENABLED=0`
   yields a fully static ELF. All tool caches (`GOCACHE`, `GOMODCACHE`, …) are
   kept inside `build/`, and `GOFLAGS=-buildvcs=false` because `build/src` has
   no `.git` by design.
4. `-trimpath` is the only flag deviation from the upstream Dockerfile, keeping
   machine-local build paths out of the shipped binary. The upstream
   `ENV GOEXPERIMENT=greenteagc` is already the default in the pixi go 1.27.5
   (`go env GOEXPERIMENT` prints empty; `GOEXPERIMENT=nogreenteagc` would also
   be acceptable), so it is not passed explicitly — behavior is equivalent and
   the build script needs no change.

## Smoke test (arm64 musl)

`pixi run smoke-new-api` runs `dist/new-api` under qemu (docker binfmt) in an
alpine aarch64 container with `PORT=3000 HOST=0.0.0.0 SQLITE_PATH=/tmp/one-api.db`,
cwd in a data directory, exactly the way the Stage 2 ipk will run it. It asserts:
process stays up, no fatal/panic in the log, `GET /api/status` and `GET /`
answer, and the SQLite file is created.

Default image is `alpine:3.20` (musl 1.2.5). The target firmware (OpenWrt
21.02 `aarch64_cortex-a53`) carries musl 1.1.24; to match it exactly:

```sh
SMOKE_IMAGE=alpine:3.12 pixi run smoke-new-api
```

For a fully static binary the musl version is irrelevant (no libc is linked
at all — see the verification below), but the 3.12 round was run anyway to
prove it on the firmware's exact userspace.

## Verifying the static-link claim

The host has no `file`/`readelf`, so use the pixi-provided binutils:

```sh
pixi run -- readelf -lW dist/new-api   # no PT_INTERP segment
pixi run -- readelf -dW dist/new-api   # no NEEDED entries (dynamic section empty of libs)
```

Expected: `readelf -lW` prints the program headers (3 LOAD segments for this
binary) with **no INTERP line**, and `readelf -dW` prints `There is no
dynamic section in this file.` — i.e. the binary loads no interpreter and
links no shared libraries, glibc or musl alike.

## Stage 2: ipk packaging (SIL-1401)

`new-api/` turns `dist/new-api` into
`dist/new-api_v1.0.0-rc.53-1_aarch64_cortex-a53.ipk` — same packaging recipe as
`luci-app-uptimekuma/uptime-kuma`: gzip-tar outer container via the vendored
`scripts/opkg-build -c`, standalone `CONTROL/conffiles`, fixed
`SOURCE_DATE_EPOCH=1797521644`, executable `postinst`/`prerm`. Payload is
exactly three files (`/opt/new-api/new-api`, `/etc/init.d/new-api`,
`/etc/config/new-api`); the data dir is created by the init at start and never
shipped. Service wiring (procd without `cwd`, one `procd_set_param env`,
uci → env mapping) is documented in [new-api.md](new-api.md).

```sh
pixi run build     # binary + ipk
pixi run verify    # structure/control/payload/static-ELF checks → OK
pixi run smoke     # unpack the ipk, install per its layout, run in arm64 docker
```

Reproducibility: independent `pixi run build` runs produced byte-identical
`dist/new-api` (sha256 `7ed88370…`, the Stage 1 pin — re-verified at the
Stage 3 closeout) and byte-identical ipks (a `make distclean` + full
`pixi run build` reproduced all three sha256 values — binary and both ipks —
exactly). Note the Stage 2 audit
required trailing newlines on `new-api.config`/`postinst`/`prerm`; that
changed the service ipk bytes after the original Stage 2 record, so the
current sha256 is `74910f7c…` (see Verified artifacts below). The ipk smoke
reuses the Stage 1 arm64 musl docker path, but installs the
**unpacked ipk file layout** (`/opt/new-api/...`) instead of just executing the
binary: `new-api/smoke.sh` + `new-api/smoke-inside.sh` assert HTTP 200 on
`/api/status` and `/`, SQLite (+WAL) creation, a clean `oneapi-*.log`,
SIGTERM → rc 0, and a restart with data retained. Both `alpine:3.20` and
`SMOKE_IMAGE=alpine:3.12` (firmware musl 1.1.24) pass.

## Stage 3: dual-stack LuCI shell (SIL-1400)

`luci-app-new-api/` builds `dist/luci-app-new-api_1.0.0_all.ipk` —
`Architecture: all`, `Depends: luci-base`, same gzip-tar packaging recipe
(vendored `scripts/opkg-build -c`, fixed `SOURCE_DATE_EPOCH`). One package
ships both LuCI stacks so any 21.02-era firmware renders the page natively:

- **new JS LuCI**: `htdocs/luci-static/resources/view/new-api/overview.js` +
  `root/usr/share/luci/menu.d/luci-app-new-api.json` +
  `root/usr/share/rpcd/acl.d/luci-app-new-api.json`.
- **legacy Lua LuCI**: `root/usr/lib/lua/luci/controller/new-api.lua` +
  `root/usr/lib/lua/luci/view/new-api/overview.htm` +
  compiled `root/usr/lib/lua/luci/i18n/luci-app-new-api.zh-cn.lmo`.

Both register the same menu path `admin/services/new-api` (Services → New
API). Capabilities: status (PID/listen addr/data dir), start/stop/restart,
edit port/listen addr/data dir + apply (single-cursor uci commit + service
restart + `sync-firewall` follows `firewall.new_api.dest_port`), log tail via
`logread`, open-panel link, zh-cn translation (53 msgids / 52 catalog
entries; identity translation skipped by po2lmo convention).

`rpcd-mod-file` is deliberately **not** a hard `Depends` (vendor firmware has
no usable opkg feed); `verify.sh` asserts its absence from the control file
and the README documents it as a prerequisite for the control/log buttons.

Offline verification (no device): `verify.sh` runs JSON/syntax/require/
sh -n/i18n/render/ipk-semantics assertions (33 checks), and
`tools/render-lua-view.lua` renders the Lua view in three scenarios
(running, stopped+message, stopped+validation-error) against stubbed
luci.http/uci/util/sys — with `luci.controller.new-api` stubbed to `error()`
so the view can never require the controller. See
[testing.md](testing.md) for the full acceptance record.

## Reproducing from scratch

Requirements: `pixi`, a docker daemon with arm64/binfmt support (qemu),
network access to github.com and the daocloud mirror (or Docker Hub with the
`BUN_IMAGE` override).

```sh
pixi install
pixi run fetch-source
pixi run build                # binary + ipk; ~30 min on the reference host cold
pixi run verify
pixi run smoke
SMOKE_IMAGE=alpine:3.12 pixi run smoke
pixi run -- readelf -lW dist/new-api | grep -c INTERP   # expect 0
pixi run -- readelf -dW dist/new-api | grep -c NEEDED   # expect 0
```

## Verified artifacts (this repo)

Stage 1 (`dist/new-api`, rebuilt identically again at the Stage 3 closeout):

- 137,363,616 bytes, sha256
  `7ed8837029c1ef8c007f9f0b15e0f894dabdc1589919cca73b40da2238404e62`
- static: no `PT_INTERP`, no `NEEDED` (readelf, see above)
- smoke: `alpine:3.20` (musl 1.2.5) and `alpine:3.12` (musl 1.1.24), both
  exit 0 — `/api/status` and `/` → HTTP 200 in ~5 s, `/tmp/one-api.db`
  created, no fatal/panic in the log.

Stage 2 (`dist/new-api_v1.0.0-rc.53-1_aarch64_cortex-a53.ipk`):

- 41,794,341 bytes, sha256
  `74910f7caaed552dadaa3d8d278d5ceea59f6d3eec90d6a15114f4ee687cb1c3`;
  unpacked 134,180 KiB, `Depends:` empty, `conffiles` = `/etc/config/new-api`
  - supersedes the Stage 2 record 41,792,556 B /
    `4ac1561df31036b0d33c7fb0c8c0f1f608e1573510f462a252493425f78baa30`,
    which predates the audit-required trailing-newline fix on
    `new-api.config`/`postinst`/`prerm`; the embedded binary is unchanged
- clean full rebuild → identical sha256
- `pixi run verify` exit 0; `pixi run smoke` exit 0 on both `alpine:3.20` and
  `alpine:3.12` (ipk layout installed, full start/stop/restart lifecycle)

Stage 3 (`dist/luci-app-new-api_1.0.0_all.ipk`):

- 12,965 bytes, sha256
  `0bac3b354f0f770d2ab3e3af514156985dbd02b6c0bf06f8342f91f5291c0f75`;
  8 payload files, `Architecture: all`, `Depends: luci-base`
- clean full rebuild → identical sha256
- `pixi run verify` exit 0 (33 assertions incl. render harness and i18n
  consistency); smoke is a text-only no-op — see [testing.md](testing.md)