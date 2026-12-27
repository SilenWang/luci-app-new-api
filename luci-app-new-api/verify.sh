#!/bin/sh
# Structural checks for luci-app-new-api.
#
#   ./verify.sh <path-to.ipk>
#
# Everything here is offline and needs no device: the package is plain text,
# so the acceptance criteria are static, plus an offline render of the Lua
# view through tools/render-lua-view.lua (mini luci.template engine + stubs)
# to catch template-side regressions the JS-only checks cannot see. procd,
# opkg and the firewall itself are not faked; those need a device.
set -eu

ipk=${1:?usage: verify.sh <path-to.ipk>}
[ -f "$ipk" ] || { echo "no such file: $ipk" >&2; exit 1; }

pkgdir=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { printf '  ok  %s\n' "$*"; }

VIEW=$pkgdir/htdocs/luci-static/resources/view/new-api/overview.js
MENU=$pkgdir/root/usr/share/luci/menu.d/luci-app-new-api.json
ACL=$pkgdir/root/usr/share/rpcd/acl.d/luci-app-new-api.json
DEFAULTS=$pkgdir/root/etc/uci-defaults/90_luci-app-new-api
SYNC=$pkgdir/root/usr/libexec/luci-app-new-api/sync-firewall
CTRL=$pkgdir/root/usr/lib/lua/luci/controller/new-api.lua
HTM=$pkgdir/root/usr/lib/lua/luci/view/new-api/overview.htm
PO=$pkgdir/po/zh-cn/luci-app-new-api.zh-cn.po
LMO=$pkgdir/root/usr/lib/lua/luci/i18n/luci-app-new-api.zh-cn.lmo

echo "source checks"

# 1. menu.d and acl.d must be valid JSON. The shipped files are the ones
#    parsed here - no separate fixture that could drift.
for f in "$MENU" "$ACL"; do
	node -e 'JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))' "$f" \
		|| fail "invalid JSON: $f"
	ok "JSON parses: ${f#$pkgdir/}"
done

# 2. The view script must be syntactically valid. LuCI class files are plain
#    scripts whose body runs inside a wrapper function, so a top-level
#    `return view.extend(...)` is legal and `node --check` accepts it as is.
node --check "$VIEW" || fail "syntax error: $VIEW"
ok "node --check: overview.js"

# 3. Every `require`d module must exist in the 21.02 LuCI tree. `view`, `poll`
#    and `baseclass` are preloaded builtins (the classes table in luci.js);
#    the rest are class files under htdocs/luci-static/resources/.
for mod in $(grep -o "^'require [a-z.]*'" "$VIEW" | cut -d" " -f2 | tr -d "'"); do
	case "$mod" in
		view|poll|dom|request|session|baseclass|ui|uci|rpc|fs|form)
			ok "require $mod (21.02 builtin/class)"
			;;
		*)
			fail "unexpected require: $mod"
			;;
	esac
done

# 4. Shell payload must parse under the device's busybox ash.
for f in "$DEFAULTS" "$SYNC" "$pkgdir/files/postinst" "$pkgdir/files/prerm"; do
	sh -n "$f" || fail "syntax error: $f"
	ok "sh -n: ${f#$pkgdir/}"
done

# 4b. UCI addressing. /etc/config/new-api has exactly one section:
#     `config new-api 'main'`. Any `@service[N]` reference reads empty and
#     silently falls back to the default, so the firewall port would disagree
#     with what the page shows.
if grep -n '@service\[' "$DEFAULTS" "$SYNC" "$pkgdir/files/postinst" "$pkgdir/files/prerm"; then
	fail "scripts must address new-api.main.<option>, not @service[N]"
fi
ok "uci addressing: new-api.main"

# 4c. This shell has no backup feature (unlike the reference package it was
#     adapted from); a leftover backup reference would be dead weight.
if grep -rin 'backup' "$VIEW" "$CTRL" "$HTM" "$DEFAULTS" "$SYNC" "$pkgdir/files/control"; then
	fail "backup feature leaked into the new-api shell"
fi
ok "no backup leftovers"

