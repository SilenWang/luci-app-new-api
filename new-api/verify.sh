#!/bin/sh
# Sanity-check one built new-api ipk: structure, control fields, payload
# layout and modes, procd script shape, and the identity/staticness of the
# binary that went into it.
#
# Usage: ./verify.sh <path-to.ipk>
set -eu

ipk=${1:?usage: verify.sh <path-to.ipk>}
[ -f "$ipk" ] || { echo "no such file: $ipk" >&2; exit 1; }

abs_ipk=$(cd "$(dirname "$ipk")" && pwd)/$(basename "$ipk")
# Resolve the script's own directory BEFORE cd-ing into the temp dir below:
# $0 is relative when make invokes us.
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"

fail() { echo "FAIL: $*" >&2; exit 1; }

# The device opkg (1bf042dd, 2021-06-13) only reads gzip-tar ipks: an `ar`
# outer container is rejected as "Malformed" (small packages) or crashes it
# with SIGSEGV (large ones). Fail here rather than on the device.
[ "$(head -c 7 "$abs_ipk")" != '!<arch>' ] || fail 'ar outer container: rebuild with opkg-build -c'
tar xzf "$abs_ipk"
[ -f debian-binary ] || fail 'debian-binary missing'
[ -f control.tar.gz ] || fail 'control.tar.gz missing'
[ -f data.tar.gz ] || fail 'data.tar.gz missing'

mkdir ctl
tar xzf control.tar.gz -C ctl
grep -qx 'Package: new-api' ctl/control || fail 'Package field wrong'
grep -qx 'Version: v1.0.0-rc.53-1' ctl/control || fail 'Version field wrong'
grep -qx 'Architecture: aarch64_cortex-a53' ctl/control || fail 'Architecture field wrong'
# The binary is static (CGO off, pure-Go SQLite): no runtime package may be
# claimed, and none may be needed.
grep -qx 'Depends:' ctl/control || fail 'Depends field missing (static binary: must be empty)'
grep -qx '/etc/config/new-api' ctl/conffiles || fail 'CONTROL/conffiles entry missing'
if grep -q '^Conffiles:' ctl/control; then fail 'Conffiles must not live in control (opkg 0.4 rejects it)'; fi
[ -x ctl/postinst ] || fail 'CONTROL/postinst missing or not executable'
[ -x ctl/prerm ] || fail 'CONTROL/prerm missing or not executable'

tar tzf data.tar.gz > filelist.txt
need() { grep -qx "./$1" filelist.txt || fail "$1 missing"; }
need opt/new-api/new-api
need etc/init.d/new-api
need etc/config/new-api
# Exactly three regular files ship: no data dir, no docs, no stray files.
files=$(grep -cv '/$' filelist.txt)
[ "$files" -eq 3 ] || fail "payload has $files regular files, want 3"

mkdir root
tar xzf data.tar.gz -C root

[ "$(stat -c %a root/opt/new-api/new-api)" = 755 ] || fail 'binary mode is not 0755'
[ "$(stat -c %a root/etc/init.d/new-api)" = 755 ] || fail 'init script mode is not 0755'
[ "$(stat -c %a root/etc/config/new-api)" = 644 ] || fail 'uci config mode is not 0644'
sh -n root/etc/init.d/new-api || fail 'init script fails sh -n'
grep -q 'cd $data_dir && exec $PROG --log-dir $log_dir' root/etc/init.d/new-api \
	|| fail 'init does not cd into data_dir before exec'
if grep -q 'procd_set_param cwd' root/etc/init.d/new-api; then
	fail 'procd 21.02 has no cwd parameter'
fi

grep -q "option enabled '1'" root/etc/config/new-api || fail 'uci enabled default wrong'
grep -q "option host '0.0.0.0'" root/etc/config/new-api || fail 'uci host default wrong'
grep -q "option port '3000'" root/etc/config/new-api || fail 'uci port default wrong'
grep -q "option data_dir '/opt/new-api/data'" root/etc/config/new-api || fail 'uci data_dir default wrong'
grep -q "option log_dir '/opt/new-api/data/logs'" root/etc/config/new-api || fail 'uci log_dir default wrong'
grep -q "option sql_dsn ''" root/etc/config/new-api || fail 'uci sql_dsn default wrong'
grep -q "option session_secret ''" root/etc/config/new-api || fail 'uci session_secret default wrong'

# The payload binary must be the Stage 1 artifact: aarch64, fully static, and
# byte-identical to dist/new-api (pinned in docs/build.md).
bin=root/opt/new-api/new-api
if [ -f "$here/../dist/new-api" ]; then
	echo "$(sha256sum "$here/../dist/new-api" | cut -d' ' -f1)  $bin" \
		| sha256sum -c - >/dev/null || fail 'payload binary differs from dist/new-api'
else
	echo 'note: dist/new-api not present; skipped binary identity check'
fi
if command -v readelf >/dev/null 2>&1; then
	readelf -h "$bin" | grep -q 'AArch64' || fail 'binary is not aarch64'
	if readelf -l "$bin" | grep -q INTERP; then fail 'binary has PT_INTERP (not static)'; fi
	if readelf -d "$bin" 2>/dev/null | grep -q NEEDED; then fail 'binary has NEEDED entries (not static)'; fi
else
	echo 'note: readelf not in PATH; skipped ELF checks'
fi

kb=$(du -sk root | cut -f1)
case "$kb" in
	''|*[!0-9]*) fail 'could not measure unpacked size' ;;
esac
if [ "$kb" -lt 130000 ] || [ "$kb" -gt 140000 ]; then
	fail "unpacked size outside 130-140 MiB window: $kb KiB"
fi
printf 'unpacked: %s KiB\n' "$kb"

echo "ipk:      $abs_ipk"
echo "ipk size: $(wc -c < "$abs_ipk") bytes"
echo "sha256:   $(sha256sum "$abs_ipk" | cut -d' ' -f1)"
echo "control:"
sed 's/^/  /' ctl/control
echo "OK"