#!/bin/sh
# Runs INSIDE the arm64 alpine container (started by scripts/smoke-arm64.sh).
# Starts dist/new-api the way the Stage 2 ipk will run it (cwd = data dir,
# env-driven config) and asserts: process stays up, HTTP answers, SQLite file
# appears, no fatal in the log.
set -eu

echo "container arch: $(uname -m)"
echo "alpine release: $(cat /etc/alpine-release 2>/dev/null || echo unknown)"

data=/data/new-api
rm -rf "$data"
mkdir -p "$data"
cd "$data"

PORT=3000 HOST=0.0.0.0 SQLITE_PATH=/tmp/one-api.db \
	/usr/local/bin/new-api >"$data/new-api.log" 2>&1 &
pid=$!
echo "started new-api pid=$pid (cwd=$data, SQLITE_PATH=/tmp/one-api.db)"

alive() { kill -0 "$pid" 2>/dev/null; }

# --- wait for the HTTP port (max ~120s) ---
i=0
ready=0
while [ "$i" -lt 120 ]; do
	if ! alive; then
		echo "FAIL: process exited early" >&2
		echo "--- log ---" >&2
		cat "$data/new-api.log" >&2
		exit 1
	fi
	if wget -q -O /dev/null http://127.0.0.1:3000/api/status 2>/dev/null; then
		ready=1
		break
	fi
	i=$((i + 1))
	sleep 1
done
[ "$ready" -eq 1 ] || { echo "FAIL: no HTTP response within 120s" >&2; cat "$data/new-api.log"; exit 1; }
echo "HTTP port answered after ~${i}s"

# --- /api/status: status code + body snippet ---
wget -S -q -O /tmp/status.body http://127.0.0.1:3000/api/status 2>/tmp/status.hdrs || true
status_code=$(grep -m1 -E '^ *HTTP/' /tmp/status.hdrs | awk '{print $2}')
echo "GET /api/status -> HTTP $status_code"
echo "body: $(head -c 200 /tmp/status.body)"

# --- / (SPA index) ---
root_code=$(wget -S -q -O /dev/null http://127.0.0.1:3000/ 2>&1 | grep -m1 -E '^ *HTTP/' | awk '{print $2}')
echo "GET / -> HTTP $root_code"

# --- SQLite file ---
j=0
while [ ! -s /tmp/one-api.db ] && [ "$j" -lt 30 ]; do
	sleep 1
	j=$((j + 1))
done
if [ -s /tmp/one-api.db ]; then
	echo "sqlite: $(ls -l /tmp/one-api.db)"
else
	echo "FAIL: /tmp/one-api.db missing or empty" >&2
fi

# --- log sanity ---
if grep -qiE 'fatal|panic' "$data/new-api.log"; then
	echo "FAIL: fatal/panic found in log" >&2
	echo "--- log tail ---" >&2
	tail -30 "$data/new-api.log" >&2
	exit 1
fi
echo "log: no fatal/panic; tail:"
tail -5 "$data/new-api.log"

# --- cleanup ---
kill "$pid" 2>/dev/null || true
wait "$pid" 2>/dev/null || true

[ "$status_code" = "200" ] && [ -s /tmp/one-api.db ] || { echo "SMOKE FAILED" >&2; exit 1; }
echo "SMOKE OK"