# 5. No hardcoded Chinese outside po/: both views are English source, the
#    translation lives in the catalog. Catch CJK ranges (U+3000-9FFF,
#    U+FF00-FFEF) anywhere in the shipped text payload, Lua included.
for f in "$VIEW" "$MENU" "$ACL" "$DEFAULTS" "$SYNC" "$CTRL" "$HTM" \
	"$pkgdir/files/postinst" "$pkgdir/files/prerm"; do
	if python3 -c 'import sys; d=open(sys.argv[1],encoding="utf-8").read(); sys.exit(0 if any(0x3000<=ord(c)<=0x9fff or 0xff00<=ord(c)<=0xffef for c in d) else 1)' "$f"; then
		fail "hardcoded CJK text in ${f#$pkgdir/}"
	fi
done
ok "no hardcoded CJK in payload"

# 6. Every msgid used by either view must exist in the .po, and the compiled
#    .lmo must match the .po (catches a stale catalog). po2lmo scans `_('...')`
#    in the sources; the Lua controller uses single quotes for exactly this.
python3 "$pkgdir/tools/po2lmo.py" --check "$PO" "$LMO" "$VIEW" "$CTRL" \
	|| fail "translation catalog out of sync"
ok "po/lmo/msgid consistency (JS + Lua)"

# 6b. The Lua view's `<%:msgid%>` tags are not `_('...')` calls, so the tool
#     above does not see them; extract and check them against the .po here.
python3 - "$HTM" "$PO" <<'EOF' || fail "htm msgids missing from the po"
import re, sys

htm, po = sys.argv[1], sys.argv[2]
ids = set(re.findall(r'<%:\s*(.*?)\s*%>', open(htm, encoding='utf-8').read()))
if not ids:
    sys.exit('no <%: msgids found in the view')

catalog = open(po, encoding='utf-8').read()
have = set()
for m in re.finditer(r'^msgid "(.*)"$', catalog, re.M):
    have.add(m.group(1).replace('\\"', '"').replace('\\\\', '\\'))
missing = sorted(i for i in ids if i not in have)
if missing:
    sys.exit('msgid(s) missing from po: %r' % missing)
print('  ok  htm msgids covered by po (%d)' % len(ids))
EOF

# 7. The Lua controller must compile. loadfile only compiles, it does not
#    run, so the 5.1-only `module(..., package.seeall)` header is fine.
LUA_FILE="$CTRL" lua -e '
	local f, err = loadfile(os.getenv("LUA_FILE"))
	if not f then io.stderr:write(err, "\n") os.exit(1) end
' || fail "lua syntax error: $CTRL"
ok "lua compiles: new-api.lua"

echo "render checks"

# 8. Offline render of the Lua view (tools/render-lua-view.lua): the template
#    engine compiles the whole file as one chunk with the same tag syntax as
#    luci.template.lua, and stubs luci.http / luci.model.uci / luci.util /
#    luci.sys through package.preload. Three scenarios; the markers below are
#    what prove the page wired up: title, panel URL from HTTP_HOST, both form
#    actions, the data directory, the log tail and the state colour.

out=$tmp/render-running.html
RENDER_SCENARIO=running lua "$pkgdir/tools/render-lua-view.lua" "$HTM" >"$out" \
	|| fail "render harness failed (running scenario)"
grep -q 'New API' "$out" || fail 'render(running): title missing'
grep -q 'http://192.168.1.50:3000/' "$out" || fail 'render(running): panel link missing'
grep -q '/admin/services/new-api/control' "$out" || fail 'render(running): control form action missing'
grep -q '/admin/services/new-api/save' "$out" || fail 'render(running): save form action missing'
grep -q '/opt/new-api/data' "$out" || fail 'render(running): data dir missing'
grep -q 'RENDER-HARNESS-FAKE-LOG-LINE' "$out" || fail 'render(running): log tail missing'
grep -q '#2e7d32' "$out" || fail 'render(running): running marker missing'
grep -q 'PID 1234' "$out" || fail 'render(running): pid missing'
ok 'render(running): title, panel URL, forms, data dir, log, state'

out=$tmp/render-stopped.html
RENDER_SCENARIO=stopped RENDER_FORM_MSG=saved \
	lua "$pkgdir/tools/render-lua-view.lua" "$HTM" >"$out" \
	|| fail "render harness failed (stopped scenario)"
grep -q 'New API' "$out" || fail 'render(stopped): title missing'
grep -q '#c62828' "$out" || fail 'render(stopped): stopped marker missing'
grep -q 'sent to the service' "$out" || fail 'render(stopped): action notice missing'
if grep -q '#2e7d32' "$out"; then
	fail 'render(stopped): running marker still shown'
