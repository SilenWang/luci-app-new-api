#!/bin/sh
# Runs INSIDE the arm64 container (started by new-api/smoke.sh).
#
# Boots the installed package exactly the way the procd init script does --
# cwd = data_dir, UCI defaults (host 0.0.0.0, port 3000), --log-dir under the
# data dir -- and walks the full service lifecycle:
#   start -> /api/status + / answer 200 -> SQLite appears under data_dir
#   -> oneapi-*.log appears under log_dir -> SIGTERM exits cleanly (port
#   closes) -> restart serves again with the database intact.
# SESSION_SECRET is deliberately left unset: that is the default path (a
# random secret per start) and the smoke must prove it works.
set -eu

PROG=/opt/new-api/new-api
DATA=/opt/new-api/data
LOG_DIR=$DATA/logs
PORT=3000

fail() { echo "FAIL: $*" >&2; exit 1; }

echo "container arch: $(uname -m)"
echo "alpine release: $(cat /etc/alpine-release 2>/dev/null || echo unknown)"

# --- installed layout (opkg unpacked it; assert before booting) ---
[ -x "$PROG" ] || fail "$PROG missing or not executable"
[ -f /etc/init.d/new-api ] || fail '/etc/init.d/new-api missing'
[ -f /etc/config/new-api ] || fail '/etc/config/new-api missing'
sh -n /etc/init.d/new-api || fail 'init script fails sh -n'
echo "layout: ok ($PROG + init + uci config)"

# The two trees the init script mkdir -p's before exec.
mkdir -p "$DATA" "$LOG_DIR"

pid=
start_api() {
	( cd "$DATA" && \
	  HOST=0.0.0.0 PORT="$PORT" SQLITE_PATH="$DATA/one-api.db" \
	  exec "$PROG" --log-dir "$LOG_DIR" >> "$LOG_DIR/console.log" 2>&1 ) &
	pid=$!
	echo "started new-api pid=$pid (cwd=$DATA, log-dir=$LOG_DIR)"
}

alive() { kill -0 "$pid" 2>/dev/null; }

wait_ready() {
	# $1 = max seconds; non-zero if the process dies or the port never answers
	ready=0
	i=0
	while [ "$i" -lt "$1" ]; do
		if ! alive; then
			echo "--- console log ---" >&2
			cat "$LOG_DIR/console.log" >&2
			return 1
		fi
		if wget -q -O /dev/null "http://127.0.0.1:$PORT/api/status" 2>/dev/null; then
			ready=1
			break
		fi
		i=$((i + 1))
		sleep 1
	done
	[ "$ready" -eq 1 ] || { echo "no HTTP response within ${1}s" >&2; return 1; }
	echo "HTTP port answered after ~${i}s"
}

# --- first start ---
start_api
wait_ready 120 || fail '/api/status did not answer within 120s'

# /api/status: status code + body snippet
wget -S -q -O /tmp/status.body "http://127.0.0.1:$PORT/api/status" 2>/tmp/status.hdrs || true
status_code=$(grep -m1 -E '^ *HTTP/' /tmp/status.hdrs | awk '{print $2}')
echo "GET /api/status -> HTTP $status_code"
echo "body: $(head -c 200 /tmp/status.body)"

# / (embedded SPA index)
root_code=$(wget -S -q -O /dev/null "http://127.0.0.1:$PORT/" 2>&1 | grep -m1 -E '^ *HTTP/' | awk '{print $2}')
echo "GET / -> HTTP $root_code"

# --- SQLite under data_dir ---
j=0
while [ ! -s "$DATA/one-api.db" ] && [ "$j" -lt 30 ]; do
	sleep 1
	j=$((j + 1))
done
[ -s "$DATA/one-api.db" ] || fail 'one-api.db missing or empty under data_dir'
echo "sqlite: $(ls -l "$DATA"/one-api.db*)"

# --- new-api's own log files under log_dir ---
if ! ls "$LOG_DIR"/oneapi-*.log >/dev/null 2>&1; then
	fail 'no oneapi-*.log file under log_dir'
fi
echo "logs: $(ls "$LOG_DIR")"

# --- log sanity (console capture + app logs) ---
if grep -qiE 'fatal|panic' "$LOG_DIR"/*.log 2>/dev/null; then
	echo 'FAIL: fatal/panic found in log' >&2
	tail -30 "$LOG_DIR"/*.log >&2
	exit 1
fi
echo 'log: no fatal/panic'

# --- stop: SIGTERM must exit cleanly and close the port ---
echo "sending SIGTERM to $pid"
kill -TERM "$pid"
k=0
while [ "$k" -lt 30 ] && alive; do
	k=$((k + 1))
	sleep 1
done
if alive; then
	kill -KILL "$pid" 2>/dev/null || true
	fail 'process did not exit within 30s of SIGTERM'
fi
rc=0
wait "$pid" || rc=$?
echo "process exited with rc=$rc after SIGTERM"
[ "$rc" -eq 0 ] || fail 'new-api did not shut down cleanly on SIGTERM'

p=0
while [ "$p" -lt 10 ]; do
	wget -q -O /dev/null "http://127.0.0.1:$PORT/api/status" 2>/dev/null || break
	p=$((p + 1))
	sleep 1
done
if wget -q -O /dev/null "http://127.0.0.1:$PORT/api/status" 2>/dev/null; then
	fail 'port still serving after stop'
fi
echo 'port closed after stop'

# --- restart: serves again, database intact ---
start_api
wait_ready 120 || fail 'restart did not serve again within 120s'
status_code2=$(wget -S -q -O /dev/null "http://127.0.0.1:$PORT/api/status" 2>&1 | grep -m1 -E '^ *HTTP/' | awk '{print $2}')
echo "GET /api/status after restart -> HTTP $status_code2"
[ -s "$DATA/one-api.db" ] || fail 'database lost across restart'

[ "$status_code" = "200" ] && [ "$root_code" = "200" ] && [ "$status_code2" = "200" ] \
	|| { echo 'SMOKE FAILED' >&2; exit 1; }
echo 'SMOKE OK'