fi
ok 'render(stopped+msg): stopped marker, action notice'

out=$tmp/render-err.html
RENDER_SCENARIO=stopped RENDER_FORM_ERR=port \
	lua "$pkgdir/tools/render-lua-view.lua" "$HTM" >"$out" \
	|| fail "render harness failed (err scenario)"
grep -q 'Invalid value for' "$out" || fail 'render(err): error notice missing'
if grep -q 'sent to the service' "$out"; then
	fail 'render(err): error and notice rendered together'
fi
ok 'render(err): error notice wins over the action notice'

echo "ipk checks"

abs_ipk=$(cd "$(dirname "$ipk")" && pwd)/$(basename "$ipk")
cd "$tmp"

# Classic ipk files are ar archives, some newer tools emit a plain gzipped
# tar. Unpack either without requiring binutils: the checks below only need
# the two members, and `ar` is not part of the base system on every build
# host. (python3 is already a hard requirement for the i18n check above.)
python3 - "$abs_ipk" <<'EOF' || fail 'cannot unpack the ipk'
import sys, tarfile, gzip
path = sys.argv[1]
blob = open(path, 'rb').read()

# The device opkg (1bf042dd, 2021-06-13) only reads gzip-tar ipks: an `ar`
# outer container is rejected as "Malformed". Fail here rather than on the
# device.
if blob.startswith(b'!<arch>\n'):
    sys.exit('ar outer container: rebuild with opkg-build -c')
if blob[:2] != b'\x1f\x8b':
    sys.exit('not a gzip-tar ipk: %r' % blob[:7])
with tarfile.open(path, 'r:gz') as t:
    try:
        t.extractall('.', filter='data')
    except TypeError:  # python < 3.12
        t.extractall('.')
EOF

[ -f control.tar.gz ] || fail 'control.tar.gz missing'
[ -f data.tar.gz ] || fail 'data.tar.gz missing'

mkdir ctl root
tar xzf control.tar.gz -C ctl
tar xzf data.tar.gz -C root

grep -qx 'Package: luci-app-new-api' ctl/control || fail 'wrong Package field'
grep -qx 'Architecture: all' ctl/control || fail 'Architecture must be all'
grep -q '^Depends: .*luci-base' ctl/control || fail 'Depends must include luci-base'
# rpcd-mod-file is deliberately not a dependency: this vendor firmware ships no
# opkg feed and does not install it, so a package dependency would make the
# install impossible. The page needs the `file exec` ubus call at runtime; on a
# device where that is absent the official rpcd-mod-file ipk is installed
# alongside this one (see README, "rpcd-mod-file").
if grep -q '^Depends: .*rpcd-mod-file' ctl/control; then fail 'rpcd-mod-file must not be a hard dependency'; fi
ok 'control fields'

[ -x ctl/postinst ] || fail 'postinst is not executable'
[ -x ctl/prerm ] || fail 'prerm is not executable'
ok 'postinst/prerm present'

# The ACL must actually carry what the view does: service list + file exec on
# logread for reading, uci set/apply and exec on the init script and the
# firewall sync helper for writing. A missing scope shows up as a silent 403
# on the device, not as a load error, so it is asserted here.
node -e '
var acl = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))["luci-app-new-api"];
var fail = function(m) { console.error("FAIL: acl " + m); process.exit(1); };
if (!acl) fail("group missing");
if (acl.read.ubus.service.indexOf("list") < 0) fail("service list not granted");
if (acl.read.ubus.file.indexOf("exec") < 0) fail("file exec not granted for read");
if (acl.read.file["/sbin/logread"].indexOf("exec") < 0) fail("logread exec not granted");
if (acl.read.uci.indexOf("new-api") < 0) fail("uci read not granted");
if (acl.write.uci.indexOf("new-api") < 0) fail("uci write not granted");
if (acl.write.ubus.uci.indexOf("apply") < 0) fail("uci apply not granted");
if (acl.write.file["/etc/init.d/new-api"].indexOf("exec") < 0) fail("init script exec not granted");
if ((acl.write.file["/usr/libexec/luci-app-new-api/sync-firewall"] || []).indexOf("exec") < 0) fail("firewall sync helper exec not granted");
' "$ACL" || fail 'ACL does not match the view'
ok 'ACL scopes'

# The firewall hook must stay LAN-only: an ACCEPT rule without a `src lan`
# restriction, or one that mentions wan, would expose the panel to the uplink.
for needle in "src='lan'" "proto='tcp'" "target='ACCEPT'" "name='Allow-new-api'"; do
	grep -q "$needle" "$DEFAULTS" || fail "uci-defaults lacks $needle"
done
if grep -q "src='wan'" "$DEFAULTS"; then
	fail "uci-defaults opens the WAN zone"
fi
ok 'uci-defaults is LAN-only'

# The firewall sync helper must follow the service port, keep a missing rule
# missing, and drop the rule when the panel goes loopback-only.
grep -q 'uci -q set firewall.\$NAME.dest_port="\$PORT"' "$SYNC" \
	|| fail 'sync-firewall does not re-point dest_port'
grep -q 'uci -q delete firewall.\$NAME' "$SYNC" \
	|| fail 'sync-firewall does not drop the rule for a loopback listen'
grep -q 'uci -q get firewall.\$NAME >/dev/null || exit 0' "$SYNC" \
	|| fail 'sync-firewall would recreate a rule the operator deleted'
# Granting exec in the ACL is useless if the page never calls the helper.
grep -q "fs.exec(SYNC_FIREWALL, \[\])" "$VIEW" \
	|| fail 'view does not run sync-firewall after Save & Apply'
ok 'firewall sync helper follows the port'

for f in \
	./www/luci-static/resources/view/new-api/overview.js \
	./usr/share/luci/menu.d/luci-app-new-api.json \
	./usr/share/rpcd/acl.d/luci-app-new-api.json \
	./usr/lib/lua/luci/i18n/luci-app-new-api.zh-cn.lmo \
	./usr/libexec/luci-app-new-api/sync-firewall \
	./etc/uci-defaults/90_luci-app-new-api \
	./usr/lib/lua/luci/controller/new-api.lua \
	./usr/lib/lua/luci/view/new-api/overview.htm
do
	[ -f "root/${f#./}" ] || fail "payload missing $f"
done
ok 'payload complete'

# Old Lua LuCI (vendor 21.02 firmwares) ignores menu.d entirely and needs a
# controller + Lua view; those two must register the same path as menu.d.
grep -q '{"admin", "services", "new-api"}' "$CTRL" \
	|| fail 'Lua controller does not register admin/services/new-api'
grep -q '"admin/services/new-api"' "$MENU" \
	|| fail 'menu.d does not register admin/services/new-api'
grep -q '"luci-app-new-api"' "$MENU" \
	|| fail 'menu.d does not gate the entry on the ACL group'
ok 'both LuCI flavours register the same path'

# One cursor per write: staging with one cursor and committing with another
# silently saves nothing (the "Save & apply does nothing" bug). The read-only
# cfg() helper in this controller opens its own cursor per call on purpose;
# the write path must not use it.
if grep -q 'cfg_set' "$CTRL"; then
	fail 'controller uses a per-call uci cursor; writes would never be committed'
fi
awk '/^function action_save/,/^end$/' "$CTRL" | grep -q 'c:commit("new-api")' \
	|| fail 'action_save does not commit through the cursor it wrote to'
ok 'save action commits through a single uci cursor'

grep -q 'luci-modulecache' "$pkgdir/files/postinst" \
	|| fail 'postinst must drop /tmp/luci-modulecache as well as the index cache'
ok 'postinst drops both LuCI caches'

[ -x root/usr/libexec/luci-app-new-api/sync-firewall ] || fail 'firewall sync helper not executable'
[ -x root/etc/uci-defaults/90_luci-app-new-api ] || fail 'uci-defaults not executable'
[ ! -d root/htdocs ] || fail 'htdocs/ leaked into the package (must install as /www)'
ok 'payload modes and paths'

bytes=$(wc -c < "$abs_ipk")
files=$(tar tzf data.tar.gz | grep -c -v '/$')
printf 'ipk:      %s\n' "$abs_ipk"
printf 'ipk size: %s bytes\n' "$bytes"
printf 'files:    %s\n' "$files"
printf 'sha256:   %s\n' "$(sha256sum "$abs_ipk" | cut -d' ' -f1)"

[ "$bytes" -lt 1048576 ] || fail "package exceeds the 1 MB budget: $bytes bytes"
echo OK
